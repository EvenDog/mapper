// MapperCoreTests.swift
// Automated checks for the house model: saving/loading, unit conversion, coordinate maths,
// shared walls, scan import, device-mapping preservation, and the Home Assistant export text.
// Run with:  swift test   (from the Packages/MapperCore folder)

import XCTest
@testable import MapperCore

final class ProjectSaveLoadTests: XCTestCase {

    func testProjectSurvivesSaveAndReload() throws {
        var project = SampleHouse.make()
        project.textures.append(TextureAsset(name: "Flake floor", fileName: "flake.png"))
        project.views[0].controlOffsets[project.devices[0].id] = Point2(0.02, -0.01)
        let package = ProjectPackage(project: project,
                                     textures: ["flake.png": Data([1, 2, 3, 4])],
                                     scans: ["office.mapperscan": try ScanImporter.encode(SampleHouse.makeScan())])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mapper-test-\(UUID().uuidString).mapperhouse")
        defer { try? FileManager.default.removeItem(at: url) }

        try package.write(to: url)
        let loaded = try ProjectPackage.read(from: url)

        XCTAssertEqual(loaded.project, project, "every room, wall, device and view should come back identical")
        XCTAssertEqual(loaded.textures, package.textures)
        XCTAssertEqual(loaded.scans, package.scans)
    }

    func testNewerFormatIsRejectedWithClearError() throws {
        var project = HouseProject(name: "Future")
        project.formatVersion = currentProjectFormatVersion + 1
        let data = try ProjectPackage.encodeProject(project)
        XCTAssertThrowsError(try ProjectPackage.decodeProject(data)) { error in
            XCTAssertEqual(error as? ProjectError, .newerFormat(found: 2, supported: 1))
        }
    }

    func testSavedFileNeverContainsCredentialFields() throws {
        let text = String(data: try ProjectPackage.encodeProject(SampleHouse.make()), encoding: .utf8)!.lowercased()
        for forbidden in ["token", "password", "secret", "bearer"] {
            XCTAssertFalse(text.contains(forbidden), "project.json must not hold \(forbidden)s")
        }
    }
}

final class UnitTests: XCTestCase {

    func testImperialFormatting() {
        XCTAssertEqual(LengthFormatter.string(3.81, units: .imperial), "12' 6\"")
        XCTAssertEqual(LengthFormatter.string(0.0254 * 11.8, units: .imperial), "1' 0\"", "11.8 in rounds up to a full foot, never 0' 12\"")
        XCTAssertEqual(LengthFormatter.string(0.0254 * 30.5, units: .imperial), "2' 6½\"")
        XCTAssertEqual(LengthFormatter.string(2.5, units: .metric), "2.50 m")
    }

    func testParsingTypedLengths() throws {
        func metres(_ s: String, _ u: UnitSystem = .imperial) throws -> Double { try XCTUnwrap(LengthFormatter.parse(s, units: u)) }
        XCTAssertEqual(try metres("12' 6\""), 3.81, accuracy: 1e-9)
        XCTAssertEqual(try metres("12ft 6in"), 3.81, accuracy: 1e-9)
        XCTAssertEqual(try metres("12 6"), 3.81, accuracy: 1e-9)
        XCTAssertEqual(try metres("12.5'"), 3.81, accuracy: 1e-9)
        XCTAssertEqual(try metres("150\""), 3.81, accuracy: 1e-9)
        XCTAssertEqual(try metres("10"), 3.048, accuracy: 1e-9)
        XCTAssertEqual(try metres("10", .metric), 10, accuracy: 1e-9)
        XCTAssertEqual(try metres("3.2m"), 3.2, accuracy: 1e-9)
        XCTAssertEqual(try metres("320 cm"), 3.2, accuracy: 1e-9)
        XCTAssertNil(LengthFormatter.parse("banana", units: .imperial))
    }

    func testFormatThenParseRoundTrips() throws {
        for metres in [0.3048, 2.4384, 4.2672, 0.1143] {
            let text = LengthFormatter.string(metres, units: .imperial)
            let back = try XCTUnwrap(LengthFormatter.parse(text, units: .imperial))
            XCTAssertEqual(back, metres, accuracy: 0.0127 / 2 + 1e-9, "\(text) should parse back to within a quarter inch")
        }
    }
}

final class CoordinateTests: XCTestCase {

    func testRoomLocalAndWorldCoordinatesAreInverse() {
        var room = Room(name: "R")
        room.origin = Point2(3, -2)
        room.rotation = 0.7
        let p = Point2(1.25, -0.4)
        let back = room.toLocal(room.toWorld(p))
        XCTAssertEqual(back.x, p.x, accuracy: 1e-12)
        XCTAssertEqual(back.y, p.y, accuracy: 1e-12)
        // A quarter turn sends local +x to world +y.
        room.rotation = .pi / 2
        let turned = room.toWorld(Point2(1, 0))
        XCTAssertEqual(turned.x, 3, accuracy: 1e-12)
        XCTAssertEqual(turned.y, -1, accuracy: 1e-12)
    }

    func testPlanProjectionMapsWorldToPixelsAndBack() throws {
        let project = SampleHouse.make()
        let view = try XCTUnwrap(project.views.first { $0.mode == .plan2D })
        let proj = try XCTUnwrap(project.projection(for: view))
        let world = Point3(1.5, 0, -0.75)
        let px = try XCTUnwrap(proj.pixel(for: world))
        let back = proj.planPoint(forPixel: px)
        XCTAssertEqual(back.x, 1.5, accuracy: 1e-9)
        XCTAssertEqual(back.y, -0.75, accuracy: 1e-9)
        // Height must not matter in a straight-down plan.
        XCTAssertEqual(proj.pixel(for: Point3(1.5, 2.4, -0.75)), px)
    }

    func testEveryViewFramesTheWholeScopeInsideTheImage() throws {
        let project = SampleHouse.make()
        for view in project.views {
            let proj = try XCTUnwrap(project.projection(for: view))
            // Everything that gets drawn must be inside the picture: the floor outline, and for 3D the wall and furniture tops.
            // (A 2D plan frames the surrounding rectangle; a 3D view frames only what is really there.)
            var points = project.framingPoints(for: view)
            if view.mode == .plan2D {
                let (b, _) = try XCTUnwrap(project.bounds(of: view.scope))
                points = [Point3(b.min.x, 0, b.min.y), Point3(b.max.x, 0, b.max.y), Point3(b.min.x, 0, b.max.y), Point3(b.max.x, 0, b.min.y)]
            }
            var lowX = 1.0, highX = 0.0, lowY = 1.0, highY = 0.0
            for p in points {
                let n = try XCTUnwrap(proj.normalized(for: p), "\(view.name): a point is behind the camera")
                XCTAssertTrue((-0.001...1.001).contains(n.x) && (-0.001...1.001).contains(n.y),
                              "\(view.name): \(p) lands outside the image at \(n)")
                lowX = min(lowX, n.x); highX = max(highX, n.x); lowY = min(lowY, n.y); highY = max(highY, n.y)
            }
            // …and it should be centred and reasonably large, not a speck in a corner.
            XCTAssertEqual((lowX + highX) / 2, 0.5, accuracy: 0.03, "\(view.name) is not centred horizontally")
            XCTAssertEqual((lowY + highY) / 2, 0.5, accuracy: 0.03, "\(view.name) is not centred vertically")
            XCTAssertGreaterThan(max(highX - lowX, highY - lowY), 0.8, "\(view.name) does not fill the frame")
        }
    }

