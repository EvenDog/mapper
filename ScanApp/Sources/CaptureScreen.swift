// CaptureScreen.swift
// The live scanning screen. RoomPlan supplies the camera view, the on-screen coaching and the
// white outlines drawn over walls and furniture; this file wraps it, shows RoomPlan's guidance
// as plain sentences, and hands back the finished room.
//
// Scanning several rooms in a row: the screen stays open between rooms and keeps the same AR
// session running, so RoomPlan measures every room from the same starting point and they come
// out already lined up. (If the session is interrupted the rooms are still saved, and can be
// lined up by hand.)

import ARKit
import AVFoundation
import MapperCore
import RoomPlan
import SwiftUI
import UIKit

/// RoomPlan's delegates must be NSCoding objects, which is why this is a UIViewController
/// (UIKit's screen object) rather than a SwiftUI view.
final class RoomCaptureViewController: UIViewController, RoomCaptureViewDelegate, RoomCaptureSessionDelegate {
    private var captureView: RoomCaptureView!
    private var isScanning = false
    private var hasStarted = false
    private var lastPreview = Date.distantPast
    var onPreview: ((ScanRoom) -> Void)?

    /// Called with RoomPlan's coaching instruction (as a sentence) while scanning.
    var onInstruction: ((String) -> Void)?
    /// Called once the room has been processed (or with an error message).
    var onFinished: ((Result<CapturedRoom, Error>) -> Void)?

    override func viewDidLoad() {
        super.viewDidLoad()
        captureView = RoomCaptureView(frame: view.bounds)
        captureView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        captureView.delegate = self
        captureView.captureSession.delegate = self
        view.addSubview(captureView)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !hasStarted else { return }
        hasStarted = true
        startScanning()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // A full-screen review sheet can temporarily cover this controller.
        // Teardown and Save & Finish both call disconnect even during review.
        if isScanning || isBeingDismissed || isMovingFromParent { stopTracking() }
    }

    /// Where the phone's camera is and which way it is looking right now, in the same coordinates RoomPlan
    /// measures the room in. Nil until the camera has produced its first picture.
    func cameraRay() -> (origin: Point3, direction: Point3)? {
        guard let camera = captureView?.captureSession.arSession.currentFrame?.camera else { return nil }
        // `transform` is a 4×4 grid of numbers. Its last column is the camera's position;
        // its third column points out of the BACK of the camera, so the view direction is the opposite.
        let position = camera.transform.columns.3, backwards = camera.transform.columns.2
        return (Point3(Double(position.x), Double(position.y), Double(position.z)),
                Point3(Double(-backwards.x), Double(-backwards.y), Double(-backwards.z)))
    }

    private func stopTracking() {
        guard let captureView else { return }
        if isScanning { captureView.captureSession.stop() }
        // The review screen keeps tracking between rooms even after capture stops.
        captureView.captureSession.arSession.pause()
        isScanning = false
    }

    func startScanning() {
        guard !isScanning else { return }
        isScanning = true
        var configuration = RoomCaptureSession.Configuration()
        configuration.isCoachingEnabled = true
        captureView.captureSession.run(configuration: configuration)
    }

    /// Ends the current room. `pauseARSession: false` keeps tracking alive so the next room shares coordinates.
    func finishRoom() {
        guard isScanning else { return }
        isScanning = false
        captureView.captureSession.stop(pauseARSession: false)
    }

    // MARK: RoomCaptureSessionDelegate

    func captureSession(_ session: RoomCaptureSession, didUpdate room: CapturedRoom) {
        DispatchQueue.main.async {
            guard self.isScanning, Date().timeIntervalSince(self.lastPreview) > 0.6 else { return }
            self.lastPreview = Date()
            self.onPreview?(RoomPlanConverter.scanRoom(from: room, name: "", includeRaw: false))
        }
    }

