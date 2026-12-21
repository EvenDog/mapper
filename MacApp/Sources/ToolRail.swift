// ToolRail.swift
// The tool buttons that float over the drawing. They come in three strips, each placed by
// ContentView: the dock (drawing tools, furniture and devices) at the bottom middle (in a wide
// window it shows every tool at once; in a narrow one Map and Measure open a second row), the view
// options (grid, layers, zoom…) at the bottom right, and the selection buttons (duplicate,
// rotate, delete) at the top of the properties card.

import MapperCore
import SwiftUI

enum DockGroup {
    case build, measure

    init?(tool: Tool) {
        switch tool {
        case .drawRoom, .drawWall, .addOpening, .addCloset: self = .build
        case .measure, .drawDimension, .addLabel: self = .measure
        default: return nil
        }
    }
}

struct ToolRail: View {
    /// Which strip of buttons to show.
    enum Part { case dock(Binding<DockGroup?>), tools(DockGroup), allTools, viewOptions, selection }

    @ObservedObject var model: EditorModel
    /// Watched so the buttons switch on and off as the house changes.
    @ObservedObject var document: HouseDocument
    let part: Part
    @State private var measuringIn3D = false

    private var isPlan: Bool { model.mode.showsPlan }

    var body: some View {
        HStack(spacing: 6) {
            switch part {
            case .dock(let group):
                dock(group)
                    .onReceive(model.navigation3D.$measuring) { measuringIn3D = $0 }
            case .tools(.build):
                drawingTools
            case .tools(.measure):
                measuringTools
            case .allTools:
                allTools
                    .onReceive(model.navigation3D.$measuring) { measuringIn3D = $0 }
            case .viewOptions:
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        options
                        separator
                        group { zoomButtons }
                    }.fixedSize()
                    HStack {
                        Button { showOptions.toggle() } label: { RailIcon(systemImage: "slider.horizontal.3") }
                            .buttonStyle(.plain).help("View options")
                            .popover(isPresented: $showOptions) { HStack { options }.padding(8) }
                        separator
                        group { zoomButtons }
                    }
                }
            case .selection:
                group { selectionButtons }
            }
        }
    }

    // MARK: Groups

    @State private var showOptions = false

    @ViewBuilder private var options: some View {
        if isPlan {
            RailButton(title: "Hand: drag to pan, or hold Space", systemImage: "hand.raised", isActive: model.tool == .pan) {
                model.tool = model.tool == .pan ? .select : .pan
            }
            group { planViewOptions }
        }
        if model.mode.showsScene { group { model3DViewOptions } }
    }

    @ViewBuilder private func dock(_ expanded: Binding<DockGroup?>) -> some View {
        let group = expanded.wrappedValue
        DockButton("Select", "cursorarrow", active: group == nil && model.tool == .select && !libraryActive && !devicesActive && !measuringIn3D && !(model.mode.showsScene && model.moveIn3D)) {
            expanded.wrappedValue = nil
            if libraryActive || devicesActive { model.sidebarTab = .house }
            model.tool = .select
            model.navigation3D.setMeasuring(false)
            model.moveIn3D = false
        }
        DockButton("Map", "map", active: group == .build) {
            model.showPlan()
            model.tool = .select
            expanded.wrappedValue = group == .build ? nil : .build
        }
        DockButton("Devices", "powerplug", active: isAddingDevice || devicesActive) {
            expanded.wrappedValue = nil
            model.openBrowser(.devices)
            model.showDeviceGallery = true
        }
        DockButton("Zones", "square.dashed.inset.filled", active: model.tool == .drawZone) {
            expanded.wrappedValue = nil
            model.startZoneMapping()
        }
        .help("Outline an area that lights up with a Home Assistant entity")
        if isPlan {
            DockButton("Measure", "ruler", active: group == .measure) {
                model.tool = .select
                expanded.wrappedValue = group == .measure ? nil : .measure
            }
        } else {
            TapeButton(navigation: model.navigation3D)
        }
    }

    /// The wide dock: every tool visible and named, in four groups (pick, build, fill, measure).
    @ViewBuilder private var allTools: some View {
        RailButton(caption: "Select", title: "Select: click to pick, drag to move", systemImage: "cursorarrow",
                   isActive: model.tool == .select && !libraryActive && !devicesActive && !measuringIn3D) {
            if libraryActive || devicesActive { model.sidebarTab = .house }
            model.tool = .select
            model.navigation3D.setMeasuring(false)
            model.moveIn3D = false
        }
        separator
        group { drawingTools }
        separator
        group {
            RailButton(caption: "Furniture", title: "Furniture: browse the library, then click the plan to place", systemImage: "sofa", isActive: libraryActive || isAddingFurniture) {
                model.openBrowser(.library)
            }
            RailButton(caption: "Devices", title: "Devices: choose a light, plug or sensor to place", systemImage: "powerplug", isActive: isAddingDevice || devicesActive) {
                model.openBrowser(.devices)
                model.showDeviceGallery = true
            }
            RailButton(caption: "Zones", title: "Zones: outline an area that lights up with a Home Assistant entity", systemImage: "square.dashed.inset.filled", isActive: model.tool == .drawZone) {
                model.startZoneMapping()
            }
        }
        separator
        group { measuringTools }
    }

    @ViewBuilder private var drawingTools: some View {
        RailButton(caption: "Scan", title: "Import a Mapper Scan file", systemImage: "square.and.arrow.down") { model.importScanFromPanel() }
        RailButton(caption: "Wall", title: "Draw Walls: click corner to corner", systemImage: "pencil.line", isActive: model.tool == .drawWall) { model.tool = .drawWall }
        RailButton(caption: "Room", title: "Draw Rectangular Room: drag out a box", systemImage: "rectangle.dashed", isActive: model.tool == .drawRoom) { model.tool = .drawRoom }
        // Doors and windows come in several styles: pick one from the menu, then click the wall it goes in.
        Menu {
            ForEach(OpeningStyle.menuGroups(for: .door), id: \.name) { group in
                Section(group.name) {
                    ForEach(group.styles, id: \.self) { style in Button(style.label) { model.tool = .addOpening(.door, style) } }
                }
            }
        } label: { RailIcon(caption: "Door", systemImage: "door.left.hand.open", isActive: isAdding(.door)) }
            .railMenu(help: "Door: choose a type, then click a wall")
        Menu {
            ForEach(OpeningStyle.menuGroups(for: .window), id: \.name) { group in
                Section(group.name) {
                    ForEach(group.styles, id: \.self) { style in Button(style.label) { model.tool = .addOpening(.window, style) } }
                }
            }
        } label: { RailIcon(caption: "Window", systemImage: "window.vertical.closed", isActive: isAdding(.window)) }
            .railMenu(help: "Window: choose a type, then click a wall")
        Menu {
            Button("Plain Opening") { model.tool = .addOpening(.opening, nil) }
            Button("Arched Opening") { model.tool = .addOpening(.opening, .archway) }
            Button("Wall Niche (Recess)") { model.tool = .addOpening(.opening, .niche) }
        } label: { RailIcon(caption: "Opening", systemImage: "rectangle.portrait.split.2x1", isActive: isAdding(.opening)) }
            .railMenu(help: "Opening with no door: choose plain or arched, then click a wall")
        // A closet belongs to a room: pick where it is built, then click the wall it goes against.
        Menu {
            Section("Inside the room") {
                Button("Reach-In Closet") { model.tool = .addCloset(inside: true, walkIn: false) }
                Button("Walk-In Closet") { model.tool = .addCloset(inside: true, walkIn: true) }
            }
            Section("Behind a wall") {
                Button("Reach-In Closet") { model.tool = .addCloset(inside: false, walkIn: false) }
                Button("Walk-In Closet") { model.tool = .addCloset(inside: false, walkIn: true) }
            }
        } label: { RailIcon(caption: "Closet", systemImage: "cabinet", isActive: isAddingCloset) }
            .railMenu(help: "Closet: choose inside the room or behind a wall, then click the wall")
    }

    @ViewBuilder private var measuringTools: some View {
        RailButton(caption: "Tape", title: "Tape Measure: click two points to read the distance", systemImage: "ruler", isActive: model.tool == .measure) { model.tool = .measure }
        RailButton(caption: "Dimension", title: "Dimension Line: click two points to leave a measurement on the plan", systemImage: "arrow.left.and.line.vertical.and.arrow.right", isActive: model.tool == .drawDimension) { model.tool = .drawDimension }
        RailButton(caption: "Label", title: "Label: click to write text on the plan", systemImage: "textformat", isActive: model.tool == .addLabel) { model.tool = .addLabel }
    }

    private var libraryActive: Bool { browsing(.library) }
    private var devicesActive: Bool { browsing(.devices) }

    private func browsing(_ tab: WorkspaceTab) -> Bool {
        // The wide dock has no second row, so nothing is ever "expanded" there.
        let expanded: DockGroup?
        switch part {
        case .dock(let binding): expanded = binding.wrappedValue
        case .allTools: expanded = nil
        default: return false
        }
        return expanded == nil && model.showSidebar && model.sidebarTab == tab && model.tool == .select
            && !measuringIn3D && !(model.mode.showsScene && model.moveIn3D)
    }

    @ViewBuilder private var selectionButtons: some View {
        RailButton(title: "Duplicate (⌘D)", systemImage: "plus.square.on.square") { model.duplicateSelection() }
            .disabled(!canDuplicate)
        RailButton(title: "Rotate 90° (⌘R)", systemImage: "rotate.right") { model.rotateSelection(by: .pi / 2) }
            .disabled(!canRotate)
        RailButton(title: "Delete (⌫)", systemImage: "trash") { model.deleteSelection() }
            .disabled(model.selected.isEmpty)
    }

    @ViewBuilder private var planViewOptions: some View {
        RailButton(title: "Grid: show or hide the grid lines", systemImage: "grid", isActive: model.showGrid) { model.showGrid.toggle() }
        RailButton(title: "Snap to Grid: things you draw or drag land on the grid lines", systemImage: "circle.grid.cross", isActive: model.snapToGrid) { model.snapToGrid.toggle() }
        RailButton(title: "Measurements: show wall lengths", systemImage: "arrow.left.and.right", isActive: model.showWallLengths) { model.showWallLengths.toggle() }
        // Layers: tick or untick each kind of thing to show or hide it while you work.
        Menu {
            Toggle("Structure Only", isOn: $model.structureOnly)
            Divider()
            ForEach(PlanLayer.allCases.filter { !model.structureOnly || $0 == .roomLabels || $0 == .annotations }, id: \.self) { layer in
                Toggle(layer.label, isOn: Binding(get: { !model.hiddenLayers.contains(layer) },
                                                  set: { show in if show { model.hiddenLayers.remove(layer) } else { model.hiddenLayers.insert(layer) } }))
            }
            Divider()
            Toggle("Smart Furniture Placement", isOn: $model.smartPlacement)
            Button("Show Everything") { model.structureOnly = false; model.hiddenLayers = [] }.disabled(model.hiddenLayers.isEmpty && !model.structureOnly)
        } label: { RailIcon(systemImage: "square.3.layers.3d", isActive: model.structureOnly || !model.hiddenLayers.isEmpty) }
            .railMenu(help: "Layers: show or hide furniture, devices, zones, names, room type colours, labels and the tracing picture")
    }

    @ViewBuilder private var model3DViewOptions: some View {
        RailButton(title: "Move: when on, dragging moves furniture instead of orbiting the camera", systemImage: "hand.draw", isActive: model.moveIn3D) {
            model.navigation3D.setMeasuring(false)
            model.moveIn3D.toggle()
        }
            .disabled(model.explorationMode == .walk || model.explorationMode == .stack)
        RailButton(title: "Cutaway: lower the walls that block the view", systemImage: "square.3.layers.3d.down.right", isActive: model.cutaway) { model.cutaway.toggle() }
            .disabled(model.explorationMode == .walk)
        RailButton(title: "Ceilings: show or hide ceilings", systemImage: "rectangle.tophalf.inset.filled", isActive: model.showCeilings) { model.showCeilings.toggle() }
        RailButton(title: "Save this camera angle as a dashboard view", systemImage: "camera") { model.addView(scope: model.scope, mode: .dollhouse3D) }
            .disabled(model.explorationMode == .walk || model.explorationMode == .stack)
    }

    @ViewBuilder private var zoomButtons: some View {
        RailButton(title: "Zoom Out", systemImage: "minus.magnifyingglass") { if isPlan { model.zoomPlan?(0.8) } else { model.navigation3D.zoom(0.8) } }
            .disabled(model.mode == .dashboard)
        RailButton(title: "Zoom In", systemImage: "plus.magnifyingglass") { if isPlan { model.zoomPlan?(1.25) } else { model.navigation3D.zoom(1.25) } }
            .disabled(model.mode == .dashboard)
        RailButton(title: "Zoom to Fit (⌘0)", systemImage: "arrow.up.left.and.arrow.down.right") { model.planTransform = nil; model.resetCamera3D.toggle() }
            .disabled(model.mode == .dashboard)
    }

    // MARK: Helpers

    /// One group of buttons, side by side.
    private func group<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 2, content: content)
    }

    /// The thin line between two groups.
    private var separator: some View {
        Rectangle().fill(.separator).frame(width: 1, height: 20)
    }

    /// Whether the current tool is "add a door / window / opening" of the given kind.
    private func isAdding(_ kind: OpeningKind) -> Bool {
        // "if case" checks which enum case a value is, and here pulls out the kind stored inside it.
        if case .addOpening(let current, _) = model.tool { return current == kind }
        return false
    }
    private var isAddingCloset: Bool { if case .addCloset = model.tool { true } else { false } }
    private var isAddingDevice: Bool { if case .addDevice = model.tool { true } else { false } }
    private var isAddingFurniture: Bool { if case .addFurniture = model.tool { true } else { false } }

    private var canDuplicate: Bool {
        if model.arrangeItems.count > 1 { return true }
        return switch model.selection {
        case .room, .furniture, .opening, .view, .device, .zone, .label: true
        default: false
        }
    }
    private var canRotate: Bool {
        if model.selected.count > 1 { return model.arrangeItems.contains { if case .furniture = $0 { true } else { false } } }
        return switch model.selection {
        case .room, .furniture: true
        default: false
        }
    }
}

