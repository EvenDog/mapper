// ScanImport.swift
// The scan file format (.mapperscan) that travels from the iPhone to the Mac, and the code
// that turns a scan into editable rooms.
//
// Apple's RoomPlan framework only exists on iPhone/iPad, so the Mac cannot read RoomPlan's own
// types. Instead the iPhone app copies every measurement into the plain structs below (and also
// tucks the untouched RoomPlan data inside, as `rawCapturedRoomJSON`, in case it is ever needed).
//
// RoomPlan coordinates: metres, Y is up, and the floor plan lies in the X–Z plane. That matches
// this app's convention (plan x = X, plan y = Z), so no axis flipping is needed.

import Foundation

public let currentScanFormatVersion = 1

/// One scan session: one or more rooms scanned on the phone.
public struct ScanBundle: Codable, Equatable, Identifiable, Sendable {
    public var formatVersion = currentScanFormatVersion
    public var id = UUID()
    public var name: String
    public var createdAt = Date()
    /// e.g. "iPhone18,1". Informational only.
    public var deviceModel = ""
    public var rooms: [ScanRoom] = []
    public init(name: String) { self.name = name }
}

public struct ScanRoom: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var surfaces: [ScanSurface] = []
    public var objects: [ScanObject] = []
    /// Smart-home devices marked on the phone. Optional because scan files made before this existed have no such entry.
    public var devices: [ScanDevice]?
    /// A manual correction applied on the phone when rooms did not line up by themselves:
    /// the whole room is rotated by `alignRotation` (radians, about its own centre) and then shifted by `alignOffset`.
    public var alignOffset: Point2 = .zero
    public var alignRotation: Double = 0
    /// Cumulative heading correction across replacement captures, independent of manual placement.
    public var captureHeading: Double?
    /// True when this room was scanned in the same continuous session as the previous one,
    /// which means RoomPlan already placed it correctly relative to the others.
    public var sharesCoordinatesWithPrevious = false
    /// The original RoomPlan `CapturedRoom`, encoded as JSON, exactly as the phone produced it.
    public var rawCapturedRoomJSON: Data?
    public init(name: String) { self.name = name }
}

public enum ScanSurfaceCategory: String, Codable, Sendable {
    case wall, door, window, opening, floor
}

public enum ScanConfidence: String, Codable, Sendable {
    case high, medium, low
}

/// A flat thing RoomPlan found: a wall, door, window, opening or floor.
public struct ScanSurface: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var category: ScanSurfaceCategory
    public var confidence: ScanConfidence
    /// Width, height, depth in metres (RoomPlan's `dimensions`).
    public var dimensions: [Double]
    /// RoomPlan's 4×4 position-and-rotation matrix as 16 numbers, column by column.
    public var transform: [Double]
    /// For doors/windows/openings: the wall they belong to.
    public var parentID: UUID?
    public var isCurved: Bool?
    public init(id: UUID = UUID(), category: ScanSurfaceCategory, confidence: ScanConfidence = .high,
                dimensions: [Double], transform: [Double], parentID: UUID? = nil, isCurved: Bool? = nil) {
        self.isCurved = isCurved
        self.id = id; self.category = category; self.confidence = confidence
        self.dimensions = dimensions; self.transform = transform; self.parentID = parentID
    }
}

/// A piece of furniture RoomPlan found (always a box with a category).
public struct ScanObject: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    /// RoomPlan's category name, e.g. "sofa", "table", "storage".
    public var category: String
    /// Extra detail RoomPlan worked out, e.g. ["coffee", "rectangular"].
    public var attributes: [String]
    public var confidence: ScanConfidence
    public var dimensions: [Double]
    public var transform: [Double]
    /// A catalogue kind picked by hand on the phone's review screen (e.g. "bookshelf"), used instead of
    /// the kind worked out from `category`. Nil in older scan files and when nothing was changed.
    public var kindOverride: String?
    public init(id: UUID = UUID(), category: String, attributes: [String] = [], confidence: ScanConfidence = .high,
                dimensions: [Double], transform: [Double]) {
        self.id = id; self.category = category; self.attributes = attributes
        self.confidence = confidence; self.dimensions = dimensions; self.transform = transform
    }
}