    func disconnect() {
        onInstruction = nil
        onFinished = nil
        onPreview = nil
        stopTracking()
    }

    func captureSession(_ session: RoomCaptureSession, didProvide instruction: RoomCaptureSession.Instruction) {
        let text: String = switch instruction {
        case .moveCloseToWall: "Move closer to the wall"
        case .moveAwayFromWall: "Step back from the wall"
        case .slowDown: "Slow down"
        case .turnOnLight: "It’s too dark — turn on more lights"
        case .lowTexture: "Point at something with more detail"
        case .normal: "Keep going — sweep slowly around the room"
        @unknown default: "Keep going"
        }
        DispatchQueue.main.async { self.onInstruction?(text) }
    }

    func captureSession(_ session: RoomCaptureSession, didEndWith data: CapturedRoomData, error: Error?) {
        if let error { DispatchQueue.main.async { self.onFinished?(.failure(error)) } }
    }

    // MARK: RoomCaptureViewDelegate

    /// Returning true tells RoomPlan to tidy up the raw scan and show the finished model.
    func captureView(shouldPresent roomDataForProcessing: CapturedRoomData, error: Error?) -> Bool { true }

    func captureView(didPresent processedResult: CapturedRoom, error: Error?) {
        DispatchQueue.main.async {
            if let error { self.onFinished?(.failure(error)) } else { self.onFinished?(.success(processedResult)) }
        }
    }
}

/// The SwiftUI wrapper around the view controller above.
private struct RoomCaptureRepresentable: UIViewControllerRepresentable {
    let controller: RoomCaptureViewController
    func makeUIViewController(context: Context) -> RoomCaptureViewController { controller }
    static func dismantleUIViewController(_ controller: RoomCaptureViewController, coordinator: ()) {
        controller.disconnect()
    }
    func updateUIViewController(_ controller: RoomCaptureViewController, context: Context) {}
}

/// The full-screen scanning flow: scan → review & name → save → (scan the next room | finish).
struct CaptureScreen: View {
    let scanID: UUID
    var original: ScanRoom? = nil
    /// Called when the user picked "Save & Send to Mac", just before this screen closes.
    var onSaveAndSend: () -> Void = {}
    @EnvironmentObject private var store: ScanStore
    @Environment(\.dismiss) private var dismiss

    @Environment(\.scenePhase) private var scenePhase
    @State private var live: ScanRoom?
    @State private var lostTracking = false
    @State private var confirmExit = false
    @State private var controller = RoomCaptureViewController()
    @State private var instruction = "Point the phone at a wall and move slowly around the room"
    @State private var phase: Phase = .scanning
    @State private var roomsSavedThisSession = 0
    @State private var errorMessage: String?
    /// Devices marked by aiming the phone during the current room's scan.
    @State private var expandedPlan = false
    @AppStorage("recentScanDevices") private var recent = ""
    @State private var marked: [ScanDevice] = []

    private enum Phase { case scanning, processing, failed, reviewing(ScanRoom, suggestedName: String) }

