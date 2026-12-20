// Camera.swift
// Works out where things land in an exported picture. Given a saved view (camera angle,
// zoom, image size) this builds a "projection": a function from a 3D point in the house to
// a pixel in the image. The exporter uses it to place the tappable Home Assistant controls
// exactly on top of the lamps and lights in the rendered picture.
//
// The 3D renderer is given the SAME camera numbers computed here, so the picture and the
// control positions cannot drift apart.

import Foundation

/// How tall a "lowered" wall is drawn in 3D: just a kerb, so you can see over it.
public let loweredWallHeight = 0.12

public struct ViewProjection: Sendable {
    public let width: Double
    public let height: Double
    public let mode: ViewMode

    // Plan (2D) views: pixel = (worldPoint - planCenter) * pixelsPerMetre + imageCentre
    public var planCenter: Point2 = .zero
    public var pixelsPerMetre: Double = 1
    public var planImageCenter: Point2 = .zero

    // 3D views: a pinhole camera.
    public var cameraPosition = Point3(0, 0, 0)
    public var right = Point3(1, 0, 0)      // camera's "right" direction
    public var up = Point3(0, 1, 0)         // camera's "up" direction
    public var forward = Point3(0, 0, -1)   // the direction the camera looks
    /// Vertical field of view (how wide the lens is), in degrees. Small = flatter "dollhouse" look.
    public var fovYDegrees: Double = 28

    /// Converts a 3D house point to a pixel position (origin at the image's top-left).
    /// Returns nil if the point is behind the camera.
    public func pixel(for p: Point3) -> Point2? {
        switch mode {
        case .plan2D:
            return Point2((p.x - planCenter.x) * pixelsPerMetre + planImageCenter.x,
                          (p.z - planCenter.y) * pixelsPerMetre + planImageCenter.y)
        case .dollhouse3D:
            let d = Point3(p.x - cameraPosition.x, p.y - cameraPosition.y, p.z - cameraPosition.z)
            let depth = dot(d, forward)
            guard depth > 0.01 else { return nil }
            let tanY = tan(fovYDegrees * .pi / 360)
            let tanX = tanY * width / height
            let nx = dot(d, right) / (depth * tanX)     // -1 … 1 across the image
            let ny = dot(d, up) / (depth * tanY)
            return Point2((nx * 0.5 + 0.5) * width, (0.5 - ny * 0.5) * height)
        }
    }

    /// Same as `pixel(for:)` but as fractions of the image (0–1), which is what Home Assistant's
    /// percentage positions need.
    public func normalized(for p: Point3) -> Point2? {
        pixel(for: p).map { Point2($0.x / width, $0.y / height) }
    }

    /// For plan views only: converts a pixel back to a floor-plan point.
    public func planPoint(forPixel px: Point2) -> Point2 {
        Point2((px.x - planImageCenter.x) / pixelsPerMetre + planCenter.x,
               (px.y - planImageCenter.y) / pixelsPerMetre + planCenter.y)
    }
}

private func dot(_ a: Point3, _ b: Point3) -> Double { a.x * b.x + a.y * b.y + a.z * b.z }
private func cross(_ a: Point3, _ b: Point3) -> Point3 {
    Point3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
}
private func unit(_ a: Point3) -> Point3 {
    let l = dot(a, a).squareRoot()
    return l > 1e-12 ? Point3(a.x / l, a.y / l, a.z / l) : a
}
private func add(_ a: Point3, _ b: Point3, _ s: Double = 1) -> Point3 {
    Point3(a.x + b.x * s, a.y + b.y * s, a.z + b.z * s)
}

public extension HouseProject {