/// A smart-home device (light, switch, plug) that was marked on the phone while standing in the room.
public struct ScanDevice: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var kind: DeviceKind
    /// Home Assistant's name for the device, e.g. "light.kitchen_ceiling". Empty if it was not linked on the phone.
    public var entityID: String
    /// Where it is, in the same coordinates as the walls: x and z across the floor, y up.
    public var position: Point3
    /// True when the position came from pointing the phone at the real device, so its height is a measurement.
    /// False when it was placed by tapping the flat plan, where the height is only the usual one for its kind.
    public var positionWasMeasured: Bool
    public init(id: UUID = UUID(), name: String, kind: DeviceKind, entityID: String = "", position: Point3,
                positionWasMeasured: Bool = false) {
        self.id = id; self.name = name; self.kind = kind; self.entityID = entityID
        self.position = position; self.positionWasMeasured = positionWasMeasured
    }
}

// MARK: - Reading a transform matrix

/// The useful parts of a RoomPlan 4×4 matrix (16 numbers, column-major).
struct ScanPose {
    var center: Point3
    /// The surface/object's own "width" direction, flattened onto the floor plan.
    var xAxis: Point2

    init?(_ m: [Double]) {
        guard m.count == 16 else { return nil }
        center = Point3(m[12], m[13], m[14])       // 4th column = position
        xAxis = Point2(m[0], m[2]).normalized      // 1st column = local X axis; keep its X and Z parts
        if xAxis == .zero { xAxis = Point2(1, 0) }
    }
    var planCenter: Point2 { Point2(center.x, center.z) }
    var planAngle: Double { atan2(xAxis.y, xAxis.x) }
}

/// Builds the 16-number transform for something at a plan position, height and plan angle.
/// (The reverse of `ScanPose`; used by the sample data and the tests.)
public func scanTransform(planCenter: Point2, centerHeight: Double, planAngle: Double) -> [Double] {
    let c = cos(planAngle), s = sin(planAngle)
    return [c, 0, s, 0,   0, 1, 0, 0,   -s, 0, c, 0,   planCenter.x, centerHeight, planCenter.y, 1]
}

// MARK: - Converting a scan into rooms

/// What changed in a house when a scan it already contains was sent again (see `updateFromScan`).
public struct ScanUpdateReport: Equatable, Sendable {
    public var devicesAdded = 0
    public var devicesChanged = 0
    public var devicesRemoved = 0
    public var roomsAdded = 0
    /// Notes from importing any brand-new rooms.
    public var notes: [String] = []
    public var nothingChanged: Bool { devicesAdded + devicesChanged + devicesRemoved + roomsAdded == 0 }
    public init() {}
}

public struct ScanImportReport: Equatable, Sendable {
    /// Preview identifiers for highlighting uncertain measurements in the captured room.
    public var lowConfidenceIDs: Set<UUID> = []
    public var roomsImported = 0
    public var wallsImported = 0
    public var openingsImported = 0
    public var furnitureImported = 0
    public var devicesImported = 0
    /// Things worth checking by hand (low-confidence items, openings with no wall, and so on).
    public var notes: [String] = []
    public init() {}
}

public enum ScanImporter {

    /// Reads a .mapperscan file's contents.
    public static func decode(_ data: Data) throws -> ScanBundle {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let bundle = try decoder.decode(ScanBundle.self, from: data)
        guard bundle.formatVersion <= currentScanFormatVersion else {
            throw ProjectError.newerFormat(found: bundle.formatVersion, supported: currentScanFormatVersion)
        }
        return bundle
    }

