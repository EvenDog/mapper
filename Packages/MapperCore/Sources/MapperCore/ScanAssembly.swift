// ScanAssembly.swift — reversible placement and geometry suggestions for scan review.
import Foundation

public struct DoorMatch: Sendable {
    public let roomName: String
    public let targetName: String
    public let incomingID: UUID
    public let targetID: UUID
    public let angle: Double
    public let translation: Point2
    public let difference: Double

    public func placed(_ room: Room) -> Room {
        var result = room
        result.origin = room.origin.rotated(by: angle) + translation
        result.rotation += angle
        return result
    }
}

public extension Room {
    var suggestedScanName: String? {
        let kinds = Set(furniture.map(\.kind))
        let kitchen = !kinds.isDisjoint(with: ["stove","refrigerator","dishwasher"])
        if kitchen && kinds.contains("sofa") { return "Open Kitchen and Living Room" }
        if kitchen { return "Kitchen" }
        if kinds.contains("bed") { return "Bedroom" }
        if !kinds.isDisjoint(with: ["toilet","bathtub"]) { return "Bathroom" }
        if kinds.contains("washer") { return "Laundry Room" }
        if kinds.contains("sofa") { return "Living Room" }
        if kinds.contains("officeChair") { return "Office" }
        if kinds.contains("diningTable") { return "Dining Room" }
        guard let b = Bounds2(points: floorPolygon), hasClosedPerimeter else { return nil }
        let short = min(b.width,b.height), long = max(b.width,b.height)
        if short < 2 && long > short * 2.5 { return "Hallway" }
        if short < 2 && short * long < 5 && kinds.isSubset(of: ["cabinet","bookshelf","wardrobe"]) { return "Closet" }
        return nil
    }

    /// Intersection of the actual floor triangles, so an L-shaped recess stays available.
    func overlapsFloor(of other: Room) -> Bool {
        let a = floorPolygon.map(toWorld), b = other.floorPolygon.map(other.toWorld)
        guard let x = Bounds2(points: a), let y = Bounds2(points: b),
              min(x.max.x,y.max.x) - max(x.min.x,y.min.x) > 0.015,
              min(x.max.y,y.max.y) - max(x.min.y,y.min.y) > 0.015 else { return false }
        let ia = triangulate(a), ib = triangulate(b)
        for i in stride(from: 0, to: ia.count, by: 3) {
            let p = ia[i...i+2].map { a[$0] }
            for j in stride(from: 0, to: ib.count, by: 3) {
                let q = ib[j...j+2].map { b[$0] }
                var separated = false
                for triangle in [p,q] {
                    for k in 0..<3 {
                        let axis = (triangle[k] - triangle[(k+1)%3]).normalized.perpendicular
                        let s = p.map { $0.dot(axis) }, t = q.map { $0.dot(axis) }
                        if min(s.max()!,t.max()!) - max(s.min()!,t.min()!) <= 0.01 { separated = true; break }
                    }
                    if separated { break }
                }
                if !separated { return true }
            }
        }
        return false
    }

