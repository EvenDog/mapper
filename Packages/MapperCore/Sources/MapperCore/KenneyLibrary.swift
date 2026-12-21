// KenneyLibrary.swift
// Extra Library pieces from the Kenney Furniture Kit (free, public-domain "CC0" models from
// www.kenney.nl). Unlike the built-in pieces, which are made of boxes and cylinders, each of these
// is a "mesh": a shape made of many small flat triangles, in several fixed colours.
// The triangles themselves live in KenneyData.swift (written by Tools/convert-kenney.swift);
// this file gives each model a name and a Library group and unpacks its triangles on first use.

import Foundation

/// One colour's worth of a mesh piece.
public struct MeshGroup: Sendable {
    /// The colour of these triangles, or nil for "the colour the user picked for the piece".
    public var color: RGBA?
    /// See-through, like a glass table top.
    public var isGlass: Bool
    /// Corner positions, nine numbers per triangle (x, y, z of each of its three corners), in the same
    /// "unit" coordinates as `FurniturePart`: x and z from -0.5 to 0.5, y from 0 (floor) to 1 (top).
    public var corners: [Float]
}

/// One flat face of a mesh piece as seen from straight above, ready for the 2D plan to fill in.
public struct MeshTopFace: Sendable {
    /// Which `MeshGroup` it belongs to (for its colour).
    public var group: Int
    /// The three corners as (x, z) pairs: six numbers, each from -0.5 to 0.5.
    public var corners: [Float]
    /// How much lighter (+) or darker (-) to draw it: low and sloping faces are a little darker,
    /// which is what makes a seat, an armrest and a backrest of the same colour tell apart.
    public var shade: Double
}

enum KenneyLibrary {
    /// How many metres one of the kit's own units is. Its doorway is 10.1 units tall and its walls 12.9,
    /// so 0.2 makes a door about 2 m and a wall about 2.6 m.
    private static let metresPerUnit = 0.2