    func testPerspectiveCameraDirections() throws {
        let project = SampleHouse.make()
        var view = SavedView(name: "t", scope: .wholeHouse, mode: .dollhouse3D)
        view.yawDegrees = 0; view.pitchDegrees = 45      // camera south of the house, looking north
        let proj = try XCTUnwrap(project.projection(for: view))
        let a = try XCTUnwrap(proj.pixel(for: Point3(0, 0, 0)))
        let east = try XCTUnwrap(proj.pixel(for: Point3(1, 0, 0)))
        let higher = try XCTUnwrap(proj.pixel(for: Point3(0, 1, 0)))
        let nearer = try XCTUnwrap(proj.pixel(for: Point3(0, 0, 1)))
        XCTAssertGreaterThan(east.x, a.x, "east (+x) should appear further right")
        XCTAssertLessThan(higher.y, a.y, "higher points should appear further up the image")
        XCTAssertGreaterThan(nearer.y, a.y, "points nearer the camera should appear lower in the image")
        XCTAssertNil(proj.pixel(for: Point3(proj.cameraPosition.x - proj.forward.x, proj.cameraPosition.y - proj.forward.y,
                                            proj.cameraPosition.z - proj.forward.z)), "points behind the camera have no pixel")
    }

    func testPanAndZoomMoveThePictureAsExpected() throws {
        let project = SampleHouse.make()
        for mode in ViewMode.allCases {
            var view = SavedView(name: "t", scope: .wholeHouse, mode: mode)
            let centre = Point3(1.2, 0, 1.0)
            let before = try XCTUnwrap(project.projection(for: view)?.normalized(for: centre))
            view.panX = 0.1; view.panY = -0.05
            let after = try XCTUnwrap(project.projection(for: view)?.normalized(for: centre))
            XCTAssertEqual(after.x - before.x, 0.1, accuracy: 0.02, "\(mode): panX slides the picture right by that fraction")
            XCTAssertEqual(after.y - before.y, -0.05, accuracy: 0.02, "\(mode): negative panY slides the picture up")
        }
    }

    func testTriangulationCoversAnLShapedFloor() {
        let l = [Point2(0, 0), Point2(4, 0), Point2(4, 2), Point2(2, 2), Point2(2, 4), Point2(0, 4)]
        let tris = triangulate(l)
        XCTAssertEqual(tris.count, 12, "6 corners → 4 triangles")
        var area = 0.0
        for i in stride(from: 0, to: tris.count, by: 3) {
            area += abs(signedArea([l[tris[i]], l[tris[i + 1]], l[tris[i + 2]]]))
        }
        XCTAssertEqual(area, 12, accuracy: 1e-9)
    }
}

final class EditingTests: XCTestCase {

    func testSampleHasTwoSharedWallsWithMirroredOpenings() throws {
        let project = SampleHouse.make()
        let shared = project.floors[0].sharedWalls()
        XCTAssertEqual(shared.count, 2, "living↔kitchen and living↔bedroom")
        for pair in shared {
            XCTAssertEqual(pair.gap, 0.114, accuracy: 0.001)
            let a = try XCTUnwrap(project.wall(pair.a.wallID)), b = try XCTUnwrap(project.wall(pair.b.wallID))
            XCTAssertEqual(a.openings.count, 1)
            XCTAssertEqual(b.openings.count, 1)
            XCTAssertEqual(a.openings[0].linkedOpeningID, b.openings[0].id)
            XCTAssertEqual(b.openings[0].linkedOpeningID, a.openings[0].id)
            // Both faces of the hole must be at the same place in the house.
            let ra = try XCTUnwrap(project.room(pair.a.roomID)), rb = try XCTUnwrap(project.room(pair.b.roomID))
            let ca = ra.toWorld(a.point(at: a.openings[0].offset)), cb = rb.toWorld(b.point(at: b.openings[0].offset))
            XCTAssertEqual(ca.distance(to: cb), pair.gap, accuracy: 0.002)
        }
    }

    func testEditingAnOpeningOnASharedWallUpdatesItsTwin() throws {
        var project = SampleHouse.make()
        let pair = project.floors[0].sharedWalls()[0]
        let opening = try XCTUnwrap(project.wall(pair.a.wallID)?.openings.first)
        project.updateOpening(opening.id) { $0.offset -= 0.5; $0.width = 1.0 }

        let a = try XCTUnwrap(project.wall(pair.a.wallID)), b = try XCTUnwrap(project.wall(pair.b.wallID))
        XCTAssertEqual(b.openings[0].width, 1.0)
        let ra = try XCTUnwrap(project.room(pair.a.roomID)), rb = try XCTUnwrap(project.room(pair.b.roomID))
        let ca = ra.toWorld(a.point(at: a.openings[0].offset)), cb = rb.toWorld(b.point(at: b.openings[0].offset))
        XCTAssertEqual(ca.distance(to: cb), pair.gap, accuracy: 0.002, "the twin must follow the move")

        project.deleteOpening(opening.id)
        XCTAssertTrue(try XCTUnwrap(project.wall(pair.b.wallID)).openings.isEmpty, "deleting one face removes the other")
    }

    func testSettingWallLengthKeepsTheRoomClosed() throws {
        var project = HouseProject(name: "t")
        let roomID = project.addRectangularRoom(name: "R", center: .zero, width: 4, depth: 3)
        let north = try XCTUnwrap(project.room(roomID)).walls[0]
        project.setWallLength(north.id, to: 5)
        let room = try XCTUnwrap(project.room(roomID))
        XCTAssertEqual(room.walls[0].length, 5, accuracy: 1e-9)
        XCTAssertEqual(room.floorPolygon.count, 4, "the neighbouring wall's corner moved too, so the loop is still closed")
        XCTAssertEqual(room.walls[1].start.distance(to: room.walls[0].end), 0, accuracy: 1e-9)
    }

    func testWallFootprintExtendsOutwardNotIntoTheRoom() throws {
        var project = HouseProject(name: "t")
        let roomID = project.addRectangularRoom(name: "R", center: .zero, width: 4, depth: 3)
        let room = try XCTUnwrap(project.room(roomID))
        for wall in room.walls {
            let outer = room.footprint(of: wall)[2]
            XCTAssertFalse(polygonContains(room.floorPolygon, outer), "wall thickness must lie outside the floor")
            XCTAssertEqual(room.cornerExtensions(of: wall).start, wall.thickness, accuracy: 1e-9, "outside corners are filled")
        }
        XCTAssertEqual(room.area, 12, accuracy: 1e-9)
    }

