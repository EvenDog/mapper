// Closets.swift
// A closet is an ordinary room that belongs to another room (its `parentRoomID`). It is listed under
// that room, moves and is deleted with it, and shows whenever that room is shown on its own.
// This file adds closets to a wall, works out floor areas with closets in mind, and keeps closets
// in step when their room moves.

import Foundation

public extension Room {
    /// True when this room is a closet belonging to another room.
    var isCloset: Bool { parentRoomID != nil }
}

public extension HouseProject {

    // MARK: Finding closets

    /// The closets that belong to a room.
    func closets(of roomID: UUID) -> [Room] {
        allRooms.filter { $0.parentRoomID == roomID }
    }

    /// Whether a closet is built inside its room's floor (true) or sits behind one of its walls (false).
    /// Worked out from where the closet is now, so it stays right after the closet is moved.
    func closetIsInside(_ closet: Room) -> Bool {
        guard let parentID = closet.parentRoomID, let parent = room(parentID) else { return false }
        let outline = closet.floorPolygon
        guard !outline.isEmpty else { return false }
        let middle = closet.toWorld(outline.reduce(.zero, +) * (1 / Double(outline.count)))
        return polygonContains(parent.floorPolygon, parent.toLocal(middle))
    }

    /// The outlines of the closets built inside a room, in that room's own coordinates.
    /// The 3D view leaves these out of the room's floor so the closet's own floor shows instead.
    func insideClosetOutlines(of room: Room) -> [[Point2]] {
        closets(of: room.id).filter(closetIsInside).map { closet in
            closet.floorPolygon.map { room.toLocal(closet.toWorld($0)) }
        }
    }

    // MARK: Floor area

    /// A room's floor area with its closets counted in. A closet built inside the room is already part
    /// of the room's floor, so only closets behind a wall add to it.
    func floorArea(of room: Room) -> Double {
        room.area + closets(of: room.id).filter { !closetIsInside($0) }.map(\.area).reduce(0, +)
    }

    /// The floor area of the whole house, counting each closet once (through its room).
    var totalFloorArea: Double {
        allRooms.filter { !$0.isCloset }.map { floorArea(of: $0) }.reduce(0, +)
    }

    // MARK: Adding a closet