    public static func encode(_ bundle: ScanBundle) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(bundle)
    }

    /// Converts every room in a scan into an editable `Room`.
    public static func rooms(from bundle: ScanBundle, preservingOpeningIDs: Bool = true) -> (rooms: [Room], report: ScanImportReport) {
        var report = ScanImportReport()
        var rooms: [Room] = []
        for scanRoom in bundle.rooms {
            rooms.append(room(from: scanRoom, report: &report, preservingOpeningIDs: preservingOpeningIDs))
        }
        report.roomsImported = rooms.count
        return (rooms, report)
    }

    /// Converts one scanned room. Walls become wall segments, doors/windows attach to their
    /// parent wall, and objects become catalog furniture of the same size.
    public static func room(from scan: ScanRoom, report: inout ScanImportReport, preservingOpeningIDs: Bool = true) -> Room {
        var room = Room(name: scan.name)
        room.scanRoomID = scan.id
        room.importedCaptureHeading = scan.captureHeading

        let wallSurfaces = scan.surfaces.filter { $0.category == .wall }
        let floorY = floorHeight(of: scan)

        // 1. Walls.
        var wallIndexByScanID: [UUID: Int] = [:]
        if wallSurfaces.contains(where: { $0.isCurved == true }) {
            report.notes.append("\(scan.name): curved walls were approximated as straight segments. Check the outline.")
        }
        for s in wallSurfaces {
            guard let pose = ScanPose(s.transform), s.dimensions.count >= 2, s.dimensions[0] > 0.05 else { continue }
            let half = pose.xAxis * (s.dimensions[0] / 2)
            var wall = Wall(start: pose.planCenter - half, end: pose.planCenter + half)
            wall.height = max(0.3, s.dimensions[1])
            wallIndexByScanID[s.id] = room.walls.count
            room.walls.append(wall)
            if s.confidence == .low { report.lowConfidenceIDs.insert(wall.id); report.notes.append("\(scan.name): a wall was scanned with low confidence — check its position.") }
        }
        snapCorners(&room.walls)

        // 2. Doors, windows and openings.
        for s in scan.surfaces where [.door, .window, .opening].contains(s.category) {
            guard let pose = ScanPose(s.transform), s.dimensions.count >= 2 else { continue }
            // Prefer the wall RoomPlan says it belongs to; otherwise use the nearest wall.
            var wallIndex = s.parentID.flatMap { wallIndexByScanID[$0] }
            if wallIndex == nil {
                wallIndex = room.walls.indices.min {
                    distance(from: pose.planCenter, toSegment: room.walls[$0].start, room.walls[$0].end)
                        < distance(from: pose.planCenter, toSegment: room.walls[$1].start, room.walls[$1].end)
                }
                if let i = wallIndex,
                   distance(from: pose.planCenter, toSegment: room.walls[i].start, room.walls[i].end) > 0.5 {
                    wallIndex = nil
                }
            }
            guard let wi = wallIndex else {
                report.notes.append("\(scan.name): a \(s.category.rawValue) had no wall to attach to and was skipped.")
                continue
            }
            let wall = room.walls[wi]
            let kind: OpeningKind = s.category == .door ? .door : (s.category == .window ? .window : .opening)
            let sill = max(0, pose.center.y - s.dimensions[1] / 2 - floorY)
            var opening = Opening(kind: kind,
                                  offset: (pose.planCenter - wall.start).dot(wall.direction),
                                  width: s.dimensions[0], height: s.dimensions[1],
                                  sill: kind == .window ? sill : 0)
            // Scan review references the source IDs. Editable copies need independent IDs.
            if preservingOpeningIDs { opening.id = s.id }
            opening.width = min(opening.width, max(0.1, wall.length - 0.1))
            opening.offset = min(max(opening.offset, opening.width / 2), wall.length - opening.width / 2)
            room.walls[wi].openings.append(opening)
            if s.confidence == .low { report.lowConfidenceIDs.insert(opening.id) }
            report.openingsImported += 1
        }

        // 3. Furniture.
        for o in scan.objects {
            guard let pose = ScanPose(o.transform), o.dimensions.count >= 3 else { continue }
            var item = FurnitureCatalog.make(o.catalogKind, at: pose.planCenter)
            item.size = Size3(width: max(0.05, o.dimensions[0]), depth: max(0.05, o.dimensions[2]), height: max(0.02, o.dimensions[1]))
            item.rotation = pose.planAngle
            item.elevation = max(0, pose.center.y - o.dimensions[1] / 2 - floorY)
            if item.elevation < 0.05 { item.elevation = 0 }
            item.scanObjectID = o.id
            if o.confidence == .low { item.scanUncertain = true }
            room.furniture.append(item)
            report.furnitureImported += 1
            if o.confidence == .low { report.lowConfidenceIDs.insert(item.id); report.notes.append("\(scan.name): “\(item.name)” was scanned with low confidence.") }
        }

        // 4. Re-centre: store everything relative to the room's middle, and put the middle in `origin`.
        //    That way rotating the room later spins it about its own centre.
        let center = room.centroid
        for i in room.walls.indices {
            room.walls[i].start = room.walls[i].start - center
            room.walls[i].end = room.walls[i].end - center
        }
        for i in room.furniture.indices { room.furniture[i].position = room.furniture[i].position - center }
        room.origin = center + scan.alignOffset
        room.rotation = scan.alignRotation

        report.wallsImported += room.walls.count
        if room.walls.count < 3 {
            report.notes.append("\(scan.name): only \(room.walls.count) wall(s) were captured — add the missing walls in the editor.")
        } else if !room.hasClosedPerimeter {
            report.notes.append("\(scan.name): the walls do not form a closed loop — drag the corners together in the editor.")
        }
        return room
    }

    /// Scanned wall ends that almost touch are pulled to the same point, so the room has clean corners.
    /// The floor height of a scanned room: the lowest wall bottom. Everything else is measured up from it.
    static func floorHeight(of scan: ScanRoom) -> Double {
        scan.surfaces.filter { $0.category == .wall }.compactMap { s -> Double? in
            guard let pose = ScanPose(s.transform), s.dimensions.count >= 2 else { return nil }
            return pose.center.y - s.dimensions[1] / 2
        }.min() ?? 0
    }

    /// Converts the devices marked in a scanned room into editor devices that belong to `room`,
    /// which must be the room `room(from:)` made from the same scan.
    /// `preservingIDs` keeps the phone's ids (for the phone's own preview); the editor asks for fresh ones,
    /// so importing the same scan twice never produces two devices with one id.
    public static func devices(from scan: ScanRoom, placedIn room: Room, preservingIDs: Bool = false) -> [Device] {
        // `room(from:)` set the origin to the scanned room's centre plus the manual shift, so this recovers that centre.
        let center = room.origin - scan.alignOffset
        let floorY = floorHeight(of: scan)
        return (scan.devices ?? []).map { marked in
            var device = Device(name: marked.name, entityID: marked.entityID, kind: marked.kind, roomID: room.id,
                                position: Point2(marked.position.x, marked.position.z) - center)
            device.height = max(0, marked.position.y - floorY)
            device.scanDeviceID = marked.id
            if preservingIDs { device.id = marked.id }
            return device
        }
    }

    /// The reverse of `devices(from:placedIn:)`: where a point on the drawn plan is in the scan's own coordinates.
    /// `room` must be the room made from `scan`; `height` is metres above the floor.
    public static func scanPosition(ofPlanPoint point: Point2, height: Double, in scan: ScanRoom, drawnAs room: Room) -> Point3 {
        let center = room.origin - scan.alignOffset
        let plan = room.toLocal(point) + center
        return Point3(plan.x, floorHeight(of: scan) + height, plan.y)
    }

    static func snapCorners(_ walls: inout [Wall], tolerance: Double = 0.08) {
        var points = walls.flatMap { [$0.start, $0.end] }
        var done = Array(repeating: false, count: points.count)
        for i in points.indices where !done[i] {
            let group = points.indices.filter { !done[$0] && points[$0].distance(to: points[i]) < tolerance }
            let avg = group.map { points[$0] }.reduce(.zero, +) * (1 / Double(group.count))
            for g in group { points[g] = avg; done[g] = true }
        }
        for i in walls.indices {
            walls[i].start = points[i * 2]
            walls[i].end = points[i * 2 + 1]
        }
    }

    /// Chooses the best-looking catalog item for a RoomPlan category and its attributes.
    public static func catalogKind(forScanCategory category: String, attributes: [String]) -> String {
        let attrs = Set(attributes)
        switch category {
        case "sofa": return attrs.contains("singleSeat") ? "armchair" : "sofa"
        case "chair":
            if attrs.contains("stool") { return "stool" }
            if attrs.contains("swivel") { return "officeChair" }
            return "diningChair"
        case "table":
            if attrs.contains("coffee") { return "coffeeTable" }
            if attrs.contains("circularElliptic") { return "roundTable" }
            return "diningTable"
        case "storage": return attrs.contains("shelf") ? "bookshelf" : "cabinet"
        case "bed": return "bed"
        case "refrigerator": return "refrigerator"
        case "stove", "oven": return "stove"
        case "dishwasher": return "dishwasher"
        case "washerDryer": return "washer"
        case "sink": return "sink"
        case "toilet": return "toilet"
        case "bathtub": return "bathtub"
        case "fireplace": return "fireplace"
        case "television": return "television"
        case "stairs": return "stairs"
        default: return "box"
        }
    }
}

