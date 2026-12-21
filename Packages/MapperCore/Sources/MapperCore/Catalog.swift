// Catalog.swift
// The built-in furniture library. Each entry describes a piece of furniture as a handful of
// simple parts (boxes and cylinders). The 2D plan and the 3D view both draw from the same
// parts, so a sofa looks like a sofa in both. Imported models use the box footprint on plans
// and a project mesh in 3D (see `Furniture.assetRef`).

import Foundation

/// Which colour a part gets. `primary` is the colour the user picks for the furniture.
public enum PartRole: String, Sendable {
    case primary        // the user's chosen colour
    case secondary      // a slightly darker shade of it (cushions, drawers)
    case dark           // legs, screens, burners
    case light          // mattresses, porcelain, lamp shades
    case metal          // appliance fronts, handles
    case glow           // the lit part of a lamp
    case water          // pools, hot tubs
    case foliage        // leaves and grass
    case timber         // tree trunks, fence posts: brown whatever colour the piece is
    case glass          // see-through panes (glass cabinet doors)
}

/// One building block of a piece of furniture, in "unit" coordinates:
/// x and z run from -0.5 to 0.5 across the width and depth, y runs from 0 (floor) to 1 (top).
/// The part is stretched to the furniture's real size when drawn.
public struct FurniturePart: Sendable {
    public enum Shape: Sendable { case box, cylinder }
    public var shape: Shape
    public var center: (x: Double, y: Double, z: Double)
    public var size: (x: Double, y: Double, z: Double)
    public var role: PartRole
    /// How far the part is turned about its own upright axis, in radians (0 = square to the piece).
    /// Used for the treads of a spiral staircase, which fan out round the centre post.
    public var turn: Double = 0
    init(_ shape: Shape = .box, at c: (Double, Double, Double), size s: (Double, Double, Double), _ role: PartRole = .primary, turn: Double = 0) {
        self.shape = shape; self.center = (c.0, c.1, c.2); self.size = (s.0, s.1, s.2); self.role = role; self.turn = turn
    }
}

/// One adjustable shape setting of a piece of furniture, shown in the inspector's "Shape" section.
/// Every setting is stored as a number: a length in metres, a whole-number count, or the position of
/// the chosen entry in a list of choices (0 = first).
public struct FurnitureOption: Identifiable, Sendable {
    public enum Kind: Sendable {
        case length(min: Double, max: Double)
        case count(min: Int, max: Int)
        case choice([String])
    }
    public var id: String           // the key used in `Furniture.options`
    public var label: String
    public var kind: Kind
    public var defaultValue: Double

    /// The nearest allowed value (counts and choices are also rounded to whole numbers).
    public func clamped(_ value: Double) -> Double {
        switch kind {
        case .length(let lo, let hi): return min(hi, max(lo, value))
        case .count(let lo, let hi): return min(Double(hi), max(Double(lo), value.rounded()))
        case .choice(let names): return min(Double(names.count - 1), max(0, value.rounded()))
        }
    }
}

public struct CatalogItem: Identifiable, Sendable {
    public var id: String           // the value stored in `Furniture.kind`
    public var name: String
    public var category: String     // used to group the "Add Furniture" menu
    public var size: Size3
    public var color: RGBA
    public var material: FurnitureMaterial
    /// The fixed parts of a simple piece. Adjustable pieces leave this empty and use `build` instead.
    public var parts: [FurniturePart] = []
    /// The shape settings this piece offers (empty for simple pieces).
    public var options: [FurnitureOption] = []
    /// For adjustable pieces: works out the parts from the piece's real size and its settings.
    /// (`@Sendable` promises Swift the function is safe to call from any thread.)
    public var build: (@Sendable (Size3, [String: Double]) -> [FurniturePart])? = nil
    /// How high off the floor a new one is placed (upper cabinets, skylights and beams start up the wall).
    public var elevation: Double = 0
    /// True for things above head height. On the 2D plan they are drawn as a dashed outline, the way
    /// builders' drawings show them, so they don't hide what is underneath.
    public var isOverhead = false
    /// For stairs: the line a person walks going UP, from the bottom step to the top, as points in the
    /// piece's own metres (x across its width, y front to back, both measured from its centre).
    /// The plan draws an arrow along it. Nil for everything that is not a staircase.
    public var climb: (@Sendable (Size3, [String: Double]) -> [Point2])? = nil
    /// For pieces that are a detailed shape of triangles, not boxes and cylinders (see KenneyLibrary.swift):
    /// the triangles grouped by colour. Empty for everything else.
    public var mesh: [MeshGroup] = []
    /// The same shape as seen from straight above, for the 2D plan.
    public var meshTop: [MeshTopFace] = []

    public var isStairs: Bool { climb != nil }
    /// The climb line for a particular staircase (empty for anything else).
    public func climbPath(for furniture: Furniture) -> [Point2] {
        climb?(furniture.size, optionValues(for: furniture)) ?? []
    }

    /// The current value of every setting for a piece: its own value where it has one, else the default.
    public func optionValues(for furniture: Furniture) -> [String: Double] {
        var values: [String: Double] = [:]
        for option in options {
            let value = option.clamped(furniture.options?[option.id] ?? option.defaultValue)
            switch option.id {
            case "mainDepth", "seatDepth": values[option.id] = min(value, furniture.size.depth)
            case "returnDepth", "chaiseWidth": values[option.id] = min(value, furniture.size.width)
            default: values[option.id] = value
            }
        }
        return values
    }

    /// The parts to draw for a particular piece of furniture, taking its size and shape settings into account.
    public func parts(for furniture: Furniture) -> [FurniturePart] {
        guard let build else { return parts }
        return build(furniture.size, optionValues(for: furniture))
    }
}

