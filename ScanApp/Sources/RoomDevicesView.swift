// RoomDevicesView.swift
// Marks smart-home devices (lights, switches, plugs) on a scanned room's plan: tap the plan to
// add one, tap a marker to change it, drag a marker to move it. The devices are saved inside the
// scan, so the Mac starts with them already placed.

import MapperCore
import MapperRender
import SwiftUI

struct RoomDevicesView: View {
    let scanID: UUID
    let roomID: UUID
    @EnvironmentObject private var store: ScanStore
    /// The device whose details sheet is open.
    @State private var editing: ScanDevice?
    @AppStorage("recentScanDevices") private var recent = ""
    @State private var placing: DeviceKind?
    @State private var showPalette = false
    @State private var history: [[ScanDevice]] = []

    /// A marker being dragged, and where it is right now. It is only saved when the finger lifts.
    @State private var move: (id: UUID, position: Point3)?

    /// How close (in screen points) a touch must be to a marker to count as touching it.
    private let grabDistance: CGFloat = 28

    var body: some View {
        if let scan = store.scan(scanID), let room = scan.rooms.first(where: { $0.id == roomID }) {
            let shown = roomWithLiveMove(room)
            let project = shown.previewProject
            let devices = room.devices ?? []
            VStack(spacing: 0) {
                // GeometryReader tells us the plan's size on screen, which we need to turn a touch into a plan position.
                GeometryReader { geometry in
                    PlanPreview(project: project, showWallLengths: false,
                                highlights: Set([move?.id, editing?.id].compactMap { $0 }), showDevices: true, showRoomLabels: false)
                        .contentShape(Rectangle())
                        .gesture(touches(room: room, project: project, size: geometry.size))
                }
                .frame(minHeight: 125, idealHeight: 310, maxHeight: 340)
                .clipShape(RoundedRectangle(cornerRadius: 22))
                .padding(.horizontal)
                .accessibilityElement()
                .accessibilityIdentifier("DevicePlan")
                placementBar
                List {
                    Section {
                        ForEach(devices) { device in
                            Button { editing = device } label: {
                                HStack(spacing: 12) {
                                    DeviceBadge(kind: device.kind)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(device.name).foregroundStyle(.primary)
                                        Label(device.entityID.isEmpty ? "Unlinked" : device.entityID,
                                              systemImage: device.entityID.isEmpty ? "link.badge.plus" : "link")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                                }
                            }.buttonStyle(.plain)
                        }
                        .onDelete { offsets in change { $0.remove(atOffsets: offsets) } }
                        if devices.isEmpty {
                            Label("Tap the plan to add your first device.", systemImage: "hand.tap")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    } header: {
                        HStack {
                            Text("Devices · \(devices.count)")
                            Spacer()
                            Text("\(devices.filter { !$0.entityID.isEmpty }.count) linked")
                        }
                    }
                }
                .frame(minHeight: 110)
                .contentMargins(.top, 8, for: .scrollContent)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("\(room.name) Devices")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Undo", systemImage: "arrow.uturn.backward") {
                        guard let previous = history.last else { return }
                        if change(record: false, { $0 = previous }) { history.removeLast() }
                    }.disabled(history.isEmpty)
                }
            }
            .sensoryFeedback(.selection, trigger: placing)
            .sensoryFeedback(.impact, trigger: devices.count) { $1 > $0 }
            .sheet(isPresented: $showPalette) {
                DevicePalette { placing = $0 }
                    .presentationDetents([.medium, .large])
            }
            .scanErrors(store)
            .sheet(item: $editing) { device in
                // Entities linked to any other device in the house (every room), so the picker can flag repeats.
                let used = Set(scan.rooms.flatMap { $0.devices ?? [] }.filter { $0.id != device.id }.map(\.entityID)).subtracting([""])
                DeviceEditor(device: device, isNew: !devices.contains { $0.id == device.id }, roomName: room.name, entitiesAlreadyUsed: used) { saved in
                    let success = change { list in
                        if let i = list.firstIndex(where: { $0.id == saved.id }) { list[i] = saved }
                        else { list.append(saved) }
                    }
                    if success { remember(saved.kind) }
                    return success
                } onDelete: {
                    change { $0.removeAll { $0.id == device.id } }
                }
            }
        } else {
            ContentUnavailableView("Room not found", systemImage: "questionmark.folder")
        }
    }

    private var shortcuts: [DeviceKind] {
        var kinds = recent.split(separator: ",").compactMap { DeviceKind(rawValue: String($0)) }
        for kind in [DeviceKind.ceilingLight, .wallSwitch, .plug, .motionSensor, .camera] where !kinds.contains(kind) {
            kinds.append(kind)
        }
        return kinds
    }

    private var placementBar: some View {
        VStack(spacing: 10) {
            if let placing {
                HStack {
                    DeviceBadge(kind: placing)
                    Text("Tap to place · \(placing.label)").font(.subheadline.weight(.medium))
                    Spacer()
                    Button("Finish placing") { self.placing = nil }.buttonStyle(.borderedProminent)
                }.padding(.horizontal)
            } else {
                HStack(spacing: 10) {
                    Button { showPalette = true } label: {
                        Label("All", systemImage: "square.grid.2x2.fill").frame(minHeight: 34)
                    }.buttonStyle(.borderedProminent).accessibilityLabel("All device types")
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(shortcuts, id: \.self) { kind in
                                Button { placing = kind } label: {
                                    HStack(spacing: 6) {
                                        DeviceBadge(kind: kind)
                                        Text(kind.label).font(.subheadline.weight(.medium))
                                    }
                                    .padding(5).padding(.trailing, 7)
                                    .background(.background, in: Capsule())
                                }.buttonStyle(.plain).accessibilityLabel("Place \(kind.label)")
                            }
                        }
                    }.scrollIndicators(.hidden)
                }.padding(.leading)
            }
            Text(placing == nil ? "Choose a type to place several devices." : "Tap each location, then finish placing.")
                .font(.caption).foregroundStyle(.secondary)
            Text("Tap a marker to edit or drag to move.")
                .font(.caption).foregroundStyle(.secondary).padding(.top, -6)
        }.padding(.top, 12)
    }

    private func remember(_ kind: DeviceKind) {
        recent = recent.remembering(kind)
    }

    /// The room as it should be drawn: the saved room, with the marker being dragged shown at the finger.
    private func roomWithLiveMove(_ room: ScanRoom) -> ScanRoom {
        var shown = room
        if let move, let i = shown.devices?.firstIndex(where: { $0.id == move.id }) {
            shown.devices?[i].position = move.position
        }
        return shown
    }

    /// Saves a change to this room's list of devices.
    @discardableResult
    private func change(record: Bool = true, _ edit: (inout [ScanDevice]) -> Void) -> Bool {
        var previous: [ScanDevice] = []
        let saved = store.update(scanID) { bundle in
            guard let i = bundle.rooms.firstIndex(where: { $0.id == roomID }) else { return }
            var devices = bundle.rooms[i].devices ?? []
            previous = devices
            edit(&devices)
            bundle.rooms[i].devices = devices
        }
        if saved && record {
            history.append(previous)
            if history.count > 30 { history.removeFirst() }
        }
        return saved
    }

    /// One gesture handles everything on the plan: a tap adds or opens a device, a drag from a marker moves it.
    /// `DragGesture(minimumDistance: 0)` reports touches straight away, so it can tell taps and drags apart itself.
    private func touches(room: ScanRoom, project: HouseProject, size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard let transform = PlanPreview.fit(project, in: size), let drawn = project.floors[0].rooms.first,
                      hypot(value.translation.width, value.translation.height) > 8,
                      let id = move?.id ?? device(near: value.startLocation, project: project, transform: transform),
                      let device = room.devices?.first(where: { $0.id == id }) else { return }
                var position = ScanImporter.scanPosition(ofPlanPoint: transform.toWorld(value.location), height: 0, in: room, drawnAs: drawn)
                position.y = device.position.y      // moving across the plan never changes the height
                move = (id, position)
            }
            .onEnded { value in
                if let finished = move {
                    change { devices in
                        if let i = devices.firstIndex(where: { $0.id == finished.id }) { devices[i].position = finished.position }
                    }
                    move = nil
                } else if hypot(value.translation.width, value.translation.height) <= 8 {
                    tap(at: value.location, room: room, project: project, size: size)
                }
            }
    }

    /// The id of the device whose marker is under a touch, if any.
    private func device(near point: CGPoint, project: HouseProject, transform: PlanTransform) -> UUID? {
        let distances = project.devices.compactMap { device -> (id: UUID, distance: CGFloat)? in
            guard let world = project.worldPosition(of: device) else { return nil }
            let marker = transform.toView(Point2(world.x, world.z))
            return (device.id, hypot(marker.x - point.x, marker.y - point.y))
        }
        return distances.filter { $0.distance <= grabDistance }.min { $0.distance < $1.distance }?.id
    }

    /// A tap on a marker opens it; a tap anywhere else adds a new device there and opens that.
    private func tap(at point: CGPoint, room: ScanRoom, project: HouseProject, size: CGSize) {
        guard let transform = PlanPreview.fit(project, in: size), let drawn = project.floors[0].rooms.first else { return }
        if let id = device(near: point, project: project, transform: transform) {
            editing = room.devices?.first { $0.id == id }
            return
        }
        let kind = placing ?? .ceilingLight
        let position = ScanImporter.scanPosition(ofPlanPoint: transform.toWorld(point), height: kind.defaultHeight, in: room, drawnAs: drawn)
        let device = ScanDevice(name: DeviceEditor.automaticName(kind, in: room.name), kind: kind, position: position)
        if placing != nil {
            if change({ $0.append(device) }) { remember(kind) }
        } else {
            editing = device
        }
    }
}

