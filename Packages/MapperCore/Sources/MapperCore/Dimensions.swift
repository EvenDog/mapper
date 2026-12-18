// Dimensions.swift
// "Editable dimensions": the measurement lines the plan shows for whatever is selected.
// Each one knows what it measures, so typing a new number can move the right thing —
// the wall, the door, or the piece of furniture.

import Foundation

/// What a dimension measures, and therefore what moves when its number is changed.
public enum DimensionTarget: Equatable, Sendable {
    case wallLength(UUID)
    /// The gap between a piece of furniture and the nearest wall in one direction
    /// (0 = toward −x, 1 = +x, 2 = −y, 3 = +y, in the room's own coordinates).
    case furnitureClearance(UUID, direction: Int)
    /// From the start of the wall to the near edge of a door or window.
    case openingFromStart(UUID)
    /// From the far edge of a door or window to the end of the wall.
    case openingFromEnd(UUID)
    case openingWidth(UUID)
}

/// One measurement line. `from` and `to` are in house coordinates (metres).
public struct EditableDimension: Equatable, Sendable {
    public var target: DimensionTarget
    public var from: Point2
    public var to: Point2
    public var value: Double
    /// Which way to shift the line on screen so it doesn't sit on top of what it measures
    /// (a direction in house coordinates; zero = draw it in place).
    public var displayShift: Point2 = .zero
}

public extension HouseProject {

    /// The gaps between a piece of furniture and the walls around it: left, right, back and front.
    /// A direction is left out when no wall lies that way (an open side of the room).
    func furnitureDimensions(_ furnitureID: UUID) -> [EditableDimension] {
        guard let loc = furnitureLocation(furnitureID) else { return [] }
        let room = floors[loc.path.floor].rooms[loc.path.room], item = room.furniture[loc.index]
        return (0..<4).compactMap { direction in
            guard let gap = clearance(of: item, in: room, direction: direction) else { return nil }
            return EditableDimension(target: .furnitureClearance(furnitureID, direction: direction),
                                     from: room.toWorld(gap.edge), to: room.toWorld(gap.edge + gap.toward * gap.distance),
                                     value: gap.distance)
        }
    }

    /// For a door or window: wall start → near edge, its width, and far edge → wall end.
    func openingDimensions(_ openingID: UUID) -> [EditableDimension] {
        guard let loc = openingLocation(openingID) else { return [] }
        let room = floors[loc.path.floor].rooms[loc.path.room], wall = room.walls[loc.wall], opening = wall.openings[loc.opening]
        let near = opening.offset - opening.width / 2, far = opening.offset + opening.width / 2
        let inward = room.toWorld(wall.start - room.outwardNormal(of: wall)) - room.toWorld(wall.start)   // into the room
        func point(_ along: Double) -> Point2 { room.toWorld(wall.point(at: along)) }
        return [
            EditableDimension(target: .openingFromStart(openingID), from: point(0), to: point(near), value: near, displayShift: inward),
            EditableDimension(target: .openingWidth(openingID), from: point(near), to: point(far), value: opening.width, displayShift: inward),
            EditableDimension(target: .openingFromEnd(openingID), from: point(far), to: point(wall.length), value: wall.length - far, displayShift: inward),
        ].filter { $0.value > 0.001 || $0.target == .openingWidth(openingID) }
    }

    /// Applies a typed-in number to whatever the dimension measures.
    mutating func setDimension(_ target: DimensionTarget, to value: Double) {
        guard value.isFinite, value >= 0 else { return }
        switch target {
        case .wallLength(let id):
            setWallLength(id, to: value)
        case .furnitureClearance(let id, let direction):
            guard let loc = furnitureLocation(id) else { return }
            let room = floors[loc.path.floor].rooms[loc.path.room]
            guard let gap = clearance(of: room.furniture[loc.index], in: room, direction: direction) else { return }
            // Slide the furniture toward (or away from) that wall until the gap is the requested size.
            updateFurniture(id) { $0.position = $0.position + gap.toward * (gap.distance - value) }
        case .openingFromStart(let id):
            updateOpening(id) { $0.offset = value + $0.width / 2 }
        case .openingFromEnd(let id):
            guard let loc = openingLocation(id) else { return }
            let length = floors[loc.path.floor].rooms[loc.path.room].walls[loc.wall].length
            updateOpening(id) { $0.offset = length - value - $0.width / 2 }
        case .openingWidth(let id):
            updateOpening(id) { $0.width = max(0.2, value) }
        }
    }

