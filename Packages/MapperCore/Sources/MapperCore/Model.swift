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
    /// One portable mesh per import, shared by every placement across all floors.
    public var furnitureModels: [FurnitureModel]?
    public var lightingScenes: [LightingScene]?

    public func furnitureModel(_ ref: String?) -> FurnitureModel? {
        guard let ref else { return nil }
        return furnitureModels?.first { $0.id.uuidString == ref }
    }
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
    /// A picture of an existing floor plan shown faintly under this floor, to draw over. Optional so
    /// house files saved before this existed still open.
    public var traceImage: TraceImage?
    /// Notes written on the plan, and measurements drawn on it to stay (see Annotations.swift).
    /// Optional, like `traceImage`, so older house files still open.
    public var labels: [PlanLabel]?
    public var dimensions: [DimensionLine]?
    public init(name: String) { self.name = name }

    /// The labels and dimension lines as plain lists (empty when there are none).
    public var labelList: [PlanLabel] { labels ?? [] }
    public var dimensionList: [DimensionLine] { dimensions ?? [] }
}

/// A floor-plan picture to trace over. The picture file itself is kept with the project's other images.
public struct TraceImage: Codable, Equatable, Sendable {
    /// File name inside the project's `textures/` folder.
    public var fileName: String
    /// Where the picture's top-left corner sits, in house coordinates.
    public var origin: Point2
    /// The picture's size in pixels.
    public var pixelWidth: Double
    public var pixelHeight: Double
    /// How many metres one pixel of the picture covers. "Set Scale" works this out from a known length.
    public var metresPerPixel: Double
    /// How strongly it shows, from 0 (invisible) to 1 (solid).
    public var opacity = 0.5
    public var isHidden = false

    public init(fileName: String, origin: Point2, pixelWidth: Double, pixelHeight: Double, metresPerPixel: Double) {
        self.fileName = fileName; self.origin = origin
        self.pixelWidth = pixelWidth; self.pixelHeight = pixelHeight; self.metresPerPixel = metresPerPixel
    }

    /// The rectangle the picture covers on the plan.
    public var bounds: Bounds2 {
        Bounds2(min: origin, max: origin + Point2(pixelWidth * metresPerPixel, pixelHeight * metresPerPixel))
    }

    /// Rescales the picture so that the distance between two points on it (given in house coordinates as
    /// they are now) becomes `realLength` metres. The first point stays exactly where it is.
    public mutating func setScale(from a: Point2, to b: Point2, realLength: Double) {
        let current = a.distance(to: b)
        guard current > 1e-6, realLength > 1e-6 else { return }
        let factor = realLength / current
        origin = a + (origin - a) * factor
        metresPerPixel *= factor
    }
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
    public var importedCaptureHeading: Double?
    /// Glow areas drawn on this room's floor. Optional so house files saved before zones existed still open;
    /// use `zoneList` to read it as a plain list.
    public var zones: [Zone]?
    /// For a closet: the room it belongs to. Nil for an ordinary room. Optional so older house files
    /// still open. See Closets.swift.
    public var parentRoomID: UUID?
    /// What kind of room this is (kitchen, bedroom…), when the user has chosen one. Nil means "work it
    /// out from the name"; see `resolvedType` in RoomTypes.swift. Optional so older house files still open.
    public var type: RoomType?
    public init(name: String) { self.name = name }

    /// The room's zones as a plain list (empty when there are none).
    public var zoneList: [Zone] {
        get { zones ?? [] }
        set { zones = newValue.isEmpty ? nil : newValue }
    }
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
    /// For a curved wall: how far its middle is pushed sideways, in metres, to the left of the direction
    /// from start to end (negative = to the right). Nil or 0 = a straight wall. See CurvedWalls.swift.
    public var bulge: Double?
    /// True for an "open edge": a side of the room where no wall is built. The room's floor still ends
    /// here, but nothing is drawn and it can't hold a door. Used where a closet borrows its room's wall.
    /// Optional so older house files still open; use `isOpenEdge` to read it.
    public var openEdge: Bool?
    /// Protect the wall in room coordinates, allowing the entire room to move.
    public var geometryLocked: Bool?
    public var railing: Bool?
    public init(start: Point2, end: Point2) { self.start = start; self.end = end }

