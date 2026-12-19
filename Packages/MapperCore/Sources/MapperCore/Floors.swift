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

    /// The rooms a view shows: every room on its floor, or just the one room (with its closets).
    func rooms(in scope: ViewScope) -> [Room] {
        (floor(for: scope)?.rooms ?? []).filter { scopeShows(scope, $0) }
    }

    /// Whether a view shows a room. A single-room view shows that room and the closets that belong to it.
    func scopeShows(_ scope: ViewScope, _ room: Room) -> Bool {
        if case .room(let id) = scope { return room.id == id || room.parentRoomID == id }
        return true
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
            var newID: [UUID: UUID] = [:]        // each copied room's id, by the id of the room it was copied from
            floor.rooms = floors[source].rooms.map { original in
                var room = Room(name: original.name)
                newID[original.id] = room.id
                room.parentRoomID = original.parentRoomID
                room.origin = original.origin; room.rotation = original.rotation
                room.flooring = original.flooring
                room.walls = original.walls.map { wall in
                    var copy = Wall(start: wall.start, end: wall.end)
                    copy.height = wall.height; copy.thickness = wall.thickness
                    copy.interiorColor = wall.interiorColor; copy.exteriorColor = wall.exteriorColor
                    copy.openEdge = wall.openEdge
                    return copy
                }
                return room
            }
            // Closets on the new floor belong to the copies of their rooms, not to the originals.
            for i in floor.rooms.indices { floor.rooms[i].parentRoomID = floor.rooms[i].parentRoomID.flatMap { newID[$0] } }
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

    // MARK: Stairs between floors

    /// The staircases on one floor that are tall enough to reach the floor above (short steps and ramps are not),
    /// each with the room it belongs to.
    func stairsReachingUp(fromFloor index: Int) -> [(room: Room, item: Furniture)] {
        guard floors.indices.contains(index) else { return [] }
        return floors[index].rooms.flatMap { room in
            room.furniture.filter { FurnitureCatalog.item($0.kind).isStairs && $0.size.height > 1.5 }.map { (room, $0) }
        }
    }

    /// The outline of each of those staircases on the plan, in house coordinates: the opening it needs
    /// in the floor above (and in the ceiling of its own floor).
    func stairOpenings(fromFloor index: Int) -> [[Point2]] {
        stairsReachingUp(fromFloor: index).map { room, item in
            let w = item.size.width / 2, d = item.size.depth / 2
            return [Point2(-w, -d), Point2(w, -d), Point2(w, d), Point2(-w, d)].map {
                room.toWorld(item.position + $0.rotated(by: item.rotation))
            }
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
        guard wall.geometryLocked != true, offset > 0.1, offset < wall.length - 0.1 else { return nil }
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
        if let arc = wall.arc {
            // Each half of a curved wall is a shorter piece of the same circle, so it bulges less:
            // a piece `length` long round a circle of this radius rises radius × (1 − cos(half its angle)).
            func rise(_ length: Double) -> Double { arc.radius * (1 - cos(length / arc.radius / 2)) }
            let side = (wall.bulge ?? 0) > 0 ? 1.0 : -1.0
            first.bulge = side * rise(offset)
            second.bulge = side * rise(wall.length - offset)
        }

        floors[loc.path.floor].rooms[loc.path.room].walls[loc.wall] = first
        floors[loc.path.floor].rooms[loc.path.room].walls.insert(second, at: loc.wall + 1)
        // A dashboard view that hid the original wall should hide both halves.
        for i in views.indices where views[i].hiddenWallIDs.contains(wallID) { views[i].hiddenWallIDs.insert(second.id) }
        return second.id
    }
}

public extension HouseProject {

    // MARK: Curving a wall

    /// Bends a wall into a curve, or changes how much it curves. `bulge` is how far the middle of the wall
    /// moves, in metres: positive bows it out of the room, negative into it, 0 makes it straight again.
    /// The most a wall can bend is a half circle. Doors and windows keep their place along the wall
    /// (a door in the middle stays in the middle). Returns false for a wall too short to bend (under 30 cm).
    @discardableResult
    mutating func curveWall(_ wallID: UUID, bulge: Double) -> Bool {
        guard let loc = wallLocation(wallID) else { return false }
        let room = floors[loc.path.floor].rooms[loc.path.room]
        var wall = room.walls[loc.wall]
        let chord = wall.chordLength, oldLength = wall.length
        guard wall.geometryLocked != true, chord > 0.3 || abs(bulge) < 0.01 else { return false }

        if abs(bulge) < 0.01 {
            wall.bulge = nil
        } else {
            // `bulge` is stored relative to the wall's own direction, so work out which side "out of the room" is.
            let outIsLeft = room.outwardNormal(of: wall).dot(wall.direction.perpendicular) > 0
            let depth = min(abs(bulge), chord / 2) * (bulge > 0 ? 1 : -1)
            wall.bulge = outIsLeft ? depth : -depth
        }
        // The wall is now a different length along its face: move each door and window in proportion.
        let newLength = wall.length
        for i in wall.openings.indices {
            let half = wall.openings[i].width / 2
            wall.openings[i].offset = min(max(wall.openings[i].offset * newLength / oldLength, half), max(half, newLength - half))
        }
        floors[loc.path.floor].rooms[loc.path.room].walls[loc.wall] = wall
        return true
    }
}

public extension ViewScope {
    /// The room a single-room scope names.
    var roomID: UUID? { if case .room(let id) = self { id } else { nil } }
}