    /// One row per model in the kit: its file name there, the name shown in Mapper, its Library group,
    /// how high off the floor a new one starts, and whether it is drawn as overhead on the plan.
    private static let rows: [(file: String, name: String, group: String, elevation: Double, overhead: Bool)] = [
        ("loungeSofa", "Sofa", living, 0, false), ("loungeSofaLong", "Long Sofa", living, 0, false),
        ("loungeSofaCorner", "Corner Sofa", living, 0, false), ("loungeSofaOttoman", "Sofa Ottoman", living, 0, false),
        ("loungeChair", "Lounge Chair", living, 0, false), ("loungeChairRelax", "Recliner", living, 0, false),
        ("bench", "Bench", living, 0, false), ("benchCushion", "Cushioned Bench", living, 0, false),
        ("benchCushionLow", "Low Cushioned Bench", living, 0, false),
        ("chair", "Chair", living, 0, false), ("chairCushion", "Cushioned Chair", living, 0, false),
        ("chairDesk", "Desk Chair", living, 0, false), ("chairRounded", "Rounded Chair", living, 0, false),
        ("stoolBar", "Bar Stool", living, 0, false), ("stoolBarSquare", "Square Bar Stool", living, 0, false),
        ("table", "Table", living, 0, false), ("tableCloth", "Table with Cloth", living, 0, false),
        ("tableCross", "Trestle Table", living, 0, false), ("tableCrossCloth", "Trestle Table with Cloth", living, 0, false),
        ("tableGlass", "Glass Table", living, 0, false), ("tableRound", "Round Table", living, 0, false),
        ("tableCoffee", "Coffee Table", living, 0, false), ("tableCoffeeSquare", "Square Coffee Table", living, 0, false),
        ("tableCoffeeGlass", "Glass Coffee Table", living, 0, false),
        ("tableCoffeeGlassSquare", "Square Glass Coffee Table", living, 0, false),
        ("sideTable", "Side Table", living, 0, false), ("sideTableDrawers", "Side Table with Drawers", living, 0, false),
        ("desk", "Desk", living, 0, false), ("deskCorner", "Corner Desk", living, 0, false),
        ("bookcaseOpen", "Open Bookcase", living, 0, false), ("bookcaseOpenLow", "Low Open Bookcase", living, 0, false),
        ("bookcaseClosed", "Bookcase", living, 0, false), ("bookcaseClosedWide", "Wide Bookcase", living, 0, false),
        ("bookcaseClosedDoors", "Bookcase with Doors", living, 0, false),
        ("cabinetTelevision", "TV Cabinet", living, 0, false), ("cabinetTelevisionDoors", "TV Cabinet with Doors", living, 0, false),
        ("coatRackStanding", "Coat Stand", living, 0, false), ("coatRack", "Wall Coat Rack", living, 1.5, false),

        ("bedSingle", "Single Bed", bedroom, 0, false), ("bedDouble", "Double Bed", bedroom, 0, false),
        ("bedBunk", "Bunk Bed", bedroom, 0, false), ("cabinetBed", "Bedside Cabinet", bedroom, 0, false),
        ("cabinetBedDrawer", "Bedside Cabinet with Drawer", bedroom, 0, false),
        ("cabinetBedDrawerTable", "Bedside Table with Drawer", bedroom, 0, false),
        ("pillow", "Pillow", bedroom, 0, false), ("pillowLong", "Long Pillow", bedroom, 0, false),
        ("bear", "Teddy Bear", bedroom, 0, false),

        ("kitchenCabinet", "Kitchen Cabinet", kitchen, 0, false),
        ("kitchenCabinetDrawer", "Kitchen Cabinet with Drawer", kitchen, 0, false),
        ("kitchenCabinetDrawer 1", "Kitchen Cabinet with Drawers", kitchen, 0, false),
        ("kitchenCabinetCornerInner", "Kitchen Corner Cabinet", kitchen, 0, false),
        ("kitchenCabinetCornerRound", "Kitchen Rounded End Cabinet", kitchen, 0, false),
        ("kitchenCabinetUpper", "Kitchen Upper Cabinet", kitchen, 1.4, true),
        ("kitchenCabinetUpperDouble", "Kitchen Double Upper Cabinet", kitchen, 1.4, true),
        ("kitchenCabinetUpperLow", "Kitchen Low Upper Cabinet", kitchen, 1.6, true),
        ("kitchenCabinetUpperCorner", "Kitchen Upper Corner Cabinet", kitchen, 1.4, true),
        ("kitchenBar", "Kitchen Bar", kitchen, 0, false), ("kitchenBarEnd", "Kitchen Bar End", kitchen, 0, false),
        ("kitchenSink", "Kitchen Sink Unit", kitchen, 0, false),
        ("kitchenStove", "Gas Stove", kitchen, 0, false), ("kitchenStoveElectric", "Electric Stove", kitchen, 0, false),
        ("kitchenFridge", "Fridge", kitchen, 0, false), ("kitchenFridgeBuiltIn", "Built-in Fridge", kitchen, 0, false),
        ("kitchenFridgeSmall", "Small Fridge", kitchen, 0, false),
        ("kitchenMicrowave", "Microwave", kitchen, 0, false), ("kitchenCoffeeMachine", "Coffee Machine", kitchen, 0, false),
        ("kitchenBlender", "Blender", kitchen, 0, false), ("trashcan", "Trash Can", kitchen, 0, false),

        ("toilet", "Toilet", bathroom, 0, false), ("bathtub", "Bathtub", bathroom, 0, false),
        ("shower", "Shower", bathroom, 0, false), ("bathroomSink", "Bathroom Sink", bathroom, 0, false),
        ("bathroomCabinet", "Bathroom Cabinet", bathroom, 0, false), ("bathroomMirror", "Bathroom Mirror", bathroom, 1.1, false),
        ("washer", "Washer", bathroom, 0, false), ("dryer", "Dryer", bathroom, 0, false),
        ("washerDryerStacked", "Stacked Washer and Dryer", bathroom, 0, false),

        ("lampRoundFloor", "Round Floor Lamp", decor, 0, false), ("lampSquareFloor", "Square Floor Lamp", decor, 0, false),
        ("lampRoundTable", "Round Table Lamp", decor, 0, false), ("lampSquareTable", "Square Table Lamp", decor, 0, false),
        ("lampSquareCeiling", "Ceiling Lamp", decor, 1.95, true), ("ceilingFan", "Ceiling Fan", decor, 2.1, true),
        ("televisionModern", "Flat-screen TV", decor, 0, false), ("televisionVintage", "Vintage TV", decor, 0, false),
        ("televisionAntenna", "TV with Antenna", decor, 0, false),
        ("speaker", "Speaker", decor, 0, false), ("speakerSmall", "Small Speaker", decor, 0, false),
        ("radio", "Radio", decor, 0, false), ("computerScreen", "Computer Screen", decor, 0, false),
        ("computerKeyboard", "Keyboard", decor, 0, false), ("computerMouse", "Mouse", decor, 0, false),
        ("laptop", "Laptop", decor, 0, false), ("books", "Books", decor, 0, false),
        ("pottedPlant", "Potted Plant", decor, 0, false), ("plantSmall1", "Small Plant 1", decor, 0, false),
        ("plantSmall2", "Small Plant 2", decor, 0, false), ("plantSmall3", "Small Plant 3", decor, 0, false),
        ("rugRectangle", "Rectangular Rug", decor, 0, false), ("rugSquare", "Square Rug", decor, 0, false),
        ("rugRound", "Round Rug", decor, 0, false), ("rugRounded", "Rounded Rug", decor, 0, false),
        ("cardboardBoxClosed", "Cardboard Box", decor, 0, false), ("cardboardBoxOpen", "Open Cardboard Box", decor, 0, false),

        ("wall", "Wall Piece", walls, 0, false), ("wallHalf", "Half Wall Piece", walls, 0, false),
        ("wallCorner", "Wall Corner", walls, 0, false), ("wallCornerRond", "Rounded Wall Corner", walls, 0, false),
        ("wallDoorway", "Wall with Doorway", walls, 0, false), ("wallDoorwayWide", "Wall with Wide Doorway", walls, 0, false),
        ("wallWindow", "Wall with Window", walls, 0, false), ("wallWindowSlide", "Wall with Sliding Window", walls, 0, false),
        ("doorway", "Door in Frame", walls, 0, false), ("doorwayFront", "Front Door in Frame", walls, 0, false),
        ("doorwayOpen", "Open Door Frame", walls, 0, false), ("paneling", "Wall Panelling", walls, 0, false),
        ("floorFull", "Floor Piece", walls, 0, false), ("floorHalf", "Half Floor Piece", walls, 0, false),
        ("floorCorner", "Floor Corner", walls, 0, false), ("floorCornerRound", "Rounded Floor Corner", walls, 0, false),
    ]

