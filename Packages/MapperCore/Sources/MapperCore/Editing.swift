// Editing.swift
// Every change the editor can make to a house, written as small functions on HouseProject.
// Keeping them here (instead of inside the Mac app's buttons) means the 2D view, the 3D view
// and the automated tests all change the model in exactly the same way.

import Foundation

/// Where something lives inside the project: floors[floor].rooms[room].
public struct RoomPath: Equatable, Sendable {
    public var floor: Int
    public var room: Int
}

public extension HouseProject {

    // MARK: Finding things

    /// All rooms on all floors.
    var allRooms: [Room] { floors.flatMap(\.rooms) }

    func roomPath(_ roomID: UUID) -> RoomPath? {
        for (f, floor) in floors.enumerated() {
            if let r = floor.rooms.firstIndex(where: { $0.id == roomID }) { return RoomPath(floor: f, room: r) }
        }
        return nil
    }

    func room(_ roomID: UUID) -> Room? {
        roomPath(roomID).map { floors[$0.floor].rooms[$0.room] }
    }

    /// Finds the room that owns a wall, plus the wall's index in that room.
    func wallLocation(_ wallID: UUID) -> (path: RoomPath, wall: Int)? {
        for (f, floor) in floors.enumerated() {
            for (r, room) in floor.rooms.enumerated() {
                if let w = room.walls.firstIndex(where: { $0.id == wallID }) {
                    return (RoomPath(floor: f, room: r), w)
                }
            }
        }
        return nil
    }

    func wall(_ wallID: UUID) -> Wall? {
        wallLocation(wallID).map { floors[$0.path.floor].rooms[$0.path.room].walls[$0.wall] }
    }

    func openingLocation(_ openingID: UUID) -> (path: RoomPath, wall: Int, opening: Int)? {
        for (f, floor) in floors.enumerated() {
            for (r, room) in floor.rooms.enumerated() {
                for (w, wall) in room.walls.enumerated() {
                    if let o = wall.openings.firstIndex(where: { $0.id == openingID }) {
                        return (RoomPath(floor: f, room: r), w, o)
                    }
                }
            }
        }
        return nil
    }

    func opening(_ openingID: UUID) -> Opening? {
        openingLocation(openingID).map {
            floors[$0.path.floor].rooms[$0.path.room].walls[$0.wall].openings[$0.opening]
        }
    }

    func furnitureLocation(_ furnitureID: UUID) -> (path: RoomPath, index: Int)? {
        for (f, floor) in floors.enumerated() {
            for (r, room) in floor.rooms.enumerated() {
                if let i = room.furniture.firstIndex(where: { $0.id == furnitureID }) {
                    return (RoomPath(floor: f, room: r), i)
                }
            }
        }
        return nil
    }

    func furniture(_ furnitureID: UUID) -> Furniture? {
        furnitureLocation(furnitureID).map { floors[$0.path.floor].rooms[$0.path.room].furniture[$0.index] }
    }

    // MARK: Rooms

    /// Adds a rectangular room with four walls. `center` is in house coordinates. Returns the new room's id.
    @discardableResult
    mutating func addRectangularRoom(name: String, center: Point2, width: Double, depth: Double, floor: Int = 0) -> UUID {
        var room = Room(name: name)
        room.origin = center
        let hw = width / 2, hd = depth / 2
        let corners = [Point2(-hw, -hd), Point2(hw, -hd), Point2(hw, hd), Point2(-hw, hd)]
        room.walls = (0..<4).map { Wall(start: corners[$0], end: corners[($0 + 1) % 4]) }
        floors[floor].rooms.append(room)
        return room.id
    }

    /// Deletes a room, and its closets with it. Its devices are kept but become "unassigned" so their
    /// entity mappings are not lost.
    mutating func deleteRoom(_ roomID: UUID) {
        for closet in closets(of: roomID) { deleteRoom(closet.id) }
        guard let p = roomPath(roomID) else { return }
        let furnitureIDs = Set(floors[p.floor].rooms[p.room].furniture.map(\.id))
        for opening in floors[p.floor].rooms[p.room].walls.flatMap(\.openings) {
            unlinkPartner(of: opening)
        }
        floors[p.floor].rooms.remove(at: p.room)
        for i in devices.indices {
            if devices[i].roomID == roomID { devices[i].roomID = nil }
            if let f = devices[i].furnitureID, furnitureIDs.contains(f) { devices[i].furnitureID = nil }
        }
        views.removeAll { $0.scope == .room(roomID) }
    }

