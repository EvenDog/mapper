// RoomTools.swift
// Bigger changes to rooms: moving furniture from one room to another, splitting a room in two along
// a drawn line, merging two neighbouring rooms into one, and opening two rooms up to each other
// (no wall between them, but still two rooms).

import Foundation

public extension Room {
    /// The walls that make up the room's outline, in order round the room. Each entry is a position in
    /// `walls` and whether that wall is walked backwards (from its end to its start). Walls that are not
    /// part of the outline (partitions standing inside the room) are left out. Nil if the walls don't close up.
    func perimeter() -> [(wall: Int, reversed: Bool)]? {
        guard walls.count >= 3 else { return nil }
        for first in walls.indices {
            var remaining = Array(walls.indices).filter { $0 != first }
            var order = [(wall: first, reversed: false)]
            var tail = walls[first].end
            while true {
                if order.count >= 3, tail.distance(to: walls[first].start) < 0.03 { return order }
                if let i = remaining.firstIndex(where: { walls[$0].start.distance(to: tail) < 0.03 }) {
                    let w = remaining.remove(at: i); order.append((w, false)); tail = walls[w].end
                } else if let i = remaining.firstIndex(where: { walls[$0].end.distance(to: tail) < 0.03 }) {
                    let w = remaining.remove(at: i); order.append((w, true)); tail = walls[w].start
                } else { break }       // a gap: try starting from another wall
            }
        }
        return nil
    }
}

/// Where two lines cross: the line through `p` heading along `d`, and the line through `q` heading along `e`.
/// Nil when they are parallel (or nearly).
func lineCrossing(_ p: Point2, _ d: Point2, _ q: Point2, _ e: Point2) -> Point2? {
    let denominator = d.cross(e)
    guard abs(denominator) > 1e-6 else { return nil }
    return p + d * ((q - p).cross(e) / denominator)
}

/// Carries a room's outline on from the corner `from` to a new corner `to`, a short way off. If a wall
/// already ends at `from` and runs the same way, that wall is simply made longer; otherwise a short new
/// wall is added, copying `template`'s height, thickness and paint.
func carryOutline(_ walls: inout [Wall], from: Point2, to: Point2, like template: Wall) {
    guard from.distance(to: to) > 0.005 else { return }
    let heading = (to - from).normalized
    for i in walls.indices where walls[i].id != template.id && !walls[i].isCurved && !walls[i].isOpenEdge {
        if walls[i].end.distance(to: from) < 0.005, walls[i].direction.dot(heading) > 0.999 {
            walls[i].end = to
            return
        }
        if walls[i].start.distance(to: from) < 0.005, walls[i].direction.dot(heading) < -0.999 {
            // The wall now starts further back, so its doors and windows are that much further from its start.
            for o in walls[i].openings.indices { walls[i].openings[o].offset += from.distance(to: to) }
            walls[i].start = to
            return
        }
    }
    var joint = Wall(start: from, end: to)
    joint.height = template.height; joint.thickness = template.thickness
    joint.interiorColor = template.interiorColor; joint.exteriorColor = template.exteriorColor
    walls.append(joint)
}

/// If two straight walls meet end-to-start at `point`, run the same way and match in height, thickness
/// and paint, makes them one wall again (the first keeps its id; doors and windows are kept).
func fuseWalls(_ walls: inout [Wall], at point: Point2) {
    for i in walls.indices where walls[i].end.distance(to: point) < 0.005 && !walls[i].isCurved && !walls[i].isOpenEdge {
        guard let j = walls.indices.first(where: { j in
            let next = walls[j], first = walls[i]
            return j != i && next.start.distance(to: point) < 0.005 && !next.isCurved && !next.isOpenEdge
                && next.direction.dot(first.direction) > 0.999 && next.height == first.height && next.thickness == first.thickness
                && next.interiorColor == first.interiorColor && next.exteriorColor == first.exteriorColor
        }) else { continue }
        // Distances along the second wall are now measured from the first wall's start.
        let length = walls[i].length
        walls[i].openings += walls[j].openings.map { var opening = $0; opening.offset += length; return opening }
        walls[i].end = walls[j].end
        walls.remove(at: j)
        return
    }
}

public extension HouseProject {

    // MARK: Moving furniture between rooms