    /// Whether this is an open edge (no wall built here).
    public var isOpenEdge: Bool { openEdge ?? false }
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
    case entry, dutch, pivot, cafe, doublePocket, doubleBarn, folding, garageDouble, rollUp
    // Windows
    case fixed, hung, casement, slider
    case awning, hopper, pictureFlanked, bay, bow, round, halfRound, glassBlock, louvre, windowWall
    /// A walk-through with an arched top and no door. Only used to ask for one: the opening it makes
    /// is a plain opening whose top shape is arched (see `Opening.init`).
    case archway
    /// A recess in the room's side of the wall that does not go right through (for a shelf, a statue, a TV).
    case niche

    public var kind: OpeningKind {
        switch self {
        case .hinged, .double, .sliding, .pocket, .bifold, .barn, .garage,
             .entry, .dutch, .pivot, .cafe, .doublePocket, .doubleBarn, .folding, .garageDouble, .rollUp: .door
        case .fixed, .hung, .casement, .slider,
             .awning, .hopper, .pictureFlanked, .bay, .bow, .round, .halfRound, .glassBlock, .louvre, .windowWall: .window
        case .archway, .niche: .opening
        }
    }

    public var label: String {
        switch self {
        case .hinged: "Hinged Door"; case .double: "Double (French) Door"; case .sliding: "Sliding Glass Door"
        case .pocket: "Pocket Door"; case .bifold: "Bifold Door"; case .barn: "Barn Door"; case .garage: "Garage Door"
        case .entry: "Entry Door with Sidelights"; case .dutch: "Dutch (Split) Door"; case .pivot: "Pivot Door"
        case .cafe: "Café Doors (Swing Both Ways)"; case .doublePocket: "Double Pocket Door"; case .doubleBarn: "Double Barn Door"
        case .folding: "Folding Patio Door"; case .garageDouble: "Garage Door (Two-Car)"; case .rollUp: "Roll-Up Door"
        case .fixed: "Fixed (Picture) Window"; case .hung: "Single / Double-Hung Window"
        case .casement: "Casement Window"; case .slider: "Sliding Window"
        case .awning: "Awning Window"; case .hopper: "Hopper Window"; case .pictureFlanked: "Picture Window with Opening Sides"
        case .bay: "Bay Window"; case .bow: "Bow Window"; case .round: "Round Window"; case .halfRound: "Half-Round Window"
        case .glassBlock: "Glass Block"; case .louvre: "Louvre Window"; case .windowWall: "Window Wall (Floor to Ceiling)"
        case .archway: "Arched Opening"; case .niche: "Wall Niche (Recess)"
        }
    }