    /// Adds a closet to the room that owns a wall, centred `offset` metres along that wall, and returns
    /// the closet's id. `inside` builds it in the room's own floor space; otherwise it goes behind the
    /// wall. `walkIn` makes a deeper closet with a hinged door instead of a shallow one with a bifold door.
    /// Either way it comes with a door. Returns nil for a curved wall, an open edge or a wall under 0.6 m.
    @discardableResult
    mutating func addCloset(toWall wallID: UUID, at offset: Double, inside: Bool, walkIn: Bool) -> UUID? {
        guard let loc = wallLocation(wallID) else { return nil }
        let parent = floors[loc.path.floor].rooms[loc.path.room], host = parent.walls[loc.wall]
        guard !host.isCurved, !host.isOpenEdge, host.railing != true, host.length >= 0.6 else { return nil }

        // Size: 5 ft × 2 ft for a reach-in closet, 6 ft × 5 ft for a walk-in, and never wider than the wall.
        let width = min(walkIn ? 1.83 : 1.52, host.length), depth = walkIn ? 1.52 : 0.61
        var centre = min(max(offset, width / 2), host.length - width / 2)
        // Close to a corner means "in the corner": no awkward sliver is left beside the closet.
        if centre - width / 2 < 0.15 { centre = width / 2 }
        if host.length - (centre + width / 2) < 0.15 { centre = host.length - width / 2 }

        // Everything below is worked out in the parent room's own coordinates.
        let out = parent.outwardNormal(of: host)
        let onWall = host.point(at: centre)
        let middle = inside ? onWall - out * (depth / 2) : onWall + out * (host.thickness + depth / 2)

        // Clicking a closet's wall adds another closet to the same room, not a closet of a closet.
        let ownerID = parent.parentRoomID ?? parent.id
        let baseName = walkIn ? "Walk-In Closet" : "Closet"
        let taken = Set(closets(of: ownerID).map(\.name))
        var name = baseName, number = 2
        while taken.contains(name) { name = "\(baseName) \(number)"; number += 1 }

        var closet = Room(name: name)
        closet.parentRoomID = ownerID
        closet.flooring = parent.flooring
        closet.origin = parent.toWorld(middle)
        // Turned so the closet's own "up" direction (+y) points out through the host wall. That puts
        // its front (wall 0) on the room's side and its back (wall 2) on the far side.
        closet.rotation = parent.rotation + atan2(out.y, out.x) - .pi / 2
        let hw = width / 2, hd = depth / 2
        let corners = [Point2(-hw, -hd), Point2(hw, -hd), Point2(hw, hd), Point2(-hw, hd)]
        closet.walls = (0..<4).map { i in
            var wall = Wall(start: corners[i], end: corners[(i + 1) % 4])
            wall.height = host.height; wall.thickness = host.thickness
            wall.interiorColor = host.interiorColor; wall.exteriorColor = host.interiorColor
            return wall
        }
        if inside {
            // The back is the room's own wall, so no second wall is built there. The same goes for a
            // side that lands on another of the room's walls (a closet in a corner).
            closet.walls[2].openEdge = true
            for side in [1, 3] {
                let middleOfSide = parent.toLocal(closet.toWorld(closet.walls[side].midpoint))
                if parent.walls.contains(where: { $0.id != host.id && !$0.isOpenEdge && $0.distance(to: middleOfSide) < 0.03 }) {
                    closet.walls[side].openEdge = true
                }
            }
        }
        // Closets go after the other rooms, so on the plan they are drawn on top of the room they are in.
        floors[loc.path.floor].rooms.append(closet)

        if inside {
            var door = Opening(kind: .door, style: walkIn ? .hinged : .bifold, offset: width / 2)
            door.width = min(door.width, width - 0.2)
            if walkIn { door.swingsOut = true }         // opens into the room, not into the closet
            addOpening(door, toWall: closet.walls[0].id)
        } else {
            // A door through the room's wall. Because the closet's front backs onto that wall, the
            // matching door on the closet's side is added automatically (see `addOpening`).
            var door = Opening(kind: .door, style: walkIn ? .hinged : .bifold, offset: centre)
            door.width = min(door.width, width - 0.2)
            addOpening(door, toWall: host.id)
        }
        return closet.id
    }

    // MARK: Changing what a room belongs to

    /// Makes a room a closet of another room on the same floor, or (with nil) an ordinary room again.
    /// Does nothing if that would make a closet of a closet.
    mutating func setParent(ofRoom roomID: UUID, to parentID: UUID?) {
        guard let path = roomPath(roomID) else { return }
        guard let parentID else { floors[path.floor].rooms[path.room].parentRoomID = nil; return }
        guard parentID != roomID, let parentPath = roomPath(parentID), parentPath.floor == path.floor,
              !floors[parentPath.floor].rooms[parentPath.room].isCloset, closets(of: roomID).isEmpty else { return }
        var closet = floors[path.floor].rooms.remove(at: path.room)
        closet.parentRoomID = parentID
        floors[path.floor].rooms.append(closet)      // after its room, so it is drawn on top of it
    }

    /// Call after a room has been moved or turned: moves its closets by the same amount, so they stay
    /// where they were relative to the room. `before` is the room as it was before the change.
    mutating func carryClosets(ofRoom roomID: UUID, movedFrom before: Room) {
        guard let after = room(roomID), after.origin != before.origin || after.rotation != before.rotation else { return }
        let turn = after.rotation - before.rotation
        for closet in closets(of: roomID) {
            guard let path = roomPath(closet.id) else { continue }
            floors[path.floor].rooms[path.room].origin = (closet.origin - before.origin).rotated(by: turn) + after.origin
            floors[path.floor].rooms[path.room].rotation += turn
            alignOpenings(inRoom: closet.id)
        }
    }
}