    /// Moves a piece of furniture into another room on the same floor, keeping it exactly where it is
    /// and facing the same way in the house. Devices attached to it come along (they follow their furniture).
    mutating func moveFurniture(_ furnitureID: UUID, toRoom roomID: UUID) {
        guard let from = furnitureLocation(furnitureID), let to = roomPath(roomID), from.path.floor == to.floor,
              from.path != to else { return }
        let old = floors[from.path.floor].rooms[from.path.room], new = floors[to.floor].rooms[to.room]
        var item = floors[from.path.floor].rooms[from.path.room].furniture.remove(at: from.index)
        item.position = new.toLocal(old.toWorld(item.position))
        item.rotation += old.rotation - new.rotation
        floors[to.floor].rooms[to.room].furniture.append(item)
    }

    /// If a piece of furniture now sits on another room's floor (it was dragged there), moves it into
    /// that room. `allowed` are the rooms it may move to (the ones being shown). Returns true if it moved.
    @discardableResult
    mutating func rehomeFurniture(_ furnitureID: UUID, among allowed: Set<UUID>) -> Bool {
        guard let loc = furnitureLocation(furnitureID) else { return false }
        let room = floors[loc.path.floor].rooms[loc.path.room]
        let centre = room.toWorld(room.furniture[loc.index].position)
        // (Rooms later in the list are drawn on top, so a closet inside a room wins over the room.)
        guard let target = floors[loc.path.floor].rooms.last(where: { allowed.contains($0.id) && polygonContains($0.floorPolygon, $0.toLocal(centre)) }),
              target.id != room.id else { return false }
        moveFurniture(furnitureID, toRoom: target.id)
        return true
    }

    // MARK: Splitting a room