    /// Makes a copy of a room (new ids for everything inside it), shifted a little so it is visible.
    @discardableResult
    mutating func duplicateRoom(_ roomID: UUID) -> UUID? {
        guard let p = roomPath(roomID) else { return nil }
        var copy = floors[p.floor].rooms[p.room]
        copy.id = UUID()
        copy.name += " Copy"
        copy.scanRoomID = nil
        copy.origin = copy.origin + Point2(0.6, 0.6)
        for w in copy.walls.indices {
            copy.walls[w].id = UUID()
            for o in copy.walls[w].openings.indices {
                copy.walls[w].openings[o].id = UUID()
                copy.walls[w].openings[o].linkedOpeningID = nil
            }
        }
        let groups = copiedGroups(copy.furniture)
        for f in copy.furniture.indices {
            copy.furniture[f].id = UUID()
            copy.furniture[f].groupID = copy.furniture[f].groupID.flatMap { groups[$0] }
        }
        // The copy's zones follow nothing until they are linked again, like duplicated devices.
        copy.zoneList = copy.zoneList.map { var zone = $0; zone.id = UUID(); zone.entityID = ""; return zone }
        floors[p.floor].rooms.append(copy)
        // The room's closets are copied along with it and belong to the copy.
        for closet in closets(of: roomID) {
            guard let closetCopy = duplicateRoom(closet.id), let c = roomPath(closetCopy) else { continue }
            floors[c.floor].rooms[c.room].name = closet.name
            floors[c.floor].rooms[c.room].parentRoomID = copy.id
        }
        return copy.id
    }

    /// The room on the first floor whose floor contains a point (house coordinates), if any.
    func roomID(at world: Point2) -> UUID? { roomID(at: world, onFloor: 0) }

    /// The room on one floor whose floor contains a point. Rooms on different floors sit above each
    /// other on the plan, so the floor has to be named.
    func roomID(at world: Point2, onFloor floor: Int) -> UUID? {
        guard floors.indices.contains(floor) else { return nil }
        return floors[floor].rooms.last { polygonContains($0.floorPolygon, $0.toLocal(world)) }?.id
    }

    /// How far to nudge a room so that it sits flush against a neighbour: when one of its walls is
    /// back-to-back with (and close to) another room's wall, the result closes the gap to exactly one
    /// wall thickness. Returns zero if nothing is close enough. Used while dragging rooms into place.
    func snapAdjustment(forRoom roomID: UUID, tolerance: Double = 0.3) -> Point2 {
        guard let path = roomPath(roomID) else { return .zero }
        let floor = floors[path.floor], moving = floor.rooms[path.room]
        var candidates: [(shift: Point2, error: Double)] = []
        for wa in moving.walls {
            let a0 = moving.toWorld(wa.start), a1 = moving.toWorld(wa.end)
            let dir = (a1 - a0).normalized
            let outA = moving.outwardNormal(of: wa).rotated(by: moving.rotation)
            // (A room's own closets move with it, so they are not something to snap against.)
            for other in floor.rooms where other.id != roomID && other.parentRoomID != roomID {
                for wb in other.walls {
                    let b0 = other.toWorld(wb.start), b1 = other.toWorld(wb.end)
                    guard abs((b1 - b0).normalized.cross(dir)) < 0.05 else { continue }
                    let outB = other.outwardNormal(of: wb).rotated(by: other.rotation)
                    guard outB.dot(outA) < -0.95 else { continue }
                    let t0 = (b0 - a0).dot(dir), t1 = (b1 - a0).dot(dir)
                    guard min(wa.length, max(t0, t1)) - max(0, min(t0, t1)) > 0.2 else { continue }
                    let gap = (b0 - a0).dot(outA), wanted = max(wa.thickness, wb.thickness)
                    if abs(gap - wanted) < tolerance { candidates.append((outA * (gap - wanted), abs(gap - wanted))) }
                }
            }
        }
        guard let best = candidates.min(by: { $0.error < $1.error }) else { return .zero }
        // A second snap is allowed if it is at right angles to the first (e.g. snapping into a corner).
        let second = candidates.filter { abs($0.shift.normalized.dot(best.shift.normalized)) < 0.3 && $0.shift.length > 1e-9 }
            .min(by: { $0.error < $1.error })
        return best.shift + (second?.shift ?? .zero)
    }

