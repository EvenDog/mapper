import Foundation

public struct CleanupOptions: Equatable, Sendable {
    public var duplicates = true
    public var gaps = true
    public var straighten = true
    public var align = true
    public init() {}
}

public struct CleanupPreview: Sendable {
    public var project: HouseProject
    public var changes: [String] = []
    public var protectedRooms: [String] = []
    public var highlights: Set<UUID> = []
}

private extension Room {
    mutating func removeDuplicates() {
        var kept: [Wall] = []
        for var wall in walls {
            var holes: [Opening] = []
            for hole in wall.openings {
                if holes.contains(where: { other in
                    var copy = hole
                    copy.id = other.id
                    copy.offset = other.offset
                    return abs(hole.offset - other.offset) < 0.02 && copy == other
                }) { continue }
                holes.append(hole)
            }
            wall.openings = holes
            if kept.contains(where: { other in
                var copy = wall
                copy.id = other.id
                copy.start = other.start
                copy.end = other.end
                let same = wall.start.distance(to: other.start) < 0.02 && wall.end.distance(to: other.end) < 0.02
                let reversed = wall.start.distance(to: other.end) < 0.02 && wall.end.distance(to: other.start) < 0.02
                if reversed && !same {
                    guard wall.openings.isEmpty else { return false }
                    swap(&copy.interiorColor, &copy.exteriorColor)
                }
                if same && copy.openings.count == other.openings.count {
                    for i in copy.openings.indices { copy.openings[i].id = other.openings[i].id }
                }
                return (same || reversed) && copy == other
            }) { continue }
            kept.append(wall)
        }
        walls = kept
    }

    mutating func straightenOutline() {
        // Reuse the scan fitter only when it leaves all wall and opening identities intact.
        var fitted = self
        fitted.cleanScanGeometry()
        guard fitted.walls.map(\.id) == walls.map(\.id),
              fitted.walls.map(\.openings) == walls.map(\.openings) else { return }
        for (a,b) in zip(walls, fitted.walls) where
            a.start.distance(to: b.start) > 0.0005 || a.end.distance(to: b.end) > 0.0005 {
            self = fitted
            return
        }
    }

    var usableOutline: Bool {
        hasClosedPerimeter && !crossesItself && area > 0.05 && walls.allSatisfy { w in
            w.length > 0.05 && w.openings.allSatisfy { o in
                o.offset >= o.width / 2 - 1e-6 && o.offset + o.width / 2 <= w.length + 1e-6
            }
        }
    }
}

public extension HouseProject {
    func cleanupPreview(floor index: Int, options: CleanupOptions = CleanupOptions()) -> CleanupPreview {
        var result = CleanupPreview(project: self)
        guard floors.indices.contains(index) else { return result }
        var floor = floors[index]
        let shared = floor.sharedWalls()
        let hidden = views.reduce(into: Set<UUID>()) { $0.formUnion($1.hiddenWallIDs) }
        var anchors: [Room] = []
        for i in floor.rooms.indices {
            let original = floor.rooms[i]
            defer { anchors.append(floor.rooms[i]) }
            guard !original.isCloset, closets(of: original.id).isEmpty,
                  !original.walls.contains(where: { w in
                      w.isCurved || w.geometryLocked == true || w.railing == true || w.isOpenEdge ||
                      hidden.contains(w.id) || w.openings.contains { $0.linkedOpeningID != nil }
                  }) else { result.protectedRooms.append(original.name); continue }
            var room = original
            var edits: [String] = []
            if options.duplicates {
                room.removeDuplicates()
                if room != original { edits.append("removed duplicates") }
            }
            if options.gaps {
                let before = room.walls
                ScanImporter.snapCorners(&room.walls, tolerance: 0.06)
                if before != room.walls { edits.append("joined corners") }
            }
            if options.straighten && room.hasClosedPerimeter {
                let before = room.walls
                room.straightenOutline()
                if before != room.walls { edits.append("straightened walls") }
            }
            guard room.usableOutline else { result.protectedRooms.append(original.name); continue }
            let others = floor.rooms.filter { $0.id != room.id }
            func overlaps(_ candidate: Room) -> Bool {
                others.contains { !$0.isCloset && candidate.overlapsFloor(of: $0) }
            }
            // Anchor earlier rooms. Never detach an existing shared side to chase another room.
            let pairs = shared.filter { $0.a.roomID == room.id || $0.b.roomID == room.id }
            if options.align && !anchors.isEmpty && pairs.count <= 1 &&
                pairs.allSatisfy({ $0.b.roomID == room.id }) {
                var staging = self
                staging.floors[index].rooms = anchors.filter { !$0.isCloset } + [room]
                let shift = staging.snapAdjustment(forRoom: room.id, tolerance: 0.075)
                var moved = room
                moved.origin = room.origin + shift
                if shift.length > 0.001 && shift.length <= 0.10 && !overlaps(moved) {
                    room = moved
                    edits.append("aligned by " + LengthFormatter.string(shift.length, units: units))
                }
            }
            guard !edits.isEmpty else { continue }
            guard !overlaps(room) else { result.protectedRooms.append(original.name); continue }
            floor.rooms[i] = room
            result.highlights.insert(room.id)
            result.changes.append(room.name + " · " + edits.joined(separator: ", "))
        }
        result.project.floors[index] = floor
        return result
    }
}