    /// Splits a room in two along a drawn line, and returns the new room's id. `path` is the line's
    /// points in house coordinates: it must start and end on the room's outline (on straight walls) and
    /// stay inside the room in between. A wall is built along the line, half its thickness on each side.
    /// The bigger part keeps the room's name, id and dashboard views; furniture, zones, devices, partitions
    /// and closets go to whichever part they are in. Returns nil (changing nothing) if the line doesn't fit.
    /// `reach` is how near (in metres) each end of the line must be to a wall to count as being on it.
    @discardableResult
    mutating func splitRoom(_ roomID: UUID, along path: [Point2], reach: Double = 0.08) -> UUID? {
        guard path.count >= 2, let roomPath = roomPath(roomID) else { return nil }
        var work = self                      // work on a copy, so a failure part-way leaves the house untouched
        var line = path.map(floors[roomPath.floor].rooms[roomPath.room].toLocal)

        // 1. Make sure there is a corner of the outline at each end of the line (splitting a wall there if needed).
        for endIndex in [0, line.count - 1] {
            let room = work.floors[roomPath.floor].rooms[roomPath.room]
            guard let outline = room.perimeter() else { return nil }
            let candidates = outline.map { room.walls[$0.wall] }.filter { !$0.isCurved && $0.distance(to: line[endIndex]) < reach }
            guard let wall = candidates.min(by: { $0.distance(to: line[endIndex]) < $1.distance(to: line[endIndex]) }) else { return nil }
            let offset = wall.offset(along: line[endIndex])
            if offset <= 0.1 { line[endIndex] = wall.start }
            else if offset >= wall.length - 0.1 { line[endIndex] = wall.end }
            else {
                guard work.splitWall(wall.id, at: offset) != nil else { return nil }     // (fails inside a door or window)
                line[endIndex] = wall.point(at: offset)
            }
        }
        let room = work.floors[roomPath.floor].rooms[roomPath.room]
        guard let outline = room.perimeter() else { return nil }
        let start = line[0], end = line[line.count - 1]
        // The line has to run through the inside of the room.
        let floorShape = room.floorPolygon
        for i in 0..<(line.count - 1) where !polygonContains(floorShape, (line[i] + line[i + 1]) * 0.5) { return nil }

        // 2. Walk round the outline and cut it into the two runs of walls between the line's ends.
        func corner(_ entry: (wall: Int, reversed: Bool)) -> Point2 { entry.reversed ? room.walls[entry.wall].end : room.walls[entry.wall].start }
        guard let startAt = outline.firstIndex(where: { corner($0).distance(to: start) < 0.03 }),
              let endAt = outline.firstIndex(where: { corner($0).distance(to: end) < 0.03 }), startAt != endAt else { return nil }
        func run(from a: Int, to b: Int) -> [Int] {
            var result: [Int] = [], i = a
            while i != b { result.append(outline[i].wall); i = (i + 1) % outline.count }
            return result
        }
        var runs = [run(from: startAt, to: endAt), run(from: endAt, to: startAt)]     // run 0 goes start → end, run 1 end → start

        // 3. Which side of the line is each run on? Its floor shape (the run's corners, then back along
        //    the line) tells us: going round anticlockwise, the inside is on the left.
        func shape(ofRun index: Int, along divider: [Point2]) -> [Point2] {
            let from = index == 0 ? startAt : endAt, count = runs[index].count
            let corners = (0..<count).map { corner(outline[(from + $0) % outline.count]) }
            // Run 0 arrives at the line's end and walks it backwards; run 1 arrives at its start and walks it forwards.
            // (The far end of the line is left off: it is where the run began, which `corners` already has.)
            return corners + (index == 0 ? divider.reversed() : divider).dropLast()
        }
        let runZeroIsLeftOfLine = signedArea(shape(ofRun: 0, along: line)) < 0

        // 4. The wall along the line has thickness, so each part's side of it sits half a thickness
        //    away from the drawn line, on that part's own side.
        let thickness = room.walls[runs[0][0]].thickness, height = room.walls[runs[0][0]].height
        func divider(forRun index: Int) -> [Point2]? {
            let toLeft = (index == 0) == runZeroIsLeftOfLine
            let shift = thickness / 2 * (toLeft ? 1 : -1)
            // Each piece of the line, moved sideways: a point on it and its direction.
            let pieces = (0..<(line.count - 1)).map { i -> (point: Point2, direction: Point2) in
                let direction = (line[i + 1] - line[i]).normalized
                return (line[i] + direction.perpendicular * shift, direction)
            }
            // At each end the moved line meets this part's own wall there; in between, neighbouring pieces meet each other.
            let wallAtStart = room.walls[index == 0 ? runs[0][0] : runs[1][runs[1].count - 1]]
            let wallAtEnd = room.walls[index == 0 ? runs[0][runs[0].count - 1] : runs[1][0]]
            guard !wallAtStart.isCurved, !wallAtEnd.isCurved,
                  let first = lineCrossing(pieces[0].point, pieces[0].direction, start, wallAtStart.direction),
                  let last = lineCrossing(pieces[pieces.count - 1].point, pieces[pieces.count - 1].direction, end, wallAtEnd.direction),
                  first.distance(to: start) < thickness * 4, last.distance(to: end) < thickness * 4 else { return nil }
            var points = [first]
            for i in 1..<pieces.count {
                points.append(lineCrossing(pieces[i - 1].point, pieces[i - 1].direction, pieces[i].point, pieces[i].direction) ?? pieces[i].point)
            }
            return points + [last]
        }
        guard var dividers = [divider(forRun: 0), divider(forRun: 1)] as? [[Point2]] else { return nil }

        // The bigger part keeps the room's identity, so put it first.
        if abs(signedArea(shape(ofRun: 1, along: dividers[1]))) > abs(signedArea(shape(ofRun: 0, along: dividers[0]))) {
            runs.swapAt(0, 1); dividers.swapAt(0, 1)
        }

        // 5. Build the two rooms' walls: each run (with its two end corners pulled back to its side of
        //    the new wall) plus the new wall itself.
        func walls(forRun index: Int) -> [Wall] {
            var result = runs[index].map { room.walls[$0] }
            let newStart = dividers[index][0], newEnd = dividers[index][dividers[index].count - 1]
            for i in result.indices {
                for (old, new) in [(start, newStart), (end, newEnd)] {
                    if result[i].start.distance(to: old) < 0.03 {
                        // The wall now begins a little further along, so its doors and windows are that much nearer its start.
                        let moved = (new - result[i].start).dot(result[i].direction)
                        result[i].start = new
                        for o in result[i].openings.indices { result[i].openings[o].offset -= moved }
                    } else if result[i].end.distance(to: old) < 0.03 {
                        result[i].end = new
                    }
                }
            }
            for i in 0..<(dividers[index].count - 1) {
                var wall = Wall(start: dividers[index][i], end: dividers[index][i + 1])
                wall.height = height; wall.thickness = thickness
                result.append(wall)
            }
            return result
        }
        var kept = room, added = Room(name: "")
        added.origin = room.origin; added.rotation = room.rotation
        added.flooring = room.flooring; added.type = room.type
        kept.walls = walls(forRun: 0); added.walls = walls(forRun: 1)
        let addedShape = added.floorPolygon, keptShape = kept.floorPolygon
        func isInAdded(_ p: Point2) -> Bool { polygonContains(addedShape, p) }

        // 6. Share out everything that was in the room.
        let outlineWalls = Set(outline.map { room.walls[$0.wall].id })
        for partition in room.walls where !outlineWalls.contains(partition.id) {
            if isInAdded(partition.midpoint) { added.walls.append(partition) } else { kept.walls.append(partition) }
        }
        kept.furniture = room.furniture.filter { !isInAdded($0.position) }
        added.furniture = room.furniture.filter { isInAdded($0.position) }
        func middle(_ points: [Point2]) -> Point2 { points.reduce(.zero, +) * (1 / Double(max(1, points.count))) }
        kept.zoneList = room.zoneList.filter { !isInAdded(middle($0.points)) }
        added.zoneList = room.zoneList.filter { isInAdded(middle($0.points)) }
        var number = 2
        while work.allRooms.contains(where: { $0.name == "\(room.name) \(number)" }) { number += 1 }
        added.name = "\(room.name) \(number)"
        added.scanRoomID = nil

        work.floors[roomPath.floor].rooms[roomPath.room] = kept
        work.floors[roomPath.floor].rooms.insert(added, at: roomPath.room + 1)
        for i in work.devices.indices where work.devices[i].roomID == roomID && work.devices[i].furnitureID == nil {
            if isInAdded(work.devices[i].position) { work.devices[i].roomID = added.id }
        }
        // A closet goes with the part it is in, or else the part whose walls it is nearest.
        for closet in work.closets(of: roomID) {
            guard let path = work.roomPath(closet.id) else { continue }
            let centre = room.toLocal(closet.toWorld(middle(closet.floorPolygon)))
            func nearest(_ shape: [Point2]) -> Double {
                shape.indices.map { distance(from: centre, toSegment: shape[$0], shape[($0 + 1) % shape.count]) }.min() ?? .infinity
            }
            let goesToAdded = isInAdded(centre) || (!polygonContains(keptShape, centre) && nearest(addedShape) < nearest(keptShape))
            if goesToAdded { work.floors[path.floor].rooms[path.room].parentRoomID = added.id }
        }
        work.alignOpenings(inRoom: roomID)
        work.alignOpenings(inRoom: added.id)
        self = work
        return added.id
    }

