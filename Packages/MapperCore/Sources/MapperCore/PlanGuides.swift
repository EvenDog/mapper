import Foundation

/// Endpoints in house coordinates so the canvas can draw guides in rotated rooms.
public struct PlanGuide: Sendable {
    public enum Kind: Sendable { case alignment, spacing, clearance }
    public let kind: Kind
    public let start: Point2
    public let end: Point2
}

public extension Room {
    /// Work along the room axes using projected extents, including for turned pieces.
    func guidedPlacement(of original: Furniture, tolerance: Double = 0.06) -> FurniturePlacement {
        var proposal = placement(of: original)
        guard proposal.support == nil else { return proposal }
        let neighbours = furniture.filter { $0.id != original.id && $0.kind != "rug" && $0.kind != "roundRug" }
        let axes = [Point2(1, 0), Point2(0, 1)]
        var item = proposal.item
        var guides: [PlanGuide] = []
        for axis in axes {
            let cross = axis.perpendicular
            let center = item.position.dot(axis), row = item.position.dot(cross)
            let extent = item.reach(axis)
            func point(_ x: Double, _ y: Double) -> Point2 { toWorld(axis * x + cross * y) }
            let sameRow = neighbours.filter { abs($0.position.dot(cross) - row) < item.reach(cross) + $0.reach(cross) }
            let left = sameRow.map { $0.position.dot(axis) + $0.reach(axis) }.filter { $0 <= center - extent }.max()
            let right = sameRow.map { $0.position.dot(axis) - $0.reach(axis) }.filter { $0 >= center + extent }.min()
            var delta = 0.0
            var lines: [PlanGuide] = []
            if let left, let right, abs((left + right) / 2 - center) <= tolerance {
                let middle = (left + right) / 2
                delta = middle - center
                lines = [PlanGuide(kind: .spacing, start: point(left, row), end: point(middle - extent, row)),
                         PlanGuide(kind: .spacing, start: point(middle + extent, row), end: point(right, row))]
            } else {
                var best = tolerance
                for other in neighbours {
                    let across = other.position.dot(cross)
                    guard abs(across - row) >= item.reach(cross) + other.reach(cross) - 0.001 else { continue }
                    for side in [0.0, -1, 1] {
                        let target = other.position.dot(axis) + other.reach(axis) * side
                        let shift = target - (center + extent * side)
                        guard abs(shift) < best else { continue }
                        best = abs(shift)
                        delta = shift
                        lines = [PlanGuide(kind: .alignment, start: point(target, row), end: point(target, across))]
                    }
                }
            }
            var candidate = item
            candidate.position = item.position + axis * delta
            // Keep wall snaps and support surfaces authoritative. A guide cannot create a collision.
            if !lines.isEmpty && proposal.wallIDs.isEmpty && !neighbours.contains(where: { candidate.overlaps($0) }) {
                let check = placement(of: candidate)
                if check.wallIDs.isEmpty && check.support == nil {
                    item = candidate
                    guides += lines
                }
            }
        }
        proposal = placement(of: item)
        var nearest: (Double, PlanGuide)?
        for wall in walls where !wall.isOpenEdge && !wall.isCurved {
            let normal = outwardNormal(of: wall)
            let along = (item.position - wall.start).dot(wall.direction)
            let gap = (wall.start - item.position).dot(normal) - item.reach(normal)
            guard gap > 0.001, gap < (nearest?.0 ?? .infinity), along >= 0, along <= wall.length,
                  !wall.openings.contains(where: { abs($0.offset - along) < $0.width / 2 && $0.sill < item.elevation + item.size.height })
            else { continue }
            let end = wall.point(at: along)
            nearest = (gap, PlanGuide(kind: .clearance, start: toWorld(end - normal * gap), end: toWorld(end)))
        }
        if let nearest { guides.append(nearest.1) }
        proposal.guides = guides
        return proposal
    }
}

public extension Room {
    /// The receiver contains just the stationary pieces.
    func guidedLayout(_ moving: [Furniture], delta: Point2) -> (shift: Point2, guides: [PlanGuide])? {
        let corners = moving.flatMap { piece -> [Point2] in
            let extent = Point2(piece.reach(Point2(1, 0)), piece.reach(Point2(0, 1)))
            return [piece.position - extent, piece.position + extent]
        }
        guard let box = Bounds2(points: corners), var envelope = moving.first else { return nil }
        envelope.position = box.center + delta.rotated(by: -rotation)
        guard polygonContains(floorPolygon, envelope.position) else { return nil }
        envelope.rotation = 0
        envelope.kind = "box"
        envelope.assetRef = nil
        envelope.size.width = box.width
        envelope.size.depth = box.height
        envelope.elevation = 0
        envelope.size.height = moving.map { $0.elevation + $0.size.height }.max() ?? 1
        let placement = guidedPlacement(of: envelope)
        let adjusted = placement.item.position - box.center
        guard !moving.contains(where: { item in
            var moved = item
            moved.position = item.position + adjusted
            return furniture.contains(where: { moved.overlaps($0) && !item.overlaps($0) })
        }) else { return nil }
        return (adjusted.rotated(by: rotation), placement.guides)
    }
}
