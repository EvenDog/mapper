// ContentView.swift
// The main window. The drawing (2D plan, 3D model, both side by side, or the dashboard preview)
// fills the whole window, and everything else floats on top of it as rounded cards: the room
// list on the left, the properties of the selected thing on the right, and the tools along the
// bottom (ToolRail.swift). The title bar switches between the views.

import MapperCore
import MapperRender
import SwiftUI

struct ContentView: View {
    @ObservedObject var document: HouseDocument
    @StateObject private var model: EditorModel
    @Environment(\.undoManager) private var undoManager
    /// Whether this window is the one in front (`.key`). Used to tell the scan inbox which house is active.
    @Environment(\.controlActiveState) private var windowState
    /// True while the gear button is showing the house's own settings in the properties card.
    @State private var showHouseSettings = false
    /// True once this window's house has had a room in it. After that the "Map your home" panel
    /// never comes back, even if Undo or Delete empties the house again.
    @State private var houseWasStarted = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var panelMotion: Animation? { reduceMotion ? nil : .easeOut(duration: 0.16) }
    @State private var group: DockGroup?
    /// The window's width, kept so the dock can show every tool when there is room (see `wideDock`).
    @State private var windowWidth: CGFloat = 0
    /// The narrowest window that fits the hint, the wide dock and the view options side by side.
    private static let wideDockMinimum: CGFloat = 1430
    /// True when the dock shows every tool at once. Only in 2D: the drawing tools do nothing in 3D,
    /// and Split needs the room for its extra view options.
    private var wideDock: Bool { model.mode == .plan && windowWidth >= Self.wideDockMinimum }
    /// The second row of tools that is open, if any. The wide dock never has one.
    private var openGroup: DockGroup? { wideDock ? nil : group }
    /// Light or dark right now, whichever way it was chosen.
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.system
    @State private var focusedCanvas = false
    @State private var inspectorHidden = false
    @AppStorage("workspace.sidebarWidth") private var preferredSidebar = 240.0
    @AppStorage("workspace.inspectorWidth") private var preferredInspector = 300.0
    private static let margin: CGFloat = 12

    private var sidebarShown: Bool { model.showSidebar && !focusedCanvas }
    private var bottomHeight: CGFloat {
        if focusedCanvas { return 0 }
        if model.mode == .dashboard { return 44 }
        return openGroup == nil ? 62 : 124
    }

    init(document: HouseDocument) {
        self.document = document
        // StateObject(wrappedValue:) creates the editor model once and keeps it for the window's lifetime.
        _model = StateObject(wrappedValue: EditorModel(document: document))
    }

    private var inspectorIsShown: Bool {
        !focusedCanvas && !inspectorHidden && (!model.selected.isEmpty || showHouseSettings)
    }