    // MARK: Merging rooms

    /// The rooms that could be merged with a room: those on its floor that share a straight wall with it.
    /// Closets are left out (a closet joins a room through "Belongs to" instead).
    func mergeCandidates(for roomID: UUID) -> [Room] {
        guard let path = roomPath(roomID), !floors[path.floor].rooms[path.room].isCloset else { return [] }
        var ids: [UUID] = []
        for pair in floors[path.floor].sharedWalls() {
            let other = pair.a.roomID == roomID ? pair.b.roomID : pair.b.roomID == roomID ? pair.a.roomID : nil
            if let other, !ids.contains(other) { ids.append(other) }
        }
        return ids.compactMap { room($0) }.filter { !$0.isCloset }
    }

    /// Finds every stretch of wall two rooms share, and cuts each room's wall so that one piece of it
    /// covers exactly that stretch (the rest of the wall, if the rooms only touch along part of it, is
    /// left as its own wall). Doors and windows in a stretch are removed. Returns, for each stretch, the
    /// two pieces' ids and the distance between the rooms' faces there; nil if the rooms share no wall.
    private mutating func isolateSharedStretches(_ aID: UUID, _ bID: UUID) -> [(a: UUID, b: UUID, gap: Double)]? {
        guard let aPath = roomPath(aID), let bPath = roomPath(bID), aPath.floor == bPath.floor else { return nil }
        let roomA = floors[aPath.floor].rooms[aPath.room], roomB = floors[bPath.floor].rooms[bPath.room]
        /// The part of `wall` (in `room`) that lies alongside `other` (in `otherRoom`), as distances from the wall's start.
        func overlap(of wall: Wall, in room: Room, with other: Wall, in otherRoom: Room) -> (from: Double, to: Double) {
            let a = (room.toLocal(otherRoom.toWorld(other.start)) - wall.start).dot(wall.direction)
            let b = (room.toLocal(otherRoom.toWorld(other.end)) - wall.start).dot(wall.direction)
            return (max(0, min(a, b)), min(wall.length, max(a, b)))
        }
        // Every pair of walls the two rooms share, longest stretch first.
        var pairs: [(a: Wall, b: Wall, gap: Double, length: Double)] = []
        for pair in floors[aPath.floor].sharedWalls() {
            let forward = pair.a.roomID == aID && pair.b.roomID == bID, backward = pair.a.roomID == bID && pair.b.roomID == aID
            guard forward || backward, let wallA = wall(forward ? pair.a.wallID : pair.b.wallID),
                  let wallB = wall(forward ? pair.b.wallID : pair.a.wallID) else { continue }
            let stretch = overlap(of: wallA, in: roomA, with: wallB, in: roomB)
            pairs.append((wallA, wallB, pair.gap, stretch.to - stretch.from))
        }
        pairs.sort { $0.length > $1.length }
        // A wall that is alongside two of the other room's walls is only dealt with once (its longest stretch).
        var used: Set<UUID> = []
        pairs = pairs.filter { used.insert($0.a.id).inserted && used.insert($0.b.id).inserted }
        guard !pairs.isEmpty else { return nil }

        /// Cuts `wall` so one piece covers `stretch`, and returns that piece's id. A leftover no longer
        /// than a wall is thick is not worth keeping as its own wall, so it stays part of the piece.
        func isolate(_ wall: Wall, _ stretch: (from: Double, to: Double), in project: inout HouseProject) -> UUID? {
            // Doors and windows in the stretch go; they would only get in the way of the cuts.
            for opening in wall.openings where opening.offset + opening.width / 2 > stretch.from && opening.offset - opening.width / 2 < stretch.to {
                project.deleteOpening(opening.id)
            }
            var piece = wall.id
            // Cut at the far end first, so the distance to the near end is still measured from the same start.
            if stretch.to < wall.length - 0.15, project.splitWall(wall.id, at: stretch.to) == nil { return nil }
            if stretch.from > 0.15 {
                guard let second = project.splitWall(wall.id, at: stretch.from) else { return nil }
                piece = second
            }
            return piece
        }
        var work = self, result: [(a: UUID, b: UUID, gap: Double)] = []
        for pair in pairs {
            guard let pieceA = isolate(pair.a, overlap(of: pair.a, in: roomA, with: pair.b, in: roomB), in: &work),
                  let pieceB = isolate(pair.b, overlap(of: pair.b, in: roomB, with: pair.a, in: roomA), in: &work) else { return nil }
            result.append((pieceA, pieceB, pair.gap))
        }
        self = work
        return result
    }