    /// The heading this style goes under in the door and window menus.
    public var menuGroup: String {
        switch self {
        case .hinged, .double, .entry, .dutch, .pivot, .cafe: "Swinging"
        case .sliding, .pocket, .doublePocket, .barn, .doubleBarn: "Sliding"
        case .bifold, .folding: "Folding"
        case .garage, .garageDouble, .rollUp: "Garage"
        case .fixed, .pictureFlanked, .windowWall, .glassBlock: "Fixed"
        case .hung, .casement, .slider, .awning, .hopper, .louvre: "Opening"
        case .bay, .bow: "Projecting"
        case .round, .halfRound: "Shaped"
        case .archway, .niche: "Openings"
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
        case .entry:    (1.52, 2.03, 0)        // a 36" door with a 12" sidelight each side
        case .dutch:    (0.91, 2.03, 0)
        case .pivot:    (1.07, 2.13, 0)        // 42" × 84"
        case .cafe:     (0.81, 2.03, 0)
        case .doublePocket: (1.52, 2.03, 0)
        case .doubleBarn:   (1.52, 2.03, 0)
        case .folding:  (3.05, 2.03, 0)        // 10' wide
        case .garageDouble: (4.88, 2.13, 0)    // 16' × 7'
        case .rollUp:   (2.44, 2.44, 0)        // 8' × 8'
        case .fixed:    (1.52, 1.22, 0.91)     // 60" × 48"
        case .hung:     (0.91, 1.22, 0.91)     // 36" × 48"
        case .casement: (0.61, 1.22, 0.91)     // 24" × 48"
        case .slider:   (1.22, 0.91, 1.07)     // 48" × 36"
        case .awning:   (0.91, 0.61, 1.52)     // 36" × 24", set high
        case .hopper:   (0.81, 0.46, 1.68)     // 32" × 18", the basement kind
        case .pictureFlanked: (2.44, 1.37, 0.76)
        case .bay:      (2.13, 1.37, 0.61)     // 7' wide
        case .bow:      (2.44, 1.37, 0.61)     // 8' wide
        case .round:    (0.61, 0.61, 1.52)     // 24" across
        case .halfRound: (1.22, 0.61, 1.83)    // 48" × 24"
        case .glassBlock: (0.81, 0.81, 1.22)
        case .louvre:   (0.76, 1.07, 1.07)
        case .windowWall: (3.05, 2.29, 0.05)
        case .archway:  (1.22, 2.13, 0)
        case .niche:    (0.76, 1.07, 0.91)     // 30" × 42", at counter height
        }
    }

    /// True for styles where it matters which end the hinge (or the pocket, or the stack of panels) is on.
    public var hasHingeSide: Bool {
        switch self { case .hinged, .pocket, .bifold, .barn, .casement, .entry, .dutch, .pivot, .folding: true; default: false }
    }
    /// True for doors that swing, so "opens into the room / out of the room" makes sense.
    public var hasSwingDirection: Bool {
        switch self { case .hinged, .double, .bifold, .entry, .dutch, .folding: true; default: false }
    }
    /// True for doors that hang on a rail on one face of the wall, so "which face" makes sense.
    public var hangsOnWallFace: Bool { self == .barn || self == .doubleBarn }
    /// True when the whole thing is glass, so a pattern of grille bars can be put across it.
    public var isGlazed: Bool {
        switch self {
        case .sliding, .folding, .fixed, .hung, .casement, .slider, .awning, .hopper, .pictureFlanked, .bay, .bow, .round, .halfRound, .windowWall: true
        default: false
        }
    }
    /// True for windows that stand out from the outside of the wall.
    public var projects: Bool { self == .bay || self == .bow }
    /// True for styles whose outline is fixed by the style itself, so a separate top shape makes no sense.
    public var hasOwnShape: Bool { self == .round || self == .halfRound || projects }

    public static func styles(for kind: OpeningKind) -> [OpeningStyle] { allCases.filter { $0.kind == kind } }

    /// The styles of one kind sorted under their menu headings, headings in the order they first appear.
    public static func menuGroups(for kind: OpeningKind) -> [(name: String, styles: [OpeningStyle])] {
        var groups: [(name: String, styles: [OpeningStyle])] = []
        for style in styles(for: kind) {
            if let i = groups.firstIndex(where: { $0.name == style.menuGroup }) { groups[i].styles.append(style) }
            else { groups.append((style.menuGroup, [style])) }
        }
        return groups
    }
}

/// The shape of the top of a door, window or opening.
public enum OpeningTopShape: String, Codable, Sendable, CaseIterable {
    case square, arched, round
    public var label: String {
        switch self { case .square: "Square"; case .arched: "Arched (gentle curve)"; case .round: "Round (half circle)" }
    }
}

/// Narrow fixed windows beside a door. "Start" and "end" are the two ends of the wall the door is in.
public enum Sidelights: String, Codable, Sendable, CaseIterable {
    case none, start, end, both
    public var label: String {
        switch self { case .none: "None"; case .start: "One side"; case .end: "Other side"; case .both: "Both sides" }
    }
    /// The same sidelights seen from the other side of the wall, where start and end swap.
    public var mirrored: Sidelights { self == .start ? .end : self == .end ? .start : self }
}