    var body: some View {
        GeometryReader { geometry in
            let titleBarHeight = geometry.safeAreaInsets.top
            let panels = WorkspacePanels(width: geometry.size.width, sidebar: preferredSidebar, inspector: preferredInspector,
                                         showSidebar: sidebarShown, reserveInspector: !focusedCanvas && !inspectorHidden)
            // ZStack piles its contents front to back: the drawing at the back, the cards on top.
            ZStack {
                drawing(titleBarHeight: titleBarHeight, panels: panels)
                if model.mode != .dashboard { titleBarFade(height: titleBarHeight) }
                if document.project.allRooms.isEmpty && !houseWasStarted && model.mode != .dashboard && model.tool == .select && openGroup == nil && !focusedCanvas { emptyState }
                if !focusedCanvas { cards(panels).transition(.opacity) }
                if model.showCommandPalette {
                    // A faint veil over the window; clicking it closes the search.
                    Color.black.opacity(0.15).ignoresSafeArea()
                        .onTapGesture { model.showCommandPalette = false }
                    CommandPalette(commands: model.paletteCommands + windowCommands, isShown: $model.showCommandPalette)
                        .frame(maxHeight: .infinity, alignment: .top).padding(.top, 56)
                }
            }
            .onChange(of: geometry.size.width, initial: true) { _, width in windowWidth = width }
        }
        .toolbar { toolbar }
        .toolbarBackground(.hidden, for: .windowToolbar)     // a see-through title bar, so the drawing shows behind it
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
        // Selecting something swaps the house settings for that thing's properties.
        .sheet(item: $model.reviewScene) { scene in
            LightingScenesView(model: model, document: document, initialScene: scene)
        }
        .onChange(of: document.project.lightingScenes) { _, _ in
            if let preview = model.previewScene, !document.project.sceneList.contains(preview) {
                model.previewScene = nil
            }
        }
        .onChange(of: model.selected) { _, selected in
            if !selected.isEmpty { showHouseSettings = false }
        }
        .onChange(of: model.tool) { _, tool in
            if tool != .select && !wideDock { group = DockGroup(tool: tool) }
        }
        // Going wide closes the second row; going narrow reopens it for a tool that is in use.
        .onChange(of: wideDock) { _, wide in group = wide ? nil : DockGroup(tool: model.tool) }
        .onChange(of: model.sidebarTab) { _, tab in
            if tab == .library || tab == .devices || tab == .scenes { group = nil }
        }
        .onChange(of: model.mode) { _, mode in
            if !mode.showsPlan { group = nil; model.tool = .select }
            if !mode.showsScene { model.navigation3D.setMeasuring(false) }
        }
        .onChange(of: group) { _, expanded in
            if expanded != nil { model.navigation3D.setMeasuring(false) }
        }
        // A sheet is a panel that slides down over the window until it is dismissed.
        .sheet(item: $model.modelDraft) { asset in
            ModelPreview(asset: asset, units: model.project.units) { ready in
                model.modelDraft = nil
                model.edit("Import 3D Model") { $0.furnitureModels = ($0.furnitureModels ?? []) + [ready] }
                model.libraryFilter = LibraryFilter()
                if !model.project.floors[model.floorIndex].rooms.isEmpty { model.pickFurniture(ready.id.uuidString) }
            }
        }
        .sheet(item: $model.scanReview) { ScanReviewSheet(model: model, review: $0) }
        .sheet(item: $model.dashboardReview, onDismiss: model.finishDashboardReview) { review in
            DashboardReviewSheet(model: model, views: review.views)
        }
        .sheet(isPresented: $model.showPassages) { PassageReview(model: model, floor: model.floorIndex) }
        .sheet(isPresented: $model.showHistory) { ProjectHistory(model: model, document: document) }
        .sheet(isPresented: $model.showCleanup) { HouseCleanupSheet(model: model) }
        .sheet(isPresented: $model.showFurnitureCleanup) { FurnitureCleanupSheet(model: model) }
        .sheet(isPresented: $model.showPlanExport) { ExportPlanView(model: model, document: document) }
        .alert(item: $model.alert) { info in
            Alert(title: Text(info.title), message: Text(info.message), dismissButton: .default(Text("OK")))
        }
    }

    // MARK: The drawing