    // MARK: Walls

    /// Moves a corner of a room: every wall end sitting at `from` moves to `to` (room-local coordinates).
    mutating func moveCorner(inRoom roomID: UUID, from: Point2, to: Point2) {
        guard room(roomID)?.walls.contains(where: {
            $0.geometryLocked == true && min($0.start.distance(to: from), $0.end.distance(to: from)) < 0.02
        }) == false else { return }
        shiftCorner(inRoom: roomID, from: from, to: to)
        alignOpenings(inRoom: roomID)
    }

    private mutating func shiftCorner(inRoom roomID: UUID, from: Point2, to: Point2) {
        guard let p = roomPath(roomID) else { return }
        for w in floors[p.floor].rooms[p.room].walls.indices {
            if floors[p.floor].rooms[p.room].walls[w].start.distance(to: from) < 0.02 {
                floors[p.floor].rooms[p.room].walls[w].start = to
            }
            if floors[p.floor].rooms[p.room].walls[w].end.distance(to: from) < 0.02 {
                floors[p.floor].rooms[p.room].walls[w].end = to
            }
        }
    }

    /// Sets a wall's length by sliding its END corner along the wall's direction.
    /// Any wall joined at that corner follows, so the room stays closed.
    mutating func setWallLength(_ wallID: UUID, to newLength: Double) {
        guard newLength > 0.05, let loc = wallLocation(wallID) else { return }
        let room = floors[loc.path.floor].rooms[loc.path.room]
        let wall = room.walls[loc.wall]
        // A curved wall keeps its shape: its ends move apart and its curve deepens by the same proportion.
        guard wall.geometryLocked != true, wall.length > 0 else { return }
        let scale = newLength / wall.length
        let newEnd = wall.start + wall.direction * (wall.chordLength * scale)
        moveCorner(inRoom: room.id, from: wall.end, to: newEnd)
        if self.wall(wallID)?.end == newEnd, wall.isCurved, let bulge = wall.bulge, let moved = wallLocation(wallID) {
            floors[moved.path.floor].rooms[moved.path.room].walls[moved.wall].bulge = bulge * scale
        }
    }

    /// Slides a whole wall sideways (perpendicular to itself) by `delta` (room-local), dragging its corners along.
    @discardableResult
    mutating func moveWall(_ wallID: UUID, by delta: Point2, includeNeighbors: Bool = true) -> Bool {
        guard let loc = wallLocation(wallID) else { return false }
        let floor = floors[loc.path.floor], room = floor.rooms[loc.path.room]
        let normal = room.walls[loc.wall].direction.perpendicular
        let world = (normal * delta.dot(normal)).rotated(by: room.rotation)
        // A long wall may back onto several shorter ones. Move the entire connected set once.
        var ids: Set<UUID> = [wallID]
        let pairs = includeNeighbors ? floor.sharedWalls() : []
        var count = 0
        while count != ids.count {
            count = ids.count
            for pair in pairs where ids.contains(pair.a.wallID) || ids.contains(pair.b.wallID) {
                ids.insert(pair.a.wallID); ids.insert(pair.b.wallID)
            }
        }
        var result = self
        var affected: [UUID] = []
        for i in floor.rooms.indices {
            let original = floor.rooms[i]
            let ends = original.walls.filter { ids.contains($0.id) }.flatMap { [$0.start, $0.end] }
            guard !ends.isEmpty else { continue }
            let shift = world.rotated(by: -original.rotation)
            var edited = original
            for j in original.walls.indices {
                let before = original.walls[j]
                var after = before
                if ends.contains(where: { $0.distance(to: before.start) < 0.02 }) { after.start = before.start + shift }
                if ends.contains(where: { $0.distance(to: before.end) < 0.02 }) { after.end = before.end + shift }
                guard after != before else { continue }
                guard before.geometryLocked != true, (after.end - after.start).dot(before.direction) > 0.05,
                      after.openings.allSatisfy({ $0.width + 0.09999 <= after.length || after.length >= before.length - 1e-8 }) else { return false }
                edited.walls[j] = after
            }
            guard !original.hasClosedPerimeter || (edited.hasClosedPerimeter && !edited.crossesItself) else { return false }
            result.floors[loc.path.floor].rooms[i] = edited
            affected.append(original.id)
        }
        for id in affected { result.alignOpenings(inRoom: id) }
        self = result
        return true
    }