    /// Merges room `otherID` into room `roomID`: the wall between them is removed wherever they share
    /// one, and the two floors join into one. The merged room keeps `roomID`'s name, id, flooring and
    /// views, and gains the other room's walls, furniture, zones, devices and closets. If the rooms only
    /// touch along part of a wall, the rest of that wall stays. Returns false if they share no wall.
    @discardableResult
    mutating func mergeRooms(_ roomID: UUID, with otherID: UUID) -> Bool {
        var work = self
        guard roomID != otherID, let pieces = work.isolateSharedStretches(roomID, otherID),
              let keepPath = work.roomPath(roomID), let otherPath = work.roomPath(otherID) else { return false }
        var kept = work.floors[keepPath.floor].rooms[keepPath.room]
        let other = work.floors[otherPath.floor].rooms[otherPath.room]
        // Everything in the other room is re-measured from the kept room's own origin and angle.
        func moved(_ p: Point2) -> Point2 { kept.toLocal(other.toWorld(p)) }
        let turn = other.rotation - kept.rotation
        let goneFromKept = kept.walls.filter { wall in pieces.contains { $0.a == wall.id } }
        let goneFromOther = other.walls.filter { wall in pieces.contains { $0.b == wall.id } }

        kept.walls.removeAll { wall in goneFromKept.contains { $0.id == wall.id } }
        for var wall in other.walls where !goneFromOther.contains(where: { $0.id == wall.id }) {
            wall.start = moved(wall.start); wall.end = moved(wall.end)
            kept.walls.append(wall)
        }
        // Across the thickness of the old wall, the two outlines are joined back up at each outer end
        // of what was removed. (A corner between two removed walls is simply gone, so it needs nothing.)
        let keptEnds = goneFromKept.flatMap { [$0.start, $0.end] }
        let otherEnds = goneFromOther.flatMap { [moved($0.start), moved($0.end)] }
        for piece in goneFromKept {
            for end in [piece.start, piece.end] where keptEnds.filter({ $0.distance(to: end) < 0.005 }).count == 1 {
                let partner = otherEnds.min { $0.distance(to: end) < $1.distance(to: end) }!
                carryOutline(&kept.walls, from: end, to: partner, like: piece)
                fuseWalls(&kept.walls, at: partner)        // a wall that was cut in two by a split becomes one again
            }
        }
        kept.furniture += other.furniture.map { var item = $0; item.position = moved(item.position); item.rotation += turn; return item }
        kept.zoneList += other.zoneList.map { var zone = $0; zone.points = zone.points.map(moved); return zone }

        work.floors[keepPath.floor].rooms[keepPath.room] = kept
        work.floors[otherPath.floor].rooms.removeAll { $0.id == otherID }
        for i in work.devices.indices where work.devices[i].roomID == otherID {
            work.devices[i].roomID = roomID
            work.devices[i].position = moved(work.devices[i].position)
        }
        for floor in work.floors.indices {
            for i in work.floors[floor].rooms.indices where work.floors[floor].rooms[i].parentRoomID == otherID {
                work.floors[floor].rooms[i].parentRoomID = roomID
            }
        }
        // Dashboard views of the room that is gone now show the merged room.
        for i in work.views.indices where work.views[i].scope == .room(otherID) { work.views[i].scope = .room(roomID) }
        work.alignOpenings(inRoom: roomID)
        self = work
        return true
    }