public enum FurnitureCatalog {
    /// Looks up a catalog entry by its id; unknown ids fall back to a plain box.
    public static func item(_ kind: String) -> CatalogItem {
        byID[kind] ?? byID["box"]!
    }

    /// Creates a new piece of furniture of the given kind at a position, using the catalog's default size and colour.
    public static func make(_ kind: String, at position: Point2, name: String? = nil) -> Furniture {
        let item = item(kind)
        var furniture = Furniture(name: name ?? item.name, kind: item.id, position: position,
                                  size: item.size, color: item.color, material: item.material)
        furniture.elevation = item.elevation
        return furniture
    }

    public static var categories: [String] {
        var seen: [String] = []
        for i in all where !seen.contains(i.category) { seen.append(i.category) }
        return seen
    }

    private static let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    // Shorthand so the list below stays readable.
    static func box(_ c: (Double, Double, Double), _ s: (Double, Double, Double), _ r: PartRole = .primary, turn: Double = 0) -> FurniturePart {
        FurniturePart(.box, at: c, size: s, r, turn: turn)
    }
    static func cyl(_ c: (Double, Double, Double), _ s: (Double, Double, Double), _ r: PartRole = .primary) -> FurniturePart {
        FurniturePart(.cylinder, at: c, size: s, r)
    }
    /// Four legs under a table-like object. `top` is how high the legs reach (0–1).
    static func legs(top: Double, inset: Double = 0.42, thick: Double = 0.07) -> [FurniturePart] {
        [(-1.0, -1.0), (1, -1), (-1, 1), (1, 1)].map { sx, sz in
            box((sx * inset, top / 2, sz * inset), (thick, top, thick), .dark)
        }
    }

    // MARK: Adjustable pieces
    //
    // Each function below builds a piece from its real size (metres) and its settings. Parts are still
    // returned in "unit" coordinates (see FurniturePart), so `share` converts a real measurement
    // into a fraction of the piece's width or depth.

    /// A real length as a fraction of the whole piece, e.g. a 0.6 m return on a 1.8 m wide desk → 0.333.
    static func share(_ metres: Double, of total: Double) -> Double {
        min(1, max(0, metres / max(total, 0.01)))
    }

    private static let sideOption = FurnitureOption(id: "side", label: "Return on", kind: .choice(["Left", "Right"]), defaultValue: 1)

    /// L-shaped desk: a main run along the back, plus a return coming forward on one side.
    @Sendable private static func lDesk(_ size: Size3, _ o: [String: Double]) -> [FurniturePart] {
        let main = share(o["mainDepth"] ?? 0.7, of: size.depth)          // depth of the main run
        let ret = share(o["returnDepth"] ?? 0.6, of: size.width)         // width of the return
        let side: Double = (o["side"] ?? 1) < 0.5 ? -1 : 1               // -1 = left, +1 = right
        let panelX = share(0.03, of: size.width), panelZ = share(0.03, of: size.depth)
        let mainZ = -0.5 + main / 2                                      // centre of the main run, front-to-back
        var parts = [
            box((0, 0.97, mainZ), (1, 0.06, main)),                                              // main top
            box((-side * (0.5 - panelX / 2), 0.47, mainZ), (panelX, 0.94, main * 0.94), .secondary),   // far end panel
            box((side * (0.5 - panelX / 2), 0.47, mainZ), (panelX, 0.94, main * 0.94), .secondary),    // corner panel
        ]
        if main < 0.999 {
            let retZ = -0.5 + main + (1 - main) / 2
            parts += [
                box((side * (0.5 - ret / 2), 0.97, retZ), (ret, 0.06, 1 - main)),                          // return top
                box((side * (0.5 - ret / 2), 0.47, 0.5 - panelZ / 2), (ret * 0.94, 0.94, panelZ), .secondary), // return end panel
            ]
        }
        return parts
    }

    /// Sectional sofa: a sofa along the back with a chaise coming forward on one side.
    @Sendable private static func sectional(_ size: Size3, _ o: [String: Double]) -> [FurniturePart] {
        let seat = share(o["seatDepth"] ?? 0.95, of: size.depth)         // depth of the main sofa run
        let chaise = share(o["chaiseWidth"] ?? 0.95, of: size.width)
        let side: Double = (o["side"] ?? 1) < 0.5 ? -1 : 1
        let back = share(0.22, of: size.depth), arm = share(0.2, of: size.width)
        let seatZ = -0.5 + seat / 2, chaiseZ = -0.5 + seat + (1 - seat) / 2
        var parts = [
            box((0, 0.22, seatZ), (1, 0.34, seat)),                                              // base
            box((0, 0.62, -0.5 + back / 2), (1, 0.76, back)),                                    // back rest
            box((-side * (0.5 - arm / 2), 0.42, seatZ), (arm, 0.5, seat)),                       // arm, on the side away from the chaise
            box((side * arm / 2, 0.46, -0.5 + back + (seat - back) / 2), ((1 - arm) * 0.96, 0.14, (seat - back) * 0.94), .secondary),
        ]
        if seat < 0.999 {
            parts += [
                box((side * (0.5 - chaise / 2), 0.22, chaiseZ), (chaise, 0.34, 1 - seat)),
                box((side * (0.5 - chaise / 2), 0.46, chaiseZ), (chaise * 0.92, 0.14, (1 - seat) * 0.96), .secondary),
            ]
        }
        return parts
    }

