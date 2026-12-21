// InspectorView.swift
// The panel on the right. It shows the properties of whatever is selected — a room, wall,
// door/window, piece of furniture, device or dashboard view — and edits the shared house
// model, so changes appear in 2D, 3D and exports alike. With nothing selected it shows the
// project's own settings.

import MapperCore
import SwiftUI

struct InspectorView: View {
    @ObservedObject var model: EditorModel
    @ObservedObject var document: HouseDocument
    @EnvironmentObject private var homeAssistant: HomeAssistantStore

    private var project: HouseProject { document.project }
    private var units: UnitSystem { project.units }

    var body: some View {
        if case .furniture(let id) = model.selection, let item = project.furniture(id) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    furnitureSection(item)
                }
                .labeledContentStyle(InspectorValueStyle())
                .padding(.horizontal, 16).padding(.bottom, 16)
            }.id(id)
        } else {
            inspectorForm
        }
    }

    private var inspectorForm: some View {
        Form {
            switch model.selection {
            case .room(let id): if let room = project.room(id) { roomSection(room) }
            case .wall(let id): if let wall = project.wall(id) { wallSection(wall) }
            case .opening(let id): if let opening = project.opening(id) { openingSection(opening) }
            case .furniture: EmptyView()
            case .device(let id): if let device = project.devices.first(where: { $0.id == id }) { deviceSection(device) }
            case .view(let id): if let view = project.views.first(where: { $0.id == id }) { ViewInspector(model: model, view: view) }
            case .zone(let id): if let zone = project.zone(id) { zoneSection(zone) }
            case .label(let id): if let label = project.label(id) { labelSection(label) }
            case .dimension(let id): if let dimension = project.dimension(id) { dimensionSection(dimension) }
            case nil:
                if model.selected.count > 1 { groupSection } else { projectSection }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)     // the floating card behind the form supplies the background
    }

    // MARK: Several things selected

    @ViewBuilder private var groupSection: some View {
        let items = model.selected.compactMap { selection -> Furniture? in
            guard case .furniture(let id) = selection else { return nil }
            return project.furniture(id)
        }.sorted { $0.id.uuidString < $1.id.uuidString }
        if !items.isEmpty {
            Section("Furniture appearance (\(items.count))") {
                FurnitureFinish(model: model, items: items)
            }
        }
        Section("\(model.selected.count) items selected") {
            HStack {
                if model.canGroup { Button("Group") { model.setGrouped(true) } }
                if model.canUngroup { Button("Ungroup") { model.setGrouped(false) } }
                Button("Rotate 90°") { model.rotateSelection(by: .pi / 2) }
            }
            Text("Drag any of them to move them together, or use the arrow keys. Use More in the toolbar to align, space or flip the group. Duplicate, Rotate and Delete act on all of them.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    // MARK: Project

    @ViewBuilder private var projectSection: some View {
        Section("Project") {
            NameField(label: "Name", value: project.name) { name in model.edit("Rename Project") { $0.name = name } }
            Picker("Measurements", selection: Binding(get: { units }, set: { new in model.edit("Change Units") { $0.units = new } })) {
                Text("Feet & inches").tag(UnitSystem.imperial)
                Text("Metric").tag(UnitSystem.metric)
            }
            LabeledContent("Rooms", value: "\(project.allRooms.filter { !$0.isCloset }.count)")
            LabeledContent("Floor area", value: LengthFormatter.area(project.totalFloorArea, units: units))
        }
        Section("Floors") {
            ForEach(Array(project.floors.enumerated()), id: \.element.id) { index, floor in
                HStack {
                    NameField(label: "Floor \(index + 1)", value: floor.name) { name in model.edit("Rename Floor") { $0.floors[index].name = name } }
                    if index == model.floorIndex {
                        Image(systemName: "eye").foregroundStyle(.secondary).help("This is the floor being shown")
                    } else {
                        Button { model.scope = project.scope(forFloor: index); model.planTransform = nil; model.resetCamera3D.toggle() } label: { Image(systemName: "eye.slash") }
                            .buttonStyle(.borderless).tint(.mapperAccentLine).help("Show this floor")
                    }
                    if project.floors.count > 1 {
                        Button { model.deleteFloor(index) } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless).tint(.mapperAccentLine).help("Delete this floor")
                    }
                }
            }
            Button("Add Floor…") { model.promptForNewFloor() }
            Text("Each floor is drawn on its own. Choose which one to show here or in the “Showing” menu at the top; on an upper floor the one below shows through faintly.")
                .font(.caption).foregroundStyle(.secondary)
        }
        traceSection
        Section("Home Assistant export") {
            LabeledContent("Dashboard URL") {
                NameField(label: "Dashboard URL", value: project.homeAssistant.dashboardPath) { path in
                    model.edit("Change Dashboard URL") { $0.homeAssistant.dashboardPath = slug(path) }
                }.labelsHidden().frame(width: 140)
            }
            Text("Must match the URL you give the dashboard in Home Assistant. Navigation buttons use it.")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("One tap operates locks and garage doors", isOn: Binding(get: { project.homeAssistant.locksToggleOnTap ?? false }, set: { new in
                model.edit("Change Lock Taps") { $0.homeAssistant.locksToggleOnTap = new ? true : nil }
            }))
            Text("Off (safer): a tap on a lock or garage door opens Home Assistant’s pop-up first, so a stray touch on a wall tablet can’t unlock your door. On: one tap locks, unlocks, opens or closes straight away.")
                .font(.caption).foregroundStyle(.secondary)
            let warnings = project.deviceWarnings()
            if !warnings.isEmpty {
                ForEach(warnings, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.callout) }
            }
        }
        Section {
            Text("Select something to edit it, or use the toolbar to add rooms, walls, doors, furniture and devices.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    // MARK: Room

    /// Changes one room in place, as a single Undo step.
    private func editRoom(_ id: UUID, _ name: String, _ change: @escaping (inout Room) -> Void) {
        model.edit(name) { p in
            guard let path = p.roomPath(id) else { return }
            let before = p.floors[path.floor].rooms[path.room]
            change(&p.floors[path.floor].rooms[path.room])
            let after = p.floors[path.floor].rooms[path.room]
            if before.origin != after.origin || before.rotation != after.rotation {
                p.alignOpenings(inRoom: id)
                p.carryClosets(ofRoom: id, movedFrom: before)
            }
        }
    }

    @ViewBuilder private func roomSection(_ room: Room) -> some View {
        let closets = project.closets(of: room.id)
        if model.mode.showsScene && homeAssistant.live && model.previewScene == nil {
            let devices = project.devices.filter { project.deviceRoomID($0) == room.id }
            let available = devices.compactMap { LightCommand.eligible($0, homeAssistant.states[$0.entityID]) }
            if !available.isEmpty {
                Section("Live lights · " + room.name) {
                    RoomLightControls(devices: devices, lights: Set(available)).id(room.id)
                }
            }
        }
        Section(room.isCloset ? "Closet" : "Room") {
            NameField(label: "Name", value: room.name) { name in editRoom(room.id, "Rename Room") { $0.name = name } }
            if let spans = room.rectangularSpans {
                LengthField(label: "Inside width", metres: spans.width, units: units) { model.resizeRoom(room.id, width: $0) }
                LengthField(label: "Inside depth", metres: spans.depth, units: units) { model.resizeRoom(room.id, depth: $0) }
                Text("The right or bottom side moves. Adjoining rooms resize with it.").font(.caption).foregroundStyle(.secondary)
            }
            LabeledContent("Floor area", value: LengthFormatter.area(project.floorArea(of: room), units: units))
            if closets.contains(where: { !project.closetIsInside($0) }) {
                Text("Includes its closets.").font(.caption).foregroundStyle(.secondary)
            }
            if !room.isCloset {
                // "Automatic" reads the type from the room's name ("Main Bathroom" is a bathroom).
                Picker("Type", selection: Binding(get: { room.type }, set: { new in model.edit("Change Room Type") { $0.setRoomType(room.id, to: new) } })) {
                    Text(RoomType.guess(fromName: room.name).map { "Automatic (\($0.label))" } ?? "Automatic (none)").tag(RoomType?.none)
                    ForEach(RoomType.allCases, id: \.self) { Label($0.label, systemImage: $0.sfSymbol).tag(Optional($0)) }
                }
            }
            if room.scanRoomID != nil { Label("Imported from a scan", systemImage: "camera.metering.matrix").font(.callout).foregroundStyle(.secondary) }
            // A closet is a room that belongs to another room. (A room that has closets of its own can't become one.)
            if closets.isEmpty, let path = project.roomPath(room.id) {
                Picker("Belongs to", selection: Binding(get: { room.parentRoomID }, set: { new in
                    model.edit(new == nil ? "Make It a Room" : "Make It a Closet") { $0.setParent(ofRoom: room.id, to: new) }
                })) {
                    Text("Nothing (its own room)").tag(UUID?.none)
                    ForEach(project.floors[path.floor].rooms.filter { !$0.isCloset && $0.id != room.id }) { Text("\($0.name) (as its closet)").tag(Optional($0.id)) }
                }
                Text(room.isCloset
                     ? "A closet is listed under its room, moves and is deleted with it, and its floor area counts as part of that room."
                     : "Choose a room here to turn this one into that room’s closet.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        if !room.isCloset {
            Section("Closets") {
                ForEach(closets) { closet in
                    Button(closet.name) { model.select(.room(closet.id)) }.buttonStyle(.link).tint(.mapperAccentLine)
                }
                Menu("Add a Closet") {
                    Section("Inside the room") {
                        Button("Reach-In Closet") { model.tool = .addCloset(inside: true, walkIn: false); model.showPlan() }
                        Button("Walk-In Closet") { model.tool = .addCloset(inside: true, walkIn: true); model.showPlan() }
                    }
                    Section("Behind a wall") {
                        Button("Reach-In Closet") { model.tool = .addCloset(inside: false, walkIn: false); model.showPlan() }
                        Button("Walk-In Closet") { model.tool = .addCloset(inside: false, walkIn: true); model.showPlan() }
                    }
                }
                Text("Choose a kind, then click the wall it goes against.").font(.caption).foregroundStyle(.secondary)
            }
            Section("Split or join") {
                let neighbours = project.mergeCandidates(for: room.id)
                Menu("Join with a Neighbouring Room") {
                    ForEach(neighbours) { other in Button(other.name) { model.joinRooms(room.id, with: other.id) } }
                }
                .disabled(neighbours.isEmpty)
                Text(neighbours.isEmpty ? "No room shares a wall with this one. To split this room, draw a wall right across it with the Draw Walls tool."
                     : "Make one room out of two, or keep both with no wall between them. To split this room, draw a wall right across it with the Draw Walls tool.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        Section("Position (alignment)") {
            LengthField(label: "X", metres: room.origin.x, units: units) { v in editRoom(room.id, "Move Room") { $0.origin.x = v } }
            LengthField(label: "Y", metres: room.origin.y, units: units) { v in editRoom(room.id, "Move Room") { $0.origin.y = v } }
            NumberField(label: "Rotation", value: room.rotation * 180 / .pi, suffix: "°") { v in editRoom(room.id, "Rotate Room") { $0.rotation = v * .pi / 180 } }
            HStack {
                Button("⟲ 90°") { model.rotateSelection(by: -.pi / 2) }
                Button("⟳ 90°") { model.rotateSelection(by: .pi / 2) }
                Button("Snap to Neighbour") {
                    model.edit("Snap Room") { p in
                        guard let path = p.roomPath(room.id) else { return }
                        let before = p.floors[path.floor].rooms[path.room]
                        // A wider reach than while dragging: this is an explicit "pull it together" request.
                        p.floors[path.floor].rooms[path.room].origin = p.floors[path.floor].rooms[path.room].origin + p.snapAdjustment(forRoom: room.id, tolerance: 1.0)
                        p.alignOpenings(inRoom: room.id)
                        p.carryClosets(ofRoom: room.id, movedFrom: before)
                    }
                }
            }
            Text("Drag a selected room on the 2D plan to move it. It snaps flush to neighbouring rooms; hold Option to place freely.")
                .font(.caption).foregroundStyle(.secondary)
        }
        Section("Flooring") {
            Picker("Type", selection: Binding(get: { room.flooring.type }, set: { new in
                if new == .image && room.flooring.textureID == nil { model.importFloorTexture(forRoom: room.id) }
                else { editRoom(room.id, "Change Flooring") { $0.flooring.type = new } }
            })) {
                ForEach(FlooringType.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            if room.flooring.type == .image {
                Picker("Image", selection: Binding(get: { room.flooring.textureID }, set: { new in editRoom(room.id, "Change Floor Image") { $0.flooring.textureID = new } })) {
                    ForEach(project.textures) { Text($0.name).tag(Optional($0.id)) }
                }
                Button("Import Another Image…") { model.importFloorTexture(forRoom: room.id) }
            } else {
                ColorRow(label: "Colour", value: room.flooring.color, swatches: Palette.floors) { c in editRoom(room.id, "Change Floor Colour") { $0.flooring.color = c } }
            }
            LengthField(label: "Pattern size", metres: room.flooring.scale, units: units) { v in editRoom(room.id, "Change Floor Scale") { $0.flooring.scale = max(0.05, v) } }
            NumberField(label: "Direction", value: room.flooring.rotationDegrees, suffix: "°") { v in editRoom(room.id, "Change Floor Direction") { $0.flooring.rotationDegrees = v } }
        }
        Section("All walls in this room") {
            LengthField(label: "Height", metres: room.walls.map(\.height).max() ?? 2.44, units: units) { v in
                editRoom(room.id, "Change Wall Heights") { r in for i in r.walls.indices { r.walls[i].height = max(0.3, v) } }
            }
            ColorRow(label: "Paint", value: room.walls.first?.interiorColor ?? .wallDefault, swatches: Palette.walls) { c in
                editRoom(room.id, "Paint Room") { r in for i in r.walls.indices { r.walls[i].interiorColor = c } }
            }
        }
        Section {
            Button("Show Only This Room") { model.scope = .room(room.id); model.planTransform = nil }
            Button("Add Dashboard View of This Room") { model.addView(scope: .room(room.id), mode: .dollhouse3D) }
            Button("Duplicate Room") { model.duplicateSelection() }
            Button("Delete Room", role: .destructive) { model.deleteSelection() }
        }
    }

    // MARK: Wall

    private func setProfile(_ wall: Wall, height: Double, railing: Bool = false) {
        model.edit("Change Wall Style") { p in
            p.updateWall(wall.id) { $0.railing = railing ? true : nil; $0.height = height }
        }
    }

    @ViewBuilder private func wallSection(_ wall: Wall) -> some View {
        let shared = project.sharedPartner(ofWall: wall.id)
        Section("Geometry") {
            Toggle("Lock wall geometry", isOn: Binding(get: { wall.geometryLocked == true }, set: { locked in
                model.edit("Lock Wall") { $0.updateWall(wall.id) { $0.geometryLocked = locked ? true : nil } }
            }))
            if !wall.isOpenEdge && wall.openings.isEmpty && shared == nil {
                Menu("Wall style") {
                    Button("Full wall") { setProfile(wall, height: 2.44) }
                    Button("Half wall") { setProfile(wall, height: 1.1) }
                    Button("Railing") { setProfile(wall, height: 1, railing: true) }
                }.disabled(wall.geometryLocked == true)
            }
        }
        Section("Open edge") {
            // An open edge keeps the room's outline but builds no wall: where a closet uses its room's wall, or between two open-plan rooms.
            Toggle("No wall here (open edge)", isOn: Binding(get: { wall.isOpenEdge }, set: { new in
                model.edit(new ? "Remove the Wall Here" : "Build a Wall Here") { $0.updateWall(wall.id) { $0.openEdge = new ? true : nil } }
            }))
            .disabled(wall.geometryLocked == true || (!wall.isOpenEdge && !wall.openings.isEmpty))
            Text(wall.isOpenEdge ? "The room’s floor ends here, but there is no wall. Turn this off to build one."
                 : wall.openings.isEmpty ? "Turn this on where two spaces run into each other with no wall between."
                 : "Take the doors and windows off this wall before removing it.")
                .font(.caption).foregroundStyle(.secondary)
        }
        if !wall.isOpenEdge {
        Section("Wall") {
            LengthField(label: "Length", metres: wall.length, units: units) { v in model.edit("Change Wall Length") { $0.setWallLength(wall.id, to: v) } }
            LengthField(label: "Height", metres: wall.height, units: units) { v in model.edit("Change Wall Height") { $0.updateWall(wall.id) { $0.height = max(0.3, v) } } }
            LengthField(label: "Thickness", metres: wall.thickness, units: units) { v in model.edit("Change Wall Thickness") { $0.setWallThickness(wall.id, to: v) } }
            if let shared, let other = project.room(shared.roomID) {
                Label("Shared with \(other.name). Drag to resize both rooms. Option-drag moves this side alone.", systemImage: "link")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Text("Drag in measured steps, or hold Option for free movement. Escape cancels a drag. Changing length moves the end corner and joining wall. Shift-drag a rectangular room’s corner to keep it square.")
                .font(.caption).foregroundStyle(.secondary)
            Button("Add a Corner in the Middle") { model.splitWall(wall.id) }
Menu(wall.isCurved ? "Change the Curve" : "Curve This Wall") {
                Section("Bowing out of the room") {
                    Button("Gentle") { model.curveWall(wall.id, depth: 0.08, outward: true) }
                    Button("Medium") { model.curveWall(wall.id, depth: 0.2, outward: true) }
                    Button("Half Circle") { model.curveWall(wall.id, depth: 0.5, outward: true) }
                }
                Section("Bowing into the room") {
                    Button("Gentle") { model.curveWall(wall.id, depth: 0.08, outward: false) }
                    Button("Medium") { model.curveWall(wall.id, depth: 0.2, outward: false) }
                    Button("Half Circle") { model.curveWall(wall.id, depth: 0.5, outward: false) }
                }
            }
            if wall.isCurved, let loc = project.wallLocation(wall.id) {
                let room = project.floors[loc.path.floor].rooms[loc.path.room]
                // How far the middle of the wall bows out (a minus number bows into the room).
                LengthField(label: "Curve depth", metres: room.outwardBulge(of: wall), units: units) { v in model.setWallBulge(wall.id, to: v) }
                Button("Make It Straight Again") { model.setWallBulge(wall.id, to: 0) }
                Text("Drag the round handle on the middle of the wall to change the curve. Doors and windows on a curved wall are flat, as they are in real curved walls.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text("Splits this wall in two so the new corner can be dragged out into a jog or bay. Double-click a wall on the plan to put the corner exactly there.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .disabled(wall.geometryLocked == true)
        Section("Paint") {
            ColorRow(label: "Room side", value: wall.interiorColor, swatches: Palette.walls) { c in model.edit("Paint Wall") { $0.updateWall(wall.id) { $0.interiorColor = c } } }
            if shared == nil {
                ColorRow(label: "Other side", value: wall.exteriorColor, swatches: Palette.walls) { c in model.edit("Paint Wall") { $0.updateWall(wall.id) { $0.exteriorColor = c } } }
            } else {
                Text("The other side belongs to the neighbouring room — select it from that room to paint it.").font(.caption).foregroundStyle(.secondary)
            }
        }
        Section("3D visibility") {
            Toggle("Hide this wall in 3D", isOn: Binding(get: { wall.isHidden }, set: { new in model.edit(new ? "Hide Wall" : "Show Wall") { $0.updateWall(wall.id) { $0.isHidden = new } } }))
        }
        Section("Add to this wall") {
            HStack {
                ForEach(OpeningKind.allCases, id: \.self) { kind in
                    Button(kind.label) { model.addOpening(kind: kind, toWall: wall.id) }
                }
            }
        }.disabled(wall.railing == true)
        }
        Section { Button("Delete Wall", role: .destructive) { model.deleteSelection() }.disabled(wall.geometryLocked == true) }
    }

    // MARK: Opening

    @ViewBuilder private func openingSection(_ opening: Opening) -> some View {
        Section(opening.kind.label) {
            Picker("Type", selection: Binding(get: { opening.kind }, set: { new in model.edit("Change Opening Type") { $0.updateOpening(opening.id) { $0.kind = new } } })) {
                ForEach(OpeningKind.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            if opening.isNiche {
                Text("A niche is a recess in this room’s side of the wall, half the wall deep. It does not go through to the other side.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if let current = opening.resolvedStyle {
                Picker("Style", selection: Binding(get: { current }, set: { new in model.edit("Change Style") { $0.updateOpening(opening.id) { $0.style = new } } })) {
                    // Grouped under headings (Swinging, Sliding, …) because the list is long.
                    ForEach(OpeningStyle.menuGroups(for: opening.kind), id: \.name) { group in
                        Section(group.name) { ForEach(group.styles, id: \.self) { Text($0.label).tag($0) } }
                    }
                }
                if current.hasHingeSide {
                    Toggle(current.hasSwingDirection || current == .casement || current == .pivot ? "Hinge on the other side" : "Opens to the other side",
                           isOn: Binding(get: { opening.hingeAtEnd ?? false }, set: { new in model.edit("Flip Door") { $0.updateOpening(opening.id) { $0.hingeAtEnd = new } } }))
                }
                if current.hasSwingDirection || current.hangsOnWallFace {
                    Toggle(current.hangsOnWallFace ? "Hangs on the other side of the wall" : "Swings out of this room",
                           isOn: Binding(get: { opening.swingsOut ?? false }, set: { new in model.edit("Flip Door") { $0.updateOpening(opening.id) { $0.swingsOut = new } } }))
                }
                Button("Use Standard Size for This Style") {
                    model.edit("Standard Size") { $0.updateOpening(opening.id) { o in
                        let standard = current.standardSize
                        o.width = standard.width; o.height = standard.height; o.sill = standard.sill
                    } }
                }
            }
            // Shape and details. Each is optional and they can be combined freely.
            if opening.resolvedStyle?.hasOwnShape != true {
                Picker("Top shape", selection: Binding(get: { opening.topShape ?? .square },
                                                       set: { new in model.edit("Change Top Shape") { $0.updateOpening(opening.id) { $0.topShape = new == .square ? nil : new } } })) {
                    ForEach(OpeningTopShape.allCases, id: \.self) { Text($0.label).tag($0) }
                }
            }
            if opening.kind == .door {
                Picker("Sidelights", selection: Binding(get: { opening.sidelights ?? .none },
                                                        set: { new in model.edit("Change Sidelights") { $0.updateOpening(opening.id) { $0.setSidelights(new) } } })) {
                    ForEach(Sidelights.allCases, id: \.self) { Text($0.label).tag($0) }
                }
            }
            if opening.kind != .window, !opening.isNiche {
                Toggle("Transom window above", isOn: Binding(get: { opening.transomHeight != nil },
                                                             set: { new in model.edit("Change Transom") { $0.updateOpening(opening.id) { $0.setTransom(new) } } }))
            }
            if opening.hasGlass {
                Picker("Glass bars", selection: Binding(get: { opening.grille ?? GrillePattern.none },
                                                        set: { new in model.edit("Change Glass Bars") { $0.updateOpening(opening.id) { $0.grille = new == GrillePattern.none ? nil : new } } })) {
                    ForEach(GrillePattern.allCases, id: \.self) { Text($0.label).tag($0) }
                }
            }
            if opening.isShaped || opening.transomHeight != nil || opening.grille != nil || opening.resolvedStyle?.projects == true {
                Text("Shapes, transoms and glass bars show in the 3D model and its dashboard pictures; the 2D plan uses the standard flat symbol.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            LengthField(label: "From wall start", metres: opening.offset, units: units) { v in model.edit("Move Opening") { $0.updateOpening(opening.id) { $0.offset = v } } }
            LengthField(label: "Width", metres: opening.width, units: units) { v in model.edit("Resize Opening") { $0.updateOpening(opening.id) { $0.width = max(0.2, v) } } }
            LengthField(label: "Height", metres: opening.height, units: units) { v in model.edit("Resize Opening") { $0.updateOpening(opening.id) { $0.height = max(0.2, v) } } }
            LengthField(label: "Sill height", metres: opening.sill, units: units) { v in model.edit("Change Sill") { $0.updateOpening(opening.id) { $0.sill = max(0, v) } } }
            if opening.linkedOpeningID != nil {
                Label("In a shared wall — the matching opening in the next room follows.", systemImage: "link").font(.callout).foregroundStyle(.secondary)
            }
        }
        Section {
            Button("Duplicate") { model.duplicateSelection() }
            Button("Delete \(opening.kind.label)", role: .destructive) { model.deleteSelection() }
        }
    }

    // MARK: Furniture

    @ViewBuilder private func furnitureSection(_ item: Furniture) -> some View {
        let entry = FurnitureCatalog.item(item.kind)
        let asset = project.furnitureModel(item.assetRef)
        let standard = asset?.size ?? entry.size
        if item.scanObjectID != nil {
            Label("From a scan · Replace keeps its size and device links", systemImage: "camera.metering.matrix")
                .font(.caption).foregroundStyle(.secondary).padding(.top, 10)
        }
        FurniturePanel("Dimensions") {
            sizeField("Width", item, \.width)
            sizeField("Depth", item, \.depth)
            sizeField("Height", item, \.height)
            HStack {
                Toggle("Lock proportions", isOn: Binding(get: { item.lockProportions == true }, set: { locked in
                    model.edit(locked ? "Lock Proportions" : "Unlock Proportions") {
                        $0.updateFurniture(item.id) { $0.lockProportions = locked ? true : nil }
                    }
                })).toggleStyle(.checkbox)
                Spacer()
                Button("Reset") {
                    model.edit("Reset Size") { $0.updateFurniture(item.id) { $0.size = standard } }
                }.buttonStyle(.link).tint(.mapperAccentLine).disabled(item.size == standard).help("Reset to standard size")
            }
        }
        Divider()
        FurniturePanel("Appearance") { FurnitureFinish(model: model, items: [item]) }
        Divider()
        FurniturePanel("Position", expanded: false) {
            if let near = project.nearestClearWall(for: item.id) {
                LengthField(label: "Wall gap", metres: near.gap, units: units) { gap in
                    model.setGap(item.id, wallID: near.wall.id, metres: gap)
                }
                HStack {
                    Text("Nearest clear wall").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Move flush") { model.setGap(item.id, wallID: near.wall.id, metres: 0) }
                        .disabled(near.gap < 1e-6)
                }
            }
            LengthField(label: "X", metres: item.position.x, units: units) { v in model.edit("Move Furniture") { $0.updateFurniture(item.id) { $0.position.x = v } } }
            LengthField(label: "Y", metres: item.position.y, units: units) { v in model.edit("Move Furniture") { $0.updateFurniture(item.id) { $0.position.y = v } } }
            LengthField(label: "Above floor", metres: item.elevation, units: units) { v in model.edit("Raise Furniture") { $0.updateFurniture(item.id) { $0.elevation = max(0, v) } } }
            NumberField(label: "Rotation", value: item.rotation * 180 / .pi, suffix: "°") { v in model.edit("Rotate Furniture") { $0.updateFurniture(item.id) { $0.rotation = v * .pi / 180 } } }
            HStack {
                Button("⟲ 15°") { model.rotateSelection(by: -.pi / 12) }
                Button("⟳ 15°") { model.rotateSelection(by: .pi / 12) }
                Button("⟳ 90°") { model.rotateSelection(by: .pi / 2) }
            }
        }
        // Adjustable pieces (L-shaped desk, sectional, shelving…) list their own shape settings here.
        if !entry.options.isEmpty {
            let values = entry.optionValues(for: item)
            Divider()
            FurniturePanel("Shape", expanded: false) {
                ForEach(entry.options) { option in
                    let value = values[option.id] ?? option.defaultValue
                    // One helper for all three kinds of setting: store the new number, with undo.
                    let set: (Double) -> Void = { new in model.edit("Change \(option.label)") { $0.setFurnitureOption(item.id, option.id, to: new) } }
                    switch option.kind {
                    case .length:
                        LengthField(label: option.label, metres: value, units: units, onCommit: set)
                    case .count(let lowest, let highest):
                        Stepper("\(option.label): \(Int(value))", value: Binding(get: { Int(value) }, set: { set(Double($0)) }), in: lowest...highest)
                    case .choice(let names):
                        Picker(option.label, selection: Binding(get: { Int(value) }, set: { set(Double($0)) })) {
                            ForEach(names.indices, id: \.self) { Text(names[$0]).tag($0) }
                        }
                    }
                }
            }
        }
        let attached = project.devices.filter { $0.furnitureID == item.id }
        if !attached.isEmpty {
            Divider()
            FurniturePanel("Attached devices · \(attached.count)", expanded: false) {
                ForEach(attached) { device in
                    Button { model.select(.device(device.id)) } label: { Label("\(device.name) — \(device.entityID.isEmpty ? "no entity yet" : device.entityID)", systemImage: device.kind.sfSymbol) }
                        .buttonStyle(.link).tint(.mapperAccentLine)
                }
            }
        }
        Divider()
        Menu("Replace With…") { ReplacementChoices(model: model, item: item) }
            .padding(.top, 12)
    }

    private func sizeField(_ label: String, _ item: Furniture, _ key: WritableKeyPath<Size3, Double>) -> some View {
        LengthField(label: label, metres: item.size[keyPath: key], units: units) { metres in
            model.edit("Resize Furniture") { $0.updateFurniture(item.id) { $0.resize(key, to: metres) } }
        }
    }

    // MARK: Device

    private func editDevice(_ id: UUID, _ name: String, _ change: @escaping (inout Device) -> Void) {
        model.edit(name) { p in
            guard let i = p.devices.firstIndex(where: { $0.id == id }) else { return }
            change(&p.devices[i])
        }
    }

    @ViewBuilder private func deviceSection(_ device: Device) -> some View {
        Section("Device") {
            NameField(label: "Name", value: device.name) { name in editDevice(device.id, "Rename Device") { $0.name = name } }
            Picker("Type", selection: Binding(get: { device.kind }, set: { new in editDevice(device.id, "Change Device Type") { $0.kind = new } })) {
                ForEach(DeviceKind.allCases, id: \.self) { Label($0.label, systemImage: $0.sfSymbol).tag($0) }
            }
        }
        Section("Home Assistant entity") {
            NameField(label: "Entity ID", value: device.entityID, prompt: "\(device.kind.allowedDomains[0]).living_room") { id in
                editDevice(device.id, "Change Entity") { $0.entityID = id.trimmingCharacters(in: .whitespaces).lowercased() }
            }
            EntitySearchButton(domains: device.kind.allowedDomains) { entity in
                editDevice(device.id, "Assign Entity") { d in
                    d.entityID = entity.entity_id
                    if d.name.isEmpty || d.name.hasSuffix(d.kind.label) { d.name = entity.name }
                }
            }
            if device.entityID.isEmpty {
                Label("No entity assigned yet — this device will be left out of exports.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.callout)
            } else if !device.hasValidEntityID {
                Label("A \(device.kind.label.lowercased()) needs a \(device.kind.entityHint) entity (lowercase letters, numbers, underscores).", systemImage: "exclamationmark.triangle").foregroundStyle(.red).font(.callout)
            } else {
                let status = homeAssistant.status(of: device.entityID)
                if homeAssistant.live, let entity = homeAssistant.states[device.entityID] {
                    LabeledContent("Live state", value: entity.reading)
                    if model.mode.showsScene, model.previewScene == nil, let command = homeAssistant.lightCommand(for: device) {
                        LiveLightControl(device: device, command: command).id(command)
                    }
                } else {
                    Label(status.label, systemImage: "circle.fill").foregroundStyle(status.color).font(.callout)
                }
            }
        }
        Section("Placement") {
            Picker("Room", selection: Binding(get: { project.deviceRoomID(device) }, set: { new in editDevice(device.id, "Assign Room") { $0.roomID = new; $0.furnitureID = nil } })) {
                Text("Unassigned").tag(UUID?.none)
                ForEach(project.allRooms) { Text($0.name).tag(Optional($0.id)) }
            }
            Picker("Attach to", selection: Binding(get: { device.furnitureID }, set: { new in editDevice(device.id, "Attach Device") { d in
                d.furnitureID = new
                if let new, let loc = project.furnitureLocation(new) { d.roomID = project.floors[loc.path.floor].rooms[loc.path.room].id }
            } })) {
                Text("Nothing (free marker)").tag(UUID?.none)
                ForEach(project.room(project.deviceRoomID(device) ?? UUID())?.furniture ?? []) { Text($0.name).tag(Optional($0.id)) }
            }
            if device.furnitureID == nil {
                LengthField(label: "Height above floor", metres: device.height, units: units) { v in editDevice(device.id, "Change Device Height") { $0.height = max(0, v) } }
                Text("Drag the marker on the 2D plan to position it.").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("The marker follows the furniture. Dragging the marker detaches it.").font(.caption).foregroundStyle(.secondary)
            }
        }
        Section {
            Button("Duplicate") { model.duplicateSelection() }
            Button("Delete Device", role: .destructive) { model.deleteSelection() }
        }
    }
}

extension InspectorView {

    // MARK: Tracing picture

    /// Controls for the floor-plan picture shown under the current floor to draw over.
    @ViewBuilder fileprivate var traceSection: some View {
        let floorName = project.floors.count > 1 ? " (\(project.name(of: model.scope)))" : ""
        Section("Tracing picture" + floorName) {
            if let trace = project.floor(for: model.scope)?.traceImage {
                Toggle("Show", isOn: Binding(get: { !trace.isHidden }, set: { new in model.editFloor(new ? "Show Picture" : "Hide Picture") { $0.traceImage?.isHidden = !new } }))
                LabeledContent("Strength") {
                    // One undo step for a whole slider drag, as with the dashboard view sliders.
                    Slider(value: Binding(get: { trace.opacity }, set: { new in
                        let index = model.floorIndex
                        model.drag { $0.floors[index].traceImage?.opacity = new }
                    }), in: 0.1...1) { editing in
                        if editing { model.beginDrag() } else { model.endDrag("Change Picture Strength") }
                    }
                }
                LabeledContent("Size on plan", value: "\(LengthFormatter.string(trace.bounds.width, units: units)) × \(LengthFormatter.string(trace.bounds.height, units: units))")
                Button("Set Scale…") { model.showPlan(); model.tool = .setTraceScale }
                Text("Set Scale: click the two ends of something on the picture whose real length you know, then type that length. After that, walls you draw over the picture are true to size.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Remove Picture", role: .destructive) { model.editFloor("Remove Tracing Picture") { $0.traceImage = nil } }
            } else {
                Button("Import Floor-Plan Picture…") { model.importTraceImage() }
                Text("Shows a scan, photo or screenshot of an existing floor plan faintly under the drawing, so you can trace walls over it. It never appears in exports.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Label and dimension line

    @ViewBuilder fileprivate func labelSection(_ label: PlanLabel) -> some View {
        Section("Label") {
            NameField(label: "Text", value: label.text) { text in model.edit("Change Label") { $0.updateLabel(label.id) { $0.text = text } } }
            // The text's size is a real height on the plan, so it zooms and prints with the drawing.
            Picker("Size", selection: Binding(get: { label.textHeight }, set: { new in model.edit("Resize Label") { $0.updateLabel(label.id) { $0.textHeight = new } } })) {
                ForEach([("Small", 0.15), ("Medium", 0.25), ("Large", 0.4), ("Extra Large", 0.7), ("Huge", 1.2)], id: \.1) { name, height in
                    Text("\(name) (\(LengthFormatter.string(height, units: units)) tall)").tag(height)
                }
            }
            Toggle("Bold", isOn: Binding(get: { label.isBold }, set: { new in model.edit("Change Label") { $0.updateLabel(label.id) { $0.isBold = new } } }))
            Toggle("Pale backing", isOn: Binding(get: { label.hasBackground }, set: { new in model.edit("Change Label") { $0.updateLabel(label.id) { $0.hasBackground = new } } }))
            ColorRow(label: "Colour", value: label.color, swatches: Palette.labels) { c in model.edit("Recolour Label") { $0.updateLabel(label.id) { $0.color = c } } }
        }
        Section {
            Text("Drag the label to move it; double-click it to retype it. Labels show here and on exported plans, never on the Home Assistant dashboard.")
                .font(.caption).foregroundStyle(.secondary)
            Button("Duplicate") { model.duplicateSelection() }
            Button("Delete Label", role: .destructive) { model.deleteSelection() }
        }
    }

    @ViewBuilder fileprivate func dimensionSection(_ dimension: DimensionLine) -> some View {
        Section("Dimension line") {
            Toggle("Lock measured points", isOn: Binding(get: { dimension.measurementLocked == true }, set: { locked in
                model.edit("Lock Measurement") { $0.updateDimension(dimension.id) { $0.measurementLocked = locked ? true : nil } }
            }))
            LabeledContent("Measures", value: LengthFormatter.string(dimension.length, units: units))
            LengthField(label: "Distance away", metres: abs(dimension.offset), units: units) { new in
                // Keep the side it is on; only the distance changes.
                model.edit("Move Dimension Line") { $0.updateDimension(dimension.id) { $0.offset = dimension.offset < 0 ? -new : new } }
            }
            Button("Flip to the Other Side") { model.edit("Flip Dimension Line") { $0.updateDimension(dimension.id) { $0.offset = -$0.offset } } }
        }
        Section {
            Text("Drag a square handle to measure to a different point (it catches corners and walls), or drag the line itself nearer or further away. The number always shows the true distance between the two points.")
                .font(.caption).foregroundStyle(.secondary)
            Button("Delete Dimension Line", role: .destructive) { model.deleteSelection() }
        }
    }

    // MARK: Zone

    @ViewBuilder fileprivate func zoneSection(_ zone: Zone) -> some View {
        Section("Zone") {
            NameField(label: "Name", value: zone.name) { name in model.edit("Rename Zone") { $0.updateZone(zone.id) { $0.name = name } } }
            if let room = project.zoneRoom(zone.id) { LabeledContent("Room", value: room.name) }
            LabeledContent("Area", value: LengthFormatter.area(abs(signedArea(zone.points)), units: units))
            ColorRow(label: "Glow colour", value: zone.color, swatches: Palette.zones) { c in model.edit("Recolour Zone") { $0.updateZone(zone.id) { $0.color = c } } }
        }
        Section("Lights up while this is on") {
            NameField(label: "Entity ID", value: zone.entityID, prompt: "light.living_room_lamp") { id in
                model.edit("Change Zone Entity") { $0.updateZone(zone.id) { $0.entityID = id.trimmingCharacters(in: .whitespaces).lowercased() } }
            }
            EntitySearchButton(domains: Zone.allowedDomains) { entity in
                model.edit("Assign Zone Entity") { $0.updateZone(zone.id) { $0.entityID = entity.entity_id } }
            }
            if zone.entityID.isEmpty {
                Label("No entity yet — this zone will be left out of exports.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.callout)
            } else if !zone.hasValidEntityID {
                Label("Needs an on/off entity: \(Zone.entityHint).", systemImage: "exclamationmark.triangle").foregroundStyle(.red).font(.callout)
            } else {
                let status = homeAssistant.status(of: zone.entityID)
                Label(status.label, systemImage: "circle.fill").foregroundStyle(status.color).font(.callout)
            }
            Text("On the dashboard this area glows while the entity is on: a light that is lit, or a motion sensor that sees movement. Use the same entity as a device to make its light pool visible.")
                .font(.caption).foregroundStyle(.secondary)
        }
        Section {
            Text("Drag the zone to move it, or a square handle to move one corner.").font(.caption).foregroundStyle(.secondary)
            Button("Duplicate") { model.duplicateSelection() }
            Button("Delete Zone", role: .destructive) { model.deleteSelection() }
        }
    }
}

/// The "Search Home Assistant…" button with its pop-up list of entities of the given types.
private struct EntitySearchButton: View {
    let domains: [String]
    let onPick: (HAEntity) -> Void
    @State private var showing = false
    var body: some View {
        Button("Search Home Assistant…") { showing = true }
            .popover(isPresented: $showing) {
                EntityPicker(domains: domains) { entity in onPick(entity); showing = false }
            }
    }
}

struct ReplacementChoices: View {
    @ObservedObject var model: EditorModel
    let item: Furniture

    var body: some View {
        let project = model.project
        ForEach(project.furnitureModels ?? []) { asset in
            Button(asset.name) {
                model.edit("Replace Furniture") { project in
                    project.updateFurniture(item.id) { piece in
                        piece.kind = "box"
                        piece.assetRef = asset.id.uuidString
                        piece.options = nil
                        piece.name = asset.name
                        if piece.scanObjectID == nil { piece.size = asset.size }
                    }
                }
            }
        }
        ForEach(FurnitureCatalog.categories, id: \.self) { category in
            Menu(category) {
                ForEach(FurnitureCatalog.all.filter { $0.category == category }) { entry in
                    Button(entry.name) { model.edit("Replace Furniture") { $0.replaceFurniture(item.id, withKind: entry.id, keepSize: item.scanObjectID != nil) } }
                }
            }
        }
    }
}

private struct InspectorValueStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.label
            Spacer(minLength: 6)
            configuration.content
        }
    }
}

/// Keep each section independent so details can be opened without hiding dimensions.
private struct FurniturePanel<Content: View>: View {
    let title: String
    @State private var expanded: Bool
    let content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ title: String, expanded: Bool = true, @ViewBuilder content: () -> Content) {
        self.title = title
        _expanded = State(initialValue: expanded)
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) { expanded.toggle() }
            } label: {
                HStack {
                    Text(title).font(.headline)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityValue(expanded ? "Expanded" : "Collapsed")
            if expanded { content.transition(.opacity) }
        }
        .padding(.vertical, 12)
    }
}

/// Material and colour can be changed independently, including on mixed selections.
private struct FurnitureFinish: View {
    @ObservedObject var model: EditorModel
    let items: [Furniture]

    var body: some View {
        if let first = items.first {
            let sameColor = items.allSatisfy { $0.color == first.color }
            let sameMaterial = items.allSatisfy { $0.material == first.material }
            let ids = items.map(\.id)
            VStack(alignment: .leading, spacing: 10) {
                ColorRow(label: sameColor ? "Colour" : "Colour · Mixed", value: first.color,
                         swatches: Palette.furniture, showSelection: sameColor) { color in
                    model.changeFinish(ids, color: color)
                }
                Text("Material").font(.callout).foregroundStyle(.secondary)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 7) {
                    ForEach(FurnitureMaterial.allCases, id: \.self) { finish in
                        let selected = sameMaterial && first.material == finish
                        Button { model.changeFinish(ids, material: finish) } label: {
                            VStack(spacing: 4) {
                                MaterialSample(material: finish)
                                    .frame(height: 27)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                    .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.secondary.opacity(0.25)) }
                                Text(finish.label).font(.caption)
                            }
                            .padding(4)
                            .background(selected ? Color.mapperAccentLine.opacity(0.10) : Color.clear, in: RoundedRectangle(cornerRadius: 9))
                            .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? Color.mapperAccentLine : Color.clear, lineWidth: 1.5) }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .help("Apply \(finish.label.lowercased()) without changing the colour")
                    }
                }
                Button("Reset Finish") { model.resetFinish(ids) }
                    .buttonStyle(.link).tint(.mapperAccentLine).font(.callout)
            }
        }
    }
}

private struct MaterialSample: View {
    let material: FurnitureMaterial
    var body: some View {
        switch material {
        case .wood, .stone, .fabric:
            let base = material == .wood ? 0xC8945F : material == .fabric ? 0x94A795 : 0xC9C4BF
            RGBA(hex: UInt32(base)).color.overlay {
                if let image = StudioTextures.map(for: material) {
                    Image(decorative: image, scale: 1)
                        .resizable().scaledToFill().contrast(2.2).brightness(-0.49).blendMode(.multiply)
                }
            }.compositingGroup()
        case .glass:
            LinearGradient(colors: [.cyan.opacity(0.25), .white, .cyan.opacity(0.22), .blue.opacity(0.26)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        case .metal:
            LinearGradient(colors: [.gray, .white, .gray, .black.opacity(0.7), .gray], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .plastic:
            LinearGradient(colors: [RGBA(hex: 0x8099B1).color, RGBA(hex: 0x47617B).color], startPoint: .top, endPoint: .bottom)
        }
    }
}


private struct LightReview: Identifiable {
    let id = UUID()
    let command: LightCommand
}

private struct LightConfirmation: View {
    @Environment(\.dismiss) private var dismiss
    let command: LightCommand
    let apply: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Confirm real lighting change").font(.headline)
            let adjusting = command.percent != nil || command.kelvin != nil
            let alreadyOn = adjusting && command.targets.first?.state == "on"
            if alreadyOn {
                Text("Home Assistant will apply these settings to the light below.")
            } else {
                Text("Home Assistant will turn \(command.turnOn ? "on" : "off") the lights listed below.")
            }
            if let percent = command.percent { Text("Brightness  \(percent)%") }
            if let kelvin = command.kelvin { Text("White temperature  \(kelvin) K") }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(command.targets) { light in
                        VStack(alignment: .leading) {
                            Text(light.name).fontWeight(.medium)
                            Text(light.id).font(.caption.monospaced()).foregroundStyle(.secondary)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: min(220, CGFloat(command.targets.count) * 52))
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(alreadyOn ? "Apply" : command.title) { dismiss(); apply() }.buttonStyle(.borderedProminent)
            }
        }.padding(20).frame(width: 380)
    }
}

private struct RoomLightControls: View {
    @EnvironmentObject private var store: HomeAssistantStore
    let devices: [Device]
    let lights: Set<HAEntity>
    @State private var review: LightReview?

    var body: some View {
        let on = lights.filter { $0.state == "on" }.count
        Text("\(on) of \(lights.count) available lights on").font(.callout)
        HStack {
            ForEach([true, false], id: \.self) { turnOn in
                let command = store.roomCommand(devices, turnOn: turnOn)
                Button(turnOn ? "All On…" : "All Off…") {
                    if let command { review = LightReview(command: command) }
                }.disabled(command == nil || store.pending != nil)
            }
        }
        .sheet(item: $review) { item in
            LightConfirmation(command: item.command) {
                store.sendConfirmed(item.command, roomDevices: devices)
            }
        }
        LightFeedback(ids: Set(devices.map(\.entityID)))
    }
}

private struct LightFeedback: View {
    @EnvironmentObject private var store: HomeAssistantStore
    let ids: Set<String>
    var body: some View {
        if let pending = store.pending, !ids.isDisjoint(with: pending.ids) {
            Text("Waiting for Home Assistant…").font(.caption)
        } else if let error = store.commandError, !ids.isDisjoint(with: error.ids) {
            Text(error.message).font(.caption).foregroundStyle(.orange)
        } else {
            Text("Controls real lights through Home Assistant.").font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct LiveLightControl: View {
    @EnvironmentObject private var store: HomeAssistantStore
    let device: Device
    let command: LightCommand
    @State private var review: LightReview?
    @State private var percent: Int?
    @State private var kelvin: Int?

    var body: some View {
        let light = command.targets[0]
        let info = light.attributes
        VStack(alignment: .leading, spacing: 8) {
            Button { review = LightReview(command: command) } label: {
                Label("\(command.title) Light…", systemImage: "lightbulb").frame(maxWidth: .infinity)
            }.buttonStyle(.borderedProminent)
            if info.dimmable {
                let value = percent ?? info.brightness.map { max(1, Int((min(255, max(0, $0)) / 2.55).rounded())) }
                LabeledContent("Brightness", value: value.map { "\($0)%" } ?? "Last setting")
                Slider(value: Binding(get: { Double(value ?? 100) }, set: { percent = Int($0.rounded()) }),
                       in: 1...100, step: 1).accessibilityLabel("Brightness")
            }
            if let range = info.temperatureRange {
                let value = kelvin ?? info.kelvin.flatMap { range.contains($0) ? $0 : nil }
                let low = range.lowerBound, high = range.upperBound
                LabeledContent("White temperature", value: value.map { "\($0) K" } ?? "Unset")
                Slider(value: Binding(get: { Double(value ?? (low + high) / 2) }, set: { kelvin = Int($0.rounded()) }),
                       in: Double(low)...Double(high), step: 1).accessibilityLabel("White temperature")
                HStack { Text("Warm"); Spacer(); Text("Cool") }.font(.caption).foregroundStyle(.secondary)
            }
            if percent != nil || kelvin != nil {
                HStack {
                    Button(light.state == "on" ? "Apply…" : "Turn On & Apply…") {
                        if let updated = store.lightCommand(for: device, percent: percent, kelvin: kelvin) {
                            review = LightReview(command: updated)
                        }
                    }
                    Button("Reset") { percent = nil; kelvin = nil }
                }
            }
            LightFeedback(ids: [device.entityID])
        }
        .disabled(store.pending != nil)
        .sheet(item: $review) { item in
            LightConfirmation(command: item.command) {
                store.sendConfirmed(item.command, for: device)
            }
        }
    }
}
