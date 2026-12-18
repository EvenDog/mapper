// ContentView.swift
// The main window: sidebar (rooms/objects/devices/views) on the left, the 2D plan, 3D model
// or dashboard preview in the middle, and the properties inspector on the right. The toolbar
// switches between 2D and 3D and holds the drawing tools.

import MapperCore
import SwiftUI

struct ContentView: View {
    @ObservedObject var document: HouseDocument
    @StateObject private var model: EditorModel
    @Environment(\.undoManager) private var undoManager
    /// Whether this window is the one in front (`.key`). Used to tell the scan inbox which house is active.
    @Environment(\.controlActiveState) private var windowState
    @State private var showInspector = true

    init(document: HouseDocument) {
        self.document = document
        // StateObject(wrappedValue:) creates the editor model once and keeps it for the window's lifetime.
        _model = StateObject(wrappedValue: EditorModel(document: document))
    }

    var body: some View {
        NavigationSplitView {
            SidebarView(model: model, document: document)
                .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 340)
        } detail: {
            VStack(spacing: 0) {
                ZStack {
                    switch model.mode {
                    case .plan: PlanCanvas(model: model, document: document)
                    case .model3D: Scene3DView(model: model, document: document)
                    case .dashboard: DashboardView(model: model, document: document)
                    }
                    if document.project.allRooms.isEmpty && model.mode != .dashboard && model.tool == .select { emptyState }
                }
                statusBar
            }
            .inspector(isPresented: $showInspector) {
                InspectorView(model: model, document: document)
                    .inspectorColumnWidth(min: 280, ideal: 310, max: 400)
            }
        }
        .toolbar { toolbar }
        .focusedSceneValue(\.editorModel, model)
        .onAppear {
            model.undoManager = undoManager
            ScanInbox.shared.editorAppeared(model)
        }
        .onChange(of: windowState) { _, new in
            if new == .key { ScanInbox.shared.activeEditor = model }
        }
        .onChange(of: undoManager) { _, new in model.undoManager = new }
        .alert(item: $model.alert) { info in
            Alert(title: Text(info.title), message: Text(info.message), dismissButton: .default(Text("OK")))
        }
    }

    /// Shown over an empty canvas so a new project is never a blank dead end.
    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "house").font(.system(size: 44)).foregroundStyle(.secondary)
            Text("Start your house").font(.title2.bold())
            Text("Import a scan from the iPhone app, draw rooms by hand, or explore the furnished sample.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
            HStack {
                Button("Import Scan…") { model.importScanFromPanel() }
                Button("Draw a Room") { model.mode = .plan; model.tool = .drawRoom }
                Button("Load Sample House") { model.loadSampleHouse() }.buttonStyle(.borderedProminent)
            }
        }
        .padding(28)
        .frame(maxWidth: 440)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }

    private var statusBar: some View {
        HStack {
            Text(model.mode == .plan ? model.tool.hint
                 : model.mode == .model3D ? (model.moveIn3D ? "Move mode: drag furniture or devices across the floor. Turn Move off to orbit."
                                                            : "Drag to orbit, two-finger drag to pan, pinch or scroll to zoom. Click to select.")
                 : "This is the picture Home Assistant will show. Device controls stay live on top of it.")
                .font(.callout).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
            if model.tool != .select && model.mode == .plan {
                Button("Done (Esc)") { model.tool = .select }.controlSize(.small)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 5)
        .background(.bar)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Picker("View", selection: $model.mode) {
                ForEach(EditorMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .help("Switch between the 2D plan, the 3D model and the dashboard preview")
        }
        ToolbarItemGroup(placement: .navigation) {
            Picker("Showing", selection: Binding(get: { model.scope }, set: { model.scope = $0; model.planTransform = nil })) {
                Text("Whole House").tag(ViewScope.wholeHouse)
                ForEach(document.project.allRooms) { Text($0.name).tag(ViewScope.room($0.id)) }
            }
            .help("Show the whole house or a single room")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            if model.mode == .plan {
                Button { model.tool = .select } label: { Label("Select", systemImage: "cursorarrow") }
                    .help("Select and move things")
                Menu {
                    Button("Draw Walls (click corner to corner)") { model.tool = .drawWall }
                    Button("Draw Rectangular Room (drag)") { model.tool = .drawRoom }
                    Divider()
                    // Pick a type, then click the wall it goes in.
                    Menu("Door") {
                        ForEach(OpeningStyle.styles(for: .door), id: \.self) { style in
                            Button(style.label) { model.tool = .addOpening(.door, style) }
                        }
                    }
                    Menu("Window") {
                        ForEach(OpeningStyle.styles(for: .window), id: \.self) { style in
                            Button(style.label) { model.tool = .addOpening(.window, style) }
                        }
                    }
                    Button("Plain Opening (no door)") { model.tool = .addOpening(.opening, nil) }
                } label: { Label("Build", systemImage: "square.and.pencil") }
                .help("Draw rooms and walls, add doors and windows")
            }
            if model.mode != .dashboard {
                Menu {
                    ForEach(FurnitureCatalog.categories, id: \.self) { category in
                        Section(category) {
                            ForEach(FurnitureCatalog.all.filter { $0.category == category && $0.id != "box" }) { item in
                                Button(item.name) {
                                    // In 2D you click where it goes; in 3D it lands in the middle of the current room.
                                    if model.mode == .plan { model.tool = .addFurniture(item.id) } else { model.addFurniture(kind: item.id, atWorld: nil) }
                                }
                            }
                        }
                    }
                } label: { Label("Furniture", systemImage: "sofa") }
                .help("Add furniture from the library")
                Menu {
                    ForEach(DeviceKind.allCases, id: \.self) { kind in
                        Button { if model.mode == .plan { model.tool = .addDevice(kind) } else { model.addDevice(kind: kind, atWorld: nil) } } label: {
                            Label(kind.label, systemImage: kind.sfSymbol)
                        }
                    }
                } label: { Label("Device", systemImage: "lightbulb") }
                .help("Place a Home Assistant light, lamp, plug or switch")
            }
            if model.mode == .plan {
                Toggle(isOn: $model.showWallLengths) { Label("Measurements", systemImage: "ruler") }
                    .help("Show wall lengths")
            }
            if model.mode == .model3D {
                Toggle(isOn: $model.moveIn3D) { Label("Move", systemImage: "hand.draw") }
                    .help("When on, dragging moves furniture instead of orbiting the camera")
                Toggle(isOn: $model.cutaway) { Label("Cutaway", systemImage: "square.3.layers.3d.down.right") }
                    .help("Lower the walls that block the view")
                Toggle(isOn: $model.showCeilings) { Label("Ceilings", systemImage: "rectangle.tophalf.inset.filled") }
                    .help("Show or hide ceilings")
                Button { model.addView(scope: model.scope, mode: .dollhouse3D) } label: { Label("Save as Dashboard View", systemImage: "camera") }
                    .help("Save this camera angle as a dashboard view")
            }
            Button { model.planTransform = nil; model.resetCamera3D.toggle() } label: { Label("Zoom to Fit", systemImage: "arrow.up.left.and.arrow.down.right") }
                .help("Fit everything in the window")
            Toggle(isOn: $showInspector) { Label("Inspector", systemImage: "sidebar.right") }
                .help("Show or hide the properties panel")
        }
    }
}