/// A pattern of thin bars dividing the glass of a window or glass door.
public enum GrillePattern: String, Codable, Sendable, CaseIterable {
    case none, grid, prairie, horizontal
    public var label: String {
        switch self {
        case .none: "None"; case .grid: "Grid (small panes)"; case .prairie: "Prairie (border only)"; case .horizontal: "Horizontal bars"
        }
    }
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
    // The four details below are optional so house files saved before they existed still open (nil = plain).
    /// The shape of the top of the hole (`nil` = square).
    public var topShape: OpeningTopShape?
    /// Height of a transom (a small fixed window above the door), taken from the top of the opening (`nil` = none).
    public var transomHeight: Double?
    /// Narrow windows beside a door, taken from the sides of the opening (`nil` = none).
    public var sidelights: Sidelights?
    /// Bars across the glass (`nil` = none).
    public var grille: GrillePattern?

    /// How wide one sidelight is, and how tall a transom is when first added: 12" and 14".
    public static let sidelightWidth = 0.3
    public static let standardTransomHeight = 0.36

    public init(kind: OpeningKind, style: OpeningStyle? = nil, offset: Double, width: Double? = nil, height: Double? = nil, sill: Double? = nil) {
        self.kind = kind
        self.offset = offset
        self.style = style?.kind == kind ? style : nil
        if self.style == .entry { sidelights = .both }
        if let standard = self.style?.standardSize {
            self.width = width ?? standard.width; self.height = height ?? standard.height; self.sill = sill ?? standard.sill
            // An "arched opening" is a plain opening (no style) whose top is arched.
            if self.style == .archway { self.style = nil; topShape = .arched }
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
        if let style, style.kind == kind, style != .archway { return style }
        switch kind { case .door: return .hinged; case .window: return .fixed; case .opening: return nil }
    }

    /// A door in a wall shared by two rooms is stored twice, once per room, so each room knows about the hole.
    /// Only one of the pair (the "primary") draws the actual door or window, so it isn't drawn double.
    public var drawsItsDoorOrWindow: Bool {
        guard let linkedOpeningID else { return true }
        return id.uuidString < linkedOpeningID.uuidString
    }

    // MARK: Shape and details

    /// The top shape that applies: square unless one was chosen (and the style doesn't fix its own outline).
    public var resolvedTopShape: OpeningTopShape {
        resolvedStyle?.hasOwnShape == true ? .square : topShape ?? .square
    }

    /// How much of the opening's width each sidelight takes (0 for none). Only doors have them, and
    /// they shrink if the opening is too narrow to leave a usable door between them.
    public var sidelightWidths: (start: Double, end: Double) {
        guard kind == .door, let sidelights, sidelights != .none else { return (0, 0) }
        let count = sidelights == .both ? 2.0 : 1.0
        let each = min(Self.sidelightWidth, max(0, (width - 0.6) / count))
        return (sidelights == .end ? 0 : each, sidelights == .start ? 0 : each)
    }

    /// True for a niche: a recess in this room's side of the wall, not a hole through it.
    public var isNiche: Bool { resolvedStyle == .niche }

    /// How much of the opening's height the transom takes (0 for none). Doors and plain openings only;
    /// it never leaves less than 1.5 m of door below it.
    public var transom: Double {
        guard kind != .window, !isNiche, let transomHeight else { return 0 }
        return min(transomHeight, max(0, height - 1.5))
    }

    /// Adds or removes sidelights, widening or narrowing the opening so the door itself keeps its size.
    public mutating func setSidelights(_ new: Sidelights) {
        func count(_ s: Sidelights?) -> Double { s == .both ? 2 : s == nil || s == Sidelights.none ? 0 : 1 }
        width = max(0.3, width + (count(new) - count(sidelights)) * Self.sidelightWidth)
        sidelights = new == .none ? nil : new
    }

    /// Adds or removes a transom, making the opening taller or shorter so the door itself keeps its height.
    public mutating func setTransom(_ on: Bool) {
        if on, transomHeight == nil {
            transomHeight = Self.standardTransomHeight; height += Self.standardTransomHeight
        } else if !on, let old = transomHeight {
            transomHeight = nil; height = max(0.3, height - old)
        }
    }

    /// True when some part of the opening is glass, so grille bars have something to go across.
    public var hasGlass: Bool {
        resolvedStyle?.isGlazed == true || transom > 0 || sidelightWidths.start > 0 || sidelightWidths.end > 0
    }

    /// True when the hole is not a plain rectangle.
    public var isShaped: Bool {
        resolvedTopShape != .square || resolvedStyle == .round || resolvedStyle == .halfRound
    }

    /// For a bay or bow window: the line its glass follows outside the wall, as points measured along
    /// the wall from the opening's first side (x) and outward from the wall's outside face (y).
    /// A bay has three flat sides; a bow has five that follow a curve. Empty for every other style.
    public var projectionOutline: [Point2] {
        switch resolvedStyle {
        case .bay:
            let depth = min(0.45, width * 0.3)
            return [Point2(0, 0), Point2(width * 0.22, depth), Point2(width * 0.78, depth), Point2(width, 0)]
        case .bow:
            let depth = min(0.4, width * 0.25)
            return (0...5).map { i in Point2(width * Double(i) / 5, depth * sin(.pi * Double(i) / 5)) }
        default:
            return []
        }
    }

    /// How far the top of the hole rises above the point where its sides stop being straight.
    private var archRise: Double {
        switch resolvedTopShape {
        case .square: 0
        case .arched: min(width * 0.25, height * 0.5)
        case .round: min(width / 2, height * 0.6)        // a true half circle, unless the opening is too short for one
        }
    }

    /// The bottom and top of the hole, as heights above the floor, at a spot across its width.
    /// `fraction` runs from 0 at one side of the opening to 1 at the other. For a rectangle the answer
    /// is the same everywhere; for an arch or a round window it changes across the width.
    public func holeEdges(at fraction: Double) -> (bottom: Double, top: Double) {
        let fromCentre = 2 * fraction - 1                              // -1 at one side, 0 in the middle, 1 at the other
        let curve = (1 - fromCentre * fromCentre).squareRoot()         // a half circle: 0 at the sides, 1 in the middle
        switch resolvedStyle {
        case .round:
            let middle = sill + height / 2
            return (middle - height / 2 * curve, middle + height / 2 * curve)
        case .halfRound:
            return (sill, sill + height * curve)
        default:
            let rise = archRise
            return (sill, sill + height - rise + rise * curve)
        }
    }
}

public enum FurnitureMaterial: String, Codable, Sendable, CaseIterable {
    case fabric, wood, metal, plastic, stone, glass
    public var label: String { rawValue.capitalized }
}

/// A piece of furniture or an appliance. `kind` names an entry in the furniture catalog
/// (see Catalog.swift), which describes its shape.
public struct Furniture: Codable, Equatable, Identifiable, Sendable {
    /// Shared by pieces that should be selected together. Older projects have independent pieces.
    public var groupID: UUID?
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
    /// True when the scanner was not sure this object was really there. Used by Clean Up Furniture.
    /// (Nil for hand-placed pieces and in files saved before this existed.)
    public var scanUncertain: Bool?
    /// UUID of a project furniture model, with the catalog kind as its plan symbol and fallback.
    public var assetRef: String?
    /// Optional so older houses keep independent width, depth and height editing.
    public var lockProportions: Bool?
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

/// The five families of device, used to group the device gallery and to colour markers on the plan.
public enum DeviceGroup: String, Sendable, CaseIterable {
    case lighting = "Lights and Power"
    case sensors = "Sensors"
    case climate = "Climate and Comfort"
    case security = "Security"
    case media = "Media and Cleaning"

