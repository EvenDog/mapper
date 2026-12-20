import Foundation

/// A review priority based on recorded evidence, not a probability of accuracy.
public struct ScanQuality: Sendable {
    public let score: Int
    public let advice: [String]
    public var rating: String { score >= 90 ? "Strong" : score >= 70 ? "Check details" : "Review coverage" }
}

public extension ScanRoom {
    var quality: ScanQuality {
        var report = ScanImportReport()
        return quality(of: ScanImporter.room(from: self, report: &report))
    }

    func quality(of room: Room) -> ScanQuality {
        var points = 100
        var advice: [String] = []
        if room.walls.count < 3 {
            points = room.walls.isEmpty ? 0 : 35
            advice.append("Sweep all the way around the room, including the wall behind you.")
        } else if !room.hasClosedPerimeter || room.crossesItself {
            points -= 40
            advice.append("Revisit open corners or crossed walls. Follow each wall to the next corner.")
        }
        let structure = surfaces.filter { $0.category != .floor }
        let missing = structure.count - room.walls.count - room.walls.reduce(0) { $0 + $1.openings.count }
        if missing > 0 {
            points -= 20
            advice.append("Some surfaces couldn’t be placed. Sweep each opening together with its surrounding wall.")
        }
        let low = structure.filter { $0.confidence == .low }.count
        let medium = structure.filter { $0.confidence == .medium }.count
        points -= min(50, 15 * low + 4 * medium)
        if low + medium > 0 {
            advice.append("Recheck walls and openings from a second angle. Less certain measurements · \(low + medium)")
        }
        let objectsLow = objects.filter { $0.confidence == .low }.count
        points -= min(15, objectsLow * 5 + objects.filter { $0.confidence == .medium }.count)
        if objectsLow > 0 {
            points = min(points, 89)
            advice.append("Check the highlighted furniture from another angle.")
        }
        return ScanQuality(score: max(0, points), advice: advice)
    }

    /// Keep today's placement and device edits, including intentional deletions.
    func restoring(_ snapshot: ScanRoom) -> ScanRoom? {
        guard snapshot.id == id else { return nil }
        var capture = snapshot
        capture.devices = nil
        return replacingCapture(with: capture, turn: (snapshot.captureHeading ?? 0) - (captureHeading ?? 0))
    }
}

public struct HouseScanIssue: Sendable {
    public enum Kind: Sendable { case outline, overlap, gap, doorway, height }
    public let kind: Kind
    public let title: String
    public let advice: String
    public let highlights: Set<UUID>
}

