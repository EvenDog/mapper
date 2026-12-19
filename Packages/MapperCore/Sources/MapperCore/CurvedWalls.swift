// CurvedWalls.swift
// Walls that bend. A curved wall is still ONE wall with a start and an end; its `bulge` says how far
// the middle is pushed sideways, which makes it part of a circle (an "arc"). This file holds the
// arc maths and turns a curved wall into short straight "facets" for drawing, so the 2D and 3D
// drawing code (which only understands straight walls) can draw it, doors and windows included.

import Foundation

/// The part of a circle that a curved wall follows.
public struct WallArc: Sendable {
    public var centre: Point2
    public var radius: Double
    /// The angle (radians, measured from the circle's centre) where the wall starts.
    public var startAngle: Double
    /// How far round the circle the wall goes from start to end. Negative means the other way round.
    public var sweep: Double

    /// The length of the wall measured along the curve.
    public var length: Double { radius * abs(sweep) }

    /// The point `distance` metres along the curve from its start.
    public func point(at distance: Double) -> Point2 {
        let angle = startAngle + sweep * (length > 0 ? distance / length : 0)
        return Point2(centre.x + radius * cos(angle), centre.y + radius * sin(angle))
    }

    /// How far along the curve the spot nearest to `p` is (never before the start or past the end).
    public func offset(nearest p: Point2) -> Double {
        // The angle of p round the circle, measured from the start in the direction the wall goes, 0 to a full turn.
        var turn = (atan2(p.y - centre.y, p.x - centre.x) - startAngle) * (sweep < 0 ? -1 : 1)
        turn = turn.truncatingRemainder(dividingBy: 2 * .pi)
        if turn < 0 { turn += 2 * .pi }
        let span = abs(sweep)
        if turn <= span { return radius * turn }
        // Beyond the wall: whichever end is nearer.
        return turn - span < 2 * .pi - turn ? length : 0
    }
}

public extension Wall {
    /// The straight-line distance between the wall's two ends.
    var chordLength: Double { start.distance(to: end) }

    /// The curve this wall follows, or nil for a straight wall.
    /// A wall can bend as far as a half circle; a bigger `bulge` than that is treated as a half circle.
    var arc: WallArc? {
        let chord = chordLength
        guard let bulge, chord > 0.05 else { return nil }
        let depth = min(abs(bulge), chord / 2)
        guard depth >= 0.01 else { return nil }
        let side = direction.perpendicular * (bulge > 0 ? 1 : -1)      // the way the middle is pushed
        // A circle through both ends and the pushed-out middle point has this radius.
        let radius = (chord * chord / 4 + depth * depth) / (2 * depth)
        let top = midpoint + side * depth
        let centre = top - side * radius
        let startAngle = atan2(start.y - centre.y, start.x - centre.x)
        // From the start to the middle is never more than a quarter turn, so going the short way is right.
        var half = atan2(top.y - centre.y, top.x - centre.x) - startAngle
        if half > .pi { half -= 2 * .pi } else if half < -.pi { half += 2 * .pi }
        return WallArc(centre: centre, radius: radius, startAngle: startAngle, sweep: half * 2)
    }

    var isCurved: Bool { arc != nil }

    /// The middle of the wall: on the curve for a curved wall.
    var apex: Point2 { arc.map { $0.point(at: $0.length / 2) } ?? midpoint }

    /// How far along the wall the spot nearest to `p` is. For a straight wall this can be negative or
    /// more than the wall's length when `p` is off either end; on a curve it stops at the ends.
    func offset(along p: Point2) -> Double {
        arc?.offset(nearest: p) ?? (p - start).dot(direction)
    }

    /// The shortest distance from `p` to the wall's room-side line.
    func distance(to p: Point2) -> Double {
        guard let arc else { return MapperCore.distance(from: p, toSegment: start, end) }
        return p.distance(to: arc.point(at: arc.offset(nearest: p)))
    }

    /// A curved wall as a row of short straight walls, for drawing. A straight wall is returned as it is.
    /// Each door or window gets one flat piece exactly its own width (doors and windows are flat, even in
    /// a curved wall); the wall in between is cut into pieces that each turn at most 7.5 degrees.
    /// Every piece keeps this wall's id, colours and height.
    func facets() -> [Wall] {
        guard let arc else { return [self] }
        let total = arc.length
        var pieces: [Wall] = []

        func piece(_ from: Double, _ to: Double, holding opening: Opening? = nil) {
            var facet = self
            facet.bulge = nil
            facet.start = arc.point(at: from); facet.end = arc.point(at: to)
            facet.openings = []
            if var opening {
                opening.width = facet.chordLength; opening.offset = opening.width / 2
                facet.openings = [opening]
            }
            pieces.append(facet)
        }
        func plain(_ from: Double, _ to: Double) {
            guard to - from > 0.0005 else { return }
            let turn = abs(arc.sweep) * (to - from) / total
            let count = max(1, Int((turn / (7.5 * .pi / 180)).rounded(.up)))
            for i in 0..<count {
                piece(from + (to - from) * Double(i) / Double(count), from + (to - from) * Double(i + 1) / Double(count))
            }
        }

        var cursor = 0.0
        for opening in openings.sorted(by: { $0.offset < $1.offset }) {
            var from = max(cursor, opening.offset - opening.width / 2), to = min(total, opening.offset + opening.width / 2)
            // Don't leave a sliver of wall thinner than 4 cm beside a door: let the door's piece take it.
            if from - cursor < 0.04 { from = cursor }
            if total - to < 0.04 { to = total }
            guard to - from > 0.05 else { continue }
            plain(cursor, from)
            piece(from, to, holding: opening)
            cursor = to
        }
        plain(cursor, total)
        // The first and last pieces meet the neighbouring walls exactly.
        if !pieces.isEmpty { pieces[0].start = start; pieces[pieces.count - 1].end = end }
        return pieces
    }
}

public extension Room {
    /// This room with every curved wall replaced by its straight facets (see `Wall.facets`).
    /// Only for drawing and measuring: the facets of one wall all share that wall's id.
    var faceted: Room {
        guard walls.contains(where: \.isCurved) else { return self }
        var room = self
        room.walls = walls.flatMap { $0.facets() }
        return room
    }

    /// How far a wall's middle bows OUT of the room, in metres (negative = into the room, 0 = straight).
    func outwardBulge(of wall: Wall) -> Double {
        guard let bulge = wall.bulge, wall.isCurved else { return 0 }
        let depth = min(abs(bulge), wall.chordLength / 2) * (bulge > 0 ? 1 : -1)
        return outwardNormal(of: wall).dot(wall.direction.perpendicular) > 0 ? depth : -depth
    }
}
