// Arrange.swift
// Working on several things at once: moving, lining up, spacing out, flipping and copying a
// group of furniture and devices. Everything here measures in house ("world") coordinates, so
// it works the same whichever rooms the things are in and however those rooms are turned.

import Foundation

/// Something that can be arranged as part of a group.
public enum ArrangeItem: Hashable, Sendable {
    case furniture(UUID), device(UUID)
}

/// Which edge or centre line a group is lined up on. Left/right are along x; top/bottom along y (top is smaller y).
public enum ArrangeAlignment: Sendable {
    case left, centerX, right, top, centerY, bottom
}

/// A direction on the plan: horizontal is left-right (x), vertical is up-down (y).
public enum ArrangeAxis: Sendable {
    case horizontal, vertical
}

/// Copied furniture and devices, remembered with their place in the house so they can be pasted
/// into the same room, another room, or another house.
public struct ArrangeClipboard: Sendable {
    struct CopiedFurniture: Sendable { var item: Furniture; var roomID: UUID; var world: Point2; var worldRotation: Double }
    struct CopiedDevice: Sendable { var device: Device; var roomID: UUID?; var world: Point2 }
    var models: [String: FurnitureModel] = [:]
    var furniture: [CopiedFurniture] = []
    var devices: [CopiedDevice] = []
    public var isEmpty: Bool { furniture.isEmpty && devices.isEmpty }
}

public extension HouseProject {
    // MARK: Measuring

    /// The box around an item on the plan, in house coordinates. A turned piece of furniture gets the
    /// upright box that just contains it; a device is a single point.
    func bounds(of item: ArrangeItem) -> Bounds2? {
        switch item {
        case .furniture(let id):
            guard let loc = furnitureLocation(id) else { return nil }
            let room = floors[loc.path.floor].rooms[loc.path.room], f = room.furniture[loc.index]
            let corners = [(-0.5, -0.5), (0.5, -0.5), (0.5, 0.5), (-0.5, 0.5)].map { sx, sy in
                room.toWorld(f.position + Point2(sx * f.size.width, sy * f.size.depth).rotated(by: f.rotation))
            }
            return Bounds2(points: corners)
        case .device(let id):
            guard let device = devices.first(where: { $0.id == id }), let p = worldPosition(of: device) else { return nil }
            return Bounds2(min: Point2(p.x, p.z), max: Point2(p.x, p.z))
        }
    }

    /// The box around a whole group.
    func bounds(of items: [ArrangeItem]) -> Bounds2? {
        Bounds2(points: items.compactMap { bounds(of: $0) }.flatMap { [$0.min, $0.max] })
    }

    // MARK: Moving

    /// Slides an item by a distance given in house coordinates. A device attached to furniture is
    /// left alone: it follows its furniture.
    mutating func move(_ item: ArrangeItem, byWorld delta: Point2) {
        switch item {
        case .furniture(let id):
            guard let loc = furnitureLocation(id) else { return }
            // Positions are stored in the room's own coordinates, so turn the slide to match the room.
            let local = delta.rotated(by: -floors[loc.path.floor].rooms[loc.path.room].rotation)
            floors[loc.path.floor].rooms[loc.path.room].furniture[loc.index].position =
                floors[loc.path.floor].rooms[loc.path.room].furniture[loc.index].position + local
        case .device(let id):
            guard let i = devices.firstIndex(where: { $0.id == id }), devices[i].furnitureID == nil,
                  let room = devices[i].roomID.flatMap({ self.room($0) }) else { return }
            devices[i].position = devices[i].position + delta.rotated(by: -room.rotation)
        }
    }

    /// Lines a group up on one edge (or centre line) of the box around the whole group.
    mutating func align(_ items: [ArrangeItem], to alignment: ArrangeAlignment) {
        guard items.count > 1, let all = bounds(of: items) else { return }
        for item in items {
            guard let own = bounds(of: item) else { continue }
            let delta: Point2 = switch alignment {
            case .left: Point2(all.min.x - own.min.x, 0)
            case .centerX: Point2(all.center.x - own.center.x, 0)
            case .right: Point2(all.max.x - own.max.x, 0)
            case .top: Point2(0, all.min.y - own.min.y)
            case .centerY: Point2(0, all.center.y - own.center.y)
            case .bottom: Point2(0, all.max.y - own.max.y)
            }
            move(item, byWorld: delta)
        }
    }

    /// Spaces a group out so the gaps between neighbours are equal. The two outermost items stay put.
    mutating func distribute(_ items: [ArrangeItem], along axis: ArrangeAxis) {
        // A small helper so the same code handles both directions: picks x or y out of a point.
        func along(_ p: Point2) -> Double { axis == .horizontal ? p.x : p.y }
        let boxes = items.compactMap { item in bounds(of: item).map { (item: item, box: $0) } }
            .sorted { along($0.box.center) < along($1.box.center) }
        guard boxes.count > 2, let first = boxes.first, let last = boxes.last else { return }
        let occupied = boxes.map { along($0.box.max) - along($0.box.min) }.reduce(0, +)
        let gap = (along(last.box.max) - along(first.box.min) - occupied) / Double(boxes.count - 1)
        var edge = along(first.box.min)
        for entry in boxes {
            let shift = edge - along(entry.box.min)
            move(entry.item, byWorld: axis == .horizontal ? Point2(shift, 0) : Point2(0, shift))
            edge += along(entry.box.max) - along(entry.box.min) + gap
        }
    }