    func testDraggedRoomSnapsFlushAgainstItsNeighbour() throws {
        var project = HouseProject(name: "t")
        let a = project.addRectangularRoom(name: "A", center: .zero, width: 4, depth: 3)
        // B is dropped 20 cm too far to the right of A.
        let b = project.addRectangularRoom(name: "B", center: Point2(2 + 0.114 + 0.2 + 1.5, 0.1), width: 3, depth: 3)
        XCTAssertTrue(project.floors[0].sharedWalls().isEmpty, "too far apart to count as shared yet")
        let shift = project.snapAdjustment(forRoom: b)
        XCTAssertEqual(shift.x, -0.2, accuracy: 1e-9)
        XCTAssertEqual(shift.y, 0, accuracy: 1e-9)
        let path = try XCTUnwrap(project.roomPath(b))
        project.floors[path.floor].rooms[path.room].origin = project.floors[path.floor].rooms[path.room].origin + shift
        let shared = project.floors[0].sharedWalls()
        XCTAssertEqual(shared.count, 1)
        XCTAssertEqual(shared[0].gap, 0.114, accuracy: 1e-9)
        XCTAssertEqual(project.roomID(at: Point2(0.5, 0.5)), a)
        XCTAssertNil(project.roomID(at: Point2(50, 50)))
    }

    func testStableIdentifiersSurviveRenameMoveAndRotate() throws {
        var project = SampleHouse.make()
        let room = project.floors[0].rooms[1]
        let wallIDs = room.walls.map(\.id), furnitureIDs = room.furniture.map(\.id)
        project.floors[0].rooms[1].name = "Galley"
        project.floors[0].rooms[1].origin = Point2(9, 9)
        project.floors[0].rooms[1].rotation = 1.1
        XCTAssertEqual(project.floors[0].rooms[1].id, room.id)
        XCTAssertEqual(project.floors[0].rooms[1].walls.map(\.id), wallIDs)
        XCTAssertEqual(project.floors[0].rooms[1].furniture.map(\.id), furnitureIDs)
        XCTAssertEqual(project.devices(in: .room(room.id)).count, 2, "devices follow their room")
    }
}

final class ScanImportTests: XCTestCase {
    func testOpenScanRequiresReviewEvenWithFourHullCorners() {
        var scan = SampleHouse.makeScan()
        scan.rooms[0].surfaces[0].dimensions[0] -= 1
        let (rooms, report) = ScanImporter.rooms(from: scan)
        XCTAssertFalse(rooms[0].hasClosedPerimeter)
        XCTAssertTrue(report.notes.contains { $0.contains("closed loop") })
    }

    func testReviewHighlightsMatchRenderedItems() throws {
        var scan = SampleHouse.makeScan()
        scan.rooms[0].surfaces[0].confidence = .low
        scan.rooms[0].surfaces[4].confidence = .low
        scan.rooms[0].objects[1].confidence = .low
        let (rooms, report) = ScanImporter.rooms(from: scan)
        let room = try XCTUnwrap(rooms.first)
        XCTAssertEqual(report.lowConfidenceIDs, [room.walls[0].id, scan.rooms[0].surfaces[4].id, room.furniture[1].id])
    }


    func testSampleScanBecomesAClosedRoomWithOpeningsAndFurniture() throws {
        let bundle = SampleHouse.makeScan()
        // Go through the file format, exactly as a transferred file would.
        let decoded = try ScanImporter.decode(try ScanImporter.encode(bundle))
        XCTAssertEqual(decoded.rooms[0].surfaces, bundle.rooms[0].surfaces)

        let (rooms, report) = ScanImporter.rooms(from: decoded)
        let room = try XCTUnwrap(rooms.first)
        XCTAssertEqual(room.name, "Office")
        XCTAssertEqual(room.walls.count, 4)
        XCTAssertEqual(room.floorPolygon.count, 4, "corner clean-up should close the slightly-off scan")
        XCTAssertEqual(room.area, 3.2 * 3.0, accuracy: 0.15)
        XCTAssertEqual(report.openingsImported, 2)
        XCTAssertEqual(Set(room.furniture.map(\.kind)), ["diningTable", "officeChair", "bookshelf"])
        XCTAssertEqual(room.scanRoomID, bundle.rooms[0].id)

        // Dimensions and identifiers carried across.
        let door = try XCTUnwrap(room.walls.flatMap(\.openings).first { $0.kind == .door })
        XCTAssertEqual(door.width, 0.81, accuracy: 1e-9)
        XCTAssertEqual(door.id, bundle.rooms[0].surfaces.first { $0.category == .door }?.id)
        let window = try XCTUnwrap(room.walls.flatMap(\.openings).first { $0.kind == .window })
        XCTAssertEqual(window.sill, 0.9, accuracy: 1e-9)
        let shelf = try XCTUnwrap(room.furniture.first { $0.kind == "bookshelf" })
        XCTAssertEqual(shelf.size.height, 1.9, accuracy: 1e-9)
        XCTAssertEqual(shelf.rotation, .pi / 2, accuracy: 1e-9)
        XCTAssertEqual(shelf.scanObjectID, bundle.rooms[0].objects[2].id)
        // World position is preserved through the re-centring.
        let world = room.toWorld(shelf.position)
        XCTAssertEqual(world.x, 3.02, accuracy: 1e-9)
        XCTAssertEqual(world.y, 2.2, accuracy: 1e-9)
    }

    func testImportingIntoAnExistingHouseDoesNotOverlapIt() throws {
        var project = SampleHouse.make()
        let before = try XCTUnwrap(project.floors[0].worldBounds)
        let report = project.importScan(SampleHouse.makeScan(), originalFileName: "office.mapperscan")
        XCTAssertEqual(report.roomsImported, 1)
        let office = try XCTUnwrap(project.floors[0].rooms.last?.worldBounds)
        XCTAssertGreaterThan(office.min.x, before.max.x, "the new room lands beside the house")
        XCTAssertEqual(project.scans.first?.fileName, "office.mapperscan")
    }

    func testManualAlignmentFromThePhoneIsApplied() {
        var bundle = SampleHouse.makeScan()
        bundle.rooms[0].alignOffset = Point2(10, 0)
        bundle.rooms[0].alignRotation = .pi / 2
        let moved = ScanImporter.rooms(from: bundle).rooms[0]
        let plain = ScanImporter.rooms(from: SampleHouse.makeScan()).rooms[0]
        XCTAssertEqual(moved.origin.x - plain.origin.x, 10, accuracy: 1e-9)
        XCTAssertEqual(moved.rotation, .pi / 2)
    }
}

final class MappingAndExportTests: XCTestCase {

    /// Stands in for the image renderer: the core export only needs file names and hashes.
    private func exported(_ project: HouseProject, imageBytes: UInt8 = 1) -> [ExportedView] {
        zip(project.views, HAExporter.fileStems(for: project.views.map(\.name))).map { view, stem in
            ExportedView(view: view, imageFileName: stem + ".jpg",
                         imageHash: shortHash(Data([imageBytes])),
                         controls: project.controlPlacements(for: view),
                         roomLabels: project.roomLabelPlacements(for: view))
        }
    }

    func testReplacingScannedFurnitureKeepsItsDevice() throws {
        var project = SampleHouse.make()
        let device = try XCTUnwrap(project.devices.first { $0.entityID == "light.living_room_floor_lamp" })
        let lampID = try XCTUnwrap(device.furnitureID)
        let before = try XCTUnwrap(project.furniture(lampID))

        project.replaceFurniture(lampID, withKind: "tableLamp", keepSize: false)

        let after = try XCTUnwrap(project.furniture(lampID), "same id after replacing")
        XCTAssertEqual(after.kind, "tableLamp")
        XCTAssertEqual(after.position, before.position)
        XCTAssertEqual(after.rotation, before.rotation)
        XCTAssertEqual(project.devices.first { $0.id == device.id }?.furnitureID, lampID)
    }