/// The Arrange choices (line up, space out, flip, copy and paste the selected furniture and devices).
/// Shown inside the window's More menu.
struct ArrangeMenuItems: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        let count = model.arrangeItems.count
        Section("Align") {
            Button { model.alignSelection(.left) } label: { Label("Left Edges", systemImage: "align.horizontal.left") }
            Button { model.alignSelection(.centerX) } label: { Label("Centres (Left to Right)", systemImage: "align.horizontal.center") }
            Button { model.alignSelection(.right) } label: { Label("Right Edges", systemImage: "align.horizontal.right") }
            Button { model.alignSelection(.top) } label: { Label("Top Edges", systemImage: "align.vertical.top") }
            Button { model.alignSelection(.centerY) } label: { Label("Centres (Top to Bottom)", systemImage: "align.vertical.center") }
            Button { model.alignSelection(.bottom) } label: { Label("Bottom Edges", systemImage: "align.vertical.bottom") }
        }
        .disabled(count < 2)
        Section("Space Evenly") {
            Button { model.distributeSelection(.horizontal) } label: { Label("Left to Right", systemImage: "distribute.horizontal.center") }
            Button { model.distributeSelection(.vertical) } label: { Label("Top to Bottom", systemImage: "distribute.vertical.center") }
        }
        .disabled(count < 3)
        Section("Flip") {
            Button { model.flipSelection(.horizontal) } label: { Label("Left to Right", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right") }
            Button { model.flipSelection(.vertical) } label: { Label("Top to Bottom", systemImage: "arrow.up.and.down.righttriangle.up.righttriangle.down") }
        }
        Section("Clipboard") {
            Button("Copy (⌘C)") { model.copySelection() }
            Button("Paste (⌘V)") { model.pasteClipboard() }.disabled(EditorModel.clipboard == nil)
        }
    }
}