    /// The colour of this family's markers on the 2D plan.
    public var color: RGBA {
        switch self {
        case .lighting: RGBA(hex: 0xFFC208); case .sensors: RGBA(hex: 0x7BD389); case .climate: RGBA(hex: 0x7CC4F5)
        case .security: RGBA(hex: 0xF29C8F); case .media: RGBA(hex: 0xC6A5F0)
        }
    }
}

/// How a device appears on the exported dashboard, and what tapping it does.
public enum DashboardControl: Equatable, Sendable {
    /// An icon; one tap switches it on or off.
    case toggle
    /// An icon; a tap opens Home Assistant's own pop-up for the device.
    case details
    /// An icon for something you would not want to trigger by accident (a lock, a garage door). A tap opens
    /// the pop-up, unless the project's "one tap" setting is on (see `HASettings.locksToggleOnTap`).
    case guarded
    /// A small text label showing a reading, e.g. "21.5 °C". `attribute` names a value inside the entity to show
    /// instead of its main state (a thermostat's main state is "heat"; its temperature is an attribute).
    case reading(attribute: String?, suffix: String?)
}

public enum DeviceKind: String, Codable, Sendable, CaseIterable {
    case ceilingLight, lamp, light, plug, wallSwitch
    case motionSensor, contactSensor, temperatureSensor, humiditySensor, leakSensor, smokeDetector
    case thermostat, fan, blind
    case camera, lock, garageDoor, doorbell
    case tv, speaker, vacuum