    func testDeletingFurnitureOrRoomsNeverDeletesMappings() throws {
        var project = SampleHouse.make()
        let entityIDs = Set(project.devices.map(\.entityID))
        let lamp = try XCTUnwrap(project.devices.first { $0.furnitureID != nil })
        let wasAt = try XCTUnwrap(project.worldPosition(of: lamp))
        project.deleteFurniture(try XCTUnwrap(lamp.furnitureID))
        let nowAt = try XCTUnwrap(project.worldPosition(of: try XCTUnwrap(project.devices.first { $0.id == lamp.id })))
        XCTAssertEqual(nowAt, wasAt, "the marker stays where the lamp stood")

        project.deleteRoom(project.floors[0].rooms[1].id)
        XCTAssertEqual(Set(project.devices.map(\.entityID)), entityIDs, "mappings are kept, just unassigned")
        XCTAssertFalse(project.deviceWarnings().isEmpty)
    }

    func testRoomExportContainsExactlyThatRoomsDevices() throws {
        let project = SampleHouse.make()
        let kitchen = project.floors[0].rooms[1]
        let view = try XCTUnwrap(project.views.first { $0.scope == .room(kitchen.id) })
        let ids = Set(project.controlPlacements(for: view).map(\.entityID))
        XCTAssertEqual(ids, ["light.kitchen_ceiling", "switch.kitchen_coffee_maker"])
        let house = try XCTUnwrap(project.views.first { $0.scope == .wholeHouse })
        XCTAssertEqual(project.controlPlacements(for: house).count, project.devices.count)
    }

    func testControlCoordinatesMatchTheCameraProjection() throws {
        let project = SampleHouse.make()
        for view in project.views {
            let proj = try XCTUnwrap(project.projection(for: view))
            let placements = project.controlPlacements(for: view)
            let aspect = proj.height / proj.width
            for c in placements {
                let device = try XCTUnwrap(project.devices.first { $0.id == c.deviceID })
                let expected = try XCTUnwrap(proj.normalized(for: try XCTUnwrap(project.worldPosition(of: device))))
                // A control sits on its device, give or take the small push that separates overlapping controls.
                let off = ((c.x - expected.x) * (c.x - expected.x) + (c.y - expected.y) * (c.y - expected.y) * aspect * aspect).squareRoot()
                XCTAssertLessThan(off, 0.05, "\(view.name) / \(c.name) drifted from its device")
                XCTAssertTrue((0...1).contains(c.x) && (0...1).contains(c.y))
            }
            // No two controls may overlap.
            for i in placements.indices { for j in placements.indices where j > i {
                let dx = placements[i].x - placements[j].x, dy = (placements[i].y - placements[j].y) * aspect
                XCTAssertGreaterThan((dx * dx + dy * dy).squareRoot(), 0.07, "\(view.name): \(placements[i].name) overlaps \(placements[j].name)")
            } }
        }
        // A device on its own is placed exactly by the projection.
        var single = project
        single.devices = [project.devices[0]]
        let view = single.views[0], proj = try XCTUnwrap(single.projection(for: view))
        let only = try XCTUnwrap(single.controlPlacements(for: view).first)
        let exact = try XCTUnwrap(proj.normalized(for: try XCTUnwrap(single.worldPosition(of: single.devices[0]))))
        XCTAssertEqual(only.x, exact.x, accuracy: 1e-12)
        XCTAssertEqual(only.y, exact.y, accuracy: 1e-12)
    }

    func testDashboardYAMLHasLiveControlsAndNoBakedState() throws {
        let project = SampleHouse.make()
        let files = HAExporter.files(project: project, views: exported(project))
        let yaml = try XCTUnwrap(files.textFiles["dashboard.yaml"])

        XCTAssertTrue(yaml.contains("type: picture-elements"))
        XCTAssertTrue(yaml.contains("image: /local/mapper/sample-house/whole-house.jpg?v=\(shortHash(Data([1])))"))
        for device in project.devices {
            XCTAssertTrue(yaml.contains("entity: \(device.entityID)\n"), "\(device.entityID) missing")
        }
        XCTAssertTrue(yaml.contains("action: toggle"))
        XCTAssertTrue(yaml.contains("action: more-info"))
        XCTAssertTrue(yaml.contains("state: unavailable"))
        XCTAssertTrue(yaml.contains("navigation_path: /mapper-home/kitchen"))
        XCTAssertTrue(yaml.contains("navigation_path: /mapper-home/whole-house"))
        XCTAssertFalse(yaml.contains("\t"), "YAML must be indented with spaces")
        XCTAssertNotNil(files.textFiles["cards/living-room.yaml"])
        XCTAssertNotNil(files.textFiles["README.md"])
        XCTAssertTrue(try XCTUnwrap(files.textFiles["preview.html"]).contains("SIMULATED STATES"))

        // The first control's percentages in the YAML must be the calculated placement.
        let first = files.manifest.views[0].controls[0]
        XCTAssertTrue(yaml.contains(String(format: "left: %.2f%%\n", first.x * 100)))
        XCTAssertTrue(yaml.contains(String(format: "top: %.2f%%\n", first.y * 100)))
    }

    func testYAMLIndentationIsWellFormed() throws {
        let project = SampleHouse.make()
        let yaml = try XCTUnwrap(HAExporter.files(project: project, views: exported(project)).textFiles["dashboard.yaml"])
        var previousIndent = 0
        for line in yaml.split(separator: "\n") where !line.hasPrefix("#") {
            let indent = line.prefix { $0 == " " }.count
            XCTAssertEqual(indent % 2, 0, "odd indentation: \(line)")
            XCTAssertLessThanOrEqual(indent, previousIndent + 4, "indentation jumps too far: \(line)")
            previousIndent = indent
        }
    }

    func testInvalidEntityIDsAreSkippedAndReported() throws {
        var project = SampleHouse.make()
        project.devices[0].entityID = ""
        project.devices[1].entityID = "climate.hallway"
        let files = HAExporter.files(project: project, views: exported(project))
        let yaml = try XCTUnwrap(files.textFiles["dashboard.yaml"])
        XCTAssertFalse(yaml.contains("climate.hallway"))
        XCTAssertFalse(yaml.contains("entity: \n"))
        XCTAssertEqual(files.manifest.skippedDevices.count, 2)
        XCTAssertTrue(try XCTUnwrap(files.textFiles["README.md"]).contains("Devices left out"))
    }

