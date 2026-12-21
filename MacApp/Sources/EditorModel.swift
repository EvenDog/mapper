// EditorModel.swift
// The editor's working state for one window: what is selected, which tool is active, which
// view is showing — plus every action a button, menu or mouse drag can trigger. The house
// itself lives in HouseDocument; this class is the go-between that changes it (with Undo).

import AppKit
import MapperCore
import MapperRender
import SwiftUI
import UniformTypeIdentifiers

/// One selected thing in the editor.
enum Selection: Hashable {
    case room(UUID), wall(UUID), opening(UUID), furniture(UUID), device(UUID), view(UUID), zone(UUID)
    /// A text label or a dimension line drawn on the plan.
    case label(UUID), dimension(UUID)
    var id: UUID {
        switch self {
        case .room(let id), .wall(let id), .opening(let id), .furniture(let id), .device(let id), .view(let id), .zone(let id), .label(let id), .dimension(let id): id
        }
    }
}

extension Selection {
    /// The same thing as a group-arrangeable item, or nil for kinds that can't be arranged in a group.
    var arrangeItem: ArrangeItem? {
        switch self {
        case .furniture(let id): .furniture(id)
        case .device(let id): .device(id)
        default: nil
        }
    }
    init(_ item: ArrangeItem) {
        switch item {
        case .furniture(let id): self = .furniture(id)
        case .device(let id): self = .device(id)
        }
    }
}

enum EditorMode: String, CaseIterable {
    case plan = "2D Plan", split = "Split", model3D = "3D Model", dashboard = "Dashboard"
    var showsPlan: Bool { self == .plan || self == .split }
    var showsScene: Bool { self == .model3D || self == .split }
}

/// What a click on the canvas does.
enum Tool: Equatable {
    case select
    case drawRoom
    case drawWall
    case addOpening(OpeningKind, OpeningStyle?)
    /// Adding a closet to a room: click the wall it goes against. `inside` builds it in the room's own
    /// floor space (otherwise behind the wall); `walkIn` makes the deeper kind.
    case addCloset(inside: Bool, walkIn: Bool)
    case addFurniture(String)
    case addDevice(DeviceKind)
    /// Outlining a zone: an area of floor that lights up on the dashboard while a Home Assistant entity is on.
    case drawZone
    /// Writing a text label on the plan: click where it goes.
    case addLabel
    /// Drawing a dimension line that stays on the plan: click its two ends.
    case drawDimension
    /// Setting the tracing picture's scale: click two points on it, then type how far apart they really are.
    case setTraceScale
    /// The tape measure: click two points to read the distance between them. Changes nothing in the house.
    case measure
    /// The hand: dragging slides the plan around instead of selecting.
    case pan

    var hint: String {
        switch self {
        case .select: "Click to select; Shift-click or drag a box to select several. Drag to move. Scroll, or hold Space and drag, to pan; pinch or ⌘-scroll to zoom."
        case .pan: "Drag to slide the plan around. Pinch or ⌘-scroll to zoom. Esc returns to Select."
        case .drawRoom: "Drag a rectangle to draw a new room."
        case .drawWall: "Click each corner. Type a length + Return for an exact wall. Click the first corner again to close the room; double-click to stop with the walls open. Esc cancels."
        case .addOpening(let kind, let style): "Click a wall to add a \((style?.label ?? kind.label).lowercased())."
        case .addCloset(let inside, let walkIn):
            "Click a wall of the room the closet belongs to. The \(walkIn ? "walk-in closet" : "closet") is built \(inside ? "inside the room, against that wall" : "behind that wall")."
        case .addFurniture(let kind):
            UUID(uuidString: kind) != nil ? "R to rotate · Click to place the imported model." :
            FurnitureCatalog.item(kind).category == "Outdoors"
                ? "Click where the \(FurnitureCatalog.item(kind).name.lowercased()) should go, inside or outside the house."
                : "R to rotate · Click to place the \(FurnitureCatalog.item(kind).name.lowercased())."
        case .addDevice(let kind): "Click in a room to place the \(kind.label.lowercased())."
        case .drawZone: "Click each corner of the area inside a room. Click the first corner again (or press Return) to finish; Delete removes the last corner; Esc cancels."
        case .addLabel: "Click where the text should go, then type it. Double-click a label later to change its text. Esc finishes."
        case .drawDimension: "Click the two ends of what you want measured; it catches corners and walls. The measurement stays on the plan. Esc finishes."
        case .setTraceScale: "Click the two ends of something on the picture whose real length you know (a wall, a doorway). Esc cancels."
        case .measure: "Click where to measure from, then where to measure to. It catches corners and walls. Click again for a new measurement; Esc finishes."
        }
    }
}

/// A kind of thing on the plan that can be hidden while you work (the Layers menu).
enum PlanLayer: String, CaseIterable {
    case furniture, devices, zones, roomLabels, roomTints, annotations, tracingPicture

    var label: String {
        switch self {
        case .furniture: "Furniture"
        case .devices: "Devices"
        case .zones: "Zones"
        case .roomLabels: "Room Names"
        case .roomTints: "Room Type Colours"
        case .annotations: "Labels and Dimension Lines"
        case .tracingPicture: "Tracing Picture"
        }
    }
}

/// A pretend device state for demos without Home Assistant.
enum SimulatedState: String { case on, off, unavailable }

struct AlertInfo: Identifiable {
    let id = UUID()
    var title: String
    var message: String
}

@MainActor
final class EditorModel: ObservableObject {
    let document: HouseDocument
    /// Supplied by the window; records Undo steps.
    weak var undoManager: UndoManager?

    /// Everything that is selected. Usually one thing; furniture and devices can be selected several at a time.
    @Published var selected: Set<Selection> = [] {
        didSet {
            if structureOnly && selected.contains(where: { item in
                switch item {
                case .device, .zone: return true
                case .furniture(let id): return project.furniture(id)?.isBuildingElement != true
                default: return false
                }
            }) { structureOnly = false }
        }
    }
    @Published var structureOnly = false {
        didSet {
            if structureOnly {
                selected = []
                tool = .select
            }
        }
    }
    var displayedProject: HouseProject { structureOnly ? project.structurePlan : project }
    var displayedLayers: Set<PlanLayer> {
        structureOnly ? hiddenLayers.subtracting([.furniture]).union([.devices, .zones, .tracingPicture, .roomTints]) : hiddenLayers
    }
    /// The one selected thing, or nil when nothing or several things are selected. Setting it replaces the selection.
    /// (A "computed property": it has no storage of its own, it reads and writes `selected`.)
    var selection: Selection? {
        get { selected.count == 1 ? selected.first : nil }
        set { selected = newValue.map { [$0] } ?? [] }
    }
    /// What was last copied with ⌘C. `static` makes it one clipboard for every window, so copies can cross houses.
    static var clipboard: ArrangeClipboard?
    @Published var mode: EditorMode = .plan {
        didSet {
            if !mode.showsScene { previewScene = nil }
            // A saved pixel offset from the full-width plan can put the house outside a split pane.
            if mode != oldValue && (mode == .split || oldValue == .split) { planTransform = nil }
        }
    }
    func showPlan() {
        if !mode.showsPlan { mode = .plan }
    }
    @Published var tool: Tool = .select {
        didSet { if tool != oldValue { placementRotation = 0 } }
    }
    @Published var placementRotation = 0.0
    @Published var smartPlacement = true
    @Published var placementHint: String?
    var dragGuides: [PlanGuide] = []

