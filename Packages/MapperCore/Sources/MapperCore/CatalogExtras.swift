// CatalogExtras.swift
// More of the built-in library: stairs, structure pieces (columns, railings, beams, skylights),
// kitchen, bathroom and utility fixtures, a few large pieces of furniture, and outdoor items
// (decks, fences, trees, pools). They are described the same way as the furniture in
// Catalog.swift: as a handful of boxes and cylinders in "unit" coordinates (see FurniturePart).

import Foundation

extension FurnitureCatalog {

    private static let stairWood = RGBA(hex: 0xC9B79A)
    private static let cabinetWhite = RGBA(hex: 0xECE9E2)
    private static let deckWood = RGBA(hex: 0xA98562)
    private static let stone = RGBA(hex: 0xBDB9B1)
    private static let leafGreen = RGBA(hex: 0x5F8F5A)

    private static let turnOption = FurnitureOption(id: "turn", label: "Turns to the", kind: .choice(["Left", "Right"]), defaultValue: 1)
    /// -1 for a left turn, +1 for a right turn.
    private static func turnSide(_ o: [String: Double]) -> Double { (o["turn"] ?? 1) < 0.5 ? -1 : 1 }

    // MARK: Stairs
    //
    // Every staircase starts at the back of the piece (z = -0.5) and climbs towards the front.
    // Each step is a solid block from the floor up to its own height, like a child's building-block stair.
    // A flight is about 95 cm wide whatever size the whole staircase is stretched to.

    private static let stepsPerFlight = 7

    /// L-shaped stairs: a flight straight ahead, a square landing, then a second flight off to one side.
    @Sendable private static func stairsL(_ size: Size3, _ o: [String: Double]) -> [FurniturePart] {
        let side = turnSide(o)
        let flightX = share(0.95, of: size.width), flightZ = share(0.95, of: size.depth)
        let total = Double(stepsPerFlight * 2 + 1)                    // every step, plus the landing
        let firstX = -side * (0.5 - flightX / 2)                      // the first flight runs up one side
        let firstRun = 1 - flightZ, secondRun = 1 - flightX
        var parts: [FurniturePart] = []
        for i in 0..<stepsPerFlight {
            let height = Double(i + 1) / total
            parts.append(box((firstX, height / 2, -0.5 + firstRun * (Double(i) + 0.5) / Double(stepsPerFlight)),
                             (flightX, height, firstRun / Double(stepsPerFlight))))
        }
        let landing = Double(stepsPerFlight + 1) / total
        parts.append(box((firstX, landing / 2, 0.5 - flightZ / 2), (flightX, landing, flightZ), .secondary))
        for j in 0..<stepsPerFlight {
            let height = (Double(stepsPerFlight + 1) + Double(j + 1)) / total
            parts.append(box((-side * (0.5 - flightX) + side * secondRun * (Double(j) + 0.5) / Double(stepsPerFlight), height / 2, 0.5 - flightZ / 2),
                             (secondRun / Double(stepsPerFlight), height, flightZ)))
        }
        return parts
    }

    @Sendable private static func climbL(_ size: Size3, _ o: [String: Double]) -> [Point2] {
        let side = turnSide(o)
        let flightX = min(0.95, size.width), flightZ = min(0.95, size.depth)
        let firstX = -side * (size.width / 2 - flightX / 2), landingZ = size.depth / 2 - flightZ / 2
        return [Point2(firstX, -size.depth / 2), Point2(firstX, landingZ), Point2(side * size.width / 2, landingZ)]
    }

    /// U-shaped stairs: up one side, across a landing the full width, and back up the other side.
    @Sendable private static func stairsU(_ size: Size3, _ o: [String: Double]) -> [FurniturePart] {
        let side = turnSide(o)
        let flightX = min(0.5, share(0.95, of: size.width)), flightZ = share(0.95, of: size.depth)
        let total = Double(stepsPerFlight * 2 + 1)
        let run = 1 - flightZ
        var parts: [FurniturePart] = []
        for i in 0..<stepsPerFlight {
            let height = Double(i + 1) / total
            parts.append(box((-side * (0.5 - flightX / 2), height / 2, -0.5 + run * (Double(i) + 0.5) / Double(stepsPerFlight)),
                             (flightX, height, run / Double(stepsPerFlight))))
        }
        let landing = Double(stepsPerFlight + 1) / total
        parts.append(box((0, landing / 2, 0.5 - flightZ / 2), (1, landing, flightZ), .secondary))
        for j in 0..<stepsPerFlight {
            let height = (Double(stepsPerFlight + 1) + Double(j + 1)) / total
            parts.append(box((side * (0.5 - flightX / 2), height / 2, (0.5 - flightZ) - run * (Double(j) + 0.5) / Double(stepsPerFlight)),
                             (flightX, height, run / Double(stepsPerFlight))))
        }
        return parts
    }

    @Sendable private static func climbU(_ size: Size3, _ o: [String: Double]) -> [Point2] {
        let side = turnSide(o)
        let flightX = min(0.95, size.width / 2), flightZ = min(0.95, size.depth)
        let x = size.width / 2 - flightX / 2, landingZ = size.depth / 2 - flightZ / 2
        return [Point2(-side * x, -size.depth / 2), Point2(-side * x, landingZ), Point2(side * x, landingZ), Point2(side * x, -size.depth / 2)]
    }