    func testReExportAfterEditingKeepsMappingsAndMovesControls() throws {
        var project = SampleHouse.make()
        let view = project.views[0]
        let lamp = try XCTUnwrap(project.devices.first { $0.entityID == "light.living_room_floor_lamp" })
        project.views[0].controlOffsets[lamp.id] = Point2(0.03, 0)       // a manual nudge
        let first = HAExporter.files(project: project, views: exported(project, imageBytes: 1))
        let before = try XCTUnwrap(first.manifest.views.first { $0.viewID == view.id }?.controls.first { $0.deviceID == lamp.id })

        // Edit: move the lamp, repaint a wall, change the camera.
        project.updateFurniture(try XCTUnwrap(lamp.furnitureID)) { $0.position.x += 1.5 }
        project.updateWall(project.floors[0].rooms[0].walls[0].id) { $0.interiorColor = RGBA(hex: 0x336699) }
        project.views[0].yawDegrees += 20
        let second = HAExporter.files(project: project, views: exported(project, imageBytes: 2))
        let after = try XCTUnwrap(second.manifest.views.first { $0.viewID == view.id }?.controls.first { $0.deviceID == lamp.id })

        XCTAssertEqual(Set(second.manifest.views.flatMap(\.controls).map(\.entityID)),
                       Set(first.manifest.views.flatMap(\.controls).map(\.entityID)), "no mapping lost")
        XCTAssertEqual(after.entityID, "light.living_room_floor_lamp")
        XCTAssertNotEqual(after.x, before.x, "the control follows the lamp")
        XCTAssertEqual(first.manifest.views[0].imageFileName, second.manifest.views[0].imageFileName, "same file name, so it replaces in place")
        XCTAssertNotEqual(first.manifest.views[0].imageHash, second.manifest.views[0].imageHash, "new fingerprint busts the cache")

        // The manual nudge is still applied on top of the new calculated position.
        var withoutNudge = project
        withoutNudge.views[0].controlOffsets = [:]
        let raw = try XCTUnwrap(withoutNudge.controlPlacements(for: withoutNudge.views[0]).first { $0.deviceID == lamp.id })
        XCTAssertEqual(after.x - raw.x, 0.03, accuracy: 1e-9)
    }

    func testAutomaticWallLoweringFacesTheCamera() throws {
        let project = SampleHouse.make()
        var view = SavedView(name: "t", scope: .room(project.floors[0].rooms[0].id), mode: .dollhouse3D)
        view.yawDegrees = 0      // camera to the south (+y)
        let room = project.floors[0].rooms[0]
        let lowered = project.loweredWalls(for: view)
        XCTAssertTrue(lowered.contains(room.walls[2].id), "the south wall is between the camera and the room")
        let partner = try XCTUnwrap(project.sharedPartner(ofWall: room.walls[2].id))
        XCTAssertTrue(lowered.contains(partner.wallID), "the bedroom's half of that shared wall is lowered with it")
        XCTAssertFalse(lowered.contains(room.walls[0].id), "the far (north) wall stays up")
        view.hideWallsFacingCamera = false
        XCTAssertTrue(project.loweredWalls(for: view).isEmpty)
    }
}

/// Adjustable furniture: shape settings change the parts, stay in range, and survive save/reopen.
final class AdjustableFurnitureTests: XCTestCase {

    func testEveryCatalogPieceStaysInsideItsOwnSize() {
        // Parts are in "unit" coordinates, so nothing should stick out far beyond -0.5…0.5
        // (a worktop or the fireplace's mantel may overhang a little).
        for entry in FurnitureCatalog.all {
            let piece = FurnitureCatalog.make(entry.id, at: .zero)
            let parts = entry.parts(for: piece)
            XCTAssertFalse(parts.isEmpty, "\(entry.id) has nothing to draw")
            for part in parts {
                XCTAssertLessThanOrEqual(abs(part.center.x) + part.size.x / 2, 0.61, "\(entry.id) is wider than its size")
                XCTAssertLessThanOrEqual(abs(part.center.z) + part.size.z / 2, 0.61, "\(entry.id) is deeper than its size")
                XCTAssertGreaterThan(part.size.x, 0); XCTAssertGreaterThan(part.size.y, 0); XCTAssertGreaterThan(part.size.z, 0)
            }
        }
    }

    func testLDeskReturnSwitchesSidesAndResizes() throws {
        var project = HouseProject(name: "t")
        let room = project.addRectangularRoom(name: "Office", center: .zero, width: 4, depth: 4)
        let desk = FurnitureCatalog.make("lDesk", at: .zero)
        project.addFurniture(desk, toRoom: room)
        let entry = FurnitureCatalog.item("lDesk")

        // The return is the part that reaches the front edge (z = +0.5) with a top surface.
        func returnTop(_ p: HouseProject) throws -> FurniturePart {
            let piece = try XCTUnwrap(p.furniture(desk.id))
            return try XCTUnwrap(entry.parts(for: piece).first { $0.center.y > 0.9 && $0.center.z > -0.1 })
        }
        XCTAssertGreaterThan(try returnTop(project).center.x, 0, "default: return on the right")
        XCTAssertEqual(try returnTop(project).size.x, 0.6 / 1.8, accuracy: 1e-9, "a 0.6 m return on a 1.8 m desk")

        project.setFurnitureOption(desk.id, "side", to: 0)
        XCTAssertLessThan(try returnTop(project).center.x, 0, "now on the left")

        project.setFurnitureOption(desk.id, "returnDepth", to: 0.9)
        XCTAssertEqual(try returnTop(project).size.x, 0.5, accuracy: 1e-9)

        project.setFurnitureOption(desk.id, "returnDepth", to: 99)
        XCTAssertEqual(try XCTUnwrap(project.furniture(desk.id)?.options?["returnDepth"]), 1.2, "kept inside the allowed range")
        project.setFurnitureOption(desk.id, "noSuchSetting", to: 1)
        XCTAssertNil(project.furniture(desk.id)?.options?["noSuchSetting"], "unknown settings are ignored")
    }

    func testCountsChangeTheNumberOfParts() {
        var sofa = FurnitureCatalog.make("sofa", at: .zero)
        let entry = FurnitureCatalog.item("sofa")
        let two = entry.parts(for: sofa).count
        sofa.options = ["seats": 4]
        XCTAssertEqual(entry.parts(for: sofa).count, two + 2, "two more cushions")
    }

    func testShapeSettingsSurviveSaveAndAreClearedByReplace() throws {
        var project = HouseProject(name: "t")
        let room = project.addRectangularRoom(name: "Office", center: .zero, width: 4, depth: 4)
        let desk = FurnitureCatalog.make("lDesk", at: .zero)
        project.addFurniture(desk, toRoom: room)
        project.setFurnitureOption(desk.id, "side", to: 0)

        let reopened = try ProjectPackage.decodeProject(try ProjectPackage.encodeProject(project))
        XCTAssertEqual(reopened, project)
        XCTAssertEqual(reopened.furniture(desk.id)?.options?["side"], 0)

        project.replaceFurniture(desk.id, withKind: "desk", keepSize: true)
        XCTAssertNil(project.furniture(desk.id)?.options, "a plain desk has no return to remember")
    }

    func testProjectsSavedBeforeShapeSettingsStillOpen() throws {
        // The sample house has no shape settings stored at all, exactly like an older file.
        let data = try ProjectPackage.encodeProject(SampleHouse.make())
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("\"options\""))
        XCTAssertNoThrow(try ProjectPackage.decodeProject(data))
    }
}

/// Door and window styles.
final class OpeningStyleTests: XCTestCase {

