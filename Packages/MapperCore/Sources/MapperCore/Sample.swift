// Sample.swift
// A small furnished sample house (living room, kitchen, bedroom) with example Home Assistant
// devices and saved dashboard views, plus a pretend scan of an office. These let you try
// editing, importing and exporting without scanning anything first.
// The entity IDs here are EXAMPLES; they will not exist in your Home Assistant.

import Foundation

public enum SampleHouse {

    /// Builds the sample project from scratch.
    public static func make() -> HouseProject {
        var p = HouseProject(name: "Sample House")
        let t = 0.114   // wall thickness, so neighbouring rooms sit exactly one wall apart

        // Rooms are placed so the living room's east wall backs onto the kitchen's west wall,
        // and its south wall backs onto the bedroom's north wall.
        let living = p.addRectangularRoom(name: "Living Room", center: Point2(0, 0), width: 5.2, depth: 4.2)
        let kitchen = p.addRectangularRoom(name: "Kitchen", center: Point2(2.6 + t + 1.8, 0), width: 3.6, depth: 4.2)
        let bedroom = p.addRectangularRoom(name: "Bedroom", center: Point2(-0.6, 2.1 + t + 1.8), width: 4.0, depth: 3.6)

        // addRectangularRoom creates walls in this order: 0 north, 1 east, 2 south, 3 west.
        func wallID(_ room: UUID, _ index: Int) -> UUID { p.room(room)!.walls[index].id }

        // --- Finishes ---
        let sage = RGBA(hex: 0xA8B8A0), mist = RGBA(hex: 0xC9D6DE), sand = RGBA(hex: 0xE4D8C8)
        p.updateWall(wallID(living, 3)) { $0.interiorColor = sage }             // one accent wall
        for i in 0..<4 { p.updateWall(wallID(kitchen, i)) { $0.interiorColor = mist } }
        for i in 0..<4 { p.updateWall(wallID(bedroom, i)) { $0.interiorColor = sand } }
        setFlooring(&p, living, Flooring(type: .wood, color: RGBA(hex: 0xC49A6C), scale: 1.2))
        setFlooring(&p, kitchen, Flooring(type: .tile, color: RGBA(hex: 0xD9DCDD), scale: 0.6))
        setFlooring(&p, bedroom, Flooring(type: .carpet, color: RGBA(hex: 0xCDBFAE), scale: 0.5))

        // --- Doors, windows, openings ---
        // Openings on the two shared walls are added once; addOpening mirrors them onto the neighbour.
        p.addOpening(Opening(kind: .opening, offset: 3.2, width: 1.5), toWall: wallID(living, 1))   // to kitchen
        p.addOpening(Opening(kind: .door, offset: 3.6), toWall: wallID(living, 2))                  // to bedroom
        p.addOpening(Opening(kind: .window, offset: 1.3, width: 1.4), toWall: wallID(living, 0))
        p.addOpening(Opening(kind: .door, offset: 4.4, width: 0.91), toWall: wallID(living, 0))     // front door
        p.addOpening(Opening(kind: .window, offset: 2.1, width: 1.6), toWall: wallID(living, 3))
        p.addOpening(Opening(kind: .window, offset: 1.5, width: 1.0, height: 1.0, sill: 1.1), toWall: wallID(kitchen, 0))
        p.addOpening(Opening(kind: .window, offset: 3.0, width: 1.2), toWall: wallID(kitchen, 1))
        p.addOpening(Opening(kind: .window, offset: 1.8, width: 1.4), toWall: wallID(bedroom, 3))
        p.addOpening(Opening(kind: .window, offset: 1.7, width: 1.2, height: 0.9, sill: 1.3), toWall: wallID(bedroom, 2))

        // --- Furniture ---
        // `facing` is the plan rotation: 0 = front faces "down the page" (+y), π/2 = faces left (−x),
        // −π/2 = faces right (+x), π = faces up (−y).
        @discardableResult
        func add(_ room: UUID, _ kind: String, _ x: Double, _ y: Double, facing: Double = 0,
                 elevation: Double = 0, name: String? = nil, color: RGBA? = nil) -> UUID {
            var f = FurnitureCatalog.make(kind, at: Point2(x, y), name: name)
            f.rotation = facing
            f.elevation = elevation
            if let color { f.color = color }
            p.addFurniture(f, toRoom: room)
            return f.id
        }
        let quarter = Double.pi / 2

        add(living, "rug", -0.75, 0, facing: quarter)
        add(living, "sofa", -2.1, 0, facing: -quarter)
        add(living, "coffeeTable", -0.8, 0, facing: quarter)
        add(living, "armchair", -0.5, -1.45, facing: 0.35)
        add(living, "tvStand", 2.36, -1.0, facing: quarter)
        add(living, "television", 2.38, -1.0, facing: quarter, elevation: 0.5)
        add(living, "bookshelf", 1.3, 1.92, facing: .pi)
        add(living, "plant", 0.45, 1.8)
        let floorLamp = add(living, "floorLamp", -2.3, 1.75)

        add(kitchen, "cabinet", -1.3, -1.78, name: "Base Cabinet")
        add(kitchen, "sink", -0.38, -1.78)
        add(kitchen, "dishwasher", 0.38, -1.78)
        add(kitchen, "stove", 1.08, -1.75)
        add(kitchen, "refrigerator", 1.4, -0.75, facing: quarter)
        add(kitchen, "roundTable", 0.1, 1.0)
        add(kitchen, "diningChair", 0.1, 0.25, facing: 0)
        add(kitchen, "diningChair", 0.1, 1.75, facing: .pi)
        add(kitchen, "diningChair", -0.65, 1.0, facing: -quarter)

        add(bedroom, "bed", 0.3, 0.73, facing: .pi)
        add(bedroom, "nightstand", -0.85, 1.57, facing: .pi)
        add(bedroom, "nightstand", 1.45, 1.57, facing: .pi)
        let bedsideLamp = add(bedroom, "tableLamp", -0.85, 1.57, elevation: 0.58, name: "Bedside Lamp")
        add(bedroom, "dresser", 1.73, -0.8, facing: quarter)
        add(bedroom, "armchair", -1.3, -0.9, facing: -0.6, color: RGBA(hex: 0x9FAE9A))

        // --- Home Assistant devices (example entity IDs) ---
        func device(_ name: String, _ entity: String, _ kind: DeviceKind, _ room: UUID, _ x: Double, _ y: Double,
                    height: Double? = nil, on furniture: UUID? = nil) {
            var d = Device(name: name, entityID: entity, kind: kind, roomID: room, position: Point2(x, y))
            if let height { d.height = height }
            d.furnitureID = furniture
            p.devices.append(d)
        }
        device("Living Room Ceiling", "light.living_room_ceiling", .ceilingLight, living, 0.3, 0)
        device("Floor Lamp", "light.living_room_floor_lamp", .lamp, living, -2.3, 1.75, on: floorLamp)
        device("TV Plug", "switch.living_room_tv_plug", .plug, living, 2.45, -1.9, height: 0.35)
        device("Kitchen Ceiling", "light.kitchen_ceiling", .ceilingLight, kitchen, 0, 0.2)
        device("Coffee Maker", "switch.kitchen_coffee_maker", .plug, kitchen, -1.3, -1.8, height: 1.05)
        device("Bedroom Ceiling", "light.bedroom_ceiling", .ceilingLight, bedroom, 0, -0.3)
        device("Bedside Lamp", "light.bedroom_bedside_lamp", .lamp, bedroom, -0.85, 1.57, on: bedsideLamp)
        device("Thermostat", "climate.living_room", .thermostat, living, -2.5, -1.4)
        device("Front Door Lock", "lock.front_door", .lock, living, 1.8, -1.95)
        device("Kitchen Motion", "binary_sensor.kitchen_motion", .motionSensor, kitchen, 1.6, 1.9)

        // --- Zones: areas of floor that glow on the dashboard while their entity is on ---
        func zone(_ name: String, _ entity: String, _ room: UUID, _ color: RGBA, _ corners: [Point2]) {
            guard let path = p.roomPath(room) else { return }
            var z = Zone(name: name, points: corners)
            z.entityID = entity; z.color = color
            p.floors[path.floor].rooms[path.room].zoneList.append(z)
        }
        zone("Lamp Glow", "light.living_room_floor_lamp", living, RGBA(hex: 0xFFC53D),
             [Point2(-2.55, 0.75), Point2(-1.3, 0.75), Point2(-0.9, 1.35), Point2(-0.9, 2.05), Point2(-2.55, 2.05)])
        zone("Kitchen Motion Area", "binary_sensor.kitchen_motion", kitchen, RGBA(hex: 0x5CC8FF),
             [Point2(-1.7, -1.3), Point2(1.0, -1.3), Point2(1.0, 0.1), Point2(1.7, 0.1), Point2(1.7, 2.0), Point2(-1.7, 2.0)])

        // --- Saved dashboard views ---
        var house = SavedView(name: "Whole House", scope: .wholeHouse, mode: .dollhouse3D)
        house.yawDegrees = 25; house.pitchDegrees = 58
        let plan = SavedView(name: "Floor Plan", scope: .wholeHouse, mode: .plan2D)
        var livingView = SavedView(name: "Living Room", scope: .room(living), mode: .dollhouse3D)
        livingView.yawDegrees = 20; livingView.imageWidth = 1280; livingView.imageHeight = 1100
        var kitchenView = SavedView(name: "Kitchen", scope: .room(kitchen), mode: .dollhouse3D)
        kitchenView.yawDegrees = 30; kitchenView.imageWidth = 1280; kitchenView.imageHeight = 1100
        var bedroomView = SavedView(name: "Bedroom", scope: .room(bedroom), mode: .dollhouse3D)
        bedroomView.yawDegrees = -25; bedroomView.imageWidth = 1280; bedroomView.imageHeight = 1100
        p.views = [house, plan, livingView, kitchenView, bedroomView]
        return p
    }