    @discardableResult
    mutating func addWall(toRoom roomID: UUID, start: Point2, end: Point2) -> UUID? {
        guard let p = roomPath(roomID) else { return nil }
        var wall = Wall(start: start, end: end)
        if let first = floors[p.floor].rooms[p.room].walls.first {
            wall.height = first.height
            wall.thickness = first.thickness
        }
        floors[p.floor].rooms[p.room].walls.append(wall)
        return wall.id
    }

    mutating func deleteWall(_ wallID: UUID) {
        guard let loc = wallLocation(wallID) else { return }
        guard floors[loc.path.floor].rooms[loc.path.room].walls[loc.wall].geometryLocked != true else { return }
        for o in floors[loc.path.floor].rooms[loc.path.room].walls[loc.wall].openings {
            unlinkPartner(of: o)
        }
        floors[loc.path.floor].rooms[loc.path.room].walls.remove(at: loc.wall)
        for i in views.indices { views[i].hiddenWallIDs.remove(wallID) }
    }

    /// Changes one wall with a closure, e.g. `updateWall(id) { $0.height = 2.7 }`.
    /// (A closure is a small block of code passed in as a value; `$0` is its first argument.)
    mutating func updateWall(_ wallID: UUID, _ change: (inout Wall) -> Void) {
        guard let loc = wallLocation(wallID) else { return }
        let before = floors[loc.path.floor].rooms[loc.path.room].walls[loc.wall]
        change(&floors[loc.path.floor].rooms[loc.path.room].walls[loc.wall])
        let after = floors[loc.path.floor].rooms[loc.path.room].walls[loc.wall]
        if before.geometryLocked == true && !before.sameGeometry(as: after) {
            floors[loc.path.floor].rooms[loc.path.room].walls[loc.wall] = before
            return
        }
        if before.start != after.start || before.end != after.end || before.height != after.height {
            alignOpenings(inRoom: floors[loc.path.floor].rooms[loc.path.room].id)
        }
    }

    /// Sets wall thickness; if the wall is shared with a neighbouring room, both faces get the same value.
    mutating func setWallThickness(_ wallID: UUID, to thickness: Double) {
        guard thickness > 0.01, wall(wallID)?.geometryLocked != true else { return }
        if let partner = sharedPartner(ofWall: wallID), wall(partner.wallID)?.geometryLocked == true { return }
        updateWall(wallID) { $0.thickness = thickness }
        if let partner = sharedPartner(ofWall: wallID) {
            updateWall(partner.wallID) { $0.thickness = thickness }
        }
    }

    // MARK: Shared walls and openings

    /// If this wall backs onto a wall of a neighbouring room, returns that other wall.
    func sharedPartner(ofWall wallID: UUID) -> WallRef? {
        guard let loc = wallLocation(wallID) else { return nil }
        for pair in floors[loc.path.floor].sharedWalls() {
            if pair.a.wallID == wallID { return pair.b }
            if pair.b.wallID == wallID { return pair.a }
        }
        return nil
    }

    /// Only mirror a complete opening within the shared part of both walls.
    private func projectedOffset(_ opening: Opening, from source: Wall, to target: Wall,
                                 pairs: [SharedWall]) -> Double? {
        guard let pair = pairs.first(where: {
            ($0.a.wallID == source.id && $0.b.wallID == target.id) ||
            ($0.b.wallID == source.id && $0.a.wallID == target.id)
        }) else { return nil }
        let forward = pair.a.wallID == source.id
        guard let a = room(forward ? pair.a.roomID : pair.b.roomID),
              let b = room(forward ? pair.b.roomID : pair.a.roomID) else { return nil }
        let center = b.toLocal(a.toWorld(source.point(at: opening.offset)))
        let offset = (center - target.start).dot(target.direction)
        let half = opening.width / 2
        guard offset >= half, offset <= target.length - half,
              opening.sill + opening.height <= target.height + 1e-6 else { return nil }
        return offset
    }

