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

        for room in floor.rooms {
            if case .room(let id) = options.scope, room.id != id { continue }
            let roomNode = SCNNode()
            roomNode.name = "room:\(room.id.uuidString)"
            // Each floor is drawn on its own, standing on the ground, so its height in the house is not used.
            roomNode.position = SCNVector3(room.origin.x, 0, room.origin.y)
            roomNode.eulerAngles.y = SCNFloat(-room.rotation)      // plan angles turn the opposite way to SceneKit's Y rotation
            scene.rootNode.addChildNode(roomNode)

            if let floorNode = floorNode(room: room, project: project, textures: textures, y: 0, isCeiling: false) {
                roomNode.addChildNode(floorNode)
            }
            if options.showCeilings, let ceiling = floorNode(room: room, project: project, textures: textures,
                                                             y: room.walls.map(\.height).max() ?? 2.44, isCeiling: true) {
                roomNode.addChildNode(ceiling)
            }
            for original in room.walls {
                let wall = project.wallForRendering(original, scope: options.scope, pairs: shared)
                roomNode.addChildNode(wallNode(room: room, wall: wall, sharedGap: sharedGap[wall.id],
                                               lowered: options.loweredWalls.contains(wall.id),
                                               selected: options.selection.contains(wall.id) || wall.openings.contains { options.selection.contains($0.id) }))
            }
            for item in room.furniture {
                roomNode.addChildNode(furnitureNode(item, selected: options.selection.contains(item.id)))
            }
        }

        if options.showDeviceMarkers {
            for device in project.devices {
                guard let p = project.worldPosition(of: device) else { continue }
                if case .room(let id) = options.scope, project.deviceRoomID(device) != id { continue }
                let ball = SCNSphere(radius: options.selection.contains(device.id) ? 0.13 : 0.1)
                let m = SCNMaterial()
                m.lightingModel = .constant              // constant = ignores lights, always this exact colour
                m.diffuse.contents = options.selection.contains(device.id)
                    ? CGColor(srgbRed: 0.05, green: 0.48, blue: 1, alpha: 1) : CGColor(srgbRed: 1, green: 0.76, blue: 0.03, alpha: 1)
                ball.materials = [m]
                let node = SCNNode(geometry: ball)
                node.name = "device:\(device.id.uuidString)"
                node.position = SCNVector3(p.x, p.y, p.z)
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

    private static func floorNode(room: Room, project: HouseProject, textures: [String: Data], y: Double, isCeiling: Bool) -> SCNNode? {
        let poly = room.floorPolygon
        let triangles = triangulate(poly)
        guard !triangles.isEmpty else { return nil }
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
        // triangulate() returns clockwise-on-the-plan triangles; which way they face in 3D decides if we see them from above or below.
        var indices: [Int32] = []
        for i in stride(from: 0, to: triangles.count, by: 3) {
            let (a, b, c) = (Int32(triangles[i]), Int32(triangles[i + 1]), Int32(triangles[i + 2]))
            indices += isCeiling ? [a, b, c] : [a, c, b]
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

        /// Adds the solid parts of one thickness slab, leaving holes for the openings.
        func layer(depthStart: Double, depth: Double, color: RGBA, extStart: Double, extEnd: Double) {
            var cursor = -extStart
            if !lowered {
                for o in wall.openings.sorted(by: { $0.offset < $1.offset }) {
                    let a = max(cursor, o.offset - o.width / 2), b = min(wall.length + extEnd, o.offset + o.width / 2)
                    guard b > a else { continue }
                    slab(cursor, a, 0, height, depthStart: depthStart, depth: depth, color: color)
                    slab(a, b, 0, min(o.sill, height), depthStart: depthStart, depth: depth, color: color)             // below (windows)
                    slab(a, b, min(height, o.sill + o.height), height, depthStart: depthStart, depth: depth, color: color)   // above
                    cursor = b
                }
            }
            slab(cursor, wall.length + extEnd, 0, height, depthStart: depthStart, depth: depth, color: color)
        }

        // At outside corners the slabs run on a little to fill the corner (see Room.cornerExtensions).
        layer(depthStart: 0, depth: innerThickness, color: wall.interiorColor, extStart: ext.start / 2, extEnd: ext.end / 2)
        layer(depthStart: innerThickness, depth: outerThickness, color: wall.exteriorColor,
              extStart: max(0, ext.start - 0.001), extEnd: max(0, ext.end - 0.001))

        if !lowered {
            // Doors and windows sit in the middle of the wall. For a shared wall that middle is the far
            // edge of this room's half, and only one room of the pair builds the door (see `drawsItsDoorOrWindow`).
            let centre = sharedGap == nil ? (innerThickness + outerThickness) / 2 : innerThickness
            let leaf = RGBA(0.86, 0.8, 0.7), frame = RGBA(0.95, 0.95, 0.94), dark = RGBA(0.2, 0.21, 0.23)

            /// A flat panel in the opening: `from`/`to` along the wall, `y0`/`y1` in height,
            /// `shift` moves it toward the outside (+) or the room (−) from the middle of the wall.
            func panel(_ from: Double, _ to: Double, _ y0: Double, _ y1: Double, _ color: RGBA,
                       depth: Double = 0.04, shift: Double = 0, glass: Bool = false) {
                let before = node.childNodes.count
                slab(from, to, y0, y1, depthStart: centre + shift - depth / 2, depth: depth, color: color)
                guard glass, node.childNodes.count > before, let pane = node.childNodes.last else { return }
                pane.geometry?.materials.forEach { $0.transparency = 0.45 }
                pane.castsShadow = false
            }

            for o in wall.openings where o.drawsItsDoorOrWindow {
                guard let style = o.resolvedStyle else { continue }
                let left = o.offset - o.width / 2, right = o.offset + o.width / 2
                let bottom = o.sill, top = min(height, o.sill + o.height)
                guard top - bottom > 0.05 else { continue }
                let hingeAtEnd = o.hingeAtEnd ?? false
                let glassColor = RGBA(0.62, 0.8, 0.92, 0.45)
                /// A small dark handle at a given spot along the wall.
                func handle(at x: Double) { panel(x - 0.015, x + 0.015, bottom + 0.95, bottom + 1.1, dark, depth: 0.1) }
                /// A window or glass door: a pale frame round the edge with glass inside.
                func glazed(_ from: Double, _ to: Double, shift: Double = 0) {
                    let rail = 0.05
                    panel(from, to, bottom, bottom + rail, frame, depth: 0.06, shift: shift)
                    panel(from, to, top - rail, top, frame, depth: 0.06, shift: shift)
                    panel(from, from + rail, bottom + rail, top - rail, frame, depth: 0.06, shift: shift)
                    panel(to - rail, to, bottom + rail, top - rail, frame, depth: 0.06, shift: shift)
                    panel(from + rail, to - rail, bottom + rail, top - rail, glassColor, depth: 0.02, shift: shift, glass: true)
                }

                switch style {
                case .hinged:
                    panel(left + 0.02, right - 0.02, bottom, top - 0.02, leaf)
                    handle(at: hingeAtEnd ? left + 0.1 : right - 0.1)
                case .double:
                    panel(left + 0.02, o.offset - 0.005, bottom, top - 0.02, leaf)
                    panel(o.offset + 0.005, right - 0.02, bottom, top - 0.02, leaf)
                    handle(at: o.offset - 0.07); handle(at: o.offset + 0.07)
                case .sliding:
                    glazed(left, o.offset + 0.03, shift: -0.03)
                    glazed(o.offset - 0.03, right, shift: 0.03)
                case .pocket:
                    // Shown half open, with the other half hidden inside the wall.
                    if hingeAtEnd { panel(o.offset, right, bottom, top - 0.02, leaf) } else { panel(left, o.offset, bottom, top - 0.02, leaf) }
                case .bifold:
                    let count = o.width > 1.2 ? 4 : 2
                    let each = (o.width - 0.04) / Double(count)
                    for i in 0..<count {
                        let from = left + 0.02 + each * Double(i)
                        panel(from + 0.004, from + each - 0.004, bottom, top - 0.02, leaf, depth: 0.03, shift: i % 2 == 0 ? -0.012 : 0.012)
                    }
                case .barn:
                    // Hangs on a rail just in front of the wall: on this room's side, or the far side if flipped.
                    let front = ((o.swingsOut ?? false) ? 1 : -1) * (centre + 0.035)
                    panel(left - 0.05, right + 0.05, bottom + 0.02, top + 0.04, leaf, depth: 0.04, shift: front)
                    panel(left - o.width * 0.6, right + o.width * 0.6, top + 0.06, top + 0.1, dark, depth: 0.03, shift: front)
                case .garage:
                    // A sectional door: four horizontal panels with thin gaps between them.
                    let section = (top - bottom) / 4
                    for i in 0..<4 {
                        panel(left + 0.02, right - 0.02, bottom + section * Double(i) + 0.008, bottom + section * Double(i + 1) - 0.008,
                              RGBA(0.9, 0.9, 0.89), depth: 0.05)
                    }
                case .fixed:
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
                }
            }
        }
        return node
    }

    // MARK: Furniture

    private static func furnitureNode(_ item: Furniture, selected: Bool) -> SCNNode {
        let node = SCNNode()
        node.name = "furniture:\(item.id.uuidString)"
        node.position = SCNVector3(item.position.x, item.elevation, item.position.y)
        node.eulerAngles.y = SCNFloat(-item.rotation)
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
            if selected { tint(m) }
            geometry.materials = [m]
            piece.geometry = geometry
            piece.position = SCNVector3(part.center.x * item.size.width, part.center.y * item.size.height, part.center.z * item.size.depth)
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
