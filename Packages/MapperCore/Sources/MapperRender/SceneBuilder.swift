// SceneBuilder.swift
// Builds the 3D dollhouse from the house model using SceneKit (Apple's 3D scene framework).
// The Mac editor's 3D view and the exported 3D dashboard images both use this, so what you
// edit is what gets exported.
//
// 3D axes: X = plan x, Z = plan y, Y = up. Each room is a "node" (a positioned container)
// placed at the room's origin and turned by the room's rotation; walls, floor and furniture
// are children of it and use the room's local coordinates directly.
//
// Every selectable node is named "<type>:<uuid>" (e.g. "furniture:1B2C…") so a mouse click
// in the 3D view can be traced back to the model item.

import CoreGraphics
import Foundation
import MapperCore
import SceneKit

public struct SceneOptions {
    public var scope: ViewScope = .wholeHouse
    /// Walls drawn as low stubs so you can see inside.
    public var loweredWalls: Set<UUID> = []
    /// The interactive editor switches between full walls and these simple base strips.
    public var includeWallBases = false
    /// Light the upper face of a floor in the interactive physically based renderer.
    public var upwardFloorFaces = false
    public var showCeilings = false
    /// Little amber balls where devices are (editor only — never in exported images).
    public var showDeviceMarkers = false
    public var selection: Set<UUID> = []
    public init() {}
}

public enum SceneBuilder {
    static let wallTop = RGBA(0.93, 0.92, 0.9)

    /// Splits a node name like "wall:UUID" into its type and id.
    public static func parse(nodeName: String?) -> (type: String, id: UUID)? {
        guard let parts = nodeName?.split(separator: ":"), parts.count == 2, let id = UUID(uuidString: String(parts[1])) else { return nil }
        return (String(parts[0]), id)
    }

    public static func scene(project: HouseProject, textures: [String: Data], options: SceneOptions) -> SCNScene {
        let scene = SCNScene()
        scene.background.contents = CGColor(srgbRed: 0.93, green: 0.94, blue: 0.95, alpha: 1)
        addLights(to: scene)
        guard let floor = project.floor(for: options.scope) else { return scene }

        var sharedGap: [UUID: Double] = [:]
        let shared = floor.sharedWalls()
        for pair in shared { sharedGap[pair.a.wallID] = pair.gap; sharedGap[pair.b.wallID] = pair.gap }

        let floorIndex = project.floorIndex(for: options.scope)
        let stairsFromBelow = floorIndex > 0 ? project.stairOpenings(fromFloor: floorIndex - 1) : []
        let stairsGoingUp = floorIndex + 1 < project.floors.count ? project.stairOpenings(fromFloor: floorIndex) : []

        for room in floor.rooms {
            guard project.scopeShows(options.scope, room) else { continue }      // (a room view shows its closets too)
            let roomNode = SCNNode()
            roomNode.name = "room:\(room.id.uuidString)"
            // Each floor is drawn on its own, standing on the ground, so its height in the house is not used.
            roomNode.position = SCNVector3(room.origin.x, 0, room.origin.y)
            roomNode.eulerAngles.y = SCNFloat(-room.rotation)      // plan angles turn the opposite way to SceneKit's Y rotation
            scene.rootNode.addChildNode(roomNode)

            // Stairs coming up from the floor below need an opening in this floor; stairs going up need one in the ceiling.
            // A closet built inside this room has its own floor and ceiling, so this room's leave that patch out.
            let closetPatches = project.insideClosetOutlines(of: room)
            if let floorNode = floorNode(room: room, project: project, textures: textures, y: 0, isCeiling: false, upward: options.upwardFloorFaces,
                                         holes: stairsFromBelow.map { $0.map(room.toLocal) } + closetPatches) {
                roomNode.addChildNode(floorNode)
            }
            if options.showCeilings, let ceiling = floorNode(room: room, project: project, textures: textures,
                                                             y: room.walls.map(\.height).max() ?? 2.44, isCeiling: true,
                                                             holes: stairsGoingUp.map { $0.map(room.toLocal) } + closetPatches) {
                roomNode.addChildNode(ceiling)
            }
            // A curved wall is built as a row of short straight pieces ("facets"); `faceted` is the room made of those.
            let faceted = room.faceted
            for original in room.walls where !original.isOpenEdge {      // (no wall is built on an open edge)
                let wall = project.wallForRendering(original, scope: options.scope, pairs: shared)
                for facet in wall.facets() {
                    if options.includeWallBases && !options.loweredWalls.contains(wall.id) {
                        let base = wallNode(room: faceted, wall: facet, sharedGap: sharedGap[wall.id],
                                            lowered: true, selected: options.selection.contains(wall.id))
                        base.name = "base:\(wall.id)"
                        base.opacity = 0
                        roomNode.addChildNode(base)
                    }
                    roomNode.addChildNode(wallNode(room: faceted, wall: facet, sharedGap: sharedGap[wall.id],
                                                   lowered: options.loweredWalls.contains(wall.id),
                                                   selected: options.selection.contains(wall.id) || wall.openings.contains { options.selection.contains($0.id) }))
                }
            }
            for item in room.furniture {
                roomNode.addChildNode(furnitureNode(item, model: project.furnitureModel(item.assetRef), selected: options.selection.contains(item.id)))
            }
        }

        if options.showDeviceMarkers {
            for device in project.devices {
                guard let p = project.worldPosition(of: device) else { continue }
                if let id = project.deviceRoomID(device), project.roomPath(id)?.floor != floorIndex { continue }
                if options.scope.isRoom, !(project.deviceRoomID(device).flatMap { project.room($0) }.map { project.scopeShows(options.scope, $0) } ?? false) { continue }
                let ball = SCNSphere(radius: options.selection.contains(device.id) ? 0.13 : 0.1)
                let m = SCNMaterial()
                m.lightingModel = .constant              // constant = ignores lights, always this exact colour
                m.diffuse.contents = options.selection.contains(device.id)
                    ? CGColor(srgbRed: 0.05, green: 0.48, blue: 1, alpha: 1) : CGColor(srgbRed: 1, green: 0.76, blue: 0.03, alpha: 1)
                ball.materials = [m]
                let node = SCNNode(geometry: ball)
                node.name = "device:\(device.id.uuidString)"
                // This scene is floor-local, while the device position includes its floor elevation.
                node.position = SCNVector3(p.x, p.y - floor.elevation, p.z)
                node.castsShadow = false
                scene.rootNode.addChildNode(node)
            }
        }
        return scene
    }

