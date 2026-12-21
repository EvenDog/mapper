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
import SceneKit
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

final class OpeningRenderTests: XCTestCase {

    /// A room with one opening in its first wall, and that wall's id.
    private func room(with opening: Opening) -> (HouseProject, UUID) {
        var project = HouseProject(name: "Opening")
        let roomID = project.addRectangularRoom(name: "", center: .zero, width: 6, depth: 4)
        let wallID = project.room(roomID)!.walls[0].id
        project.addOpening(opening, toWall: wallID)
        return (project, wallID)
    }

    private func planPicture(_ project: HouseProject) throws -> Data {
        var view = SavedView(name: "plan", scope: .wholeHouse, mode: .plan2D)
        view.imageWidth = 600; view.imageHeight = 420; view.showRoomLabels = false
        return try XCTUnwrap(pngData(from: ViewRenderer.image(project: project, textures: [:], view: view)))
    }

    private func wallNode(_ project: HouseProject, _ wallID: UUID) throws -> SCNNode {
        let scene = SceneBuilder.scene(project: project, textures: [:], options: SceneOptions())
        return try XCTUnwrap(scene.rootNode.childNode(withName: "wall:\(wallID.uuidString)", recursively: true))
    }

    func testEveryStyleHasItsOwnPlanSymbolAndBuildsIn3D() throws {
        var pictures: [OpeningStyle: Data] = [:]
        for style in OpeningStyle.allCases where style != .archway {
            // The same hole for every style, so only the symbol differs.
            let (project, wallID) = room(with: Opening(kind: style.kind, style: style, offset: 3, width: 1.6, height: 1.2, sill: 0.6))
            pictures[style] = try planPicture(project)
            XCTAssertGreaterThan(try wallNode(project, wallID).childNodes.count, 3, "\(style) should add parts to its wall")
        }
        // Styles that are meant to look the same on a plan: a garage door is a garage door at any width,
        // an entry door is a hinged door (its sidelights are a separate detail), and a round or
        // half-round window is a fixed pane seen from above.
        let twins: [OpeningStyle: OpeningStyle] = [.garageDouble: .garage, .entry: .hinged, .round: .fixed, .halfRound: .fixed]
        let styles = Array(pictures.keys)
        for (i, a) in styles.enumerated() {
            for b in styles[(i + 1)...] where twins[a] != b && twins[b] != a && !(twins[a] != nil && twins[a] == twins[b]) {
                XCTAssertNotEqual(pictures[a], pictures[b], "\(a) and \(b) draw the same plan symbol")
            }
        }
    }

    func testSidelightsShowOnThePlan() throws {
        var door = Opening(kind: .door, style: .hinged, offset: 3, width: 1.5)
        let plain = try planPicture(room(with: door).0)
        door.sidelights = .both
        XCTAssertNotEqual(try planPicture(room(with: door).0), plain)
    }

    func testShapesAndDetailsChangeThe3DWall() throws {
        /// How many parts the wall is built from, and how many of them are curved (not plain boxes).
        func parts(_ opening: Opening) throws -> (all: Int, curved: Int) {
            let (project, wallID) = room(with: opening)
            let nodes = try wallNode(project, wallID).childNodes
            return (nodes.count, nodes.filter { !($0.geometry is SCNBox) }.count)
        }
        var window = Opening(kind: .window, style: .fixed, offset: 3)
        let square = try parts(window)
        XCTAssertEqual(square.curved, 0, "a square window needs only boxes")
        window.topShape = .round
        XCTAssertGreaterThan(try parts(window).curved, 0, "an arched top is cut out of the wall with curved pieces")
        window.topShape = nil; window.grille = .grid
        XCTAssertGreaterThan(try parts(window).all, square.all, "glass bars are extra parts")

        var door = Opening(kind: .door, style: .hinged, offset: 3)
        let plainDoor = try parts(door)
        door.setTransom(true)
        let withTransom = try parts(door)
        XCTAssertGreaterThan(withTransom.all, plainDoor.all)
        door.setSidelights(.both)
        XCTAssertGreaterThan(try parts(door).all, withTransom.all)

        XCTAssertGreaterThan(try parts(Opening(kind: .window, style: .round, offset: 3)).curved, 0)
        // A bay window adds a seat, a roof, and a pane, two rails and posts for each of its three sides.
        XCTAssertGreaterThan(try parts(Opening(kind: .window, style: .bay, offset: 3)).all, square.all + 5)
    }

