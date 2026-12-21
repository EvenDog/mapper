// ClutterChecks.swift
// Helps tidy up after a scan. A room scan sometimes turns clutter (a laundry pile, a stack of boxes)
// into "furniture". This file decides which scanned objects look doubtful, so the phone's review
// screen and the Mac's Clean Up Furniture sheet can offer to remove them, and it changes a piece
// from one catalogue kind to another when the scanner guessed the wrong type.

import Foundation

/// Why a scanned object might be clutter instead of real furniture.
public enum ClutterReason: String, Sendable {
    case unsure         // the scanner itself reported low confidence
    case tiny           // too small to be furniture
    case unrecognised   // no matching catalogue piece, so it would come in as a plain box

    /// A short explanation to show next to the object.
    public var label: String {
        switch self {
        case .unsure: "Scanner was not sure"
        case .tiny: "Very small"
        case .unrecognised: "Not recognised"
        }
    }
}

public enum ClutterCheck {
    /// Anything whose longer side on the floor is under this many metres counts as tiny (30 cm).
    public static let tinySide = 0.3

    /// The reason an object looks like clutter, or nil when it looks like real furniture.
    /// `kind` is its catalogue kind, `size` its measured size, `uncertain` true for a low-confidence scan.
    public static func reason(kind: String, size: Size3, uncertain: Bool) -> ClutterReason? {
        if uncertain { return .unsure }
        if kind == "box" { return .unrecognised }
        if max(size.width, size.depth) < tinySide { return .tiny }
        return nil
    }
}

public extension ScanObject {
    /// The catalogue kind this object becomes: the one picked by hand if there is one, else the best guess.
    var catalogKind: String {
        kindOverride ?? ScanImporter.catalogKind(forScanCategory: category, attributes: attributes)
    }

    /// The object's measured size (RoomPlan lists width, height, depth in that order), or nil if the data is incomplete.
    var size: Size3? {
        dimensions.count >= 3 ? Size3(width: dimensions[0], depth: dimensions[2], height: dimensions[1]) : nil
    }

    /// Why this object looks like clutter, or nil when it looks like real furniture.
    var clutterReason: ClutterReason? {
        ClutterCheck.reason(kind: catalogKind, size: size ?? Size3(width: 1, depth: 1, height: 1), uncertain: confidence == .low)
    }
}

public extension Furniture {
    /// Why this scanned piece looks like clutter. Nil for real-looking furniture and for anything placed by hand.
    var clutterReason: ClutterReason? {
        guard scanObjectID != nil else { return nil }
        return ClutterCheck.reason(kind: kind, size: size, uncertain: scanUncertain == true)
    }

    /// The same piece as a different catalogue kind: it keeps its place and measured size, and takes the
    /// new kind's colour, material and (unless it was renamed by hand) name.
    func retyped(as newKind: String) -> Furniture {
        let old = FurnitureCatalog.item(kind), new = FurnitureCatalog.item(newKind)
        var copy = self
        copy.kind = new.id
        if name == old.name { copy.name = new.name }
        copy.color = new.color
        copy.material = new.material
        copy.options = nil              // shape settings belong to the old kind
        copy.assetRef = nil             // so does an imported 3D model
        copy.scanUncertain = nil        // a person has now looked at it
        return copy
    }
}

public extension HouseProject {
    /// Every scanned piece of furniture on a floor, with the name of the room it is in.
    func scannedFurniture(onFloor floor: Int) -> [(item: Furniture, room: String)] {
        guard floors.indices.contains(floor) else { return [] }
        return floors[floor].rooms.flatMap { room in
            room.furniture.filter { $0.scanObjectID != nil }.map { (item: $0, room: room.name) }
        }
    }

    /// Removes some pieces and changes the kind of others, as chosen in Clean Up Furniture.
    mutating func cleanUpFurniture(removing: Set<UUID>, retyping: [UUID: String]) {
        for id in removing { deleteFurniture(id) }
        for (id, kind) in retyping where !removing.contains(id) {
            updateFurniture(id) { $0 = $0.retyped(as: kind) }
        }
    }
}