    /// Measures from one side of a piece of furniture straight out to the first wall it meets.
    /// Everything here is in the room's own coordinates. Returns nil if there is no wall that way.
    private func clearance(of item: Furniture, in room: Room, direction: Int) -> (edge: Point2, toward: Point2, distance: Double)? {
        let toward = [Point2(-1, 0), Point2(1, 0), Point2(0, -1), Point2(0, 1)][direction]
        // Half the size of the upright box that just contains the (possibly rotated) furniture.
        let c = abs(cos(item.rotation)), s = abs(sin(item.rotation))
        let halfX = (c * item.size.width + s * item.size.depth) / 2, halfY = (s * item.size.width + c * item.size.depth) / 2
        let edge = item.position + Point2(toward.x * halfX, toward.y * halfY)
        let side = toward.perpendicular
        let span = direction < 2 ? halfY : halfX
        var nearest: (edge: Point2, toward: Point2, distance: Double)?
        for wall in room.walls {
            // Clip the wall to the strip swept by the entire bounding-box edge.
            let along = wall.end - wall.start
            let run = along.dot(side)
            let start = (wall.start - edge).dot(side)
            let lo: Double, hi: Double
            if abs(run) < 1e-9 {
                // A parallel stub inside the strip can hit the furniture head-on.
                guard abs(start) < span - 1e-9 else { continue }
                lo = 0
                hi = 1
            } else {
                let a = (-span - start) / run, b = (span - start) / run
                lo = max(0, min(a, b))
                hi = min(1, max(a, b))
                guard (hi - lo) * abs(run) > 1e-9 else { continue }
            }
            let first = (wall.start + along * lo - edge).dot(toward)
            let last = (wall.start + along * hi - edge).dot(toward)
            guard max(first, last) >= -1e-6 else { continue }
            let distance = max(0, min(first, last))
            guard distance < (nearest?.distance ?? .infinity) else { continue }
            let u: Double
            if abs(run) < 1e-9 { u = 0 }
            else if abs(last - first) < 1e-9 { u = min(hi, max(lo, -start / run)) }
            else { u = lo + (hi - lo) * (distance - first) / (last - first) }
            nearest = (edge + side * (start + run * u), toward, distance)
        }
        return nearest
    }

    /// A closed outline needs nonzero area and no crossings, touches or doubled-back edges.
    private func isSimpleOutline(_ points: [Point2]) -> Bool {
        guard abs(signedArea(points)) > 1e-8 else { return false }
        let count = points.count
        for i in points.indices {
            let a = points[i], b = points[(i + 1) % count]
            // Wall chaining treats endpoints within 3 cm as the same corner.
            guard !points.dropFirst(i + 1).contains(where: { $0.distance(to: a) < 0.03 }) else { return false }
            let next = points[(i + 2) % count]
            if abs((b - a).cross(next - b)) < 1e-9 && (b - a).dot(next - b) < 0 { return false }
            for j in points.indices where j > i + 1 && !(i == 0 && j == count - 1) {
                let c = points[j], d = points[(j + 1) % count]
                if distance(from: c, toSegment: a, b) < 1e-8 || distance(from: d, toSegment: a, b) < 1e-8 ||
                    distance(from: a, toSegment: c, d) < 1e-8 || distance(from: b, toSegment: c, d) < 1e-8 { return false }
                if (b - a).cross(c - a) * (b - a).cross(d - a) < 0 &&
                    (d - c).cross(a - c) * (d - c).cross(b - c) < 0 { return false }
            }
        }
        return true
    }

    /// Builds a room from points drawn one after another (house coordinates).
    /// - `closed` true: the last point joins back to the first, making a complete room.
    /// - `closed` false: the walls stay open-ended. If `joining` names a room they are added to it
    ///   (for example a partition inside a room); otherwise they become a new, unfinished room.
    /// Returns the id of the room the walls ended up in, or nil if there was nothing worth adding.
    @discardableResult
    mutating func addWalls(along points: [Point2], closed: Bool, joining roomID: UUID? = nil, floor: Int = 0) -> UUID? {
        // Drop points that sit on top of the previous one (a double click leaves two in the same place).
        var path: [Point2] = []
        for p in points where path.last.map({ $0.distance(to: p) > 0.02 }) ?? true { path.append(p) }
        if closed, path.count > 1, path[0].distance(to: path[path.count - 1]) <= 0.02 { path.removeLast() }
        guard path.count >= (closed ? 3 : 2) else { return nil }

        if closed && !isSimpleOutline(path) { return nil }

        if !closed, let roomID, let existing = room(roomID) {
            for i in 0..<(path.count - 1) {
                addWall(toRoom: roomID, start: existing.toLocal(path[i]), end: existing.toLocal(path[i + 1]))
            }
            return roomID
        }
        var room = Room(name: "Room \(allRooms.count + 1)")
        room.origin = path.reduce(.zero, +) * (1 / Double(path.count))      // the middle of the drawn points
        let last = closed ? path.count : path.count - 1
        room.walls = (0..<last).map { Wall(start: path[$0] - room.origin, end: path[($0 + 1) % path.count] - room.origin) }
        floors[floor].rooms.append(room)
        return room.id
    }
}
