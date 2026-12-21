// HouseView.swift
// One house scan: a combined top-down view of all its rooms, the room list (rename, delete,
// line up), the button that starts scanning, and sharing the finished file to the Mac.

import MapperCore
import RoomPlan
import SwiftUI

struct HouseView: View {
    let scanID: UUID
    @EnvironmentObject private var store: ScanStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var overviewMode: Bool?
    @State private var inspected: UUID?
    @State private var historyRoom: UUID?
    @State private var deleting: ScanRoom?
    @State private var preparing = false
    @State private var original: ScanRoom?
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
                    Section {
                        HouseOverview(scan: scan, expand: { overviewMode = $0 }, inspect: { inspected = $0 })
                            .id(store.modified[scan.id])
                            .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                    }
                    if scan.rooms.count > 1 {
                        Section {
                            if store.canUndoAlignment(scanID) {
                                Label("Aligned automatically using a doorway and its wall.", systemImage: "checkmark.circle")
                                Button("Undo Automatic Alignment") { store.undoAlignment(scanID) }
                            } else if needsAlignment(scan) {
                                Label("Check placement across separate sessions.", systemImage: "square.2.layers.3d")
                                    .font(.callout).foregroundStyle(.secondary)
                            }
                            NavigationLink("Line Up Rooms") { AlignView(scanID: scanID) }
                        }
                    }
                }
                Section("Rooms") {
                    ForEach(scan.rooms) { room in
                        HStack(spacing: 8) {
                            if !typeSize.isAccessibilitySize {
                                PlanPreview(project: room.previewProject, showWallLengths: false, showRoomLabels: false)
                                    .frame(width: 56, height: 54).clipShape(RoundedRectangle(cornerRadius: 10))
                                    .accessibilityHidden(true).onTapGesture { inspected = room.id }
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Button(room.name) {
                                    inspected = room.id
                                }.buttonStyle(.borderless).font(.headline).tint(.primary)
                                let deviceCount = room.devices?.count ?? 0
                                Text("\(room.surfaces.filter { $0.category == .wall }.count) walls, \(room.objects.count) objects"
                                     + (deviceCount == 0 ? "" : ", \(deviceCount) \(deviceCount == 1 ? "device" : "devices")"))
                                    .font(.caption).foregroundStyle(.secondary)
                                let quality = room.quality
                                Text("Quality · \(quality.score)/100 · \(quality.rating)")
                                    .font(.caption).foregroundStyle(quality.score >= 90 ? Color.secondary : Color.orange)
                            }
                            Spacer(minLength: 0)
                            Button { markingDevices = room.id } label: { Image(systemName: "lightbulb").frame(width: 40, height: 44) }
                                .buttonStyle(.borderless).accessibilityLabel("Devices in \(room.name)")
                            Button { renameText = room.name; renaming = room.id } label: { Image(systemName: "pencil").frame(width: 40, height: 44) }.accessibilityLabel("Rename").buttonStyle(.borderless)
                        }
                        .contextMenu {
                            Button { historyRoom = room.id } label: { Label("Scan History", systemImage: "clock.arrow.circlepath") }
                            Button {
                                original = room
                                if RoomCaptureSession.isSupported { startCapture() } else { addSimulatedRoom() }
                            } label: {
                                Label(RoomCaptureSession.isSupported ? "Rescan Room" : "Simulate Rescan", systemImage: "viewfinder")
                            }
                        }
                    }
                    .onDelete { offsets in
                        if let i = offsets.first { deleting = scan.rooms[i] }
                    }
                    if scan.rooms.isEmpty { Text("No rooms scanned yet.").foregroundStyle(.secondary) }
                    else { Text("Touch and hold a room to rescan or view Scan History.").font(.footnote).foregroundStyle(.secondary) }
                }
                if scan.rooms.isEmpty {
                    Section("Before you scan") { ScanTips() }
                }
                if !scan.rooms.isEmpty {
                    Section("Share and export") {
                        NavigationLink("Check House") {
                            let project = scan.previewProject
                            List { HouseChecks(project: project, issues: project.floors[0].scanChecks()) }
                                .navigationTitle("Check House")
                        }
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
            .scrollContentBackground(.hidden)
            .background(ScanBackdrop())
            .navigationTitle(scan.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !scan.rooms.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        ShareLink(item: store.fileURL(for: scan)) { Image(systemName: "square.and.arrow.up") }
                            .accessibilityLabel("Share scan")
                    }
                }
            }
            .navigationDestination(item: $overviewMode) { threeD in
                ScanInspector(project: scan.previewProject, startIn3D: threeD, scanID: scanID)
            }
            .navigationDestination(item: $inspected) { id in
                if let room = scan.rooms.first(where: { $0.id == id }) {
                    ScanInspector(project: room.previewProject, scanID: scanID)
                }
            }
            .navigationDestination(item: $historyRoom) { id in
                if let room = scan.rooms.first(where: { $0.id == id }) { ScanHistoryView(scanID: scanID, room: room) }
            }
            .navigationDestination(item: $markingDevices) { id in
                RoomDevicesView(scanID: scanID, roomID: id)
            }
            .safeAreaInset(edge: .bottom) {
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout(spacing: 10))
                layout {
                    Button {
                        original = nil
                        if RoomCaptureSession.isSupported {
                            if scan.rooms.isEmpty { startCapture() } else { preparing = true }
                        } else { addSimulatedRoom() }
                    } label: {
                        Label(RoomCaptureSession.isSupported ? (scan.rooms.isEmpty ? "Scan First Room" : "Scan Room") : "Simulate",
                              systemImage: RoomCaptureSession.isSupported ? "viewfinder" : "wand.and.stars")
                            .frame(maxWidth: .infinity, minHeight: 27)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityLabel(RoomCaptureSession.isSupported ? (scan.rooms.isEmpty ? "Scan First Room" : "Scan Room") : "Add Simulated Room")
                    if !scan.rooms.isEmpty {
                        Button { sendingToMac = true } label: {
                            Label("Send to Mac", systemImage: "laptopcomputer.and.arrow.down")
                                .frame(maxWidth: .infinity, minHeight: 27)
                        }.buttonStyle(.bordered)
                    }
                }.font(.subheadline.bold()).minimumScaleFactor(0.83).controlSize(.large)
                    .buttonBorderShape(.capsule).padding(12).background(.ultraThinMaterial)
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
            } message: { Text("Permanently remove \($0.name) and its scan history?") }
            .sheet(isPresented: $sendingToMac) {
                SendToMacView(scan: scan, fileURL: store.fileURL(for: scan))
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
                ReviewSheet(room: room, suggestedName: room.name, existingNames: scan.rooms.map(\.name), simulated: true, original: original) { decision in
                    if case .save(let saved, let next) = decision {
                        guard store.saveCapture(saved, in: scanID, replacing: original != nil, finished: next != .scanNextRoom) else { return }
                        sendAfterSaving = next == .sendToMac
                    }
                    simulated = nil
                }
            }
            .fullScreenCover(isPresented: $capturing, onDismiss: sendIfAsked) {
                NavigationStack { CaptureScreen(scanID: scanID, original: original) { sendAfterSaving = true } }.environmentObject(store)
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
        original = nil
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
        if original != nil { room.objects[0].confidence = .low }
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
        Label("Clutter is fine. After each room you can switch off anything that is not furniture.", systemImage: "shippingbox")
    }
}

