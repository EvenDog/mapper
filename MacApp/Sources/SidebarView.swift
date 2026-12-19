// SidebarView.swift
// The list on the left: rooms, devices, and saved dashboard views. Each room opens to show what is
// in it, grouped by kind (doors, windows, openings, furniture, devices, zones, closets, walls).
// Clicking a row selects that item everywhere (canvas, 3D view and inspector).

import MapperCore
import SwiftUI

struct SidebarView: View {
    @ObservedObject var model: EditorModel
    @ObservedObject var document: HouseDocument
    @EnvironmentObject private var homeAssistant: HomeAssistantStore

    var body: some View {
        // The List's selection is linked to the editor's selection in both directions.
        List(selection: Binding(get: { model.selection }, set: { model.select($0) })) {
            // With several floors the list shows the floor chosen in the title bar's "Showing" menu.
            let project = document.project
            let floorIndex = min(model.floorIndex, project.floors.count - 1), hasFloors = project.floors.count > 1
            Section(hasFloors ? "Rooms on \(project.floors[floorIndex].name)" : "Rooms") {
                // Closets are listed under the room they belong to, not as rooms of their own.
                let floorRooms = project.floors[floorIndex].rooms
                ForEach(floorRooms.filter { room in !floorRooms.contains { $0.id == room.parentRoomID } }) { room in
                    roomRow(room, closets: floorRooms.filter { $0.parentRoomID == room.id })
                }
                if floorRooms.isEmpty {
                    Text("No rooms yet").foregroundStyle(.secondary)
                }
            }
            Section(hasFloors ? "Devices on \(project.floors[floorIndex].name)" : "Devices") {
                ForEach(hasFloors ? project.devices(in: project.scope(forFloor: floorIndex)) : project.devices) { device in
                    deviceRow(device)
                }
                if document.project.devices.isEmpty {
                    Text("No devices yet").foregroundStyle(.secondary)
                }
            }
            Section("Dashboard Views") {
                ForEach(document.project.views) { view in
                    Label(view.name, systemImage: view.mode == .plan2D ? "map" : "cube")
                        .tag(Selection.view(view.id))
                }
                if document.project.views.isEmpty {
                    Text("No views yet").foregroundStyle(.secondary)
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            HStack {
                Menu {
                    Button("Room") { model.addRoomBesideHouse() }
                    // A closet is added by clicking the wall it goes against, so these switch to the 2D plan.
                    Menu("Closet") {
                        Section("Inside the room") {
                            Button("Reach-In Closet") { model.tool = .addCloset(inside: true, walkIn: false); model.showPlan() }
                            Button("Walk-In Closet") { model.tool = .addCloset(inside: true, walkIn: true); model.showPlan() }
                        }
                        Section("Behind a wall") {
                            Button("Reach-In Closet") { model.tool = .addCloset(inside: false, walkIn: false); model.showPlan() }
                            Button("Walk-In Closet") { model.tool = .addCloset(inside: false, walkIn: true); model.showPlan() }
                        }
                    }
                    Button("Floor…") { model.promptForNewFloor() }
                    Divider()
                    // "The whole house" is the floor being shown, once there is more than one.
                    let floorScope = model.project.scope(forFloor: model.floorIndex)
                    let whole = model.project.floors.count > 1 ? model.project.name(of: floorScope) : "Whole House"
                    Button("View of \(whole) (3D)") { model.addView(scope: floorScope, mode: .dollhouse3D) }
                    Button("View of \(whole) (2D plan)") { model.addView(scope: floorScope, mode: .plan2D) }
                    if let roomID = model.contextRoomID {
                        Button("View of Selected Room (3D)") { model.addView(scope: .room(roomID), mode: .dollhouse3D) }
                        Button("View of Selected Room (2D plan)") { model.addView(scope: .room(roomID), mode: .plan2D) }
                    }
                } label: { Label("Add", systemImage: "plus") }
                .menuStyle(.borderlessButton)
                .fixedSize()
                Spacer()
            }
            .padding(8)
            .background(.bar)
        }
    }

    // MARK: Rows

    /// The groups the user has clicked to fold or unfold, as "room id + group name". Groups start open,
    /// so opening a room shows what is in it at once; only "Walls" starts folded, being the longest and least used.
    @State private var flippedGroups: Set<String> = []

    /// One room: its name, and under it everything in the room, then its closets.
    private func roomRow(_ room: Room, closets: [Room]) -> some View {
        DisclosureGroup {
            elementGroups(of: room)
            group("Closets", count: closets.count, in: room) {
                ForEach(closets) { closet in
                    DisclosureGroup { elementGroups(of: closet) } label: { Label(closet.name, systemImage: "cabinet") }
                        .tag(Selection.room(closet.id))
                }
            }
            group("Walls", count: room.walls.count, in: room) { wallRows(of: room) }
        } label: {
            // A room's icon shows its type (a bed for a bedroom…) when it has one.
            Label(room.name, systemImage: room.isCloset ? "cabinet" : room.resolvedType?.sfSymbol ?? "square.split.bottomrightquarter")
        }
        .tag(Selection.room(room.id))
        .contextMenu {
            Button("Show Only This Room") { model.scope = .room(room.id); model.planTransform = nil }
            Button("Add Dashboard View of This Room") { model.addView(scope: .room(room.id), mode: .dollhouse3D) }
        }
    }

    /// Everything in one room (or closet) except its closets, grouped by kind. Empty groups are left out.
    @ViewBuilder private func elementGroups(of room: Room) -> some View {
        let openings = room.walls.flatMap(\.openings)
        let doors = openings.filter { $0.kind == .door }, windows = openings.filter { $0.kind == .window }
        let others = openings.filter { $0.kind == .opening }
        let devices = document.project.devices.filter { document.project.deviceRoomID($0) == room.id }
        group("Doors", count: doors.count, in: room) { openingRows(doors, systemImage: "door.left.hand.closed") }
        group("Windows", count: windows.count, in: room) { openingRows(windows, systemImage: "window.vertical.closed") }
        group("Openings", count: others.count, in: room) { openingRows(others, systemImage: "rectangle.portrait.split.2x1") }
        group("Furniture", count: room.furniture.count, in: room) {
            ForEach(room.furniture) { item in
                Label(item.name, systemImage: "sofa").tag(Selection.furniture(item.id))
            }
        }
        group("Devices", count: devices.count, in: room) {
            ForEach(devices) { deviceRow($0) }
        }
        group("Zones", count: room.zoneList.count, in: room) {
            ForEach(room.zoneList) { zone in
                Label(zone.name, systemImage: "square.dashed").tag(Selection.zone(zone.id))
            }
        }
        // A closet's walls go here; a room's go after its closets (see `roomRow`).
        if room.isCloset { group("Walls", count: room.walls.count, in: room) { wallRows(of: room) } }
    }

    /// A foldable heading such as "Doors  2" with its rows underneath. Draws nothing when the group is empty.
    @ViewBuilder private func group<Rows: View>(_ title: String, count: Int, in room: Room, @ViewBuilder rows: () -> Rows) -> some View {
        if count > 0 {
            let key = "\(room.id.uuidString) \(title)"
            let content = rows()
            // A Binding lets the list both read whether the group is open and tell us when it is folded.
            let startsOpen = title != "Walls"
            DisclosureGroup(isExpanded: Binding(get: { flippedGroups.contains(key) != startsOpen },
                                                set: { open in if open == startsOpen { flippedGroups.remove(key) } else { flippedGroups.insert(key) } })) {
                content
            } label: {
                HStack {
                    Text(title).font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Text("\(count)").font(.caption).foregroundStyle(.tertiary)
                }
            }
        }
    }

    /// Doors, windows or openings, each named by its type and width (for example "Bifold Door — 3′").
    private func openingRows(_ openings: [Opening], systemImage: String) -> some View {
        ForEach(openings) { opening in
            let name = opening.resolvedStyle?.label ?? (opening.kind == .opening && opening.topShape == .arched ? "Arched Opening" : opening.kind.label)
            Label("\(name) — \(LengthFormatter.string(opening.width, units: document.project.units))", systemImage: systemImage)
                .tag(Selection.opening(opening.id))
        }
    }

    private func wallRows(of room: Room) -> some View {
        ForEach(room.walls) { wall in
            Label("\(wall.isOpenEdge ? "Open edge" : "Wall") — \(LengthFormatter.string(wall.length, units: document.project.units))",
                  systemImage: wall.isOpenEdge ? "rectangle.dashed" : "rectangle.portrait")
                .foregroundStyle(.secondary)
                .tag(Selection.wall(wall.id))
        }
    }

    /// A device's name with its Home Assistant status dot. Used under the device's room and in the full Devices list.
    private func deviceRow(_ device: Device) -> some View {
        HStack {
            Label(device.name, systemImage: device.kind.sfSymbol)
            Spacer()
            // A coloured dot: green found, orange unavailable, red missing/invalid, grey not checked.
            Circle().fill(device.hasValidEntityID ? homeAssistant.status(of: device.entityID).color : .red)
                .frame(width: 8, height: 8)
                .help(device.hasValidEntityID ? homeAssistant.status(of: device.entityID).label : "Needs a \(device.kind.entityHint) entity ID")
        }
        .tag(Selection.device(device.id))
    }
}