    /// The drawing for the current view. The plan and the 3D model run under the title bar and the cards;
    /// each is told how much of its edges is covered, so "zoom to fit" keeps the house in the clear.
    @ViewBuilder private func drawing(titleBarHeight: CGFloat, panels: WorkspacePanels) -> some View {
        let left = sidebarShown ? Self.margin * 2 + panels.sidebar : Self.margin
        // Room for the properties card is always kept free, so the house does not jump each time something is selected.
        let right = panels.inspector > 0 ? Self.margin * 2 + panels.inspector : Self.margin
        let bottom = Self.margin * 2 + bottomHeight
        let covered = EdgeInsets(top: titleBarHeight, leading: left, bottom: bottom, trailing: right)
        switch model.mode {
        case .plan:
            let plan = PlanCanvas(model: model, document: document, clearInsets: covered)
            plan.overlay {
                if showActions {
                    GeometryReader { geometry in
                        if let point = plan.actionCenter(in: geometry.size) {
                            SelectionActions(model: model, document: document).position(point)
                        }
                    }
                }
            }
                .ignoresSafeArea(.container, edges: .top)
        case .model3D:
            // The 3D view's own buttons stay clear of the cards that are actually showing.
            scene(covered: covered, controlsRight: inspectorIsShown ? right - 12 : 0)
                .ignoresSafeArea(.container, edges: .top)
        case .split:
            // Two drawings side by side do not fit under the cards, so here they sit between them.
            let aboveAndBelow = EdgeInsets(top: titleBarHeight, leading: 0, bottom: bottom, trailing: 0)
            HSplitView {
                PlanCanvas(model: model, document: document, clearInsets: aboveAndBelow)
                    .frame(minWidth: 210, maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                scene(covered: aboveAndBelow, controlsRight: 0)
                    .frame(minWidth: 236, maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
            }
            // The two drawings run to the window's right edge until the properties card is actually open.
            .padding(.leading, left - Self.margin).padding(.trailing, inspectorIsShown ? right - Self.margin : 0)
            .ignoresSafeArea(.container, edges: .top)
        case .dashboard:
            DashboardView(model: model, document: document)
                .padding(EdgeInsets(top: 0, leading: left, bottom: bottom, trailing: inspectorIsShown ? right : Self.margin))
        }
    }

    /// A soft fade behind the title bar, so its buttons and the file name stay readable over a white drawing.
    private func titleBarFade(height: CGFloat) -> some View {
        let windowColor = Color(nsColor: .windowBackgroundColor)
        return LinearGradient(colors: [windowColor.opacity(0.9), windowColor.opacity(0)], startPoint: .top, endPoint: .bottom)
            .frame(height: height + 10)
            .frame(maxHeight: .infinity, alignment: .top)
            .ignoresSafeArea(.container, edges: .top)
            .allowsHitTesting(false)       // clicks pass straight through to the drawing
    }

    private func scene(covered: EdgeInsets, controlsRight: CGFloat) -> some View {
        Scene3DView(model: model, document: document, clearInsets: covered)
            .overlay {
                if !focusedCanvas {
                    ExplorationControls(model: model, navigation: model.navigation3D)
                        .padding(EdgeInsets(top: covered.top, leading: max(0, covered.leading - 12),
                                        bottom: max(0, covered.bottom - 12), trailing: max(0, controlsRight)))
                }
            }
    }

    // MARK: The floating cards

    /// Everything that floats over the drawing. The gaps between the cards are empty, so clicks there
    /// reach the drawing underneath.
    private func cards(_ panels: WorkspacePanels) -> some View {
        VStack(spacing: Self.margin) {
            HStack(alignment: .top, spacing: 0) {
                if sidebarShown {
                    SidebarView(model: model, document: document)
                        .frame(width: panels.sidebar)
                        .floatingCard()
                        .overlay(alignment: .trailing) {
                            PanelGrip(width: $preferredSidebar, displayed: panels.sidebar, range: WorkspacePanels.sidebarRange, leading: true)
                        }
                        .transition(.move(edge: .leading).combined(with: .opacity))
                }
                Spacer(minLength: 0)
                if inspectorIsShown {
                    inspectorCard.frame(width: panels.inspector)
                        .floatingCard()
                        .overlay(alignment: .leading) {
                            PanelGrip(width: $preferredInspector, displayed: panels.inspector, range: WorkspacePanels.inspectorRange, leading: false)
                        }
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .animation(panelMotion, value: sidebarShown)
            .animation(panelMotion, value: inspectorIsShown)
            .frame(maxHeight: .infinity)
            bottomRow
        }
        .padding(Self.margin)
    }

    /// The properties of whatever is selected, or the house's own settings when the gear asked for them.
    @ViewBuilder private var inspectorTitle: some View {
        if case .furniture(let id) = model.selection, let loc = document.project.furnitureLocation(id) {
            let room = document.project.floors[loc.path.floor].rooms[loc.path.room]
            let item = room.furniture[loc.index]
            VStack(alignment: .leading, spacing: 2) {
                FurnitureTitle(model: model, item: item).id(item.id)
                Text(room.name).font(.caption).foregroundStyle(.secondary)
            }
            .lineLimit(1)
        } else {
            Text(model.selected.isEmpty ? "House Settings" : "Properties").font(.headline)
        }
    }

    private var inspectorCard: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                inspectorTitle
                Spacer()
                if !model.selected.isEmpty { ToolRail(model: model, document: document, part: .selection) }
                Button { inspectorHidden = true } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                        .frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .help("Hide inspector and keep selection")
            }
            .padding(.leading, 16).padding(.trailing, 8).padding(.top, 10).padding(.bottom, 2)
            Divider().padding(.top, 7)
            InspectorView(model: model, document: document)
        }
    }

    /// Along the bottom: the hint for the current tool, the tool dock in the middle, the view options on the right.
    private var showActions: Bool {
        guard !focusedCanvas, model.tool == .select, openGroup == nil, model.movingItemIDs.isEmpty else { return false }
        switch model.selection {
        case .wall(let id): return document.project.wall(id) != nil
        case .furniture(let id): return document.project.furniture(id) != nil
        case .room(let id): return document.project.room(id) != nil
        default: return false
        }
    }

    private var bottomRow: some View {
        HStack(alignment: .bottom, spacing: Self.margin) {
            // maxWidth: .infinity on both sides lets them share the spare room equally, which keeps the dock centred.
            hint.frame(maxWidth: .infinity, alignment: .leading)
            if model.mode != .dashboard {
                VStack(spacing: 8) {
                    if let openGroup {
                        ToolRail(model: model, document: document, part: .tools(openGroup))
                            .padding(6).floatingCard(cornerRadius: 14)
                            .transition(.offset(y: 8).combined(with: .opacity))
                    }
                    ToolRail(model: model, document: document, part: wideDock ? .allTools : .dock($group))
                        .padding(6).floatingCard(cornerRadius: 16)
                        .overlay(alignment: .top) {
                            if showActions && model.mode.showsScene && model.explorationMode != .walk {
                                SelectionActions(model: model, document: document).offset(y: -46)
                            }
                        }
                }
                .animation(panelMotion, value: openGroup)
                // Beside the wide dock the options keep their full width, so they do not fold into one button.
                ToolRail(model: model, document: document, part: .viewOptions)
                    .padding(8).floatingCard(cornerRadius: 14)
                    .frame(minWidth: wideDock ? 310 : nil, maxWidth: .infinity, alignment: .trailing)
            }
        }
        .frame(minHeight: bottomHeight)
    }

    /// One line saying what a click will do with the current tool, with a way out of the tool.
    private var hint: some View {
        let text = model.mode == .split && model.tool == .select ? "Edit the plan on the left · " + model.navigationHint
            : model.mode.showsPlan ? model.tool.hint
            : model.mode == .model3D ? model.navigationHint
            : "This is the picture Home Assistant will show. Device controls stay live on top of it."
        return HStack(spacing: 8) {
            // Two lines at most; resting the mouse on it shows the whole hint when it is cut short.
            Text(model.placementHint ?? text).font(.callout).foregroundStyle(.secondary)
                .lineLimit(2).help(model.placementHint ?? text)
            if case .addFurniture = model.tool {
                Button { model.placementRotation += .pi / 2 } label: { Image(systemName: "rotate.right") }
                    .help("Rotate preview (R)")
            }
            if model.tool != .select && model.mode.showsPlan {
                Button("Done (Esc)") { model.tool = .select }.controlSize(.small).fixedSize()
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .floatingCard(cornerRadius: 12)
    }

    /// Shown over an empty canvas so a new project is never a blank dead end.
    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "house").font(.system(size: 44)).foregroundStyle(.secondary)
            Text("Map your home").font(.title2.bold())
            Text("Import an iPhone scan or add a room, then place devices and link them to Home Assistant.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
            HStack {
                Button("Import Scan…") { model.importScanFromPanel() }.buttonStyle(.borderedProminent)
                Button("Add Room") { model.showPlan(); model.tool = .drawRoom }
                Button("Load Sample House") { model.loadSampleHouse() }
            }
        }
        .padding(28)
        .frame(maxWidth: 440)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }

    /// Commands for the search that change this window itself, so they live here and not in the editor model.
    private var windowCommands: [PaletteCommand] {
        [PaletteCommand(title: focusedCanvas ? "Show Panels and Tools" : "Focus Canvas (Hide Panels and Tools)",
                        icon: "arrow.up.left.and.arrow.down.right", keywords: "full clean distraction") { focusedCanvas.toggle() },
         PaletteCommand(title: "House Settings", icon: "gearshape", keywords: "units floors feet metres tracing picture home assistant") {
             focusedCanvas = false; inspectorHidden = false
             model.select(nil); showHouseSettings = true
         },
         PaletteCommand(title: inspectorIsShown ? "Hide Inspector" : "Show Inspector", icon: "sidebar.right", keywords: "properties panel") {
             if inspectorIsShown { inspectorHidden = true }
             else { focusedCanvas = false; inspectorHidden = false; showHouseSettings = model.selected.isEmpty }
         }]
    }

    // MARK: The title bar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Toggle(isOn: $model.showSidebar) { Label("Sidebar", systemImage: "sidebar.left") }
                .disabled(focusedCanvas)
                .help("Show or hide House, Devices, Scenes, Layers and Library")
            Button {
                focusedCanvas = false
                if inspectorHidden { showHouseSettings = false }
                inspectorHidden = false
                // With something selected the card is showing that thing, so the gear always switches to the house.
                if model.selected.isEmpty { showHouseSettings.toggle() } else { model.select(nil); showHouseSettings = true }
            } label: { Label("House Settings", systemImage: "gearshape") }
                .help("Units, floors, the tracing picture and Home Assistant export settings")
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
        ToolbarItem(placement: .principal) {
            Picker("View", selection: $model.mode) {
                Text("2D").tag(EditorMode.plan)
                Text("Split").tag(EditorMode.split)
                Text("3D").tag(EditorMode.model3D)
                Text("Dashboard").tag(EditorMode.dashboard)
            }
            .pickerStyle(.segmented)
            .help("Switch between 2D, split editing, 3D and the dashboard preview")
        }
        ToolbarItemGroup(placement: .primaryAction) {
            Button { model.showCommandPalette = true } label: { Label("Find Command", systemImage: "magnifyingglass") }
                .help("Find any command by typing its name (⌘K)")
            if model.mode != .dashboard {
                Toggle(isOn: $model.structureOnly) { Label("Structure Only", systemImage: "square.split.2x2") }
                    .toggleStyle(.button)
                    .help("Structure Only · Keep walls, doors, windows, stairs and dimensions (⇧⌘B)")
            }
            Button {
                if inspectorIsShown { inspectorHidden = true }
                else {
                    focusedCanvas = false
                    inspectorHidden = false
                    showHouseSettings = model.selected.isEmpty
                }
            } label: { Label("Inspector", systemImage: "sidebar.right") }
            .help("Show or hide inspector")
            Button { withAnimation(panelMotion) { focusedCanvas.toggle() } } label: {
                Label("Focus Canvas", systemImage: focusedCanvas ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
            }
            .keyboardShortcut("f", modifiers: [.command, .shift])
            .help("Hide or restore panels and tools (⇧⌘F)")
            // One click flips between light and dark. View > Appearance also offers Match System.
            Button {
                appearance = colorScheme == .dark ? .light : .dark
                appearance.apply()
            } label: { Label(colorScheme == .dark ? "Light Mode" : "Dark Mode", systemImage: colorScheme == .dark ? "sun.max" : "moon") }
                .help(colorScheme == .dark ? "Switch to light mode" : "Switch to dark mode")
            Button { model.undoManager?.undo() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                .disabled(!(model.undoManager?.canUndo ?? false)).help("Undo (⌘Z)")
            Button { model.undoManager?.redo() } label: { Label("Redo", systemImage: "arrow.uturn.forward") }
                .disabled(!(model.undoManager?.canRedo ?? false)).help("Redo (⇧⌘Z)")
            Menu {
                Button("Home Assistant Dashboard…") { model.exportDashboard(views: nil) }
                Divider()
                Button("Plan as PDF or PNG…") { model.showPlanExport = true }
                Button("Measurement Report PDF…") { model.exportMeasurements() }
            } label: { Label("Export", systemImage: "square.and.arrow.up") }
            .help("Export a plan, measurement report or dashboard")
            Menu {
                ArrangeMenuItems(model: model)
                Button("Group Furniture") { model.setGrouped(true) }.disabled(!model.canGroup)
                Button("Ungroup Furniture") { model.setGrouped(false) }.disabled(!model.canUngroup)
                Divider()
                Button("Project History…") { model.showHistory = true }
                Button("Check Clearances…") { model.showPassages = true }
                Button("Clean Up Floor…") { model.showCleanup = true }
                Button("Clean Up Furniture…") { model.showFurnitureCleanup = true }
                Section("Import and Export") {
                    Button("Import Scan… (⇧⌘I)") { model.importScanFromPanel() }
                    Button("Export Home Assistant Dashboard… (⇧⌘E)") { model.exportDashboard(views: nil) }
                    Button("Export Plan as PDF or PNG, to scale… (⇧⌘P)") { model.showPlanExport = true }
                }
            } label: { Label("More", systemImage: "ellipsis.circle") }
                .help("Arrange the selection, copy and paste, import a scan, and export")
        }
    }
}

private extension View {
    /// The look of a floating panel: a frosted background, rounded corners and a soft shadow.
    func floatingCard(cornerRadius: CGFloat = 16) -> some View {
        self.background(.regularMaterial, in: RoundedRectangle(cornerRadius: cornerRadius))
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
            .shadow(color: .black.opacity(0.16), radius: 10, y: 3)
    }
}

/// Keep space for both canvases in Split, even when restoring wide panels on a laptop.
struct WorkspacePanels {
    static let sidebarRange: ClosedRange<CGFloat> = 216...360
    static let inspectorRange: ClosedRange<CGFloat> = 286...400
    let sidebar: CGFloat
    let inspector: CGFloat

    init(width: CGFloat, sidebar: CGFloat, inspector: CGFloat, showSidebar: Bool, reserveInspector: Bool) {
        let available = max(0, width - 500)
        let minimumRight = reserveInspector ? Self.inspectorRange.lowerBound : 0
        self.sidebar = showSidebar ? min(max(sidebar, Self.sidebarRange.lowerBound), Self.sidebarRange.upperBound, max(0, available - minimumRight)) : 0
        self.inspector = reserveInspector ? min(max(inspector, minimumRight), Self.inspectorRange.upperBound, available - self.sidebar) : 0
    }
}

private struct PanelGrip: View {
    @Binding var width: Double
    let displayed: CGFloat
    let range: ClosedRange<CGFloat>
    let leading: Bool
    @State private var start: CGFloat?
    @State private var hovering = false

    var body: some View {
        Capsule().fill(Color.secondary.opacity(hovering || start != nil ? 0.65 : 0.25))
            .frame(width: 3, height: 36)
            .frame(width: 12, height: 96)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    let origin = start ?? displayed
                    start = origin
                    let proposed = origin + (leading ? 1 : -1) * value.translation.width
                    width = min(range.upperBound, max(range.lowerBound, proposed))
                }
                .onEnded { _ in start = nil })
            .offset(x: leading ? 6 : -6)
            .help("Drag to resize")
            .accessibilityLabel(leading ? "Sidebar width" : "Inspector width")
            .accessibilityAdjustableAction { direction in
                width = min(range.upperBound, max(range.lowerBound, displayed + (direction == .increment ? 10 : -10)))
            }
    }
}