/// Manual alignment: pick a room, then drag it and turn it until the plan looks right.
struct AlignView: View {
    let scanID: UUID
    @EnvironmentObject private var store: ScanStore
    @State private var selected: UUID?
    @State private var suggestions: [ScanPlacement] = []
    @State private var choice = 0
    @State private var noMatch = false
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
                        .allowsHitTesting(suggestions.isEmpty)
                }
                Divider()
                VStack(spacing: 10) {
                    if suggestions.isEmpty {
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
                        Button("Suggest Alignment") {
                            guard let selected else { return }
                            choice = 0
                            suggestions = scan.placements(for: selected)
                            noMatch = suggestions.isEmpty
                        }.disabled(selected == nil)
                        HStack {
                            Button("Snap to Neighbour") { snap(scan) }
                            Button("Reset") { store.update(scanID) { s in
                                if let i = s.rooms.firstIndex(where: { $0.id == selected }) { s.rooms[i].alignOffset = .zero; s.rooms[i].alignRotation = 0 }
                            } }
                        }
                        Text("Choose a room, then drag on the plan to slide it. Snap pulls it flush against the room next to it.")
                            .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    } else {
                        Text(suggestions[choice].label).font(.headline)
                        Text("Preview · Rooms scanned together move together. Check the doors and walls before applying.")
                            .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        Stepper("Option \(choice + 1) of \(suggestions.count)", value: $choice, in: 0...(suggestions.count - 1))
                        HStack {
                            Button("Cancel") { suggestions = [] }
                            Button("Apply Alignment") {
                                let proposed = suggestions[choice].rooms
                                if store.update(scanID, { $0.rooms = proposed }) { suggestions = [] }
                            }.buttonStyle(.borderedProminent)
                        }
                    }
                }
                .buttonStyle(.bordered)
                .padding()
            }
            .scanErrors(store)
            .alert("No matching rooms", isPresented: $noMatch) {
                Button("OK") {}
            } message: { Text("No separate scan matched these doors or walls without overlap. Drag a room close and try Snap to Neighbour.") }
            .navigationTitle("Line Up Rooms")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { if selected == nil { selected = scan.rooms.last?.id } }
        }
    }

    /// The preview project, with the unfinished finger drag applied to the selected room.
    private func preview(_ scan: ScanBundle, applyLiveDrag: Bool = true) -> HouseProject {
        var copy = scan
        if suggestions.indices.contains(choice) { copy.rooms = suggestions[choice].rooms }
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


private struct HouseOverview: View {
    @State private var project: HouseProject
    @State private var threeD = true
    @State private var reset = 0
    @AppStorage("metric") private var metric = defaultMetric
    let expand: (Bool) -> Void
    let inspect: (UUID) -> Void

    init(scan: ScanBundle, expand: @escaping (Bool) -> Void, inspect: @escaping (UUID) -> Void) {
        self.expand = expand
        _project = State(initialValue: scan.previewProject)
        self.inspect = inspect
    }

    var body: some View {
        VStack(spacing: 8) {
            Picker("Overview", selection: $threeD) {
                Text("2D Plan").tag(false)
                Text("3D Model").tag(true)
            }.pickerStyle(.segmented).frame(maxWidth: 240).padding(.top, 12)
            GeometryReader { geo in
                if threeD {
                    ModelPreview(project: project, size: geo.size, transparent: true, onRoom: inspect)
                        .id(reset).accessibilityLabel("Interactive house model")
                } else {
                    PlanPreview(project: project, showWallLengths: false, showDevices: true)
                        .contentShape(Rectangle())
                        .accessibilityIdentifier("DashboardPlan")
                        .onTapGesture { point in
                            guard let transform = PlanPreview.fit(project, in: geo.size),
                                  let room = project.roomID(at: transform.toWorld(point)),
                                  let original = project.room(room)?.scanRoomID else { return }
                            inspect(original)
                        }
                }
            }.frame(height: 226)
            .background(RadialGradient(colors: [.teal.opacity(0.24), .clear], center: .center, startRadius: 8, endRadius: 190))
            .clipped()
            .overlay(alignment: .bottomTrailing) {
                HStack(spacing: 6) {
                    if threeD {
                        Button { reset += 1 } label: { Image(systemName: "arrow.counterclockwise").frame(width: 44, height: 44) }
                            .background(.regularMaterial, in: Circle()).accessibilityLabel("Reset house view")
                    }
                    Button { expand(threeD) } label: { Image(systemName: "arrow.up.left.and.arrow.down.right").frame(width: 44, height: 44) }
                        .background(.regularMaterial, in: Circle()).accessibilityLabel("Explore in 2D and 3D")
                }.buttonStyle(.borderless).foregroundStyle(.primary).padding(8)
            }
            let area = project.allRooms.reduce(0) { $0 + $1.area }
            HStack {
                Label("\(project.allRooms.count)", systemImage: "square.grid.2x2")
                    .accessibilityLabel("\(project.allRooms.count) rooms")
                Spacer()
                Text(LengthFormatter.area(area, units: metric ? .metric : .imperial))
                Spacer()
                Label("\(project.devices.count)", systemImage: "lightbulb")
                    .accessibilityLabel("\(project.devices.count) devices")
            }.font(.subheadline.weight(.semibold)).monospacedDigit().padding(.horizontal, 16).padding(.bottom, 12)
        }.scanCard()
    }
}

private struct ScanHistoryView: View {
    let scanID: UUID
    let room: ScanRoom
    @EnvironmentObject private var store: ScanStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage("metric") private var metric = defaultMetric
    @State private var history: [ScanStore.Revision] = []
    @State private var selected = 0
    @State private var confirm = false
    @State private var failure: String?

    var body: some View {
        List {
            if let failure {
                Text(failure)
            } else if history.isEmpty {
                ContentUnavailableView("No earlier captures", systemImage: "clock.arrow.circlepath",
                    description: Text("The last five captures are kept on this device when you replace a room."))
            } else if let restored = room.restoring(history[selected].room) {
                Section(room.name) {
                    Picker("Replaced on", selection: $selected) {
                        ForEach(history.indices, id: \.self) { i in
                            Text(history[i].replacedAt.formatted(date: .abbreviated, time: .standard)).tag(i)
                        }
                    }
                    plan(room, "Current")
                    plan(restored, "Earlier")
                }
                Section {
                    Button("Restore Capture") { confirm = true }
                } footer: {
                    Text("Keeps the current name, placement and device markers. The last five captures stay on this device.")
                }
            }
        }
        .navigationTitle("Scan History")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            do { history = try store.revisions(scanID, room.id) }
            catch { failure = "Couldn’t read scan history. \(error.localizedDescription)" }
        }
        .alert("Restore this capture?", isPresented: $confirm) {
            Button("Restore") {
                guard let restored = room.restoring(history[selected].room) else { return }
                if store.saveCapture(restored, in: scanID, replacing: true, finished: true) { dismiss() }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("The current capture will be saved in Scan History.") }
        .scanErrors(store)
    }

    private func plan(_ capture: ScanRoom, _ title: String) -> some View {
        let project = capture.previewProject
        let area = LengthFormatter.area(project.allRooms.first?.area ?? 0, units: metric ? .metric : .imperial)
        return VStack {
            LabeledContent(title, value: "\(area) · \(capture.quality.score)/100").font(.subheadline.bold())
            PlanPreview(project: project, showWallLengths: false, showDevices: true).frame(height: 150)
        }
    }
}

struct HouseChecks: View {
    let project: HouseProject
    let issues: [HouseScanIssue]

    var body: some View {
        if issues.isEmpty {
            Label("No layout issues detected", systemImage: "checkmark.circle").foregroundStyle(.green)
        } else {
            Section("Check the layout · \(issues.count)") {
                ForEach(issues.indices, id: \.self) { i in
                    let issue = issues[i]
                    NavigationLink {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(issue.title).font(.headline)
                            Text(issue.advice)
                            PlanPreview(project: project, showWallLengths: false, highlights: issue.highlights)
                            NavigationLink("Explore in 2D and 3D") {
                                ScanInspector(project: project, highlights: issue.highlights)
                            }
                        }.padding().navigationTitle("House Check")
                    } label: {
                        Label(issue.title, systemImage: "exclamationmark.triangle").font(.callout)
                    }
                }
            }
        }
    }
}