    /// A camera node that looks exactly the way a `ViewProjection` says, so rendered pixels match the maths.
    public static func cameraNode(for proj: ViewProjection) -> SCNNode {
        let camera = SCNCamera()
        camera.fieldOfView = CGFloat(proj.fovYDegrees)
        camera.projectionDirection = .vertical
        camera.zNear = 0.1
        camera.zFar = 500
        let node = SCNNode()
        node.camera = camera
        // A node's transform matrix is its three axes plus its position. A camera looks down its own −Z axis.
        let r = proj.right, u = proj.up, f = proj.forward, p = proj.cameraPosition
        node.simdTransform = simd_float4x4(
            SIMD4(Float(r.x), Float(r.y), Float(r.z), 0),
            SIMD4(Float(u.x), Float(u.y), Float(u.z), 0),
            SIMD4(Float(-f.x), Float(-f.y), Float(-f.z), 0),
            SIMD4(Float(p.x), Float(p.y), Float(p.z), 1))
        return node
    }

    // MARK: Lights

    private static func addLights(to scene: SCNScene) {
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 620
        scene.rootNode.addChildNode(ambient)

        let sun = SCNNode()
        sun.light = SCNLight()
        sun.light?.type = .directional
        sun.light?.intensity = 620
        sun.light?.castsShadow = true
        sun.light?.shadowColor = CGColor(gray: 0, alpha: 0.28)
        sun.light?.shadowRadius = 5
        sun.light?.shadowSampleCount = 16
        sun.light?.shadowMapSize = CGSize(width: 4096, height: 4096)
        sun.light?.shadowMode = .deferred
        sun.eulerAngles = SCNVector3(-1.05, 0.6, 0)        // high in the sky, coming from one side
        scene.rootNode.addChildNode(sun)
    }

    // MARK: Materials