    /// The floor-plan rectangle a view should frame, plus the tallest wall in it.
    func bounds(of scope: ViewScope) -> (bounds: Bounds2, height: Double)? {
        switch scope {
        case .wholeHouse, .floor:
            guard let floor = floor(for: scope), let b = floor.worldBounds else { return nil }
            let h = floor.rooms.flatMap(\.walls).map(\.height).max() ?? 2.44
            return (b, h)
        case .room:
            // The room together with its closets.
            let shown = rooms(in: scope)
            guard let b = shown.compactMap(\.worldBounds).reduce(nil, { (acc: Bounds2?, b) in acc?.union(b) ?? b }) else { return nil }
            return (b, shown.flatMap(\.walls).map(\.height).max() ?? 2.44)
        }
    }

    /// Builds the projection for a saved view at its saved image size.
    func projection(for view: SavedView) -> ViewProjection? {
        projection(for: view, width: Double(view.imageWidth), height: Double(view.imageHeight))
    }

    /// Builds the projection for a saved view at any image size (the on-screen preview uses a smaller size).
    func projection(for view: SavedView, width: Double, height: Double) -> ViewProjection? {
        guard width > 1, height > 1, let (b, wallHeight) = bounds(of: view.scope) else { return nil }
        var proj = ViewProjection(width: width, height: height, mode: view.mode)
        let zoom = max(0.2, view.zoom)

        switch view.mode {
        case .plan2D:
            let padded = b.expanded(by: 0.35)
            let fit = min(width / padded.width, height / padded.height)
            proj.planCenter = padded.center
            proj.pixelsPerMetre = fit * zoom
            proj.planImageCenter = Point2(width / 2 + view.panX * width, height / 2 + view.panY * height)

        case .dollhouse3D:
            let yaw = view.yawDegrees * .pi / 180
            let pitch = min(89, max(5, view.pitchDegrees)) * .pi / 180
            // Direction from the house toward the camera.
            let toCamera = Point3(cos(pitch) * sin(yaw), sin(pitch), cos(pitch) * cos(yaw))
            proj.forward = Point3(-toCamera.x, -toCamera.y, -toCamera.z)
            proj.right = unit(cross(proj.forward, Point3(0, 1, 0)))
            proj.up = cross(proj.right, proj.forward)

            // Frame what will actually be drawn (lowered walls are short), not just a box around the house.
            let corners = framingPoints(for: view)
            var target = Point3(b.center.x, wallHeight * 0.4, b.center.y)
            var distance = max(b.width, b.height) * 3 + 5
            let tanY = tan(proj.fovYDegrees * .pi / 360), tanX = tanY * width / height

            // Fit the box of the house into the frame: measure how much of the frame it fills,
            // then slide and move the camera to centre it and fill ~90%. A few rounds is plenty.
            for _ in 0..<6 {
                proj.cameraPosition = add(target, toCamera, distance)
                var minX = Double.infinity, maxX = -Double.infinity, minY = Double.infinity, maxY = -Double.infinity
                for c in corners {
                    let d = add(c, proj.cameraPosition, -1)
                    let depth = max(0.01, dot(d, proj.forward))
                    let nx = dot(d, proj.right) / (depth * tanX), ny = dot(d, proj.up) / (depth * tanY)
                    minX = min(minX, nx); maxX = max(maxX, nx); minY = min(minY, ny); maxY = max(maxY, ny)
                }
                target = add(target, proj.right, (minX + maxX) / 2 * distance * tanX)
                target = add(target, proj.up, (minY + maxY) / 2 * distance * tanY)
                distance *= max((maxX - minX) / 2, (maxY - minY) / 2) / 0.9
            }
            distance /= zoom
            // Panning slides the camera sideways; the picture moves the opposite way.
            target = add(target, proj.right, -view.panX * 2 * distance * tanX)
            target = add(target, proj.up, view.panY * 2 * distance * tanY)
            proj.cameraPosition = add(target, toCamera, distance)
        }
        return proj
    }

