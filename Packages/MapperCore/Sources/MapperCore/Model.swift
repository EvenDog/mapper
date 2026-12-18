// Model.swift
// The house data model: every type that gets saved in a project file.
// All lengths are METRES and all angles are RADIANS unless a name says otherwise.
// "Codable" (used on every type here) is Swift's built-in way to turn a struct into JSON text and back.

import Foundation

/// The version number written into every project file, so future versions of the app can upgrade old files.
public let currentProjectFormatVersion = 1

// MARK: - Small value types

/// A point (or a 2D direction) on the floor plan. x grows to the right, y grows "down the page".
/// In 3D, plan x becomes world X, plan y becomes world Z, and height is world Y (up).
public struct Point2: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
    public static let zero = Point2(0, 0)
}

/// The size of a box-shaped object: width (left-right), depth (front-back), height (floor-up).
public struct Size3: Codable, Hashable, Sendable {
    public var width: Double
    public var depth: Double
    public var height: Double
    public init(width: Double, depth: Double, height: Double) {
        self.width = width; self.depth = depth; self.height = height
    }
}

/// A colour stored as red/green/blue/alpha, each from 0 to 1.
public struct RGBA: Codable, Hashable, Sendable {
    public var r: Double, g: Double, b: Double, a: Double
    public init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }
    /// Builds a colour from a web-style hex number, e.g. `RGBA(hex: 0xF5F1E8)`.
    public init(hex: UInt32) {
        self.init(Double((hex >> 16) & 0xFF) / 255, Double((hex >> 8) & 0xFF) / 255, Double(hex & 0xFF) / 255)
    }
    /// Returns a lighter (amount > 0) or darker (amount < 0) version of this colour.
    public func adjusted(_ amount: Double) -> RGBA {
        func c(_ v: Double) -> Double { min(1, max(0, v + amount)) }
        return RGBA(c(r), c(g), c(b), a)
    }
    public static let white = RGBA(1, 1, 1)
    public static let wallDefault = RGBA(hex: 0xF4F1EA)
}

public enum UnitSystem: String, Codable, Sendable, CaseIterable {
    case imperial   // feet and inches
    case metric     // metres
}

// MARK: - Project

/// The whole editable house: floors, rooms, devices, saved dashboard views, and settings.
public struct HouseProject: Codable, Equatable, Sendable {
    public var formatVersion: Int = currentProjectFormatVersion
    public var id = UUID()
    public var name: String
    public var units: UnitSystem = .imperial
    public var floors: [Floor] = []
    public var devices: [Device] = []
    public var views: [SavedView] = []
    /// Image files (stored in the project's `textures/` folder) that floors can use.
    public var textures: [TextureAsset] = []
    /// A record of each scan that was imported (the original file is kept in `scans/`).
    public var scans: [ScanRecord] = []
    public var homeAssistant = HASettings()

    public init(name: String) {
        self.name = name
        self.floors = [Floor(name: "Ground Floor")]
    }
}

/// One storey of the house. The first version of the app edits a single floor,
/// but the file format already holds a list so more floors can be added later.
public struct Floor: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var level: Int = 0
    /// Height of this floor's surface above the ground floor.
    public var elevation: Double = 0
    public var rooms: [Room] = []
    public init(name: String) { self.name = name }
}

/// A room. Its walls and furniture are stored in the room's own "local" coordinates;
/// `origin` and `rotation` say where the room sits in the house. Moving or rotating a
/// room therefore never changes the numbers stored for its walls and furniture.
public struct Room: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var origin: Point2 = .zero
    public var rotation: Double = 0
    public var walls: [Wall] = []
    public var furniture: [Furniture] = []
    public var flooring = Flooring()
    /// Which imported scan room this came from (nil for hand-drawn rooms).
    public var scanRoomID: UUID?
    public init(name: String) { self.name = name }
}

/// A straight wall. `start`→`end` is the wall's INTERIOR face (the side you see from inside
/// the room); the thickness extends outward, away from the room.
public struct Wall: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var start: Point2
    public var end: Point2
    public var height: Double = 2.44        // 8 ft
    public var thickness: Double = 0.114    // 4.5 in (a typical interior wall)
    /// Paint on the side facing into the room.
    public var interiorColor: RGBA = .wallDefault
    /// Paint on the other side (outside, or the neighbouring room if the wall is not shared).
    public var exteriorColor: RGBA = .wallDefault
    public var openings: [Opening] = []
    /// Hidden walls are drawn as a low stub in 3D so you can see into the room.
    public var isHidden = false
    public init(start: Point2, end: Point2) { self.start = start; self.end = end }
}

