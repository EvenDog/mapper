// WorkflowTests.swift
// One test that walks the whole pipeline in order, the way a person would use the apps:
// import a scan → correct it → decorate → map devices → save & reopen → export → edit → re-export.
//
// What this does NOT cover (it cannot, from an automated test on a Mac):
//   • real LiDAR scanning — the scan here is the built-in simulated office;
//   • a real Home Assistant showing the dashboard and switching real devices.
// Those are listed as manual checks in docs/TESTING.md.

import XCTest
import ImageIO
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

    /// A zone linked to an entity becomes a see-through glow picture in the export, referenced from the dashboard.
    func testExportWritesAGlowPictureForEachLinkedZone() throws {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("mapper-zones-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: folder) }
        var project = HouseProject(name: "Zones")
        let roomID = project.addRectangularRoom(name: "Den", center: Point2(2, 1.5), width: 4, depth: 3)
        let zoneID = try XCTUnwrap(project.addZone(corners: [Point2(1, 1), Point2(3, 1), Point2(3, 2), Point2(1, 2)]))
        project.updateZone(zoneID) { $0.entityID = "binary_sensor.den_motion" }
        project.addZone(corners: [Point2(0.2, 0.2), Point2(0.8, 0.2), Point2(0.8, 0.8)])      // not linked: no picture
        project.views = [SavedView(name: "Den", scope: .room(roomID), mode: .plan2D),
                         SavedView(name: "Den 3D", scope: .room(roomID), mode: .dollhouse3D)]

        let manifest = try ViewRenderer.writeExport(project: project, textures: [:], views: project.views, to: folder)
        let yaml = try String(contentsOf: folder.appendingPathComponent("dashboard.yaml"), encoding: .utf8)
        for view in manifest.views {
            XCTAssertEqual(view.zones.count, 1, view.name)
            let zone = view.zones[0]
            XCTAssertTrue(yaml.contains("\(zone.imageFileName)?v=\(zone.imageHash)"))
            let file = folder.appendingPathComponent("www/mapper/zones/\(zone.imageFileName)")
            let source = try XCTUnwrap(CGImageSourceCreateWithURL(file as CFURL, nil))
            let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            // The picture is cropped to the zone: its width matches the fraction written in the dashboard.
            XCTAssertEqual(Double(image.width) / Double(view.imageWidth), zone.width, accuracy: 0.002)
            XCTAssertTrue(image.alphaInfo != .none && image.alphaInfo != .noneSkipLast, "must keep see-through areas")
        }
        // In the flat plan view the zone is a rectangle, so its glow is centred on the zone's middle (2, 1.5).
        let plan = try XCTUnwrap(manifest.views.first { $0.name == "Den" })
        let proj = try XCTUnwrap(project.projection(for: project.views[0]))
        let middle = try XCTUnwrap(proj.normalized(for: Point3(2, 0, 1.5)))
        XCTAssertEqual(plan.zones[0].x, middle.x, accuracy: 0.002)
        XCTAssertEqual(plan.zones[0].y, middle.y, accuracy: 0.002)
    }
}

final class PlanSheetTests: XCTestCase {

    /// A 6 m × 4 m room. A printed plan covers the walls' thickness too, plus a 0.6 m border, so the
    /// drawing is about 7.43 m × 5.43 m.
    private func oneRoomHouse(units: UnitSystem) -> HouseProject {
        var project = HouseProject(name: "Sheet Test")
        project.units = units
        project.addRectangularRoom(name: "Den", center: .zero, width: 6, depth: 4)
        return project
    }

    func testBestScaleIsTheLargestRulerScaleThatFitsOnOnePage() throws {
        var options = SheetOptions()
        options.paper = .letter
        let layout = try XCTUnwrap(PlanSheet.layout(project: oneRoomHouse(units: .imperial), options: options))
        // 7.43 m is 292 in. On a landscape Letter page (10 in × 6.9 in usable), 3/8" = 1' (÷32 → 9.1 in × 6.7 in) is the largest ruler scale that fits.
        XCTAssertEqual(layout.pageSize.width, 792, "a wide plan turns the page sideways")
        XCTAssertEqual(layout.scale.label, "3/8\" = 1'")
        XCTAssertEqual(layout.pageCount, 1)
        // At that scale one foot of house is 3/8 inch = 27 points of paper.
        XCTAssertEqual(layout.pointsPerMetre * LengthFormatter.metresPerFoot, 27, accuracy: 1e-6)
        // And the plan really does fit inside the usable part of the page.
        XCTAssertLessThanOrEqual(layout.content.width * layout.pointsPerMetre, layout.drawable.width)
        XCTAssertLessThanOrEqual(layout.content.height * layout.pointsPerMetre, layout.drawable.height)

        let metric = try XCTUnwrap(PlanSheet.layout(project: oneRoomHouse(units: .metric), options: options))
        XCTAssertEqual(metric.scale.label, "1:50")
        // 1:50 → a 6 m wall is 12 cm of paper.
        XCTAssertEqual(6 * metric.pointsPerMetre / 72 * 2.54, 12, accuracy: 1e-6)
    }