    // The Library groups these pieces appear under. "Kenney" in the name keeps them apart from Mapper's own.
    private static let living = "Kenney: Living Room", bedroom = "Kenney: Bedroom", kitchen = "Kenney: Kitchen"
    private static let bathroom = "Kenney: Bathroom and Laundry", decor = "Kenney: Lighting and Decor"
    private static let walls = "Kenney: Wall and Floor Pieces"

    /// Every Kenney piece as a catalogue entry, in the order of `rows`. Worked out once, the first time it is needed.
    static let items: [CatalogItem] = {
        let models = unpack()
        return rows.compactMap { row -> CatalogItem? in
            guard let model = models[row.file] else { return nil }
            // The first group is the colour covering most of the piece: that one follows the user's colour choice.
            let main = model.groups.first?.color ?? RGBA(0.8, 0.8, 0.8)
            var groups = model.groups
            if !groups.isEmpty, !groups[0].isGlass { groups[0].color = nil }
            var item = CatalogItem(id: "kenney." + row.file, name: row.name, category: row.group,
                                   size: Size3(width: model.size.0 * metresPerUnit, depth: model.size.2 * metresPerUnit,
                                               height: model.size.1 * metresPerUnit),
                                   color: main, material: .plastic)
            item.mesh = groups
            item.meshTop = topFaces(groups)
            item.elevation = row.elevation
            item.isOverhead = row.overhead
            return item
        }
    }()

