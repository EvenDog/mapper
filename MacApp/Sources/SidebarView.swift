// SidebarView.swift
// The list on the left: rooms, devices, and saved dashboard views. Each room opens to show what is
// in it, grouped by kind (doors, windows, openings, furniture, devices, zones, closets, walls).
// Clicking a row selects that item everywhere (canvas, 3D view and inspector).

import MapperCore
import SwiftUI

enum WorkspaceTab: String, CaseIterable {
    case house = "House", devices = "Devices", scenes = "Scenes", layers = "Layers", library = "Library"

    var icon: String {
        switch self {
        case .house: "house"
        case .library: "folder"
        case .devices: "powerplug"
        case .scenes: "film.stack"
        case .layers: "square.3.layers.3d"
        }
    }
}

struct HouseMatch: Identifiable {
    let id: Selection
    let name: String
    let icon: String

    static func results(in room: Room, project: HouseProject, query: String) -> [HouseMatch] {
        var items = [HouseMatch(id: .room(room.id), name: room.name, icon: room.isCloset ? "cabinet" : "house")]
        for piece in room.furniture {
            items.append(HouseMatch(id: .furniture(piece.id), name: piece.name, icon: "sofa"))
        }
        for zone in room.zoneList {
            items.append(HouseMatch(id: .zone(zone.id), name: zone.name, icon: "square.dashed"))
        }
        for wall in room.walls {
            let length = LengthFormatter.string(wall.length, units: project.units)
            items.append(HouseMatch(id: .wall(wall.id), name: "\(wall.isOpenEdge ? "Open edge" : "Wall") · \(length)", icon: "rectangle.portrait"))
            for opening in wall.openings {
                let name = opening.resolvedStyle?.label ?? opening.kind.label
                items.append(HouseMatch(id: .opening(opening.id), name: name, icon: opening.kind == .window ? "window.vertical.closed" : "door.left.hand.closed"))
            }
        }
        let wholeRoom = room.name.localizedCaseInsensitiveContains(query)
        if !wholeRoom { items.removeAll { !$0.name.localizedCaseInsensitiveContains(query) } }
        for device in project.devices where project.deviceRoomID(device) == room.id {
            if wholeRoom || device.matchesBrowser(query) {
                items.append(HouseMatch(id: .device(device.id), name: device.name, icon: device.kind.sfSymbol))
            }
        }
        return items
    }
}

extension Device {
    func matchesBrowser(_ query: String) -> Bool {
        query.isEmpty || [name, entityID, kind.label].contains { $0.localizedCaseInsensitiveContains(query) }
    }
}

struct SidebarView: View {
    @ObservedObject var model: EditorModel
    @ObservedObject var document: HouseDocument
    @EnvironmentObject private var homeAssistant: HomeAssistantStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var houseSearch = ""
    @State private var deviceSearch = ""
    @State private var sceneSearch = ""
    @State private var layerSearch = ""
    @State private var needsID = false
    @State private var openRooms: Set<UUID> = []