    private static func setFlooring(_ p: inout HouseProject, _ roomID: UUID, _ flooring: Flooring) {
        guard let path = p.roomPath(roomID) else { return }
        p.floors[path.floor].rooms[path.room].flooring = flooring
    }

    /// A made-up scan of a small office, shaped exactly like the data the iPhone app produces.
    /// One wall is deliberately a few centimetres off, the way real scans are, so the importer's
    /// corner clean-up and the "correct a dimension" workflow have something to do.
    public static func makeScan() -> ScanBundle {
        var bundle = ScanBundle(name: "Sample Scan — Office")
        bundle.deviceModel = "simulated (not a real LiDAR scan)"
        var room = ScanRoom(name: "Office")
        let h = 2.44, w = 3.2, d = 3.0

        /// A wall running from a to b on the plan.
        func wall(_ a: Point2, _ b: Point2) -> ScanSurface {
            let mid = (a + b) * 0.5, dir = b - a
            return ScanSurface(category: .wall, dimensions: [dir.length, h, 0],
                               transform: scanTransform(planCenter: mid, centerHeight: h / 2, planAngle: atan2(dir.y, dir.x)))
        }
        let north = wall(Point2(0, 0), Point2(w, 0))
        let east = wall(Point2(w + 0.03, 0.02), Point2(w, d))        // slightly off, like a real scan
        let south = wall(Point2(w, d), Point2(0, d))
        let west = wall(Point2(0, d), Point2(0, 0))
        room.surfaces = [north, east, south, west]
        room.surfaces.append(ScanSurface(category: .door, dimensions: [0.81, 2.03, 0],
                                         transform: scanTransform(planCenter: Point2(0, 2.2), centerHeight: 1.015, planAngle: -.pi / 2),
                                         parentID: west.id))
        room.surfaces.append(ScanSurface(category: .window, dimensions: [1.2, 1.2, 0],
                                         transform: scanTransform(planCenter: Point2(1.6, 0), centerHeight: 1.5, planAngle: 0),
                                         parentID: north.id))
        room.objects = [
            ScanObject(category: "table", attributes: ["unidentified", "rectangular"], dimensions: [1.4, 0.75, 0.7],
                       transform: scanTransform(planCenter: Point2(1.6, 0.45), centerHeight: 0.375, planAngle: 0)),
            ScanObject(category: "chair", attributes: ["swivel", "star", "existing", "existing"], dimensions: [0.6, 1.0, 0.6],
                       transform: scanTransform(planCenter: Point2(1.6, 1.15), centerHeight: 0.5, planAngle: .pi)),
            ScanObject(category: "storage", attributes: ["shelf"], confidence: .medium, dimensions: [0.9, 1.9, 0.32],
                       transform: scanTransform(planCenter: Point2(3.02, 2.2), centerHeight: 0.95, planAngle: .pi / 2)),
        ]
        bundle.rooms = [room]
        return bundle
    }
}