public enum OpeningKind: String, Codable, Sendable, CaseIterable {
    case door, window, opening
    public var label: String {
        switch self { case .door: "Door"; case .window: "Window"; case .opening: "Opening" }
    }
}

/// The particular type of door or window. Each style belongs to one `OpeningKind`.
/// It changes how the opening is drawn (plan symbol and 3D model), not the hole in the wall.
public enum OpeningStyle: String, Codable, Sendable, CaseIterable {
    // Doors
    case hinged, double, sliding, pocket, bifold, barn, garage
    // Windows
    case fixed, hung, casement, slider

    public var kind: OpeningKind {
        switch self {
        case .hinged, .double, .sliding, .pocket, .bifold, .barn, .garage: .door
        case .fixed, .hung, .casement, .slider: .window
        }
    }

    public var label: String {
        switch self {
        case .hinged: "Hinged Door"; case .double: "Double (French) Door"; case .sliding: "Sliding Glass Door"
        case .pocket: "Pocket Door"; case .bifold: "Bifold Door"; case .barn: "Barn Door"; case .garage: "Garage Door"
        case .fixed: "Fixed (Picture) Window"; case .hung: "Single / Double-Hung Window"
        case .casement: "Casement Window"; case .slider: "Sliding Window"
        }
    }

    /// A typical size for a new one, in metres: width, height, and height of the bottom above the floor.
    public var standardSize: (width: Double, height: Double, sill: Double) {
        switch self {
        case .hinged:   (0.81, 2.03, 0)        // 32" × 80"
        case .double:   (1.52, 2.03, 0)        // 60" × 80"
        case .sliding:  (1.83, 2.03, 0)        // 72" × 80"
        case .pocket:   (0.76, 2.03, 0)        // 30" × 80"
        case .bifold:   (0.91, 2.03, 0)        // 36" × 80"
        case .barn:     (0.91, 2.03, 0)
        case .garage:   (2.44, 2.13, 0)        // 8' × 7'
        case .fixed:    (1.52, 1.22, 0.91)     // 60" × 48"
        case .hung:     (0.91, 1.22, 0.91)     // 36" × 48"
        case .casement: (0.61, 1.22, 0.91)     // 24" × 48"
        case .slider:   (1.22, 0.91, 1.07)     // 48" × 36"
        }
    }

    /// True for styles where it matters which end the hinge (or the pocket, or the stack of panels) is on.
    public var hasHingeSide: Bool {
        switch self { case .hinged, .pocket, .bifold, .barn, .casement: true; default: false }
    }
    /// True for doors that swing, so "opens into the room / out of the room" makes sense.
    public var hasSwingDirection: Bool {
        switch self { case .hinged, .double, .bifold: true; default: false }
    }

    public static func styles(for kind: OpeningKind) -> [OpeningStyle] { allCases.filter { $0.kind == kind } }
}

/// A door, window, or plain opening cut into a wall.
public struct Opening: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var kind: OpeningKind
    /// Distance along the wall from `wall.start` to the CENTRE of the opening.
    public var offset: Double
    public var width: Double
    public var height: Double
    /// Height of the bottom of the opening above the floor (0 for doors).
    public var sill: Double
    /// If this wall is shared with a neighbouring room, the matching opening on the neighbour's wall.
    public var linkedOpeningID: UUID?
    /// The door/window type. `nil` (as in files saved before styles existed) means the plain default; see `resolvedStyle`.
    public var style: OpeningStyle?
    /// Hinge at the wall's END side instead of its start side (`nil` = start).
    public var hingeAtEnd: Bool?
    /// The door swings out of this room instead of into it (`nil` = into the room).
    public var swingsOut: Bool?

    public init(kind: OpeningKind, style: OpeningStyle? = nil, offset: Double, width: Double? = nil, height: Double? = nil, sill: Double? = nil) {
        self.kind = kind
        self.offset = offset
        self.style = style?.kind == kind ? style : nil
        if let standard = self.style?.standardSize {
            self.width = width ?? standard.width; self.height = height ?? standard.height; self.sill = sill ?? standard.sill
            return
        }
        switch kind {
        case .door:    self.width = width ?? 0.81; self.height = height ?? 2.03; self.sill = sill ?? 0
        case .window:  self.width = width ?? 0.91; self.height = height ?? 1.22; self.sill = sill ?? 0.91
        case .opening: self.width = width ?? 1.22; self.height = height ?? 2.13; self.sill = sill ?? 0
        }
    }

    /// The style to draw: the stored one if it fits the kind, otherwise a plain hinged door or fixed window.
    /// Plain openings (no door or window in them) have no style.
    public var resolvedStyle: OpeningStyle? {
        if let style, style.kind == kind { return style }
        switch kind { case .door: return .hinged; case .window: return .fixed; case .opening: return nil }
    }

    /// A door in a wall shared by two rooms is stored twice, once per room, so each room knows about the hole.
    /// Only one of the pair (the "primary") draws the actual door or window, so it isn't drawn double.
    public var drawsItsDoorOrWindow: Bool {
        guard let linkedOpeningID else { return true }
        return id.uuidString < linkedOpeningID.uuidString
    }
}

