// WorkflowTests.swift
// One test that walks the whole pipeline in order, the way a person would use the apps:
// import a scan → correct it → decorate → map devices → save & reopen → export → edit → re-export.
//
// What this does NOT cover (it cannot, from an automated test on a Mac):
//   • real LiDAR scanning — the scan here is the built-in simulated office;
//   • a real Home Assistant showing the dashboard and switching real devices.
// Those are listed as manual checks in docs/TESTING.md.

import XCTest
import MapperCore
@testable import MapperRender

final class WorkflowTests: XCTestCase {

    func testFullWorkflowFromScanToReExport() throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("mapper-workflow-\(UUID().uuidString)")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        // ── 1. Import structured scan data (through the real file format) ─────────────────────
        let scanFile = work.appendingPathComponent("office.mapperscan")
        try ScanImporter.encode(SampleHouse.makeScan()).write(to: scanFile)
        let scanData = try Data(contentsOf: scanFile)
        var project = HouseProject(name: "Workflow House")
        let report = project.importScan(try ScanImporter.decode(scanData), originalFileName: "office.mapperscan")
        XCTAssertEqual(report.roomsImported, 1)
        let roomID = project.floors[0].rooms[0].id
        XCTAssertEqual(project.floors[0].rooms[0].furniture.count, 3)

        // A second, hand-drawn room next to it — scanned and drawn rooms use the same tools.
        let hall = project.addRectangularRoom(name: "Hall", center: Point2(6, 1.5), width: 2, depth: 3)
        let hallPath = try XCTUnwrap(project.roomPath(hall))
        project.floors[hallPath.floor].rooms[hallPath.room].origin =
            project.floors[hallPath.floor].rooms[hallPath.room].origin + project.snapAdjustment(forRoom: hall, tolerance: 5)
        XCTAssertEqual(project.floors[0].sharedWalls().count, 1, "the drawn hall snapped flush against the scanned office")

        // ── 2. Correct a dimension and reposition furniture ───────────────────────────────────
        let north = try XCTUnwrap(project.room(roomID)?.walls.first)
        project.setWallLength(north.id, to: 3.3)        // the tape measure says 3.30 m, the scan said 3.2
        XCTAssertEqual(try XCTUnwrap(project.wall(north.id)).length, 3.3, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(project.room(roomID)).floorPolygon.count, 4, "still a closed room")
        let desk = try XCTUnwrap(project.room(roomID)?.furniture.first { $0.kind == "diningTable" })
        project.replaceFurniture(desk.id, withKind: "desk", keepSize: true)       // scanned "table" → a proper desk
        project.updateFurniture(desk.id) { $0.position = $0.position + Point2(0.25, 0.1); $0.rotation = .pi }
        XCTAssertEqual(try XCTUnwrap(project.furniture(desk.id)).scanObjectID, desk.scanObjectID, "still traceable to the scan")

        // ── 3. Change a wall colour and the flooring ──────────────────────────────────────────
        project.updateWall(north.id) { $0.interiorColor = RGBA(hex: 0x8FA3B5) }
        let roomPath = try XCTUnwrap(project.roomPath(roomID))
        project.floors[roomPath.floor].rooms[roomPath.room].flooring = Flooring(type: .concrete, color: RGBA(hex: 0x9AA0A6), scale: 0.8, rotationDegrees: 45)

        // ── 4. Assign Home Assistant entities ─────────────────────────────────────────────────
        let lamp = FurnitureCatalog.make("tableLamp", at: desk.position + Point2(0.6, 0.1))
        project.addFurniture(lamp, toRoom: roomID)
        var deskLamp = Device(name: "Desk Lamp", entityID: "light.office_desk_lamp", kind: .lamp, roomID: roomID, position: .zero)
        deskLamp.furnitureID = lamp.id
        let ceiling = Device(name: "Office Ceiling", entityID: "light.office_ceiling", kind: .ceilingLight, roomID: roomID, position: .zero)
        let hallSwitch = Device(name: "Hall Plug", entityID: "switch.hall_plug", kind: .plug, roomID: hall, position: Point2(0.5, 0.5))
        project.devices = [deskLamp, ceiling, hallSwitch]
        XCTAssertTrue(project.deviceWarnings().isEmpty)