    func testABayWindowReachesOutsideTheWall() throws {
        let (project, wallID) = room(with: Opening(kind: .window, style: .bay, offset: 3))
        let (flatProject, flatWallID) = room(with: Opening(kind: .window, style: .fixed, offset: 3))
        /// How much room a wall takes up front to back (it runs left to right, along x).
        func depth(_ node: SCNNode) -> Double { let (low, high) = node.boundingBox; return Double(high.z - low.z) }
        let flat = depth(try wallNode(flatProject, flatWallID)), bay = depth(try wallNode(project, wallID))
        // A flat window stays inside the wall's thickness; a bay stands 0.45 m out from it.
        XCTAssertLessThan(flat, 0.3)
        XCTAssertEqual(bay - flat, 0.45, accuracy: 0.06)
    }
}

final class LibraryRenderTests: XCTestCase {

    private func plan(_ project: HouseProject, floor: Int = 0) throws -> Data {
        var view = SavedView(name: "plan", scope: project.scope(forFloor: floor), mode: .plan2D)
        view.imageWidth = 600; view.imageHeight = 420; view.showRoomLabels = false
        return try XCTUnwrap(pngData(from: ViewRenderer.image(project: project, textures: [:], view: view)))
    }

    func testStairsShowAsAStairwellOnTheFloorAbove() throws {
        var project = HouseProject(name: "Stairs")
        let hall = project.addRectangularRoom(name: "Hall", center: .zero, width: 5, depth: 5)
        project.addFloor(name: "Upstairs", copyingLayoutOf: 0)
        let emptyUpstairs = try plan(project, floor: 1)
        // A few low steps downstairs don't reach the next floor, so upstairs is unchanged...
        project.addFurniture(FurnitureCatalog.make("steps", at: Point2(-1, 0)), toRoom: hall)
        XCTAssertEqual(try plan(project, floor: 1), emptyUpstairs)
        // ...but a full staircase shows upstairs as an opening.
        project.addFurniture(FurnitureCatalog.make("stairsU", at: Point2(1, 0)), toRoom: hall)
        XCTAssertNotEqual(try plan(project, floor: 1), emptyUpstairs)
    }

    func testEveryNewPieceDrawsOnThePlanAndBuildsIn3D() throws {
        for entry in FurnitureCatalog.all {
            var project = HouseProject(name: "Piece")
            let roomID = project.addRectangularRoom(name: "", center: .zero, width: 12, depth: 12)
            let empty = try plan(project)
            let piece = FurnitureCatalog.make(entry.id, at: .zero)
            project.addFurniture(piece, toRoom: roomID)
            XCTAssertNotEqual(try plan(project), empty, "\(entry.id) is invisible on the plan")
            let scene = SceneBuilder.scene(project: project, textures: [:], options: SceneOptions())
            let node = try XCTUnwrap(scene.rootNode.childNode(withName: "furniture:\(piece.id.uuidString)", recursively: true), entry.id)
            // Box-and-cylinder pieces make one 3D shape per part; mesh pieces (the Kenney kit) one per colour.
            let expected = entry.mesh.isEmpty ? entry.parts(for: piece).count : entry.mesh.count
            XCTAssertEqual(node.childNodes.count, expected, entry.id)
            XCTAssertEqual(Double(node.position.y), entry.elevation, accuracy: 1e-6, "\(entry.id) starts at its own height")
        }
    }

