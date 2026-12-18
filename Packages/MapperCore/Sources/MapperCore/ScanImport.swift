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
    /// A manual correction applied on the phone when rooms did not line up by themselves:
    /// the whole room is rotated by `alignRotation` (radians, about its own centre) and then shifted by `alignOffset`.
    public var alignOffset: Point2 = .zero
    public var alignRotation: Double = 0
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
    public init(id: UUID = UUID(), category: String, attributes: [String] = [], confidence: ScanConfidence = .high,
                dimensions: [Double], transform: [Double]) {
        self.id = id; self.category = category; self.attributes = attributes
        self.confidence = confidence; self.dimensions = dimensions; self.transform = transform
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

public struct ScanImportReport: Equatable, Sendable {
    /// Preview identifiers for highlighting uncertain measurements in the captured room.
    public var lowConfidenceIDs: Set<UUID> = []
    public var roomsImported = 0
    public var wallsImported = 0
    public var openingsImported = 0
    public var furnitureImported = 0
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

        // The floor height is the lowest wall bottom; everything else is measured up from it.
        let wallSurfaces = scan.surfaces.filter { $0.category == .wall }
        let floorY = wallSurfaces.compactMap { s -> Double? in
            guard let pose = ScanPose(s.transform), s.dimensions.count >= 2 else { return nil }
            return pose.center.y - s.dimensions[1] / 2
        }.min() ?? 0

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
            let kind = catalogKind(forScanCategory: o.category, attributes: o.attributes)
            var item = FurnitureCatalog.make(kind, at: pose.planCenter)
            item.size = Size3(width: max(0.05, o.dimensions[0]), depth: max(0.05, o.dimensions[2]), height: max(0.02, o.dimensions[1]))
            item.rotation = pose.planAngle
            item.elevation = max(0, pose.center.y - o.dimensions[1] / 2 - floorY)
            if item.elevation < 0.05 { item.elevation = 0 }
            item.scanObjectID = o.id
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
    /// Adds a scan's rooms to the ground floor and records the scan. Rooms scanned in one
    /// continuous session keep their relative positions; the whole batch is shifted so it
    /// lands beside any rooms that are already in the project instead of on top of them.
    @discardableResult
    mutating func importScan(_ bundle: ScanBundle, originalFileName: String) -> ScanImportReport {
        var (rooms, report) = ScanImporter.rooms(from: bundle, preservingOpeningIDs: false)
        if let existing = floors[0].worldBounds,
           let incoming = rooms.compactMap(\.worldBounds).reduce(nil, { acc, b in acc?.union(b) ?? b }) as Bounds2? {
            let shift = Point2(existing.max.x - incoming.min.x + 1.0, existing.min.y - incoming.min.y)
            for i in rooms.indices { rooms[i].origin = rooms[i].origin + shift }
            report.notes.append("New rooms were placed to the right of the existing house — drag them into position.")
        }
        floors[0].rooms += rooms
        // Whole seconds only: the project file stores dates to the second, so this keeps "save then reopen" exact.
        let now = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
        let recordID = scans.contains { $0.id == bundle.id } ? UUID() : bundle.id
        scans.append(ScanRecord(id: recordID, name: bundle.name, importedAt: now, fileName: originalFileName))
        return report
    }
}