        var houseView = SavedView(name: "Whole House", scope: .wholeHouse, mode: .dollhouse3D)
        houseView.imageWidth = 800; houseView.imageHeight = 600
        var officeView = SavedView(name: "Office", scope: .room(roomID), mode: .plan2D)
        officeView.imageWidth = 640; officeView.imageHeight = 640
        officeView.controlOffsets[ceiling.id] = Point2(0.05, -0.02)      // a manual nudge
        project.views = [houseView, officeView]

        // ── 5. Save and reopen without losing edits or mappings ───────────────────────────────
        let projectURL = work.appendingPathComponent("Workflow House.mapperhouse")
        try ProjectPackage(project: project, scans: ["office.mapperscan": scanData]).write(to: projectURL)
        let reopened = try ProjectPackage.read(from: projectURL)
        XCTAssertEqual(reopened.project, project)
        XCTAssertEqual(reopened.scans["office.mapperscan"], scanData, "the original scan travels with the project")
        project = reopened.project

        // ── 6. Export a room view and a whole-house view ──────────────────────────────────────
        let exportURL = work.appendingPathComponent("export")
        let first = try ViewRenderer.writeExport(project: project, textures: reopened.textures, views: project.views, to: exportURL)
        let yaml1 = try String(contentsOf: exportURL.appendingPathComponent("dashboard.yaml"), encoding: .utf8)
        XCTAssertTrue(fm.fileExists(atPath: exportURL.appendingPathComponent("www/mapper/workflow-house/whole-house.jpg").path))
        XCTAssertTrue(fm.fileExists(atPath: exportURL.appendingPathComponent("www/mapper/workflow-house/office.jpg").path))
        let office1 = try XCTUnwrap(first.views.first { $0.name == "Office" })
        XCTAssertEqual(Set(office1.controls.map(\.entityID)), ["light.office_desk_lamp", "light.office_ceiling"], "only the office's devices")
        XCTAssertEqual(Set(try XCTUnwrap(first.views.first { $0.name == "Whole House" }).controls.map(\.entityID)),
                       ["light.office_desk_lamp", "light.office_ceiling", "switch.hall_plug"])
        XCTAssertTrue(yaml1.contains("entity: switch.hall_plug"))
        XCTAssertFalse(fm.fileExists(atPath: projectURL.appendingPathComponent("export").path), "exports stay out of the project folder")

        // ── 7 & 8 need a running Home Assistant: see docs/TESTING.md ──────────────────────────

        // ── 9. Modify the project and re-export, preserving mappings ──────────────────────────
        project.updateFurniture(lamp.id) { $0.position = $0.position + Point2(-0.8, 0.9) }      // move the lamp
        project.updateWall(north.id) { $0.interiorColor = RGBA(hex: 0xD8B4A0) }                 // repaint
        let second = try ViewRenderer.writeExport(project: project, textures: [:], views: project.views, to: exportURL)
        let office2 = try XCTUnwrap(second.views.first { $0.name == "Office" })

        XCTAssertEqual(office2.controls.map(\.entityID).sorted(), office1.controls.map(\.entityID).sorted(), "mappings preserved")
        XCTAssertEqual(office2.controls.map(\.deviceID).sorted { $0.uuidString < $1.uuidString },
                       office1.controls.map(\.deviceID).sorted { $0.uuidString < $1.uuidString }, "same device ids")
        let lampBefore = try XCTUnwrap(office1.controls.first { $0.entityID == "light.office_desk_lamp" })
        let lampAfter = try XCTUnwrap(office2.controls.first { $0.entityID == "light.office_desk_lamp" })
        XCTAssertNotEqual(lampBefore.x, lampAfter.x, "the lamp's control moved with the lamp")
        let ceilingBefore = try XCTUnwrap(office1.controls.first { $0.entityID == "light.office_ceiling" })
        let ceilingAfter = try XCTUnwrap(office2.controls.first { $0.entityID == "light.office_ceiling" })
        XCTAssertEqual(ceilingBefore.x, ceilingAfter.x, accuracy: 1e-9, "the nudged ceiling control stayed put")
        XCTAssertNotEqual(office1.imageHash, office2.imageHash, "new picture → new cache fingerprint")
        XCTAssertEqual(office1.imageFileName, office2.imageFileName, "same file name → replaces the old picture in place")
        let yaml2 = try String(contentsOf: exportURL.appendingPathComponent("dashboard.yaml"), encoding: .utf8)
        XCTAssertTrue(yaml2.contains("office.jpg?v=\(office2.imageHash)"))
        XCTAssertFalse(yaml2.contains("office.jpg?v=\(office1.imageHash)"))
    }
}