public enum FurnitureMaterial: String, Codable, Sendable, CaseIterable {
    case fabric, wood, metal, plastic, stone, glass
    public var label: String { rawValue.capitalized }
}

/// A piece of furniture or an appliance. `kind` names an entry in the furniture catalog
/// (see Catalog.swift), which describes its shape.
public struct Furniture: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var kind: String
    /// Centre of the object on the floor, in room-local coordinates.
    public var position: Point2
    /// Height of the object's base above the floor (e.g. a wall-mounted TV).
    public var elevation: Double = 0
    public var rotation: Double = 0
    public var size: Size3
    public var color: RGBA
    public var material: FurnitureMaterial
    /// The RoomPlan object this came from, if it was scanned.
    public var scanObjectID: UUID?
    /// Reserved for a future "import custom 3D model" feature: a file name inside the project's `assets/` folder.
    public var assetRef: String?
    /// Shape settings for adjustable pieces, e.g. `["returnDepth": 0.6, "side": 1]` for an L-shaped desk.
    /// Which settings exist, and what they mean, is defined per kind in `Catalog.swift`. A missing entry
    /// (or `nil`, as in files saved before this existed) means "use the catalogue's default".
    public var options: [String: Double]?
    public init(name: String, kind: String, position: Point2, size: Size3, color: RGBA, material: FurnitureMaterial) {
        self.name = name; self.kind = kind; self.position = position
        self.size = size; self.color = color; self.material = material
    }
}

public enum FlooringType: String, Codable, Sendable, CaseIterable {
    case wood, tile, carpet, concrete, image
    public var label: String {
        switch self {
        case .wood: "Wood"; case .tile: "Tile"; case .carpet: "Carpet"
        case .concrete: "Concrete / Coating"; case .image: "Imported Image"
        }
    }
}

/// The floor finish of one room.
public struct Flooring: Codable, Equatable, Sendable {
    public var type: FlooringType = .wood
    public var color = RGBA(hex: 0xC8A77A)
    /// Used when `type == .image`: which entry of `HouseProject.textures` to show.
    public var textureID: UUID?
    /// How many metres one repeat of the pattern covers (bigger = larger planks/tiles).
    public var scale: Double = 1.2
    /// Pattern direction in DEGREES (0 = planks run along the room's x axis).
    public var rotationDegrees: Double = 0
    public init() {}
    public init(type: FlooringType, color: RGBA, scale: Double = 1.2, rotationDegrees: Double = 0) {
        self.type = type; self.color = color; self.scale = scale; self.rotationDegrees = rotationDegrees
    }
}

/// An image file stored inside the project so the project stays portable.
public struct TextureAsset: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    /// File name inside the project's `textures/` folder.
    public var fileName: String
    public init(name: String, fileName: String) { self.name = name; self.fileName = fileName }
}

public struct ScanRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var importedAt: Date
    /// File name inside the project's `scans/` folder (the untouched original scan).
    public var fileName: String
    public init(id: UUID, name: String, importedAt: Date, fileName: String) {
        self.id = id; self.name = name; self.importedAt = importedAt; self.fileName = fileName
    }
}

// MARK: - Home Assistant