    func testNewOpeningsTakeTheirStylesStandardSize() {
        let garage = Opening(kind: .door, style: .garage, offset: 2)
        XCTAssertEqual(garage.width, 2.44); XCTAssertEqual(garage.sill, 0)
        let slider = Opening(kind: .window, style: .slider, offset: 2)
        XCTAssertEqual(slider.width, 1.22); XCTAssertGreaterThan(slider.sill, 0.5)
        // A style that doesn't belong to the kind is ignored rather than stored.
        XCTAssertNil(Opening(kind: .window, style: .garage, offset: 1).style)
    }

    func testEveryStyleBelongsToADoorOrAWindow() {
        XCTAssertEqual(OpeningStyle.styles(for: .door).count + OpeningStyle.styles(for: .window).count, OpeningStyle.allCases.count)
        XCTAssertTrue(OpeningStyle.styles(for: .opening).isEmpty)
    }

    func testOldOpeningsWithoutAStyleDrawAsPlainDoorAndWindow() throws {
        var door = Opening(kind: .door, offset: 1)
        XCTAssertEqual(door.resolvedStyle, .hinged)
        XCTAssertEqual(Opening(kind: .window, offset: 1).resolvedStyle, .fixed)
        XCTAssertNil(Opening(kind: .opening, offset: 1).resolvedStyle)
        door.style = .pocket; door.kind = .window            // kind changed afterwards: the door style no longer applies
        XCTAssertEqual(door.resolvedStyle, .fixed)
        // Files saved before styles existed have no "style" entry at all and still open.
        let data = try ProjectPackage.encodeProject(SampleHouse.make())
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("\"style\""))
        XCTAssertNoThrow(try ProjectPackage.decodeProject(data))
    }

    func testDoorInASharedWallMirrorsItsHingeAndSwingAndIsDrawnOnce() throws {
        var project = SampleHouse.make()
        let shared = try XCTUnwrap(project.floors[0].sharedWalls().first)
        let wall = try XCTUnwrap(project.wall(shared.a.wallID))
        var door = Opening(kind: .door, style: .hinged, offset: wall.length / 2)
        door.hingeAtEnd = false; door.swingsOut = false
        let id = try XCTUnwrap(project.addOpening(door, toWall: wall.id))
        let mine = try XCTUnwrap(project.opening(id))
        let twin = try XCTUnwrap(project.opening(try XCTUnwrap(mine.linkedOpeningID)))
        XCTAssertEqual(twin.style, .hinged)
        XCTAssertEqual(twin.hingeAtEnd, true, "the neighbour's wall runs the other way")
        XCTAssertEqual(twin.swingsOut, true, "into my room is out of the neighbour's")
        XCTAssertNotEqual(mine.drawsItsDoorOrWindow, twin.drawsItsDoorOrWindow, "exactly one of the pair draws the door")

        project.updateOpening(twin.id) { $0.style = .pocket }
        XCTAssertEqual(project.opening(id)?.style, .pocket, "changing either side changes both")
    }
}

/// Editable dimensions and drawing rooms wall by wall.
final class DimensionAndDrawingTests: XCTestCase {

    /// A 4 m × 4 m room centred on the origin, so its walls are at ±2.
    private func squareRoom() -> (HouseProject, UUID) {
        var project = HouseProject(name: "t")
        let room = project.addRectangularRoom(name: "Room", center: .zero, width: 4, depth: 4)
        return (project, room)
    }

    func testFurnitureGapsToWallsAndTypingANewGap() throws {
        var (project, room) = squareRoom()
        var table = FurnitureCatalog.make("diningTable", at: .zero)
        table.size = Size3(width: 1, depth: 0.5, height: 0.75)
        project.addFurniture(table, toRoom: room)

        let gaps = project.furnitureDimensions(table.id)
        XCTAssertEqual(gaps.count, 4)
        let left = try XCTUnwrap(gaps.first { $0.target == .furnitureClearance(table.id, direction: 0) })
        XCTAssertEqual(left.value, 1.5, accuracy: 1e-9, "wall at −2, table edge at −0.5")
        XCTAssertEqual(left.to.x, -2, accuracy: 1e-9)
        let back = try XCTUnwrap(gaps.first { $0.target == .furnitureClearance(table.id, direction: 2) })
        XCTAssertEqual(back.value, 1.75, accuracy: 1e-9)

        project.setDimension(.furnitureClearance(table.id, direction: 0), to: 0.3)
        XCTAssertEqual(try XCTUnwrap(project.furniture(table.id)).position.x, -1.2, accuracy: 1e-9, "slid left until 0.3 m from the wall")
        XCTAssertEqual(try XCTUnwrap(project.furniture(table.id)).position.y, 0, accuracy: 1e-9, "and not moved the other way")

        // Turned a quarter turn, the table's long side now faces the left wall.
        project.updateFurniture(table.id) { $0.rotation = .pi / 2; $0.position = .zero }
        let turned = try XCTUnwrap(project.furnitureDimensions(table.id).first { $0.target == .furnitureClearance(table.id, direction: 0) })
        XCTAssertEqual(turned.value, 1.75, accuracy: 1e-9)
    }

    func testDoorDistancesFromWallEndsAndTypingThem() throws {
        var (project, room) = squareRoom()
        let wall = try XCTUnwrap(project.room(room)?.walls.first)
        let id = try XCTUnwrap(project.addOpening(Opening(kind: .door, offset: 2, width: 0.8), toWall: wall.id))
        let dims = project.openingDimensions(id)
        XCTAssertEqual(dims.map(\.value), [1.6, 0.8, 1.6])

        project.setDimension(.openingFromStart(id), to: 1.0)
        XCTAssertEqual(try XCTUnwrap(project.opening(id)).offset, 1.4, accuracy: 1e-9)
        project.setDimension(.openingFromEnd(id), to: 0.5)
        XCTAssertEqual(try XCTUnwrap(project.opening(id)).offset, 3.1, accuracy: 1e-9)
        project.setDimension(.openingWidth(id), to: 0.9)
        XCTAssertEqual(try XCTUnwrap(project.opening(id)).width, 0.9, accuracy: 1e-9)

        project.setDimension(.wallLength(wall.id), to: 5)
        XCTAssertEqual(try XCTUnwrap(project.wall(wall.id)).length, 5, accuracy: 1e-9)
    }

    func testDrawingAClosedOutlineMakesARoom() throws {
        var project = HouseProject(name: "t")
        // An L-shaped room, drawn corner by corner; the last click lands back on the first point.
        let outline = [Point2(0, 0), Point2(5, 0), Point2(5, 2), Point2(2, 2), Point2(2, 4), Point2(0, 4), Point2(0, 0)]
        let id = try XCTUnwrap(project.addWalls(along: outline, closed: true))
        let room = try XCTUnwrap(project.room(id))
        XCTAssertEqual(room.walls.count, 6)
        XCTAssertEqual(room.area, 14, accuracy: 1e-6, "5×2 plus 2×2")
        XCTAssertEqual(room.toWorld(room.walls[0].start).x, 0, accuracy: 1e-9, "walls sit exactly where they were drawn")
        XCTAssertEqual(project.roomID(at: Point2(1, 3)), id)
        XCTAssertNil(project.roomID(at: Point2(4, 3)), "the notch of the L is outside")
    }