    /// Mirrors a group. `.horizontal` swaps left and right; `.vertical` swaps top and bottom. Each item moves
    /// to its mirror-image place, turns to its mirror-image angle, and a one-sided piece (an L-shaped desk,
    /// a sectional sofa) swaps its side.
    mutating func flip(_ items: [ArrangeItem], _ axis: ArrangeAxis) {
        guard let all = bounds(of: items) else { return }
        let center = all.center
        for item in items {
            guard let own = bounds(of: item) else { continue }
            let delta = axis == .horizontal ? Point2(2 * (center.x - own.center.x), 0) : Point2(0, 2 * (center.y - own.center.y))
            move(item, byWorld: delta)
            guard case .furniture(let id) = item, let loc = furnitureLocation(id) else { continue }
            let roomRotation = floors[loc.path.floor].rooms[loc.path.room].rotation
            updateFurniture(id) { f in
                // In a mirror, an angle measured on the plan becomes its negative (left-right mirror) or
                // half a turn minus itself (top-bottom mirror). The angle is stored relative to the room.
                let onPlan = roomRotation + f.rotation
                f.rotation = (axis == .horizontal ? -onPlan : .pi - onPlan) - roomRotation
                if let side = FurnitureCatalog.item(f.kind).options.first(where: { $0.id == "side" }) {
                    var options = f.options ?? [:]
                    options["side"] = 1 - (options["side"] ?? side.defaultValue)
                    f.options = options
                }
            }
        }
    }

    /// Rotate the entire layout in world coordinates. Attached devices follow their furniture.
    mutating func rotateLayout(_ items: [ArrangeItem], by angle: Double) {
        guard let pivot = bounds(of: items)?.center else { return }
        for item in items {
            guard let center = bounds(of: item)?.center else { continue }
            move(item, byWorld: pivot + (center - pivot).rotated(by: angle) - center)
            if case .furniture(let id) = item { updateFurniture(id) { $0.rotation += angle } }
        }
    }

    // MARK: Copy and paste

    /// Makes a copy of a group that can be pasted later.
    func clipboard(of items: [ArrangeItem]) -> ArrangeClipboard {
        var clip = ArrangeClipboard()
        for item in items {
            switch item {
            case .furniture(let id):
                guard let loc = furnitureLocation(id) else { continue }
                let room = floors[loc.path.floor].rooms[loc.path.room], f = room.furniture[loc.index]
                if let ref = f.assetRef { clip.models[ref] = furnitureModel(ref) }
                clip.furniture.append(.init(item: f, roomID: room.id, world: room.toWorld(f.position), worldRotation: room.rotation + f.rotation))
            case .device(let id):
                guard var device = devices.first(where: { $0.id == id }), let p = worldPosition(of: device) else { continue }
                // A copy stands on its own: if the original sat on furniture, the copy keeps that height instead.
                if let attachedTo = device.furnitureID.flatMap({ furniture($0) }) { device.height = attachedTo.elevation + attachedTo.size.height }
                clip.devices.append(.init(device: device, roomID: deviceRoomID(device), world: Point2(p.x, p.z)))
            }
        }
        return clip
    }

    /// Pastes copied things and returns the new items. With no `targetRoomID`, or when everything was copied
    /// from that very room, the copies appear beside the originals. Otherwise the whole group is placed in the
    /// middle of the target room, keeping its layout.
    @discardableResult
    mutating func paste(_ clip: ArrangeClipboard, into targetRoomID: UUID?) -> [ArrangeItem] {
        let sourceRooms = Set(clip.furniture.map(\.roomID) + clip.devices.compactMap(\.roomID))
        let sourcesExist = sourceRooms.allSatisfy { room($0) != nil }
        let requested = targetRoomID.flatMap { room($0) }
        let besideOriginals = sourcesExist && (requested == nil || sourceRooms == [requested!.id])
        // The room everything goes into; nil means "each copy stays in its original's room".
        let target = besideOriginals ? nil : (requested ?? allRooms.first)
        let points = clip.furniture.map(\.world) + clip.devices.map(\.world)
        guard !points.isEmpty, besideOriginals || target != nil else { return [] }

        // How far to slide the group: a small step beside the originals, or all the way to the middle of the target room.
        var shift = Point2(0.3, 0.3)
        if let target, let group = Bounds2(points: points) {
            let corners = target.floorPolygon
            shift = target.toWorld(corners.reduce(.zero, +) * (1 / Double(max(1, corners.count)))) - group.center
        }

        var pasted: [ArrangeItem] = []
        let groups = copiedGroups(clip.furniture.map(\.item))
        for copied in clip.furniture {
            guard let room = target ?? room(copied.roomID) else { continue }
            if let ref = copied.item.assetRef, furnitureModel(ref) == nil, let model = clip.models[ref] {
                furnitureModels = (furnitureModels ?? []) + [model]
            }
            var item = copied.item
            item.id = UUID()
            item.scanObjectID = nil
            item.groupID = item.groupID.flatMap { groups[$0] }
            item.position = room.toLocal(copied.world + shift)
            item.rotation = copied.worldRotation - room.rotation
            addFurniture(item, toRoom: room.id)
            pasted.append(.furniture(item.id))
        }
        for copied in clip.devices {
            guard let room = target ?? copied.roomID.flatMap({ room($0) }) else { continue }
            var device = copied.device
            device.id = UUID()
            device.name += " Copy"
            device.entityID = ""            // two devices must not control the same Home Assistant entity
            device.scanDeviceID = nil
            device.furnitureID = nil
            device.roomID = room.id
            device.position = room.toLocal(copied.world + shift)
            devices.append(device)
            pasted.append(.device(device.id))
        }
        return pasted
    }
}

/// A copied layout must never select pieces from its source.
func copiedGroups(_ items: [Furniture]) -> [UUID: UUID] {
    Dictionary(grouping: items.compactMap(\.groupID), by: { $0 })
        .filter { $0.value.count > 1 }.mapValues { _ in UUID() }
}