    public var label: String {
        switch self {
        case .ceilingLight: "Ceiling Light"; case .lamp: "Lamp"; case .light: "Light"
        case .plug: "Smart Plug"; case .wallSwitch: "Switch"
        case .motionSensor: "Motion Sensor"; case .contactSensor: "Door/Window Sensor"
        case .temperatureSensor: "Temperature Sensor"; case .humiditySensor: "Humidity Sensor"
        case .leakSensor: "Leak Sensor"; case .smokeDetector: "Smoke Detector"
        case .thermostat: "Thermostat"; case .fan: "Fan"; case .blind: "Blind / Shade"
        case .camera: "Camera"; case .lock: "Lock"; case .garageDoor: "Garage Door"; case .doorbell: "Doorbell"
        case .tv: "TV"; case .speaker: "Speaker"; case .vacuum: "Robot Vacuum"
        }
    }

    public var group: DeviceGroup {
        switch self {
        case .ceilingLight, .lamp, .light, .plug, .wallSwitch: .lighting
        case .motionSensor, .contactSensor, .temperatureSensor, .humiditySensor, .leakSensor, .smokeDetector: .sensors
        case .thermostat, .fan, .blind: .climate
        case .camera, .lock, .garageDoor, .doorbell: .security
        case .tv, .speaker, .vacuum: .media
        }
    }

    /// The Home Assistant entity types this kind can be linked to. The type (Home Assistant calls it the
    /// "domain") is the part of an entity ID before the dot: `binary_sensor` in `binary_sensor.hall_motion`.
    public var allowedDomains: [String] {
        switch self {
        case .ceilingLight, .lamp, .light, .plug, .wallSwitch: ["light", "switch"]
        case .motionSensor, .contactSensor, .leakSensor, .smokeDetector: ["binary_sensor"]
        case .temperatureSensor, .humiditySensor: ["sensor"]
        case .thermostat: ["climate"]
        case .fan: ["fan", "switch"]
        case .blind, .garageDoor: ["cover"]
        case .camera: ["camera"]
        case .lock: ["lock"]
        case .doorbell: ["binary_sensor", "event"]
        case .tv, .speaker: ["media_player"]
        case .vacuum: ["vacuum"]
        }
    }

    /// The allowed entity types written out for messages: "light.* or switch.*".
    public var entityHint: String { allowedDomains.map { "\($0).*" }.joined(separator: " or ") }

    /// Every entity type any device kind or zone can use (what the entity pickers list).
    public static let allDomains: Set<String> = Set(allCases.flatMap(\.allowedDomains)).union(Zone.allowedDomains)