    static func material(_ color: RGBA, shiny: Bool = false, emission: Double = 0) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = shiny ? .blinn : .lambert       // lambert = matte; blinn adds a soft highlight
        m.diffuse.contents = color.cgColor
        if shiny { m.specular.contents = CGColor(gray: 0.35, alpha: 1) }
        if emission > 0 { m.emission.contents = color.adjusted(-1 + emission).cgColor }
        return m
    }

    private static func tint(_ m: SCNMaterial) {
        m.emission.contents = CGColor(srgbRed: 0.0, green: 0.18, blue: 0.42, alpha: 1)    // blue glow = selected
    }

    // MARK: Floor and ceiling

    /// The floor (or ceiling) of one room as a flat mesh. `holes` are outlines, in the room's own
    /// coordinates, to leave open: where a staircase passes through.
    private static func floorNode(room: Room, project: HouseProject, textures: [String: Data], y: Double, isCeiling: Bool,
                                  upward: Bool = false, holes: [[Point2]] = []) -> SCNNode? {
        // The corner points of the triangles that make up the floor, three per triangle.
        let poly = triangles(of: room.floorPolygon, cuttingOut: holes)
        guard !poly.isEmpty else { return nil }
        let vertices = poly.map { SCNVector3($0.x, y, $0.y) }
        let normals = poly.map { _ in SCNVector3(0, isCeiling ? -1 : 1, 0) }
        // Texture coordinates say which part of the floor picture goes where: one repeat every `scale` metres,
        // turned by the pattern direction.
        let angle = room.flooring.rotationDegrees * .pi / 180
        let size = max(0.05, room.flooring.scale)
        let uvs = poly.map { p -> CGPoint in
            let q = p.rotated(by: -angle)
            return CGPoint(x: q.x / size, y: q.y / size)
        }
        // The plan's positive winding faces down in XZ. SceneKit flips normals on the
        // back of a double-sided material, so the lit floor must face up.
        var indices = poly.indices.map { Int32($0) }
        if upward {
            for i in stride(from: 0, to: indices.count, by: 3) { indices.swapAt(i+1, i+2) }
        }
        let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: vertices), SCNGeometrySource(normals: normals),
                                             SCNGeometrySource(textureCoordinates: uvs)],
                                   elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
        let m = SCNMaterial()
        m.lightingModel = .lambert
        m.isDoubleSided = true
        if isCeiling {
            m.diffuse.contents = CGColor(gray: 0.97, alpha: 1)
        } else if let image = TextureFactory.floorImage(for: room.flooring, project: project, textures: textures) {
            m.diffuse.contents = image
            m.diffuse.wrapS = .repeat
            m.diffuse.wrapT = .repeat
            m.diffuse.mipFilter = .linear
        } else {
            m.diffuse.contents = room.flooring.color.cgColor
        }
        geometry.materials = [m]
        let node = SCNNode(geometry: geometry)
        node.name = "room:\(room.id.uuidString)"
        node.castsShadow = false
        return node
    }

    // MARK: Walls

    /// One wall = several boxes: solid stretches between openings, plus the bits below and above each opening.
    /// The thickness is split into an inner slab (interior paint) and an outer slab (exterior paint).
    private static func wallNode(room: Room, wall: Wall, sharedGap: Double?, lowered: Bool, selected: Bool) -> SCNNode {
        let node = SCNNode()
        node.name = "wall:\(wall.id.uuidString)"
        let dir = wall.direction, out = room.outwardNormal(of: wall)
        let ext = room.cornerExtensions(of: wall)
        let height = lowered ? loweredWallHeight : wall.height
        // A shared wall is built by both rooms, each making only its own inner half.
        let innerThickness = sharedGap.map { max(0.02, $0 / 2) } ?? wall.thickness / 2
        let outerThickness = sharedGap == nil ? wall.thickness / 2 : 0

        /// Adds a box covering [from, to] along the wall and [y0, y1] in height, in the given thickness slab.
        func slab(_ from: Double, _ to: Double, _ y0: Double, _ y1: Double, depthStart: Double, depth: Double, color: RGBA) {
            guard to - from > 0.001, y1 - y0 > 0.001, depth > 0.001 else { return }
            let box = SCNBox(width: to - from, height: y1 - y0, length: depth, chamferRadius: 0)
            let side = material(color), top = material(wallTop)
            if selected { tint(side); tint(top) }
            box.materials = [side, side, side, side, top, side]     // SCNBox face order: front, right, back, left, top, bottom
            let piece = SCNNode(geometry: box)
            let c = wall.start + dir * ((from + to) / 2) + out * (depthStart + depth / 2)
            piece.position = SCNVector3(c.x, (y0 + y1) / 2, c.y)
            piece.eulerAngles.y = SCNFloat(-atan2(dir.y, dir.x))
            piece.name = node.name
            node.addChildNode(piece)
        }

        /// Turns a spot given the way walls think of it (`x` metres along the wall, `y` metres up,
        /// `z` metres out through its thickness) into a position in the room's 3D space.
        func position(_ x: Double, _ y: Double, _ z: Double) -> SCNVector3 {
            let p = wall.start + dir * x + out * z
            return SCNVector3(p.x, y, p.y)
        }

        /// The bottom and top of an opening's hole at a distance `x` along the wall (see `Opening.holeEdges`).
        func holeEdges(of o: Opening) -> (Double) -> (bottom: Double, top: Double) {
            { x in
                let edges = o.holeEdges(at: min(1, max(0, (x - (o.offset - o.width / 2)) / o.width)))
                return (edges.bottom, min(height, edges.top))
            }
        }

        /// Adds a piece of wall, frame or glass whose bottom and top edges are curves: it covers
        /// [from, to] along the wall and, at each spot x, runs from low(x) up to high(x).
        /// Curves are drawn as 28 short straight steps, which is plenty to look smooth.
        func curved(_ from: Double, _ to: Double, low: (Double) -> Double, high: (Double) -> Double,
                    depthStart: Double, depth: Double, color: RGBA, glass: Bool = false) {
            guard to - from > 0.001, depth > 0.001 else { return }
            var mesh = Mesh()
            let steps = 28, z0 = depthStart, z1 = depthStart + depth
            for i in 0..<steps {
                let x0 = from + (to - from) * Double(i) / Double(steps), x1 = from + (to - from) * Double(i + 1) / Double(steps)
                let l0 = low(x0), h0 = max(l0, high(x0)), l1 = low(x1), h1 = max(l1, high(x1))
                guard h0 - l0 > 0.0005 || h1 - l1 > 0.0005 else { continue }      // nothing here (the curve touches)
                mesh.quad(position(x0, l0, z0), position(x1, l1, z0), position(x1, h1, z0), position(x0, h0, z0))     // room-side face
                mesh.quad(position(x0, l0, z1), position(x1, l1, z1), position(x1, h1, z1), position(x0, h0, z1))     // outside face
                mesh.quad(position(x0, l0, z0), position(x1, l1, z0), position(x1, l1, z1), position(x0, l0, z1))     // underside
                mesh.quad(position(x0, h0, z0), position(x1, h1, z0), position(x1, h1, z1), position(x0, h0, z1))     // top
                if i == 0 { mesh.quad(position(x0, l0, z0), position(x0, h0, z0), position(x0, h0, z1), position(x0, l0, z1)) }
                if i == steps - 1 { mesh.quad(position(x1, l1, z0), position(x1, h1, z0), position(x1, h1, z1), position(x1, l1, z1)) }
            }
            guard let piece = mesh.node(color: color, glass: glass, selected: selected) else { return }
            piece.name = node.name
            node.addChildNode(piece)
        }

        /// Adds an upright box between two spots on the plan (each given as x along the wall and z out through it):
        /// a pane or post of a bay window, which is not parallel to the wall.
        func uprightBox(from p: Point2, to q: Point2, _ y0: Double, _ y1: Double, thickness: Double, color: RGBA, glass: Bool = false) {
            let a = wall.start + dir * p.x + out * p.y, b = wall.start + dir * q.x + out * q.y
            let length = a.distance(to: b)
            guard length > 0.001, y1 - y0 > 0.001 else { return }
            let box = SCNBox(width: length, height: y1 - y0, length: thickness, chamferRadius: 0)
            let paint = material(color)
            if glass { paint.transparency = 0.45 }
            if selected { tint(paint) }
            box.materials = [paint]
            let piece = SCNNode(geometry: box)
            piece.position = SCNVector3((a.x + b.x) / 2, (y0 + y1) / 2, (a.y + b.y) / 2)
            piece.eulerAngles.y = SCNFloat(-atan2(b.y - a.y, b.x - a.x))
            piece.castsShadow = !glass
            piece.name = node.name
            node.addChildNode(piece)
        }

        /// Adds a flat slab (a bay window's seat or roof) whose outline on the plan is the given corners.
        func flatSlab(_ corners: [Point2], _ y0: Double, _ y1: Double, color: RGBA) {
            guard corners.count >= 3 else { return }
            var mesh = Mesh()
            // A "fan": triangles from the first corner to each pair of neighbours. Fine for outlines with no dents.
            for i in 1..<(corners.count - 1) {
                for y in [y0, y1] {
                    mesh.triangle(position(corners[0].x, y, corners[0].y), position(corners[i].x, y, corners[i].y), position(corners[i + 1].x, y, corners[i + 1].y))
                }
            }
            for i in corners.indices {      // the edge all the way round
                let p = corners[i], q = corners[(i + 1) % corners.count]
                mesh.quad(position(p.x, y0, p.y), position(q.x, y0, q.y), position(q.x, y1, q.y), position(p.x, y1, p.y))
            }
            guard let piece = mesh.node(color: color, glass: false, selected: selected) else { return }
            piece.name = node.name
            node.addChildNode(piece)
        }

        /// Adds the solid parts of one thickness slab, leaving holes for the openings.
        /// A niche is a hole in the room-side slab only, so the `outer` slab stays solid behind it.
        func layer(depthStart: Double, depth: Double, color: RGBA, extStart: Double, extEnd: Double, outer: Bool = false) {
            var cursor = -extStart
            if !lowered {
                for o in wall.openings.sorted(by: { $0.offset < $1.offset }) where !(outer && o.isNiche) {
                    let a = max(cursor, o.offset - o.width / 2), b = min(wall.length + extEnd, o.offset + o.width / 2)
                    guard b > a else { continue }
                    slab(cursor, a, 0, height, depthStart: depthStart, depth: depth, color: color)
                    slab(a, b, 0, min(o.sill, height), depthStart: depthStart, depth: depth, color: color)             // below (windows)
                    slab(a, b, min(height, o.sill + o.height), height, depthStart: depthStart, depth: depth, color: color)   // above
                    if o.isShaped {
                        // An arched or round hole: the boxes above left a rectangular gap, so fill in the
                        // corners between the rectangle and the curve (below the curve too, for a round window).
                        let edges = holeEdges(of: o)
                        curved(a, b, low: { _ in o.sill }, high: { edges($0).bottom }, depthStart: depthStart, depth: depth, color: color)
                        curved(a, b, low: { edges($0).top }, high: { _ in min(height, o.sill + o.height) }, depthStart: depthStart, depth: depth, color: color)
                    }
                    cursor = b
                }
            }
            slab(cursor, wall.length + extEnd, 0, height, depthStart: depthStart, depth: depth, color: color)
        }

        if wall.railing == true && !lowered && wall.openings.isEmpty {
            let posts = max(1, Int(ceil(min(500, wall.length / 0.18))))
            let depth = min(0.06, innerThickness + outerThickness)
            let inset = (innerThickness + outerThickness - depth) / 2
            for i in 0...posts {
                let x = Double(i) * wall.length / Double(posts)
                slab(x-0.015, x+0.015, 0, height-0.05, depthStart: inset, depth: depth, color: wall.interiorColor)
            }
            slab(0, wall.length, height-0.05, height, depthStart: 0, depth: innerThickness + outerThickness, color: wall.exteriorColor)
            return node
        }

        // At outside corners the slabs run on a little to fill the corner (see Room.cornerExtensions).
        layer(depthStart: 0, depth: innerThickness, color: wall.interiorColor, extStart: ext.start / 2, extEnd: ext.end / 2)
        layer(depthStart: innerThickness, depth: outerThickness, color: wall.exteriorColor,
              extStart: max(0, ext.start - 0.001), extEnd: max(0, ext.end - 0.001), outer: true)

        if !lowered {
            // Doors and windows sit in the middle of the wall. For a shared wall that middle is the far
            // edge of this room's half, and only one room of the pair builds the door (see `drawsItsDoorOrWindow`).
            let centre = sharedGap == nil ? (innerThickness + outerThickness) / 2 : innerThickness
            let leaf = RGBA(0.86, 0.8, 0.7), frame = RGBA(0.95, 0.95, 0.94), dark = RGBA(0.2, 0.21, 0.23)
            let glassColor = RGBA(0.62, 0.8, 0.92, 0.45)

            for o in wall.openings where o.drawsItsDoorOrWindow {
                let left = o.offset - o.width / 2, right = o.offset + o.width / 2
                let bottom = o.sill, top = min(height, o.sill + o.height)
                guard top - bottom > 0.05 else { continue }
                let edges = holeEdges(of: o), shaped = o.isShaped

                /// A flat panel in the opening: `from`/`to` along the wall, `y0`/`y1` in height,
                /// `shift` moves it toward the outside (+) or the room (−) from the middle of the wall.
                /// In an arched or round opening the panel is trimmed to the shape of the hole.
                func panel(_ from: Double, _ to: Double, _ y0: Double, _ y1: Double, _ color: RGBA,
                           depth: Double = 0.04, shift: Double = 0, glass: Bool = false) {
                    let start = centre + shift - depth / 2
                    if shaped {
                        curved(from, to, low: { max(y0, edges($0).bottom) }, high: { min(y1, edges($0).top) },
                               depthStart: start, depth: depth, color: color, glass: glass)
                        return
                    }
                    let before = node.childNodes.count
                    slab(from, to, y0, y1, depthStart: start, depth: depth, color: color)
                    guard glass, node.childNodes.count > before, let pane = node.childNodes.last else { return }
                    pane.geometry?.materials.forEach { $0.transparency = 0.45 }
                    pane.castsShadow = false
                }

                /// Thin bars across a pane of glass, in the chosen pattern.
                func grilleBars(_ from: Double, _ to: Double, _ y0: Double, _ y1: Double, shift: Double) {
                    let pattern = o.grille ?? .none
                    guard pattern != .none, to - from > 0.2, y1 - y0 > 0.2 else { return }
                    let bar = 0.016
                    var uprights: [Double] = [], levels: [Double] = []
                    switch pattern {
                    case .none: break
                    case .grid:        // panes about a foot wide and a little taller
                        let columns = max(2, Int(((to - from) / 0.3).rounded())), rows = max(2, Int(((y1 - y0) / 0.38).rounded()))
                        uprights = (1..<columns).map { from + (to - from) * Double($0) / Double(columns) }
                        levels = (1..<rows).map { y0 + (y1 - y0) * Double($0) / Double(rows) }
                    case .prairie:     // one bar near each edge, leaving a big clear pane in the middle
                        let inset = min(0.16, (to - from) / 4, (y1 - y0) / 4)
                        uprights = [from + inset, to - inset]; levels = [y0 + inset, y1 - inset]
                    case .horizontal:
                        let rows = max(2, Int(((y1 - y0) / 0.38).rounded()))
                        levels = (1..<rows).map { y0 + (y1 - y0) * Double($0) / Double(rows) }
                    }
                    for x in uprights { panel(x - bar / 2, x + bar / 2, y0, y1, frame, depth: 0.03, shift: shift) }
                    for y in levels { panel(from, to, y - bar / 2, y + bar / 2, frame, depth: 0.03, shift: shift) }
                }

                /// A window or glass door: a pale frame round the edge with glass inside, covering
                /// [from, to] along the wall and [y0, y1] in height (the whole opening unless told otherwise).
                func glazed(_ from: Double, _ to: Double, _ y0: Double? = nil, _ y1: Double? = nil, shift: Double = 0) {
                    let y0 = y0 ?? bottom, y1 = y1 ?? top
                    let rail = 0.05
                    guard to - from > rail * 2, y1 - y0 > rail * 2 else { return }
                    panel(from, to, y0, y0 + rail, frame, depth: 0.06, shift: shift)
                    panel(from, to, y1 - rail, y1, frame, depth: 0.06, shift: shift)
                    panel(from, from + rail, y0 + rail, y1 - rail, frame, depth: 0.06, shift: shift)
                    panel(to - rail, to, y0 + rail, y1 - rail, frame, depth: 0.06, shift: shift)
                    if shaped {
                        // The frame follows the curve of the hole, and the glass stops short of it.
                        let start = centre + shift
                        curved(from, to, low: { max(y0, edges($0).top - rail) }, high: { min(y1, edges($0).top) },
                               depthStart: start - 0.03, depth: 0.06, color: frame)
                        curved(from, to, low: { max(y0, edges($0).bottom) }, high: { min(y1, edges($0).bottom + rail) },
                               depthStart: start - 0.03, depth: 0.06, color: frame)
                        curved(from + rail, to - rail, low: { max(y0 + rail, edges($0).bottom + rail) }, high: { min(y1 - rail, edges($0).top - rail) },
                               depthStart: start - 0.01, depth: 0.02, color: glassColor, glass: true)
                    } else {
                        panel(from + rail, to - rail, y0 + rail, y1 - rail, glassColor, depth: 0.02, shift: shift, glass: true)
                    }
                    grilleBars(from + rail, to - rail, y0 + rail, y1 - rail, shift: shift)
                }

                // Details that go round a door: a transom window across the top and sidelights at the sides.
                // What is left in the middle, [doorLeft, doorRight] up to doorTop, is the door itself.
                let lights = o.sidelightWidths
                let doorLeft = left + lights.start, doorRight = right - lights.end
                let doorTop = max(bottom + 0.5, top - o.transom)
                let doorWidth = doorRight - doorLeft, doorMiddle = (doorLeft + doorRight) / 2
                if lights.start > 0 { glazed(left, doorLeft, bottom, doorTop) }
                if lights.end > 0 { glazed(doorRight, right, bottom, doorTop) }
                if o.transom > 0 { glazed(left, right, doorTop, top) }

                guard let style = o.resolvedStyle else { continue }       // a plain opening has no door in it
                let hingeAtEnd = o.hingeAtEnd ?? false
                /// A small dark handle at a given spot along the wall.
                func handle(at x: Double) { panel(x - 0.015, x + 0.015, bottom + 0.95, bottom + 1.1, dark, depth: 0.1) }
                let handleX = hingeAtEnd ? doorLeft + 0.1 : doorRight - 0.1

                switch style {
                case .hinged:
                    panel(doorLeft + 0.02, doorRight - 0.02, bottom, doorTop - 0.02, leaf)
                    handle(at: handleX)
                case .entry:
                    // A front door: darker and heavier than an inside door.
                    panel(doorLeft + 0.02, doorRight - 0.02, bottom, doorTop - 0.02, RGBA(0.42, 0.27, 0.2), depth: 0.05)
                    handle(at: handleX)
                case .dutch:
                    // Split across the middle so the top half can open on its own.
                    panel(doorLeft + 0.02, doorRight - 0.02, bottom, bottom + 1.0, leaf)
                    panel(doorLeft + 0.02, doorRight - 0.02, bottom + 1.02, doorTop - 0.02, leaf)
                    handle(at: handleX)
                    panel(handleX - 0.015, handleX + 0.015, bottom + 1.3, bottom + 1.42, dark, depth: 0.1)
                case .pivot:
                    panel(doorLeft + 0.02, doorRight - 0.02, bottom, doorTop - 0.02, leaf, depth: 0.05)
                    panel(handleX - 0.015, handleX + 0.015, bottom + 0.7, bottom + 1.5, dark, depth: 0.11)    // a long pull bar
                case .double:
                    panel(doorLeft + 0.02, doorMiddle - 0.005, bottom, doorTop - 0.02, leaf)
                    panel(doorMiddle + 0.005, doorRight - 0.02, bottom, doorTop - 0.02, leaf)
                    handle(at: doorMiddle - 0.07); handle(at: doorMiddle + 0.07)
                case .cafe:
                    // Two short swinging doors with a gap above and below, like a saloon.
                    panel(doorLeft + 0.02, doorMiddle - 0.01, bottom + 0.35, bottom + 1.4, leaf)
                    panel(doorMiddle + 0.01, doorRight - 0.02, bottom + 0.35, bottom + 1.4, leaf)
                case .sliding:
                    glazed(doorLeft, doorMiddle + 0.03, bottom, doorTop, shift: -0.03)
                    glazed(doorMiddle - 0.03, doorRight, bottom, doorTop, shift: 0.03)
                case .pocket:
                    // Shown half open, with the other half hidden inside the wall.
                    if hingeAtEnd { panel(doorMiddle, doorRight, bottom, doorTop - 0.02, leaf) } else { panel(doorLeft, doorMiddle, bottom, doorTop - 0.02, leaf) }
                case .doublePocket:
                    // Each door half open: a quarter of the opening showing at each side.
                    panel(doorLeft, doorLeft + doorWidth / 4, bottom, doorTop - 0.02, leaf)
                    panel(doorRight - doorWidth / 4, doorRight, bottom, doorTop - 0.02, leaf)
                case .bifold:
                    let count = doorWidth > 1.2 ? 4 : 2
                    let each = (doorWidth - 0.04) / Double(count)
                    for i in 0..<count {
                        let from = doorLeft + 0.02 + each * Double(i)
                        panel(from + 0.004, from + each - 0.004, bottom, doorTop - 0.02, leaf, depth: 0.03, shift: i % 2 == 0 ? -0.012 : 0.012)
                    }
                case .folding:
                    // A wall of glass panels, each about 80 cm wide, set slightly in and out like a closed concertina.
                    let count = max(2, Int((doorWidth / 0.8).rounded()))
                    let each = doorWidth / Double(count)
                    for i in 0..<count {
                        glazed(doorLeft + each * Double(i), doorLeft + each * Double(i + 1), bottom, doorTop, shift: i % 2 == 0 ? -0.015 : 0.015)
                    }
                case .barn, .doubleBarn:
                    // Hangs on a rail just in front of the wall: on this room's side, or the far side if flipped.
                    let front = ((o.swingsOut ?? false) ? 1 : -1) * (centre + 0.035)
                    if style == .barn {
                        panel(doorLeft - 0.05, doorRight + 0.05, bottom + 0.02, doorTop + 0.04, leaf, depth: 0.04, shift: front)
                    } else {
                        panel(doorLeft - 0.05, doorMiddle - 0.004, bottom + 0.02, doorTop + 0.04, leaf, depth: 0.04, shift: front)
                        panel(doorMiddle + 0.004, doorRight + 0.05, bottom + 0.02, doorTop + 0.04, leaf, depth: 0.04, shift: front)
                    }
                    panel(doorLeft - doorWidth * 0.6, doorRight + doorWidth * 0.6, doorTop + 0.06, doorTop + 0.1, dark, depth: 0.03, shift: front)
                case .garage, .garageDouble:
                    // A sectional door: four horizontal panels with thin gaps between them.
                    let section = (doorTop - bottom) / 4
                    for i in 0..<4 {
                        panel(doorLeft + 0.02, doorRight - 0.02, bottom + section * Double(i) + 0.008, bottom + section * Double(i + 1) - 0.008,
                              RGBA(0.9, 0.9, 0.89), depth: 0.05)
                    }
                case .rollUp:
                    // A curtain of narrow metal slats, with the drum it rolls onto boxed in at the top.
                    let slats = max(4, Int(((doorTop - bottom) / 0.12).rounded()))
                    let each = (doorTop - bottom) / Double(slats)
                    for i in 0..<slats {
                        panel(doorLeft + 0.02, doorRight - 0.02, bottom + each * Double(i) + 0.004, bottom + each * Double(i + 1) - 0.004,
                              RGBA(0.72, 0.74, 0.76), depth: 0.03)
                    }
                    panel(doorLeft, doorRight, doorTop - 0.22, doorTop, RGBA(0.6, 0.62, 0.64), depth: 0.2, shift: -0.1)
                case .fixed, .round, .halfRound:
                    glazed(left, right)
                case .hung:
                    glazed(left, right)
                    let middle = (bottom + top) / 2
                    panel(left + 0.05, right - 0.05, middle - 0.025, middle + 0.025, frame, depth: 0.06)      // meeting rail
                case .slider:
                    glazed(left, right)
                    panel(o.offset - 0.025, o.offset + 0.025, bottom + 0.05, top - 0.05, frame, depth: 0.06)  // centre post
                case .casement:
                    glazed(left, right)
                    let x = hingeAtEnd ? left + 0.09 : right - 0.09
                    panel(x - 0.012, x + 0.012, bottom + 0.06, bottom + 0.16, dark, depth: 0.09)              // crank handle
                case .awning:
                    glazed(left, right)
                    panel(o.offset - 0.05, o.offset + 0.05, bottom + 0.06, bottom + 0.085, dark, depth: 0.09)   // latch at the bottom: it is hinged at the top
                case .hopper:
                    glazed(left, right)
                    panel(o.offset - 0.05, o.offset + 0.05, top - 0.085, top - 0.06, dark, depth: 0.09)         // latch at the top: it is hinged at the bottom
                case .pictureFlanked:
                    // A wide fixed pane with a narrow opening window on each side.
                    let quarter = o.width / 4
                    glazed(left, left + quarter); glazed(left + quarter, right - quarter); glazed(right - quarter, right)
                case .windowWall:
                    // Floor-to-ceiling glass in sections about a metre wide.
                    let count = max(1, Int((o.width / 1.0).rounded()))
                    let each = o.width / Double(count)
                    for i in 0..<count { glazed(left + each * Double(i), left + each * Double(i + 1)) }
                case .glassBlock:
                    // Thick cloudy glass, divided into blocks about 20 cm square by pale mortar lines.
                    panel(left, right, bottom, top, RGBA(0.82, 0.9, 0.93), depth: 0.08, glass: true)
                    let columns = max(1, Int((o.width / 0.2).rounded())), rows = max(1, Int(((top - bottom) / 0.2).rounded()))
                    for i in 0...columns {
                        let x = left + o.width * Double(i) / Double(columns)
                        panel(max(left, x - 0.008), min(right, x + 0.008), bottom, top, frame, depth: 0.085)
                    }
                    for i in 0...rows {
                        let y = bottom + (top - bottom) * Double(i) / Double(rows)
                        panel(left, right, max(bottom, y - 0.008), min(top, y + 0.008), frame, depth: 0.085)
                    }
                case .louvre:
                    // A frame holding a ladder of glass slats.
                    panel(left, left + 0.04, bottom, top, frame, depth: 0.1)
                    panel(right - 0.04, right, bottom, top, frame, depth: 0.1)
                    let slats = max(3, Int(((top - bottom) / 0.1).rounded()))
                    for i in 0..<slats {
                        let y = bottom + (top - bottom) * (Double(i) + 0.5) / Double(slats)
                        panel(left + 0.04, right - 0.04, y - 0.008, y + 0.008, glassColor, depth: 0.09, glass: true)
                    }
                case .bay, .bow:
                    // The glass stands out from the outside of the wall on a seat, under a small roof.
                    // (A wall shared with another room has no outside, so there it is a flat window.)
                    guard sharedGap == nil else { glazed(left, right); break }
                    let outside = innerThickness + outerThickness
                    let outline = o.projectionOutline.map { Point2(left + $0.x, outside + $0.y) }
                    let footprint = [Point2(left, outside - 0.01)] + outline.dropFirst().dropLast() + [Point2(right, outside - 0.01)]
                    flatSlab(footprint, bottom - 0.07, bottom, color: frame)                                  // the seat
                    flatSlab(footprint, top, top + 0.08, color: wall.exteriorColor.adjusted(-0.12))           // the roof
                    for (p, q) in zip(outline, outline.dropFirst()) {
                        uprightBox(from: p, to: q, bottom, bottom + 0.05, thickness: 0.06, color: frame)      // bottom rail
                        uprightBox(from: p, to: q, top - 0.05, top, thickness: 0.06, color: frame)            // top rail
                        uprightBox(from: p, to: q, bottom + 0.05, top - 0.05, thickness: 0.02, color: glassColor, glass: true)
                    }
                    for corner in outline {       // a post at every corner
                        uprightBox(from: corner - Point2(0.03, 0), to: corner + Point2(0.03, 0), bottom, top, thickness: 0.06, color: frame)
                    }
                case .niche:
                    // The back of the recess, a shade darker than the wall so it shows up as a recess.
                    panel(left, right, bottom, top, wall.interiorColor.adjusted(-0.08), depth: 0.004, shift: -0.002)
                case .archway:
                    break       // never reached: an arched opening is stored as a plain opening
                }
            }
        }
        return node
    }

    // MARK: Furniture

    /// An isolated catalog piece, using the same geometry as the full house.
    public static func libraryScene(kind: String, model: FurnitureModel? = nil) -> SCNScene {
        let scene = SCNScene()
        var item = model?.make(at: .zero) ?? FurnitureCatalog.make(kind, at: .zero)
        item.elevation = 0
        let node = furnitureNode(item, model: model, selected: false)
        scene.rootNode.addChildNode(node)
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.usesOrthographicProjection = true
        let size = item.size
        let extent = max(size.width, size.height, size.depth)
        camera.position = SCNVector3(extent * 1.5, size.height/2 + extent * 1.6, extent * 3)
        camera.look(at: SCNVector3(0, size.height/2, 0))
        camera.camera?.zFar = extent * 10
        camera.camera?.zNear = extent * 0.01
        // Project the bounding box onto the camera’s right and up axes. SceneKit's
        // orthographic scale is half the visible height. Leave a margin around the tile.
        let right = camera.simdWorldRight, up = camera.simdWorldUp
        func span(_ axis: SIMD3<Float>) -> Double {
            abs(Double(axis.x)) * size.width + abs(Double(axis.y)) * size.height + abs(Double(axis.z)) * size.depth
        }
        camera.camera?.orthographicScale = 0.61 * max(span(up), span(right) * 56 / 76)
        scene.rootNode.addChildNode(camera)
        return scene
    }

    public static func placementNode(_ item: Furniture, model: FurnitureModel?) -> SCNNode {
        let node = furnitureNode(item, model: model, selected: false)
        node.name = "placement"
        node.opacity = 0.6
        for child in node.childNodes {
            child.name = "placement"
            child.castsShadow = false
        }
        return node
    }

    private static func furnitureNode(_ item: Furniture, model: FurnitureModel?, selected: Bool) -> SCNNode {
        let node = SCNNode()
        node.name = "furniture:\(item.id.uuidString)"
        node.position = SCNVector3(item.position.x, item.elevation, item.position.y)
        node.eulerAngles.y = SCNFloat(-item.rotation)
        if let model, let piece = model.renderNode(item, selected: selected) {
            piece.name = node.name
            node.addChildNode(piece)
            return node
        }
        // A mesh piece (see KenneyLibrary.swift): one shape per colour, stretched to the piece's size.
        for group in FurnitureCatalog.item(item.kind).mesh {
            var mesh = Mesh()
            let c = group.corners
            func corner(_ i: Int) -> SCNVector3 {
                SCNVector3(Double(c[i]) * item.size.width, Double(c[i + 1]) * item.size.height, Double(c[i + 2]) * item.size.depth)
            }
            for i in stride(from: 0, to: c.count, by: 9) { mesh.triangle(corner(i), corner(i + 3), corner(i + 6)) }
            if let piece = mesh.node(color: group.color ?? item.color, glass: group.isGlass, selected: selected) {
                piece.name = node.name
                node.addChildNode(piece)
            }
        }
        let shiny = [.metal, .plastic, .stone, .glass].contains(item.material)
        for part in FurnitureCatalog.item(item.kind).parts(for: item) {
            let w = part.size.x * item.size.width, h = part.size.y * item.size.height, d = part.size.z * item.size.depth
            let geometry: SCNGeometry
            let piece = SCNNode()
            switch part.shape {
            case .box:
                geometry = SCNBox(width: w, height: h, length: d, chamferRadius: min(0.025, min(w, h, d) * 0.2))
            case .cylinder:
                // A unit cylinder stretched to the part's size (so it can be oval).
                geometry = SCNCylinder(radius: 0.5, height: 1)
                piece.scale = SCNVector3(w, h, d)
            }
            let color = PlanRenderer.color(for: part.role, base: item.color)
            let m = material(color, shiny: shiny || part.role == .metal, emission: part.role == .glow ? 0.35 : 0)
            if item.material == .glass && part.role == .primary { m.transparency = 0.5 }
            if part.role == .glass { m.transparency = 0.35 }       // glass cabinet doors: you can see the shelves behind
            if selected { tint(m) }
            geometry.materials = [m]
            piece.geometry = geometry
            piece.position = SCNVector3(part.center.x * item.size.width, part.center.y * item.size.height, part.center.z * item.size.depth)
            if part.turn != 0 { piece.eulerAngles.y = SCNFloat(-part.turn) }       // (SceneKit turns the opposite way to the plan)
            piece.name = node.name
            node.addChildNode(piece)
        }
        return node
    }
}