    @Published var previewScene: LightingScene?
    @Published var reviewScene: LightingScene?

    var sceneRoomID: UUID? {
        if case .room(let id) = scope { return id }
        let rooms = project.rooms(in: scope)
        if case .room(let id) = selection, rooms.contains(where: { $0.id == id }) { return id }
        if let id = navigation3D.pose.focus, rooms.contains(where: { $0.id == id }) { return id }
        return nil
    }

    func sceneDevices(_ scene: LightingScene, roomID: UUID?) -> [Device] {
        if scene.preset == nil { return project.devices.filter { scene.lights[$0.entityID] != nil } }
        let included = Set(project.rooms(in: scope).filter { roomID == nil || $0.id == roomID }.map(\.id))
        return project.devices.filter { project.deviceRoomID($0).map(included.contains) == true }
    }

    func preview(_ scene: LightingScene) {
        if !mode.showsScene { mode = .model3D }
        tool = .select
        previewScene = scene
    }

    func saveScene(_ scene: LightingScene) {
        previewScene = nil
        edit("Save Lighting Scene") { project in
            var scenes = project.sceneList
            if let i = scenes.firstIndex(where: { $0.id == scene.id }) { scenes[i] = scene }
            else { scenes.append(scene) }
            project.lightingScenes = scenes
        }
    }

    @Published var sidebarTab: WorkspaceTab = .house
    @Published var showSidebar = true
    @Published var showDeviceGallery = false
    @Published var importingModel = false
    @Published var modelDraft: FurnitureModel?
    @Published var libraryFilter = LibraryFilter()

    func openBrowser(_ tab: WorkspaceTab) {
        showSidebar = true
        sidebarTab = tab
        if tab == .library || tab == .devices || tab == .scenes {
            tool = .select
            navigation3D.setMeasuring(false)
            moveIn3D = false
        }
    }

    func pickFurniture(_ kind: String) {
        if mode == .dashboard { showPlan() }
        if mode.showsPlan { tool = .addFurniture(kind) }
        else { addFurniture(kind: kind, atWorld: nil) }
    }

    func startZoneMapping() {
        showPlan()
        navigation3D.setMeasuring(false)
        moveIn3D = false
        structureOnly = false
        hiddenLayers.remove(.zones)
        tool = .drawZone
    }

    func pickDevice(_ kind: DeviceKind) {
        showDeviceGallery = false
        structureOnly = false
        hiddenLayers.remove(.devices)
        if mode == .dashboard { showPlan() }
        if mode.showsPlan { tool = .addDevice(kind) }
        else { addDevice(kind: kind, atWorld: nil) }
    }

    func importModel() async {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ["usdz", "obj", "glb", "gltf"].compactMap { UTType(filenameExtension: $0) }
        panel.message = "Choose a static USDZ, OBJ, GLB or embedded glTF model."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importingModel = true
        defer { importingModel = false }
        do {
            modelDraft = try await Task.detached { try ModelImport.read(url) }.value
        } catch {
            alert = AlertInfo(title: "Couldn’t import model", message: error.localizedDescription)
        }
    }
    /// Show the whole house or just one room.
    @Published var scope: ViewScope = .wholeHouse
    /// Pan/zoom of the 2D canvas. nil means "fit everything" on the next draw.
    @Published var planTransform: PlanTransform?
    @Published var showWallLengths = true
    @Published var showGrid = true
    /// Layers switched off in the Layers menu. Hidden things are not drawn and can't be clicked, but are still saved and exported.
    @Published var hiddenLayers: Set<PlanLayer> = []
    /// True while the "Export Plan" sheet is open.
    @Published var scanReview: ScanReview?
    @Published var showPlanExport = false
    @Published var showCleanup = false
    /// True while the Clean Up Furniture sheet is open. See FurnitureCleanup.swift.
    @Published var showFurnitureCleanup = false
    @Published var showPassages = false
    @Published var showHistory = false
    /// True while the command search (⌘K) is open. See CommandPalette.swift.
    @Published var showCommandPalette = false

    func restore(_ version: HouseDocument.Revision) {
        guard document.history.contains(where: { $0.id == version.id }), version.project != project else { return }
        cancelDrag()
        document.apply(version.project, replacing: project, actionName: "Restore Version", undoManager: undoManager)
        selected = []
        scope = .wholeHouse
        tool = .select
        previewScene = nil
        planTransform = nil
        resetCamera3D.toggle()
        showPlan()
    }
    /// When on, things drawn or dragged on the 2D plan land on the grid lines instead of the nearest inch/centimetre.
    @Published var snapToGrid = false
    /// Set by the 2D canvas so the tool rail's zoom buttons can reach it: call with 1.25 to zoom in, 0.8 to zoom out.
    /// (A "closure" is a piece of code stored in a variable so that something else can run it later.)
    var zoomPlan: ((Double) -> Void)?
    let navigation3D = Navigation3D()
    @Published var explorationMode = ExplorationMode.orbit
    var navigationHint: String {
        switch explorationMode {
        case .walk: return "WASD to walk · Drag to look around · Esc to return"
        case .stack: return "Drag to orbit · Double-click a room to visit its floor"
        default: return moveIn3D ? "Drag furniture or devices. Turn Move off to orbit."
            : "Drag to orbit · Option-drag to pan · Scroll to zoom · Double-click to focus"
        }
    }
    @Published var showCeilings = false
    /// 3D: automatically lower the walls between the camera and the rooms.
    @Published var cutaway = true
    /// 3D: when on, dragging moves furniture instead of orbiting the camera.
    @Published var moveIn3D = false
    /// Flipped to ask the 3D view to re-frame the house.
    @Published var resetCamera3D = false
    /// The 3D editor camera's direction, kept up to date so "Save as Dashboard View" can copy it.
    var camera3DYaw = 35.0
    var camera3DPitch = 50.0
    @Published var simulated: [String: SimulatedState] = [:]
    @Published var useSimulatedStates = true
    @Published var alert: AlertInfo?
    @Published var lastExportFolder: URL?
    struct DashboardReview: Identifiable {
        let id = UUID()
        let views: [SavedView]
    }
    @Published var dashboardReview: DashboardReview?
    var reviewedExport: [SavedView]?

    /// The project as it was when a mouse drag began (so the whole drag becomes one Undo step).
    private var dragStart: HouseProject?