    private var selection: Binding<Selection?> {
        Binding(get: { model.selection }, set: { model.select($0) })
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                switch model.sidebarTab {
                case .house: search("Search house", $houseSearch)
                case .devices: search("Search devices", $deviceSearch)
                case .library: search("Search furniture", $model.libraryFilter.search)
                case .scenes: search("Search scenes", $sceneSearch)
                case .layers: search("Search layers", $layerSearch)
                }
                HStack(spacing: 2) {
                    ForEach(WorkspaceTab.allCases, id: \.self) { tab in
                        let active = model.sidebarTab == tab
                        Button {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.14)) { model.openBrowser(tab) }
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: tab.icon).font(.system(size: 16)).frame(height: 18)
                                Text(tab.rawValue).font(.caption).lineLimit(1).minimumScaleFactor(0.85)
                            }
                            .frame(maxWidth: .infinity).frame(height: 46)
                            .foregroundStyle(active ? Color.onMapperAccent : Color.primary)
                            .background(active ? Color.mapperAccent : .clear, in: RoundedRectangle(cornerRadius: 9))
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
                    }
                }
            }.padding(10)
            Divider()
            switch model.sidebarTab {
            case .house: house
            case .library: FurnitureGallery(model: model, document: document)
            case .devices: devices
            case .scenes: SceneManager(model: model, document: document, search: sceneSearch)
            case .layers: layers
            }
        }
    }

    private func search(_ title: String, _ query: Binding<String>) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(title, text: query).textFieldStyle(.plain)
            if !query.wrappedValue.isEmpty {
                Button { query.wrappedValue = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Clear search")
            }
        }.padding(7).background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
    }

    private var devices: some View {
        let project = document.project
        let query = deviceSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        let floor = project.floors[model.floorIndex]
        let visible = project.devices.filter { device in
            let roomID = project.deviceRoomID(device)
            let room = roomID.flatMap { project.room($0) }
            return (room == nil || floor.rooms.contains { $0.id == roomID })
                && (!needsID || !device.hasValidEntityID)
                && (device.matchesBrowser(query) || room?.name.localizedCaseInsensitiveContains(query) == true)
        }
        let grouped = Dictionary(grouping: visible) { project.deviceRoomID($0).flatMap { project.room($0)?.id } }
        return VStack(spacing: 0) {
            LiveStatus().padding(.horizontal, 12).padding(.top, 10)
            Toggle("Needs entity ID", isOn: $needsID).toggleStyle(.checkbox)
                .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            List(selection: selection) {
                ForEach(floor.rooms) { room in
                    if let items = grouped[room.id] {
                        Section(room.name) { ForEach(items) { deviceRow($0) } }
                    }
                }
                if let items = grouped[nil] {
                    Section("No room") { ForEach(items) { deviceRow($0) } }
                }
                if visible.isEmpty { Text("No matching devices").foregroundStyle(.secondary) }
            }.listStyle(.sidebar).scrollContentBackground(.hidden)
            Divider()
            Button("Add Device", systemImage: "plus") { model.showDeviceGallery = true }
                .buttonStyle(.borderless).tint(.mapperAccentLine).frame(maxWidth: .infinity, alignment: .leading).padding(12)
                .popover(isPresented: $model.showDeviceGallery, arrowEdge: .trailing) {
                    DeviceGallery(onPick: model.pickDevice)
                }
        }
    }

    private var layers: some View {
        let query = layerSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        let showBuilding = query.isEmpty || "Structure Only".localizedCaseInsensitiveContains(query)
        let layers = PlanLayer.allCases.filter { query.isEmpty || $0.label.localizedCaseInsensitiveContains(query) }
        let guides = ["Grid", "Wall lengths", "Snap to grid", "Smart placement"].filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
        let scene = ["Cutaway", "Ceilings"].filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
        return Form {
            if showBuilding {
                Section("Building") {
                    Toggle("Structure Only", isOn: $model.structureOnly)
                    Text("Keep walls, openings, stairs and structural pieces in 2D and 3D.").font(.caption).foregroundStyle(.secondary)
                }
            }
            if !layers.isEmpty {
                Section("2D Plan") {
                    ForEach(layers.filter { !model.structureOnly || $0 == .roomLabels || $0 == .annotations }, id: \.self) { layer in
                        Toggle(layer.label, isOn: Binding(get: { !model.hiddenLayers.contains(layer) }, set: { show in
                            if show { model.hiddenLayers.remove(layer) } else { model.hiddenLayers.insert(layer) }
                        }))
                    }
                    Button("Show All Layers") { model.structureOnly = false; model.hiddenLayers = [] }.disabled(model.hiddenLayers.isEmpty && !model.structureOnly)
                }
            }
            if !guides.isEmpty {
                Section("Plan guides") {
                    if guides.contains("Smart placement") {
                        Toggle("Smart placement", isOn: $model.smartPlacement)
                            .help("Snap furniture to walls and place small items on surfaces in 2D and 3D")
                    }
                    if guides.contains("Grid") { Toggle("Grid", isOn: $model.showGrid) }
                    if guides.contains("Wall lengths") { Toggle("Wall lengths", isOn: $model.showWallLengths) }
                    if guides.contains("Snap to grid") { Toggle("Snap to grid", isOn: $model.snapToGrid) }
                }
            }
            if !scene.isEmpty {
                Section("3D Model") {
                    if scene.contains("Cutaway") { Toggle("Cutaway", isOn: $model.cutaway).disabled(model.explorationMode == .walk) }
                    if scene.contains("Ceilings") { Toggle("Ceilings", isOn: $model.showCeilings) }
                }
            }
            if !showBuilding && layers.isEmpty && guides.isEmpty && scene.isEmpty { Text("No matching layers").foregroundStyle(.secondary) }
        }.formStyle(.grouped).scrollContentBackground(.hidden)
    }

    private var house: some View {
        let query = houseSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        let project = document.project
        let floor = project.floors[model.floorIndex]
        let views = project.views.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
        return List(selection: selection) {
            if query.isEmpty {
                Section(project.floors.count > 1 ? "Rooms on \(floor.name)" : "Rooms") {
                    ForEach(floor.rooms.filter { room in !floor.rooms.contains { $0.id == room.parentRoomID } }) { room in
                        roomRow(room, closets: floor.rooms.filter { $0.parentRoomID == room.id })
                    }
                    if floor.rooms.isEmpty { Text("No rooms yet").foregroundStyle(.secondary) }
                }
            } else {
                let matches = floor.rooms.map { (room: $0, rows: HouseMatch.results(in: $0, project: project, query: query)) }
                ForEach(matches, id: \.room.id) { match in
                    if !match.rows.isEmpty {
                        Section(match.room.name) {
                            ForEach(match.rows) { row in Label(row.name, systemImage: row.icon).tag(row.id) }
                        }
                    }
                }
                if matches.allSatisfy({ $0.rows.isEmpty }) && views.isEmpty {
                    Text("No matches on this floor").foregroundStyle(.secondary)
                }
            }
            if query.isEmpty || !views.isEmpty {
                Section("Dashboard Views") {
                    ForEach(views) { view in
                        Label(view.name, systemImage: view.mode == .plan2D ? "map" : "cube")
                            .tag(Selection.view(view.id))
                    }
                    if views.isEmpty { Text("No views yet").foregroundStyle(.secondary) }
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)     // the floating card behind the list supplies the background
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
                .menuStyle(.borderlessButton).tint(.mapperAccentLine)
                .fixedSize()
                Spacer()
            }
            .padding(8)
            .background(Color(nsColor: .windowBackgroundColor))
            .overlay(alignment: .top) { Divider() }
        }
    }

    // MARK: Rows

    /// The groups the user has clicked to fold or unfold, as "room id + group name". Groups start open,
    /// so opening a room shows what is in it at once; only "Walls" starts folded, being the longest and least used.
    @State private var flippedGroups: Set<String> = []

    /// One room: its name, and under it everything in the room, then its closets.
    private func roomRow(_ room: Room, closets: [Room]) -> some View {
        DisclosureGroup(isExpanded: Binding(get: { openRooms.contains(room.id) }, set: { open in
            if open { openRooms.insert(room.id) } else { openRooms.remove(room.id) }
        })) {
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
            if homeAssistant.live, device.hasValidEntityID {
                Text(homeAssistant.states[device.entityID]?.reading ?? "Missing")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
            }
            // A coloured dot: green found, orange unavailable, red missing/invalid, grey not checked.
            Circle().fill(device.hasValidEntityID ? homeAssistant.status(of: device.entityID).color : .red)
                .frame(width: 8, height: 8)
                .help(device.hasValidEntityID ? homeAssistant.status(of: device.entityID).label : "Needs a \(device.kind.entityHint) entity ID")
        }
        .tag(Selection.device(device.id))
    }
}
