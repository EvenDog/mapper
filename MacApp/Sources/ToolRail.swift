// ToolRail.swift
// The tool rail: the strip of icon buttons beside the drawing area. It holds every editing
// action (undo, drawing tools, furniture and devices, view options, zoom, import/export) in
// named groups. It can run along the top of the window or down the left side; the choice is
// made in Mapper → Settings… and remembered between launches.

import MapperCore
import SwiftUI

/// Where the tool rail sits in the window.
enum ToolRailPosition: String, CaseIterable {
    case top = "Top", left = "Left"
    /// The name the choice is saved under in the app's preferences.
    static let storageKey = "toolRailPosition"
}

struct ToolRail: View {
    @ObservedObject var model: EditorModel
    /// Watched so the Undo and Redo buttons switch on and off as the house changes.
    @ObservedObject var document: HouseDocument
    /// true = down the left side (two buttons wide); false = along the top (one row).
    let isVertical: Bool
    @State private var showFurnitureGallery = false
    @State private var showDeviceGallery = false

    private var isPlan: Bool { model.mode.showsPlan }

    var body: some View {
        // AnyLayout lets one piece of code lay its contents out as a row or as a column.
        let layout = isVertical ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 6))
        // The scroll view is only a safety net: if the window is too small to show every button, the rail scrolls.
        ScrollView(isVertical ? .vertical : .horizontal, showsIndicators: false) {
            layout {
                group { historyButtons }
                separator
                group { drawingTools }.disabled(!isPlan)
                separator
                group { libraryButtons }.disabled(model.mode == .dashboard)
                separator
                group { selectionButtons }
                separator
                if isPlan {
                    group { planViewOptions }
                    separator
                }
                if model.mode.showsScene {
                    group { model3DViewOptions }
                    separator
                }
                group { zoomButtons }
                separator
                group { fileButtons }
            }
            .padding(6)
        }
        // A vertical scroll view takes all the width it is offered, so the left rail is pinned to
        // exactly two buttons wide (plus the gap between them and the padding on each side).
        .frame(width: isVertical ? RailIcon.width * 2 + 2 + 12 : nil)
        .background(.bar)
    }

    // MARK: Groups

    @ViewBuilder private var historyButtons: some View {
        RailButton(title: "Undo (⌘Z)", systemImage: "arrow.uturn.backward") { model.undoManager?.undo() }
            .disabled(!(model.undoManager?.canUndo ?? false))
        RailButton(title: "Redo (⇧⌘Z)", systemImage: "arrow.uturn.forward") { model.undoManager?.redo() }
            .disabled(!(model.undoManager?.canRedo ?? false))
    }

    @ViewBuilder private var drawingTools: some View {
        RailButton(title: "Select: click to select, Shift-click or drag a box for several, drag to move", systemImage: "cursorarrow", isActive: isPlan && model.tool == .select) { model.tool = .select }
        RailButton(title: "Hand: drag to slide the plan around (or hold Space in any tool)", systemImage: "hand.raised", isActive: model.tool == .pan) { model.tool = .pan }
        RailButton(title: "Draw Walls: click corner to corner", systemImage: "pencil.line", isActive: model.tool == .drawWall) { model.tool = .drawWall }
        RailButton(title: "Draw Rectangular Room: drag out a box", systemImage: "rectangle.dashed", isActive: model.tool == .drawRoom) { model.tool = .drawRoom }
        // Doors and windows come in several styles: pick one from the menu, then click the wall it goes in.
        Menu {
            ForEach(OpeningStyle.menuGroups(for: .door), id: \.name) { group in
                Section(group.name) {
                    ForEach(group.styles, id: \.self) { style in Button(style.label) { model.tool = .addOpening(.door, style) } }
                }
            }
        } label: { RailIcon(systemImage: "door.left.hand.open", isActive: isAdding(.door)) }
            .railMenu(help: "Door: choose a type, then click a wall")
        Menu {
            ForEach(OpeningStyle.menuGroups(for: .window), id: \.name) { group in
                Section(group.name) {
                    ForEach(group.styles, id: \.self) { style in Button(style.label) { model.tool = .addOpening(.window, style) } }
                }
            }
        } label: { RailIcon(systemImage: "window.vertical.closed", isActive: isAdding(.window)) }
            .railMenu(help: "Window: choose a type, then click a wall")
        Menu {
            Button("Plain Opening") { model.tool = .addOpening(.opening, nil) }
            Button("Arched Opening") { model.tool = .addOpening(.opening, .archway) }
            Button("Wall Niche (Recess)") { model.tool = .addOpening(.opening, .niche) }
        } label: { RailIcon(systemImage: "rectangle.portrait.split.2x1", isActive: isAdding(.opening)) }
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
        } label: { RailIcon(systemImage: "cabinet", isActive: isAddingCloset) }
            .railMenu(help: "Closet: choose inside the room or behind a wall, then click the wall")
        RailButton(title: "Zone: outline an area of floor that lights up on the dashboard while a light or sensor is on", systemImage: "square.dashed.inset.filled", isActive: model.tool == .drawZone) { model.tool = .drawZone }
        RailButton(title: "Tape Measure: click two points to read the distance", systemImage: "ruler", isActive: model.tool == .measure) { model.tool = .measure }
        RailButton(title: "Dimension Line: click two points to leave a measurement on the plan", systemImage: "arrow.left.and.line.vertical.and.arrow.right", isActive: model.tool == .drawDimension) { model.tool = .drawDimension }
        RailButton(title: "Label: click to write text on the plan", systemImage: "textformat", isActive: model.tool == .addLabel) { model.tool = .addLabel }
    }

    @ViewBuilder private var libraryButtons: some View {
        RailButton(title: "Furniture: pick a piece from the library", systemImage: "sofa", isActive: isAddingFurniture) { showFurnitureGallery = true }
            .popover(isPresented: $showFurnitureGallery, arrowEdge: isVertical ? .trailing : .bottom) {
                FurnitureGallery { item in
                    showFurnitureGallery = false
                    // In 2D you click where it goes; in 3D it lands in the middle of the current room.
                    if isPlan { model.tool = .addFurniture(item.id) } else { model.addFurniture(kind: item.id, atWorld: nil) }
                }
            }
        RailButton(title: "Device: place a Home Assistant light, sensor, thermostat, lock, camera, TV and more", systemImage: "lightbulb", isActive: isAddingDevice) { showDeviceGallery = true }
            .popover(isPresented: $showDeviceGallery, arrowEdge: isVertical ? .trailing : .bottom) {
                DeviceGallery { kind in
                    showDeviceGallery = false
                    if isPlan { model.tool = .addDevice(kind) } else { model.addDevice(kind: kind, atWorld: nil) }
                }
            }
    }

    @ViewBuilder private var selectionButtons: some View {
        RailButton(title: "Duplicate (⌘D)", systemImage: "plus.square.on.square") { model.duplicateSelection() }
            .disabled(!canDuplicate)
        RailButton(title: "Rotate 90° (⌘R)", systemImage: "rotate.right") { model.rotateSelection(by: .pi / 2) }
            .disabled(!canRotate)
        RailButton(title: "Delete (⌫)", systemImage: "trash") { model.deleteSelection() }
            .disabled(model.selected.isEmpty)
        // Lining up, spacing out and flipping the selected furniture and devices.
        Menu {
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
        } label: { RailIcon(systemImage: "align.horizontal.left") }
            .railMenu(help: "Arrange: line up, space out, flip, copy and paste the selected furniture and devices")
            .disabled(model.arrangeItems.isEmpty && EditorModel.clipboard == nil)
    }

    @ViewBuilder private var planViewOptions: some View {
        RailButton(title: "Grid: show or hide the grid lines", systemImage: "grid", isActive: model.showGrid) { model.showGrid.toggle() }
        RailButton(title: "Snap to Grid: things you draw or drag land on the grid lines", systemImage: "circle.grid.cross", isActive: model.snapToGrid) { model.snapToGrid.toggle() }
        RailButton(title: "Measurements: show wall lengths", systemImage: "arrow.left.and.right", isActive: model.showWallLengths) { model.showWallLengths.toggle() }
        // Layers: tick or untick each kind of thing to show or hide it while you work.
        Menu {
            ForEach(PlanLayer.allCases, id: \.self) { layer in
                Toggle(layer.label, isOn: Binding(get: { !model.hiddenLayers.contains(layer) },
                                                  set: { show in if show { model.hiddenLayers.remove(layer) } else { model.hiddenLayers.insert(layer) } }))
            }
            Divider()
            Button("Show Everything") { model.hiddenLayers = [] }.disabled(model.hiddenLayers.isEmpty)
        } label: { RailIcon(systemImage: "square.3.layers.3d", isActive: !model.hiddenLayers.isEmpty) }
            .railMenu(help: "Layers: show or hide furniture, devices, zones, names, room type colours, labels and the tracing picture")
    }

    @ViewBuilder private var model3DViewOptions: some View {
        RailButton(title: "Move: when on, dragging moves furniture instead of orbiting the camera", systemImage: "hand.draw", isActive: model.moveIn3D) { model.moveIn3D.toggle() }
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

    @ViewBuilder private var fileButtons: some View {
        RailButton(title: "Import Scan… (⇧⌘I)", systemImage: "square.and.arrow.down") { model.importScanFromPanel() }
        RailButton(title: "Export Home Assistant Dashboard… (⇧⌘E)", systemImage: "square.and.arrow.up") { model.exportDashboard(views: nil) }
        RailButton(title: "Export Plan as PDF or PNG, to scale… (⇧⌘P)", systemImage: "printer") { model.showPlanExport = true }
    }

    // MARK: Helpers

    /// Lays a group's buttons out in one row (top rail) or two columns (left rail).
    @ViewBuilder private func group<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        if isVertical {
            LazyVGrid(columns: [GridItem(.fixed(RailIcon.width), spacing: 2), GridItem(.fixed(RailIcon.width))], spacing: 2, content: content)
        } else {
            HStack(spacing: 2, content: content)
        }
    }

    /// The thin line between two groups.
    private var separator: some View {
        Rectangle().fill(.separator)
            .frame(width: isVertical ? RailIcon.width * 2 : 1, height: isVertical ? 1 : 20)
    }

    /// Whether the current tool is "add a door / window / opening" of the given kind.
    private func isAdding(_ kind: OpeningKind) -> Bool {
        // "if case" checks which enum case a value is, and here pulls out the kind stored inside it.
        if case .addOpening(let current, _) = model.tool { return current == kind }
        return false
    }
    private var isAddingCloset: Bool { if case .addCloset = model.tool { true } else { false } }
    private var isAddingFurniture: Bool { if case .addFurniture = model.tool { true } else { false } }
    private var isAddingDevice: Bool { if case .addDevice = model.tool { true } else { false } }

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

/// The look of one rail icon: a fixed-size picture that gets a coloured background when its tool is in use.
struct RailIcon: View {
    static let width: CGFloat = 32
    let systemImage: String
    var isActive = false
    var isHovering = false
    /// False when the button has been switched off with `.disabled(true)`.
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 15))
            .frame(width: Self.width, height: 28)
            .foregroundStyle(isActive ? Color.white : Color.primary)
            .background(isActive ? Color.accentColor : Color.primary.opacity(isHovering && isEnabled ? 0.1 : 0),
                        in: RoundedRectangle(cornerRadius: 6))
            .opacity(isEnabled ? 1 : 0.3)
            .contentShape(Rectangle())      // makes the whole square clickable, not just the drawn lines
    }
}

/// One icon button on the rail. `title` is shown as the tooltip when the mouse rests on the button.
struct RailButton: View {
    let title: String
    let systemImage: String
    var isActive = false
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) { RailIcon(systemImage: systemImage, isActive: isActive, isHovering: isHovering) }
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
