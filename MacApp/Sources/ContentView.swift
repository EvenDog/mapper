// ContentView.swift
// The main window: sidebar (rooms/objects/devices/views) on the left, the 2D plan, 3D model
// or dashboard preview in the middle, and the properties inspector on the right. The title bar
// switches between 2D, 3D and the dashboard; the tool rail (ToolRail.swift) holds the tools.

import MapperCore
import SwiftUI

struct ContentView: View {
    @ObservedObject var document: HouseDocument
    @StateObject private var model: EditorModel
    @Environment(\.undoManager) private var undoManager
    /// Whether this window is the one in front (`.key`). Used to tell the scan inbox which house is active.
    @Environment(\.controlActiveState) private var windowState
    @State private var showInspector = true
    /// True once this window's house has had a room in it. After that the "Start your house" panel
    /// never comes back, even if Undo or Delete empties the house again.
    @State private var houseWasStarted = false
    /// Where the tool rail sits; chosen in Settings (see SettingsView.swift).
    @AppStorage(ToolRailPosition.storageKey) private var railPosition = ToolRailPosition.top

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
            // The rail goes above the drawing (a column: VStack) or to its left (a row: HStack).
            let railIsVertical = railPosition == .left
            let layout = railIsVertical ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                ToolRail(model: model, document: document, isVertical: railIsVertical)
                Divider()
                VStack(spacing: 0) {
                    ZStack {
                        switch model.mode {
                        case .plan: PlanCanvas(model: model, document: document)
                        case .model3D: scene
                        case .split:
                            HSplitView {
                                PlanCanvas(model: model, document: document)
                                    .frame(minWidth: 210, maxWidth: .infinity, maxHeight: .infinity)
                                    .clipped()
                                scene.frame(minWidth: 236, maxWidth: .infinity, maxHeight: .infinity)
                                    .clipped()
                            }
                        case .dashboard: DashboardView(model: model, document: document)
                        }
                        if document.project.allRooms.isEmpty && !houseWasStarted && model.mode != .dashboard && model.tool == .select { emptyState }
                    }
                    statusBar
                }
                .inspector(isPresented: $showInspector) {
                    InspectorView(model: model, document: document)
                        .inspectorColumnWidth(min: 280, ideal: 310, max: 400)
                }
            }
        }
        .toolbar { toolbar }
        .focusedSceneValue(\.editorModel, model)
        .onAppear {
            model.undoManager = undoManager
            ScanInbox.shared.editorAppeared(model)
            if !document.project.allRooms.isEmpty { houseWasStarted = true }
        }
        // onChange runs its code each time the watched value changes: here, when the first room appears.
        .onChange(of: document.project.allRooms.isEmpty) { _, houseIsEmpty in
            if !houseIsEmpty { houseWasStarted = true }
        }
        .onChange(of: windowState) { _, new in
            if new == .key { ScanInbox.shared.activeEditor = model }
        }
        .onChange(of: undoManager) { _, new in model.undoManager = new }
        // A sheet is a panel that slides down over the window until it is dismissed.
        .sheet(item: $model.scanReview) { ScanReviewSheet(model: model, review: $0) }
        .sheet(isPresented: $model.showPlanExport) { ExportPlanView(model: model, document: document) }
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
                Button("Draw a Room") { model.showPlan(); model.tool = .drawRoom }
                Button("Load Sample House") { model.loadSampleHouse() }.buttonStyle(.borderedProminent)
            }
        }
        .padding(28)
        .frame(maxWidth: 440)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }

    private var scene: some View {
        Scene3DView(model: model, document: document)
            .overlay { ExplorationControls(model: model, navigation: model.navigation3D) }
    }

    private var statusBar: some View {
        HStack {
            Text(model.mode == .split && model.tool == .select ? "Edit the plan on the left · " + model.navigationHint
                 : model.mode.showsPlan ? model.tool.hint
                 : model.mode == .model3D ? model.navigationHint
                 : "This is the picture Home Assistant will show. Device controls stay live on top of it.")
                .font(.callout).foregroundStyle(.secondary).lineLimit(1)
            Spacer()
            if model.tool != .select && model.mode.showsPlan {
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
            .help("Switch between 2D, split editing, 3D and the dashboard preview")
        }
        ToolbarItemGroup(placement: .navigation) {
            Picker("Showing", selection: Binding(get: { model.scope }, set: { model.scope = $0; model.planTransform = nil })) {
                // One floor: "Whole House" then its rooms. Several: each floor's name, with its rooms indented beneath.
                let project = document.project, hasFloors = project.floors.count > 1
                ForEach(Array(project.floors.enumerated()), id: \.element.id) { index, floor in
                    Text(hasFloors ? floor.name : "Whole House").tag(project.scope(forFloor: index))
                    ForEach(floor.rooms.filter { !$0.isCloset }) { Text(hasFloors ? "    \($0.name)" : $0.name).tag(ViewScope.room($0.id)) }
                }
            }
            .help("Choose the floor, or a single room, to show")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Toggle(isOn: $showInspector) { Label("Inspector", systemImage: "sidebar.right") }
                .help("Show or hide the properties panel")
        }
    }
}