public extension Floor {
    /// Compare in world coordinates. Ordinary wall thickness is not a missing strip of floor.
    func scanChecks() -> [HouseScanIssue] {
        var issues: [HouseScanIssue] = []
        var connected = Set<UUID>()
        var nearAnotherRoom = Set<Int>()
        // Computing the outward direction walks the perimeter. Do it once per wall.
        let normals = rooms.map { room in
            room.walls.map { room.outwardNormal(of: $0).rotated(by: room.rotation) }
        }
        for (i, a) in rooms.enumerated() {
            if !a.hasClosedPerimeter || a.crossesItself {
                issues.append(.init(kind: .outline, title: "Incomplete outline · \(a.name)",
                    advice: "Check for missing walls or crossed corners.", highlights: Set(a.walls.map(\.id))))
            }
            for j in rooms.indices.dropFirst(i + 1) {
                let b = rooms[j]
                let pair = "\(a.name) and \(b.name)"
                let overlap = a.hasClosedPerimeter && b.hasClosedPerimeter && a.overlapsFloor(of: b)
                if overlap {
                    issues.append(.init(kind: .overlap, title: "Overlapping floors · \(pair)",
                        advice: "Check placement in Line Up Rooms. A closet may sit inside another room.",
                        highlights: Set((a.walls + b.walls).map(\.id))))
                }
                var gap: Set<UUID> = []
                var adjacent = false
                for (wi, w) in a.walls.enumerated() {
                    let normal = normals[i][wi]
                    let axis = w.direction.rotated(by: a.rotation)
                    let start = a.toWorld(w.start)
                    for (vi, v) in b.walls.enumerated() {
                        guard normal.dot(normals[j][vi]) < -0.995 else { continue }
                        let p = b.toWorld(v.start) - start, q = b.toWorld(v.end) - start
                        let span = min(w.length, max(p.dot(axis), q.dot(axis))) - max(0, min(p.dot(axis), q.dot(axis)))
                        let separation = ((p + q) * 0.5).dot(normal)
                        guard span > 0.3, separation >= -0.03, separation <= 0.75 else { continue }
                        if separation > max(w.thickness, v.thickness) + 0.10 {
                            if span >= 1 && !overlap { gap.formUnion([w.id, v.id]) }
                            continue
                        }
                        adjacent = true
                        for door in w.openings where door.kind != .window {
                            for other in v.openings where other.kind != .window {
                                let diff = a.toWorld(w.point(at: door.offset)) - b.toWorld(v.point(at: other.offset))
                                if abs(diff.dot(axis)) <= 0.15 && abs(door.width - other.width) <= 0.18 {
                                    connected.formUnion([door.id, other.id])
                                }
                            }
                        }
                    }
                }
                if adjacent || overlap || !gap.isEmpty { nearAnotherRoom.formUnion([i, j]) }
                if !gap.isEmpty {
                    issues.append(.init(kind: .gap, title: "Possible gap · \(pair)",
                        advice: "Check the space between facing walls before moving either room.", highlights: gap))
                }
                if adjacent, let h = a.typicalHeight, let k = b.typicalHeight, abs(h - k) > 0.25 {
                    issues.append(.init(kind: .height, title: "Different ceiling heights · \(pair)",
                        advice: "Check the tops of the walls. A step in the ceiling may be intentional.",
                        highlights: Set((a.walls + b.walls).map(\.id))))
                }
            }
        }
        if rooms.count > 1 {
            let isolated = rooms.indices.filter { !nearAnotherRoom.contains($0) && rooms[$0].hasClosedPerimeter }
            if !isolated.isEmpty {
                let names = isolated.map { rooms[$0].name }.joined(separator: ", ")
                issues.append(.init(kind: .gap, title: "Separated rooms · \(names)",
                    advice: "No neighbouring walls found. Check for a missing space or a detached building.",
                    highlights: Set(isolated.flatMap { rooms[$0].walls.map(\.id) })))
            }
            for room in rooms {
                let unmatched = room.walls.flatMap(\.openings).filter { $0.kind != .window && !connected.contains($0.id) }
                if !unmatched.isEmpty {
                    issues.append(.init(kind: .doorway, title: "Unmatched doorway · \(room.name)",
                        advice: "Check the other side of each highlighted passage. Exterior doors can stay unmatched.",
                        highlights: Set(unmatched.map(\.id))))
                }
            }
        }
        return issues
    }
}

private extension Room {
    var typicalHeight: Double? {
        let heights = walls.map(\.height).sorted()
        return heights.isEmpty ? nil : heights[heights.count / 2]
    }
}

public extension ScanBundle {
    /// Called only at session end. Never move an earlier session or overwrite manual placement.
    mutating func alignLatestSession() -> Bool {
        guard var first = rooms.indices.last else { return false }
        while first > 0 && rooms[first].sharesCoordinatesWithPrevious { first -= 1 }
        guard first > 0, rooms[first...].allSatisfy({ $0.alignOffset == .zero && $0.alignRotation == 0 }) else { return false }
        let converted = ScanImporter.rooms(from: self).rooms
        guard zip(rooms, converted).allSatisfy({ scan, room in
            room.hasClosedPerimeter && !room.crossesItself &&
            !scan.surfaces.contains { $0.category != .floor && ($0.confidence == .low || $0.isCurved == true) }
        }) else { return false }
        var fixed = Floor(name: name)
        fixed.rooms = Array(converted[..<first])
        let moving = Array(converted[first...])
        let matches = fixed.matches(for: moving)
        guard matches.count == 1, let match = matches.first, match.difference <= 0.04 else { return false }

        // Door width alone is weak evidence. Require the supporting wall ends to agree too.
        func support(_ group: [Room], _ id: UUID) -> (Room, Wall, Opening)? {
            for room in group {
                for wall in room.walls {
                    if let opening = wall.openings.first(where: { $0.id == id }) { return (room, wall, opening) }
                }
            }
            return nil
        }
        guard let (source, a, door) = support(moving, match.incomingID),
              let (target, b, other) = support(fixed.rooms, match.targetID),
              other.kind == door.kind, abs(door.height - other.height) <= 0.07,
              abs(a.length - b.length) <= 0.10,
              abs((match.placed(source).toWorld(a.midpoint) - target.toWorld(b.midpoint))
                .dot(b.direction.rotated(by: target.rotation))) <= 0.08 else { return false }
        for i in first..<rooms.count {
            rooms[i].alignOffset = match.placed(converted[i]).origin - converted[i].origin
            rooms[i].alignRotation = match.angle
        }
        return true
    }
}
