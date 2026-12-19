// Scene3DView.swift
import AppKit
import MapperCore
import MapperRender
import SceneKit
import SwiftUI

struct Scene3DView: NSViewRepresentable {
    @ObservedObject var model: EditorModel
    @ObservedObject var document: HouseDocument

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> ExplorationView {
        let view = ExplorationView()
        view.antialiasingMode = .multisampling4X
        let c = context.coordinator
        view.driver = c
        c.view = view
        c.navigation.driver = c
        view.addGestureRecognizer(NSClickGestureRecognizer(target: c, action: #selector(Coordinator.clicked(_:))))
        let pan = NSPanGestureRecognizer(target: c, action: #selector(Coordinator.panned(_:)))
        view.addGestureRecognizer(pan)
        c.movePan = pan
        return view
    }

    func updateNSView(_ view: ExplorationView, context: Context) {
        context.coordinator.refresh()
    }

    static func dismantleNSView(_ view: ExplorationView, coordinator: Coordinator) {
        view.stop()
    }

    @MainActor
    final class Coordinator: NSObject {
        let model: EditorModel
        var navigation: Navigation3D { model.navigation3D }
        weak var view: ExplorationView?
        weak var movePan: NSPanGestureRecognizer?
        let camera = SCNNode()
        private var lastResetFlag = false
        private var lastScope: ViewScope?
        private var lastProject: HouseProject?
        private var lastTextures: [String: Data] = [:]
        private var lastSelection: Set<UUID> = []
        private var highlighted: [(SCNMaterialProperty, Any?)] = []
        private var pendingFocus: CameraPose?
        private var ceilings = false
        private let studio = StudioLighting()
        private var detailed = true

        func updateLighting() {
            if detailed != navigation.lighting.detailed {
                syncScene()
                updateVisibility()
            }
            guard let scene = view?.scene, let lens = camera.camera else { return }
            studio.apply(navigation.lighting, scene: scene, camera: lens)
        }
        private var stacked = false
        private var rooms: [(node: SCNNode, id: UUID, parent: UUID?)] = []
        private var walls: [(node: SCNNode, id: UUID, base: Bool, height: Double)] = []
        private var normals: [UUID: Point2] = [:]
        private var shared: [(UUID, UUID)] = []
        private var dragging: (type: String, id: UUID, grabOffset: Point2, height: Double)?

        init(model: EditorModel) {
            self.model = model
            camera.camera = SCNCamera()
            camera.camera?.zNear = 0.035
            camera.camera?.zFar = 2000
            camera.camera?.projectionDirection = .vertical
        }

        func refresh() {
            let firstRoom = lastProject?.rooms(in: model.scope).isEmpty == true && !model.project.rooms(in: model.scope).isEmpty
            let reset = firstRoom || lastScope != model.scope || lastResetFlag != model.resetCamera3D || lastProject?.id != model.project.id
            lastScope = model.scope
            lastResetFlag = model.resetCamera3D
            if reset {
                // Wait for SwiftUI to lay out the canvas before fitting its aspect ratio.
                DispatchQueue.main.async { [weak self] in
                    guard let self, navigation.driver === self else { return }
                    navigation.configure(project: model.project, scope: model.scope)
                    let destination = pendingFocus ?? framed(.orbit)
                    pendingFocus = nil
                    navigation.go(destination, record: false, animate: view?.scene != nil)
                }
            }
            if !model.movingItemIDs.isEmpty && !stacked && !reset {
                updateDragPositions(model.movingItemIDs)
            } else {
                syncScene()
            }
            updateSelection()
            movePan?.isEnabled = model.moveIn3D && !stacked && navigation.pose.mode != .walk
            updateVisibility()
        }

        private func syncScene() {
            guard let view else { return }
            let project = model.project
            let stack = navigation.pose.mode == .stack
            guard detailed != navigation.lighting.detailed || stack != stacked || ceilings != model.showCeilings || project != lastProject ||
                  model.document.textures != lastTextures ||
                  builtScope != model.scope else { return }
            builtScope = model.scope
            stacked = stack
            detailed = navigation.lighting.detailed
            ceilings = model.showCeilings
            lastSelection = []; highlighted = []
            lastTextures = model.document.textures
            lastProject = project
            normals = [:]; walls = []; rooms = []; shared = []
            let scopes = stack ? project.floors.indices.map { project.scope(forFloor: $0) } : [model.scope]
            var result: SCNScene?
            for scope in scopes {
                var options = SceneOptions()
                options.scope = scope
                options.showCeilings = ceilings
                options.showDeviceMarkers = true
                options.includeWallBases = true
                options.upwardFloorFaces = true
                let floorRooms = project.rooms(in: scope)
                let byID = Dictionary(uniqueKeysWithValues: floorRooms.map { ($0.id, $0) })
                var heights: [UUID: Double] = [:]
                for room in floorRooms {
                    for wall in room.walls {
                        heights[wall.id] = wall.height
                        if wall.isHidden { options.loweredWalls.insert(wall.id) }
                        else { normals[wall.id] = room.outwardNormal(of: wall).rotated(by: room.rotation) }
                    }
                }
                for pair in project.floor(for: scope)?.sharedWalls() ?? [] { shared.append((pair.a.wallID, pair.b.wallID)) }
                let scene = SceneBuilder.scene(project: project, textures: lastTextures, options: options)
                if result == nil { result = scene }
                let offset = stack ? elevation(project.floorIndex(for: scope)) : 0
                for node in scene.rootNode.childNodes {
                    guard let item = SceneBuilder.parse(nodeName: node.name) else { continue }
                    if scene !== result { node.removeFromParentNode(); result?.rootNode.addChildNode(node) }
                    node.position.y += CGFloat(offset)
                    if item.type == "device" {
                        let id = project.devices.first(where: { $0.id == item.id }).flatMap { project.deviceRoomID($0) }
                        if let id { rooms.append((node, id, byID[id]?.parentRoomID)) }
                        continue
                    }
                    rooms.append((node, item.id, byID[item.id]?.parentRoomID))
                    for child in node.childNodes {
                        guard let part = SceneBuilder.parse(nodeName: child.name), normals[part.id] != nil else { continue }
                        walls.append((child, part.id, part.type == "base", heights[part.id] ?? 2.44))
                    }
                }
            }
            camera.removeFromParentNode()
            if let result { studio.prepare(result, project: project, detailed: detailed) }
            result?.rootNode.addChildNode(camera)
            view.scene = result
            view.pointOfView = camera
            drawTape()
            updateLighting()
            updateSelection()
        }
        private var builtScope: ViewScope?

        // Selection is transient. Restore the original materials, including glowing lamps.
        private func updateSelection() {
            guard lastSelection != model.selectionIDs, let root = view?.scene?.rootNode else { return }
            for (property, value) in highlighted { property.contents = value }
            if !highlighted.isEmpty { studio.updateShades(navigation.lighting) }
            highlighted = []
            for id in lastSelection {
                root.childNode(withName: "device:\(id)", recursively: false)?.scale = SCNVector3(1,1,1)
            }
            lastSelection = model.selectionIDs
            guard !lastSelection.isEmpty else { return }
            var selected = lastSelection
            for id in lastSelection {
                if let location = model.project.openingLocation(id) {
                    let room = model.project.floors[location.path.floor].rooms[location.path.room]
                    for wall in room.walls where wall.openings.contains(where: { $0.id == id }) { selected.insert(wall.id) }
                }
            }
            let tint = NSColor.systemBlue
            var seen = Set<ObjectIdentifier>()
            root.enumerateChildNodes { node, _ in
                guard let part = SceneBuilder.parse(nodeName: node.name), selected.contains(part.id) else { return }
                if part.type == "room", let property = node.geometry?.firstMaterial?.emission {
                    self.highlighted.append((property, property.contents))
                    property.contents = NSColor(srgbRed: 0.015, green: 0.11, blue: 0.24, alpha: 1)
                } else if part.type == "device" {
                    node.scale = SCNVector3(1.3,1.3,1.3)
                    if let property = node.geometry?.firstMaterial?.diffuse {
                        self.highlighted.append((property, property.contents))
                        property.contents = tint
                    }
                } else if part.type == "wall" || part.type == "furniture" {
                    for material in node.geometry?.materials ?? [] where seen.insert(ObjectIdentifier(material)).inserted {
                        self.highlighted.append((material.emission, material.emission.contents))
                        material.emission.contents = NSColor(srgbRed: 0, green: 0.18, blue: 0.42, alpha: 1)
                    }
                }
            }
        }

        // A live drag only changes the item and its attached markers. Reconcile the
        // complete project once on mouse-up, when the undo step has been recorded.
        private func updateDragPositions(_ ids: Set<UUID>) {
            guard let root = view?.scene?.rootNode else { return }
            let project = model.project
            for id in ids {
                guard let item = project.furniture(id), let original = lastProject?.furniture(id),
                      let node = root.childNode(withName: "furniture:\(item.id)", recursively: true) else { continue }
                node.position = SCNVector3(item.position.x, item.elevation, item.position.y)
                node.eulerAngles.y = -item.rotation
                node.scale = SCNVector3(item.size.width / max(0.001, original.size.width), 1,
                                        item.size.depth / max(0.001, original.size.depth))
            }
            let elevation = project.floor(for: model.scope)?.elevation ?? 0
            for device in project.devices where ids.contains(device.id) || device.furnitureID.map(ids.contains) == true {
                if let p = project.worldPosition(of: device) {
                    root.childNode(withName: "device:\(device.id)", recursively: false)?.position = SCNVector3(p.x, p.y - elevation, p.z)
                }
            }
        }

        private func elevation(_ index: Int) -> Double {
            model.project.floors.prefix(index).reduce(0) { total, floor in
                total + (floor.rooms.flatMap(\.walls).map(\.height).max() ?? 2.44) + 2
            }
        }

        func updateVisibility() {
            let pose = navigation.pose
            let style: Navigation3D.WallStyle = pose.mode == .walk || !model.cutaway ? .full : navigation.wallStyle
            var lowered = Set<UUID>()
            if style == .smart && pose.pitch < 80 {
                let toward = Point2(sin(pose.radians), cos(pose.radians))
                for (id, normal) in normals where normal.dot(toward) > 0.2 { lowered.insert(id) }
                for (a,b) in shared where lowered.contains(a) || lowered.contains(b) {
                    lowered.insert(a); lowered.insert(b)
                }
            }
            SCNTransaction.begin()
            SCNTransaction.animationDuration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.18
            for (node, id, base, height) in walls {
                let cut = lowered.contains(id) || (style == .low && height > navigation.cutHeight)
                let alpha: CGFloat = base ? (cut ? 1 : 0) : (cut ? 0 : style == .glass ? 0.18 : 1)
                if node.opacity != alpha { node.opacity = alpha }
                if base {
                    let scale = style == .low ? navigation.cutHeight / loweredWallHeight : 1
                    if node.scale.y != scale { node.scale.y = scale }
                }
            }
            let focus = pose.focus.flatMap { model.project.room($0)?.id }
            for (node,id,parent) in rooms {
                let alpha: CGFloat = focus == nil || focus == id || focus == parent ? 1 : 0.1
                if node.opacity != alpha { node.opacity = alpha }
            }
            SCNTransaction.commit()
        }

        /// Keep automatic framing through divider drags, leaving manual zoom and pan alone.
        func resize(from oldSize: CGSize) {
            let pose = navigation.pose
            guard oldSize.width > 1, oldSize.height > 1, pose.mode != .walk,
                  pose == framed(pose.mode, room: pose.focus, viewport: oldSize) else { return }
            let next = framed(pose.mode, room: pose.focus)
            if next != pose { navigation.go(next, record: false, animate: false) }
        }

        func framed(_ mode: ExplorationMode, room: UUID? = nil, viewport: CGSize? = nil) -> CameraPose {
            let project = model.project
            var pose = CameraPose()
            pose.mode = mode
            pose.focus = room
            let scope = room.map(ViewScope.room) ?? model.scope
            let scopes = mode == .stack ? project.floors.indices.map { project.scope(forFloor: $0) } : [scope]
            let boxes = scopes.compactMap { project.bounds(of: $0) }
            guard let first = boxes.first else { return pose }
            let bounds = boxes.reduce(first.bounds) { $0.union($1.bounds) }
            let height = (boxes.map(\.height).max() ?? 2.44) + (mode == .stack ? elevation(max(0, scopes.count-1)) : 0)
            pose.center = .init(bounds.center.x, height / 2, bounds.center.y)
            if mode == .walk {
                let candidates = project.rooms(in: scope)
                let start = candidates.first { $0.id == model.contextRoomID } ?? candidates.first
                if let start, let b = start.worldBounds {
                    var point = b.center
                    let polygon = start.floorPolygon.map(start.toWorld)
                    if !polygonContains(polygon, point) {
                        // Concave rooms can have their bounding-box centre outside the floor.
                        let inside = (1..<10).flatMap { i in (1..<10).map { j in
                            Point2(b.min.x + b.width * Double(i)/10, b.min.y + b.height * Double(j)/10)
                        }}.filter { polygonContains(polygon, $0) }
                        point = inside.min { $0.distance(to: b.center) < $1.distance(to: b.center) } ?? point
                    }
                    pose.center = .init(point.x, 1.6, point.y)
                }
                pose.distance = 0; pose.pitch = 5; pose.yaw = navigation.pose.yaw
                return pose
            }
            if mode == .iso { pose.pitch = 35.26438968; pose.yaw = 45 }
            if mode == .stack { pose.pitch = 24 }
            let size = viewport ?? view?.bounds.size ?? CGSize(width: 800, height: 600)
            let aspect = max(0.1, size.width / max(size.height, 1))
            // Fit the projected corners including their depth. A sphere leaves too much
            // empty space in a narrow split pane, especially on a long thin floor.
            let angle = pose.pitch * .pi / 180
            let vertical = SIMD3<Double>(0,1,0)
            let back = pose.back * cos(angle) + vertical * sin(angle)
            let up = simd_cross(back, pose.right)
            pose.distance = 0.5
            for x in [-1.0,1.0] {
                for y in [-1.0,1.0] {
                    for z in [-1.0,1.0] {
                        let corner = SIMD3(x * (bounds.width / 2 + 0.16), y * height / 2, z * (bounds.height / 2 + 0.16))
                        let span = max(abs(simd_dot(corner, pose.right)) / aspect, abs(simd_dot(corner, up)))
                        let depth = mode == .iso ? 0 : simd_dot(corner, back)
                        pose.distance = max(pose.distance, 4.65 * span + depth)
                    }
                }
            }
            return pose
        }

        func choose(_ mode: ExplorationMode) {
            navigation.go(framed(mode))
        }

        func apply(previous: CameraPose, animate: Bool) {
            let pose = navigation.pose
            if model.explorationMode != pose.mode {
                model.explorationMode = pose.mode
                if pose.mode == .walk || pose.mode == .stack { model.moveIn3D = false }
            }
            if view?.scene == nil || stacked != (pose.mode == .stack) { syncScene() }
            movePan?.isEnabled = model.moveIn3D && !stacked && pose.mode != .walk
            if pose.mode == .walk && previous.mode != .walk { view?.window?.makeFirstResponder(view) }
            if pose.mode != .walk {
                model.camera3DYaw = pose.yaw
                model.camera3DPitch = min(89, pose.pitch)
            }
            SCNTransaction.begin()
            SCNTransaction.animationDuration = animate && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.38 : 0
            camera.camera?.usesOrthographicProjection = pose.mode == .iso
            camera.camera?.orthographicScale = max(0.1, pose.distance * 0.25)
            camera.camera?.fieldOfView = pose.mode == .walk ? 68 : 28
            camera.position = SCNVector3(pose.eye.x, pose.eye.y, pose.eye.z)
            camera.eulerAngles = SCNVector3(-pose.pitch * .pi / 180, pose.radians, 0)
            SCNTransaction.commit()
            if previous.yaw != pose.yaw || previous.pitch != pose.pitch || previous.focus != pose.focus || previous.mode != pose.mode {
                updateVisibility()
            }
        }

        func anchor(at point: CGPoint) -> SIMD3<Double>? {
            if let hit = visibleHits(point).first {
                let p = hit.worldCoordinates
                return .init(p.x, p.y, p.z)
            }
            let y = navigation.pose.center.y
            guard let p = floorPoint(at: point, height: y) else { return nil }
            return .init(p.x, y, p.y)
        }

        private func visibleHits(_ point: CGPoint) -> [SCNHitTestResult] {
            (view?.hitTest(point, options: [.searchMode: SCNHitTestSearchMode.all.rawValue]) ?? []).filter { hit in
                if hit.node.name == "tape" { return false }
                if !navigation.lighting.markers && hit.node.name?.hasPrefix("device:") == true { return false }
                var node: SCNNode? = hit.node
                while let current = node {
                    if current.opacity < 0.3 { return false }
                    node = current.parent
                }
                return true
            }
        }

        func focus(at point: CGPoint) {
            guard !navigation.measuring, !model.moveIn3D, let hit = visibleHits(point).first else { return }
            if let item = SceneBuilder.parse(nodeName: hit.node.name), item.type == "furniture",
               let loc = model.project.furnitureLocation(item.id) {
                let room = model.project.floors[loc.path.floor].rooms[loc.path.room]
                let piece = room.furniture[loc.index], p = room.toWorld(piece.position)
                var next = framed(.orbit, room: room.id)
                next.center = .init(p.x, piece.elevation + piece.size.height/2, p.y)
                next.distance = max(2, max(piece.size.width, piece.size.depth, piece.size.height) * 3.5)
                visit(next, room: room.id)
                return
            }
            var node: SCNNode? = hit.node
            while let current = node {
                if let item = SceneBuilder.parse(nodeName: current.name), item.type == "room" {
                    focusRoom(item.id)
                    return
                }
                node = current.parent
            }
        }

        func focusRoom(_ id: UUID) {
            model.select(.room(id))
            visit(framed(.orbit, room: id), room: id)
        }

        private func visit(_ pose: CameraPose, room id: UUID) {
            guard let path = model.project.roomPath(id), let room = model.project.room(id) else { return }
            if path.floor != model.floorIndex || !model.project.scopeShows(model.scope, room) {
                pendingFocus = pose
                model.scope = model.project.scope(forFloor: path.floor)
                model.planTransform = nil
            } else {
                navigation.go(pose)
            }
        }

        func drawTape() {
            guard let root = view?.scene?.rootNode else { return }
            for child in root.childNodes where child.name == "tape" { child.removeFromParentNode() }
            func add(_ geometry: SCNGeometry, at p: SIMD3<Double>) -> SCNNode {
                let paint = SCNMaterial()
                paint.lightingModel = .constant
                paint.diffuse.contents = NSColor.systemOrange
                paint.readsFromDepthBuffer = false
                geometry.materials = [paint]
                let node = SCNNode(geometry: geometry)
                node.position = SCNVector3(p.x,p.y,p.z)
                node.name = "tape"
                node.castsShadow = false
                node.renderingOrder = 100
                root.addChildNode(node)
                return node
            }
            for point in navigation.points { _ = add(SCNSphere(radius: 0.045), at: point) }
            if let length = navigation.distance3D, length > 0.0001 {
                let a = navigation.points[0], b = navigation.points[1]
                let line = add(SCNCylinder(radius: 0.014, height: length), at: (a+b)/2)
                line.simdOrientation = simd_quatf(from: [0,1,0], to: SIMD3<Float>((b-a)/length))
            }
        }

        @objc func clicked(_ gesture: NSClickGestureRecognizer) {
            guard let view else { return }
            let hits = visibleHits(gesture.location(in: view))
            if navigation.measuring {
                if let p = hits.first?.worldCoordinates { navigation.measure(.init(p.x,p.y,p.z)) }
                return
            }
            // Prefer small things over the surfaces behind them: device, furniture, wall, then the room's floor.
            let parsed = hits.compactMap { SceneBuilder.parse(nodeName: $0.node.name) }
            let rank = ["device": 0, "furniture": 1, "wall": 2, "room": 3]
            guard let first = parsed.first else { model.select(nil); return }
            let best = parsed.prefix(3).min { (rank[$0.type] ?? 9) < (rank[$1.type] ?? 9) } ?? first
            let pick = (rank[best.type] ?? 9) < (rank[first.type] ?? 9) && best.type == "device" ? best : first
            switch pick.type {
            case "device": model.select(.device(pick.id))
            case "furniture": model.select(.furniture(pick.id))
            case "wall": model.select(.wall(pick.id))
            case "room": model.select(.room(pick.id))
            default: model.select(nil)
            }
        }

        /// Where the mouse ray meets a horizontal plane at the given height (house coordinates).
        private func floorPoint(at location: CGPoint, height: Double) -> Point2? {
            guard let view else { return nil }
            let near = view.unprojectPoint(SCNVector3(location.x, location.y, 0))
            let far = view.unprojectPoint(SCNVector3(location.x, location.y, 1))
            let dy = Double(far.y - near.y)
            guard abs(dy) > 1e-9 else { return nil }
            let t = (height - Double(near.y)) / dy
            guard t > 0 else { return nil }
            return Point2(Double(near.x) + Double(far.x - near.x) * t, Double(near.z) + Double(far.z - near.z) * t)
        }

        @objc func panned(_ gesture: NSPanGestureRecognizer) {
            guard let view else { return }
            let location = gesture.location(in: view)
            switch gesture.state {
            case .began:
                let hits = visibleHits(location).compactMap { SceneBuilder.parse(nodeName: $0.node.name) }
                guard let hit = hits.first(where: { $0.type == "furniture" || $0.type == "device" }),
                      let world = floorPoint(at: location, height: 0) else { return }
                if hit.type == "furniture", let loc = model.project.furnitureLocation(hit.id) {
                    let room = model.project.floors[loc.path.floor].rooms[loc.path.room]
                    dragging = (hit.type, hit.id, room.toLocal(world) - room.furniture[loc.index].position, 0)
                    model.select(.furniture(hit.id))
                } else if hit.type == "device" {
                    // Slide a device along a plane at its own height, so it stays under the cursor (think: a ceiling light).
                    let height = model.project.devices.first { $0.id == hit.id }.flatMap { model.project.worldPosition(of: $0) }?.y ?? 0
                    dragging = (hit.type, hit.id, .zero, height - (model.project.floor(for: model.scope)?.elevation ?? 0))
                    model.select(.device(hit.id))
                }
                model.beginDrag(moving: [hit.id])
            case .changed:
                guard let dragging, let world = floorPoint(at: location, height: dragging.height) else { return }
                model.drag { p in
                    if dragging.type == "furniture", let loc = p.furnitureLocation(dragging.id) {
                        let room = p.floors[loc.path.floor].rooms[loc.path.room]
                        p.updateFurniture(dragging.id) { $0.position = room.toLocal(world) - dragging.grabOffset }
                    } else if let i = p.devices.firstIndex(where: { $0.id == dragging.id }),
                              let roomID = p.roomID(at: world, onFloor: self.model.floorIndex) ?? p.devices[i].roomID, let room = p.room(roomID) {
                        p.devices[i].furnitureID = nil
                        p.devices[i].roomID = roomID
                        p.devices[i].position = room.toLocal(world)
                    }
                }
            case .ended, .cancelled:
                if let dragging { model.endDrag(dragging.type == "furniture" ? "Move Furniture" : "Move Device") }
                dragging = nil
            default: break
            }
        }
    }
}