    private static let spiralTreads = 14
    /// How far round the post the spiral goes from bottom to top: most of a full circle.
    private static let spiralSweep = 2 * Double.pi * 0.9

    /// Spiral stairs: a centre post with treads fanning out round it, each a little higher than the last.
    @Sendable private static func stairsSpiral(_ size: Size3, _ o: [String: Double]) -> [FurniturePart] {
        let side = turnSide(o)
        var parts = [cyl((0, 0.5, 0), (0.12, 1, 0.12), .dark)]
        for i in 0..<spiralTreads {
            // The angle of this tread, starting from the back of the piece and going round.
            let angle = -Double.pi / 2 + side * spiralSweep * Double(i) / Double(spiralTreads - 1)
            let height = Double(i + 1) / Double(spiralTreads + 1)
            parts.append(box((0.28 * cos(angle), height, 0.28 * sin(angle)), (0.44, 0.03, 0.17), .primary, turn: angle))
        }
        return parts
    }

    @Sendable private static func climbSpiral(_ size: Size3, _ o: [String: Double]) -> [Point2] {
        let side = turnSide(o)
        return (0...16).map { i in
            let angle = -Double.pi / 2 + side * spiralSweep * Double(i) / 16
            return Point2(0.3 * size.width * cos(angle), 0.3 * size.depth * sin(angle))
        }
    }

    // MARK: Pieces whose parts depend on their length

    /// A railing: a post at each end, a top and a bottom rail, and thin upright bars about every 11 cm.
    @Sendable private static func railing(_ size: Size3, _ o: [String: Double]) -> [FurniturePart] {
        let post = share(0.06, of: size.width)
        var parts = [
            box((-0.5 + post / 2, 0.5, 0), (post, 1, 1), .secondary), box((0.5 - post / 2, 0.5, 0), (post, 1, 1), .secondary),
            box((0, 0.97, 0), (1, 0.06, 1)), box((0, 0.1, 0), (1, 0.04, 0.6)),
        ]
        let bars = min(60, max(1, Int((size.width / 0.11).rounded()) - 1))
        for i in 1...bars {
            parts.append(box((-0.5 + Double(i) / Double(bars + 1), 0.53, 0), (share(0.02, of: size.width), 0.84, 0.4), .secondary))
        }
        return parts
    }

    /// A fence: boards between posts that stand about every 2 metres.
    @Sendable private static func fence(_ size: Size3, _ o: [String: Double]) -> [FurniturePart] {
        let posts = max(2, Int((size.width / 2.0).rounded(.up)) + 1)
        let post = share(0.1, of: size.width)
        var parts = [box((0, 0.5, 0), (1, 0.84, 0.35))]
        for i in 0..<posts {
            let x = -0.5 + post / 2 + (1 - post) * Double(i) / Double(posts - 1)
            parts.append(box((x, 0.5, 0), (post, 1, 1), .timber))
        }
        return parts
    }

    /// A deck: boards about 14 cm wide running across it, in two slightly different shades.
    @Sendable private static func deck(_ size: Size3, _ o: [String: Double]) -> [FurniturePart] {
        let boards = min(48, max(2, Int((size.depth / 0.14).rounded())))
        return (0..<boards).map { i in
            box((0, 0.5, -0.5 + (Double(i) + 0.5) / Double(boards)), (1, 1, 1 / Double(boards)), i % 2 == 0 ? .primary : .secondary)
        }
    }

    /// A radiator: a row of upright fins.
    @Sendable private static func radiator(_ size: Size3, _ o: [String: Double]) -> [FurniturePart] {
        let fins = min(40, max(3, Int((size.width / 0.07).rounded())))
        return (0..<fins).map { i in
            box((-0.5 + (Double(i) + 0.5) / Double(fins), 0.55, 0), (0.7 / Double(fins), 0.9, 1), .light)
        }
    }

    // MARK: The list

