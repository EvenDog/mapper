// Floors.swift
// Everything about a house having more than one floor: working out which floor a view shows,
// adding and deleting floors, and (because it is also about a room's structure) splitting a
// wall in two so a new corner can be pulled out of it.

import Foundation

public extension HouseProject {

    // MARK: Which floor?

    /// The position in `floors` of the floor a view shows. A room view shows the floor its room is on.
    func floorIndex(for scope: ViewScope) -> Int {
        switch scope {
        case .wholeHouse: return 0
        case .floor(let id): return floors.firstIndex { $0.id == id } ?? 0
        case .room(let id): return roomPath(id)?.floor ?? 0
        }
    }

    /// The floor a view shows.
    func floor(for scope: ViewScope) -> Floor? {
        let index = floorIndex(for: scope)
        return floors.indices.contains(index) ? floors[index] : nil
    }

    /// The rooms a view shows: every room on its floor, or just the one room.
    func rooms(in scope: ViewScope) -> [Room] {
        if case .room(let id) = scope { return room(id).map { [$0] } ?? [] }
        return floor(for: scope)?.rooms ?? []
    }

    /// The "show this whole floor" scope for a floor. The first floor uses `.wholeHouse` (as houses
    /// with one floor always have); the others are named by their id.
    func scope(forFloor index: Int) -> ViewScope {
        index > 0 && floors.indices.contains(index) ? .floor(floors[index].id) : .wholeHouse
    }

    /// A readable name for what a view shows: the floor's name or the room's name.
    func name(of scope: ViewScope) -> String {
        if case .room(let id) = scope { return room(id)?.name ?? "Room" }
        return floor(for: scope)?.name ?? "Floor"
    }

    // MARK: Adding and deleting floors

    /// Adds a floor above the others and returns its position. With `copyingLayoutOf`, the new floor
    /// starts with a copy of that floor's rooms as bare walls: no doors, windows, furniture, zones or
    /// devices, ready to be rearranged. Without it the floor starts empty.
    @discardableResult
    mutating func addFloor(name: String, copyingLayoutOf source: Int? = nil) -> Int {
        var floor = Floor(name: name)
        floor.level = (floors.map(\.level).max() ?? -1) + 1
        let tallest = floors.last?.rooms.flatMap(\.walls).map(\.height).max() ?? 2.44
        floor.elevation = (floors.last?.elevation ?? 0) + tallest + 0.3       // 0.3 m for the floor structure between storeys
        if let source, floors.indices.contains(source) {
            floor.rooms = floors[source].rooms.map { original in
                var room = Room(name: original.name)
                room.origin = original.origin; room.rotation = original.rotation
                room.flooring = original.flooring
                room.walls = original.walls.map { wall in
                    var copy = Wall(start: wall.start, end: wall.end)
                    copy.height = wall.height; copy.thickness = wall.thickness
                    copy.interiorColor = wall.interiorColor; copy.exteriorColor = wall.exteriorColor
                    return copy
                }
                return room
            }
        }
        floors.append(floor)
        return floors.count - 1
    }

    /// Deletes a floor with its rooms, the devices in them, and the dashboard views that showed it.
    /// The last remaining floor can't be deleted.
    mutating func deleteFloor(_ index: Int) {
        guard floors.count > 1, floors.indices.contains(index) else { return }
        let doomed = floors[index]
        let roomIDs = Set(doomed.rooms.map(\.id))
        // Work out what goes BEFORE the floor is removed, while each view's floor can still be looked up.
        // (Swift won't let a list be searched and changed in the same statement, hence the two steps.)
        let doomedViews = Set(views.filter { floorIndex(for: $0.scope) == index }.map(\.id))
        let doomedDevices = Set(devices.filter { deviceRoomID($0).map(roomIDs.contains) ?? false }.map(\.id))
        views.removeAll { doomedViews.contains($0.id) }
        devices.removeAll { doomedDevices.contains($0.id) }
        floors.remove(at: index)
        // If the first floor went, the floor now in first place is shown by `.wholeHouse` from here on.
        if index == 0, let first = floors.first {
            for i in views.indices where views[i].scope == .floor(first.id) { views[i].scope = .wholeHouse }
        }
    }

    // MARK: Splitting a wall