#if os(macOS)
typealias SCNFloat = CGFloat      // SceneKit uses CGFloat for angles on macOS and Float on iOS
#else
typealias SCNFloat = Float
#endif

/// A shape built from flat triangles, for pieces that SceneKit's ready-made boxes can't make
/// (anything with a curved edge). Each triangle gets its own three corners so it is lit as a flat face.
struct Mesh {
    private var corners: [SCNVector3] = []
    private var normals: [SCNVector3] = []

    /// Adds one triangle.
    mutating func triangle(_ a: SCNVector3, _ b: SCNVector3, _ c: SCNVector3) {
        // The "normal" is the direction the face points, which SceneKit needs to light it. It is at
        // right angles to two of the triangle's edges, which is what a cross product works out.
        let u = (Double(b.x - a.x), Double(b.y - a.y), Double(b.z - a.z)), v = (Double(c.x - a.x), Double(c.y - a.y), Double(c.z - a.z))
        var n = (u.1 * v.2 - u.2 * v.1, u.2 * v.0 - u.0 * v.2, u.0 * v.1 - u.1 * v.0)
        let length = (n.0 * n.0 + n.1 * n.1 + n.2 * n.2).squareRoot()
        guard length > 1e-12 else { return }                // a triangle squashed to a line: nothing to draw
        n = (n.0 / length, n.1 / length, n.2 / length)
        corners += [a, b, c]
        normals += Array(repeating: SCNVector3(n.0, n.1, n.2), count: 3)
    }

    /// Adds a flat four-cornered face (corners given in order round its edge) as two triangles.
    mutating func quad(_ a: SCNVector3, _ b: SCNVector3, _ c: SCNVector3, _ d: SCNVector3) {
        triangle(a, b, c); triangle(a, c, d)
    }

    /// The finished shape as a node, or nil if nothing was added.
    func node(color: RGBA, glass: Bool, selected: Bool) -> SCNNode? {
        guard !corners.isEmpty else { return nil }
        let indices = (0..<Int32(corners.count)).map { $0 }
        let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: corners), SCNGeometrySource(normals: normals)],
                                   elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
        let paint = SceneBuilder.material(color)
        paint.isDoubleSided = true          // lit from both sides, so it doesn't matter which way round a face was listed
        if glass { paint.transparency = 0.45 }
        if selected { paint.emission.contents = CGColor(srgbRed: 0.0, green: 0.18, blue: 0.42, alpha: 1) }
        geometry.materials = [paint]
        let node = SCNNode(geometry: geometry)
        node.castsShadow = !glass
        return node
    }
}