    func testACurvedWallDrawsOnThePlanAndBuildsIn3D() throws {
        var project = HouseProject(name: "Curve")
        let roomID = project.addRectangularRoom(name: "", center: .zero, width: 6, depth: 4)
        let wallID = project.room(roomID)!.walls[0].id
        let straightPlan = try plan(project)
        func wallPieces(_ project: HouseProject) -> [SCNNode] {
            SceneBuilder.scene(project: project, textures: [:], options: SceneOptions()).rootNode
                .childNodes { node, _ in node.name == "wall:\(wallID.uuidString)" && node.geometry == nil }
        }
        XCTAssertEqual(wallPieces(project).count, 1)

        XCTAssertTrue(project.curveWall(wallID, bulge: 0.8))
        XCTAssertNotEqual(try plan(project), straightPlan)
        let curvedPlan = try plan(project)
        // In 3D the curve is one piece of wall per facet, each named after the wall so a click selects it.
        let facets = project.wall(wallID)!.facets()
        XCTAssertEqual(wallPieces(project).count, facets.count)

        // A window in the curve: one more facet boundary, glass in 3D, and a different plan.
        var window = Opening(kind: .window, offset: project.wall(wallID)!.length / 2); window.width = 1.2
        project.addOpening(window, toWall: wallID)
        XCTAssertNotEqual(try plan(project), curvedPlan)
        let glassBefore = wallPieces(project).flatMap(\.childNodes).count
        XCTAssertGreaterThan(glassBefore, facets.count * 2, "wall slabs plus the window's frame and glass")
    }
}

final class FlatSpotRenderTests: XCTestCase {

    private func plan(_ project: HouseProject) throws -> Data {
        var view = SavedView(name: "plan", scope: .wholeHouse, mode: .plan2D)
        view.imageWidth = 600; view.imageHeight = 420; view.showRoomLabels = false
        return try XCTUnwrap(pngData(from: ViewRenderer.image(project: project, textures: [:], view: view)))
    }

    /// The total area of a node's triangles, seen from above (for flat floors: their floor area).
    private func flatArea(_ node: SCNNode) throws -> Double {
        let geometry = try XCTUnwrap(node.geometry)
        let source = try XCTUnwrap(geometry.sources(for: .vertex).first)
        let points: [Point2] = (0..<source.vectorCount).map { i in
            source.data.withUnsafeBytes { raw in
                let base = source.dataOffset + i * source.dataStride
                func value(_ n: Int) -> Double {
                    source.bytesPerComponent == 8 ? raw.load(fromByteOffset: base + n * 8, as: Double.self)
                                                  : Double(raw.load(fromByteOffset: base + n * 4, as: Float.self))
                }
                return Point2(value(0), value(2))
            }
        }
        return stride(from: 0, to: points.count - 2, by: 3).reduce(0) { $0 + abs(signedArea([points[$1], points[$1 + 1], points[$1 + 2]])) }
    }

    private func floorNode(_ project: HouseProject, floor: Int, room: UUID) throws -> SCNNode {
        var options = SceneOptions(); options.scope = project.scope(forFloor: floor)
        let scene = SceneBuilder.scene(project: project, textures: [:], options: options)
        let roomNode = try XCTUnwrap(scene.rootNode.childNodes.first { $0.name == "room:\(room.uuidString)" })
        return try XCTUnwrap(roomNode.childNodes.first { $0.name == "room:\(room.uuidString)" && $0.geometry != nil })
    }

    func testStairsCutARealOpeningInTheFloorAbove() throws {
        var project = HouseProject(name: "Stairs")
        let hall = project.addRectangularRoom(name: "Hall", center: .zero, width: 5, depth: 5)
        project.addFloor(name: "Upstairs", copyingLayoutOf: 0)
        let landing = try XCTUnwrap(project.floors[1].rooms.first).id
        XCTAssertEqual(try flatArea(floorNode(project, floor: 1, room: landing)), 25, accuracy: 1e-6)

        project.addFurniture(FurnitureCatalog.make("stairs", at: Point2(1, 0)), toRoom: hall)      // 1.0 × 3.0 m
        // Upstairs the floor has lost exactly the staircase's footprint; downstairs the floor is whole.
        XCTAssertEqual(try flatArea(floorNode(project, floor: 1, room: landing)), 22, accuracy: 1e-6)
        XCTAssertEqual(try flatArea(floorNode(project, floor: 0, room: hall)), 25, accuracy: 1e-6)
        // With ceilings on, the downstairs ceiling has the same opening.
        var options = SceneOptions(); options.showCeilings = true
        let scene = SceneBuilder.scene(project: project, textures: [:], options: options)
        let flats = try XCTUnwrap(scene.rootNode.childNodes.first { $0.name == "room:\(hall.uuidString)" }).childNodes
            .filter { $0.name == "room:\(hall.uuidString)" && $0.geometry != nil }
        XCTAssertEqual(try flats.map(flatArea).sorted(), [22, 25])
    }