    // Geometry edits can move the two offsets out of alignment. The reciprocal
    // IDs and shared wall establish identity, even while the door is moving.
    private func hasSharedTwin(_ opening: Opening, on wall: Wall, pairs: [SharedWall]) -> Bool {
        guard let id = opening.linkedOpeningID, let loc = openingLocation(id) else { return false }
        let target = floors[loc.path.floor].rooms[loc.path.room].walls[loc.wall]
        return target.openings[loc.opening].linkedOpeningID == opening.id && pairs.contains {
            ($0.a.wallID == wall.id && $0.b.wallID == target.id) ||
            ($0.b.wallID == wall.id && $0.a.wallID == target.id)
        }
    }

    /// Keep a temporary separation during a drag reversible. Only synchronize
    /// pairs whose walls still overlap, leaving detached doors untouched.
    mutating func alignOpenings(inRoom roomID: UUID) {
        guard let path = roomPath(roomID) else { return }
        let walls = floors[path.floor].rooms[path.room].walls
        guard walls.contains(where: { !$0.openings.isEmpty }) else { return }
        let pairs = floors[path.floor].sharedWalls()
        for wall in walls where !wall.openings.isEmpty {
            clampOpenings(onWall: wall.id)
            for op in wall.openings where hasSharedTwin(op, on: wall, pairs: pairs) {
                // Moving a room must never resize or shift the door itself; see `resizeToFit`.
                syncLinkedOpening(from: op.id, resizeToFit: false)
            }
        }
    }

    /// A hidden, missing or detached neighbour cannot draw the visible room's door.
    func wallForRendering(_ wall: Wall, scope: ViewScope, pairs: [SharedWall]) -> Wall {
        var result = wall
        for i in wall.openings.indices {
            let op = wall.openings[i]
            guard op.linkedOpeningID != nil else { continue }
            if !hasSharedTwin(op, on: wall, pairs: pairs) {
                result.openings[i].linkedOpeningID = nil
            } else if case .room(let selected) = scope,
                      room(selected)?.walls.contains(where: { $0.id == wall.id }) == true {
                result.openings[i].linkedOpeningID = nil
            }
        }
        return result
    }

    /// Adds a door/window/opening to a wall. If the wall is shared, a matching linked opening
    /// is added to the neighbour's wall so the hole goes through both faces.
    @discardableResult
    mutating func addOpening(_ opening: Opening, toWall wallID: UUID) -> UUID? {
        guard let loc = wallLocation(wallID) else { return nil }
        guard floors[loc.path.floor].rooms[loc.path.room].walls[loc.wall].railing != true else { return nil }
        var opening = opening
        opening.linkedOpeningID = nil
        floors[loc.path.floor].rooms[loc.path.room].walls[loc.wall].openings.append(opening)
        clampOpenings(onWall: wallID)
        let source = floors[loc.path.floor].rooms[loc.path.room].walls[loc.wall]
        guard let clamped = source.openings.last else { return nil }
        opening = clamped
        // A niche is a recess on this room's side only, so the neighbouring room gets no matching hole.
        guard !opening.isNiche else { return opening.id }
        let pairs = floors[loc.path.floor].sharedWalls()
        for pair in pairs where pair.a.wallID == wallID || pair.b.wallID == wallID {
            let partner = pair.a.wallID == wallID ? pair.b : pair.a
            guard let ploc = wallLocation(partner.wallID), let target = wall(partner.wallID),
                  projectedOffset(opening, from: source, to: target, pairs: pairs) != nil else { continue }
            var twin = opening
            twin.id = UUID()
            twin.linkedOpeningID = opening.id
            floors[ploc.path.floor].rooms[ploc.path.room].walls[ploc.wall].openings.append(twin)
            // Write the link back onto the original.
            if let o = openingLocation(opening.id) {
                floors[o.path.floor].rooms[o.path.room].walls[o.wall].openings[o.opening].linkedOpeningID = twin.id
            }
            syncLinkedOpening(from: opening.id)
            break
        }
        return opening.id
    }

