import Foundation

public struct ScanIssue: Sendable {
    public let title: String
    public let advice: String
    public let center: Point2
    public let span: Double
    public let highlight: UUID
}

public extension Room {
    func scanIssues(uncertain: Set<UUID>) -> [ScanIssue] {
        var issues: [ScanIssue] = []
        func check(_ title: String, _ point: Point2, _ width: Double, _ id: UUID, _ advice: String) {
            issues.append(ScanIssue(title: title, advice: advice, center: toWorld(point),
                                    span: max(1.2, width * 1.45), highlight: id))
        }
        for (index, wall) in walls.enumerated() {
            let label = "Wall \(index + 1)"
            if !hasClosedPerimeter {
                for end in [wall.start, wall.end] where !walls.contains(where: {
                    $0.id != wall.id && distance(from: end, toSegment: $0.start, $0.end) < 0.02
                }) {
                    check("\(label) · unjoined end", end, 1, wall.id,
                          "Check this corner for a missing stretch of wall. An open end may be intentional.")
                }
            }
            if uncertain.contains(wall.id) {
                check(label, wall.midpoint, wall.length, wall.id, "Check both corners and the length of this wall.")
            }
            for opening in wall.openings where uncertain.contains(opening.id) {
                check("\(opening.kind.rawValue.capitalized) · wall \(index + 1)", wall.point(at: opening.offset),
                      opening.width, opening.id, "Check the width and position of this opening.")
            }
        }
        for item in furniture where uncertain.contains(item.id) {
            check(item.name, item.position, max(item.size.width, item.size.depth), item.id,
                  "Check the object's size and position. You can adjust it on the Mac.")
        }
        return issues
    }
}

public extension ScanRoom {
    /// Keep the previous world centre. The new AR session can have a different
    /// origin, heading and floor height. Only old markers need reprojection.
    func replacingCapture(with capture: ScanRoom, turn: Double = 0) -> ScanRoom {
        var report = ScanImportReport()
        let old = ScanImporter.room(from: self, report: &report)
        var fresh = capture
        fresh.name = name
        fresh.id = id
        fresh.sharesCoordinatesWithPrevious = false
        fresh.alignOffset = .zero
        fresh.alignRotation = 0
        let measured = ScanImporter.room(from: fresh, report: &report)
        fresh.alignOffset = old.origin - measured.origin
        fresh.alignRotation = old.rotation + turn
        fresh.captureHeading = (captureHeading ?? 0) + turn
        var placed = measured
        placed.origin = old.origin
        placed.rotation = fresh.alignRotation
        var retained = devices ?? []
        let originals = ScanImporter.devices(from: self, placedIn: old)
        for i in retained.indices {
            retained[i].position = ScanImporter.scanPosition(ofPlanPoint: old.toWorld(originals[i].position),
                height: originals[i].height, in: fresh, drawnAs: placed)
        }
        let ids = Set(retained.map(\.id))
        retained += (capture.devices ?? []).filter { !ids.contains($0.id) }
        fresh.devices = retained.isEmpty ? nil : retained
        return fresh
    }
}

public struct ScanPlacement: Sendable {
    public let label: String
    public let rooms: [ScanRoom]
}

public extension ScanBundle {
    mutating func saveCapture(_ room: ScanRoom, replacing: Bool) {
        guard replacing else { rooms.append(room); return }
        guard let index = rooms.firstIndex(where: { $0.id == room.id }) else { return }
        rooms[index] = room
        if index + 1 < rooms.count { rooms[index + 1].sharesCoordinatesWithPrevious = false }
    }

    /// Move a continuous capture as one rigid group. Prefer doorways,
    /// then offer pairs of similarly sized walls with opposing outer faces.
    func placements(for id: UUID) -> [ScanPlacement] {
        guard let index = rooms.firstIndex(where: { $0.id == id }) else { return [] }
        var first = index, last = index
        while first > 0 && rooms[first].sharesCoordinatesWithPrevious { first -= 1 }
        while last + 1 < rooms.count && rooms[last + 1].sharesCoordinatesWithPrevious { last += 1 }
        let group = first...last
        let converted = ScanImporter.rooms(from: self).rooms
        var fixed = Floor(name: name)
        fixed.rooms = rooms.indices.filter { !group.contains($0) }.map { converted[$0] }
        let moving = Array(converted[group])
        var results: [ScanPlacement] = []
        func offer(_ label: String, _ angle: Double, _ shift: Point2) {
            var copy = rooms
            for i in group {
                let origin = converted[i].origin
                let delta = origin.rotated(by: angle) + shift - origin
                copy[i].alignOffset = copy[i].alignOffset + delta
                copy[i].alignRotation += angle
            }
            results.append(ScanPlacement(label: label, rooms: copy))
        }
        for match in fixed.matches(for: moving).prefix(12) {
            offer("Doorway · \(match.roomName) ↔ \(match.targetName)", match.angle, match.translation)
        }
        let source = converted[index]
        var pairs: [(Double, Room, Wall, Wall)] = []
        for target in fixed.rooms {
            for a in source.walls where a.length >= 1 {
                for b in target.walls where abs(a.length - b.length) <= 0.25 {
                    pairs.append((abs(a.length - b.length), target, a, b))
                }
            }
        }
        for (_, target, a, b) in pairs.sorted(by: { $0.0 < $1.0 }).prefix(64) {
            guard results.count < 16 else { break }
            let out = target.outwardNormal(of: b).rotated(by: target.rotation)
            let inward = source.outwardNormal(of: a).rotated(by: source.rotation) * -1
            let angle = atan2(inward.cross(out), inward.dot(out))
            let shift = target.toWorld(b.midpoint) + out * max(a.thickness, b.thickness)
                - source.toWorld(a.midpoint).rotated(by: angle)
            let blocked = moving.contains { room in
                var next = room
                next.origin = room.origin.rotated(by: angle) + shift
                next.rotation += angle
                return fixed.rooms.contains { next.overlapsFloor(of: $0) }
            }
            if !blocked { offer("Wall · \(source.name) ↔ \(target.name)", angle, shift) }
        }
        return results
    }
}