    func testANicheOnlyOpensTheRoomSideOfTheWall() throws {
        var project = HouseProject(name: "Niche")
        let roomID = project.addRectangularRoom(name: "", center: .zero, width: 5, depth: 4)
        let wallID = project.room(roomID)!.walls[0].id
        func pieceCount(_ project: HouseProject) -> Int {
            SceneBuilder.scene(project: project, textures: [:], options: SceneOptions()).rootNode
                .childNode(withName: "wall:\(wallID.uuidString)", recursively: true)?.childNodes.count ?? 0
        }
        let solid = pieceCount(project), solidPlan = try plan(project)

        var through = project
        through.addOpening(Opening(kind: .opening, offset: 2.5, width: 0.76, height: 1.07, sill: 0.91), toWall: wallID)
        project.addOpening(Opening(kind: .opening, style: .niche, offset: 2.5), toWall: wallID)
        // A hole right through splits BOTH slabs of the wall into four pieces (left, right, below, above): 2 → 8.
        // A niche splits only the room-side slab (1 → 4), leaves the outer slab whole, and adds a back panel: 2 → 6.
        XCTAssertEqual(solid, 2); XCTAssertEqual(pieceCount(through), 8); XCTAssertEqual(pieceCount(project), 6)
        XCTAssertNotEqual(try plan(project), solidPlan)
        XCTAssertNotEqual(try plan(project), try plan(through))
    }

    func testTopShapesTransomsAndGlassBarsShowOnThePlan() throws {
        var project = HouseProject(name: "Marks")
        let roomID = project.addRectangularRoom(name: "", center: .zero, width: 6, depth: 4)
        let walls = project.room(roomID)!.walls
        let doorID = try XCTUnwrap(project.addOpening(Opening(kind: .door, offset: 3), toWall: walls[0].id))
        let windowID = try XCTUnwrap(project.addOpening(Opening(kind: .window, offset: 2), toWall: walls[1].id))
        var last = try plan(project)
        func expectChange(_ what: String, _ change: (inout HouseProject) -> Void) throws {
            change(&project)
            let now = try plan(project)
            XCTAssertNotEqual(now, last, "\(what) should show on the plan")
            last = now
        }
        try expectChange("an arched top") { $0.updateOpening(doorID) { $0.topShape = .arched } }
        try expectChange("a round top") { $0.updateOpening(doorID) { $0.topShape = .round } }
        try expectChange("a transom") { $0.updateOpening(doorID) { $0.setTransom(true) } }
        try expectChange("glass bars") { $0.updateOpening(windowID) { $0.grille = .grid } }
        try expectChange("a prairie pattern") { $0.updateOpening(windowID) { $0.grille = .prairie } }
    }
}

final class ClosetRenderTests: XCTestCase {

    /// Draws a view to a PNG. Set the environment variable MAPPER_SAVE_PICTURES to a folder to keep the pictures for a look.
    private func picture(_ project: HouseProject, scope: ViewScope, mode: ViewMode, name: String) throws -> Data {
        var view = SavedView(name: name, scope: scope, mode: mode)
        view.imageWidth = 900; view.imageHeight = 640
        let data = try XCTUnwrap(pngData(from: ViewRenderer.image(project: project, textures: [:], view: view)))
        if let folder = ProcessInfo.processInfo.environment["MAPPER_SAVE_PICTURES"] {
            try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }
        return data
    }