    /// The 3D points a dollhouse view must keep in frame: floor corners, the tops of the walls as
    /// they will be drawn (lowered walls are only a stub high), and the tops of the furniture.
    func framingPoints(for view: SavedView) -> [Point3] {
        let lowered = loweredWalls(for: view)
        let rooms = rooms(in: view.scope)
        var points: [Point3] = []
        for room in rooms {
            let faceted = room.faceted          // (so a curved wall's bulge is kept in frame)
            for wall in faceted.walls {
                let top = lowered.contains(wall.id) ? loweredWallHeight : wall.height
                for corner in faceted.footprint(of: wall).map(room.toWorld) {
                    points.append(Point3(corner.x, 0, corner.y))
                    points.append(Point3(corner.x, top, corner.y))
                }
            }
            for item in room.furniture {
                let p = room.toWorld(item.position)
                points.append(Point3(p.x, item.elevation + item.size.height, p.y))
            }
        }
        return points
    }

    /// The walls that should be drawn as low stubs in a view so the camera can see into the rooms:
    /// the user's own hidden walls, plus (optionally) every wall on the camera's side of its room.
    func loweredWalls(for view: SavedView) -> Set<UUID> {
        var lowered = view.hiddenWallIDs
        for room in allRooms { for w in room.walls where w.isHidden { lowered.insert(w.id) } }
        guard view.mode == .dollhouse3D, view.hideWallsFacingCamera, view.pitchDegrees < 80 else { return lowered }
        let yaw = view.yawDegrees * .pi / 180
        let toCamera = Point2(sin(yaw), cos(yaw))     // horizontal direction toward the camera (plan x, plan y)
        let rooms = rooms(in: view.scope)
        for room in rooms {
            for wall in room.walls {
                let outward = room.outwardNormal(of: wall).rotated(by: room.rotation)
                if outward.dot(toCamera) > 0.2 { lowered.insert(wall.id) }
            }
        }
        // A shared wall has two halves (one per room). Lowering one half is pointless unless the other goes too.
        for pair in floor(for: view.scope)?.sharedWalls() ?? [] {
            if lowered.contains(pair.a.wallID) || lowered.contains(pair.b.wallID) {
                lowered.insert(pair.a.wallID); lowered.insert(pair.b.wallID)
            }
        }
        return lowered
    }
}

/// Where one device's control lands in an exported image.
public struct ControlPlacement: Codable, Equatable, Sendable {
    public var style: DashboardStyle? = nil
    public var deviceID: UUID
    public var name: String
    public var entityID: String
    public var kind: DeviceKind
    /// Fractions of the image size, 0–1, measured from the top-left.
    public var x: Double
    public var y: Double
}

/// A room name (and where it sits in the image), used for labels and "open this room" buttons.
public struct RoomLabelPlacement: Codable, Equatable, Sendable {
    public var roomID: UUID
    public var name: String
    public var x: Double
    public var y: Double
}

public extension HouseProject {

    /// Measure from the raw projection before spacing or clipping at the image edge.
    mutating func moveControl(_ deviceID: UUID, in viewID: UUID, to point: Point2) {
        guard let i = views.firstIndex(where: { $0.id == viewID }),
              let device = devices.first(where: { $0.id == deviceID }),
              let world = worldPosition(of: device),
              let projected = projection(for: views[i])?.normalized(for: world) else { return }
        views[i].controlOffsets[deviceID] = point - projected
    }