private struct FurnitureTitle: View {
    let model: EditorModel
    let item: Furniture
    @State private var draft = ""
    @FocusState private var editing: Bool

    var body: some View {
        HStack(spacing: 4) {
            TextField("Furniture name", text: $draft)
                .labelsHidden().font(.headline).textFieldStyle(.plain)
                .focused($editing)
                .onAppear { draft = item.name }
                .onChange(of: item.name) { _, name in if !editing { draft = name } }
                .onSubmit { editing = false }
                .onExitCommand { draft = item.name; editing = false }
                .onChange(of: editing) { _, active in
                    guard !active else { return }
                    let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                    draft = name.isEmpty ? item.name : name
                    guard draft != item.name else { return }
                    model.edit("Rename Furniture") { $0.updateFurniture(item.id) { $0.name = name } }
                }
            Button { editing.toggle() } label: {
                Image(systemName: editing ? "checkmark" : "pencil").font(.caption)
            }.buttonStyle(.plain).foregroundStyle(.secondary).help("Rename furniture")
        }
    }
}

private struct ReviewPlan: View {
    let project: HouseProject
    let floor: Int
    var highlights: Set<UUID> = []

    var body: some View {
        let scope = project.scope(forFloor: floor)
        Canvas { context, size in
            guard let box = project.bounds(of: scope)?.bounds else { return }
            let scale = min(size.width / (box.width + 1), size.height / (box.height + 1))
            let transform = PlanTransform(scale: scale, offset: CGPoint(x: size.width/2 - box.center.x * scale,
                                                                        y: size.height/2 - box.center.y * scale))
            var options = PlanOptions()
            options.scope = scope
            options.units = project.units
            options.selection = highlights
            options.showGrid = false
            options.showWallLengths = false
            options.showDevices = false
            context.withCGContext { cg in
                PlanRenderer(project: project).draw(in: cg, transform: transform, options: options,
                                                     visible: CGRect(origin: .zero, size: size))
            }
        }.background(.white).clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

private struct PassageReview: View {
    @ObservedObject var model: EditorModel
    let floor: Int
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Int? = 0
    @State private var minimum = 0.76

    private func title(_ issue: PassageIssue) -> String {
        switch issue.kind {
        case .swing: return "Blocked door swing"
        case .approach: return "Obstructed approach"
        case .narrow: return "Narrow passage · " + LengthFormatter.string(issue.width ?? 0, units: model.project.units)
        }
    }

    private func focus(_ selection: Selection) {
        model.showPlan()
        model.scope = model.project.scope(forFloor: floor)
        model.tool = .select
        model.structureOnly = false
        model.hiddenLayers.remove(.furniture)
        model.select(selection)
        model.planTransform = nil
        dismiss()
    }

    var body: some View {
        let project = model.project
        let level = project.floors[floor]
        let issues = level.passageIssues(minimum: minimum)
        let current = selected.flatMap { issues.indices.contains($0) ? issues[$0] : nil }
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Check Clearances").font(.title2.bold())
                Text(level.name).foregroundStyle(.secondary)
                Spacer()
                Picker("Target width", selection: $minimum) {
                    ForEach([0.61, 0.76, 0.91, 1.07], id: \.self) {
                        Text(LengthFormatter.string($0, units: project.units)).tag($0)
                    }
                }.fixedSize().onChange(of: minimum) { _, _ in selected = 0 }
            }
            HStack(spacing: 16) {
                ReviewPlan(project: project, floor: floor, highlights: current?.highlights ?? [])
                if issues.isEmpty {
                    ContentUnavailableView("No conflicts found", systemImage: "checkmark.circle").frame(width: 280)
                } else {
                    List(issues.indices, id: \.self, selection: $selected) { i in
                        let issue = issues[i]
                        VStack(alignment: .leading, spacing: 4) {
                            Text(title(issue)).font(.headline)
                            Text(issue.roomName + " · " + issue.name).font(.callout).foregroundStyle(.secondary)
                        }.padding(.vertical, 5).tag(i)
                    }.frame(width: 280)
                }
            }
            Text("Blue highlights show the selected check. Gaps between parallel faces may be intentional. These are planning estimates, not a code compliance assessment.")
                .foregroundStyle(.secondary).font(.callout)
            HStack {
                if let id = current?.openingID { Button("Select Opening") { focus(.opening(id)) } }
                if let id = current?.furnitureID { Button("Select Furniture") { focus(.furniture(id)) } }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(22).frame(width: 810, height: 530)
    }
}

private struct ProjectHistory: View {
    @ObservedObject var model: EditorModel
    @ObservedObject var document: HouseDocument
    @Environment(\.dismiss) private var dismiss
    @State private var selected: UUID?
    @State private var floor = 0
    @State private var name = ""
    @State private var confirming = false
    @State private var clearing = false

    var body: some View {
        let version = document.history.first { $0.id == selected }
        let shown = version?.project ?? document.project
        let index = shown.floors.indices.contains(floor) ? floor : 0
        VStack(alignment: .leading, spacing: 14) {
            Text("Project History").font(.title2.bold())
            HStack {
                TextField("Version name", text: $name)
                Button("Save Current Version") {
                    let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    document.checkpoint(title.isEmpty ? "Manual version" : title, undoManager: model.undoManager)
                    selected = document.history.first?.id
                    name = ""
                }
            }
            HStack(spacing: 16) {
                List(selection: $selected) {
                    Text("Current project").font(.headline).tag(nil as UUID?)
                    ForEach(document.history) { item in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title).font(.headline)
                            Text(item.date.formatted(date: .abbreviated, time: .standard)).foregroundStyle(.secondary)
                        }.padding(.vertical, 4).tag(item.id)
                    }
                }.frame(width: 265)
                VStack {
                    ReviewPlan(project: shown, floor: index)
                    HStack {
                        Picker("Floor", selection: $floor) {
                            ForEach(shown.floors.indices, id: \.self) { i in Text(shown.floors[i].name).tag(i) }
                        }.fixedSize()
                        Spacer()
                        Text("\(shown.allRooms.count) rooms · \(shown.devices.count) devices")
                    }
                }
            }.onChange(of: selected) { _, _ in floor = 0 }
            if document.historyUnreadable { Text("Some older versions couldn’t be read.").foregroundStyle(.orange) }
            Text("This house file keeps the latest \(HouseDocument.limit) versions, including earlier scans and images. Clear history before sharing if you want to exclude old versions.")
                .foregroundStyle(.secondary).font(.callout)
            HStack {
                Button("Clear History…", role: .destructive) { clearing = true }.disabled(document.history.isEmpty)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Restore Version…") { confirming = true }.disabled(version == nil || shown == document.project)
            }
        }.padding(22).frame(width: 800, height: 550)
        .alert("Restore the whole project?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) {}
            Button("Restore") { if let version { model.restore(version); dismiss() } }
        } message: { Text("All floors, devices and views will revert together. The current project will be saved as a version.") }
        .alert("Clear all earlier versions?", isPresented: $clearing) {
            Button("Cancel", role: .cancel) {}
            Button("Clear History", role: .destructive) {
                selected = nil
                document.replaceHistory([], undoManager: model.undoManager)
            }
        } message: { Text("The current project stays unchanged. Save the house to remove its old versions from disk.") }
    }
}