    func testClosetsAreBuiltIn3DAndShowWithTheirRoom() throws {
        var project = HouseProject(name: "Closets")
        let bedroom = project.addRectangularRoom(name: "Bedroom", center: .zero, width: 4, depth: 3)
        project.addRectangularRoom(name: "Hall", center: Point2(4.5, 0), width: 2, depth: 3)
        let walls = try XCTUnwrap(project.room(bedroom)).walls
        let plainPlan = try picture(project, scope: .wholeHouse, mode: .plan2D, name: "closets-none")
        let inside = try XCTUnwrap(project.addCloset(toWall: walls[0].id, at: 0.3, inside: true, walkIn: false))
        let behind = try XCTUnwrap(project.addCloset(toWall: walls[2].id, at: 2, inside: false, walkIn: true))
        XCTAssertNotEqual(try picture(project, scope: .wholeHouse, mode: .plan2D, name: "closets-plan"), plainPlan)
        _ = try picture(project, scope: .wholeHouse, mode: .dollhouse3D, name: "closets-3d")
        _ = try picture(project, scope: .room(bedroom), mode: .plan2D, name: "closets-room-plan")

        var options = SceneOptions()
        let scene = SceneBuilder.scene(project: project, textures: [:], options: options)
        func roomNode(_ id: UUID, in scene: SCNScene) -> SCNNode? { scene.rootNode.childNodes.first { $0.name == "room:\(id.uuidString)" } }
        func wallCount(_ id: UUID, in scene: SCNScene) -> Int {
            Set(roomNode(id, in: scene)?.childNodes.compactMap(\.name).filter { $0.hasPrefix("wall:") } ?? []).count
        }
        // The corner closet inside the room builds only its front and one side; the one behind the wall builds all four.
        XCTAssertEqual(wallCount(inside, in: scene), 2)
        XCTAssertEqual(wallCount(behind, in: scene), 4)
        XCTAssertEqual(wallCount(bedroom, in: scene), 4)
        // The bedroom's floor leaves out the patch the inside closet covers (so two floors never share a spot).
        let floor = try XCTUnwrap(roomNode(bedroom, in: scene)?.childNodes.first { $0.name == "room:\(bedroom.uuidString)" && $0.geometry != nil })
        let source = try XCTUnwrap(floor.geometry?.sources(for: .vertex).first)
        XCTAssertEqual(source.vectorCount % 3, 0)
        XCTAssertGreaterThan(source.vectorCount, 6)          // a plain rectangle is two triangles (6 corners)

        // A view of just the bedroom has the bedroom and both closets, and not the hall.
        options.scope = .room(bedroom)
        let alone = SceneBuilder.scene(project: project, textures: [:], options: options)
        XCTAssertEqual(alone.rootNode.childNodes.filter { $0.name?.hasPrefix("room:") == true }.count, 3)
    }
}

final class RoomToolRenderTests: XCTestCase {

    /// Draws the editor's plan (with or without room type colours) to a PNG. Set the environment variable
    /// MAPPER_SAVE_PICTURES to a folder to keep the pictures for a look.
    private func editorPlan(_ project: HouseProject, tints: Bool, name: String) throws -> Data {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 900, height: 640, bitsPerComponent: 8, bytesPerRow: 3600,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 900, height: 640))
        var options = PlanOptions(); options.showRoomTints = tints; options.showGrid = false
        PlanRenderer(project: project).draw(in: ctx, transform: PlanTransform(scale: 70, offset: CGPoint(x: 400, y: 320)),
                                            options: options, visible: CGRect(x: 0, y: 0, width: 900, height: 640))
        return try keep(try XCTUnwrap(pngData(from: try XCTUnwrap(ctx.makeImage()))), name)
    }

    private func keep(_ data: Data, _ name: String) throws -> Data {
        if let folder = ProcessInfo.processInfo.environment["MAPPER_SAVE_PICTURES"] {
            try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }
        return data
    }

    private func model3D(_ project: HouseProject, name: String) throws -> Data {
        var view = SavedView(name: name, scope: .wholeHouse, mode: .dollhouse3D)
        view.imageWidth = 900; view.imageHeight = 640
        return try keep(try XCTUnwrap(pngData(from: ViewRenderer.image(project: project, textures: [:], view: view))), name)
    }

    func testSplitMergedAndOpenedRoomsDrawAndTypeColoursShow() throws {
        var project = HouseProject(name: "Tools")
        let living = project.addRectangularRoom(name: "Living Room", center: .zero, width: 6, depth: 4)
        let whole = try editorPlan(project, tints: false, name: "tools-whole")
        // Type colours change the picture only when they are switched on.
        XCTAssertNotEqual(try editorPlan(project, tints: true, name: "tools-tint"), whole)

        // Split with a bent line, and name the new part so it gets its own colour.
        let newID = try XCTUnwrap(project.splitRoom(living, along: [Point2(1, 2), Point2(1, 0), Point2(3, 0)]))
        project.floors[0].rooms[1].name = "Kitchen"
        project.setRoomType(newID, to: .kitchen)
        let split = try editorPlan(project, tints: true, name: "tools-split")
        XCTAssertNotEqual(split, try editorPlan(project, tints: false, name: "tools-split-plain"))
        _ = try model3D(project, name: "tools-split-3d")

        // Open plan: still two rooms, and the two open edges between them are not built in the 3D model.
        func builtWalls(_ project: HouseProject) -> Set<String> {
            Set(SceneBuilder.scene(project: project, textures: [:], options: SceneOptions()).rootNode.childNodes
                .filter { $0.name?.hasPrefix("room:") == true }
                .flatMap { $0.childNodes.compactMap(\.name).filter { $0.hasPrefix("wall:") } })
        }
        var open = project
        XCTAssertEqual(builtWalls(open).count, 10)                 // 6 walls round the L-shaped part + 4 round the corner part
        XCTAssertTrue(open.openUpRooms(living, and: newID))
        XCTAssertNotEqual(try editorPlan(open, tints: true, name: "tools-open"), split)
        _ = try model3D(open, name: "tools-open-3d")
        let openEdges = open.allRooms.flatMap(\.walls).filter(\.isOpenEdge)
        XCTAssertEqual(openEdges.count, 4)                         // both stretches of the bent wall, on both sides
        XCTAssertTrue(openEdges.allSatisfy { !builtWalls(open).contains("wall:\($0.id.uuidString)") })
        XCTAssertEqual(open.allRooms.count, 2)
        XCTAssertTrue(open.allRooms.allSatisfy(\.hasClosedPerimeter))

        // One room: a single floor again.
        XCTAssertTrue(project.mergeRooms(living, with: newID))
        _ = try editorPlan(project, tints: true, name: "tools-merged")
        _ = try model3D(project, name: "tools-merged-3d")
        XCTAssertEqual(project.allRooms.count, 1)
        // Splitting along a bent line and merging again leaves the plain rectangle: four walls, the whole floor.
        XCTAssertEqual(project.allRooms[0].walls.count, 4)
        XCTAssertEqual(project.allRooms[0].area, 24, accuracy: 1e-6)
        // The two open-plan floors meet along the middle of the old wall with no gap or overlap.
        XCTAssertEqual(open.allRooms.map(\.area).reduce(0, +), 24, accuracy: 1e-6)
    }
}

