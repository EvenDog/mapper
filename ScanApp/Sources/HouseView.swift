// HouseView.swift
// One house scan: a combined top-down view of all its rooms, the room list (rename, delete,
// line up), the button that starts scanning, and sharing the finished file to the Mac.

import MapperCore
import RoomPlan
import SwiftUI

struct HouseView: View {
    let scanID: UUID
    @EnvironmentObject private var store: ScanStore
    @State private var inspected: UUID?
    @State private var deleting: ScanRoom?
    @State private var preparing = false
    @State private var simulated: ScanRoom?
    @State private var capturing = false
    @State private var cameraDenied = false
    @State private var renaming: UUID?
    @State private var renameText = ""
    @State private var usdzURL: URL?
    @State private var message: String?
    @State private var exportingUSDZ = false
    @State private var sendingToMac = false
    /// The room whose "mark devices" screen is open.
    @State private var markingDevices: UUID?
    /// Set by "Save & Send to Mac"; the send sheet opens once the review screen has finished closing.
    @State private var sendAfterSaving = false

    var body: some View {
        if let scan = store.scan(scanID) {
            List {
                if !scan.rooms.isEmpty {
                    Section("Combined plan") {
                        NavigationLink {
                            ScanInspector(project: scan.previewProject)
                        } label: {
                            VStack(alignment: .leading) {
                                PlanPreview(project: scan.previewProject, showWallLengths: false, showDevices: true)
                                    .frame(height: 188).clipShape(RoundedRectangle(cornerRadius: 12))
                                Label("Explore in 2D and 3D", systemImage: "cube")
                                    .font(.headline).foregroundStyle(Color.accentColor)
                            }
                        }
                        if needsAlignment(scan) {
                            Label("Some rooms were scanned in separate sessions, so the app can’t know where they sit relative to each other. Use Line Up Rooms to place them (or do it later on the Mac).", systemImage: "arrow.up.and.down.and.arrow.left.and.right")
                                .font(.callout)
                        }
                        NavigationLink("Line Up Rooms") { AlignView(scanID: scanID) }
                            .disabled(scan.rooms.count < 2)
                    }
                }
                Section("Rooms") {
                    ForEach(scan.rooms) { room in
                        HStack {
                            VStack(alignment: .leading) {
                                Button(room.name) {
                                    inspected = room.id
                                }.buttonStyle(.borderless)
                                let deviceCount = room.devices?.count ?? 0
                                Text("\(room.surfaces.filter { $0.category == .wall }.count) walls, \(room.objects.count) objects"
                                     + (deviceCount == 0 ? "" : ", \(deviceCount) \(deviceCount == 1 ? "device" : "devices")"))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button { markingDevices = room.id } label: { Image(systemName: "lightbulb") }
                                .buttonStyle(.borderless).accessibilityLabel("Devices in \(room.name)")
                            Button("Rename") { renameText = room.name; renaming = room.id }.buttonStyle(.borderless)
                        }
                    }
                    .onDelete { offsets in
                        if let i = offsets.first { deleting = scan.rooms[i] }
                    }
                    if scan.rooms.isEmpty { Text("No rooms scanned yet.").foregroundStyle(.secondary) }
                }
                if scan.rooms.isEmpty {
                    Section("Before you scan") { ScanTips() }
                }
                if !scan.rooms.isEmpty {
                    Section("Send to Mac") {
                        // The quick way: straight to the Mapper app on a Mac on the same Wi-Fi (see SendToMacView.swift).
                        Button { sendingToMac = true } label: { Label("Send to Mac", systemImage: "laptopcomputer.and.arrow.down") }
                        // ShareLink opens the standard share sheet: AirDrop, Save to Files, iCloud Drive, and so on.
                        ShareLink(item: store.fileURL(for: scan)) { Label("Share Scan File (.mapperscan)", systemImage: "square.and.arrow.up") }
                        if RoomCaptureSession.isSupported {
                            if scan.rooms.contains(where: { $0.alignOffset != .zero || $0.alignRotation != 0 }) {
                                Text("USDZ uses the original capture and omits manual alignment. Share the scan file to keep your changes.")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                            Button { exportUSDZ(scan) } label: { Label(exportingUSDZ ? "Building 3D model…" : "Also Make a 3D Model File (USDZ)", systemImage: "cube") }
                                .disabled(exportingUSDZ)
                            if let usdzURL { ShareLink(item: usdzURL) { Label("Share 3D Model", systemImage: "square.and.arrow.up") } }
                        }
                        Text("Send to Mac needs Mapper open on a Mac on the same Wi-Fi. Otherwise AirDrop the scan file, then in Mapper choose File → Import Scan…. The file is also in the Files app under On My iPhone → Mapper Scan.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle(scan.name)
            .navigationDestination(item: $inspected) { id in
                if let room = scan.rooms.first(where: { $0.id == id }) {
                    ScanInspector(project: room.previewProject)
                }
            }
            .navigationDestination(item: $markingDevices) { id in
                RoomDevicesView(scanID: scanID, roomID: id)
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    if RoomCaptureSession.isSupported {
                        if scan.rooms.isEmpty { startCapture() } else { preparing = true }
                    } else { addSimulatedRoom() }
                } label: {
                    Label(RoomCaptureSession.isSupported ? (scan.rooms.isEmpty ? "Scan First Room" : "Scan More Rooms") : "Add Simulated Room",
                          systemImage: RoomCaptureSession.isSupported ? "viewfinder" : "wand.and.stars")
                        .frame(maxWidth: .infinity)
                }.controlSize(.large).buttonStyle(.borderedProminent).padding().background(.bar)
            }
            .onChange(of: scan.rooms) { usdzURL = nil }
            .scanErrors(store, active: !capturing && simulated == nil)
            .alert("Delete room?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { room in
                Button("Delete Room", role: .destructive) {
                    store.update(scanID) { bundle in
                        guard let i = bundle.rooms.firstIndex(where: { $0.id == room.id }) else { return }
                        let shared = bundle.rooms.remove(at: i).sharesCoordinatesWithPrevious
                        if i < bundle.rooms.count && (!shared || i == 0) {
                            bundle.rooms[i].sharesCoordinatesWithPrevious = false
                        }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Permanently remove \($0.name) from this scan?") }
            .sheet(isPresented: $sendingToMac) {
                SendToMacView(scanName: scan.name, fileURL: store.fileURL(for: scan))
            }
            .sheet(isPresented: $preparing) {
                NavigationStack {
                    List {
                        ScanTips()
                        Text("This starts a new session. Line up the new rooms with earlier scans when you finish.")
                        Button("Start Scanning") { preparing = false; startCapture() }
                    }.navigationTitle("Before you scan")
                }
            }
            .sheet(item: $simulated, onDismiss: sendIfAsked) { room in
                ReviewSheet(room: room, suggestedName: room.name, existingNames: scan.rooms.map(\.name), simulated: true) { decision in
                    if case .save(let saved, let next) = decision {
                        guard store.update(scanID, { $0.rooms.append(saved) }) else { return }
                        sendAfterSaving = next == .sendToMac
                    }
                    simulated = nil
                }
            }
            .fullScreenCover(isPresented: $capturing, onDismiss: sendIfAsked) {
                NavigationStack { CaptureScreen(scanID: scanID) { sendAfterSaving = true } }.environmentObject(store)
            }
            .alert("Rename room", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Name", text: $renameText)
                Button("Save") {
                    let id = renaming, text = renameText.trimmingCharacters(in: .whitespaces)
                    store.update(scanID) { s in
                        if let i = s.rooms.firstIndex(where: { $0.id == id }), !text.isEmpty { s.rooms[i].name = text }
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Camera access is off", isPresented: $cameraDenied) {
                Button("Open Settings") { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Mapper Scan needs the camera and LiDAR sensor to measure rooms. Turn on Camera for Mapper Scan in Settings.")
            }
            .alert("3D model", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(message ?? "") }
        } else {
            ContentUnavailableView("Scan not found", systemImage: "questionmark.folder")
        }
    }

    /// True when a room after the first was not scanned in the same session and has not been placed by hand.
    private func needsAlignment(_ scan: ScanBundle) -> Bool {
        scan.rooms.dropFirst().contains { !$0.sharesCoordinatesWithPrevious && $0.alignOffset == .zero && $0.alignRotation == 0 }
    }

    /// Opens the Send to Mac sheet if the room was saved with "Save & Send to Mac".
    /// It runs after the review screen has closed, because iOS won't open one sheet while another is still closing.
    private func sendIfAsked() {
        guard sendAfterSaving else { return }
        sendAfterSaving = false
        sendingToMac = true
    }

    private func startCapture() {
        // `Task` starts work that can wait (here: for the permission pop-up) without freezing the screen.
        Task {
            if await CameraPermission.request() { capturing = true } else { cameraDenied = true }
        }
    }

    /// For devices without LiDAR (and the Xcode simulator): adds the built-in pretend office so the
    /// rest of the app — review, line-up, sharing — can be tried. It is named so nobody mistakes it for a real scan.
    private func addSimulatedRoom() {
        guard var room = SampleHouse.makeScan().rooms.first, let scan = store.scan(scanID) else { return }
        room.id = UUID()
        room.name = "Simulated Room \(scan.rooms.count + 1)"
        simulated = room
    }

    private func exportUSDZ(_ scan: ScanBundle) {
        exportingUSDZ = true
        Task {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(slug(scan.name)).usdz")
            do {
                try await RoomPlanConverter.exportUSDZ(from: scan, to: url)
                if store.scan(scanID)?.rooms == scan.rooms { usdzURL = url }
            } catch {
                message = "RoomPlan couldn’t combine these rooms into one model (\(error.localizedDescription)). The scan file itself is unaffected — rooms can still be lined up by hand."
            }
            exportingUSDZ = false
        }
    }
}

private struct ScanTips: View {
    var body: some View {
        Label("Turn on lights, open connecting doors and clear your walking path.", systemImage: "lightbulb")
        Label("Sweep slowly around the walls. Check corners, windows and mirrors in the preview.", systemImage: "viewfinder")
        Label("Use Save & Scan Next Room to keep rooms aligned in one session.", systemImage: "door.left.hand.open")
    }
}

/// Manual alignment: pick a room, then drag it and turn it until the plan looks right.
struct AlignView: View {
    let scanID: UUID
    @EnvironmentObject private var store: ScanStore
    @State private var selected: UUID?
    /// Movement of the current finger drag, in metres, not yet saved.
    @State private var liveDrag: Point2 = .zero

    var body: some View {
        if let scan = store.scan(scanID) {
            let project = preview(scan)
            VStack(spacing: 0) {
                GeometryReader { geo in
                    PlanPreview(project: project, selectedRoomID: selectedRoomID(in: project, scan: scan), showWallLengths: false)
                        .gesture(
                            DragGesture()
                                .onChanged { value in
                                    guard selected != nil, let t = PlanPreview.fit(preview(scan, applyLiveDrag: false), in: geo.size) else { return }
                                    liveDrag = Point2(value.translation.width / t.scale, value.translation.height / t.scale)
                                }
                                .onEnded { _ in
                                    let moved = liveDrag
                                    liveDrag = .zero
                                    guard let selected else { return }
                                    store.update(scanID) { s in
                                        if let i = s.rooms.firstIndex(where: { $0.id == selected }) { s.rooms[i].alignOffset = s.rooms[i].alignOffset + moved }
                                    }
                                }
                        )
                }
                Divider()
                VStack(spacing: 10) {
                    Picker("Room to move", selection: $selected) {
                        Text("Choose a room").tag(UUID?.none)
                        ForEach(scan.rooms) { Text($0.name).tag(Optional($0.id)) }
                    }
                    HStack {
                        Button("⟲ 90°") { rotate(-.pi / 2) }
                        Button("⟲ 1°") { rotate(-.pi / 180) }
                        Button("⟳ 1°") { rotate(.pi / 180) }
                        Button("⟳ 90°") { rotate(.pi / 2) }
                    }
                    HStack {
                        Button("Snap to Neighbour") { snap(scan) }
                        Button("Reset") { store.update(scanID) { s in
                            if let i = s.rooms.firstIndex(where: { $0.id == selected }) { s.rooms[i].alignOffset = .zero; s.rooms[i].alignRotation = 0 }
                        } }
                    }
                    Text("Choose a room, then drag on the plan to slide it. Snap pulls it flush against the room next to it.")
                        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .buttonStyle(.bordered)
                .padding()
            }
            .scanErrors(store)
            .navigationTitle("Line Up Rooms")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { if selected == nil { selected = scan.rooms.last?.id } }
        }
    }

    /// The preview project, with the unfinished finger drag applied to the selected room.
    private func preview(_ scan: ScanBundle, applyLiveDrag: Bool = true) -> HouseProject {
        var copy = scan
        if applyLiveDrag, let i = copy.rooms.firstIndex(where: { $0.id == selected }) {
            copy.rooms[i].alignOffset = copy.rooms[i].alignOffset + liveDrag
        }
        return copy.previewProject
    }

    /// Imported rooms get new ids; find the one that came from the selected scan room.
    private func selectedRoomID(in project: HouseProject, scan: ScanBundle) -> UUID? {
        project.allRooms.first { $0.scanRoomID == selected }?.id
    }

    private func rotate(_ angle: Double) {
        store.update(scanID) { s in
            if let i = s.rooms.firstIndex(where: { $0.id == selected }) { s.rooms[i].alignRotation += angle }
        }
    }

    private func snap(_ scan: ScanBundle) {
        let project = scan.previewProject
        guard let roomID = selectedRoomID(in: project, scan: scan) else { return }
        let nudge = project.snapAdjustment(forRoom: roomID, tolerance: 1.0)
        store.update(scanID) { s in
            if let i = s.rooms.firstIndex(where: { $0.id == selected }) { s.rooms[i].alignOffset = s.rooms[i].alignOffset + nudge }
        }
    }
}
