import XCTest
@testable import MapperCore

final class StructureDashboardTests: XCTestCase {
    func testBuildingPlanRetainsArchitecture() throws {
        var p = HouseProject(name: "Structure")
        let room = p.addRectangularRoom(name: "Landing", center: .zero, width: 6, depth: 4)
        for kind in ["stairs", "columnSquare", "beam", "railing", "desk", "sofa", "nicheShelf"] {
            _ = p.addFurniture(FurnitureCatalog.make(kind, at: .zero), toRoom: room)
        }
        _ = p.addOpening(Opening(kind: .door, offset: 2), toWall: p.allRooms[0].walls[0].id)
        p.floors[0].rooms[0].zones = [Zone(name: "Desk", points: [])]
        p.devices = [Device(name: "Lamp", entityID: "light.lamp", kind: .lamp, roomID: room, position: .zero)]
        let before = p
        let plan = p.structurePlan
        XCTAssertEqual(plan.allRooms[0].furniture.map(\.kind), ["stairs", "columnSquare", "beam", "railing"])
        XCTAssertEqual(plan.allRooms[0].walls, p.allRooms[0].walls)
        XCTAssertTrue(plan.devices.isEmpty && plan.allRooms[0].zoneList.isEmpty)
        XCTAssertEqual(p, before)
    }

    func testDashboardChecks() {
        var p = HouseProject(name: "Checks")
        let room = p.addRectangularRoom(name: "Den", center: .zero, width: 6, depth: 4)
        var view = SavedView(name: "Plan", scope: .wholeHouse, mode: .plan2D)
        let a = Device(name: "Fan", entityID: "fan.den", kind: .fan, roomID: room, position: .zero)
        let b = Device(name: "Lamp", entityID: "light.den", kind: .lamp, roomID: room, position: .zero)
        p.devices = [a, b]
        view.controlOffsets = [a.id: .zero, b.id: .zero]
        let offline = p.dashboardChecks(views: [view], textures: [:], states: nil)
        XCTAssertEqual(offline.map(\.kind), [.overlap])
        p.floors[0].rooms[0].flooring.type = .image
        p.floors[0].rooms[0].zones = [Zone(name: "Missing link", points: [])]
        let checked = p.dashboardChecks(views: [view], textures: [:], states: ["fan.den": "unavailable"])
        XCTAssertEqual(checked.filter { $0.kind == .link }.count, 2)
        XCTAssertEqual(checked.filter { $0.kind == .asset }.count, 1)
        XCTAssertEqual(checked.filter { $0.kind == .unavailable }.count, 1)
        view.scope = .floor(UUID())
        XCTAssertEqual(p.dashboardChecks(views: [view], textures: [:], states: nil).map(\.kind), [.view])
    }

    func testMotionFilesAndActions() throws {
        var p = HouseProject(name: "Workshop")
        let room = p.addRectangularRoom(name: "Shop", center: .zero, width: 6, depth: 5)
        let view = SavedView(name: "Shop", scope: .wholeHouse, mode: .plan2D)
        for (kind, id) in [(DeviceKind.fan, "fan.shop"), (.garageDoor, "cover.garage"), (.blind, "cover.shade"), (.lamp, "light.shop")] {
            p.devices.append(Device(name: kind.label, entityID: id, kind: kind, roomID: room, position: .zero))
        }
        let controls = p.controlPlacements(for: view)
        let export = ExportedView(view: view, imageFileName: "shop.jpg", imageHash: "a", controls: controls, roomLabels: [])
        let files = HAExporter.files(project: p, views: [export])
        let yaml = try XCTUnwrap(files.textFiles["dashboard.yaml"])
        for motion in DashboardMotion.allCases {
            XCTAssertTrue(yaml.contains(motion.filename))
            let svg = try XCTUnwrap(files.textFiles[HAExporter.imageFolder(for: p) + "/" + motion.filename])
            XCTAssertTrue(svg.contains("prefers-reduced-motion"))
        }
        let garage = try XCTUnwrap(controls.first { $0.kind == .garageDoor })
        XCTAssertEqual(garage.action(locksToggleOnTap: false), "more-info")
        XCTAssertTrue(garage.kind.isActiveState("open"))
        XCTAssertFalse(garage.kind.isActiveState("closed"))
        XCTAssertTrue(yaml.contains("pointer-events: none"))
        if let folder = ProcessInfo.processInfo.environment["MAPPER_MOTION_SAMPLE"] {
            for (name, text) in files.textFiles {
                let url = URL(fileURLWithPath: folder).appendingPathComponent(name)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try text.write(to: url, atomically: true, encoding: .utf8)
            }
        }
    }
}