final class StructureOutputTests: XCTestCase {
    func testPrintStructureWithoutChangingHouse() throws {
        let house = SampleHouse.make()
        let plan = house.structurePlan
        var options = SheetOptions()
        options.showFurniture = true
        options.plainFloors = true
        let png = try XCTUnwrap(PlanSheet.pngData(project: plan, textures: [:], options: options, dotsPerInch: 72))
        XCTAssertNotEqual(png, PlanSheet.pngData(project: house, textures: [:], options: options, dotsPerInch: 72))
        XCTAssertNotNil(PlanSheet.pdfData(project: plan, textures: [:], options: options))
        if let file = ProcessInfo.processInfo.environment["MAPPER_STRUCTURE_SAMPLE"] {
            try png.write(to: URL(fileURLWithPath: file))
        }
    }

    func testRoomIlluminationAndDashboardFiles() throws {
        var house = HouseProject(name: "Home")
        let room = house.addRectangularRoom(name: "Den", center: .zero, width: 5, depth: 4)
        let lamp = Device(name: "Lamp", entityID: "light.den", kind: .lamp, roomID: room, position: .zero)
        house.devices = [lamp]
        var view = SavedView(name: "Den", scope: .room(room), mode: .plan2D)
        XCTAssertTrue(house.zonePlacements(for: view).isEmpty)
        view.illuminateRooms = true
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: output) }
        let manifest = try ViewRenderer.writeExport(project: house, textures: [:], views: [view], to: output)
        let glow = try XCTUnwrap(manifest.views.first?.zones.first)
        XCTAssertEqual(glow.entityID, lamp.entityID)
        let folder = output.appendingPathComponent(HAExporter.imageFolder(for: house))
        for name in [glow.imageFileName, "mapper-state-light.svg"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path))
        }
        var zone = Zone(name: "Desk", points: [.zero, Point2(1,0), Point2(1,1)])
        zone.entityID = lamp.entityID
        house.floors[0].rooms[0].zones = [zone]
        XCTAssertEqual(house.zonePlacements(for: view).map(\.zoneID), [zone.id])
    }
}