    /// Turns the text in KenneyData.swift back into models: un-base64, un-squeeze, then read the bytes
    /// in the order Tools/convert-kenney.swift wrote them. Returns nothing if the data is damaged.
    private static func unpack() -> [String: (size: (Double, Double, Double), groups: [MeshGroup])] {
        guard let packed = Data(base64Encoded: KenneyData.base64, options: .ignoreUnknownCharacters),
              let bytes = try? (packed as NSData).decompressed(using: .zlib) as Data else { return [:] }
        var at = 0
        // Each of these reads one number and steps `at` past it. (Lowest byte first, as written.)
        func byte() -> Int { defer { at += 1 }; return at < bytes.count ? Int(bytes[at]) : 0 }
        func short() -> Int { byte() | byte() << 8 }
        func long() -> UInt32 { UInt32(short()) | UInt32(short()) << 16 }
        var models: [String: (size: (Double, Double, Double), groups: [MeshGroup])] = [:]
        for _ in 0..<short() {
            let nameLength = byte()
            guard at + nameLength <= bytes.count else { return [:] }
            let name = String(decoding: bytes[at..<(at + nameLength)], as: UTF8.self)
            at += nameLength
            let size = (Double(Float(bitPattern: long())), Double(Float(bitPattern: long())), Double(Float(bitPattern: long())))
            var groups: [MeshGroup] = []
            for _ in 0..<byte() {
                let color = RGBA(Double(byte()) / 255, Double(byte()) / 255, Double(byte()) / 255)
                let isGlass = byte() == 1
                let count = Int(long()) * 9
                guard at + count * 2 <= bytes.count else { return [:] }
                var corners = [Float](repeating: 0, count: count)
                for i in 0..<count {
                    let unit = Float(short()) / 65535            // 0...1 across the model's bounding box
                    // Front-to-back is flipped so the pieces face the same way as Mapper's own, and so is
                    // left-to-right, which together is a half turn (flipping only one would mirror the piece).
                    corners[i] = i % 3 == 1 ? unit : 0.5 - unit
                }
                groups.append(MeshGroup(color: color, isGlass: isGlass, corners: corners))
            }
            models[name] = (size, groups)
        }
        return models
    }

    /// The faces a plan needs, lowest first so that higher ones are painted over lower ones,
    /// exactly as you would see them looking straight down.
    private static func topFaces(_ groups: [MeshGroup]) -> [MeshTopFace] {
        var faces: [(height: Float, face: MeshTopFace)] = []
        for (index, group) in groups.enumerated() {
            let c = group.corners
            for i in stride(from: 0, to: c.count, by: 9) {
                // How much of the triangle you see from above: its area on the floor against its real area.
                // (A wall-like upright face shows nothing from above and is left out.)
                let ux = c[i+3] - c[i], uy = c[i+4] - c[i+1], uz = c[i+5] - c[i+2]
                let vx = c[i+6] - c[i], vy = c[i+7] - c[i+1], vz = c[i+8] - c[i+2]
                let nx = uy * vz - uz * vy, ny = uz * vx - ux * vz, nz = ux * vy - uy * vx
                let length = (nx * nx + ny * ny + nz * nz).squareRoot()
                guard length > 1e-9, abs(ny) / length > 0.05 else { continue }
                let flatness = Double(abs(ny) / length)
                let height = (c[i+1] + c[i+4] + c[i+7]) / 3
                faces.append((height, MeshTopFace(group: index, corners: [c[i], c[i+2], c[i+3], c[i+5], c[i+6], c[i+8]],
                                                  shade: (flatness - 1) * 0.18 + (Double(height) - 1) * 0.12)))
            }
        }
        return faces.sorted { $0.height < $1.height }.map(\.face)
    }
}
