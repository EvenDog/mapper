import Foundation

extension Wall {
    func sameGeometry(as other: Wall) -> Bool {
        start == other.start && end == other.end && bulge == other.bulge &&
        height == other.height && thickness == other.thickness &&
        openEdge == other.openEdge && railing == other.railing
    }
}

public struct RectangularSpans: Sendable {
    public let width, depth: Double
    let right, bottom: UUID
}

public extension Room {
    /// Use the room's own axes, including a scan taken at an angle to the world grid.
    var rectangularSpans: RectangularSpans? {
        guard hasClosedPerimeter, walls.count == 4, walls.allSatisfy({ !$0.isCurved }),
              let horizontal = walls.max(by: { abs($0.direction.x) < abs($1.direction.x) }) else { return nil }
        let x = horizontal.direction * (horizontal.direction.x < 0 ? -1 : 1), y = x.perpendicular
        let rows = walls.filter { abs($0.direction.cross(x)) < 0.0001 }
        let columns = walls.filter { abs($0.direction.cross(y)) < 0.0001 }
        guard rows.count == 2, columns.count == 2 else { return nil }
        let sides = columns.sorted { $0.midpoint.dot(x) < $1.midpoint.dot(x) }
        let ends = rows.sorted { $0.midpoint.dot(y) < $1.midpoint.dot(y) }
        return RectangularSpans(width: (sides[1].midpoint - sides[0].midpoint).dot(x),
                                depth: (ends[1].midpoint - ends[0].midpoint).dot(y),
                                right: sides[1].id, bottom: ends[1].id)
    }

    var crossesItself: Bool {
        let p = floorPolygon
        for i in p.indices {
            for j in p.indices where j > i {
                let a = p[i], b = p[(i+1)%p.count], c = p[j], d = p[(j+1)%p.count]
                if (b-a).cross(c-a) * (b-a).cross(d-a) < -1e-10 &&
                    (d-c).cross(a-c) * (d-c).cross(b-c) < -1e-10 { return true }
            }
        }
        return false
    }
}

public extension HouseProject {
    /// Anchor the upper left corner. Both dimensions succeed or neither is applied.
    @discardableResult
    mutating func resizeRectangle(_ id: UUID, width: Double? = nil, depth: Double? = nil) -> Bool {
        guard let spans = room(id)?.rectangularSpans else { return false }
        var draft = self
        for (wallID, old, value) in [(spans.right, spans.width, width), (spans.bottom, spans.depth, depth)] {
            guard let value, abs(value-old) > 1e-7 else { continue }
            guard value.isFinite, value > 0.05, let room = draft.room(id), let wall = draft.wall(wallID),
                  draft.moveWall(wallID, by: room.outwardNormal(of: wall) * (value-old)) else { return false }
        }
        self = draft
        return true
    }

    /// Central check for edits which can move many corners at once, including split and join.
    func respectsLocks(in original: HouseProject) -> Bool {
        for r in original.allRooms {
            for old in r.walls where old.geometryLocked == true {
                guard let w = wall(old.id), old.sameGeometry(as: w) else { return false }
            }
        }
        return true
    }
}