    init(document: HouseDocument) {
        self.document = document
    }

    var project: HouseProject { document.project }

    /// The floor being shown, as a position in the project's list of floors (0 = the first floor).
    var floorIndex: Int { project.floorIndex(for: scope) }

    // MARK: Changing the project

    /// Makes one undoable change. `change` receives the project and edits it in place.
    func edit(_ actionName: String, _ change: (inout HouseProject) -> Void) {
        let old = document.project
        var new = old
        change(&new)
        guard new != old else { return }
        guard new.respectsLocks(in: old) else {
            alert = AlertInfo(title: "Wall locked", message: "Unlock the affected wall in the inspector before changing its shape or removing it.")
            return
        }
        document.apply(new, replacing: old, actionName: actionName, undoManager: undoManager)
    }

    /// Mouse drags change the project many times a second. These three functions show each
    /// step live but record only ONE Undo entry for the whole drag.
    private(set) var movingItemIDs: Set<UUID> = []
    func beginDrag(moving ids: Set<UUID> = []) {
        dragStart = document.project
        movingItemIDs = ids
    }
    func drag(_ change: (inout HouseProject) -> Void) {
        var next = project
        change(&next)
        if next.respectsLocks(in: project) { document.project = next }
    }

    func resizeRoom(_ id: UUID, width: Double? = nil, depth: Double? = nil) {
        edit("Resize Room") { p in
            if !p.resizeRectangle(id, width: width, depth: depth) {
                alert = AlertInfo(title: "Cannot resize room", message: "Check for locked walls, openings that need more space or an adjoining room that would collapse.")
            }
        }
    }
    func cancelDrag() {
        guard let start = dragStart else { return }
        document.project = start
        dragStart = nil
        dragGuides = []
        movingItemIDs = []
        placementHint = nil
    }

    func dragWall(_ id: UUID, from start: Point2, to end: Point2, free: Bool, snap: (Double) -> Double) {
        guard var next = dragStart, let loc = next.wallLocation(id) else { return }
        let room = next.floors[loc.path.floor].rooms[loc.path.room]
        let normal = room.walls[loc.wall].direction.perpendicular
        let raw = (end - start).rotated(by: -room.rotation).dot(normal)
        let travel = free ? raw : snap(raw)
        guard next.moveWall(id, by: normal * travel, includeNeighbors: !free) else { return }
        document.project = next
        placementHint = "Wall move · " + LengthFormatter.string(abs(travel), units: next.units)
    }

    func setGap(_ id: UUID, wallID: UUID, metres: Double) {
        edit("Set Furniture Clearance") { p in
            if !p.setFurnitureGap(id, from: wallID, to: metres) {
                alert = AlertInfo(title: "Cannot place furniture", message: "Choose a nonnegative gap that keeps the piece inside the room and clear of other furniture.")
            }
        }
    }

    func endDrag(_ actionName: String) {
        guard let start = dragStart else { return }
        dragStart = nil
        dragGuides = []
        placementHint = nil
        movingItemIDs = []
        let final = document.project
        guard final != start else { return }
        document.apply(final, replacing: start, actionName: actionName, undoManager: undoManager)
    }

    // MARK: Selection helpers

    var selectionIDs: Set<UUID> { Set(selected.map(\.id)) }

    /// The selected furniture and devices: the things that can be moved, lined up and copied as a group.
    var arrangeItems: [ArrangeItem] {
        selected.compactMap { $0.arrangeItem }
    }

    /// Respect the active scope so a room-only edit never moves hidden furniture.
    func expandingGroups(_ items: Set<Selection>) -> Set<Selection> {
        let groups = Set(items.compactMap { item -> UUID? in
            guard case .furniture(let id) = item else { return nil }
            return project.furniture(id)?.groupID
        })
        guard !groups.isEmpty else { return items }
        let members = displayedProject.rooms(in: scope).flatMap(\.furniture).filter { $0.groupID.map(groups.contains) == true }
        return items.union(members.map { .furniture($0.id) })
    }

    var canGroup: Bool {
        selected.count > 1 && selected.allSatisfy {
            guard case .furniture(let id) = $0 else { return false }
            return project.furniture(id) != nil
        }
    }

    var canUngroup: Bool {
        selected.contains { if case .furniture(let id) = $0 { return project.furniture(id)?.groupID != nil }; return false }
    }

    func setGrouped(_ grouped: Bool) {
        guard grouped ? canGroup : canUngroup else { return }
        let group = grouped ? UUID() : nil
        edit(grouped ? "Group Furniture" : "Ungroup Furniture") { p in
            for case .furniture(let id) in selected { p.updateFurniture(id) { $0.groupID = group } }
        }
    }

    func toggleSelection(_ item: Selection) {
        var group = selected.filter { $0.arrangeItem != nil }
        let members = expandingGroups([item])
        if members.isSubset(of: group) { group.subtract(members) } else { group.formUnion(members) }
        selected = group
        if mode == .dashboard { mode = .plan }
    }

    /// ⌘A: selects all the furniture and devices in view (one room in single-room view, else the whole house).
    func selectAllObjects() {
        let project = displayedProject
        let hiddenLayers = displayedLayers
        let rooms = project.rooms(in: scope)
        let roomIDs = Set(rooms.map(\.id))
        // Things on a hidden layer are left out, so Select All then Delete can't remove what you can't see.
        var all: Set<Selection> = []
        if !hiddenLayers.contains(.furniture) { all = Set(rooms.flatMap(\.furniture).map { Selection.furniture($0.id) }) }
        if !hiddenLayers.contains(.devices) {
            for device in project.devices where project.deviceRoomID(device).map(roomIDs.contains) ?? false { all.insert(.device(device.id)) }
        }
        selected = all
    }

    /// The room the current selection belongs to (used as the default place to add things).
    var contextRoomID: UUID? {
        switch selection {
        case .room(let id): return id
        case .wall(let id): return project.wallLocation(id).map { project.floors[$0.path.floor].rooms[$0.path.room].id }
        case .opening(let id): return project.openingLocation(id).map { project.floors[$0.path.floor].rooms[$0.path.room].id }
        case .furniture(let id): return project.furnitureLocation(id).map { project.floors[$0.path.floor].rooms[$0.path.room].id }
        case .device(let id): return project.devices.first { $0.id == id }.flatMap { project.deviceRoomID($0) }
        case .zone(let id): return project.zoneRoom(id)?.id
        default:
            if case .room(let id) = scope { return id }
            return nil
        }
    }

    func select(_ selection: Selection?) {
        selected = selection.map { expandingGroups([$0]) } ?? []
        if case .view = selection { mode = .dashboard }
        else if selection != nil, mode == .dashboard { mode = .plan }
    }

    // MARK: Actions

