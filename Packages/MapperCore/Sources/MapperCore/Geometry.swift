// Geometry.swift
// The maths behind the floor plan: vector helpers, converting between a room's local
// coordinates and house ("world") coordinates, working out floor outlines, and finding
// walls that two neighbouring rooms share.

import Foundation

// MARK: - Vector helpers

public extension Point2 {
    static func + (a: Point2, b: Point2) -> Point2 { Point2(a.x + b.x, a.y + b.y) }
    static func - (a: Point2, b: Point2) -> Point2 { Point2(a.x - b.x, a.y - b.y) }
    static func * (a: Point2, s: Double) -> Point2 { Point2(a.x * s, a.y * s) }
    var length: Double { (x * x + y * y).squareRoot() }
    /// The same direction with length 1 (or zero if this has no length).
    var normalized: Point2 { let l = length; return l > 1e-12 ? Point2(x / l, y / l) : .zero }
    /// This vector turned 90 degrees.
    var perpendicular: Point2 { Point2(-y, x) }
    func dot(_ o: Point2) -> Double { x * o.x + y * o.y }
    func cross(_ o: Point2) -> Double { x * o.y - y * o.x }
    func distance(to o: Point2) -> Double { (self - o).length }
    func rotated(by angle: Double) -> Point2 {
        let c = cos(angle), s = sin(angle)
        return Point2(x * c - y * s, x * s + y * c)
    }
}

/// A point in the 3D house: x and z are the floor-plan position, y is height.
public struct Point3: Hashable, Codable, Sendable {
    public var x: Double, y: Double, z: Double
    public init(_ x: Double, _ y: Double, _ z: Double) { self.x = x; self.y = y; self.z = z }
}

/// A rectangle on the plan that surrounds something.
public struct Bounds2: Equatable, Sendable {
    public var min: Point2
    public var max: Point2
    public init(min: Point2, max: Point2) { self.min = min; self.max = max }
    public init?(points: [Point2]) {
        guard let first = points.first else { return nil }
        var lo = first, hi = first
        for p in points {
            lo.x = Swift.min(lo.x, p.x); lo.y = Swift.min(lo.y, p.y)
            hi.x = Swift.max(hi.x, p.x); hi.y = Swift.max(hi.y, p.y)
        }
        self.init(min: lo, max: hi)
    }
    public var width: Double { max.x - min.x }
    public var height: Double { max.y - min.y }
    public var center: Point2 { Point2((min.x + max.x) / 2, (min.y + max.y) / 2) }
    public func expanded(by m: Double) -> Bounds2 {
        Bounds2(min: Point2(min.x - m, min.y - m), max: Point2(max.x + m, max.y + m))
    }
    public func union(_ o: Bounds2) -> Bounds2 {
        Bounds2(min: Point2(Swift.min(min.x, o.min.x), Swift.min(min.y, o.min.y)),
                max: Point2(Swift.max(max.x, o.max.x), Swift.max(max.y, o.max.y)))
    }
}

// MARK: - Walls

public extension Wall {
    /// The wall's length, measured along the curve if it is curved.
    var length: Double { arc?.length ?? start.distance(to: end) }
    /// The direction from the wall's start straight to its end.
    var direction: Point2 { (end - start).normalized }
    /// Halfway along the straight line between the wall's ends (see `apex` for the middle of a curved wall).
    var midpoint: Point2 { (start + end) * 0.5 }
    /// The point `distance` metres along the wall from its start (following the curve if it is curved).
    func point(at distance: Double) -> Point2 { arc?.point(at: distance) ?? start + direction * distance }
}

// MARK: - Rooms

public extension Room {
    /// Converts a point from this room's local coordinates to house coordinates.
    func toWorld(_ p: Point2) -> Point2 { p.rotated(by: rotation) + origin }
    /// Converts a point from house coordinates into this room's local coordinates.
    func toLocal(_ p: Point2) -> Point2 { (p - origin).rotated(by: -rotation) }

    /// The average of all wall end points (local coordinates). Used to tell inside from outside.
    var centroid: Point2 {
        let pts = walls.flatMap { [$0.start, $0.end] }
        guard !pts.isEmpty else { return .zero }
        return pts.reduce(.zero, +) * (1 / Double(pts.count))
    }