    /// Changes an opening and then keeps its twin on a shared wall in step.
    mutating func updateOpening(_ openingID: UUID, _ change: (inout Opening) -> Void) {
        guard let loc = openingLocation(openingID) else { return }
        let wall = floors[loc.path.floor].rooms[loc.path.room].walls[loc.wall]
        let old = wall.openings[loc.opening]
        if old.linkedOpeningID != nil && !hasSharedTwin(old, on: wall, pairs: floors[loc.path.floor].sharedWalls()) {
            unlinkPartner(of: old)
            floors[loc.path.floor].rooms[loc.path.room].walls[loc.wall].openings[loc.opening].linkedOpeningID = nil
        }
        change(&floors[loc.path.floor].rooms[loc.path.room].walls[loc.wall].openings[loc.opening])
        let wallID = floors[loc.path.floor].rooms[loc.path.room].walls[loc.wall].id
        clampOpenings(onWall: wallID)
        syncLinkedOpening(from: openingID)
    }

    mutating func deleteOpening(_ openingID: UUID) {
        guard let loc = openingLocation(openingID) else { return }
        let wall = floors[loc.path.floor].rooms[loc.path.room].walls[loc.wall]
        let opening = wall.openings[loc.opening]
        let paired = hasSharedTwin(opening, on: wall, pairs: floors[loc.path.floor].sharedWalls())
        if !paired { unlinkPartner(of: opening) }
        floors[loc.path.floor].rooms[loc.path.room].walls[loc.wall].openings.remove(at: loc.opening)
        // Deleting a door in a shared wall removes it from both rooms.
        if paired, let twinID = opening.linkedOpeningID, let t = openingLocation(twinID) {
            floors[t.path.floor].rooms[t.path.room].walls[t.wall].openings.remove(at: t.opening)
        }
    }

    /// Copies size and position from one opening to its twin on the other face of a shared wall.
    /// The position is converted through house coordinates because each wall has its own local direction.
    ///
    /// `resizeToFit` decides what happens when the opening is too big for the stretch of wall the two rooms share:
    /// - true (the user edited the door): shrink or slide it until it fits.
    /// - false (a room was moved): leave both halves exactly as they are. They stay linked, and line up
    ///   again as soon as the door fits — so sliding a room away and back loses nothing.
    private mutating func syncLinkedOpening(from openingID: UUID, resizeToFit: Bool = true) {
        guard let src = openingLocation(openingID) else { return }
        let srcRoom = floors[src.path.floor].rooms[src.path.room]
        let srcWall = srcRoom.walls[src.wall]
        var opening = srcWall.openings[src.opening]
        guard let twinID = opening.linkedOpeningID, let dst = openingLocation(twinID) else { return }
        let dstRoom = floors[dst.path.floor].rooms[dst.path.room]
        let dstWall = dstRoom.walls[dst.wall]
        var twin = dstWall.openings[dst.opening]
        guard twin.linkedOpeningID == opening.id else { return }

        // Express the target wall's usable interval in source coordinates.
        let axis = srcWall.direction.rotated(by: srcRoom.rotation)
        let slope = axis.dot(dstWall.direction.rotated(by: dstRoom.rotation))
        guard abs(slope) > 0.99 else { return }
        let origin = dstRoom.toLocal(srcRoom.toWorld(srcWall.start))
        let base = (origin - dstWall.start).dot(dstWall.direction)
        let a = -base / slope, b = (dstWall.length - base) / slope
        let start = max(0, min(a, b)), end = min(srcWall.length, max(a, b))
        guard end - start > 0.04 else { return }
        let unfitted = opening
        opening.width = min(opening.width, (end - start) * abs(slope) - 0.04)
        let inset = (opening.width / 2 + 0.02) / abs(slope)
        opening.offset = min(end - inset, max(start + inset, opening.offset))
        opening.sill = min(opening.sill, max(0, dstWall.height - 0.2))
        opening.height = min(opening.height, dstWall.height - opening.sill)
        if !resizeToFit {
            // "Fitting" changed something, so the door does not fit as it stands: wait rather than alter it.
            let changes = [opening.width - unfitted.width, opening.offset - unfitted.offset,
                           opening.sill - unfitted.sill, opening.height - unfitted.height]
            if changes.contains(where: { abs($0) > 1e-9 }) { return }
        }
        floors[src.path.floor].rooms[src.path.room].walls[src.wall].openings[src.opening] = opening
        let offset = base + slope * opening.offset
        twin.kind = opening.kind
        twin.width = opening.width
        twin.height = opening.height
        twin.sill = opening.sill
        twin.style = opening.style
        let reversed = slope < 0
        twin.hingeAtEnd = (opening.hingeAtEnd ?? false) != reversed
        twin.swingsOut = !(opening.swingsOut ?? false)
        twin.topShape = opening.topShape
        twin.transomHeight = opening.transomHeight
        twin.grille = opening.grille
        // Seen from the other room the wall may run the other way, which swaps the two sides.
        twin.sidelights = reversed ? opening.sidelights?.mirrored : opening.sidelights
        twin.offset = offset
        floors[dst.path.floor].rooms[dst.path.room].walls[dst.wall].openings[dst.opening] = twin
    }

