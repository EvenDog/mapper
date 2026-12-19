// RoomTypes.swift
// What kind of room a room is: kitchen, bedroom, bathroom and so on. The type gives the room an
// icon in the list, a colour tint on the plan, and a sensible floor when the type is first chosen.
// A room with no chosen type is given one from its name when the name makes it obvious.

import Foundation

public enum RoomType: String, Codable, Sendable, CaseIterable {
    case living, kitchen, dining, bedroom, bathroom, hallway, office, laundry, garage, utility, outdoor

    public var label: String {
        switch self {
        case .living: "Living Room"; case .kitchen: "Kitchen"; case .dining: "Dining Room"
        case .bedroom: "Bedroom"; case .bathroom: "Bathroom"; case .hallway: "Hallway / Entry"
        case .office: "Office"; case .laundry: "Laundry"; case .garage: "Garage"
        case .utility: "Utility / Storage"; case .outdoor: "Porch / Patio"
        }
    }

    /// The name of the SF Symbol (one of Apple's built-in icons) shown beside rooms of this type.
    public var sfSymbol: String {
        switch self {
        case .living: "sofa"; case .kitchen: "fork.knife"; case .dining: "wineglass"
        case .bedroom: "bed.double"; case .bathroom: "shower"; case .hallway: "arrow.left.and.right"
        case .office: "desktopcomputer"; case .laundry: "washer"; case .garage: "car"
        case .utility: "wrench.and.screwdriver"; case .outdoor: "tree"
        }
    }

    /// The colour laid faintly over rooms of this type on the plan.
    public var tint: RGBA {
        switch self {
        case .living: RGBA(hex: 0x4C9AFF); case .kitchen: RGBA(hex: 0xFF9F1A); case .dining: RGBA(hex: 0xE0589B)
        case .bedroom: RGBA(hex: 0x8E6BE8); case .bathroom: RGBA(hex: 0x1FB5C9); case .hallway: RGBA(hex: 0x9AA3AD)
        case .office: RGBA(hex: 0x3DBB6B); case .laundry: RGBA(hex: 0x6FA8DC); case .garage: RGBA(hex: 0x7A7F87)
        case .utility: RGBA(hex: 0xB08D57); case .outdoor: RGBA(hex: 0x6DA544)
        }
    }

    /// The floor a room of this type usually has.
    public var defaultFlooring: Flooring {
        switch self {
        case .living, .dining, .hallway, .office: Flooring(type: .wood, color: RGBA(hex: 0xC8A77A))
        case .bedroom: Flooring(type: .carpet, color: RGBA(hex: 0xCFC6B8), scale: 0.6)
        case .kitchen, .laundry: Flooring(type: .tile, color: RGBA(hex: 0xD9D4CC), scale: 0.6)
        case .bathroom: Flooring(type: .tile, color: RGBA(hex: 0xE6ECEF), scale: 0.3)
        case .garage, .utility: Flooring(type: .concrete, color: RGBA(hex: 0xB9BBBD))
        case .outdoor: Flooring(type: .wood, color: RGBA(hex: 0x9C7B5B), scale: 1.5)
        }
    }

    /// Words in a room's name that give its type away, most specific types first
    /// ("Bedroom" must not be read as a plain "room", nor "Dining Room" as a living room).
    private static let hints: [(type: RoomType, words: [String])] = [
        (.bathroom, ["bath", "shower", "toilet", "powder", "ensuite", "en-suite", "restroom", "wc"]),
        (.bedroom, ["bed", "nursery", "guest room"]),
        (.kitchen, ["kitchen", "pantry", "scullery"]),
        (.dining, ["dining", "breakfast"]),
        (.laundry, ["laundry", "mud"]),
        (.garage, ["garage", "carport", "workshop"]),
        (.office, ["office", "study", "den", "library"]),
        (.hallway, ["hall", "entry", "foyer", "landing", "corridor", "stair", "lobby"]),
        (.outdoor, ["porch", "patio", "deck", "balcony", "terrace", "garden", "yard"]),
        (.utility, ["utility", "storage", "store", "boiler", "mechanical", "attic", "basement", "cellar"]),
        (.living, ["living", "lounge", "family", "sitting", "great room", "tv room", "media", "play"]),
    ]

    /// The type a room's name suggests ("Main Bathroom" → bathroom), or nil when the name says nothing.
    public static func guess(fromName name: String) -> RoomType? {
        let lowered = name.lowercased()
        // Split the name into its words ("Main Bathroom" → "main", "bathroom").
        let words = lowered.split { !$0.isLetter }.map(String.init)
        // A one-word hint must start a word, so "den" matches "Den" but not "Garden";
        // a hint of several words ("guest room") just has to appear in the name.
        return hints.first { hint in
            hint.words.contains { h in h.contains(" ") || h.contains("-") ? lowered.contains(h) : words.contains { $0.hasPrefix(h) } }
        }?.type
    }
}

public extension Room {
    /// The room's type: the one the user chose, or else the one its name suggests. Nil when neither is known.
    /// A closet has no type of its own (it is part of its room).
    var resolvedType: RoomType? {
        isCloset ? nil : type ?? RoomType.guess(fromName: name)
    }
}

public extension HouseProject {
    /// Sets (or with nil, clears) a room's type. If the room still has the floor every new room starts
    /// with, it gets the usual floor for the new type; a floor the user has already chosen is left alone.
    mutating func setRoomType(_ roomID: UUID, to type: RoomType?) {
        guard let path = roomPath(roomID) else { return }
        floors[path.floor].rooms[path.room].type = type
        if let type, floors[path.floor].rooms[path.room].flooring == Flooring() {
            floors[path.floor].rooms[path.room].flooring = type.defaultFlooring
        }
    }
}