    var body: some View {
        ZStack {
            RoomCaptureRepresentable(controller: controller)
                .id(ObjectIdentifier(controller)).ignoresSafeArea()
            if case .scanning = phase {
                // The aiming mark for "Mark Device": whatever is under it is what gets marked.
                Image(systemName: "plus").font(.title.weight(.light)).foregroundStyle(.white)
                    .shadow(radius: 2).allowsHitTesting(false).accessibilityHidden(true)
            }
            VStack {
                Text(instruction)
                    .font(.headline).multilineTextAlignment(.center)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.top, 8)
                if let live, case .scanning = phase {
                    Button { expandedPlan.toggle() } label: {
                        VStack(alignment: .leading, spacing: 7) {
                            PlanPreview(project: live.previewProject, showWallLengths: false, showRoomLabels: false)
                                .frame(width: expandedPlan ? 232 : 126, height: expandedPlan ? 172 : 84)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .overlay(alignment: .topTrailing) {
                                    Image(systemName: expandedPlan ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                                        .font(.caption2.bold()).foregroundStyle(.black).padding(5)
                                        .background(.white.opacity(0.85), in: Circle()).padding(4)
                                }
                            HStack(spacing: 9) {
                                Label("\(live.surfaces.filter { $0.category == .wall }.count)", systemImage: "rectangle.split.3x1")
                                Label("\(live.surfaces.filter { $0.category == .door }.count)", systemImage: "door.left.hand.open")
                                Label("\(live.surfaces.filter { $0.category == .window }.count)", systemImage: "window.vertical.open")
                            }.labelStyle(.titleAndIcon).font(.caption.monospacedDigit())
                        }.padding(8).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
                    }.buttonStyle(.plain).accessibilityLabel(expandedPlan ? "Shrink live plan" : "Enlarge live plan")
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal)
                }
                Spacer()
                if case .processing = phase {
                    ProgressView("Tidying up the scan…").padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
                if case .scanning = phase, !marked.isEmpty {
                    Button {
                        if !marked.isEmpty { marked.removeLast(); instruction = "Last device removed" }
                    } label: {
                        Label("Undo mark · \(marked.count)", systemImage: "arrow.uturn.backward")
                            .font(.subheadline.weight(.medium)).padding(10).background(.regularMaterial, in: Capsule())
                    }.buttonStyle(.plain)
                }
                HStack(spacing: 8) {
                    Button("Cancel") { confirmExit = true }
                        .buttonStyle(.borderless).foregroundStyle(.primary)
                    Spacer()
                    if case .scanning = phase {
                        // A Menu is a button that opens a short list; choosing a kind marks whatever the + is aimed at.
                        Menu {
                            let kinds = recent.split(separator: ",").compactMap { DeviceKind(rawValue: String($0)) }
                            if !kinds.isEmpty {
                                Section("Recent") {
                                    ForEach(kinds, id: \.self) { kind in
                                        Button { mark(kind) } label: { Label(kind.label, systemImage: kind.sfSymbol) }
                                    }
                                }
                            }
                            // One sub-menu per family of device, so the list stays short enough to use one-handed.
                            ForEach(DeviceGroup.allCases, id: \.self) { group in
                                Menu(group.rawValue) {
                                    ForEach(DeviceKind.allCases.filter { $0.group == group }, id: \.self) { kind in
                                        Button { mark(kind) } label: { Label(kind.label, systemImage: kind.sfSymbol) }
                                    }
                                }
                            }
                        } label: { Label("Mark", systemImage: "lightbulb") }
                            .accessibilityLabel("Mark Device").buttonStyle(.bordered)
                        Spacer()
                        Button("Finish Room") { phase = .processing; controller.finishRoom() }
                            .buttonStyle(.borderedProminent).controlSize(.large)
                    }
                }
                .font(.subheadline.weight(.semibold)).buttonBorderShape(.capsule)
                .padding(10).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 32))
                .padding(.horizontal, 12).padding(.bottom, 8)
            }
        }
        .navigationBarBackButtonHidden()
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { connect() }
        .interactiveDismissDisabled()
        .sensoryFeedback(.success, trigger: roomsSavedThisSession) { old, new in new > old }
        .sensoryFeedback(.impact, trigger: marked.count) { old, new in new > old }
        .alert("Leave this scan?", isPresented: $confirmExit) {
            Button("Discard Current Room", role: .destructive) { controller.disconnect(); dismiss() }
            Button("Keep Scanning", role: .cancel) {}
        } message: { Text("Previously saved rooms will stay in the house.") }
        .onChange(of: scenePhase) { _, state in
            guard state == .background else { return }
            lostTracking = true
            if case .scanning = phase {
                fail("Tracking was interrupted. Restart this room and line it up with earlier rooms after saving.")
            }
        }
        .sheet(isPresented: Binding(get: { if case .reviewing = phase { true } else { false } }, set: { _ in })) {
            if case .reviewing(let room, let suggested) = phase {
                ReviewSheet(room: room, suggestedName: uniqueName(suggested), existingNames: store.scan(scanID)?.rooms.map(\.name) ?? [], original: original) { decision in
                    handle(decision)
                }
                .interactiveDismissDisabled()
            }
        }
        .alert("Scanning problem", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("Restart Room") { restart() }
            Button("Stop", role: .cancel) { dismiss() }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func connect() {
        controller.onInstruction = { text in
            if case .scanning = phase { instruction = text }
        }
        controller.onPreview = { live = $0 }
        controller.onFinished = { result in
            if case .reviewing = phase { return }
            switch result {
            case .success(let room):
                let name = RoomPlanConverter.suggestedName(for: room) ?? "Room"
                confirmExit = false
                var scanned = RoomPlanConverter.scanRoom(from: room, name: name)
                if !marked.isEmpty { scanned.devices = marked }
                phase = .reviewing(scanned, suggestedName: name)
            case .failure(let error):
                fail(error.localizedDescription)
            }
        }
    }

    private func fail(_ reason: String) {
        controller.disconnect()
        roomsSavedThisSession = 0
        phase = .failed
        confirmExit = false
        errorMessage = reason
    }

    /// Marks a device at the spot the + in the middle of the screen is aimed at.
    private func mark(_ kind: DeviceKind) {
        guard let live, let ray = controller.cameraRay(),
              let spot = DeviceAiming.hit(from: ray.origin, direction: ray.direction, in: live) else {
            instruction = "Aim the + at a wall, ceiling or furniture that is already outlined, then mark again"
            return
        }
        // Named properly ("Kitchen Switch") when the room is saved, once the room has its name.
        recent = recent.remembering(kind)
        marked.append(ScanDevice(name: kind.label, kind: kind, position: spot, positionWasMeasured: true))
        instruction = "Marked a \(kind.label.lowercased()). Keep scanning, or aim at the next device."
    }

    private func restart() {
        live = nil
        marked = []
        instruction = "Point at a wall and sweep slowly around the room"
        phase = .scanning
        lostTracking = false
        roomsSavedThisSession = 0
        controller = RoomCaptureViewController()
        connect()
    }

    private func nextRoom(_ text: String) {
        if lostTracking {
            restart()
        } else {
            live = nil
            marked = []
            phase = .scanning
            controller.startScanning()
        }
        instruction = text
    }

    /// "Bedroom" → "Bedroom 2" if this house already has a Bedroom.
    private func uniqueName(_ base: String) -> String {
        let existing = Set(store.scan(scanID)?.rooms.map(\.name) ?? [])
        guard existing.contains(base) else { return base }
        var n = 2
        while existing.contains("\(base) \(n)") { n += 1 }
        return "\(base) \(n)"
    }

    private func handle(_ decision: ReviewSheet.Decision) {
        switch decision {
        case .save(var room, let next):
            // Rooms after the first in one uninterrupted visit share RoomPlan's coordinates.
            room.sharesCoordinatesWithPrevious = roomsSavedThisSession > 0
            guard store.saveCapture(room, in: scanID, replacing: original != nil, finished: next != .scanNextRoom) else { return }
            if scenePhase == .active && !lostTracking { roomsSavedThisSession += 1 }
            if next == .scanNextRoom {
                nextRoom("Walk to the next room, then start sweeping")
            } else {
                if next == .sendToMac { onSaveAndSend() }
                controller.disconnect()
                dismiss()
            }
        case .discardAndRescan:
            nextRoom("Sweep slowly around the room again")
        }
    }
}

/// Asks for camera permission if needed and reports whether scanning can go ahead.
enum CameraPermission {
    static func request() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .video)
        default: return false
        }
    }
}