    private mutating func unlinkPartner(of opening: Opening) {
        guard let twinID = opening.linkedOpeningID, let t = openingLocation(twinID),
              self.opening(twinID)?.linkedOpeningID == opening.id else { return }
        floors[t.path.floor].rooms[t.path.room].walls[t.wall].openings[t.opening].linkedOpeningID = nil
    }

    /// Keeps every opening inside its wall (not past the ends, not taller than the wall).
    private mutating func clampOpenings(onWall wallID: UUID) {
        guard let loc = wallLocation(wallID) else { return }
        let wall = floors[loc.path.floor].rooms[loc.path.room].walls[loc.wall]
        for o in wall.openings.indices {
            var op = wall.openings[o]
            op.width = min(op.width, max(0.1, wall.length - 0.1))
            op.offset = min(max(op.offset, op.width / 2 + 0.02), max(op.width / 2 + 0.02, wall.length - op.width / 2 - 0.02))
            op.sill = max(0, min(op.sill, wall.height - 0.2))
            op.height = min(op.height, wall.height - op.sill)
            floors[loc.path.floor].rooms[loc.path.room].walls[loc.wall].openings[o] = op
        }
    }

    // MARK: Furniture

    @discardableResult
    mutating func addFurniture(_ item: Furniture, toRoom roomID: UUID) -> UUID? {
        guard let p = roomPath(roomID) else { return nil }
        floors[p.floor].rooms[p.room].furniture.append(item)
        return item.id
    }

    mutating func updateFurniture(_ furnitureID: UUID, _ change: (inout Furniture) -> Void) {
        guard let loc = furnitureLocation(furnitureID) else { return }
        change(&floors[loc.path.floor].rooms[loc.path.room].furniture[loc.index])
    }

    /// Deletes furniture. A device that was attached to it stays in the project, left where the furniture stood.
    mutating func deleteFurniture(_ furnitureID: UUID) {
        guard let loc = furnitureLocation(furnitureID) else { return }
        let item = floors[loc.path.floor].rooms[loc.path.room].furniture[loc.index]
        for i in devices.indices where devices[i].furnitureID == furnitureID {
            devices[i].furnitureID = nil
            devices[i].position = item.position
            devices[i].height = item.elevation + item.size.height
        }
        floors[loc.path.floor].rooms[loc.path.room].furniture.remove(at: loc.index)
    }

    @discardableResult
    mutating func duplicateFurniture(_ furnitureID: UUID) -> UUID? {
        guard let loc = furnitureLocation(furnitureID) else { return nil }
        var copy = floors[loc.path.floor].rooms[loc.path.room].furniture[loc.index]
        copy.id = UUID()
        copy.scanObjectID = nil
        copy.groupID = nil
        copy.position = copy.position + Point2(0.3, 0.3)
        floors[loc.path.floor].rooms[loc.path.room].furniture.append(copy)
        return copy.id
    }

    /// Swaps a piece of furniture for a different catalog item (for example a scanned box → a proper sofa).
    /// The id, position and rotation are kept, so anything attached to it (like a lamp's device) stays attached.
    /// `keepSize` keeps the scanned footprint; otherwise the catalog's default size is used.
    mutating func replaceFurniture(_ furnitureID: UUID, withKind kind: String, keepSize: Bool) {
        let item = FurnitureCatalog.item(kind)
        updateFurniture(furnitureID) { f in
            f.assetRef = nil
            f.kind = item.id
            f.name = item.name
            f.color = item.color
            f.material = item.material
            if !keepSize { f.size = item.size }
            f.options = nil            // shape settings belong to the old kind; the new kind starts from its defaults
        }
    }

    /// Changes one shape setting of an adjustable piece (see `FurnitureOption`), keeping it inside its allowed range.
    mutating func setFurnitureOption(_ furnitureID: UUID, _ key: String, to value: Double) {
        updateFurniture(furnitureID) { f in
            let item = FurnitureCatalog.item(f.kind)
            guard let option = item.options.first(where: { $0.id == key }) else { return }
            var options = f.options ?? [:]
            options[key] = option.clamped(value)
            f.options = options
        }
    }

