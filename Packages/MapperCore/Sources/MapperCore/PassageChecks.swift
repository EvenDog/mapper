import Foundation

public struct PassageIssue: Sendable {
    public enum Kind: Sendable { case swing, approach, narrow }
    public let kind: Kind
    public let name: String
    public let roomName: String
    public let width: Double?
    public let openingID: UUID?
    public let furnitureID: UUID?
    public let highlights: Set<UUID>
}

private extension Furniture {
    var blocksPassage: Bool {
        elevation < 2 && elevation + size.height > 0.035 &&
        !["rug", "roundRug", "lawn", "patio", "deck", "driveway", "walkway"].contains(kind)
    }

    /// Clip the oriented footprint to the positive quadrant of the hinge.
    /// The nearest surviving edge intersects a quarter-circle if it is within the leaf radius.
    func blocksSwing(at hinge: Point2, along: Point2, side: Point2, radius: Double) -> Bool {
        let half = Point2(size.width / 2, size.depth / 2)
        var polygon = [half, Point2(-half.x, half.y), half * -1, Point2(half.x, -half.y)].map { corner in
            let offset = position + corner.rotated(by: rotation) - hinge
            return Point2(offset.dot(along), offset.dot(side))
        }
        for axis in [Point2(1, 0), Point2(0, 1)] {
            var kept: [Point2] = []
            guard var previous = polygon.last else { return false }
            for point in polygon {
                let a = previous.dot(axis), b = point.dot(axis)
                if (a < 0) != (b < 0) { kept.append(previous + (point - previous) * (a / (a - b))) }
                if b >= 0 { kept.append(point) }
                previous = point
            }
            polygon = kept
        }
        return polygon.indices.contains { i in
            distance(from: .zero, toSegment: polygon[i], polygon[(i + 1) % polygon.count]) < radius - 0.005
        }
    }
}

public extension Floor {
    /// Planning hints only. Work in world coordinates to include the far side of shared doors.
    func passageIssues(minimum: Double = 0.76) -> [PassageIssue] {
        var issues: [PassageIssue] = []
        let solids = rooms.flatMap { room in
            room.furniture.filter(\.blocksPassage).map { local in
                var item = local
                item.position = room.toWorld(local.position)
                item.rotation += room.rotation
                return item
            }
        }
        for room in rooms {
            for wall in room.walls where !wall.isOpenEdge {
                let out = room.outwardNormal(of: wall).rotated(by: room.rotation)
                let direction = wall.direction.rotated(by: room.rotation)
                for door in wall.openings where door.kind != .window && !door.isNiche && door.drawsItsDoorOrWindow {
                    let trim = door.sidelightWidths
                    let width = door.width - trim.start - trim.end
                    guard width > 0 else { continue }
                    let center = room.toWorld(wall.point(at: door.offset + (trim.start - trim.end) / 2))
                    let title = door.resolvedStyle?.label ?? "Opening"
                    if width < minimum {
                        issues.append(.init(kind: .narrow, name: title, roomName: room.name, width: width,
                            openingID: door.id, furnitureID: nil, highlights: [door.id]))
                    }
                    let along = direction * (door.hingeAtEnd == true ? -1 : 1)
                    let side = out * (door.swingsOut == true ? 1 : -1)
                    let face = center + out * (door.swingsOut == true ? wall.thickness : 0)
                    let hinge = face - along * (width / 2)
                    var leaves: [(Point2, Point2, Point2, Double)] = []
                    switch door.resolvedStyle {
                    case .hinged, .entry, .dutch: leaves = [(hinge, along, side, width)]
                    case .double:
                        leaves = [(hinge, along, side, width / 2), (hinge + along * width, along * -1, side, width / 2)]
                    case .pivot:
                        let pin = hinge + along * (width * 0.2)
                        leaves = [(pin, along, side, width * 0.8), (pin, along * -1, side * -1, width * 0.2)]
                    case .cafe:
                        for n in [out, out * -1] {
                            let mid = center + out * (wall.thickness / 2)
                            leaves += [(mid - along * (width / 2), along, n, width / 2),
                                       (mid + along * (width / 2), along * -1, n, width / 2)]
                        }
                    default: break
                    }
                    for item in solids where item.elevation < door.height {
                        let offset = item.position - center
                        guard offset.length < max(width, minimum) + wall.thickness + hypot(item.size.width, item.size.depth) else { continue }
                        let swing = leaves.contains { item.blocksSwing(at: $0.0, along: $0.1, side: $0.2, radius: $0.3) }
                        // A clear approach should extend on both sides of the threshold.
                        var approach = item
                        approach.id = door.id
                        approach.rotation = atan2(direction.y, direction.x)
                        approach.position = center + out * (wall.thickness / 2)
                        approach.size.width = min(width, minimum)
                        approach.size.depth = minimum * 2 + wall.thickness
                        if swing || approach.overlaps(item) {
                            issues.append(.init(kind: swing ? .swing : .approach, name: item.name + " · " + title,
                                roomName: room.name, width: nil, openingID: door.id, furnitureID: item.id,
                                highlights: [door.id, item.id]))
                        }
                    }
                }
            }

            // Only report sustained channels between parallel faces, not tiny decorative gaps.
            let pieces = room.furniture.filter { $0.blocksPassage && $0.elevation < 0.5 }
            for (i, item) in pieces.enumerated() {
                let directions = [Point2(1, 0).rotated(by: item.rotation), Point2(0, 1).rotated(by: item.rotation)]
                for axis in directions {
                    let tangent = axis.perpendicular
                    func check(_ center: Point2, _ depth: Double, _ span: Double, _ id: UUID, _ name: String) {
                        let d = center - item.position
                        let gap = abs(d.dot(axis)) - item.reach(axis) - depth
                        let offset = d.dot(tangent), half = item.reach(tangent)
                        let run = min(half, offset + span) - max(-half, offset - span)
                        guard gap >= 0.30, gap < minimum, run >= 0.60 else { return }
                        issues.append(.init(kind: .narrow, name: item.name + " · " + name, roomName: room.name,
                                            width: gap, openingID: nil, furnitureID: item.id, highlights: [item.id, id]))
                    }
                    for other in pieces.dropFirst(i + 1) where abs(sin(2 * (item.rotation - other.rotation))) < 0.04 {
                        check(other.position, other.reach(axis), other.reach(tangent), other.id, other.name)
                    }
                    for wall in room.walls where !wall.isCurved && !wall.isOpenEdge && abs(wall.direction.dot(axis)) < 0.02 {
                        check(wall.midpoint, 0, wall.length / 2, wall.id, "Wall")
                    }
                }
            }
        }
        return issues
    }
}
