// EditorModel.swift
// The editor's working state for one window: what is selected, which tool is active, which
// view is showing — plus every action a button, menu or mouse drag can trigger. The house
// itself lives in HouseDocument; this class is the go-between that changes it (with Undo).

import AppKit
import MapperCore
import MapperRender
import SwiftUI
import UniformTypeIdentifiers

/// The one thing currently selected in the editor.
enum Selection: Hashable {
    case room(UUID), wall(UUID), opening(UUID), furniture(UUID), device(UUID), view(UUID)
    var id: UUID {
        switch self {
        case .room(let id), .wall(let id), .opening(let id), .furniture(let id), .device(let id), .view(let id): id
        }
    }
}

enum EditorMode: String, CaseIterable {
    case plan = "2D Plan", model3D = "3D Model", dashboard = "Dashboard"
}

/// What a click on the canvas does.
enum Tool: Equatable {
    case select
    case drawRoom
    case drawWall
    case addOpening(OpeningKind, OpeningStyle?)
    case addFurniture(String)
    case addDevice(DeviceKind)

    var hint: String {
        switch self {
        case .select: "Click to select. Drag to move. Drag empty space to pan; pinch or ⌘-scroll to zoom."
        case .drawRoom: "Drag a rectangle to draw a new room."
        case .drawWall: "Click each corner. Type a length + Return for an exact wall. Click the first corner again to close the room; double-click to stop with the walls open. Esc cancels."
        case .addOpening(let kind, let style): "Click a wall to add a \((style?.label ?? kind.label).lowercased())."
        case .addFurniture(let kind): "Click in a room to place the \(FurnitureCatalog.item(kind).name.lowercased())."
        case .addDevice(let kind): "Click in a room to place the \(kind.label.lowercased())."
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

    @Published var selection: Selection?
    @Published var mode: EditorMode = .plan
    @Published var tool: Tool = .select
    /// Show the whole house or just one room.
    @Published var scope: ViewScope = .wholeHouse
    /// Pan/zoom of the 2D canvas. nil means "fit everything" on the next draw.
    @Published var planTransform: PlanTransform?
    @Published var showWallLengths = true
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

    /// The project as it was when a mouse drag began (so the whole drag becomes one Undo step).
    private var dragStart: HouseProject?

    init(document: HouseDocument) {
        self.document = document
    }

    var project: HouseProject { document.project }

    // MARK: Changing the project

    /// Makes one undoable change. `change` receives the project and edits it in place.
    func edit(_ actionName: String, _ change: (inout HouseProject) -> Void) {
        let old = document.project
        var new = old
        change(&new)
        guard new != old else { return }
        document.apply(new, replacing: old, actionName: actionName, undoManager: undoManager)
    }

    /// Mouse drags change the project many times a second. These three functions show each
    /// step live but record only ONE Undo entry for the whole drag.
    func beginDrag() { dragStart = document.project }
    func drag(_ change: (inout HouseProject) -> Void) { change(&document.project) }
    func endDrag(_ actionName: String) {
        guard let start = dragStart else { return }
        dragStart = nil
        let final = document.project
        guard final != start else { return }
        document.apply(final, replacing: start, actionName: actionName, undoManager: undoManager)
    }

    // MARK: Selection helpers

    var selectionIDs: Set<UUID> { selection.map { [$0.id] } ?? [] }

    /// The room the current selection belongs to (used as the default place to add things).
    var contextRoomID: UUID? {
        switch selection {
        case .room(let id): return id
        case .wall(let id): return project.wallLocation(id).map { project.floors[$0.path.floor].rooms[$0.path.room].id }
        case .opening(let id): return project.openingLocation(id).map { project.floors[$0.path.floor].rooms[$0.path.room].id }
        case .furniture(let id): return project.furnitureLocation(id).map { project.floors[$0.path.floor].rooms[$0.path.room].id }
        case .device(let id): return project.devices.first { $0.id == id }.flatMap { project.deviceRoomID($0) }
        default:
            if case .room(let id) = scope { return id }
            return nil
        }
    }

    func select(_ selection: Selection?) {
        self.selection = selection
        if case .view = selection { mode = .dashboard }
        else if selection != nil, mode == .dashboard { mode = .plan }
    }

    // MARK: Actions

    func deleteSelection() {
        guard let selection else { return }
        self.selection = nil
        switch selection {
        case .room(let id):
            if scope == .room(id) { scope = .wholeHouse }
            edit("Delete Room") { $0.deleteRoom(id) }
        case .wall(let id): edit("Delete Wall") { $0.deleteWall(id) }
        case .opening(let id): edit("Delete Opening") { $0.deleteOpening(id) }
        case .furniture(let id): edit("Delete Furniture") { $0.deleteFurniture(id) }
        case .device(let id): edit("Delete Device") { $0.devices.removeAll { $0.id == id } }
        case .view(let id): edit("Delete View") { $0.views.removeAll { $0.id == id } }
        }
    }

    func duplicateSelection() {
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
            copy.position = copy.position + Point2(0.3, 0.3)
            edit("Duplicate Device") { $0.devices.append(copy) }
            selection = .device(copy.id)
        default: break
        }
    }

    func rotateSelection(by angle: Double) {
        switch selection {
        case .furniture(let id): edit("Rotate Furniture") { $0.updateFurniture(id) { $0.rotation += angle } }
        case .room(let id):
            edit("Rotate Room") { p in
                guard let path = p.roomPath(id) else { return }
                p.floors[path.floor].rooms[path.room].rotation += angle
                p.alignOpenings(inRoom: id)
            }
        default: break
        }
    }

    /// Adds a rectangular room and selects it.
    func addRoom(center: Point2, width: Double, depth: Double) {
        var newID: UUID?
        edit("Add Room") { p in
            newID = p.addRectangularRoom(name: "Room \(p.allRooms.count + 1)", center: center, width: width, depth: depth)
        }
        if let newID { selection = .room(newID) }
        tool = .select
    }

    /// Adds a default-sized room next to the existing ones (used by the + button; no dragging needed).
    func addRoomBesideHouse() {
        let bounds = project.floors[0].worldBounds
        let center = bounds.map { Point2($0.max.x + 0.114 + 1.8, $0.min.y + 0.114 + 1.5) } ?? .zero
        addRoom(center: center, width: 3.6, depth: 3.0)
        planTransform = nil
    }

    func addFurniture(kind: String, atWorld world: Point2?) {
        guard let roomID = world.flatMap({ project.roomID(at: $0) }) ?? contextRoomID ?? project.allRooms.first?.id,
              let room = project.room(roomID) else {
            alert = AlertInfo(title: "No room to put it in", message: "Draw or import a room first, then add furniture.")
            return
        }
        let item = FurnitureCatalog.make(kind, at: world.map(room.toLocal) ?? room.floorPolygon.reduce(.zero, +) * (1 / Double(max(1, room.floorPolygon.count))))
        edit("Add \(item.name)") { $0.addFurniture(item, toRoom: roomID) }
        selection = .furniture(item.id)
        tool = .select
    }

    func addDevice(kind: DeviceKind, atWorld world: Point2?) {
        guard let roomID = world.flatMap({ project.roomID(at: $0) }) ?? contextRoomID ?? project.allRooms.first?.id,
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

    func addOpening(kind: OpeningKind, style: OpeningStyle? = nil, toWall wallID: UUID, offset: Double? = nil) {
        guard let wall = project.wall(wallID) else { return }
        let opening = Opening(kind: kind, style: style, offset: offset ?? wall.length / 2)
        edit("Add \(style?.label ?? kind.label)") { $0.addOpening(opening, toWall: wallID) }
        selection = .opening(opening.id)
        tool = .select
    }

    /// Creates a dashboard view. For 3D it copies the editor camera's current angle.
    func addView(scope: ViewScope, mode: ViewMode) {
        let base: String
        switch scope {
        case .wholeHouse: base = mode == .plan2D ? "Floor Plan" : "Whole House"
        case .room(let id): base = project.room(id)?.name ?? "Room"
        }
        var name = base, n = 2
        while project.views.contains(where: { slug($0.name) == slug(name) }) { name = "\(base) \(n)"; n += 1 }
        var view = SavedView(name: name, scope: scope, mode: mode)
        view.yawDegrees = camera3DYaw
        view.pitchDegrees = camera3DPitch
        if scope != .wholeHouse { view.imageWidth = 1280; view.imageHeight = 1100 }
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
        document.scans[stored] = data
        var report = ScanImportReport()
        edit("Import Scan") { report = $0.importScan(bundle, originalFileName: stored) }
        planTransform = nil; scope = .wholeHouse; resetCamera3D.toggle()
        var message = "Imported \(report.roomsImported) room(s), \(report.wallsImported) wall(s), \(report.openingsImported) door/window opening(s) and \(report.furnitureImported) furniture item(s)."
        if !report.notes.isEmpty { message += "\n\nWorth checking:\n• " + report.notes.joined(separator: "\n• ") }
        alert = AlertInfo(title: "Scan imported", message: message)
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

    // MARK: Export

    /// Renders and writes the Home Assistant export. `views` nil = every saved view.
    func exportDashboard(views: [SavedView]?) {
        let chosen = views ?? project.views
        guard !chosen.isEmpty else {
            alert = AlertInfo(title: "No dashboard views yet", message: "Switch to Dashboard and add a view of the whole house or of a room first.")
            return
        }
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