    /// How this kind appears on the exported dashboard.
    public var dashboardControl: DashboardControl {
        switch self {
        case .ceilingLight, .lamp, .light, .plug, .wallSwitch, .fan, .blind: .toggle
        case .lock, .garageDoor: .guarded
        case .temperatureSensor, .humiditySensor: .reading(attribute: nil, suffix: nil)
        case .thermostat: .reading(attribute: "current_temperature", suffix: "°")
        case .motionSensor, .contactSensor, .leakSensor, .smokeDetector, .camera, .doorbell, .tv, .speaker, .vacuum: .details
        }
    }

    /// The Material Design icon name Home Assistant shows for this device.
    public var mdiIcon: String {
        switch self {
        case .ceilingLight: "mdi:ceiling-light"; case .lamp: "mdi:floor-lamp"; case .light: "mdi:lightbulb"
        case .plug: "mdi:power-socket-us"; case .wallSwitch: "mdi:light-switch"
        case .motionSensor: "mdi:motion-sensor"; case .contactSensor: "mdi:door"
        case .temperatureSensor: "mdi:thermometer"; case .humiditySensor: "mdi:water-percent"
        case .leakSensor: "mdi:water-alert"; case .smokeDetector: "mdi:smoke-detector"
        case .thermostat: "mdi:thermostat"; case .fan: "mdi:fan"; case .blind: "mdi:blinds"
        case .camera: "mdi:cctv"; case .lock: "mdi:lock"; case .garageDoor: "mdi:garage"; case .doorbell: "mdi:doorbell"
        case .tv: "mdi:television"; case .speaker: "mdi:speaker"; case .vacuum: "mdi:robot-vacuum"
        }
    }

    /// True for kinds whose Home Assistant icon changes with their state (a padlock that opens, a door that
    /// opens). The export leaves the icon choice to Home Assistant for these instead of fixing `mdiIcon`.
    public var usesHomeAssistantIcon: Bool {
        switch self { case .lock, .garageDoor, .blind, .contactSensor: true; default: false }
    }

    /// The SF Symbol (Apple's icon set) the Mac editor shows for this device.
    public var sfSymbol: String {
        switch self {
        case .ceilingLight: "light.recessed"; case .lamp: "lamp.floor"; case .light: "lightbulb"
        case .plug: "powerplug"; case .wallSwitch: "lightswitch.on"
        case .motionSensor: "figure.walk.motion"; case .contactSensor: "door.left.hand.open"
        case .temperatureSensor: "thermometer.medium"; case .humiditySensor: "humidity"
        case .leakSensor: "drop.triangle"; case .smokeDetector: "smoke"
        case .thermostat: "dial.medium"; case .fan: "fan"; case .blind: "blinds.horizontal.closed"
        case .camera: "web.camera"; case .lock: "lock"; case .garageDoor: "door.garage.closed"; case .doorbell: "bell"
        case .tv: "tv"; case .speaker: "hifispeaker"; case .vacuum: "robotic.vacuum"
        }
    }

    /// One or two letters drawn on the device's marker on the 2D plan.
    public var planLetter: String {
        switch self {
        case .ceilingLight: "C"; case .lamp, .light: "L"; case .plug: "P"; case .wallSwitch: "S"
        case .motionSensor: "Mo"; case .contactSensor: "Dw"; case .temperatureSensor: "T°"; case .humiditySensor: "H%"
        case .leakSensor: "Lk"; case .smokeDetector: "Sm"
        case .thermostat: "Th"; case .fan: "Fn"; case .blind: "Bl"
        case .camera: "Ca"; case .lock: "Lo"; case .garageDoor: "Ga"; case .doorbell: "Db"
        case .tv: "TV"; case .speaker: "Sp"; case .vacuum: "Vc"
        }
    }