public extension HouseProject {
    /// Adds a scan's rooms to a floor (the first, unless `floor` says otherwise) and records the scan. Rooms scanned in one
    /// continuous session keep their relative positions; the whole batch is shifted so it
    /// lands beside any rooms that are already in the project instead of on top of them.
    @discardableResult
    mutating func importScan(_ bundle: ScanBundle, originalFileName: String, floor: Int = 0) -> ScanImportReport {
        var (rooms, report) = ScanImporter.rooms(from: bundle, preservingOpeningIDs: false)
        // Devices are stored relative to their room, so they follow it wherever the shift below puts it.
        let marked = zip(bundle.rooms, rooms).flatMap { ScanImporter.devices(from: $0, placedIn: $1) }
        if let existing = floors[floor].worldBounds,
           let incoming = rooms.compactMap(\.worldBounds).reduce(nil, { acc, b in acc?.union(b) ?? b }) as Bounds2? {
            let shift = Point2(existing.max.x - incoming.min.x + 1.0, existing.min.y - incoming.min.y)
            for i in rooms.indices { rooms[i].origin = rooms[i].origin + shift }
            report.notes.append("New rooms were placed to the right of the existing house — drag them into position.")
        }
        devices += marked
        report.devicesImported = marked.count
        floors[floor].rooms += rooms
        // Whole seconds only: the project file stores dates to the second, so this keeps "save then reopen" exact.
        let now = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
        let recordID = scans.contains { $0.id == bundle.id } ? UUID() : bundle.id
        scans.append(ScanRecord(id: recordID, name: bundle.name, importedAt: now, fileName: originalFileName))
        return report
    }
}