    /// Only run on newly converted walls. A curved scan must keep its original segments.
    mutating func cleanScanGeometry() {
        guard !walls.contains(where: { $0.isCurved || $0.geometryLocked == true }) else { return }
        let original = self
        for i in walls.indices {
            var unique: [Opening] = []
            for o in walls[i].openings {
                if !unique.contains(where: { $0.kind == o.kind && abs($0.offset-o.offset) < 0.045 &&
                    abs($0.width-o.width) < 0.08 && abs($0.sill-o.sill) < 0.08 && abs($0.height-o.height) < 0.08 }) {
                    unique.append(o)
                }
            }
            walls[i].openings = unique
        }

        // Merge only degree-two junctions. A partition meeting a wall is intentional.
        merge: while walls.count > 3 {
            for i in walls.indices {
                for j in walls.indices where j > i {
                    var a = walls[i], b = walls[j]
                    guard abs(a.direction.cross(b.direction)) < 0.0175, abs(a.height-b.height) < 0.05 else { continue }
                    func reverse(_ w: inout Wall) {
                        let length = w.length
                        (w.start,w.end) = (w.end,w.start)
                        for k in w.openings.indices { w.openings[k].offset = length - w.openings[k].offset }
                    }
                    if min(a.start.distance(to: b.start),a.start.distance(to: b.end)) < 0.01 { reverse(&a) }
                    if a.end.distance(to: b.end) < 0.01 { reverse(&b) }
                    guard a.end.distance(to: b.start) < 0.01, a.direction.dot(b.direction) > 0,
                          walls.flatMap({ [$0.start,$0.end] }).filter({ $0.distance(to: a.end) < 0.01 }).count == 2 else { continue }
                    for k in b.openings.indices { b.openings[k].offset += a.length }
                    a.end = b.end
                    a.openings += b.openings
                    walls[i] = a
                    walls.remove(at: j)
                    continue merge
                }
            }
            break
        }

        // Fit each edge to the dominant axis or its perpendicular. A single deliberate
        // diagonal disables squaring, and no corner may shift more than five centimetres.
        guard hasClosedPerimeter, let axis = walls.max(by: { $0.length < $1.length })?.direction else { return }
        let angle = atan2(axis.y,axis.x)
        let local = walls.map { ($0.start.rotated(by: -angle),$0.end.rotated(by: -angle)) }
        var corrected: [Point2:Point2] = [:]
        for (a,b) in local {
            let d = (b-a).normalized
            guard min(abs(d.x),abs(d.y)) < 0.035 else { return }
            for p in [a,b] {
                var q = corrected[p] ?? p
                if abs(d.x) < 0.035 { q.x = (a.x+b.x)/2 } else { q.y = (a.y+b.y)/2 }
                corrected[p] = q
            }
        }
        guard corrected.allSatisfy({ $0.key.distance(to: $0.value) <= 0.05 }) else { return }
        for i in walls.indices {
            walls[i].start = corrected[local[i].0]!.rotated(by: angle)
            walls[i].end = corrected[local[i].1]!.rotated(by: angle)
            for k in walls[i].openings.indices {
                let o = walls[i].openings[k]
                walls[i].openings[k].offset = min(max(o.width/2,o.offset), walls[i].length-o.width/2)
            }
        }
        if crossesItself || !hasClosedPerimeter || walls.contains(where: { w in w.openings.contains { $0.width > w.length } }) { self = original }
    }
}

public extension Floor {
    /// A rigid transform is applied to the entire continuous scan, never one wall at a time.
    func matches(for incoming: [Room]) -> [DoorMatch] {
        var matches: [DoorMatch] = []
        for room in incoming {
            for w in room.walls where !w.isCurved && !w.isOpenEdge {
                let n = room.outwardNormal(of: w).rotated(by: room.rotation)
                for o in w.openings where o.kind != .window && !o.isNiche && o.linkedOpeningID == nil {
                    let center = room.toWorld(w.point(at: o.offset))
                    for target in rooms {
                        for wall in target.walls where !wall.isCurved && !wall.isOpenEdge {
                            for door in wall.openings where door.kind != .window && !door.isNiche && door.linkedOpeningID == nil {
                                let error = abs(o.width-door.width)
                                guard error <= 0.14, abs(o.height-door.height) < 0.22,
                                      min(o.offset,w.length-o.offset) >= door.width/2 + 0.019,
                                      door.height <= w.height + 0.001 else { continue }
                                let out = target.outwardNormal(of: wall).rotated(by: target.rotation)
                                let rotation = atan2(n.cross(out * -1), n.dot(out * -1))
                                let destination = target.toWorld(wall.point(at: door.offset)) + out * max(w.thickness,wall.thickness)
                                let match = DoorMatch(roomName: room.name, targetName: target.name, incomingID: o.id,
                                    targetID: door.id, angle: rotation, translation: destination-center.rotated(by: rotation),
                                    difference: error)
                                if !incoming.map(match.placed).contains(where: { moved in rooms.contains { moved.overlapsFloor(of: $0) } }) {
                                    matches.append(match)
                                }
                            }
                        }
                    }
                }
            }
        }
        return matches.sorted { $0.difference < $1.difference }
    }
}

public extension HouseProject {
    mutating func linkMatchedDoors(_ match: DoorMatch) {
        guard let a = openingLocation(match.incomingID), let b = openingLocation(match.targetID),
              a.path.floor == b.path.floor, let existing = opening(match.targetID),
              existing.linkedOpeningID == nil, opening(match.incomingID)?.linkedOpeningID == nil else { return }
        let wall = floors[a.path.floor].rooms[a.path.room].walls[a.wall]
        let offset = wall.openings[a.opening].offset
        guard min(offset,wall.length-offset) >= existing.width/2 - 0.001 else { return }
        var copy = existing
        copy.id = match.incomingID; copy.offset = offset; copy.linkedOpeningID = existing.id
        floors[a.path.floor].rooms[a.path.room].walls[a.wall].openings[a.opening] = copy
        floors[b.path.floor].rooms[b.path.room].walls[b.wall].openings[b.opening].linkedOpeningID = copy.id
        alignOpenings(inRoom: floors[b.path.floor].rooms[b.path.room].id)
    }
}