    /// Straight sofa with a chosen number of seat cushions.
    @Sendable private static func sofa(_ size: Size3, _ o: [String: Double]) -> [FurniturePart] {
        let seats = Int(o["seats"] ?? 2)
        let each = 0.8 / Double(seats)
        return [
            box((0, 0.22, 0.05), (1, 0.34, 0.9)),                      // base
            box((0, 0.62, -0.38), (1, 0.76, 0.24)),                    // back
            box((-0.45, 0.42, 0.05), (0.1, 0.5, 0.9)),                 // arms
            box((0.45, 0.42, 0.05), (0.1, 0.5, 0.9)),
        ] + (0..<seats).map { i in
            box((-0.4 + each * (Double(i) + 0.5), 0.46, 0.1), (each * 0.95, 0.14, 0.66), .secondary)
        }
    }

    /// Bed with a chosen number of pillows.
    @Sendable private static func bed(_ size: Size3, _ o: [String: Double]) -> [FurniturePart] {
        let pillows = Int(o["pillows"] ?? 2)
        let each = 0.96 / Double(pillows)
        return [
            box((0, 0.15, 0.01), (1, 0.3, 0.98), .dark),               // frame
            box((0, 0.42, 0.02), (0.96, 0.24, 0.94), .light),          // mattress
            box((0, 0.5, 0.17), (0.98, 0.14, 0.64)),                   // duvet (user colour)
            box((0, 0.5, -0.48), (1, 1, 0.04), .secondary),            // headboard
        ] + (0..<pillows).map { i in
            box((-0.48 + each * (Double(i) + 0.5), 0.59, -0.34), (each * 0.75, 0.1, 0.16), .light)
        }
    }
    private static func pillowOption(_ standard: Int) -> [FurnitureOption] {
        [FurnitureOption(id: "pillows", label: "Pillows", kind: .count(min: 1, max: 3), defaultValue: Double(standard))]
    }

    /// Open shelving with a chosen number of shelves (the spaces between boards).
    @Sendable private static func bookshelf(_ size: Size3, _ o: [String: Double]) -> [FurniturePart] {
        let shelves = Int(o["shelves"] ?? 4), n = Double(shelves)
        var parts = [
            box((0, 0.5, -0.46), (1, 1, 0.08)),                        // back
            box((-0.47, 0.5, 0), (0.06, 1, 1)),                        // sides
            box((0.47, 0.5, 0), (0.06, 1, 1)),
        ]
        for i in 0...shelves {                                          // one board more than there are spaces
            let y = min(0.985, max(0.02, Double(i) / n))
            parts.append(box((0, y, 0), (0.9, min(0.04, 0.12 / n), 1)))
        }
        for i in 1..<shelves {                                          // some books; the bottom shelf stays empty
            let bookHeight = 0.62 / n
            let width = [0.6, 0.55, 0.7][i % 3], offset = [-0.1, 0.12, -0.05][i % 3]
            parts.append(box((offset, Double(i) / n + 0.02 + bookHeight / 2, 0.05), (width, bookHeight, 0.6), i % 2 == 0 ? .dark : .secondary))
        }
        return parts
    }

    /// A chest with a grid of drawer fronts (used for dressers and filing cabinets).
    @Sendable private static func drawers(_ size: Size3, _ o: [String: Double]) -> [FurniturePart] {
        let rows = Int(o["rows"] ?? 3), columns = Int(o["columns"] ?? 2)
        let cellWidth = 0.94 / Double(columns), cellHeight = 0.88 / Double(rows)
        var parts = [box((0, 0.5, 0), (1, 1, 1))]
        for row in 0..<rows {
            for column in 0..<columns {
                parts.append(box((-0.47 + cellWidth * (Double(column) + 0.5), 0.06 + cellHeight * (Double(row) + 0.5), 0.49),
                                 (cellWidth * 0.92, cellHeight * 0.86, 0.04), .secondary))
            }
        }
        return parts
    }
    private static func drawerOptions(rows: Int, columns: Int) -> [FurnitureOption] {
        [FurnitureOption(id: "rows", label: "Drawer rows", kind: .count(min: 1, max: 6), defaultValue: Double(rows)),
         FurnitureOption(id: "columns", label: "Drawer columns", kind: .count(min: 1, max: 4), defaultValue: Double(columns))]
    }

    /// The choices of the "Door style" setting, in the order they are stored (0 = first).
    public static let doorStyles = ["Solid doors", "Glass doors", "Doors open", "No doors"]

