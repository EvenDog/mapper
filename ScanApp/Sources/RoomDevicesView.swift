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
    /// A marker being dragged, and where it is right now. It is only saved when the finger lifts.
    @State private var move: (id: UUID, position: Point3)?

    /// How close (in screen points) a touch must be to a marker to count as touching it.
    private let grabDistance: CGFloat = 28

    var body: some View {
        if let scan = store.scan(scanID), let room = scan.rooms.first(where: { $0.id == roomID }) {
            let shown = roomWithLiveMove(room)
            let project = shown.previewProject
            VStack(spacing: 0) {
                // GeometryReader tells us the plan's size on screen, which we need to turn a touch into a plan position.
                GeometryReader { geometry in
                    PlanPreview(project: project, showWallLengths: false,
                                highlights: Set([move?.id, editing?.id].compactMap { $0 }), showDevices: true, showRoomLabels: false)
                        .contentShape(Rectangle())
                        .gesture(touches(room: room, project: project, size: geometry.size))
                }
                .frame(height: 320)
                .accessibilityElement()
                .accessibilityIdentifier("DevicePlan")
                List {
                    Section {
                        ForEach(room.devices ?? []) { device in
                            Button { editing = device } label: {
                                Label {
                                    VStack(alignment: .leading) {
                                        Text(device.name).foregroundStyle(.primary)
                                        Text(device.entityID.isEmpty ? "Not linked to Home Assistant yet" : device.entityID)
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                } icon: { Image(systemName: device.kind.sfSymbol) }
                            }
                        }
                        .onDelete { offsets in change { $0.remove(atOffsets: offsets) } }
                        if (room.devices ?? []).isEmpty { Text("No devices marked yet.").foregroundStyle(.secondary) }
                    } footer: {
                        Text("Tap the plan where a light, switch or plug is. Tap a marker to change it, or drag it to move it.")
                    }
                }
            }
            .navigationTitle("\(room.name) Devices")
            .navigationBarTitleDisplayMode(.inline)
            .scanErrors(store)
            .sheet(item: $editing) { device in
                // Entities linked to any other device in the house (every room), so the picker can flag repeats.
                let used = Set(scan.rooms.flatMap { $0.devices ?? [] }.filter { $0.id != device.id }.map(\.entityID)).subtracting([""])
                DeviceEditor(device: device, roomName: room.name, entitiesAlreadyUsed: used) { saved in
                    change { devices in
                        if let i = devices.firstIndex(where: { $0.id == saved.id }) { devices[i] = saved }
                    }
                } onDelete: {
                    change { $0.removeAll { $0.id == device.id } }
                }
            }
        } else {
            ContentUnavailableView("Room not found", systemImage: "questionmark.folder")
        }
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
    private func change(_ edit: (inout [ScanDevice]) -> Void) {
        store.update(scanID) { bundle in
            guard let i = bundle.rooms.firstIndex(where: { $0.id == roomID }) else { return }
            var devices = bundle.rooms[i].devices ?? []
            edit(&devices)
            bundle.rooms[i].devices = devices
        }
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
                } else {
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
        let kind = DeviceKind.ceilingLight
        let position = ScanImporter.scanPosition(ofPlanPoint: transform.toWorld(point), height: kind.defaultHeight, in: room, drawnAs: drawn)
        let device = ScanDevice(name: DeviceEditor.automaticName(kind, in: room.name), kind: kind, position: position)
        change { $0.append(device) }
        editing = device
    }
}

/// The sheet for one device: what kind it is, its name, and its Home Assistant entity ID.
private struct DeviceEditor: View {
    @State var device: ScanDevice
    let roomName: String
    let entitiesAlreadyUsed: Set<String>
    let onSave: (ScanDevice) -> Void
    let onDelete: () -> Void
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
                Section {
                    Button("Delete Device", role: .destructive) { onDelete(); dismiss() }
                }
            }
            .navigationTitle("Device")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { onSave(device); dismiss() } }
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
