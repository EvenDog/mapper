// RoomPlanConverter.swift
// Copies a RoomPlan result (CapturedRoom) into Mapper's own plain scan format (ScanRoom).
// Every measurement RoomPlan provides is kept: sizes, positions/rotations (the 4×4 transform),
// categories, identifiers and confidence. The untouched RoomPlan data is stored too.

import Foundation
import MapperCore
import RoomPlan
import simd

enum RoomPlanConverter {

    /// A 4×4 matrix as 16 numbers, column by column (the layout ScanImport.swift expects).
    static func numbers(_ m: simd_float4x4) -> [Double] {
        (0..<4).flatMap { column in (0..<4).map { row in Double(m[column][row]) } }
    }

    static func confidence(_ c: CapturedRoom.Confidence) -> ScanConfidence {
        switch c {
        case .high: .high
        case .medium: .medium
        case .low: .low
        @unknown default: .medium
        }
    }

    static func surface(_ s: CapturedRoom.Surface) -> ScanSurface {
        let category: ScanSurfaceCategory = switch s.category {
        case .wall: .wall
        case .opening: .opening
        case .window: .window
        case .door: .door
        case .floor: .floor
        @unknown default: .opening
        }
        return ScanSurface(id: s.identifier, category: category, confidence: confidence(s.confidence),
                           dimensions: [Double(s.dimensions.x), Double(s.dimensions.y), Double(s.dimensions.z)],
                           transform: numbers(s.transform), parentID: s.parentIdentifier, isCurved: s.curve == nil ? nil : true)
    }

    static func object(_ o: CapturedRoom.Object) -> ScanObject {
        // String(describing:) turns an enum case into its name, e.g. `.sofa` → "sofa", `.coffee` → "coffee".
        ScanObject(id: o.identifier, category: String(describing: o.category),
                   attributes: o.attributes.map { String(describing: $0) },
                   confidence: confidence(o.confidence),
                   dimensions: [Double(o.dimensions.x), Double(o.dimensions.y), Double(o.dimensions.z)],
                   transform: numbers(o.transform))
    }

    /// Converts a whole captured room.
    static func scanRoom(from room: CapturedRoom, name: String, includeRaw: Bool = true) -> ScanRoom {
        var scan = ScanRoom(name: name)
        scan.surfaces = (room.walls + room.doors + room.windows + room.openings + room.floors).map(surface)
        scan.objects = room.objects.map(object)
        if includeRaw { scan.rawCapturedRoomJSON = try? JSONEncoder().encode(room) }
        return scan
    }

    /// RoomPlan's own guess at what kind of room this is, used as the suggested name.
    static func suggestedName(for room: CapturedRoom) -> String? {
        switch room.sections.first?.label {
        case .livingRoom: "Living Room"
        case .bedroom: "Bedroom"
        case .bathroom: "Bathroom"
        case .kitchen: "Kitchen"
        case .diningRoom: "Dining Room"
        default: nil
        }
    }

    /// Asks RoomPlan to merge the saved rooms into one structure and writes it as a USDZ 3D file.
    /// This is an optional extra (a ready-made 3D model for other apps); the Mac editor does not need it.
    static func exportUSDZ(from bundle: ScanBundle, to url: URL) async throws {
        let rooms = try bundle.rooms.map { room in
            guard let data = room.rawCapturedRoomJSON else { throw CocoaError(.fileReadCorruptFile) }
            return try JSONDecoder().decode(CapturedRoom.self, from: data)
        }
        let structure = try await StructureBuilder(options: [.beautifyObjects]).capturedStructure(from: rooms)
        try structure.export(to: url)
    }
}