    /// Opens two neighbouring rooms up to each other without making them one room: wherever they share
    /// a wall, no wall is built (an open edge) and each room's floor is carried on to the middle of
    /// where the wall was, so the two floors meet. Both rooms keep their own name, flooring and contents.
    /// Returns false if they share no wall.
    @discardableResult
    mutating func openUpRooms(_ roomID: UUID, and otherID: UUID) -> Bool {
        var work = self
        guard roomID != otherID, let pieces = work.isolateSharedStretches(roomID, otherID) else { return false }
        for (id, pieceIDs) in [(roomID, pieces.map(\.a)), (otherID, pieces.map(\.b))] {
            guard let path = work.roomPath(id) else { return false }
            let room = work.floors[path.floor].rooms[path.room]
            var walls = room.walls
            // Each stretch moves half-way across the old wall: a point on its new line, and the line's direction.
            let moves: [(index: Int, point: Point2, direction: Point2)] = pieceIDs.compactMap { pieceID in
                guard let index = room.walls.firstIndex(where: { $0.id == pieceID }), let gap = pieces.first(where: { $0.a == pieceID || $0.b == pieceID })?.gap else { return nil }
                let wall = room.walls[index]
                return (index, wall.start + room.outwardNormal(of: wall) * (gap / 2), wall.direction)
            }
            for move in moves {
                let old = room.walls[move.index]
                /// Where one end of this stretch goes. If another stretch meets it at that corner, the two
                /// moved lines cross at the new corner; otherwise the end just moves straight across.
                func newEnd(_ corner: Point2) -> (point: Point2, sharesCorner: Bool) {
                    for other in moves where other.index != move.index {
                        let wall = room.walls[other.index]
                        if wall.start.distance(to: corner) < 0.005 || wall.end.distance(to: corner) < 0.005,
                           let crossing = lineCrossing(move.point, move.direction, other.point, other.direction) {
                            return (crossing, true)
                        }
                    }
                    return (move.point + move.direction * (corner - old.start).dot(move.direction), false)
                }
                let start = newEnd(old.start), end = newEnd(old.end)
                walls[move.index].start = start.point; walls[move.index].end = end.point
                walls[move.index].openEdge = true
                walls[move.index].openings = []
                // Where the stretch ended at a wall that remains, the outline is carried on to its new end.
                if !start.sharesCorner { carryOutline(&walls, from: old.start, to: start.point, like: old) }
                if !end.sharesCorner { carryOutline(&walls, from: old.end, to: end.point, like: old) }
            }
            work.floors[path.floor].rooms[path.room].walls = walls
        }
        self = work
        return true
    }
}