/// The sheet for one device: what kind it is, its name, and its Home Assistant entity ID.
struct DeviceEditor: View {
    @State var device: ScanDevice
    let isNew: Bool
    let roomName: String
    let entitiesAlreadyUsed: Set<String>
    let onSave: (ScanDevice) -> Bool
    var onDelete: (() -> Void)? = nil
    @EnvironmentObject private var store: ScanStore
    @Environment(\.dismiss) private var dismiss

    /// The name a device gets until you type your own, e.g. "Kitchen Ceiling Light".
    static func automaticName(_ kind: DeviceKind, in roomName: String) -> String { "\(roomName) \(kind.label)" }

    var body: some View {
        NavigationStack {
            Form {
                Section("Kind") {
                    // A drop-down rather than a long list: there are over twenty kinds, grouped by family.
                    Picker("Kind", selection: $device.kind) {
                        ForEach(DeviceGroup.allCases, id: \.self) { group in
                            Section(group.rawValue) {
                                ForEach(DeviceKind.allCases.filter { $0.group == group }, id: \.self) { kind in
                                    Label(kind.label, systemImage: kind.sfSymbol).tag(kind)
                                }
                            }
                        }
                    }
                    .pickerStyle(.menu).accessibilityIdentifier("DeviceKind")
                }
                Section("Name") {
                    TextField("Name", text: $device.name)
                }
                Section {
                    NavigationLink {
                        EntityPickerView(entityID: $device.entityID, kind: device.kind, alreadyUsed: entitiesAlreadyUsed) { entity in
                            // Take Home Assistant's name too, unless a name was typed by hand.
                            if device.name == Self.automaticName(device.kind, in: roomName) { device.name = entity.name }
                        }
                    } label: { Label("Choose from Home Assistant", systemImage: "list.bullet") }
                    TextField("\(device.kind.allowedDomains[0]).kitchen", text: $device.entityID)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.asciiCapable)
                } header: {
                    Text("Home Assistant entity ID")
                } footer: {
                    Text("Optional. This is Home Assistant's own name for the device. Pick it from your real devices, type it, or fill it in later on the Mac.")
                }
                if !isNew, let onDelete {
                    Section {
                        Button("Delete Device", role: .destructive) { onDelete(); dismiss() }
                    }
                }
            }
            .scanErrors(store)
            .navigationTitle("Device")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { if onSave(device) { dismiss() } } }
            }
            .onChange(of: device.kind) { old, new in
                // Keep the automatic name in step with the kind, but never overwrite a name that was typed.
                if device.name == Self.automaticName(old, in: roomName) { device.name = Self.automaticName(new, in: roomName) }
                // A device placed on the flat plan sits at the usual height for its kind (a switch is lower than a ceiling light).
                if !device.positionWasMeasured { device.position.y += new.defaultHeight - old.defaultHeight }
            }
        }
    }
}