    func testOrientationAndFitToPage() throws {
        var options = SheetOptions()
        options.orientation = .portrait
        options.scaleMode = .fitToPage
        let layout = try XCTUnwrap(PlanSheet.layout(project: oneRoomHouse(units: .metric), options: options))
        XCTAssertEqual(layout.pageSize.width, 612)
        // Fit means the plan exactly fills the width of the usable area (540 points).
        XCTAssertEqual(layout.content.width * layout.pointsPerMetre, 540, accuracy: 1e-6)
        XCTAssertEqual(layout.scale.label, "1:39", "7.43 m across 7.5 in of paper")

        // No title strip leaves more room for the plan.
        options.orientation = .landscape; options.showTitleStrip = false
        let taller = try XCTUnwrap(PlanSheet.layout(project: oneRoomHouse(units: .metric), options: options))
        XCTAssertEqual(taller.drawable.height, 612 - 72)

        // A floor with nothing on it has no drawing.
        XCTAssertNil(PlanSheet.layout(project: HouseProject(name: "Empty"), options: options))
    }

    func testAFixedScaleSpreadsOverPages() throws {
        var options = SheetOptions()
        options.paper = .letter; options.orientation = .portrait
        options.scaleMode = .fixed(24)          // 1/2" = 1': the plan is 12.2 in × 8.9 in
        let layout = try XCTUnwrap(PlanSheet.layout(project: oneRoomHouse(units: .imperial), options: options))
        XCTAssertEqual(layout.scale.label, "1/2\" = 1'")
        XCTAssertEqual(layout.columns, 2, "12.2 in across needs two 7.5 in pages")
        XCTAssertEqual(layout.rows, 1, "8.9 in fits in the 9.4 in of height")
        // The PDF has one page per sheet.
        let pdf = try XCTUnwrap(PlanSheet.pdfData(project: oneRoomHouse(units: .imperial), textures: [:], options: options))
        let document = try XCTUnwrap(CGPDFDocument(CGDataProvider(data: pdf as CFData)!))
        XCTAssertEqual(document.numberOfPages, 2)
        XCTAssertEqual(document.page(at: 1)?.getBoxRect(.mediaBox).size, CGSize(width: 612, height: 792))
    }

    func testThePagePictureShowsThePlanAndOnlyTheChosenLayers() throws {
        var project = SampleHouse.make()
        project.addLabel("NOTE", at: Point2(0, 0))
        var options = SheetOptions()
        let layout = try XCTUnwrap(PlanSheet.layout(project: project, options: options))
        func picture(_ options: SheetOptions) throws -> Data {
            let image = try XCTUnwrap(PlanSheet.image(page: 0, layout: layout, project: project, textures: [:], options: options, pixelsPerPoint: 1))
            XCTAssertEqual(image.width, Int(layout.pageSize.width))
            return try XCTUnwrap(pngData(from: image))
        }
        let full = try picture(options)
        // Switching a layer off changes the picture (so each switch really reaches the drawing).
        for change: (inout SheetOptions) -> Void in [{ $0.showFurniture = false }, { $0.showAnnotations = false }, { $0.showWallLengths = false },
                                                     { $0.showRoomLabels = false }, { $0.showDevices = true }, { $0.showTitleStrip = false }] {
            var changed = options; change(&changed)
            XCTAssertNotEqual(try picture(changed), full)
        }
        options.showGrid = false
        XCTAssertEqual(try picture(options), full, "the same options give the same picture")
    }

    func testThePNGKeepsTheScale() throws {
        var options = SheetOptions()
        options.showTitleStrip = false
        let project = oneRoomHouse(units: .metric)                 // 1:50 on Letter
        let data = try XCTUnwrap(PlanSheet.pngData(project: project, textures: [:], options: options, dotsPerInch: 100))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        // At 1:50 the drawing's width in inches is its width in metres ÷ 50 ÷ 0.0254; add a half-inch margin each side, at 100 pixels an inch.
        let content = try XCTUnwrap(PlanSheet.layout(project: project, options: options)).content
        XCTAssertEqual(content.width, 7.43, accuracy: 0.05)
        XCTAssertEqual(Double(image.width), (content.width / 50 / 0.0254 + 1) * 100, accuracy: 1)
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        XCTAssertEqual(try XCTUnwrap(properties[kCGImagePropertyDPIWidth] as? Double), 100, accuracy: 0.5)
    }

    func testDashboardPicturesLeaveAnnotationsOut() throws {
        var project = SampleHouse.make()
        let view = try XCTUnwrap(project.views.first { $0.mode == .plan2D })
        let before = try XCTUnwrap(jpegData(from: ViewRenderer.image(project: project, textures: [:], view: view)))
        project.addLabel("PRIVATE NOTE", at: Point2(0, 0))
        project.addDimension(from: Point2(-1, 0), to: Point2(2, 0))
        let after = try XCTUnwrap(jpegData(from: ViewRenderer.image(project: project, textures: [:], view: view)))
        XCTAssertEqual(before, after)
    }
}