    /// A unit vector pointing from the wall's interior face AWAY from the room (local coordinates).
    func outwardNormal(of wall: Wall) -> Point2 {
        let n = wall.direction.perpendicular
        // A concave room's centroid can be outside. Follow perimeter winding,
        // accounting for individual scanned walls stored in reverse.
        if let loop = wallLoop() {
            for i in loop.indices {
                let a = loop[i], b = loop[(i + 1) % loop.count]
                let forward = a.distance(to: wall.start) < 0.03 && b.distance(to: wall.end) < 0.03
                let reverse = a.distance(to: wall.end) < 0.03 && b.distance(to: wall.start) < 0.03
                if forward || reverse {
                    return (signedArea(loop) > 0) == forward ? n * -1 : n
                }
            }
        }
        // Unfinished outlines and interior partitions have no perimeter direction.
        return (centroid - wall.midpoint).dot(n) > 0 ? n * -1 : n
    }

    /// The four corners of the wall's footprint on the plan (local coordinates), in order:
    /// interior-start, interior-end, exterior-end, exterior-start.
    /// At outside corners the wall is lengthened a little so neighbouring walls meet without a gap.
    func footprint(of wall: Wall, thickness: Double? = nil) -> [Point2] {
        let t = thickness ?? wall.thickness
        let out = outwardNormal(of: wall) * t
        let ext = cornerExtensions(of: wall)
        let s = wall.start - wall.direction * ext.start
        let e = wall.end + wall.direction * ext.end
        return [s, e, e + out, s + out]
    }

    /// How far to lengthen each end of a wall so that it fills the corner where it meets another wall.
    /// Only convex ("outside") corners need this; at inside corners the walls already overlap.
    func cornerExtensions(of wall: Wall) -> (start: Double, end: Double) {
        func ext(at corner: Point2) -> Double {
            // (The facets of one curved wall share an id, so "not this wall" is checked by its ends too.)
            for other in walls where !(other.id == wall.id && other.start == wall.start && other.end == wall.end) {
                if other.isOpenEdge { continue }        // no wall is built there, so there is no corner to fill
                let far: Point2
                if other.start.distance(to: corner) < 0.02 { far = other.end }
                else if other.end.distance(to: corner) < 0.02 { far = other.start }
                else { continue }
                // If the neighbouring wall heads toward the INSIDE of this wall, the corner is convex.
                let side = (far - corner).dot(outwardNormal(of: wall))
                if side < -0.001, other.id == wall.id {
                    // The next facet of the same curved wall turns only a few degrees, so just the thin
                    // wedge between the two needs filling: thickness × tan(half the turn).
                    let awayFromCorner = corner.distance(to: wall.start) < 0.02 ? wall.direction : wall.direction * -1
                    let between = acos(max(-1, min(1, awayFromCorner.dot((far - corner).normalized))))
                    return other.thickness * tan((.pi - between) / 2)
                }
                if side < -0.01 { return other.thickness }
            }
            return 0
        }
        return (ext(at: wall.start), ext(at: wall.end))
    }

    /// The room's floor outline (local coordinates). Follows the walls corner to corner when
    /// they form a closed loop; otherwise falls back to a simple hull around all wall ends.
    var floorPolygon: [Point2] {
        let room = faceted          // so the floor follows curved walls round
        if let loop = room.wallLoop() { return loop }
        return convexHull(room.walls.flatMap { [$0.start, $0.end] })
    }

    /// The fallback convex hull can have the same corner count as an open chain.
    var hasClosedPerimeter: Bool { wallLoop() != nil }

    /// Tries to walk the walls end-to-end into one closed loop of corner points.
    private func wallLoop() -> [Point2]? {
        guard walls.count >= 3 else { return nil }
        // Usually the walk succeeds from the first wall. If that wall is a free-standing partition
        // (not part of the outline), try starting from each of the others in turn.
        for startIndex in walls.indices {
            if let loop = wallLoop(startingAt: startIndex) { return loop }
        }
        return nil
    }

    /// One attempt at the walk above, beginning with the wall at `startIndex`.
    private func wallLoop(startingAt startIndex: Int) -> [Point2]? {
        var remaining = walls
        let first = remaining.remove(at: startIndex)
        var loop = [first.start, first.end]
        while !remaining.isEmpty {
            let tail = loop[loop.count - 1]
            if let i = remaining.firstIndex(where: { $0.start.distance(to: tail) < 0.03 }) {
                loop.append(remaining.remove(at: i).end)
            } else if let i = remaining.firstIndex(where: { $0.end.distance(to: tail) < 0.03 }) {
                loop.append(remaining.remove(at: i).start)
            } else {
                break   // a gap: these walls do not chain any further
            }
            if loop.count > 3, loop[loop.count - 1].distance(to: loop[0]) < 0.03 {
                loop.removeLast()
                // Free-standing extra walls are fine; the loop we found is the floor.
                return loop.count >= 3 ? loop : nil
            }
        }
        return nil
    }