    func testOpenWallsJoinTheRoomTheyWereDrawnInOrStartANewOne() throws {
        var (project, room) = squareRoom()
        XCTAssertEqual(project.addWalls(along: [Point2(0, -2), Point2(0, 0)], closed: false, joining: room), room)
        XCTAssertEqual(project.room(room)?.walls.count, 5, "a partition was added")

        let loose = try XCTUnwrap(project.addWalls(along: [Point2(10, 0), Point2(13, 0), Point2(13, 2)], closed: false))
        XCTAssertNotEqual(loose, room)
        XCTAssertEqual(project.room(loose)?.walls.count, 2)

        XCTAssertNil(project.addWalls(along: [Point2(0, 0), Point2(0, 0)], closed: false), "a single spot is not a wall")
        XCTAssertNil(project.addWalls(along: [Point2(0, 0), Point2(1, 0)], closed: true), "two points can't enclose a room")
    }
}


/// "Send to Mac": the receiver and sender talking to each other on this one machine.
final class ScanTransferTests: XCTestCase {

    func testAScanSentOverTheNetworkArrivesUnchangedAndIsAcknowledged() throws {
        let scanBytes = try ScanImporter.encode(SampleHouse.makeScan())
        let arrived = expectation(description: "the receiver was handed the scan")
        let acknowledged = expectation(description: "the sender was told it arrived")
        let received = LockedBox()

        let receiver = ScanReceiver { data in received.value = data; arrived.fulfill() }
        try receiver.start(name: "Mapper test \(UUID().uuidString.prefix(6))")
        defer { receiver.stop() }
        // The receiver needs a moment to open its port.
        var port: UInt16?
        for _ in 0..<100 where port == nil { port = receiver.port; if port == nil { Thread.sleep(forTimeInterval: 0.05) } }
        let listeningPort = try XCTUnwrap(port, "the receiver never started listening")

        // Connect straight to that port on this machine (the phone would find it by browsing instead).
        ScanSender.send(scanBytes, to: .hostPort(host: "127.0.0.1", port: .init(rawValue: listeningPort)!)) { result in
            if case .failure(let error) = result { XCTFail("send failed: \(error)") }
            acknowledged.fulfill()
        }
        wait(for: [arrived, acknowledged], timeout: 10)
        XCTAssertEqual(received.value, scanBytes)
        XCTAssertEqual(try ScanImporter.decode(try XCTUnwrap(received.value)).rooms.count, SampleHouse.makeScan().rooms.count)
    }

    func testSendingToNobodyFailsInsteadOfHanging() {
        let failed = expectation(description: "the sender reported a failure")
        // Port 9 on this machine: nothing listens there.
        ScanSender.send(Data([1, 2, 3]), to: .hostPort(host: "127.0.0.1", port: 9), timeout: 3) { result in
            if case .success = result { XCTFail("sending to nobody should not succeed") }
            failed.fulfill()
        }
        wait(for: [failed], timeout: 10)
    }
}

/// A value two threads can safely share (the receiver hands the scan over on a background thread).
private final class LockedBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Data?
    var value: Data? {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}

// MARK: - Devices marked on the phone

final class ScanDeviceTests: XCTestCase {

    /// A plain 4 m × 3 m scanned room with its corner at (0, 0) and the floor at height 0.
    private func rectangleRoom() -> ScanRoom {
        var room = ScanRoom(name: "Office")
        let walls: [(center: Point2, length: Double, angle: Double)] = [
            (Point2(2, 0), 4, 0), (Point2(4, 1.5), 3, .pi / 2), (Point2(2, 3), 4, .pi), (Point2(0, 1.5), 3, -.pi / 2),
        ]
        room.surfaces = walls.map {
            ScanSurface(category: .wall, dimensions: [$0.length, 2.4, 0.1],
                        transform: scanTransform(planCenter: $0.center, centerHeight: 1.2, planAngle: $0.angle))
        }
        return room
    }

    func testADeviceMarkedOnThePhoneArrivesInTheRightRoomAtTheRightSpot() throws {
        var scanRoom = rectangleRoom()
        // Rotated and shifted by hand on the phone, to prove the device moves with its room.
        scanRoom.alignRotation = .pi / 2
        scanRoom.alignOffset = Point2(10, 0)
        // A switch 1 m along and 0.5 m in from the corner, 1.2 m up the wall.
        scanRoom.devices = [ScanDevice(name: "Desk Switch", kind: .wallSwitch, entityID: "switch.desk", position: Point3(1, 1.2, 0.5))]
        var bundle = ScanBundle(name: "Test")
        bundle.rooms = [scanRoom]

        // The device must survive being written to a file and read back.
        let reread = try ScanImporter.decode(ScanImporter.encode(bundle))
        XCTAssertEqual(reread.rooms[0].devices, scanRoom.devices)

        var project = HouseProject(name: "House")
        let report = project.importScan(reread, originalFileName: "test.mapperscan")
        XCTAssertEqual(report.devicesImported, 1)
        let room = try XCTUnwrap(project.floors[0].rooms.first)
        let device = try XCTUnwrap(project.devices.first)
        XCTAssertEqual(device.name, "Desk Switch")
        XCTAssertEqual(device.kind, .wallSwitch)
        XCTAssertEqual(device.entityID, "switch.desk")
        XCTAssertEqual(device.roomID, room.id)
        XCTAssertEqual(device.height, 1.2, accuracy: 1e-9)
        // The room's centre was (2, 1.5), so the device sits 1 m left of and 1 m above it in the room's own coordinates.
        XCTAssertEqual(device.position.x, -1, accuracy: 1e-9)
        XCTAssertEqual(device.position.y, -1, accuracy: 1e-9)
        // It keeps its distance from a wall corner however the room was turned: 1 m and 0.5 m from the walls at the corner.
        let corner = room.walls.flatMap { [$0.start, $0.end] }.min { ($0 - device.position).length < ($1 - device.position).length }!
        XCTAssertEqual((corner - device.position).length, (1 * 1 + 0.5 * 0.5).squareRoot(), accuracy: 1e-6)
    }

    func testADevicePlacedByTappingThePlanLandsWhereItWasTapped() throws {
        var scanRoom = rectangleRoom()
        scanRoom.alignRotation = 0.7
        scanRoom.alignOffset = Point2(3, -2)
        var report = ScanImportReport()
        let drawn = ScanImporter.room(from: scanRoom, report: &report)

        // "Tap" a point on the drawn plan, 1.8 m above the floor.
        let tapped = drawn.toWorld(Point2(0.6, -0.4))
        let position = ScanImporter.scanPosition(ofPlanPoint: tapped, height: 1.8, in: scanRoom, drawnAs: drawn)
        scanRoom.devices = [ScanDevice(name: "Lamp", kind: .lamp, position: position)]

        var bundle = ScanBundle(name: "Test")
        bundle.rooms = [scanRoom]
        var project = HouseProject(name: "House")
        project.importScan(bundle, originalFileName: "test.mapperscan")
        let world = try XCTUnwrap(project.worldPosition(of: try XCTUnwrap(project.devices.first)))
        XCTAssertEqual(world.x, tapped.x, accuracy: 1e-9)
        XCTAssertEqual(world.z, tapped.y, accuracy: 1e-9)
        XCTAssertEqual(world.y, 1.8, accuracy: 1e-9)
    }