/// The look of one rail icon: a fixed-size picture that gets a coloured background when its tool is in use.
struct RailIcon: View {
    static let width: CGFloat = 32
    var caption: String? = nil
    let systemImage: String
    var isActive = false
    var isHovering = false
    /// False when the button has been switched off with `.disabled(true)`.
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        VStack(spacing: 3) {
            Image(systemName: systemImage).font(.system(size: 15)).frame(height: 18)
            if let caption { Text(caption).font(.caption).lineLimit(1) }
        }
            .frame(width: caption == nil ? Self.width : 58, height: caption == nil ? 28 : 42)
            .foregroundStyle(isActive ? Color.onMapperAccent : Color.primary)
            .background(isActive ? Color.mapperAccent : Color.primary.opacity(isHovering && isEnabled ? 0.1 : 0),
                        in: RoundedRectangle(cornerRadius: 6))
            .opacity(isEnabled ? 1 : 0.3)
            .contentShape(Rectangle())      // makes the whole square clickable, not just the drawn lines
    }
}

/// One icon button on the rail. `title` is shown as the tooltip when the mouse rests on the button.
struct RailButton: View {
    var caption: String? = nil
    let title: String
    let systemImage: String
    var isActive = false
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) { RailIcon(caption: caption, systemImage: systemImage, isActive: isActive, isHovering: isHovering) }
            .buttonStyle(.plain)
            .onHover { isHovering = $0 }
            .help(title)
            .accessibilityLabel(title)
    }
}