extension String {
    /// Most recent four device kinds shared by live capture and the room plan.
    func remembering(_ kind: DeviceKind) -> String {
        let previous = split(separator: ",").map(String.init).filter { $0 != kind.rawValue }
        return ([kind.rawValue] + previous.prefix(3)).joined(separator: ",")
    }
}

struct DeviceBadge: View {
    let kind: DeviceKind
    var body: some View {
        let color = kind.group.color
        Image(systemName: kind.sfSymbol)
            .font(.body.weight(.medium))
            .foregroundStyle(.black.opacity(0.8))
            .frame(width: 34, height: 34)
            .background(Color(red: color.r, green: color.g, blue: color.b), in: Circle())
    }
}

private struct DevicePalette: View {
    let select: (DeviceKind) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        let matches = DeviceKind.allCases.filter {
            search.isEmpty || $0.label.localizedCaseInsensitiveContains(search)
                || $0.group.rawValue.localizedCaseInsensitiveContains(search)
        }
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 148), spacing: 10)], spacing: 10) {
                    ForEach(DeviceGroup.allCases, id: \.self) { group in
                        let kinds = matches.filter { $0.group == group }
                        if !kinds.isEmpty {
                            Section {
                                ForEach(kinds, id: \.self) { kind in
                                    Button {
                                        select(kind)
                                        dismiss()
                                    } label: {
                                        HStack {
                                            DeviceBadge(kind: kind)
                                            Text(kind.label).font(.subheadline.weight(.medium))
                                                .multilineTextAlignment(.leading)
                                        }
                                        .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                                        .padding(8)
                                        .background(.background, in: RoundedRectangle(cornerRadius: 16))
                                    }.buttonStyle(.plain).accessibilityLabel(kind.label)
                                }
                            } header: {
                                Text(group.rawValue).font(.headline)
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
                            }
                        }
                    }
                }.padding(.horizontal)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .overlay { if matches.isEmpty { ContentUnavailableView.search(text: search) } }
            .navigationTitle("Place Devices").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find a device type")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }
}

