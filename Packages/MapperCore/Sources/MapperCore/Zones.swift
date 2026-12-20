// Zones.swift
// Zones are areas drawn on a room's floor that light up on the dashboard while a Home Assistant
// entity is on. This file holds the editing actions for them (add, find, change, delete, copy)
// and works out where each zone lands in an exported picture.

import Foundation

public extension HouseProject {

    /// Where a zone is stored: which room, and its position in that room's list.
    func zoneLocation(_ zoneID: UUID) -> (path: RoomPath, index: Int)? {
        for (f, floor) in floors.enumerated() {
            for (r, room) in floor.rooms.enumerated() {
                if let i = room.zoneList.firstIndex(where: { $0.id == zoneID }) { return (RoomPath(floor: f, room: r), i) }
            }
        }
        return nil
    }

    func zone(_ zoneID: UUID) -> Zone? {
        zoneLocation(zoneID).map { floors[$0.path.floor].rooms[$0.path.room].zoneList[$0.index] }
    }

    /// The room a zone belongs to.
    func zoneRoom(_ zoneID: UUID) -> Room? {
        zoneLocation(zoneID).map { floors[$0.path.floor].rooms[$0.path.room] }
    }

    /// Changes one zone in place.
    mutating func updateZone(_ zoneID: UUID, _ change: (inout Zone) -> Void) {
        guard let loc = zoneLocation(zoneID) else { return }
        change(&floors[loc.path.floor].rooms[loc.path.room].zoneList[loc.index])
    }

    mutating func deleteZone(_ zoneID: UUID) {
        guard let loc = zoneLocation(zoneID) else { return }
        floors[loc.path.floor].rooms[loc.path.room].zoneList.remove(at: loc.index)
    }

    /// Adds a zone from corners given in house coordinates. It joins the room under its first corner
    /// (or, failing that, under its middle) on the given floor. Returns the new zone's id, or nil if there are fewer than
    /// three corners or no room is underneath.
    @discardableResult
    mutating func addZone(corners: [Point2], onFloor floor: Int = 0) -> UUID? {
        guard corners.count >= 3 else { return nil }
        let middle = corners.reduce(.zero, +) * (1 / Double(corners.count))
        guard let roomID = roomID(at: corners[0], onFloor: floor) ?? roomID(at: middle, onFloor: floor),
              let path = roomPath(roomID) else { return nil }
        let room = floors[path.floor].rooms[path.room]
        let zone = Zone(name: "\(room.name) Zone \(room.zoneList.count + 1)", points: corners.map(room.toLocal))
        floors[path.floor].rooms[path.room].zoneList.append(zone)
        return zone.id
    }

    /// Copies a zone a little to the side, in the same room. The copy is not linked to an entity.
    @discardableResult
    mutating func duplicateZone(_ zoneID: UUID) -> UUID? {
        guard let loc = zoneLocation(zoneID) else { return nil }
        var copy = floors[loc.path.floor].rooms[loc.path.room].zoneList[loc.index]
        copy.id = UUID(); copy.name += " Copy"; copy.entityID = ""
        copy.points = copy.points.map { $0 + Point2(0.3, 0.3) }
        floors[loc.path.floor].rooms[loc.path.room].zoneList.append(copy)
        return copy.id
    }

    /// The zone under a point (house coordinates), looking only in the given rooms. Later zones are on top.
    func zoneID(at world: Point2, in rooms: [Room]) -> UUID? {
        for room in rooms.reversed() {
            let local = room.toLocal(world)
            if let zone = room.zoneList.last(where: { polygonContains($0.points, local) }) { return zone.id }
        }
        return nil
    }
}

/// Where one zone lands in an exported picture.
public struct ZonePlacement: Codable, Equatable, Sendable {
    public var automatic: Bool?
    public var zoneID: UUID
    public var name: String
    public var entityID: String
    public var color: RGBA
    /// The zone's corners as fractions of the image size (0–1, from the top-left). In a 3D view these are
    /// the corners as the camera sees them on the floor.
    public var outline: [Point2]
}

public extension HouseProject {

    /// The outline of every zone in a view, placed with the same camera numbers as the picture itself.
    /// Zones with a corner behind the camera are left out.
    func zonePlacements(for view: SavedView) -> [ZonePlacement] {
        guard let proj = projection(for: view) else { return [] }
        let rooms = rooms(in: view.scope)
        var placements: [ZonePlacement] = []
        for room in rooms {
            if view.illuminateRooms == true, room.hasClosedPerimeter {
                let polygon = room.floorPolygon
                let outline = polygon.compactMap { point -> Point2? in
                    let world = room.toWorld(point)
                    return proj.normalized(for: Point3(world.x, 0, world.y))
                }
                var used = Set(room.zoneList.map(\.entityID))
                if outline.count == polygon.count && outline.count >= 3 {
                    for device in devices where device.kind.isLightMarker && device.hasValidEntityID &&
                        deviceRoomID(device) == room.id && used.insert(device.entityID).inserted {
                        placements.append(ZonePlacement(automatic: true, zoneID: device.id, name: room.name,
                            entityID: device.entityID, color: RGBA(hex: 0xFFE298), outline: outline))
                    }
                }
            }
            for zone in room.zoneList where zone.points.count >= 3 {
                // Height 0 = on the floor.
                let outline = zone.points.compactMap { point -> Point2? in
                    let world = room.toWorld(point)
                    return proj.normalized(for: Point3(world.x, 0, world.y))
                }
                guard outline.count == zone.points.count else { continue }
                placements.append(ZonePlacement(zoneID: zone.id, name: zone.name, entityID: zone.entityID, color: zone.color, outline: outline))
            }
        }
        return placements
    }
}
