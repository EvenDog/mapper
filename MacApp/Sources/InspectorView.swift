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
        Form {
            switch model.selection {
            case .room(let id): if let room = project.room(id) { roomSection(room) }
            case .wall(let id): if let wall = project.wall(id) { wallSection(wall) }
            case .opening(let id): if let opening = project.opening(id) { openingSection(opening) }
            case .furniture(let id): if let item = project.furniture(id) { furnitureSection(item) }
            case .device(let id): if let device = project.devices.first(where: { $0.id == id }) { deviceSection(device) }
            case .view(let id): if let view = project.views.first(where: { $0.id == id }) { ViewInspector(model: model, view: view) }
            case nil: projectSection
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Project

    @ViewBuilder private var projectSection: some View {
        Section("Project") {
            NameField(label: "Name", value: project.name) { name in model.edit("Rename Project") { $0.name = name } }
            Picker("Measurements", selection: Binding(get: { units }, set: { new in model.edit("Change Units") { $0.units = new } })) {
                Text("Feet & inches").tag(UnitSystem.imperial)
                Text("Metric").tag(UnitSystem.metric)
            }
            LabeledContent("Rooms", value: "\(project.allRooms.count)")
            LabeledContent("Floor area", value: LengthFormatter.area(project.allRooms.map(\.area).reduce(0, +), units: units))
        }
        Section("Home Assistant export") {
            LabeledContent("Dashboard URL") {
                NameField(label: "Dashboard URL", value: project.homeAssistant.dashboardPath) { path in
                    model.edit("Change Dashboard URL") { $0.homeAssistant.dashboardPath = slug(path) }
                }.labelsHidden().frame(width: 140)
            }
            Text("Must match the URL you give the dashboard in Home Assistant. Navigation buttons use it.")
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
            if before.origin != after.origin || before.rotation != after.rotation { p.alignOpenings(inRoom: id) }
        }
    }

    @ViewBuilder private func roomSection(_ room: Room) -> some View {
        Section("Room") {
            NameField(label: "Name", value: room.name) { name in editRoom(room.id, "Rename Room") { $0.name = name } }
            LabeledContent("Floor area", value: LengthFormatter.area(room.area, units: units))
            if room.scanRoomID != nil { Label("Imported from a scan", systemImage: "camera.metering.matrix").font(.callout).foregroundStyle(.secondary) }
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
                        // A wider reach than while dragging: this is an explicit "pull it together" request.
                        p.floors[path.floor].rooms[path.room].origin = p.floors[path.floor].rooms[path.room].origin + p.snapAdjustment(forRoom: room.id, tolerance: 1.0)
                        p.alignOpenings(inRoom: room.id)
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

    @ViewBuilder private func wallSection(_ wall: Wall) -> some View {
        let shared = project.sharedPartner(ofWall: wall.id)
        Section("Wall") {
            LengthField(label: "Length", metres: wall.length, units: units) { v in model.edit("Change Wall Length") { $0.setWallLength(wall.id, to: v) } }
            LengthField(label: "Height", metres: wall.height, units: units) { v in model.edit("Change Wall Height") { $0.updateWall(wall.id) { $0.height = max(0.3, v) } } }
            LengthField(label: "Thickness", metres: wall.thickness, units: units) { v in model.edit("Change Wall Thickness") { $0.setWallThickness(wall.id, to: v) } }
            if let shared, let other = project.room(shared.roomID) {
                Label("Shared with \(other.name). Doors and thickness stay in step on both sides.", systemImage: "link")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Text("Changing the length moves the wall’s end corner; the joining wall follows. Drag the square handles on the plan to reshape freely.")
                .font(.caption).foregroundStyle(.secondary)
        }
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
        }
        Section { Button("Delete Wall", role: .destructive) { model.deleteSelection() } }
    }

    // MARK: Opening

    @ViewBuilder private func openingSection(_ opening: Opening) -> some View {
        Section(opening.kind.label) {
            Picker("Type", selection: Binding(get: { opening.kind }, set: { new in model.edit("Change Opening Type") { $0.updateOpening(opening.id) { $0.kind = new } } })) {
                ForEach(OpeningKind.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            if let current = opening.resolvedStyle {
                Picker("Style", selection: Binding(get: { current }, set: { new in model.edit("Change Style") { $0.updateOpening(opening.id) { $0.style = new } } })) {
                    ForEach(OpeningStyle.styles(for: opening.kind), id: \.self) { Text($0.label).tag($0) }
                }
                if current.hasHingeSide {
                    Toggle(current == .hinged || current == .casement ? "Hinge on the other side" : "Opens to the other side",
                           isOn: Binding(get: { opening.hingeAtEnd ?? false }, set: { new in model.edit("Flip Door") { $0.updateOpening(opening.id) { $0.hingeAtEnd = new } } }))
                }
                if current.hasSwingDirection || current == .barn {
                    Toggle(current == .barn ? "Hangs on the other side of the wall" : "Swings out of this room",
                           isOn: Binding(get: { opening.swingsOut ?? false }, set: { new in model.edit("Flip Door") { $0.updateOpening(opening.id) { $0.swingsOut = new } } }))
                }
                Button("Use Standard Size for This Style") {
                    model.edit("Standard Size") { $0.updateOpening(opening.id) { o in
                        let standard = current.standardSize
                        o.width = standard.width; o.height = standard.height; o.sill = standard.sill
                    } }
                }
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
        Section("Furniture") {
            NameField(label: "Name", value: item.name) { name in model.edit("Rename Furniture") { $0.updateFurniture(item.id) { $0.name = name } } }
            Menu("Replace With…") {
                ForEach(FurnitureCatalog.categories, id: \.self) { category in
                    Menu(category) {
                        ForEach(FurnitureCatalog.all.filter { $0.category == category }) { entry in
                            Button(entry.name) { model.edit("Replace Furniture") { $0.replaceFurniture(item.id, withKind: entry.id, keepSize: item.scanObjectID != nil) } }
                        }
                    }
                }
            }
            if item.scanObjectID != nil {
                Label("From a scan. Replacing keeps the scanned size, position and any attached device.", systemImage: "camera.metering.matrix")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        // Adjustable pieces (L-shaped desk, sectional, shelving…) list their own shape settings here.
        let entry = FurnitureCatalog.item(item.kind)
        if !entry.options.isEmpty {
            let values = entry.optionValues(for: item)
            Section("Shape") {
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
        Section("Size") {
            LengthField(label: "Width", metres: item.size.width, units: units) { v in model.edit("Resize Furniture") { $0.updateFurniture(item.id) { $0.size.width = max(0.05, v) } } }
            LengthField(label: "Depth", metres: item.size.depth, units: units) { v in model.edit("Resize Furniture") { $0.updateFurniture(item.id) { $0.size.depth = max(0.05, v) } } }
            LengthField(label: "Height", metres: item.size.height, units: units) { v in model.edit("Resize Furniture") { $0.updateFurniture(item.id) { $0.size.height = max(0.01, v) } } }
            Button("Reset to Standard Size") { model.edit("Reset Size") { $0.updateFurniture(item.id) { $0.size = FurnitureCatalog.item(item.kind).size } } }
        }
        Section("Placement") {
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
        Section("Finish") {
            ColorRow(label: "Colour", value: item.color, swatches: Palette.furniture) { c in model.edit("Recolour Furniture") { $0.updateFurniture(item.id) { $0.color = c } } }
            Picker("Material", selection: Binding(get: { item.material }, set: { new in model.edit("Change Material") { $0.updateFurniture(item.id) { $0.material = new } } })) {
                ForEach(FurnitureMaterial.allCases, id: \.self) { Text($0.label).tag($0) }
            }
        }
        let attached = project.devices.filter { $0.furnitureID == item.id }
        if !attached.isEmpty {
            Section("Attached devices") {
                ForEach(attached) { device in
                    Button { model.select(.device(device.id)) } label: { Label("\(device.name) — \(device.entityID.isEmpty ? "no entity yet" : device.entityID)", systemImage: device.kind.sfSymbol) }
                        .buttonStyle(.link)
                }
            }
        }
        Section {
            Button("Duplicate") { model.duplicateSelection() }
            Button("Delete Furniture", role: .destructive) { model.deleteSelection() }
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
            NameField(label: "Entity ID", value: device.entityID, prompt: "light.living_room_lamp") { id in
                editDevice(device.id, "Change Entity") { $0.entityID = id.trimmingCharacters(in: .whitespaces).lowercased() }
            }
            EntitySearchButton { entity in
                editDevice(device.id, "Assign Entity") { d in
                    d.entityID = entity.entity_id
                    if d.name.isEmpty || d.name.hasSuffix(d.kind.label) { d.name = entity.name }
                }
            }
            if device.entityID.isEmpty {
                Label("No entity assigned yet — this device will be left out of exports.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.callout)
            } else if !device.hasValidEntityID {
                Label("Must look like light.something or switch.something (lowercase letters, numbers, underscores).", systemImage: "exclamationmark.triangle").foregroundStyle(.red).font(.callout)
            } else {
                let status = homeAssistant.status(of: device.entityID)
                Label(status.label, systemImage: "circle.fill").foregroundStyle(status.color).font(.callout)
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

/// The "Search Home Assistant…" button with its pop-up list.
private struct EntitySearchButton: View {
    let onPick: (HAEntity) -> Void
    @State private var showing = false
    var body: some View {
        Button("Search Home Assistant…") { showing = true }
            .popover(isPresented: $showing) {
                EntityPicker { entity in onPick(entity); showing = false }
            }
    }
}