    /// Splits a wall in two at `offset` metres from its start, so there is a new corner there that can
    /// be dragged to put a jog or a bay in the room. Doors and windows stay on whichever half they are in.
    /// Returns the id of the new second half, or nil if the spot is too near an end or inside a door or window.
    @discardableResult
    mutating func splitWall(_ wallID: UUID, at offset: Double) -> UUID? {
        guard let loc = wallLocation(wallID) else { return nil }
        let wall = floors[loc.path.floor].rooms[loc.path.room].walls[loc.wall]
        guard offset > 0.1, offset < wall.length - 0.1 else { return nil }
        // A split can't land in the middle of a door or window (5 cm of wall is kept either side of each).
        guard !wall.openings.contains(where: { abs(offset - $0.offset) < $0.width / 2 + 0.05 }) else { return nil }
        let corner = wall.point(at: offset)

        var first = wall, second = wall
        second.id = UUID()
        first.end = corner
        second.start = corner
        first.openings = wall.openings.filter { $0.offset < offset }
        // Distances on the second half are measured from the new corner.
        second.openings = wall.openings.filter { $0.offset > offset }.map { var o = $0; o.offset -= offset; return o }

        floors[loc.path.floor].rooms[loc.path.room].walls[loc.wall] = first
        floors[loc.path.floor].rooms[loc.path.room].walls.insert(second, at: loc.wall + 1)
        // A dashboard view that hid the original wall should hide both halves.
        for i in views.indices where views[i].hiddenWallIDs.contains(wallID) { views[i].hiddenWallIDs.insert(second.id) }
        return second.id
    }
}

public extension HouseProject {

    // MARK: Curving a wall

    /// Bends a straight wall into a curve. Walls are always straight in Mapper, so the curve is made of
    /// several short walls following an arc. `bulge` is how far the middle of the wall moves, in metres:
    /// positive bows it out of the room, negative into it. Returns false, changing nothing, if the wall
    /// has doors or windows (they need a straight wall), is too short, or the bulge is more than a half circle.
    @discardableResult
    mutating func curveWall(_ wallID: UUID, bulge: Double, segments: Int = 8) -> Bool {
        guard let loc = wallLocation(wallID) else { return false }
        let room = floors[loc.path.floor].rooms[loc.path.room]
        let wall = room.walls[loc.wall]
        let chord = wall.length
        guard wall.openings.isEmpty, chord > 0.6, segments >= 2, abs(bulge) >= 0.02, abs(bulge) <= chord / 2 else { return false }

        // The arc is part of a circle through both ends of the wall and the bulged middle point.
        // Its radius follows from the chord (the straight wall) and the bulge.
        let out = room.outwardNormal(of: wall) * (bulge > 0 ? 1 : -1), depth = abs(bulge)
        let radius = (chord * chord / 4 + depth * depth) / (2 * depth)
        let centre = wall.midpoint - out * (radius - depth)
        let startAngle = atan2(wall.start.y - centre.y, wall.start.x - centre.x)
        var sweep = atan2(wall.end.y - centre.y, wall.end.x - centre.x) - startAngle
        // Go the short way round (the long way would be the rest of the circle).
        if sweep > .pi { sweep -= 2 * .pi } else if sweep < -.pi { sweep += 2 * .pi }

        // The corners along the arc: the wall's own two ends, with new ones in between.
        var corners = [wall.start]
        for i in 1..<segments {
            let angle = startAngle + sweep * Double(i) / Double(segments)
            corners.append(Point2(centre.x + radius * cos(angle), centre.y + radius * sin(angle)))
        }
        corners.append(wall.end)

        var pieces: [Wall] = []
        for i in 0..<segments {
            var piece = wall
            if i > 0 { piece.id = UUID() }          // the first piece keeps the original wall's id
            piece.start = corners[i]; piece.end = corners[i + 1]
            pieces.append(piece)
        }
        floors[loc.path.floor].rooms[loc.path.room].walls.replaceSubrange(loc.wall...loc.wall, with: pieces)
        // A dashboard view that hid the straight wall should hide the whole curve.
        for i in views.indices where views[i].hiddenWallIDs.contains(wallID) { views[i].hiddenWallIDs.formUnion(pieces.map(\.id)) }
        return true
    }
}

public extension ViewScope {
    /// The room a single-room scope names.
    var roomID: UUID? { if case .room(let id) = self { id } else { nil } }
}