    /// Floor area in square metres.
    var area: Double { abs(signedArea(floorPolygon)) }

    /// The rectangle surrounding the room in house coordinates (including wall thickness).
    var worldBounds: Bounds2? {
        var pts: [Point2] = []
        let room = faceted
        for w in room.walls { pts += room.footprint(of: w).map(toWorld) }
        pts += furniture.map { toWorld($0.position) }
        return Bounds2(points: pts)
    }
}

/// Twice-the-triangle "shoelace" formula. Positive or negative depending on winding direction.
public func signedArea(_ poly: [Point2]) -> Double {
    guard poly.count >= 3 else { return 0 }
    var sum = 0.0
    for i in poly.indices {
        let a = poly[i], b = poly[(i + 1) % poly.count]
        sum += a.cross(b)
    }
    return sum / 2
}

/// The smallest convex outline that contains all the points (Andrew's monotone chain algorithm).
public func convexHull(_ points: [Point2]) -> [Point2] {
    let pts = Array(Set(points)).sorted { $0.x == $1.x ? $0.y < $1.y : $0.x < $1.x }
    guard pts.count >= 3 else { return pts }
    var hull: [Point2] = []
    for pass in 0..<2 {
        let start = hull.count
        for p in (pass == 0 ? pts : pts.reversed()) {
            while hull.count >= start + 2,
                  (hull[hull.count - 1] - hull[hull.count - 2]).cross(p - hull[hull.count - 1]) <= 0 {
                hull.removeLast()
            }
            hull.append(p)
        }
        hull.removeLast()
    }
    return hull
}

/// Cuts a polygon into triangles ("ear clipping") so it can be drawn as a 3D floor.
/// Returns indexes into `poly`, three per triangle.
public func triangulate(_ poly: [Point2]) -> [Int] {
    guard poly.count >= 3 else { return [] }
    var idx = Array(poly.indices)
    if signedArea(poly) < 0 { idx.reverse() }   // make the winding consistent
    var result: [Int] = []
    func inside(_ p: Point2, _ a: Point2, _ b: Point2, _ c: Point2) -> Bool {
        let d1 = (b - a).cross(p - a), d2 = (c - b).cross(p - b), d3 = (a - c).cross(p - c)
        return d1 >= 0 && d2 >= 0 && d3 >= 0
    }
    var guardCount = 0
    while idx.count > 3 && guardCount < 10_000 {
        guardCount += 1
        var clipped = false
        for i in idx.indices {
            let ia = idx[(i + idx.count - 1) % idx.count], ib = idx[i], ic = idx[(i + 1) % idx.count]
            let a = poly[ia], b = poly[ib], c = poly[ic]
            guard (b - a).cross(c - b) > 1e-12 else { continue }           // reflex corner: not an ear
            let blocked = idx.contains { j in
                j != ia && j != ib && j != ic && inside(poly[j], a, b, c)
            }
            if blocked { continue }
            result += [ia, ib, ic]
            idx.remove(at: i)
            clipped = true
            break
        }
        if !clipped { break }   // degenerate shape; stop rather than loop forever
    }
    if idx.count == 3 { result += idx }
    return result
}

/// Cuts a polygon into triangles like `triangulate`, but leaving holes in it (a stairwell in a floor).
/// Each hole must be a shape with no dents, such as a rectangle. Returns the corner points, three per triangle.
public func triangles(of poly: [Point2], cuttingOut holes: [[Point2]]) -> [Point2] {
    let indexes = triangulate(poly)
    var pieces: [[Point2]] = stride(from: 0, to: indexes.count, by: 3).map { [poly[indexes[$0]], poly[indexes[$0 + 1]], poly[indexes[$0 + 2]]] }

    /// Keeps the part of a dent-free shape that lies on one side of the line from a to b
    /// (the left side when `left` is true). This is the classic "Sutherland–Hodgman" clipping step.
    func clip(_ shape: [Point2], _ a: Point2, _ b: Point2, left: Bool) -> [Point2] {
        func side(_ p: Point2) -> Double { (b - a).cross(p - a) * (left ? 1 : -1) }
        var result: [Point2] = []
        for i in shape.indices {
            let p = shape[i], q = shape[(i + 1) % shape.count]
            let sp = side(p), sq = side(q)
            if sp >= 0 { result.append(p) }
            if (sp > 0 && sq < 0) || (sp < 0 && sq > 0) { result.append(p + (q - p) * (sp / (sp - sq))) }   // where the edge crosses the line
        }
        return result
    }

    for var hole in holes where hole.count >= 3 {
        if signedArea(hole) < 0 { hole.reverse() }       // go round anticlockwise, so "inside the hole" is to the left of every edge
        var kept: [[Point2]] = []
        for piece in pieces {
            // Walk round the hole's edges. Whatever is outside an edge is outside the hole, so keep it;
            // carry on with the rest. Whatever is left after the last edge is inside the hole and is dropped.
            var rest = piece
            for i in hole.indices {
                let a = hole[i], b = hole[(i + 1) % hole.count]
                let outside = clip(rest, a, b, left: false)
                if outside.count >= 3, abs(signedArea(outside)) > 1e-9 { kept.append(outside) }
                rest = clip(rest, a, b, left: true)
                if rest.count < 3 { break }
            }
        }
        pieces = kept
    }
    // Each piece has no dents, so a "fan" from its first corner cuts it into triangles.
    var result: [Point2] = []
    for piece in pieces where piece.count >= 3 {
        for i in 1..<(piece.count - 1) { result += [piece[0], piece[i], piece[i + 1]] }
    }
    return result
}