    /// A cupboard with a row of doors. `countertop` adds a dark worktop (kitchen units) — wardrobes don't have one.
    /// The "doorStyle" setting picks solid doors, glass doors, doors standing open, or no doors at all.
    /// Every style except solid shows the inside, so the body becomes a hollow case with shelves.
    static func cupboard(countertop: Bool) -> @Sendable (Size3, [String: Double]) -> [FurniturePart] {
        { size, o in
            let doors = Int(o["doors"] ?? 2)
            let style = Int(o["doorStyle"] ?? 0)
            let each = 0.96 / Double(doors)
            let bodyTop = countertop ? 0.96 : 1.0
            var parts: [FurniturePart]
            if style == 0 {
                parts = [box((0, bodyTop / 2, 0), (1, bodyTop, 1))]
            } else {
                // Boards 2 cm thick, as a fraction of the piece's real width, depth and height.
                let boardX = share(0.02, of: size.width), boardY = share(0.02, of: size.height), boardZ = share(0.02, of: size.depth)
                parts = [
                    box((0, bodyTop / 2, -0.5 + boardZ / 2), (1, bodyTop, boardZ)),                 // back
                    box((-0.5 + boardX / 2, bodyTop / 2, 0), (boardX, bodyTop, 1)),                 // sides
                    box((0.5 - boardX / 2, bodyTop / 2, 0), (boardX, bodyTop, 1)),
                    box((0, boardY / 2, 0), (1, boardY, 1)),                                        // bottom
                    box((0, bodyTop - boardY / 2, 0), (1, boardY, 1)),                              // top
                ]
                // A shelf about every 40 cm of height.
                let spaces = max(1, Int((size.height / 0.4).rounded()))
                for i in 1..<spaces {
                    parts.append(box((0, bodyTop * Double(i) / Double(spaces), 0), (1 - boardX * 2, boardY, 0.94), .secondary))
                }
            }
            if countertop { parts.append(box((0, 0.98, 0), (1.02, 0.04, 1.02), .dark)) }
            for i in 0..<doors where style != 3 {
                let x = -0.48 + each * (Double(i) + 0.5)
                // Which way this door opens: pairs of doors open from the middle, so the handle sits
                // towards the middle (+1 = handle on the right) and the hinge on the other edge.
                let handleSide: Double = i % 2 == 0 ? 1 : -1
                if style == 2 {
                    // An open door stands straight out from its hinge, so it reaches in front of the piece.
                    let reach = each * 0.92 * size.width / max(size.depth, 0.01)        // the door's width, in depths
                    parts.append(box((x - handleSide * each * 0.46, bodyTop / 2, 0.5 + reach / 2),
                                     (share(0.02, of: size.width), bodyTop * 0.86, reach), .secondary))
                    continue
                }
                parts.append(box((x, bodyTop / 2, 0.49), (each * 0.92, bodyTop * 0.86, 0.04), style == 1 ? .glass : .secondary))
                parts.append(box((x + handleSide * each * 0.36, bodyTop / 2, 0.52), (min(0.03, each * 0.08), bodyTop * 0.18, 0.02), .dark))
            }
            return parts
        }
    }
    static func doorOptions(_ standard: Int) -> [FurnitureOption] {
        [FurnitureOption(id: "doors", label: "Doors", kind: .count(min: 1, max: 8), defaultValue: Double(standard)),
         FurnitureOption(id: "doorStyle", label: "Door style", kind: .choice(doorStyles), defaultValue: 0)]
    }

    private static let fabric = RGBA(hex: 0x8E9AA6)
    private static let wood = RGBA(hex: 0xA9805A)
    private static let whiteGoods = RGBA(hex: 0xE9EAEC)

    /// Every piece in the library: the furniture below, then the stairs, structure pieces, fixtures
    /// and outdoor items from CatalogExtras.swift.
    public static let all: [CatalogItem] = furniture + officeAndMedia + extras + KenneyLibrary.items