    static let extras: [CatalogItem] = [
        // ---- Stairs ----
        CatalogItem(id: "stairsL", name: "L-Shaped Stairs", category: "Stairs",
                    size: Size3(width: 2.2, depth: 2.6, height: 2.6), color: stairWood, material: .wood,
                    options: [turnOption], build: stairsL, climb: climbL),
        CatalogItem(id: "stairsU", name: "U-Shaped Stairs", category: "Stairs",
                    size: Size3(width: 2.0, depth: 2.8, height: 2.6), color: stairWood, material: .wood,
                    options: [turnOption], build: stairsU, climb: climbU),
        CatalogItem(id: "stairsSpiral", name: "Spiral Stairs", category: "Stairs",
                    size: Size3(width: 1.6, depth: 1.6, height: 2.6), color: stairWood, material: .wood,
                    options: [FurnitureOption(id: "turn", label: "Climbs", kind: .choice(["Anticlockwise", "Clockwise"]), defaultValue: 1)],
                    build: stairsSpiral, climb: climbSpiral),
        CatalogItem(id: "steps", name: "Steps (2 or 3 risers)", category: "Stairs",
                    size: Size3(width: 1.2, depth: 0.9, height: 0.54), color: stone, material: .stone, parts: [
                        box((0, 1.0 / 6, -1.0 / 3), (1, 1.0 / 3, 1.0 / 3)), box((0, 1.0 / 3, 0), (1, 2.0 / 3, 1.0 / 3)), box((0, 0.5, 1.0 / 3), (1, 1, 1.0 / 3)),
                    ], climb: { size, _ in [Point2(0, -size.depth / 2), Point2(0, size.depth / 2)] }),
        CatalogItem(id: "ramp", name: "Ramp", category: "Stairs",
                    size: Size3(width: 1.2, depth: 3.0, height: 0.25), color: stone, material: .stone,
                    parts: (0..<12).map { i in box((0, Double(i + 1) / 24, -0.5 + (Double(i) + 0.5) / 12), (1, Double(i + 1) / 12, 1.0 / 12)) },
                    climb: { size, _ in [Point2(0, -size.depth / 2), Point2(0, size.depth / 2)] }),

        // ---- Structure ----
        CatalogItem(id: "columnRound", name: "Round Column", category: "Structure",
                    size: Size3(width: 0.3, depth: 0.3, height: 2.44), color: RGBA(hex: 0xEDEBE6), material: .stone, parts: [
                        cyl((0, 0.5, 0), (0.86, 1, 0.86)), cyl((0, 0.03, 0), (1, 0.06, 1), .secondary), cyl((0, 0.97, 0), (1, 0.06, 1), .secondary),
                    ]),
        CatalogItem(id: "columnSquare", name: "Square Post", category: "Structure",
                    size: Size3(width: 0.15, depth: 0.15, height: 2.44), color: RGBA(hex: 0xEDEBE6), material: .wood,
                    parts: [box((0, 0.5, 0), (1, 1, 1))]),
        CatalogItem(id: "halfWall", name: "Half Wall", category: "Structure",
                    size: Size3(width: 1.8, depth: 0.12, height: 1.07), color: RGBA(hex: 0xF4F1EA), material: .plastic, parts: [
                        box((0, 0.48, 0), (1, 0.96, 1)), box((0, 0.98, 0), (1.02, 0.04, 1.2), .secondary),
                    ]),
        CatalogItem(id: "railing", name: "Railing", category: "Structure",
                    size: Size3(width: 1.8, depth: 0.07, height: 0.95), color: RGBA(hex: 0x6B5846), material: .wood, build: railing),
        CatalogItem(id: "glassRailing", name: "Glass Railing", category: "Structure",
                    size: Size3(width: 1.8, depth: 0.05, height: 1.0), color: RGBA(hex: 0xBFDDEA), material: .glass, parts: [
                        box((0, 0.5, 0), (1, 0.92, 0.4)), box((0, 0.98, 0), (1, 0.04, 1), .metal),
                        box((-0.47, 0.5, 0), (0.03, 1, 1), .metal), box((0.47, 0.5, 0), (0.03, 1, 1), .metal),
                    ]),
        CatalogItem(id: "beam", name: "Ceiling Beam", category: "Structure",
                    size: Size3(width: 3.6, depth: 0.2, height: 0.24), color: RGBA(hex: 0x8A6A4A), material: .wood,
                    parts: [box((0, 0.5, 0), (1, 1, 1))], elevation: 2.2, isOverhead: true),
        CatalogItem(id: "skylight", name: "Skylight", category: "Structure",
                    size: Size3(width: 1.2, depth: 0.8, height: 0.06), color: RGBA(hex: 0xBFE0F2), material: .glass, parts: [
                        box((0, 0.5, 0), (1, 1, 1), .light), box((0, 0.6, 0), (0.86, 1, 0.8)),
                    ], elevation: 2.4, isOverhead: true),
        CatalogItem(id: "platform", name: "Raised Platform", category: "Structure",
                    size: Size3(width: 2.4, depth: 1.8, height: 0.18), color: RGBA(hex: 0xC8B79E), material: .wood,
                    parts: [box((0, 0.5, 0), (1, 1, 1))]),
        CatalogItem(id: "nicheShelf", name: "Shelf Box (on the wall)", category: "Structure",
                    size: Size3(width: 0.8, depth: 0.12, height: 1.0), color: RGBA(hex: 0xDED9CF), material: .plastic, parts: [
                        box((0, 0.5, -0.4), (1, 1, 0.2), .secondary), box((0, 0.03, 0), (1, 0.06, 1)), box((0, 0.97, 0), (1, 0.06, 1)),
                        box((-0.48, 0.5, 0), (0.04, 1, 1)), box((0.48, 0.5, 0), (0.04, 1, 1)), box((0, 0.5, 0), (0.92, 0.03, 0.9)),
                    ], elevation: 0.9),

        // ---- Kitchen ----
        // The three cabinets share the cupboard builder in Catalog.swift, so each has a door count and a door style.
        CatalogItem(id: "baseCabinet", name: "Base Cabinet", category: "Kitchen",
                    size: Size3(width: 0.9, depth: 0.62, height: 0.91), color: cabinetWhite, material: .wood,
                    options: doorOptions(2), build: cupboard(countertop: true)),
        CatalogItem(id: "upperCabinet", name: "Upper Cabinet", category: "Kitchen",
                    size: Size3(width: 0.9, depth: 0.33, height: 0.76), color: cabinetWhite, material: .wood,
                    options: doorOptions(2), build: cupboard(countertop: false), elevation: 1.37, isOverhead: true),
        CatalogItem(id: "pantry", name: "Pantry Cabinet", category: "Kitchen",
                    size: Size3(width: 0.76, depth: 0.62, height: 2.13), color: cabinetWhite, material: .wood,
                    options: doorOptions(2), build: cupboard(countertop: false)),
        CatalogItem(id: "wallOven", name: "Wall Oven", category: "Kitchen",
                    size: Size3(width: 0.76, depth: 0.62, height: 2.13), color: cabinetWhite, material: .wood, parts: [
                        box((0, 0.5, -0.02), (1, 1, 0.96)),
                        box((0, 0.5, 0.48), (0.88, 0.26, 0.04), .dark), box((0, 0.72, 0.48), (0.88, 0.14, 0.04), .metal),
                    ]),
        CatalogItem(id: "rangeHood", name: "Range Hood", category: "Kitchen",
                    size: Size3(width: 0.76, depth: 0.5, height: 0.45), color: RGBA(hex: 0xC9CCD0), material: .metal, parts: [
                        box((0, 0.12, 0), (1, 0.24, 1), .metal), box((0, 0.62, -0.2), (0.36, 0.76, 0.5), .metal),
                    ], elevation: 1.65, isOverhead: true),
        CatalogItem(id: "microwave", name: "Microwave", category: "Kitchen",
                    size: Size3(width: 0.5, depth: 0.38, height: 0.3), color: RGBA(hex: 0x3A3D42), material: .metal, parts: [
                        box((0, 0.5, 0), (1, 1, 1)), box((-0.12, 0.5, 0.49), (0.66, 0.76, 0.03), .dark),
                    ], elevation: 0.91),
        CatalogItem(id: "barCounter", name: "Breakfast Bar", category: "Kitchen",
                    size: Size3(width: 1.8, depth: 0.45, height: 1.07), color: cabinetWhite, material: .wood, parts: [
                        box((0, 0.47, -0.15), (1, 0.94, 0.5)), box((0, 0.97, 0), (1.02, 0.06, 1), .dark),
                    ]),

        // ---- Bathroom and utility ----
        CatalogItem(id: "vanity", name: "Vanity", category: "Bathroom",
                    size: Size3(width: 0.9, depth: 0.55, height: 0.86), color: cabinetWhite, material: .wood, parts: [
                        box((0, 0.47, -0.02), (1, 0.9, 0.94)), box((0, 0.97, 0), (1.02, 0.06, 1.03), .light),
                        cyl((0, 0.985, 0.02), (0.5, 0.05, 0.62), .metal), box((0, 1.05, -0.36), (0.05, 0.14, 0.08), .metal),
                    ]),
        CatalogItem(id: "doubleVanity", name: "Double Vanity", category: "Bathroom",
                    size: Size3(width: 1.8, depth: 0.55, height: 0.86), color: cabinetWhite, material: .wood, parts: [
                        box((0, 0.47, -0.02), (1, 0.9, 0.94)), box((0, 0.97, 0), (1.01, 0.06, 1.03), .light),
                        cyl((-0.25, 0.985, 0.02), (0.26, 0.05, 0.62), .metal), cyl((0.25, 0.985, 0.02), (0.26, 0.05, 0.62), .metal),
                        box((-0.25, 1.05, -0.36), (0.025, 0.14, 0.08), .metal), box((0.25, 1.05, -0.36), (0.025, 0.14, 0.08), .metal),
                    ]),
        CatalogItem(id: "cornerShower", name: "Corner Shower", category: "Bathroom",
                    size: Size3(width: 0.9, depth: 0.9, height: 2.0), color: RGBA(hex: 0xBFDDEA), material: .glass, parts: [
                        box((0, 0.03, 0), (1, 0.06, 1), .light),
                        box((0, 0.53, 0.48), (1, 0.94, 0.03)), box((0.48, 0.53, 0), (0.03, 0.94, 1)),
                        cyl((-0.3, 0.95, -0.3), (0.2, 0.02, 0.2), .metal),
                    ]),
        CatalogItem(id: "walkInShower", name: "Walk-In Shower", category: "Bathroom",
                    size: Size3(width: 1.5, depth: 0.9, height: 2.0), color: RGBA(hex: 0xBFDDEA), material: .glass, parts: [
                        box((0, 0.03, 0), (1, 0.06, 1), .light), box((0.15, 0.53, 0.48), (0.7, 0.94, 0.03)),
                        cyl((-0.36, 0.95, -0.25), (0.14, 0.02, 0.22), .metal),
                    ]),
        CatalogItem(id: "freestandingTub", name: "Freestanding Tub", category: "Bathroom",
                    size: Size3(width: 1.7, depth: 0.8, height: 0.6), color: RGBA(hex: 0xF4F4F1), material: .stone, parts: [
                        cyl((0, 0.5, 0), (1, 1, 1)), cyl((0, 0.8, 0), (0.84, 0.42, 0.76), .light),
                    ]),
        CatalogItem(id: "utilitySink", name: "Utility Sink", category: "Bathroom",
                    size: Size3(width: 0.6, depth: 0.55, height: 0.86), color: RGBA(hex: 0xF0F0EE), material: .plastic, parts: [
                        box((0, 0.8, 0), (1, 0.4, 1)), box((0, 0.9, 0.02), (0.84, 0.22, 0.78), .metal),
                    ] + legs(top: 0.6)),
        CatalogItem(id: "waterHeater", name: "Water Heater", category: "Utility",
                    size: Size3(width: 0.56, depth: 0.56, height: 1.5), color: RGBA(hex: 0xD9DBDD), material: .metal, parts: [
                        cyl((0, 0.48, 0), (1, 0.96, 1)), cyl((-0.2, 0.98, 0), (0.1, 0.04, 0.1), .metal), cyl((0.2, 0.98, 0), (0.1, 0.04, 0.1), .metal),
                    ]),
        CatalogItem(id: "furnace", name: "Furnace", category: "Utility",
                    size: Size3(width: 0.56, depth: 0.74, height: 1.3), color: RGBA(hex: 0xC4C7CA), material: .metal, parts: [
                        box((0, 0.5, 0), (1, 1, 1)), box((0, 0.3, 0.49), (0.8, 0.4, 0.03), .dark),
                    ]),
        CatalogItem(id: "radiator", name: "Radiator", category: "Utility",
                    size: Size3(width: 1.0, depth: 0.12, height: 0.6), color: RGBA(hex: 0xF0F0EE), material: .metal, build: radiator),
        CatalogItem(id: "electricPanel", name: "Electrical Panel", category: "Utility",
                    size: Size3(width: 0.4, depth: 0.1, height: 0.7), color: RGBA(hex: 0x9EA3A8), material: .metal,
                    parts: [box((0, 0.5, 0), (1, 1, 1)), box((0, 0.5, 0.4), (0.84, 0.9, 0.2), .secondary)], elevation: 1.1),
        CatalogItem(id: "closetRod", name: "Closet Rod and Shelf", category: "Bedroom",
                    size: Size3(width: 1.5, depth: 0.4, height: 0.12), color: RGBA(hex: 0xEDEAE3), material: .wood, parts: [
                        box((0, 0.9, 0), (1, 0.2, 1)), box((0, 0.2, 0.2), (1, 0.3, 0.08), .metal),
                    ], elevation: 1.65, isOverhead: true),
        CatalogItem(id: "closetShelves", name: "Closet Shelves", category: "Bedroom",
                    size: Size3(width: 0.6, depth: 0.4, height: 2.1), color: RGBA(hex: 0xEDEAE3), material: .wood, parts: [
                        box((-0.48, 0.5, 0), (0.04, 1, 1)), box((0.48, 0.5, 0), (0.04, 1, 1)),
                    ] + (0..<6).map { i in box((0, 0.02 + Double(i) * 0.19, 0), (0.92, 0.015, 1), .secondary) }),
        CatalogItem(id: "crib", name: "Crib", category: "Bedroom",
                    size: Size3(width: 1.35, depth: 0.75, height: 0.95), color: RGBA(hex: 0xEDE7DB), material: .wood, parts: [
                        box((0, 0.4, 0), (0.94, 0.12, 0.92), .light),
                        box((0, 0.6, -0.47), (1, 0.8, 0.06)), box((0, 0.6, 0.47), (1, 0.8, 0.06)),
                        box((-0.48, 0.6, 0), (0.04, 0.8, 1)), box((0.48, 0.6, 0), (0.04, 0.8, 1)),
                    ] + legs(top: 0.3, inset: 0.46, thick: 0.05)),

        // ---- Fixtures: things on the ceiling and walls, mostly ones a smart device switches ----
        CatalogItem(id: "ceilingFan", name: "Ceiling Fan", category: "Fixtures",
                    size: Size3(width: 1.3, depth: 1.3, height: 0.35), color: RGBA(hex: 0x8A6B4F), material: .wood, parts: [
                        cyl((0, 0.85, 0), (0.08, 0.3, 0.08), .metal),                                 // rod down from the ceiling
                        cyl((0, 0.55, 0), (0.2, 0.3, 0.2), .metal),                                   // motor
                        box((0, 0.6, 0), (1, 0.05, 0.11)), box((0, 0.6, 0), (1, 0.05, 0.11), turn: .pi / 2),   // two crossed boards = four blades
                        cyl((0, 0.3, 0), (0.18, 0.2, 0.18), .glow),                                   // light
                    ], elevation: 2.05, isOverhead: true),
        CatalogItem(id: "ceilingLight", name: "Ceiling Light", category: "Fixtures",
                    size: Size3(width: 0.35, depth: 0.35, height: 0.1), color: RGBA(hex: 0xF3E9D2), material: .glass, parts: [
                        cyl((0, 0.85, 0), (0.9, 0.3, 0.9), .metal), cyl((0, 0.35, 0), (1, 0.7, 1), .glow),
                    ], elevation: 2.3, isOverhead: true),
        CatalogItem(id: "pendantLight", name: "Pendant Light", category: "Fixtures",
                    size: Size3(width: 0.35, depth: 0.35, height: 0.9), color: RGBA(hex: 0x3F4650), material: .metal, parts: [
                        cyl((0, 0.66, 0), (0.06, 0.68, 0.06), .dark),                                 // cord
                        cyl((0, 0.18, 0), (1, 0.3, 1)),                                               // shade
                        cyl((0, 0.02, 0), (0.7, 0.04, 0.7), .glow),
                    ], elevation: 1.5, isOverhead: true),
        CatalogItem(id: "blinds", name: "Window Blind", category: "Fixtures",
                    size: Size3(width: 1.2, depth: 0.06, height: 1.3), color: RGBA(hex: 0xEDEAE3), material: .plastic,
                    parts: [box((0, 0.975, 0), (1, 0.05, 1), .metal)]
                        + (0..<9).map { i in box((0, 0.05 + Double(i) * 0.1, 0), (0.98, 0.07, 0.5)) },      // slats
                    elevation: 0.9),
        CatalogItem(id: "curtains", name: "Curtains", category: "Fixtures",
                    size: Size3(width: 1.8, depth: 0.12, height: 2.2), color: RGBA(hex: 0xB9A58C), material: .fabric, parts: [
                        box((0, 0.985, 0), (1, 0.02, 0.3), .dark),                                    // rod
                        box((-0.36, 0.48, 0), (0.28, 0.96, 1)), box((0.36, 0.48, 0), (0.28, 0.96, 1)),      // a panel each side
                        box((-0.36, 0.48, 0.1), (0.1, 0.96, 1), .secondary), box((0.36, 0.48, 0.1), (0.1, 0.96, 1), .secondary),
                    ]),
        CatalogItem(id: "wallAC", name: "Wall Air Conditioner", category: "Fixtures",
                    size: Size3(width: 0.85, depth: 0.22, height: 0.3), color: RGBA(hex: 0xF0F0EE), material: .plastic, parts: [
                        box((0, 0.5, 0), (1, 1, 1)), box((0, 0.12, 0.42), (0.9, 0.14, 0.16), .dark),
                    ], elevation: 2.0, isOverhead: true),
        CatalogItem(id: "baseboardHeater", name: "Baseboard Heater", category: "Fixtures",
                    size: Size3(width: 1.5, depth: 0.08, height: 0.2), color: RGBA(hex: 0xF0F0EE), material: .metal, parts: [
                        box((0, 0.5, 0), (1, 1, 1)), box((0, 0.3, 0.45), (0.94, 0.3, 0.1), .dark),
                    ]),
        CatalogItem(id: "mirror", name: "Wall Mirror", category: "Fixtures",
                    size: Size3(width: 0.6, depth: 0.04, height: 0.9), color: RGBA(hex: 0x6B5846), material: .wood, parts: [
                        box((0, 0.5, -0.15), (1, 1, 0.7)), box((0, 0.5, 0.3), (0.88, 0.92, 0.4), .metal),
                    ], elevation: 1.0),
        CatalogItem(id: "towelRail", name: "Towel Rail", category: "Bathroom",
                    size: Size3(width: 0.6, depth: 0.1, height: 0.5), color: RGBA(hex: 0xF4F4F1), material: .fabric, parts: [
                        box((0, 0.97, 0.2), (1, 0.06, 0.3), .metal), box((0, 0.5, 0.2), (0.7, 1, 0.5), .light),
                    ], elevation: 0.7),

        // ---- Everyday storage and utility ----
        CatalogItem(id: "shelvingRack", name: "Shelving Rack", category: "Storage",
                    size: Size3(width: 1.2, depth: 0.45, height: 1.8), color: RGBA(hex: 0xB9BEC4), material: .metal,
                    parts: [(-1.0, -1.0), (1, -1), (-1, 1), (1, 1)].map { sx, sz in cyl((sx * 0.48, 0.5, sz * 0.45), (0.03, 1, 0.08), .metal) }
                        + (0..<5).map { i in box((0, 0.08 + Double(i) * 0.225, 0), (1, 0.02, 1)) }),
        CatalogItem(id: "shoeRack", name: "Shoe Rack", category: "Storage",
                    size: Size3(width: 0.8, depth: 0.3, height: 0.5), color: RGBA(hex: 0xA9805A), material: .wood, parts: [
                        box((-0.48, 0.5, 0), (0.04, 1, 1)), box((0.48, 0.5, 0), (0.04, 1, 1)),
                        box((0, 0.1, 0), (0.92, 0.04, 1)), box((0, 0.5, 0), (0.92, 0.04, 1)), box((0, 0.96, 0), (0.92, 0.04, 1)),
                        box((-0.2, 0.2, 0), (0.3, 0.16, 0.8), .dark), box((0.2, 0.6, 0), (0.3, 0.16, 0.8), .dark),     // shoes
                    ]),
        CatalogItem(id: "coatRack", name: "Coat Rack", category: "Storage",
                    size: Size3(width: 0.5, depth: 0.5, height: 1.75), color: RGBA(hex: 0x6B5846), material: .wood, parts: [
                        cyl((0, 0.01, 0), (0.9, 0.02, 0.9)), cyl((0, 0.5, 0), (0.1, 1, 0.1)),
                        box((0, 0.93, 0), (1, 0.02, 0.07)), box((0, 0.93, 0), (1, 0.02, 0.07), turn: .pi / 2),         // hooks
                    ]),
        CatalogItem(id: "workbench", name: "Workbench", category: "Utility",
                    size: Size3(width: 1.8, depth: 0.65, height: 0.92), color: RGBA(hex: 0xA98562), material: .wood,
                    parts: legs(top: 0.94, inset: 0.45, thick: 0.06) + [
                        box((0, 0.97, 0), (1, 0.06, 1)), box((0, 0.2, 0), (0.9, 0.03, 0.86), .secondary),
                    ]),
        CatalogItem(id: "trashCan", name: "Trash Can", category: "Utility",
                    size: Size3(width: 0.35, depth: 0.35, height: 0.65), color: RGBA(hex: 0xB9BEC4), material: .metal, parts: [
                        cyl((0, 0.46, 0), (0.92, 0.92, 0.92)), cyl((0, 0.96, 0), (1, 0.08, 1), .dark),
                    ]),
        CatalogItem(id: "laundryBasket", name: "Laundry Basket", category: "Utility",
                    size: Size3(width: 0.55, depth: 0.4, height: 0.6), color: RGBA(hex: 0xD9CBB3), material: .fabric, parts: [
                        box((0, 0.48, 0), (1, 0.96, 1)), box((0, 0.98, 0), (0.86, 0.04, 0.82), .light),
                    ]),
        CatalogItem(id: "petCrate", name: "Pet Crate", category: "Leisure",
                    size: Size3(width: 0.9, depth: 0.6, height: 0.65), color: RGBA(hex: 0x4A4E55), material: .metal,
                    parts: [box((0, 0.03, 0), (1, 0.06, 1)), box((0, 0.98, 0), (1, 0.04, 1)), box((0, 0.1, 0), (0.86, 0.08, 0.84), .light)]
                        // Upright bars along the two long sides.
                        + (0..<9).flatMap { i in [-0.48, 0.48].map { z in box((-0.48 + Double(i) * 0.12, 0.5, z), (0.02, 0.9, 0.03)) } }),
        CatalogItem(id: "bicycle", name: "Bicycle", category: "Leisure",
                    size: Size3(width: 1.75, depth: 0.55, height: 1.05), color: RGBA(hex: 0xB5473C), material: .metal,
                    // Each wheel is three stacked slabs, wide in the middle, so it reads as round from the side.
                    parts: [-0.31, 0.31].flatMap { x in [
                        box((x, 0.0925, 0), (0.27, 0.185, 0.08), .dark), box((x, 0.32, 0), (0.38, 0.27, 0.08), .dark),
                        box((x, 0.5475, 0), (0.27, 0.185, 0.08), .dark),
                    ] } + [
                        box((0, 0.6, 0), (0.56, 0.08, 0.08)),                                         // frame
                        box((-0.14, 0.82, 0), (0.14, 0.06, 0.3), .dark),                              // saddle
                        box((0.26, 0.96, 0), (0.03, 0.06, 1), .dark),                                 // handlebar
                    ]),

        // ---- Leisure ----
        CatalogItem(id: "piano", name: "Upright Piano", category: "Leisure",
                    size: Size3(width: 1.5, depth: 0.65, height: 1.25), color: RGBA(hex: 0x2E2A28), material: .wood, parts: [
                        box((0, 0.5, -0.22), (1, 1, 0.56)), box((0, 0.56, 0.2), (0.94, 0.06, 0.4), .light), box((0, 0.26, 0.2), (1, 0.52, 0.5), .secondary),
                    ]),
        CatalogItem(id: "poolTable", name: "Pool Table", category: "Leisure",
                    size: Size3(width: 2.6, depth: 1.45, height: 0.8), color: RGBA(hex: 0x2F7D5B), material: .fabric, parts: [
                        box((0, 0.84, 0), (1, 0.32, 1), .timber), box((0, 0.96, 0), (0.9, 0.1, 0.82)),
                    ] + legs(top: 0.7, inset: 0.4, thick: 0.08)),
        CatalogItem(id: "treadmill", name: "Treadmill", category: "Leisure",
                    size: Size3(width: 0.85, depth: 1.8, height: 1.4), color: RGBA(hex: 0x3A3D42), material: .plastic, parts: [
                        box((0, 0.07, 0.05), (1, 0.14, 0.9)), box((0, 0.15, 0.05), (0.7, 0.03, 0.8), .dark),
                        box((-0.44, 0.5, -0.42), (0.08, 1, 0.05), .metal), box((0.44, 0.5, -0.42), (0.08, 1, 0.05), .metal),
                        box((0, 0.94, -0.42), (1, 0.12, 0.12), .dark),
                    ]),
        CatalogItem(id: "exerciseBike", name: "Exercise Bike", category: "Leisure",
                    size: Size3(width: 0.6, depth: 1.2, height: 1.3), color: RGBA(hex: 0x3A3D42), material: .metal, parts: [
                        box((0, 0.05, 0), (1, 0.1, 0.9)), cyl((0, 0.35, -0.25), (0.2, 0.5, 0.4), .dark),
                        box((0, 0.72, 0.25), (0.4, 0.08, 0.25)), box((0, 0.9, -0.38), (0.9, 0.06, 0.06), .dark), box((0, 0.5, -0.38), (0.12, 0.8, 0.06), .metal),
                    ]),

        // ---- Outdoors ----
        CatalogItem(id: "deck", name: "Deck", category: "Outdoors",
                    size: Size3(width: 4.0, depth: 3.0, height: 0.2), color: deckWood, material: .wood, build: deck),
        CatalogItem(id: "patio", name: "Patio", category: "Outdoors",
                    size: Size3(width: 4.0, depth: 3.0, height: 0.05), color: stone, material: .stone, parts: [
                        box((0, 0.5, 0), (1, 1, 1), .secondary), box((0, 0.6, 0), (0.97, 1, 0.96)),
                    ]),
        CatalogItem(id: "porch", name: "Porch", category: "Outdoors",
                    size: Size3(width: 3.6, depth: 1.8, height: 2.5), color: RGBA(hex: 0xD9D4CB), material: .wood, parts: [
                        box((0, 0.04, 0), (1, 0.08, 1)),
                        box((-0.47, 0.54, 0.44), (0.04, 0.92, 0.08), .light), box((0.47, 0.54, 0.44), (0.04, 0.92, 0.08), .light),
                    ]),
        CatalogItem(id: "fence", name: "Fence", category: "Outdoors",
                    size: Size3(width: 3.6, depth: 0.1, height: 1.5), color: RGBA(hex: 0xB89A76), material: .wood, build: fence),
        CatalogItem(id: "gate", name: "Gate", category: "Outdoors",
                    size: Size3(width: 1.0, depth: 0.1, height: 1.5), color: RGBA(hex: 0x8F7556), material: .wood, parts: [
                        box((0, 0.5, 0), (0.86, 0.84, 0.35)), box((-0.46, 0.5, 0), (0.08, 1, 1), .timber), box((0.46, 0.5, 0), (0.08, 1, 1), .timber),
                        box((0.34, 0.55, 0.3), (0.05, 0.08, 0.3), .dark),
                    ]),
        CatalogItem(id: "driveway", name: "Driveway", category: "Outdoors",
                    size: Size3(width: 3.2, depth: 6.0, height: 0.03), color: RGBA(hex: 0x8C8E91), material: .stone,
                    parts: [box((0, 0.5, 0), (1, 1, 1))]),
        CatalogItem(id: "walkway", name: "Path", category: "Outdoors",
                    size: Size3(width: 1.0, depth: 3.0, height: 0.03), color: RGBA(hex: 0xCDC8BE), material: .stone,
                    parts: [box((0, 0.5, 0), (1, 1, 1))]),
        CatalogItem(id: "lawn", name: "Lawn", category: "Outdoors",
                    size: Size3(width: 6.0, depth: 6.0, height: 0.02), color: RGBA(hex: 0x86B26B), material: .fabric,
                    parts: [box((0, 0.5, 0), (1, 1, 1))]),
        CatalogItem(id: "gardenBed", name: "Garden Bed", category: "Outdoors",
                    size: Size3(width: 2.4, depth: 1.0, height: 0.3), color: RGBA(hex: 0x6E9A5E), material: .fabric, parts: [
                        box((0, 0.4, 0), (1, 0.8, 1), .timber), box((0, 0.6, 0), (0.92, 0.8, 0.84)),
                    ]),
        CatalogItem(id: "tree", name: "Tree", category: "Outdoors",
                    size: Size3(width: 3.0, depth: 3.0, height: 5.0), color: leafGreen, material: .fabric, parts: [
                        cyl((0, 0.25, 0), (0.1, 0.5, 0.1), .timber), cyl((0, 0.66, 0), (1, 0.44, 1)), cyl((0, 0.92, 0), (0.66, 0.16, 0.66), .secondary),
                    ]),
        CatalogItem(id: "shrub", name: "Shrub", category: "Outdoors",
                    size: Size3(width: 0.9, depth: 0.9, height: 0.8), color: leafGreen, material: .fabric, parts: [
                        cyl((0, 0.4, 0), (1, 0.8, 1)), cyl((0, 0.86, 0), (0.7, 0.28, 0.7), .secondary),
                    ]),
        CatalogItem(id: "pool", name: "Swimming Pool", category: "Outdoors",
                    size: Size3(width: 4.0, depth: 8.0, height: 0.06), color: RGBA(hex: 0xE4E0D8), material: .stone, parts: [
                        box((0, 0.5, 0), (1, 1, 1)), box((0, 0.55, 0), (0.86, 1, 0.93), .water),
                    ]),
        CatalogItem(id: "hotTub", name: "Hot Tub", category: "Outdoors",
                    size: Size3(width: 2.1, depth: 2.1, height: 0.9), color: RGBA(hex: 0x7A5F47), material: .wood, parts: [
                        box((0, 0.48, 0), (1, 0.96, 1)), box((0, 0.97, 0), (0.86, 0.06, 0.86), .water),
                    ]),
        CatalogItem(id: "grill", name: "Grill", category: "Outdoors",
                    size: Size3(width: 1.3, depth: 0.6, height: 1.15), color: RGBA(hex: 0x3A3D42), material: .metal, parts: [
                        box((0, 0.36, 0), (0.5, 0.72, 0.9)), cyl((0, 0.86, 0), (0.5, 0.28, 0.95), .dark),
                        box((-0.38, 0.72, 0), (0.24, 0.04, 0.8), .metal), box((0.38, 0.72, 0), (0.24, 0.04, 0.8), .metal),
                    ]),
        CatalogItem(id: "patioTable", name: "Patio Table and Umbrella", category: "Outdoors",
                    size: Size3(width: 2.4, depth: 2.4, height: 2.3), color: RGBA(hex: 0xD9B36C), material: .fabric, parts: [
                        cyl((0, 0.3, 0), (0.5, 0.03, 0.5), .light), cyl((0, 0.5, 0), (0.03, 1, 0.03), .metal), cyl((0, 0.95, 0), (1, 0.1, 1)),
                    ]),
        CatalogItem(id: "car", name: "Car", category: "Outdoors",
                    size: Size3(width: 1.85, depth: 4.6, height: 1.45), color: RGBA(hex: 0x7D8A99), material: .metal, parts: [
                        box((0, 0.36, 0), (1, 0.48, 1)), box((0, 0.78, 0.04), (0.9, 0.4, 0.5), .dark), box((0, 0.99, 0.04), (0.84, 0.03, 0.44)),
                        cyl((-0.46, 0.2, -0.3), (0.12, 0.4, 0.14), .dark), cyl((0.46, 0.2, -0.3), (0.12, 0.4, 0.14), .dark),
                        cyl((-0.46, 0.2, 0.3), (0.12, 0.4, 0.14), .dark), cyl((0.46, 0.2, 0.3), (0.12, 0.4, 0.14), .dark),
                    ]),
    ]
}