// MARK: - Updating a house from a scan it already contains

public extension HouseProject {
    /// True when at least one room in the house came from this scan, so sending the scan again
    /// should update those rooms rather than add them a second time.
    func containsRooms(from bundle: ScanBundle) -> Bool {
        let scanRoomIDs = Set(bundle.rooms.map(\.id))
        return allRooms.contains { $0.scanRoomID.map(scanRoomIDs.contains) ?? false }
    }

    /// Brings in what changed on the phone since a scan was last imported, without touching the
    /// rooms the house already has (their walls, furniture and position stay as edited on the Mac).
    ///
    /// `previous` is the same scan as it was the last time it was imported. Comparing the two shows
    /// what was done on the phone in between, and only those changes are applied:
    ///  - a device added on the phone is added here;
    ///  - a device renamed, moved, re-typed or linked on the phone gets just that change, so an edit
    ///    made on the Mac to anything else about it is kept;
    ///  - a device deleted on the phone is deleted here;
    ///  - a device or room deleted on the Mac is not brought back;
    ///  - a room added to the scan on the phone is imported as a new room.
    @discardableResult
    mutating func updateFromScan(_ bundle: ScanBundle, previous: ScanBundle?, originalFileName: String, floor: Int = 0) -> ScanUpdateReport {
        var report = ScanUpdateReport()
        var earlierRooms: [UUID: ScanRoom] = [:]
        for room in previous?.rooms ?? [] { earlierRooms[room.id] = room }
        var newRooms: [ScanRoom] = []

        for scanRoom in bundle.rooms {
            guard let room = allRooms.first(where: { $0.scanRoomID == scanRoom.id }) else {
                // Not in the house. If it was in the earlier scan it was deleted on the Mac, so leave it out.
                if earlierRooms[scanRoom.id] == nil { newRooms.append(scanRoom) }
                continue
            }
            var earlierDevices: [UUID: ScanDevice] = [:]
            for device in earlierRooms[scanRoom.id]?.devices ?? [] { earlierDevices[device.id] = device }

            // Device positions are stored relative to their room, so converting the scanned room afresh gives
            // positions that are still right however the room has been moved or turned on the Mac since.
            var unused = ScanImportReport()
            let converted = ScanImporter.devices(from: scanRoom, placedIn: ScanImporter.room(from: scanRoom, report: &unused))

            // Existing Mac rooms retain the local axes of their first import.
            let heading = (scanRoom.captureHeading ?? 0) - (room.importedCaptureHeading ?? 0)
            var priorPositions: [UUID: Device] = [:]
            if let prior = earlierRooms[scanRoom.id], prior.surfaces != scanRoom.surfaces || prior.captureHeading != scanRoom.captureHeading {
                let previousRoom = ScanImporter.room(from: prior, report: &unused)
                let priorHeading = (prior.captureHeading ?? 0) - (room.importedCaptureHeading ?? 0)
                for var device in ScanImporter.devices(from: prior, placedIn: previousRoom, preservingIDs: true) {
                    device.position = device.position.rotated(by: priorHeading)
                    priorPositions[device.id] = device
                }
            }
            for (marked, raw) in zip(scanRoom.devices ?? [], converted) {
                var incoming = raw
                incoming.position = raw.position.rotated(by: heading)
                let earlier = earlierDevices[marked.id]
                // Find the device this one became. Houses saved before devices remembered where they came from
                // fall back to "same room, same kind, same name".
                let index = devices.firstIndex { $0.scanDeviceID == marked.id }
                    ?? devices.firstIndex { $0.scanDeviceID == nil && $0.roomID == room.id && $0.kind == marked.kind && $0.name == marked.name }
                guard let index else {
                    // No match. If the earlier scan had it, it was deleted on the Mac; otherwise it is new.
                    if earlier == nil {
                        var device = incoming
                        device.roomID = room.id
                        devices.append(device)
                        report.devicesAdded += 1
                    }
                    continue
                }
                let before = devices[index]
                devices[index].scanDeviceID = marked.id
                if let earlier {
                    // Apply only what changed on the phone.
                    if earlier.name != marked.name { devices[index].name = marked.name }
                    if earlier.kind != marked.kind { devices[index].kind = marked.kind }
                    if earlier.entityID != marked.entityID { devices[index].entityID = marked.entityID }
                    let moved = priorPositions[marked.id].map {
                        $0.position.distance(to: incoming.position) > 1e-6 || abs($0.height - incoming.height) > 1e-6
                    } ?? (earlier.position != marked.position)
                    if moved {
                        devices[index].position = incoming.position
                        devices[index].height = incoming.height
                        devices[index].roomID = room.id
                        devices[index].furnitureID = nil
                    }
                } else if devices[index].entityID.isEmpty {
                    // Nothing to compare with: the only safe change is filling in a missing Home Assistant link.
                    devices[index].entityID = marked.entityID
                }
                var comparable = devices[index]
                comparable.scanDeviceID = before.scanDeviceID
                if comparable != before { report.devicesChanged += 1 }
            }

            // Devices that were in the earlier scan but are gone now were deleted on the phone.
            let stillMarked = Set((scanRoom.devices ?? []).map(\.id))
            for gone in earlierDevices.keys where !stillMarked.contains(gone) {
                let count = devices.count
                devices.removeAll { $0.scanDeviceID == gone }
                report.devicesRemoved += count - devices.count
            }
        }

        if !newRooms.isEmpty {
            // Import just the new rooms the usual way (it places them beside the house and records the scan).
            var additions = bundle
            additions.rooms = newRooms
            let imported = importScan(additions, originalFileName: originalFileName, floor: floor)
            report.roomsAdded = imported.roomsImported
            report.devicesAdded += imported.devicesImported
            report.notes = imported.notes
        } else if !report.nothingChanged {
            // Record this version of the scan: it is what the next update will be compared against.
            let now = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
            scans.append(ScanRecord(id: UUID(), name: bundle.name, importedAt: now, fileName: originalFileName))
        }
        return report
    }
}