    func deleteSelection() {
        let doomed = selected
        guard !doomed.isEmpty else { return }
        selected = []
        let name: String = if doomed.count > 1 { "Delete \(doomed.count) Items" } else {
            switch doomed.first! {
            case .room: "Delete Room"; case .wall: "Delete Wall"; case .opening: "Delete Opening"
            case .furniture: "Delete Furniture"; case .device: "Delete Device"; case .view: "Delete View"
            case .zone: "Delete Zone"; case .label: "Delete Label"; case .dimension: "Delete Dimension Line"
            }
        }
        // If the room being shown on its own is deleted, go back to showing its whole floor.
        for case .room(let id) in doomed where scope == .room(id) { scope = project.scope(forFloor: floorIndex) }
        edit(name) { p in
            for item in doomed {
                switch item {
                case .room(let id): p.deleteRoom(id)
                case .wall(let id): p.deleteWall(id)
                case .opening(let id): p.deleteOpening(id)
                case .furniture(let id): p.deleteFurniture(id)
                case .device(let id): p.devices.removeAll { $0.id == id }
                case .view(let id): p.views.removeAll { $0.id == id }
                case .zone(let id): p.deleteZone(id)
                case .label(let id): p.deleteLabel(id)
                case .dimension(let id): p.deleteDimension(id)
                }
            }
        }
    }

    func duplicateSelection() {
        if selected.count > 1 {
            // A group: the same as copying it and pasting beside the originals.
            let items = arrangeItems
            var copies: [ArrangeItem] = []
            edit("Duplicate \(items.count) Items") { copies = $0.paste($0.clipboard(of: items), into: nil) }
            if !copies.isEmpty { selected = Set(copies.map(Selection.init)) }
            return
        }
        switch selection {
        case .room(let id):
            var newID: UUID?
            edit("Duplicate Room") { newID = $0.duplicateRoom(id) }
            if let newID { selection = .room(newID) }
        case .furniture(let id):
            var newID: UUID?
            edit("Duplicate Furniture") { newID = $0.duplicateFurniture(id) }
            if let newID { selection = .furniture(newID) }
        case .opening(let id):
            guard let loc = project.openingLocation(id) else { return }
            let wall = project.floors[loc.path.floor].rooms[loc.path.room].walls[loc.wall]
            var copy = wall.openings[loc.opening]
            copy.id = UUID(); copy.linkedOpeningID = nil
            copy.offset += copy.width + 0.2
            edit("Duplicate Opening") { $0.addOpening(copy, toWall: wall.id) }
            selection = .opening(copy.id)
        case .view(let id):
            guard var copy = project.views.first(where: { $0.id == id }) else { return }
            copy.id = UUID(); copy.name += " Copy"
            edit("Duplicate View") { $0.views.append(copy) }
            selection = .view(copy.id)
        case .device(let id):
            guard var copy = project.devices.first(where: { $0.id == id }) else { return }
            copy.id = UUID(); copy.name += " Copy"; copy.entityID = ""; copy.furnitureID = nil
            copy.scanDeviceID = nil      // the copy was made here, not marked on the phone
            copy.position = copy.position + Point2(0.3, 0.3)
            edit("Duplicate Device") { $0.devices.append(copy) }
            selection = .device(copy.id)
        case .label(let id):
            var newID: UUID?
            edit("Duplicate Label") { newID = $0.duplicateLabel(id) }
            if let newID { selection = .label(newID) }
        case .zone(let id):
            var newID: UUID?
            edit("Duplicate Zone") { newID = $0.duplicateZone(id) }
            if let newID { selection = .zone(newID) }
        default: break
        }
    }

    func rotateSelection(by angle: Double) {
        if selected.count > 1 {
            let items = arrangeItems
            edit("Rotate \(items.count) Items") { p in
                p.rotateLayout(items, by: angle)
            }
            return
        }
        switch selection {
        case .furniture(let id): edit("Rotate Furniture") { $0.updateFurniture(id) { $0.rotation += angle } }
        case .room(let id):
            edit("Rotate Room") { p in
                guard let path = p.roomPath(id) else { return }
                let before = p.floors[path.floor].rooms[path.room]
                p.floors[path.floor].rooms[path.room].rotation += angle
                p.alignOpenings(inRoom: id)
                p.carryClosets(ofRoom: id, movedFrom: before)
            }
        default: break
        }
    }

    // MARK: Arranging a group

    func alignSelection(_ alignment: ArrangeAlignment) {
        let items = arrangeItems
        edit("Align") { $0.align(items, to: alignment) }
    }

    func distributeSelection(_ axis: ArrangeAxis) {
        let items = arrangeItems
        edit("Distribute") { $0.distribute(items, along: axis) }
    }

    func flipSelection(_ axis: ArrangeAxis) {
        let items = arrangeItems
        edit("Flip") { $0.flip(items, axis) }
    }

    /// ⌘C: remembers the selected furniture and devices.
    func copySelection() {
        let items = arrangeItems
        if !items.isEmpty { Self.clipboard = project.clipboard(of: items) }
    }

    /// ⌘V: pastes what was copied and selects the copies. They go beside the originals, or into the
    /// middle of another room if that room (or something in it) was clicked since copying.
    func pasteClipboard() {
        guard let clip = Self.clipboard else { return }
        let target = contextRoomID
        var copies: [ArrangeItem] = []
        edit("Paste") { copies = $0.paste(clip, into: target) }
        guard !copies.isEmpty else {
            alert = AlertInfo(title: "No room to paste into", message: "Draw or import a room first.")
            return
        }
        selected = Set(copies.map(Selection.init))
        // Remember the copies instead, so pasting again steps along rather than piling up on the same spot.
        Self.clipboard = project.clipboard(of: copies)
        if mode == .dashboard { mode = .plan }
    }

    /// Adds a rectangular room and selects it.
    func addRoom(center: Point2, width: Double, depth: Double) {
        var newID: UUID?
        let floor = floorIndex
        edit("Add Room") { p in
            newID = p.addRectangularRoom(name: "Room \(p.allRooms.count + 1)", center: center, width: width, depth: depth, floor: floor)
        }
        if let newID { selection = .room(newID) }
        tool = .select
    }

    /// Adds a default-sized room next to the existing ones (used by the + button; no dragging needed).
    func addRoomBesideHouse() {
        let bounds = project.floors[floorIndex].worldBounds
        let center = bounds.map { Point2($0.max.x + 0.114 + 1.8, $0.min.y + 0.114 + 1.5) } ?? .zero
        addRoom(center: center, width: 3.6, depth: 3.0)
        planTransform = nil
    }