/// Keep the inspector's camera intact while previewing a move in the source room's coordinates.
struct DeviceMoveSheet: View {
    let room: ScanRoom
    let device: ScanDevice
    let save: (ScanDevice) -> Bool
    @EnvironmentObject private var store: ScanStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage("metric") private var metric = defaultMetric
    @State private var project: HouseProject
    @State private var touched: Point2?
    @State private var target: Point2?
    @State private var outside = false
    @State private var snap = true
    @State private var onWall = false

    init(room: ScanRoom, device: ScanDevice, save: @escaping (ScanDevice) -> Bool) {
        self.room = room
        self.device = device
        self.save = save
        _project = State(initialValue: room.previewProject)
    }

    var body: some View {
        NavigationStack {
            if let drawn = project.allRooms.first,
               let index = project.devices.firstIndex(where: { $0.id == device.id }) {
                let start = drawn.toWorld(project.devices[index].position)
                let distance = start.distance(to: target ?? start)
                VStack(spacing: 16) {
                    HStack {
                        DeviceBadge(kind: device.kind)
                        VStack(alignment: .leading) {
                            Text(device.name).font(.headline)
                            Text(room.name).font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Reset") { touched = nil; target = nil; outside = false; onWall = false }
                            .disabled(target == nil && !outside)
                    }
                    GeometryReader { geo in
                        PlanPreview(project: preview(drawn, index), showWallLengths: false,
                                    highlights: [device.id], showDevices: true, showRoomLabels: false)
                            .contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                                guard let fit = PlanPreview.fit(project, in: geo.size) else { return }
                                place(fit.toWorld(value.location), in: drawn)
                            })
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 18))
                    .accessibilityElement()
                    .accessibilityIdentifier("MovePlan")
                    Text(outside ? "Choose a spot inside this room." :
                            target == nil ? "Tap or drag on the plan to reposition." :
                            LengthFormatter.string(distance, units: metric ? .metric : .imperial)
                            + (onWall ? " away · On wall" : " from original position"))
                        .font(.subheadline.weight(.medium)).monospacedDigit()
                    Toggle("Snap to nearby walls", isOn: $snap)
                        .onChange(of: snap) { if let touched { place(touched, in: drawn) } }
                    Text("Moving keeps the device’s height and Home Assistant link.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding()
                .navigationTitle("Move Device").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save Move") {
                            guard let target else { return }
                            var updated = device
                            let spot = ScanImporter.scanPosition(ofPlanPoint: target, height: 0, in: room, drawnAs: drawn)
                            updated.position.x = spot.x
                            updated.position.z = spot.z
                            if save(updated) { dismiss() }
                        }.disabled(outside || distance < 0.001)
                    }
                }
                .sensoryFeedback(.selection, trigger: onWall)
                .scanErrors(store)
            } else {
                ContentUnavailableView("Room plan unavailable", systemImage: "square.dashed")
            }
        }
    }

    private func preview(_ drawn: Room, _ index: Int) -> HouseProject {
        var copy = project
        if let target { copy.devices[index].position = drawn.toLocal(target) }
        return copy
    }

    private func place(_ point: Point2, in drawn: Room) {
        touched = point
        let local = drawn.toLocal(point)
        var nearest: Point2?
        var limit = 0.15
        if snap {
            for wall in drawn.walls where !wall.isOpenEdge {
                let edge = wall.end - wall.start
                guard edge.dot(edge) > 0 else { continue }
                let fraction = (local - wall.start).dot(edge) / edge.dot(edge)
                let candidate = wall.start + edge * min(1, max(0, fraction))
                let distance = candidate.distance(to: local)
                if distance < limit { nearest = candidate; limit = distance }
            }
        }
        onWall = nearest != nil
        outside = !onWall && drawn.hasClosedPerimeter && !polygonContains(drawn.floorPolygon, local)
        if !outside { target = drawn.toWorld(nearest ?? local) }
    }
}