    /// Calculates the control position of every device in a view:
    ///  1. the camera projection puts each control on its device in the picture;
    ///  2. the user's manual nudge for a device (if any) is added, and that control is then "pinned":
    ///     it stays exactly where the user put it relative to its device;
    ///  3. controls that would sit on top of each other are spread apart just enough to tap separately
    ///     (pinned controls don't move — their un-pinned neighbours make room instead).
    /// Controls that fall outside the picture are pulled back to its edge so they stay tappable.
    func controlPlacements(for view: SavedView) -> [ControlPlacement] {
        guard let proj = projection(for: view) else { return [] }
        var placements: [ControlPlacement] = devices(in: view.scope).compactMap { device in
            guard let world = worldPosition(of: device), let p = proj.normalized(for: world) else { return nil }
            let style = view.controlStyles?[device.id]
            let label = style?.label.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return ControlPlacement(style: style, deviceID: device.id, name: label.isEmpty ? device.name : label, entityID: device.entityID,
                                    kind: device.kind, x: p.x, y: p.y)
        }
        // Spread overlapping controls. Distances are measured in "image widths" so a tall picture behaves the same.
        // A control is about 48 points across whatever the screen size, so it covers more of a small screen:
        // room views are meant for phones (48 of ~390 points ≈ 0.13 of the width), the whole-house view for
        // tablets (48 of ~800 points ≈ 0.06; 0.075 leaves a little air).
        let aspect = proj.height / proj.width
        let minimum = view.scope.isRoom ? 0.13 : 0.075
        var pinned = Set<UUID>()
        for i in placements.indices {
            if let nudge = view.controlOffsets[placements[i].deviceID] {
                placements[i].x += nudge.x; placements[i].y += nudge.y
                pinned.insert(placements[i].deviceID)
            }
        }
        for _ in 0..<8 {
            for i in placements.indices {
                for j in placements.indices where j > i {
                    let iPinned = pinned.contains(placements[i].deviceID), jPinned = pinned.contains(placements[j].deviceID)
                    if iPinned && jPinned { continue }                // the user placed both: leave them alone
                    var dx = placements[j].x - placements[i].x, dy = (placements[j].y - placements[i].y) * aspect
                    var dist = (dx * dx + dy * dy).squareRoot()
                    guard dist < minimum else { continue }
                    let gap = minimum - dist
                    if dist < 1e-6 {
                        // Exactly stacked: separate sideways. Against the left or right edge of the picture
                        // there is no room sideways, so separate up and down instead.
                        let atSideEdge = placements[i].x < 0.03 || placements[i].x > 0.97
                        dx = atSideEdge ? 0 : 1; dy = atSideEdge ? 1 : 0; dist = 1
                    }
                    // Two free controls each move half the gap; next to a pinned one, the free control moves all of it.
                    let pushI = iPinned ? 0 : (jPinned ? gap : gap / 2), pushJ = jPinned ? 0 : (iPinned ? gap : gap / 2)
                    placements[i].x -= dx / dist * pushI; placements[i].y -= dy / dist * pushI / aspect
                    placements[j].x += dx / dist * pushJ; placements[j].y += dy / dist * pushJ / aspect
                }
            }
            // Keep everything on the picture after each round, so that controls pushed against an edge
            // are spread out along it by the next round instead of ending up on top of each other.
            for i in placements.indices where !pinned.contains(placements[i].deviceID) {
                placements[i].x = min(0.98, max(0.02, placements[i].x))
                placements[i].y = min(0.98, max(0.02, placements[i].y))
            }
        }
        for i in placements.indices {
            placements[i].x = min(0.98, max(0.02, placements[i].x))
            placements[i].y = min(0.98, max(0.02, placements[i].y))
        }
        return placements
    }

    /// Where each room's name belongs in a view (the middle of its floor).
    func roomLabelPlacements(for view: SavedView) -> [RoomLabelPlacement] {
        guard let proj = projection(for: view) else { return [] }
        // Closets are part of their room, so they get no name (and no "open this room" button) on the dashboard.
        let rooms = rooms(in: view.scope).filter { !$0.isCloset }
        return rooms.compactMap { room in
            let poly = room.floorPolygon
            guard !poly.isEmpty else { return nil }
            let c = room.toWorld(poly.reduce(.zero, +) * (1 / Double(poly.count)))
            guard let p = proj.normalized(for: Point3(c.x, 0, c.y)) else { return nil }
            return RoomLabelPlacement(roomID: room.id, name: room.name, x: p.x, y: p.y)
        }
    }
}