    // MARK: Devices

    /// Where a device sits in the 3D house. Devices attached to furniture follow the furniture.
    func worldPosition(of device: Device) -> Point3? {
        if let fid = device.furnitureID, let loc = furnitureLocation(fid) {
            let floor = floors[loc.path.floor], room = floor.rooms[loc.path.room]
            let f = room.furniture[loc.index]
            let p = room.toWorld(f.position)
            return Point3(p.x, floor.elevation + f.elevation + f.size.height, p.y)
        }
        guard let rid = device.roomID, let p = roomPath(rid) else { return nil }
        let floor = floors[p.floor]
        let w = floor.rooms[p.room].toWorld(device.position)
        return Point3(w.x, floor.elevation + device.height, w.y)
    }

    /// The devices that belong in a view: everything for the whole house, or one room's devices.
    func devices(in scope: ViewScope) -> [Device] {
        // Devices belong to rooms, so "the devices in a view" are those in the rooms it shows.
        let roomIDs = Set(rooms(in: scope).map(\.id))
        return devices.filter { deviceRoomID($0).map(roomIDs.contains) ?? false }
    }

    /// The room a device is in (through its furniture if it is attached to some).
    func deviceRoomID(_ device: Device) -> UUID? {
        if let fid = device.furnitureID, let loc = furnitureLocation(fid) {
            return floors[loc.path.floor].rooms[loc.path.room].id
        }
        return device.roomID
    }

    // MARK: Checks

    /// Human-readable problems worth showing before export (duplicate or malformed entity ids, unplaced devices).
    func deviceWarnings() -> [String] {
        var out: [String] = []
        var seen: [String: Int] = [:]
        for d in devices {
            if d.entityID.isEmpty { out.append("\(d.name): no entity ID yet") }
            else if !d.hasValidEntityID { out.append("\(d.name): “\(d.entityID)” is not a valid \(d.kind.entityHint) entity ID") }
            if worldPosition(of: d) == nil { out.append("\(d.name): not assigned to a room") }
            seen[d.entityID, default: 0] += 1
        }
        for (id, n) in seen where n > 1 && !id.isEmpty { out.append("\(id) is mapped \(n) times") }
        for room in allRooms {
            for zone in room.zoneList {
                if zone.entityID.isEmpty { out.append("Zone \(zone.name): no entity ID yet") }
                else if !zone.hasValidEntityID { out.append("Zone \(zone.name): “\(zone.entityID)” is not an on/off entity (\(Zone.entityHint))") }
            }
        }
        return out.sorted()
    }
}


public extension Furniture {
    /// Linked resizing uses the current proportions, including any earlier user edits.
    mutating func resize(_ dimension: WritableKeyPath<Size3, Double>, to metres: Double) {
        guard metres.isFinite, metres > 0 else { return }
        if lockProportions == true {
            scaleProportionally(by: metres / size[keyPath: dimension])
        } else {
            size[keyPath: dimension] = max(dimension == \.height ? 0.01 : 0.05, metres)
        }
    }

    /// Project the dragged diagonal onto the original one so both axes contribute,
    /// even if the mouse is moving almost horizontally or vertically.
    mutating func resizeFootprint(width: Double, depth: Double) {
        if lockProportions == true {
            let diagonal = Point2(size.width, size.depth)
            scaleProportionally(by: Point2(width, depth).dot(diagonal) / diagonal.dot(diagonal))
        } else {
            size.width = max(0.1, width)
            size.depth = max(0.1, depth)
        }
    }

    private mutating func scaleProportionally(by requested: Double) {
        guard requested.isFinite, min(size.width, size.depth, size.height) > 0 else { return }
        // Imported models may be smaller than the catalog's ordinary editing limits.
        let minimum = min(1, max(0.05 / size.width, 0.05 / size.depth, 0.01 / size.height))
        let factor = max(minimum, requested)
        let scaled = Size3(width: size.width * factor, depth: size.depth * factor, height: size.height * factor)
        guard [scaled.width, scaled.depth, scaled.height].allSatisfy({ $0.isFinite && $0 <= 1_000_000 }) else { return }
        size = scaled
    }
}