    private static let furniture: [CatalogItem] = [
        // ---- Seating ----
        CatalogItem(id: "sofa", name: "Sofa", category: "Seating",
                    size: Size3(width: 2.1, depth: 0.92, height: 0.82), color: fabric, material: .fabric,
                    options: [FurnitureOption(id: "seats", label: "Seat cushions", kind: .count(min: 1, max: 5), defaultValue: 2)],
                    build: sofa),
        CatalogItem(id: "sectional", name: "Sectional Sofa (L-shaped)", category: "Seating",
                    size: Size3(width: 2.7, depth: 1.6, height: 0.82), color: fabric, material: .fabric,
                    options: [
                        FurnitureOption(id: "side", label: "Chaise on", kind: .choice(["Left", "Right"]), defaultValue: 1),
                        FurnitureOption(id: "seatDepth", label: "Sofa depth", kind: .length(min: 0.6, max: 1.4), defaultValue: 0.95),
                        FurnitureOption(id: "chaiseWidth", label: "Chaise width", kind: .length(min: 0.5, max: 2.0), defaultValue: 0.95),
                    ], build: sectional),
        CatalogItem(id: "loveseat", name: "Loveseat", category: "Seating",
                    size: Size3(width: 1.5, depth: 0.9, height: 0.82), color: fabric, material: .fabric, parts: [
                        box((0, 0.22, 0.05), (1, 0.34, 0.9)),
                        box((0, 0.62, -0.38), (1, 0.76, 0.24)),
                        box((-0.44, 0.42, 0.05), (0.12, 0.5, 0.9)),
                        box((0.44, 0.42, 0.05), (0.12, 0.5, 0.9)),
                        box((0, 0.46, 0.1), (0.74, 0.14, 0.66), .secondary),
                    ]),
        CatalogItem(id: "armchair", name: "Armchair", category: "Seating",
                    size: Size3(width: 0.9, depth: 0.88, height: 0.85), color: RGBA(hex: 0xB9A58C), material: .fabric, parts: [
                        box((0, 0.22, 0.05), (1, 0.34, 0.9)),
                        box((0, 0.62, -0.38), (1, 0.76, 0.24)),
                        box((-0.42, 0.42, 0.05), (0.16, 0.5, 0.9)),
                        box((0.42, 0.42, 0.05), (0.16, 0.5, 0.9)),
                        box((0, 0.46, 0.1), (0.64, 0.14, 0.66), .secondary),
                    ]),
        CatalogItem(id: "diningChair", name: "Dining Chair", category: "Seating",
                    size: Size3(width: 0.46, depth: 0.5, height: 0.9), color: wood, material: .wood,
                    parts: legs(top: 0.47, inset: 0.4, thick: 0.1) + [
                        box((0, 0.5, 0), (1, 0.06, 1)),
                        box((0, 0.76, -0.45), (1, 0.48, 0.1)),
                    ]),
        CatalogItem(id: "stool", name: "Stool", category: "Seating",
                    size: Size3(width: 0.4, depth: 0.4, height: 0.65), color: wood, material: .wood, parts: [
                        cyl((0, 0.95, 0), (1, 0.1, 1)),
                        cyl((0, 0.45, 0), (0.18, 0.9, 0.18), .dark),
                        cyl((0, 0.02, 0), (0.8, 0.04, 0.8), .dark),
                    ]),
        CatalogItem(id: "bench", name: "Bench", category: "Seating",
                    size: Size3(width: 1.2, depth: 0.4, height: 0.46), color: wood, material: .wood,
                    parts: legs(top: 0.88, inset: 0.44, thick: 0.06) + [box((0, 0.94, 0), (1, 0.12, 1))]),
        CatalogItem(id: "ottoman", name: "Ottoman", category: "Seating",
                    size: Size3(width: 0.7, depth: 0.6, height: 0.42), color: fabric, material: .fabric, parts: [
                        box((0, 0.45, 0), (1, 0.8, 1)),
                        box((0, 0.92, 0), (0.94, 0.16, 0.94), .secondary),
                    ]),
        CatalogItem(id: "officeChair", name: "Office Chair", category: "Seating",
                    size: Size3(width: 0.62, depth: 0.62, height: 1.0), color: RGBA(hex: 0x3F4650), material: .fabric, parts: [
                        cyl((0, 0.03, 0), (0.95, 0.06, 0.95), .dark),
                        cyl((0, 0.24, 0), (0.12, 0.4, 0.12), .dark),
                        box((0, 0.47, 0.02), (0.8, 0.1, 0.8)),
                        box((0, 0.76, -0.36), (0.74, 0.48, 0.1)),
                    ]),
        // ---- Tables ----
        CatalogItem(id: "diningTable", name: "Dining Table", category: "Tables",
                    size: Size3(width: 1.8, depth: 0.95, height: 0.75), color: wood, material: .wood,
                    parts: legs(top: 0.93) + [box((0, 0.965, 0), (1, 0.07, 1))]),
        CatalogItem(id: "roundTable", name: "Round Table", category: "Tables",
                    size: Size3(width: 1.1, depth: 1.1, height: 0.75), color: wood, material: .wood, parts: [
                        cyl((0, 0.965, 0), (1, 0.07, 1)),
                        cyl((0, 0.47, 0), (0.14, 0.93, 0.14), .dark),
                        cyl((0, 0.02, 0), (0.55, 0.04, 0.55), .dark),
                    ]),
        CatalogItem(id: "coffeeTable", name: "Coffee Table", category: "Tables",
                    size: Size3(width: 1.1, depth: 0.6, height: 0.42), color: wood, material: .wood,
                    parts: legs(top: 0.86) + [box((0, 0.93, 0), (1, 0.14, 1))]),
        CatalogItem(id: "sideTable", name: "Side Table", category: "Tables",
                    size: Size3(width: 0.5, depth: 0.5, height: 0.55), color: wood, material: .wood,
                    parts: legs(top: 0.9, inset: 0.4, thick: 0.1) + [box((0, 0.95, 0), (1, 0.1, 1))]),
        CatalogItem(id: "desk", name: "Desk", category: "Tables",
                    size: Size3(width: 1.4, depth: 0.7, height: 0.75), color: RGBA(hex: 0xC9B79A), material: .wood, parts: [
                        box((0, 0.97, 0), (1, 0.06, 1)),
                        box((-0.47, 0.47, 0), (0.05, 0.94, 0.94), .secondary),
                        box((0.33, 0.47, 0), (0.32, 0.94, 0.94), .secondary),
                    ]),
        CatalogItem(id: "lDesk", name: "L-Shaped Desk", category: "Tables",
                    size: Size3(width: 1.8, depth: 1.5, height: 0.75), color: RGBA(hex: 0xC9B79A), material: .wood,
                    options: [
                        sideOption,
                        FurnitureOption(id: "mainDepth", label: "Main desk depth", kind: .length(min: 0.4, max: 1.2), defaultValue: 0.7),
                        FurnitureOption(id: "returnDepth", label: "Return depth", kind: .length(min: 0.3, max: 1.2), defaultValue: 0.6),
                    ], build: lDesk),
        CatalogItem(id: "standingDesk", name: "Standing Desk", category: "Tables",
                    size: Size3(width: 1.5, depth: 0.75, height: 1.1), color: RGBA(hex: 0xC9B79A), material: .wood, parts: [
                        box((0, 0.985, 0), (1, 0.03, 1)),
                        box((-0.38, 0.49, 0), (0.05, 0.94, 0.1), .dark),           // two lifting columns
                        box((0.38, 0.49, 0), (0.05, 0.94, 0.1), .dark),
                        box((-0.38, 0.015, 0), (0.06, 0.03, 0.9), .dark),          // feet
                        box((0.38, 0.015, 0), (0.06, 0.03, 0.9), .dark),
                    ]),
        // ---- Bedroom ----
        CatalogItem(id: "bed", name: "Bed (Queen)", category: "Bedroom",
                    size: Size3(width: 1.6, depth: 2.1, height: 1.0), color: RGBA(hex: 0x7C8FA8), material: .fabric,
                    options: pillowOption(2), build: bed),
        CatalogItem(id: "bedTwin", name: "Bed (Twin)", category: "Bedroom",
                    size: Size3(width: 1.0, depth: 2.0, height: 0.95), color: RGBA(hex: 0x7C8FA8), material: .fabric,
                    options: pillowOption(1), build: bed),
        CatalogItem(id: "bedKing", name: "Bed (King)", category: "Bedroom",
                    size: Size3(width: 1.95, depth: 2.1, height: 1.0), color: RGBA(hex: 0x7C8FA8), material: .fabric,
                    options: pillowOption(2), build: bed),
        CatalogItem(id: "bunkBed", name: "Bunk Bed", category: "Bedroom",
                    size: Size3(width: 1.05, depth: 2.0, height: 1.65), color: wood, material: .wood,
                    parts: [(-1.0, -1.0), (1, -1), (-1, 1), (1, 1)].map { sx, sz in box((sx * 0.47, 0.5, sz * 0.48), (0.06, 1, 0.04)) } + [
                        box((0, 0.2, 0), (0.9, 0.1, 0.94), .light),                // lower mattress
                        box((0, 0.24, 0.15), (0.9, 0.04, 0.6), .secondary),        // lower blanket
                        box((0, 0.74, 0), (0.9, 0.1, 0.94), .light),               // upper mattress
                        box((0, 0.78, 0.15), (0.9, 0.04, 0.6), .secondary),        // upper blanket
                        box((0.47, 0.86, 0), (0.04, 0.1, 0.9)),                    // guard rail
                    ]),
        CatalogItem(id: "nightstand", name: "Nightstand", category: "Bedroom",
                    size: Size3(width: 0.5, depth: 0.42, height: 0.58), color: wood, material: .wood, parts: [
                        box((0, 0.5, 0), (1, 1, 1)),
                        box((0, 0.7, 0.49), (0.84, 0.32, 0.04), .secondary),
                        box((0, 0.3, 0.49), (0.84, 0.32, 0.04), .secondary),
                    ]),
        CatalogItem(id: "dresser", name: "Dresser", category: "Bedroom",
                    size: Size3(width: 1.4, depth: 0.5, height: 0.85), color: wood, material: .wood,
                    options: drawerOptions(rows: 3, columns: 2), build: drawers),
        CatalogItem(id: "wardrobe", name: "Wardrobe", category: "Bedroom",
                    size: Size3(width: 1.2, depth: 0.6, height: 2.0), color: RGBA(hex: 0xE6E2DA), material: .wood,
                    options: doorOptions(2), build: cupboard(countertop: false)),
        // ---- Storage ----
        CatalogItem(id: "cabinet", name: "Cabinet", category: "Storage",
                    size: Size3(width: 0.9, depth: 0.6, height: 0.9), color: RGBA(hex: 0xE6E2DA), material: .wood,
                    options: doorOptions(2), build: cupboard(countertop: true)),
        CatalogItem(id: "bookshelf", name: "Bookshelf", category: "Storage",
                    size: Size3(width: 0.9, depth: 0.32, height: 1.9), color: wood, material: .wood,
                    options: [FurnitureOption(id: "shelves", label: "Shelves", kind: .count(min: 2, max: 8), defaultValue: 4)],
                    build: bookshelf),
        CatalogItem(id: "filingCabinet", name: "Filing Cabinet", category: "Storage",
                    size: Size3(width: 0.46, depth: 0.62, height: 1.0), color: RGBA(hex: 0xB9BEC4), material: .metal,
                    options: drawerOptions(rows: 3, columns: 1), build: drawers),
        CatalogItem(id: "tvStand", name: "TV Stand", category: "Storage",
                    size: Size3(width: 1.6, depth: 0.42, height: 0.5), color: RGBA(hex: 0x6B5846), material: .wood, parts: [
                        box((0, 0.55, 0), (1, 0.9, 1)),
                        box((0, 0.05, 0), (0.9, 0.1, 0.8), .dark),
                    ]),
        CatalogItem(id: "television", name: "Television", category: "Storage",
                    size: Size3(width: 1.25, depth: 0.08, height: 0.72), color: RGBA(hex: 0x1E2126), material: .plastic, parts: [
                        box((0, 0.5, 0), (1, 1, 0.6), .dark),
                        box((0, 0.5, 0.35), (0.95, 0.92, 0.1), .metal),
                    ]),
        // ---- Kitchen & appliances ----
        CatalogItem(id: "refrigerator", name: "Refrigerator", category: "Appliances",
                    size: Size3(width: 0.91, depth: 0.76, height: 1.78), color: RGBA(hex: 0xC9CDD2), material: .metal, parts: [
                        box((0, 0.5, 0), (1, 1, 1)),
                        box((-0.25, 0.66, 0.49), (0.47, 0.62, 0.04), .metal),
                        box((0.25, 0.66, 0.49), (0.47, 0.62, 0.04), .metal),
                        box((0, 0.17, 0.49), (0.97, 0.3, 0.04), .metal),
                        box((-0.03, 0.66, 0.53), (0.02, 0.4, 0.03), .dark),
                        box((0.03, 0.66, 0.53), (0.02, 0.4, 0.03), .dark),
                    ]),
        CatalogItem(id: "stove", name: "Stove / Oven", category: "Appliances",
                    size: Size3(width: 0.76, depth: 0.66, height: 0.92), color: RGBA(hex: 0xC9CDD2), material: .metal, parts: [
                        box((0, 0.5, 0), (1, 1, 1)),
                        box((0, 0.45, 0.49), (0.8, 0.5, 0.04), .dark),             // oven window
                        cyl((-0.24, 1.0, -0.2), (0.3, 0.02, 0.3), .dark),          // burners
                        cyl((0.24, 1.0, -0.2), (0.3, 0.02, 0.3), .dark),
                        cyl((-0.24, 1.0, 0.22), (0.3, 0.02, 0.3), .dark),
                        cyl((0.24, 1.0, 0.22), (0.3, 0.02, 0.3), .dark),
                    ]),
        CatalogItem(id: "dishwasher", name: "Dishwasher", category: "Appliances",
                    size: Size3(width: 0.6, depth: 0.6, height: 0.86), color: RGBA(hex: 0xC9CDD2), material: .metal, parts: [
                        box((0, 0.5, 0), (1, 1, 1)),
                        box((0, 0.9, 0.5), (0.8, 0.04, 0.04), .dark),
                    ]),
        CatalogItem(id: "washer", name: "Washer / Dryer", category: "Appliances",
                    size: Size3(width: 0.69, depth: 0.72, height: 0.98), color: whiteGoods, material: .metal, parts: [
                        box((0, 0.5, 0), (1, 1, 1)),
                        cyl((0, 0.5, 0.48), (0.6, 0.42, 0.08), .dark),
                    ]),
        CatalogItem(id: "sink", name: "Sink Counter", category: "Appliances",
                    size: Size3(width: 0.9, depth: 0.6, height: 0.9), color: RGBA(hex: 0xE6E2DA), material: .wood, parts: [
                        box((0, 0.48, 0), (1, 0.96, 1)),
                        box((0, 0.98, 0), (1.02, 0.04, 1.02), .dark),
                        box((0, 1.0, 0.05), (0.6, 0.02, 0.6), .metal),             // basin
                        cyl((0, 1.08, -0.35), (0.06, 0.16, 0.08), .metal),         // tap
                    ]),
        CatalogItem(id: "kitchenCounter", name: "Kitchen Counter", category: "Appliances",
                    size: Size3(width: 2.4, depth: 0.62, height: 0.92), color: RGBA(hex: 0xE6E2DA), material: .wood,
                    options: doorOptions(4), build: cupboard(countertop: true)),
        CatalogItem(id: "kitchenIsland", name: "Kitchen Island", category: "Appliances",
                    size: Size3(width: 1.8, depth: 0.95, height: 0.92), color: RGBA(hex: 0xE6E2DA), material: .wood, parts: [
                        box((0, 0.48, -0.08), (0.96, 0.96, 0.8)),                  // cupboards, set back to leave knee room
                        box((0, 0.98, 0), (1, 0.04, 1), .dark),                    // worktop with an overhang at the front
                    ]),
        // ---- Bathroom ----
        CatalogItem(id: "toilet", name: "Toilet", category: "Bathroom",
                    size: Size3(width: 0.45, depth: 0.72, height: 0.78), color: RGBA(hex: 0xF7F7F5), material: .stone, parts: [
                        box((0, 0.7, -0.37), (0.95, 0.6, 0.26), .light),
                        cyl((0, 0.26, 0.12), (0.85, 0.52, 0.7), .light),
                        cyl((0, 0.55, 0.12), (0.92, 0.06, 0.76), .light),
                    ]),
        CatalogItem(id: "bathtub", name: "Bathtub", category: "Bathroom",
                    size: Size3(width: 1.52, depth: 0.76, height: 0.55), color: RGBA(hex: 0xF7F7F5), material: .stone, parts: [
                        box((0, 0.5, 0), (1, 1, 1), .light),
                        box((0, 1.0, 0), (0.88, 0.02, 0.8), .metal),
                    ]),
        CatalogItem(id: "shower", name: "Shower", category: "Bathroom",
                    size: Size3(width: 0.9, depth: 0.9, height: 2.0), color: RGBA(hex: 0xF7F7F5), material: .stone, parts: [
                        box((0, 0.02, 0), (1, 0.04, 1), .light),                   // tray
                        cyl((0, 0.045, 0), (0.1, 0.01, 0.1), .metal),              // drain
                        cyl((-0.4, 0.5, -0.4), (0.04, 1, 0.04), .metal),           // riser pipe in the back corner
                        cyl((-0.3, 0.98, -0.3), (0.26, 0.02, 0.26), .metal),       // shower head
                    ]),
        // ---- Lamps & decor ----
        CatalogItem(id: "floorLamp", name: "Floor Lamp", category: "Lamps & Decor",
                    size: Size3(width: 0.4, depth: 0.4, height: 1.6), color: RGBA(hex: 0xF3E9D2), material: .fabric, parts: [
                        cyl((0, 0.01, 0), (0.75, 0.02, 0.75), .dark),
                        cyl((0, 0.4, 0), (0.07, 0.8, 0.07), .dark),
                        cyl((0, 0.89, 0), (1, 0.22, 1), .glow),
                    ]),
        CatalogItem(id: "tableLamp", name: "Table Lamp", category: "Lamps & Decor",
                    size: Size3(width: 0.3, depth: 0.3, height: 0.5), color: RGBA(hex: 0xF3E9D2), material: .fabric, parts: [
                        cyl((0, 0.03, 0), (0.6, 0.06, 0.6), .dark),
                        cyl((0, 0.3, 0), (0.14, 0.5, 0.14), .dark),
                        cyl((0, 0.78, 0), (1, 0.44, 1), .glow),
                    ]),
        CatalogItem(id: "rug", name: "Rug", category: "Lamps & Decor",
                    size: Size3(width: 2.4, depth: 1.6, height: 0.015), color: RGBA(hex: 0xB8B2A6), material: .fabric, parts: [
                        box((0, 0.5, 0), (1, 1, 1)),
                        box((0, 0.6, 0), (0.88, 1, 0.82), .secondary),
                    ]),
        CatalogItem(id: "roundRug", name: "Round Rug", category: "Lamps & Decor",
                    size: Size3(width: 1.8, depth: 1.8, height: 0.015), color: RGBA(hex: 0xB8B2A6), material: .fabric, parts: [
                        cyl((0, 0.5, 0), (1, 1, 1)),
                        cyl((0, 0.6, 0), (0.84, 1, 0.84), .secondary),
                    ]),
        CatalogItem(id: "plant", name: "Plant", category: "Lamps & Decor",
                    size: Size3(width: 0.5, depth: 0.5, height: 1.1), color: RGBA(hex: 0x5F8F5A), material: .plastic, parts: [
                        cyl((0, 0.14, 0), (0.6, 0.28, 0.6), .light),
                        cyl((0, 0.4, 0), (0.08, 0.3, 0.08), .dark),
                        cyl((0, 0.72, 0), (1, 0.56, 1)),
                    ]),
        CatalogItem(id: "fireplace", name: "Fireplace", category: "Lamps & Decor",
                    size: Size3(width: 1.4, depth: 0.4, height: 1.2), color: RGBA(hex: 0xD9D4CB), material: .stone, parts: [
                        box((0, 0.5, 0), (1, 1, 1)),
                        box((0, 0.3, 0.46), (0.5, 0.5, 0.1), .dark),
                        box((0, 1.0, 0.05), (1.08, 0.06, 1.1), .secondary),
                    ]),
        CatalogItem(id: "stairs", name: "Straight Stairs", category: "Stairs",
                    size: Size3(width: 1.0, depth: 3.0, height: 2.6), color: RGBA(hex: 0xC9B79A), material: .wood,
                    parts: (0..<8).map { i in
                        let t = Double(i)
                        return box((0, (t + 1) / 16, -0.4375 + t / 8), (1, (t + 1) / 8, 0.125))
                    },
                    climb: { size, _ in [Point2(0, -size.depth / 2), Point2(0, size.depth / 2)] }),
        // ---- Fallback ----
        CatalogItem(id: "box", name: "Box (placeholder)", category: "Lamps & Decor",
                    size: Size3(width: 0.8, depth: 0.8, height: 0.8), color: RGBA(hex: 0xBFC3C8), material: .plastic,
                    parts: [box((0, 0.5, 0), (1, 1, 1))]),
    ]
}