/// True when the point is inside the polygon (ray-casting test).
public func polygonContains(_ poly: [Point2], _ p: Point2) -> Bool {
    var inside = false
    var j = poly.count - 1
    for i in poly.indices {
        let a = poly[i], b = poly[j]
        if (a.y > p.y) != (b.y > p.y), p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x {
            inside.toggle()
        }
        j = i
    }
    return inside
}

/// Shortest distance from a point to a line segment.
public func distance(from p: Point2, toSegment a: Point2, _ b: Point2) -> Double {
    let ab = b - a
    let len2 = ab.dot(ab)
    guard len2 > 1e-12 else { return p.distance(to: a) }
    let t = Swift.min(1, Swift.max(0, (p - a).dot(ab) / len2))
    return p.distance(to: a + ab * t)
}

// MARK: - Shared walls

/// Identifies one wall inside a floor.
public struct WallRef: Hashable, Sendable {
    public var roomID: UUID
    public var wallID: UUID
    public init(roomID: UUID, wallID: UUID) { self.roomID = roomID; self.wallID = wallID }
}

/// Two walls from neighbouring rooms that are really the two faces of one physical wall.
public struct SharedWall: Sendable {
    public var a: WallRef
    public var b: WallRef
    /// Distance between the two interior faces (the real wall thickness).
    public var gap: Double
}

public extension Floor {
    /// Finds pairs of walls, from different rooms, that run back-to-back: parallel, overlapping
    /// along their length, and no further apart than a wall's thickness.
    func sharedWalls() -> [SharedWall] {
        var result: [SharedWall] = []
        for i in rooms.indices {
            for j in rooms.indices where j > i {
                let ra = rooms[i], rb = rooms[j]
                for wa in ra.walls where !wa.isCurved && !wa.isOpenEdge && wa.railing != true {       // (a curved wall or an open edge is never shared)
                    let a0 = ra.toWorld(wa.start), a1 = ra.toWorld(wa.end)
                    let dir = (a1 - a0).normalized
                    let outA = ra.outwardNormal(of: wa).rotated(by: ra.rotation)
                    for wb in rb.walls where !wb.isCurved && !wb.isOpenEdge && wb.railing != true {
                        let b0 = rb.toWorld(wb.start), b1 = rb.toWorld(wb.end)
                        guard abs((b1 - b0).normalized.cross(dir)) < 0.05 else { continue }   // not parallel
                        // How far B's face sits beyond A's face, measured outward from room A.
                        let gap = (b0 - a0).dot(outA)
                        let limit = Swift.max(wa.thickness, wb.thickness) + 0.08
                        guard gap > -0.03, gap < limit else { continue }
                        // B's outward side must face back toward A.
                        let outB = rb.outwardNormal(of: wb).rotated(by: rb.rotation)
                        guard outB.dot(outA) < -0.9 else { continue }
                        // They must overlap along their length by a useful amount.
                        let lenA = wa.length
                        let t0 = (b0 - a0).dot(dir), t1 = (b1 - a0).dot(dir)
                        let overlap = Swift.min(lenA, Swift.max(t0, t1)) - Swift.max(0, Swift.min(t0, t1))
                        guard overlap > 0.2 else { continue }
                        result.append(SharedWall(a: WallRef(roomID: ra.id, wallID: wa.id),
                                                 b: WallRef(roomID: rb.id, wallID: wb.id),
                                                 gap: Swift.max(0, gap)))
                    }
                }
            }
        }
        return result
    }

    /// The rectangle surrounding every room on this floor.
    var worldBounds: Bounds2? {
        rooms.compactMap(\.worldBounds).reduce(nil) { acc, b in acc?.union(b) ?? b }
    }
}