    /// Resolve the room before converting the pointer into local coordinates. A hidden
    /// floor or a stale selection must never receive a drop.
    func placement(kind: String, atWorld world: Point2?, bypass: Bool = false,
                   requireFloor: Bool = false, rotation: Double = 0) -> FurniturePlacement? {
        let asset = project.furnitureModel(kind)
        let entry = FurnitureCatalog.item(kind)
        guard asset != nil || entry.id == kind else { return nil }
        let rooms = project.rooms(in: scope)
        let hit = world.flatMap { point in rooms.last { polygonContains($0.floorPolygon, $0.toLocal(point)) } }
        if requireFloor && hit == nil && entry.category != "Outdoors" { return nil }
        let context = contextRoomID
        guard let room = hit ?? rooms.first(where: { $0.id == context }) ?? rooms.first else { return nil }
        var position = world.map(room.toLocal) ?? room.floorPolygon.reduce(.zero, +) * (1 / Double(max(1, room.floorPolygon.count)))
        if let world, snapToGrid && !bypass {
            let step = PlanRenderer.gridStep(units: project.units)
            position = room.toLocal(Point2((world.x / step).rounded() * step, (world.y / step).rounded() * step))
        }
        var item = asset?.make(at: position) ?? FurnitureCatalog.make(kind, at: position)
        item.rotation = rotation
        let smart = smartPlacement && !bypass && hit != nil
        return smart ? room.guidedPlacement(of: item) : room.placement(of: item, tolerance: 0, surfaces: false)
    }

    @discardableResult
    func place(_ proposal: FurniturePlacement) -> Bool {
        let item = proposal.item
        guard project.rooms(in: scope).contains(where: { $0.id == proposal.roomID }),
              item.assetRef == nil || project.furnitureModel(item.assetRef) != nil else { return false }
        edit("Add \(item.name)") { $0.addFurniture(item, toRoom: proposal.roomID) }
        guard project.furniture(item.id) != nil else { return false }
        hiddenLayers.remove(.furniture)
        selection = .furniture(item.id)
        tool = .select
        return true
    }

    func addFurniture(kind: String, atWorld world: Point2?) {
        guard let proposal = placement(kind: kind, atWorld: world, rotation: placementRotation) else {
            alert = AlertInfo(title: "No room to put it in", message: "Draw or import a room first, then add furniture.")
            return
        }
        place(proposal)
    }

    func changeFinish(_ ids: [UUID], color: RGBA? = nil, material: FurnitureMaterial? = nil) {
        edit(color == nil ? "Change Material" : "Recolour Furniture") { project in
            for id in ids {
                project.updateFurniture(id) { item in
                    if let color { item.color = color }
                    if let material { item.material = material }
                }
            }
        }
    }

    func resetFinish(_ ids: [UUID]) {
        edit("Reset Finish") { project in
            for id in ids {
                guard let item = project.furniture(id) else { continue }
                let standard = project.furnitureModel(item.assetRef)?.make(at: .zero) ?? FurnitureCatalog.make(item.kind, at: .zero)
                project.updateFurniture(id) {
                    $0.color = standard.color
                    $0.material = standard.material
                }
            }
        }
    }

    /// Snap the outside of a furniture selection as one rectangle in the room's axes.
    /// A mixed selection or a layout spanning several rooms keeps its exact translation.
    func moveLayout(_ items: [ArrangeItem], from base: HouseProject, delta: Point2, bypass: Bool) {
        var shift = delta
        dragGuides = []
        if smartPlacement && !bypass, let first = items.first, case .furniture(let id) = first,
           let loc = base.furnitureLocation(id) {
            var room = base.floors[loc.path.floor].rooms[loc.path.room]
            let moving = room.furniture.filter { movingItemIDs.contains($0.id) }
            if moving.count == items.count {
                room.furniture.removeAll { movingItemIDs.contains($0.id) }
                if let result = room.guidedLayout(moving, delta: delta) {
                    shift = result.shift
                    dragGuides = result.guides
                }
            }
        }
        drag { p in
            p = base
            for item in items { p.move(item, byWorld: shift) }
        }
    }

    func movePiece(_ id: UUID, to local: Point2, bypass: Bool) {
        guard let loc = project.furnitureLocation(id) else { return }
        let source = project.floors[loc.path.floor].rooms[loc.path.room]
        if movingItemIDs.count > 1, let base = dragStart, let original = base.furniture(id) {
            let delta = (local - original.position).rotated(by: source.rotation)
            moveLayout(movingItemIDs.map(ArrangeItem.furniture), from: base, delta: delta, bypass: bypass)
            return
        }
        let world = source.toWorld(local)
        let destination = project.rooms(in: scope).last { polygonContains($0.floorPolygon, $0.toLocal(world)) } ?? source
        var item = source.furniture[loc.index]
        item.position = destination.toLocal(world)
        item.rotation += source.rotation - destination.rotation
        item.elevation = dragStart?.furniture(id)?.elevation ?? item.elevation
        let smart = smartPlacement && !bypass
        let proposal = smart ? destination.guidedPlacement(of: item)
            : destination.placement(of: item, tolerance: 0, surfaces: false)
        dragGuides = proposal.guides
        if placementHint != proposal.hint { placementHint = proposal.hint }
        drag { project in
            project.updateFurniture(id) {
                $0.position = source.toLocal(destination.toWorld(proposal.item.position))
                $0.elevation = proposal.item.elevation
            }
        }
    }

    func addDevice(kind: DeviceKind, atWorld world: Point2?) {
        guard let roomID = world.flatMap({ project.roomID(at: $0, onFloor: floorIndex) }) ?? contextRoomID ?? project.floors[floorIndex].rooms.first?.id,
              let room = project.room(roomID) else {
            alert = AlertInfo(title: "No room to put it in", message: "Draw or import a room first, then add devices.")
            return
        }
        let local = world.map(room.toLocal) ?? room.floorPolygon.reduce(.zero, +) * (1 / Double(max(1, room.floorPolygon.count)))
        let device = Device(name: "\(room.name) \(kind.label)", entityID: "", kind: kind, roomID: roomID, position: local)
        edit("Add \(kind.label)") { $0.devices.append(device) }
        selection = .device(device.id)
        tool = .select
    }

    /// Adds a zone from the corners clicked on the plan (house coordinates) and selects it.
    /// Returns false, with an explanation on screen, if the corners aren't inside a room.
    @discardableResult
    func addZone(corners: [Point2]) -> Bool {
        var newID: UUID?
        let floor = floorIndex
        edit("Add Zone") { newID = $0.addZone(corners: corners, onFloor: floor) }
        guard let newID else {
            alert = AlertInfo(title: "Zones go inside a room", message: "Start the zone with a click on a room's floor.")
            return false
        }
        selection = .zone(newID)
        tool = .select
        return true
    }

    func addOpening(kind: OpeningKind, style: OpeningStyle? = nil, toWall wallID: UUID, offset: Double? = nil) {
        guard let wall = project.wall(wallID) else { return }
        guard wall.railing != true else {
            alert = AlertInfo(title: "Railing selected", message: "Change the railing back to a wall before adding an opening.")
            return
        }
        let opening = Opening(kind: kind, style: style, offset: offset ?? wall.length / 2)
        edit("Add \(style?.label ?? kind.label)") { $0.addOpening(opening, toWall: wallID) }
        selection = .opening(opening.id)
        tool = .select
    }