private extension View {
    /// Makes a drop-down menu look like the other rail buttons (no border, no little arrow).
    func railMenu(help: String) -> some View {
        self.menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(help)
            .accessibilityLabel(help)
    }
}

private struct DockButton: View {
    let title: String
    let icon: String
    let active: Bool
    let action: () -> Void
    @State private var hovering = false

    init(_ title: String, _ icon: String, active: Bool, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.active = active
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 17)).frame(height: 20)
                Text(title).font(.system(size: 12, weight: .medium))
            }
            .frame(width: 72, height: 50)
            .foregroundStyle(active ? Color.onMapperAccent : Color.primary)
            .background(active ? Color.mapperAccent : Color.primary.opacity(hovering ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(title)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

private struct TapeButton: View {
    @ObservedObject var navigation: Navigation3D

    var body: some View {
        DockButton("Measure", "ruler", active: navigation.measuring) {
            navigation.setMeasuring(!navigation.measuring)
        }
        .disabled(navigation.pose.mode == .stack)
        .help("Measure between two points in 3D")
    }
}

/// Compact actions shared by the plan and 3D workspace.
struct SelectionActions: View {
    @ObservedObject var model: EditorModel
    @ObservedObject var document: HouseDocument

    var body: some View {
        HStack(spacing: 12) {
            switch model.selection {
            case .furniture(let id):
                if let piece = document.project.furniture(id) {
                    Button("Rotate", systemImage: "rotate.right") { model.rotateSelection(by: .pi / 2) }
                    Button("Duplicate", systemImage: "plus.square.on.square") { model.duplicateSelection() }
                    Menu {
                        ReplacementChoices(model: model, item: piece)
                    } label: { Label("Replace", systemImage: "arrow.left.arrow.right") }
                        .menuStyle(.borderlessButton).tint(.mapperAccentLine).fixedSize()
                    Button(role: .destructive) { model.deleteSelection() } label: { Image(systemName: "trash") }
                        .help("Delete furniture")
                }
            case .wall(let id):
                if let wall = document.project.wall(id) {
                    if !wall.isOpenEdge && wall.railing != true {
                        Button("Add Door", systemImage: "door.left.hand.open") { model.addOpening(kind: .door, toWall: id) }
                        Button("Window", systemImage: "window.vertical.closed") { model.addOpening(kind: .window, toWall: id) }
                    }
                    Button("Split", systemImage: "scissors") { model.splitWall(id) }
                        .disabled(wall.geometryLocked == true)
                    let locked = wall.geometryLocked == true
                    Button(locked ? "Unlock" : "Lock", systemImage: locked ? "lock.open" : "lock") {
                        model.edit(locked ? "Unlock Wall" : "Lock Wall") {
                            $0.updateWall(id) { $0.geometryLocked = locked ? nil : true }
                        }
                    }
                }
            case .room(let id):
                if let room = document.project.room(id) {
                    Button("Rotate", systemImage: "rotate.right") { model.rotateSelection(by: .pi / 2) }
                    Button("Duplicate", systemImage: "plus.square.on.square") { model.duplicateSelection() }
                    if !room.isCloset {
                        Button(model.scope == .room(id) ? "Show Floor" : "Isolate", systemImage: "viewfinder") {
                            model.scope = model.scope == .room(id) ? model.project.scope(forFloor: model.floorIndex) : .room(id)
                            model.planTransform = nil
                        }
                    }
                }
            default: EmptyView()
            }
        }
        .font(.callout)
        .buttonStyle(.plain)
        .fixedSize()
        .padding(.horizontal, 13).padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
    }
}