    func testAimingThePhoneFindsTheWallCeilingFloorOrFurnitureItPointsAt() throws {
        var room = rectangleRoom()      // 4 m × 3 m, walls 2.4 m high, floor at 0
        let eye = Point3(2, 1.5, 1.5)   // standing in the middle, phone at 1.5 m

        let wall = try XCTUnwrap(DeviceAiming.hit(from: eye, direction: Point3(1, 0, 0), in: room))
        XCTAssertEqual(wall.x, 4, accuracy: 0.06)       // the wall is a thin box around x = 4
        XCTAssertEqual(wall.y, 1.5, accuracy: 1e-9)
        XCTAssertEqual(wall.z, 1.5, accuracy: 1e-9)

        let ceiling = try XCTUnwrap(DeviceAiming.hit(from: eye, direction: Point3(0, 1, 0), in: room))
        XCTAssertEqual(ceiling.y, 2.4, accuracy: 1e-9)
        let floor = try XCTUnwrap(DeviceAiming.hit(from: eye, direction: Point3(0, -3, 0), in: room))
        XCTAssertEqual(floor.y, 0, accuracy: 1e-9)

        // Aiming up at an angle towards a wall: the wall is reached before the ceiling.
        let high = try XCTUnwrap(DeviceAiming.hit(from: eye, direction: Point3(2, 0.5, 0), in: room))
        XCTAssertEqual(high.x, 4, accuracy: 0.06)
        XCTAssertEqual(high.y, 2.0, accuracy: 0.02)

        // A table (turned 45°) under the phone: looking down lands on the table top, not the floor.
        room.objects = [ScanObject(category: "table", dimensions: [1.2, 0.75, 0.8],
                                   transform: scanTransform(planCenter: Point2(2, 1.5), centerHeight: 0.375, planAngle: .pi / 4))]
        let table = try XCTUnwrap(DeviceAiming.hit(from: eye, direction: Point3(0, -1, 0), in: room))
        XCTAssertEqual(table.y, 0.75, accuracy: 1e-9)

        // Nothing scanned yet: there is nothing to aim at.
        XCTAssertNil(DeviceAiming.hit(from: eye, direction: Point3(1, 0, 0), in: ScanRoom(name: "Empty")))
    }

    func testAScanFileWithoutDevicesStillOpens() throws {
        // Files written before devices existed have no "devices" entry at all.
        var bundle = ScanBundle(name: "Old")
        bundle.rooms = [rectangleRoom()]
        let json = try XCTUnwrap(String(data: ScanImporter.encode(bundle), encoding: .utf8))
        XCTAssertFalse(json.contains("\"devices\""))
        var project = HouseProject(name: "House")
        let report = project.importScan(try ScanImporter.decode(Data(json.utf8)), originalFileName: "old.mapperscan")
        XCTAssertEqual(report.devicesImported, 0)
        XCTAssertTrue(project.devices.isEmpty)
    }
}

// MARK: - Home Assistant client

/// A stand-in for the network: it answers requests from a script instead of a real Home Assistant,
/// and remembers what was asked. (`URLProtocol` is Apple's hook for intercepting web requests.)
final class FakeHomeAssistant: URLProtocol {
    nonisolated(unsafe) static var reply: (status: Int, body: String) = (200, "[]")
    nonisolated(unsafe) static var requests: [(url: String, method: String, authorization: String?, body: String)] = []

    static func session() -> URLSession {
        requests = []
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeHomeAssistant.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        // By the time a request gets here its body has been turned into a stream, so read it back out.
        var body = Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 1024)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                body.append(buffer, count: count)
            }
            stream.close()
        }
        Self.requests.append((request.url!.absoluteString, request.httpMethod ?? "", request.value(forHTTPHeaderField: "Authorization"),
                              String(data: body, encoding: .utf8) ?? ""))
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.reply.status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Self.reply.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

final class HomeAssistantClientTests: XCTestCase {

    func testListingEntitiesKeepsOnlyLightsAndSwitchesAndSendsTheToken() async throws {
        FakeHomeAssistant.reply = (200, """
        [{"entity_id":"sensor.temperature","state":"21","attributes":{"friendly_name":"Temperature"}},
         {"entity_id":"switch.desk_plug","state":"off","attributes":{}},
         {"entity_id":"light.kitchen_ceiling","state":"on","attributes":{"friendly_name":"Kitchen Ceiling"}}]
        """)
        // A trailing slash on the address must not produce "//api".
        let client = HomeAssistantClient(baseURL: "http://ha.test:8123/", token: "secret", session: FakeHomeAssistant.session())
        let entities = try await client.entities()
        XCTAssertEqual(entities.map(\.entityID), ["light.kitchen_ceiling", "switch.desk_plug"])
        XCTAssertEqual(entities.map(\.name), ["Kitchen Ceiling", "switch.desk_plug"])
        XCTAssertEqual(entities[0].state, "on")
        XCTAssertEqual(FakeHomeAssistant.requests.count, 1)
        XCTAssertEqual(FakeHomeAssistant.requests[0].url, "http://ha.test:8123/api/states")
        XCTAssertEqual(FakeHomeAssistant.requests[0].authorization, "Bearer secret")
    }

    func testBlinkTogglesTheDeviceTwice() async throws {
        FakeHomeAssistant.reply = (200, "[]")
        let client = HomeAssistantClient(baseURL: "http://ha.test:8123", token: "secret", session: FakeHomeAssistant.session())
        try await client.blink("switch.desk_plug", pause: .milliseconds(10))
        XCTAssertEqual(FakeHomeAssistant.requests.map(\.url), Array(repeating: "http://ha.test:8123/api/services/switch/toggle", count: 2))
        XCTAssertEqual(FakeHomeAssistant.requests.map(\.method), ["POST", "POST"])
        XCTAssertEqual(FakeHomeAssistant.requests[0].body, #"{"entity_id":"switch.desk_plug"}"#)
    }

    func testProblemsAreReportedClearlyAndNeverCallAnythingElse() async throws {
        FakeHomeAssistant.reply = (401, "")
        let client = HomeAssistantClient(baseURL: "http://ha.test:8123", token: "wrong", session: FakeHomeAssistant.session())
        do { _ = try await client.entities(); XCTFail("a rejected token must be an error") }
        catch { XCTAssertEqual(error as? HomeAssistantError, .rejectedToken) }

        // Only lights and switches may be toggled; anything else is refused before any request is made.
        let requestsSoFar = FakeHomeAssistant.requests.count
        do { try await client.toggle("lock.front_door"); XCTFail("locks must not be toggled") } catch {}
        XCTAssertEqual(FakeHomeAssistant.requests.count, requestsSoFar)

        let broken = HomeAssistantClient(baseURL: "not an address", token: "x", session: FakeHomeAssistant.session())
        do { _ = try await broken.entities(); XCTFail("a bad address must be an error") }
        catch { XCTAssertEqual(error as? HomeAssistantError, .badAddress) }
    }
}