    // MARK: Splitting and merging rooms

    /// What to do with a wall drawn right across a room.
    enum SplitChoice { case split, partition, cancel }

    /// Asks what a wall drawn right across a room should do. A stored closure (a function kept in a
    /// variable) so the automated checks, which can't click buttons, can answer for the user.
    var askAboutSplit: (_ roomName: String) -> SplitChoice = { roomName in
        let prompt = NSAlert()
        prompt.messageText = "Split “\(roomName)” into two rooms?"
        prompt.informativeText = "This wall runs from one side of the room to the other. Split makes two rooms, each with its own name, floor and contents. Keep as One Room just adds the wall as a partition inside the room."
        prompt.addButton(withTitle: "Split into Two Rooms")
        prompt.addButton(withTitle: "Keep as One Room")
        prompt.addButton(withTitle: "Cancel")
        switch prompt.runModal() {
        case .alertFirstButtonReturn: return .split
        case .alertSecondButtonReturn: return .partition
        default: return .cancel
        }
    }

    /// Splits a room along a drawn line and selects the new part. Returns false if the line doesn't cross the room.
    func splitRoom(_ roomID: UUID, along path: [Point2], reach: Double) -> Bool {
        var newID: UUID?
        edit("Split Room") { newID = $0.splitRoom(roomID, along: path, reach: reach) }
        guard let newID else { return false }
        selection = .room(newID)
        tool = .select
        return true
    }

    /// How two rooms can be joined.
    enum MergeChoice { case oneRoom, openPlan, cancel }

    /// Asks how to join two rooms (see `askAboutSplit` for why this is a stored closure).
    var askAboutMerge: (_ room: String, _ other: String) -> MergeChoice = { room, other in
        let prompt = NSAlert()
        prompt.messageText = "Join “\(room)” and “\(other)”"
        prompt.informativeText = "Make One Room removes the wall between them: “\(room)” keeps its name and floor and takes in everything from “\(other)”. Keep Two Rooms leaves both rooms as they are but with no wall between them (open plan). Doors and windows in the wall between them are removed either way."
        prompt.addButton(withTitle: "Make One Room")
        prompt.addButton(withTitle: "Keep Two Rooms, No Wall")
        prompt.addButton(withTitle: "Cancel")
        switch prompt.runModal() {
        case .alertFirstButtonReturn: return .oneRoom
        case .alertSecondButtonReturn: return .openPlan
        default: return .cancel
        }
    }

    /// Joins a room with a neighbour, after asking whether to make one room or keep two with no wall between.
    func joinRooms(_ roomID: UUID, with otherID: UUID) {
        guard let room = project.room(roomID), let other = project.room(otherID) else { return }
        let choice = askAboutMerge(room.name, other.name)
        guard choice != .cancel else { return }
        var worked = false
        edit(choice == .oneRoom ? "Merge Rooms" : "Open Up Rooms") {
            worked = choice == .oneRoom ? $0.mergeRooms(roomID, with: otherID) : $0.openUpRooms(roomID, and: otherID)
        }
        if worked {
            if scope == .room(otherID), choice == .oneRoom { scope = .room(roomID) }
            selection = .room(roomID)
        } else {
            alert = AlertInfo(title: "These rooms couldn’t be joined", message: "A door or window sits across the end of the wall they share. Move or delete it, then try again.")
        }
    }

    /// Adds a closet against a wall (see `HouseProject.addCloset`) and selects it.
    func addCloset(toWall wallID: UUID, at offset: Double, inside: Bool, walkIn: Bool) {
        var newID: UUID?
        edit("Add Closet") { newID = $0.addCloset(toWall: wallID, at: offset, inside: inside, walkIn: walkIn) }
        guard let newID else {
            alert = AlertInfo(title: "A closet can’t go on this wall", message: "Closets go against a straight wall at least 2 ft (0.6 m) long. Straighten a curved wall first, or pick another wall.")
            return
        }
        selection = .room(newID)
        tool = .select
    }

    /// Creates a dashboard view. For 3D it copies the editor camera's current angle.
    func addView(scope: ViewScope, mode: ViewMode) {
        let base: String
        switch scope {
        case .wholeHouse, .floor:
            // With one floor the view is "the house"; with several it is named after its floor.
            base = project.floors.count > 1 ? project.name(of: scope) : (mode == .plan2D ? "Floor Plan" : "Whole House")
        case .room(let id): base = project.room(id)?.name ?? "Room"
        }
        var name = base, n = 2
        while project.views.contains(where: { slug($0.name) == slug(name) }) { name = "\(base) \(n)"; n += 1 }
        var view = SavedView(name: name, scope: scope, mode: mode)
        view.yawDegrees = camera3DYaw
        view.pitchDegrees = camera3DPitch
        if scope.isRoom { view.imageWidth = 1280; view.imageHeight = 1100 }
        edit("Add Dashboard View") { $0.views.append(view) }
        selection = .view(view.id)
        self.mode = .dashboard
    }

    // MARK: Import

    func loadSampleHouse() {
        edit("Load Sample House") { $0 = SampleHouse.make() }
        selection = nil; scope = .wholeHouse; planTransform = nil; resetCamera3D.toggle()
    }

    func importSampleScan() {
        let bundle = SampleHouse.makeScan()
        guard let data = try? ScanImporter.encode(bundle) else { return }
        importScan(bundle, data: data, fileName: "sample-office.mapperscan")
    }

