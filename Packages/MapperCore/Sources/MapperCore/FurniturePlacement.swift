import Foundation

/// A proposed placement in room coordinates. Previewing never mutates the project.
public struct FurniturePlacement: Sendable {
    public internal(set) var guides: [PlanGuide] = []
    public let roomID: UUID
    public let item: Furniture
    public let wallIDs: [UUID]
    public let support: String?
    public let overlap: String?

    public var hint: String? {
        if let overlap { return "Possible overlap · \(overlap)" }
        if let support { return "On \(support)" }
        return wallIDs.isEmpty ? nil : "Snapped to wall"
    }
}

extension Furniture {
    private var axes: [Point2] {
        [Point2(1, 0).rotated(by: rotation), Point2(0, 1).rotated(by: rotation)]
    }

    /// Half the extent of the oriented footprint projected onto an axis.
    func reach(_ axis: Point2) -> Double {
        let basis = axes
        return (abs(basis[0].dot(axis)) * size.width + abs(basis[1].dot(axis)) * size.depth) / 2
    }

    public var canRestOnSurface: Bool {
        ["monitor", "laptop", "printer", "tableLamp", "recordPlayer", "soundbar", "microwave", "plant"].contains(kind)
            || (assetRef != nil && max(size.width, size.depth, size.height) <= 0.7)
    }

    public var isSupportSurface: Bool {
        ["desk", "standingDesk", "diningTable", "roundTable", "coffeeTable", "sideTable", "nightstand",
         "dresser", "tvStand", "kitchenCounter", "kitchenIsland", "baseCabinet", "barCounter", "patioTable"].contains(kind)
    }

    fileprivate func supports(_ item: Furniture) -> Bool {
        guard isSupportSurface, id != item.id else { return false }
        let offset = item.position - position
        let x = abs(offset.dot(axes[0])) + item.reach(axes[0])
        let z = abs(offset.dot(axes[1])) + item.reach(axes[1])
        if kind == "roundTable" { return hypot(x / size.width, z / size.depth) <= 0.5 }
        return x <= size.width / 2 && z <= size.depth / 2
    }

    public func overlaps(_ other: Furniture) -> Bool {
        guard id != other.id, min(elevation + size.height, other.elevation + other.size.height) > max(elevation, other.elevation) + 0.001,
              !["rug", "roundRug", "lawn", "patio", "deck", "driveway", "walkway"].contains(where: { kind == $0 || other.kind == $0 })
        else { return false }
        return (axes + other.axes).allSatisfy { axis in
            abs((position - other.position).dot(axis)) < reach(axis) + other.reach(axis) - 0.001
        }
    }
}

public extension Room {
    /// Snap aligned sides to at most two perpendicular wall faces. Never pull a piece
    /// across an opening or rotate it away from the orientation the user chose.
    func placement(of original: Furniture, tolerance: Double = 0.12, surfaces: Bool = true) -> FurniturePlacement {
        var item = original
        let support = surfaces && item.canRestOnSurface
            ? furniture.filter { $0.supports(item) }.max { $0.elevation + $0.size.height < $1.elevation + $1.size.height }
            : nil
        var snapped: [UUID] = []
        if let support {
            item.elevation = support.elevation + support.size.height
        } else if tolerance > 0 && FurnitureCatalog.item(item.kind).category != "Outdoors" {
            var candidates: [(wall: UUID, normal: Point2, gap: Double)] = []
            for wall in walls where !wall.isOpenEdge && wall.arc == nil && wall.length > 0.01 {
                let axis = wall.direction
                let alignment = abs(axis.dot(Point2(1,0).rotated(by: item.rotation)))
                guard alignment < 0.001 || alignment > 0.999999 else { continue }
                let along = (item.position - wall.start).dot(axis)
                let radius = item.reach(axis)
                guard along >= 0, along <= wall.length,
                      !wall.openings.contains(where: { abs($0.offset - along) < radius + $0.width / 2 &&
                          $0.sill < item.elevation + item.size.height && $0.sill + $0.height > item.elevation }) else { continue }
                let normal = outwardNormal(of: wall)
                let gap = (wall.start - item.position).dot(normal) - item.reach(normal)
                if abs(gap) <= tolerance { candidates.append((wall.id, normal, gap)) }
            }
            var first: Point2?
            for candidate in candidates.sorted(by: { abs($0.gap) < abs($1.gap) }) {
                if let first, abs(first.dot(candidate.normal)) > 0.001 { continue }
                // If there isn't enough space between opposite faces, neither snap
                // is useful. Keep the user's position instead of picking a side.
                let proposed = item.position + candidate.normal * candidate.gap
                let blocked = walls.contains { other in
                    guard other.id != candidate.wall, !other.isOpenEdge, other.arc == nil,
                          abs(other.direction.dot(candidate.normal)) < 0.001 else { return false }
                    let along = (proposed - other.start).dot(other.direction)
                    let across = (proposed - other.start).dot(candidate.normal)
                    return along >= 0 && along <= other.length && across >= 0
                        && across < item.reach(candidate.normal) - 0.001
                }
                if blocked { continue }
                item.position = proposed
                snapped.append(candidate.wall)
                first = candidate.normal
                if snapped.count == 2 { break }
            }
        }
        let collision = furniture.first { item.overlaps($0) }
        return FurniturePlacement(roomID: id, item: item, wallIDs: snapped, support: support?.name, overlap: collision?.name)
    }
}

public extension HouseProject {
    /// Measure to the footprint edge, even when the furniture is rotated.
    /// Only offer a wall that spans the piece without a conflicting opening.
    func nearestClearWall(for id: UUID) -> (wall: Wall, gap: Double, normal: Point2)? {
        guard let loc = furnitureLocation(id) else { return nil }
        let room = floors[loc.path.floor].rooms[loc.path.room]
        let item = room.furniture[loc.index]
        guard room.rectangularSpans != nil else { return nil }
        var best: (wall: Wall, gap: Double, normal: Point2)?
        for wall in room.walls where !wall.isOpenEdge && !wall.isCurved {
            let normal = room.outwardNormal(of: wall)
            let along = (item.position - wall.start).dot(wall.direction)
            let radius = item.reach(wall.direction)
            let gap = (wall.start - item.position).dot(normal) - item.reach(normal)
            guard gap >= -1e-6, gap < (best?.gap ?? .infinity),
                  along >= radius - 1e-6, along + radius <= wall.length + 1e-6,
                  !wall.openings.contains(where: {
                      abs($0.offset - along) < radius + $0.width / 2 &&
                      $0.sill < item.elevation + item.size.height && $0.sill + $0.height > item.elevation
                  }) else { continue }
            best = (wall, max(0, gap), normal)
        }
        return best
    }

    @discardableResult
    mutating func setFurnitureGap(_ id: UUID, from wallID: UUID, to metres: Double) -> Bool {
        guard metres.isFinite, metres >= 0, let loc = furnitureLocation(id),
              let near = nearestClearWall(for: id), near.wall.id == wallID else { return false }
        let room = floors[loc.path.floor].rooms[loc.path.room]
        var item = room.furniture[loc.index]
        item.position = item.position + near.normal * (near.gap - metres)
        guard room.walls.allSatisfy({ wall in
            let n = room.outwardNormal(of: wall)
            return (wall.start - item.position).dot(n) >= item.reach(n) - 1e-6
        }), !room.furniture.contains(where: { item.overlaps($0) }) else { return false }
        updateFurniture(id) { $0.position = item.position }
        return true
    }
}