    public var defaultHeight: Double {
        switch self {
        case .ceilingLight: 2.4; case .lamp: 1.4; case .light: 1.8; case .plug: 0.4; case .wallSwitch: 1.2
        case .motionSensor: 2.1; case .contactSensor: 1.0; case .temperatureSensor, .humiditySensor, .thermostat: 1.5
        case .leakSensor: 0.05; case .smokeDetector, .fan: 2.4; case .blind: 1.8
        case .camera: 2.2; case .lock, .garageDoor: 1.0; case .doorbell: 1.2
        case .tv: 1.2; case .speaker: 1.0; case .vacuum: 0.1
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
    /// The device marked on the phone that this one came from, if any. It is how a scan that is sent
    /// again finds the device it already delivered instead of adding a second copy.
    public var scanDeviceID: UUID?
    public init(name: String, entityID: String, kind: DeviceKind, roomID: UUID?, position: Point2) {
        self.name = name; self.entityID = entityID; self.kind = kind
        self.roomID = roomID; self.position = position; self.height = kind.defaultHeight
    }
    /// The part before the dot in an entity ID ("light" in "light.kitchen").
    public var domain: String { entityID.split(separator: ".").first.map(String.init) ?? "" }
    /// True when the entity ID has the right shape and is a type this kind of device can be linked to.
    public var hasValidEntityID: Bool { entityIDIsValid(entityID, domains: kind.allowedDomains) }
}

/// True when `entityID` looks like `domain.name`, with one of the given domains and a name made of
/// lowercase letters, numbers and underscores.
func entityIDIsValid(_ entityID: String, domains: [String]) -> Bool {
    let parts = entityID.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 2, domains.contains(String(parts[0])), !parts[1].isEmpty else { return false }
    return parts[1].allSatisfy { $0.isLowercase || $0.isNumber || $0 == "_" }
}

/// An area drawn on a room's floor and linked to a Home Assistant entity. On the exported dashboard the
/// area lights up while that entity is on: the pool of light under a lamp, or where a motion sensor looks.
public struct Zone: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    /// The corners of the area, in the room's local coordinates.
    public var points: [Point2]
    public var entityID = ""
    /// The colour of the glow.
    public var color = RGBA(hex: 0xFFC53D)
    public init(name: String, points: [Point2]) { self.name = name; self.points = points }

    /// Entity types whose state is simply "on" or "off", which is what a zone follows.
    public static let allowedDomains = ["light", "switch", "binary_sensor", "fan", "input_boolean"]
    public static var entityHint: String { allowedDomains.map { "\($0).*" }.joined(separator: ", ") }
    public var hasValidEntityID: Bool { entityIDIsValid(entityID, domains: Self.allowedDomains) }
}

/// Non-secret Home Assistant settings. The access token is NOT stored here; the Mac app keeps it in the Keychain.
public struct HASettings: Codable, Equatable, Sendable {
    /// The URL path of the dashboard the export is installed into, e.g. "mapper-home".
    public var dashboardPath = "mapper-home"
    /// Folder name under Home Assistant's `www/` folder where images are copied.
    public var assetFolder = "mapper"
    /// When true, one tap on a lock or garage door on the dashboard operates it straight away. When false
    /// or missing (the default), a tap opens Home Assistant's pop-up first, so a stray touch can't unlock a door.
    public var locksToggleOnTap: Bool?
    public init() {}
}

// MARK: - Saved dashboard views

/// What a view shows: a whole floor or a single room.
public enum ViewScope: Codable, Equatable, Hashable, Sendable {
    /// The whole of the FIRST floor. (The name dates from when a house had one floor; it is kept so
    /// older house files still open.)
    case wholeHouse
    case room(UUID)
    /// The whole of one of the other floors, by the floor's id.
    case floor(UUID)

    /// True for a single-room view, false for a whole-floor view.
    public var isRoom: Bool { if case .room = self { true } else { false } }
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
    public var illuminateRooms: Bool?
    /// Size of the tappable device icons on the dashboard, in CSS pixels.
    public var iconSize: Double = 30
    /// Manual nudges for device controls, keyed by device ID, as a fraction of the image size.
    /// Stored as an OFFSET from the calculated position so they survive re-exporting.
    public var controlStyles: [UUID: DashboardStyle]?
    public var controlOffsets: [UUID: Point2] = [:]

    public init(name: String, scope: ViewScope, mode: ViewMode) {
        self.name = name; self.scope = scope; self.mode = mode
    }
}