    func importScanFromPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.mapperScan, .json]
        panel.message = "Choose a .mapperscan file sent from the Mapper Scan iPhone app."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            importScan(try ScanImporter.decode(data), data: data, fileName: url.lastPathComponent)
        } catch {
            alert = AlertInfo(title: "Couldn’t import that scan", message: error.localizedDescription)
        }
    }

    /// Imports a scan that arrived over the network from the iPhone app (see ScanInbox.swift).
    func importReceivedScan(_ bundle: ScanBundle, data: Data) {
        // File names can't contain "/" or ":", so swap them out of the scan's name.
        let safeName = bundle.name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        importScan(bundle, data: data, fileName: "\(safeName).mapperscan")
    }

    private func importScan(_ bundle: ScanBundle, data: Data, fileName: String) {
        // Keep the original file inside the project, under a name that can't collide with an earlier import.
        var stored = fileName
        var index = 2
        while document.scans.keys.contains(where: { $0.caseInsensitiveCompare(stored) == .orderedSame }) {
            stored = "\(index)-\(fileName)"
            index += 1
        }
        guard scanReview == nil else {
            alert = AlertInfo(title: "Review already open", message: "Finish reviewing the first scan, then send this one again.")
            return
        }
        let previous = project.scans.reversed().lazy
            .compactMap { self.document.scans[$0.fileName].flatMap { try? ScanImporter.decode($0) } }
            .first { $0.id == bundle.id }
        let review = ScanReview(project: project, floor: floorIndex, bundle: bundle, previous: previous, file: stored, data: data)
        if review.incoming.isEmpty && review.changes.isEmpty {
            alert = AlertInfo(title: review.notes.isEmpty ? "Already up to date" : "Check scan",
                              message: review.notes.isEmpty ? "No new rooms, devices or furniture changes." : review.notes.joined(separator: "\n"))
        } else { scanReview = review }
    }

    func commitScan(_ review: ScanReview, choices: ScanReview.Choices) {
        guard scanReview?.id == review.id else { return }
        scanReview = nil
        guard project == review.original else {
            alert = AlertInfo(title: "House changed", message: "Reopen the scan to review it against the current plan.")
            return
        }
        let proposal = review.proposal(choices)
        guard proposal.changed else { return }
        var next = proposal.project
        let date = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
        let id = project.scans.contains { $0.id == review.bundle.id } ? UUID() : review.bundle.id
        next.scans.append(ScanRecord(id: id, name: review.bundle.name, importedAt: date, fileName: review.fileName))
        document.scans[review.fileName] = review.data
        let updating = review.updating || choices.comparing != nil
        edit(updating ? "Update from Scan" : "Import Scan") { $0 = next }
        if !review.incoming.isEmpty && choices.comparing == nil {
            scope = project.scope(forFloor: review.floor)
            planTransform = nil
            resetCamera3D.toggle()
        }
        selected = []
        alert = AlertInfo(title: updating ? "Updated from scan" : "Scan imported",
                          message: "\(choices.comparing == nil ? review.incoming.count : 0) new room(s) and \(choices.selected.count) selected change(s).")
    }

    // MARK: Labels and dimension lines

    /// Asks for a line of text in a small dialog. Returns nil if the user cancels or leaves it empty.
    private func askForText(title: String, button: String, initial: String = "") -> String? {
        let prompt = NSAlert()
        prompt.messageText = title
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = initial
        field.placeholderString = "e.g. Reading nook"
        prompt.accessoryView = field
        prompt.addButton(withTitle: button)
        prompt.addButton(withTitle: "Cancel")
        prompt.window.initialFirstResponder = field
        guard prompt.runModal() == .alertFirstButtonReturn else { return nil }
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// The Label tool's click: asks for the text, then puts the label there.
    func promptForLabel(at world: Point2) {
        guard let text = askForText(title: "Label text", button: "Add Label") else { return }
        addLabel(text, at: world)
    }

    /// Adds a text label to the floor being shown and selects it.
    @discardableResult
    func addLabel(_ text: String, at world: Point2) -> UUID? {
        var newID: UUID?
        let floor = floorIndex
        edit("Add Label") { newID = $0.addLabel(text, at: world, onFloor: floor) }
        hiddenLayers.remove(.annotations)        // a new label on a hidden layer would look like nothing happened
        if let newID { selection = .label(newID) }
        return newID
    }

    /// Double-clicking a label: asks for new text.
    func editLabelText(_ id: UUID) {
        guard let label = project.label(id), let text = askForText(title: "Label text", button: "Change", initial: label.text) else { return }
        edit("Change Label") { $0.updateLabel(id) { $0.text = text } }
    }

    /// Adds a dimension line between two points on the floor being shown and selects it.
    @discardableResult
    func addDimension(from start: Point2, to end: Point2) -> UUID? {
        var newID: UUID?
        let floor = floorIndex
        edit("Add Dimension Line") { newID = $0.addDimension(from: start, to: end, onFloor: floor) }
        hiddenLayers.remove(.annotations)
        if let newID { selection = .dimension(newID) }
        return newID
    }

    // MARK: Floors

    /// Asks how a new floor should start (a copy of the layout below, or empty), adds it and shows it.
    func promptForNewFloor() {
        let below = project.floors[project.floors.count - 1]
        let prompt = NSAlert()
        prompt.messageText = "Add a floor above “\(below.name)”"
        prompt.informativeText = "Copy Layout gives the new floor the same rooms as “\(below.name)” as bare walls (no doors, windows, furniture or devices), ready to rearrange. Start Empty gives a blank floor with the floor below shown faintly as a guide."
        prompt.addButton(withTitle: "Copy Layout")
        prompt.addButton(withTitle: "Start Empty")
        prompt.addButton(withTitle: "Cancel")
        let answer = prompt.runModal()
        guard answer != .alertThirdButtonReturn else { return }
        addFloor(copyLayout: answer == .alertFirstButtonReturn)
    }

    /// Adds a floor on top, with or without a copy of the layout of the floor below, and switches to it.
    func addFloor(copyLayout: Bool) {
        let source = project.floors.count - 1
        // The second floor is usually called the "First Floor" or "Upstairs"; a number is unambiguous.
        let name = "Floor \(project.floors.count + 1)"
        var index = 0
        edit("Add Floor") { index = $0.addFloor(name: name, copyingLayoutOf: copyLayout ? source : nil) }
        selection = nil
        scope = project.scope(forFloor: index)
        planTransform = nil; resetCamera3D.toggle()
        if mode == .dashboard { mode = .plan }
    }

    /// Deletes a floor after checking with the user, since its rooms, devices and dashboard views go with it.
    func deleteFloor(_ index: Int) {
        guard project.floors.count > 1, project.floors.indices.contains(index) else { return }
        let floor = project.floors[index]
        let prompt = NSAlert()
        prompt.alertStyle = .warning
        prompt.messageText = "Delete “\(floor.name)”?"
        prompt.informativeText = "Its \(floor.rooms.count) room(s), the devices in them and the dashboard views of it are deleted too. You can undo this."
        prompt.addButton(withTitle: "Delete Floor")
        prompt.addButton(withTitle: "Cancel")
        guard prompt.runModal() == .alertFirstButtonReturn else { return }
        selection = nil
        scope = .wholeHouse
        edit("Delete Floor") { $0.deleteFloor(index) }
        planTransform = nil; resetCamera3D.toggle()
    }

    /// Changes the floor being shown, in place, as one undo step.
    func editFloor(_ actionName: String, _ change: @escaping (inout Floor) -> Void) {
        let index = floorIndex
        edit(actionName) { change(&$0.floors[index]) }
    }

    // MARK: Splitting a wall

    /// Puts a new corner in a wall, `offset` metres from its start (the middle if nil), so the corner can be
    /// dragged to reshape the room. Returns whether it worked.
    @discardableResult
    func splitWall(_ wallID: UUID, at offset: Double? = nil) -> Bool {
        guard let wall = project.wall(wallID) else { return false }
        var newID: UUID?
        edit("Add Corner") { newID = $0.splitWall(wallID, at: offset ?? wall.length / 2) }
        guard newID != nil else {
            alert = AlertInfo(title: "Can’t put a corner there", message: "A corner needs a little wall on each side and can’t go inside a door or window. Move the door or window, or pick another spot.")
            return false
        }
        selection = .wall(wallID)     // its end handle is now the new corner, ready to drag
        return true
    }

    /// Bends a wall into a curve. `depth` is how far the middle moves as a share of the distance between
    /// the wall's ends (0.1 = a tenth, 0.5 = a half circle); `outward` bows it out of the room.
    /// Returns whether it worked.
    @discardableResult
    func curveWall(_ wallID: UUID, depth: Double, outward: Bool) -> Bool {
        guard let wall = project.wall(wallID) else { return false }
        return setWallBulge(wallID, to: wall.chordLength * depth * (outward ? 1 : -1))
    }

    /// Sets how far a wall's middle bows out of the room, in metres (negative = into the room, 0 = straight).
    @discardableResult
    func setWallBulge(_ wallID: UUID, to bulge: Double) -> Bool {
        var worked = false
        edit(abs(bulge) < 0.01 ? "Straighten Wall" : "Curve Wall") { worked = $0.curveWall(wallID, bulge: bulge) }
        if !worked {
            alert = AlertInfo(title: "This wall can’t be curved", message: "It is too short to bend. A wall needs to be at least 1 ft (30 cm) long.")
        }
        return worked
    }

    // MARK: Tracing picture

    /// Lets the user pick a picture of a floor plan and shows it under the current floor to draw over.
    func importTraceImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.message = "Choose a picture of a floor plan (a scan, photo or screenshot) to trace over."
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Double,
              let height = properties[kCGImagePropertyPixelHeight] as? Double, width > 0, height > 0 else {
            return
        }
        var fileName = "trace-" + url.lastPathComponent
        if let existing = document.textures[fileName], existing != data { fileName = "trace-\(UUID().uuidString.prefix(6))-\(url.lastPathComponent)" }
        document.textures[fileName] = data
        // Until the scale is set, guess: as wide as the rooms already drawn, or 12 m for an empty floor.
        let bounds = project.floors[floorIndex].worldBounds
        let guessedWidth = max(4, bounds?.width ?? 12)
        let metresPerPixel = guessedWidth / width
        let center = bounds?.center ?? .zero
        let origin = center - Point2(guessedWidth / 2, height * metresPerPixel / 2)
        editFloor("Add Tracing Picture") {
            $0.traceImage = TraceImage(fileName: fileName, origin: origin, pixelWidth: width, pixelHeight: height, metresPerPixel: metresPerPixel)
        }
        planTransform = nil
        showPlan()
        tool = .setTraceScale       // the natural next step: tell Mapper how big the picture really is
    }

    /// Finishes "Set Scale": asks how long the line just drawn on the picture really is, and resizes the picture to match.
    func setTraceScale(from a: Point2, to b: Point2) {
        tool = .select
        guard a.distance(to: b) > 0.001, project.floors[floorIndex].traceImage != nil else { return }
        let prompt = NSAlert()
        prompt.messageText = "How long is that in real life?"
        prompt.informativeText = project.units == .imperial ? "Type the real length of the line you drew, e.g. 12' 6\" or 150\"." : "Type the real length of the line you drew, e.g. 3.8 m or 380 cm."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
        field.stringValue = LengthFormatter.string(a.distance(to: b), units: project.units)
        prompt.accessoryView = field
        prompt.addButton(withTitle: "Set Scale")
        prompt.addButton(withTitle: "Cancel")
        prompt.window.initialFirstResponder = field
        guard prompt.runModal() == .alertFirstButtonReturn else { return }
        guard let length = LengthFormatter.parse(field.stringValue, units: project.units), length > 0.01 else {
            alert = AlertInfo(title: "That isn’t a length", message: "Nothing was changed. Choose Set Scale again and type a length such as \(project.units == .imperial ? "12' 6\"" : "3.8 m").")
            return
        }
        applyTraceScale(from: a, to: b, realLength: length)
    }

    /// Resizes the tracing picture so the distance between two points on it becomes `realLength` metres.
    func applyTraceScale(from a: Point2, to b: Point2, realLength: Double) {
        editFloor("Set Picture Scale") { $0.traceImage?.setScale(from: a, to: b, realLength: realLength) }
        planTransform = nil
    }

    /// Lets the user pick an image and uses it as a room's floor.
    func importFloorTexture(forRoom roomID: UUID) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.message = "Choose a photo or sample image of the flooring."
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) else { return }
        var fileName = url.lastPathComponent
        if let existing = document.textures[fileName], existing != data { fileName = "\(UUID().uuidString.prefix(6))-\(fileName)" }
        document.textures[fileName] = data
        edit("Import Floor Image") { p in
            let asset = p.textures.first { $0.fileName == fileName } ?? TextureAsset(name: url.deletingPathExtension().lastPathComponent, fileName: fileName)
            if !p.textures.contains(where: { $0.id == asset.id }) { p.textures.append(asset) }
            guard let path = p.roomPath(roomID) else { return }
            p.floors[path.floor].rooms[path.room].flooring.type = .image
            p.floors[path.floor].rooms[path.room].flooring.textureID = asset.id
        }
    }

    func exportMeasurements() {
        guard let data = MeasurementReport.pdf(project: project) else {
            alert = AlertInfo(title: "Cannot create report", message: "Add a room to the house before exporting measurements.")
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = project.name + " Measurements.pdf"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try data.write(to: url, options: .atomic)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            alert = AlertInfo(title: "Could not save report", message: error.localizedDescription)
        }
    }

    // MARK: Export

    /// Renders and writes the Home Assistant export. `views` nil = every saved view.
    func exportDashboard(views: [SavedView]?) {
        let chosen = views ?? project.views
        guard !chosen.isEmpty else {
            alert = AlertInfo(title: "No dashboard views yet", message: "Switch to Dashboard and add a view of the whole house or of a room first.")
            return
        }
        dashboardReview = DashboardReview(views: chosen)
    }

    func finishDashboardReview() {
        guard let chosen = reviewedExport else { return }
        reviewedExport = nil
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Export Here"
        panel.message = "Choose where to put the export folder. An existing export of this project there is replaced."
        guard panel.runModal() == .OK, let parent = panel.url else { return }
        let folder = parent.appendingPathComponent("\(project.name) Dashboard Export")
        do {
            let manifest = try ViewRenderer.writeExport(project: project, textures: document.textures, views: chosen, to: folder)
            lastExportFolder = folder
            var message = "Wrote \(manifest.views.count) view(s) to “\(folder.lastPathComponent)”. Open README.md inside it for install steps."
            if !manifest.skippedDevices.isEmpty {
                message += "\n\nLeft out (no usable entity ID):\n• " + manifest.skippedDevices.joined(separator: "\n• ")
            }
            alert = AlertInfo(title: "Export complete", message: message)
            NSWorkspace.shared.activateFileViewerSelecting([folder.appendingPathComponent("README.md")])
        } catch {
            alert = AlertInfo(title: "Export failed", message: error.localizedDescription)
        }
    }
}