public enum DeviceKind: String, Codable, Sendable, CaseIterable {
    case ceilingLight, lamp, light, plug, wallSwitch
    public var label: String {
        switch self {
        case .ceilingLight: "Ceiling Light"; case .lamp: "Lamp"; case .light: "Light"
        case .plug: "Smart Plug"; case .wallSwitch: "Switch"
        }
    }
    /// The Material Design icon name Home Assistant shows for this device.
    public var mdiIcon: String {
        switch self {
        case .ceilingLight: "mdi:ceiling-light"; case .lamp: "mdi:floor-lamp"; case .light: "mdi:lightbulb"
        case .plug: "mdi:power-socket-us"; case .wallSwitch: "mdi:light-switch"
        }
    }
    /// The SF Symbol (Apple's icon set) the Mac editor shows for this device.
    public var sfSymbol: String {
        switch self {
        case .ceilingLight: "light.recessed"; case .lamp: "lamp.floor"; case .light: "lightbulb"
        case .plug: "powerplug"; case .wallSwitch: "lightswitch.on"
        }
    }
    public var defaultHeight: Double {
        switch self {
        case .ceilingLight: 2.4; case .lamp: 1.4; case .light: 1.8; case .plug: 0.4; case .wallSwitch: 1.2
        }
    }
}

/// A Home Assistant device placed in the house. `entityID` is Home Assistant's name for
/// the device, like `light.kitchen_ceiling`. The device keeps its own `id`, so renaming,
/// moving, or re-exporting never loses the link.
public struct Device: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var entityID: String
    public var kind: DeviceKind
    public var roomID: UUID?
    /// Position in the room's local coordinates (ignored while attached to furniture).
    public var position: Point2
    /// Height above the floor.
    public var height: Double
    /// If set, the marker follows this piece of furniture (e.g. a lamp).
    public var furnitureID: UUID?
    public init(name: String, entityID: String, kind: DeviceKind, roomID: UUID?, position: Point2) {
        self.name = name; self.entityID = entityID; self.kind = kind
        self.roomID = roomID; self.position = position; self.height = kind.defaultHeight
    }
    /// The part before the dot in an entity ID ("light" in "light.kitchen").
    public var domain: String { entityID.split(separator: ".").first.map(String.init) ?? "" }
    /// True when the entity ID has the right shape and is a type this app supports.
    public var hasValidEntityID: Bool {
        let parts = entityID.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, ["light", "switch"].contains(String(parts[0])), !parts[1].isEmpty else { return false }
        return parts[1].allSatisfy { $0.isLowercase || $0.isNumber || $0 == "_" }
    }
}

/// Non-secret Home Assistant settings. The access token is NOT stored here; the Mac app keeps it in the Keychain.
public struct HASettings: Codable, Equatable, Sendable {
    /// The URL path of the dashboard the export is installed into, e.g. "mapper-home".
    public var dashboardPath = "mapper-home"
    /// Folder name under Home Assistant's `www/` folder where images are copied.
    public var assetFolder = "mapper"
    public init() {}
}

// MARK: - Saved dashboard views

public enum ViewScope: Codable, Equatable, Hashable, Sendable {
    case wholeHouse
    case room(UUID)
}

public enum ViewMode: String, Codable, Sendable, CaseIterable {
    case plan2D       // straight-down floor plan
    case dollhouse3D  // angled 3D rendering
    public var label: String { self == .plan2D ? "2D Floor Plan" : "3D Dollhouse" }
}

/// A fixed camera view that gets exported as one dashboard image.
public struct SavedView: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var scope: ViewScope
    public var mode: ViewMode
    /// Camera direction for 3D views, in DEGREES. yaw spins around the house, pitch tilts down (90 = straight down).
    public var yawDegrees: Double = 35
    public var pitchDegrees: Double = 50
    /// 1 = fit the whole scope in the picture; 2 = twice as close.
    public var zoom: Double = 1
    /// Slide the picture sideways / up-down, as a fraction of the image size.
    public var panX: Double = 0
    public var panY: Double = 0
    /// 1600 × 1000 (16:10) fits an iPad in landscape without scrolling.
    public var imageWidth: Int = 1600
    public var imageHeight: Int = 1000
    /// Walls the user chose to hide in this view.
    public var hiddenWallIDs: Set<UUID> = []
    /// Automatically lower the walls that would block the camera's view.
    public var hideWallsFacingCamera = true
    public var showCeilings = false
    public var showRoomLabels = true
    /// Size of the tappable device icons on the dashboard, in CSS pixels.
    public var iconSize: Double = 30
    /// Manual nudges for device controls, keyed by device ID, as a fraction of the image size.
    /// Stored as an OFFSET from the calculated position so they survive re-exporting.
    public var controlOffsets: [UUID: Point2] = [:]

    public init(name: String, scope: ViewScope, mode: ViewMode) {
        self.name = name; self.scope = scope; self.mode = mode
    }
}