extension FurnitureCatalog {
    private static let officeAndMedia: [CatalogItem] = [
        CatalogItem(id: "monitor", name: "Desktop Monitor", category: "Office & Media",
                    size: Size3(width: 0.62, depth: 0.22, height: 0.46), color: RGBA(hex: 0x424750), material: .metal, parts: [
                        box((0, 0.025, 0), (0.44, 0.05, 1)),
                        box((0, 0.28, -0.2), (0.1, 0.46, 0.18), .metal),
                        box((0, 0.61, 0), (1, 0.78, 0.2)),
                        box((0, 0.62, 0.11), (0.96, 0.71, 0.02), .dark),
                    ], elevation: 0.75),
        CatalogItem(id: "laptop", name: "Laptop", category: "Office & Media",
                    size: Size3(width: 0.34, depth: 0.24, height: 0.22), color: RGBA(hex: 0xADB2BA), material: .metal, parts: [
                        box((0, 0.04, 0), (1, 0.08, 1)),
                        box((0, 0.54, -0.48), (1, 0.92, 0.04)),
                        box((0, 0.54, -0.45), (0.94, 0.82, 0.02), .dark),
                        box((0, 0.09, -0.15), (0.9, 0.02, 0.44), .dark),
                        box((0, 0.085, 0.24), (0.36, 0.01, 0.28), .secondary),
                    ], elevation: 0.75),
        CatalogItem(id: "printer", name: "Printer", category: "Office & Media",
                    size: Size3(width: 0.44, depth: 0.38, height: 0.23), color: whiteGoods, material: .plastic, parts: [
                        box((0, 0.42, -0.08), (1, 0.84, 0.84)),
                        box((0, 0.93, -0.08), (0.98, 0.14, 0.8)),
                        box((0, 0.35, 0.35), (0.8, 0.26, 0.02), .dark),
                        box((0, 0.2, 0.42), (0.8, 0.04, 0.16), .secondary),
                    ], elevation: 0.75),
        CatalogItem(id: "pcTower", name: "PC Tower", category: "Office & Media",
                    size: Size3(width: 0.22, depth: 0.46, height: 0.47), color: RGBA(hex: 0x414650), material: .metal, parts: [
                        box((0, 0.5, -0.02), (1, 1, 0.96)),
                        box((0, 0.49, 0.48), (0.88, 0.9, 0.04), .dark),
                        box((-0.32, 0.91, 0.5), (0.08, 0.025, 0.01), .metal),
                    ]),
        CatalogItem(id: "recordPlayer", name: "Turntable", category: "Office & Media",
                    size: Size3(width: 0.44, depth: 0.36, height: 0.12), color: wood, material: .wood, parts: [
                        box((0, 0.32, 0), (1, 0.64, 1)),
                        cyl((-0.09, 0.72, 0), (0.74, 0.16, 0.9), .dark),
                        cyl((-0.09, 0.82, 0), (0.22, 0.04, 0.27), .light),
                        cyl((0.38, 0.8, -0.32), (0.12, 0.32, 0.15), .metal),
                        box((0.38, 0.96, 0), (0.04, 0.08, 0.68), .metal),
                    ], elevation: 0.6),
        CatalogItem(id: "towerSpeaker", name: "Tower Speaker", category: "Office & Media",
                    size: Size3(width: 0.24, depth: 0.32, height: 1.02), color: wood, material: .wood, parts: [
                        box((0, 0.5, -0.02), (1, 1, 0.96)),
                        box((0, 0.53, 0.48), (0.94, 0.92, 0.04), .dark),
                    ]),
        CatalogItem(id: "soundbar", name: "Soundbar", category: "Office & Media",
                    size: Size3(width: 0.95, depth: 0.11, height: 0.08), color: RGBA(hex: 0x444750), material: .metal, parts: [
                        box((0, 0.5, -0.05), (1, 1, 0.9)),
                        box((0, 0.5, 0.45), (0.99, 0.92, 0.1), .dark),
                    ], elevation: 0.6),
        CatalogItem(id: "projectionScreen", name: "Projection Screen", category: "Office & Media",
                    size: Size3(width: 2.3, depth: 0.09, height: 1.36), color: whiteGoods, material: .fabric, parts: [
                        box((0, 0.49, 0), (0.98, 0.94, 0.12)),
                        box((0, 0.975, 0), (1, 0.05, 1), .dark),
                        box((0, 0.012, 0), (0.99, 0.024, 0.35), .dark),
                    ], elevation: 0.8),
    ]
}
