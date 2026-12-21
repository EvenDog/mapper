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
        XCTAssertEqual(project.devices(in: .room(room.id)).count, 3, "devices follow their room")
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
        XCTAssertEqual(ids, ["light.kitchen_ceiling", "switch.kitchen_coffee_maker", "binary_sensor.kitchen_motion"])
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
            // Mesh pieces (the Kenney kit) have triangles in place of parts; KenneyLibraryTests checks those.
            XCTAssertFalse(parts.isEmpty && entry.mesh.isEmpty, "\(entry.id) has nothing to draw")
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
        // Every style is a door or a window, except the two ready-made openings: the arched one and the wall niche.
        XCTAssertEqual(OpeningStyle.styles(for: .door).count + OpeningStyle.styles(for: .window).count, OpeningStyle.allCases.count - 2)
        XCTAssertEqual(OpeningStyle.styles(for: .opening), [.archway, .niche])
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

    /// A house holding one scanned room with a linked switch, plus the scan it came from.
    private func houseWithOneSwitch() -> (project: HouseProject, bundle: ScanBundle) {
        var scanRoom = rectangleRoom()
        scanRoom.devices = [ScanDevice(name: "Desk Switch", kind: .wallSwitch, entityID: "switch.desk", position: Point3(1, 1.2, 0.5))]
        var bundle = ScanBundle(name: "Test")
        bundle.rooms = [scanRoom]
        var project = HouseProject(name: "House")
        project.importScan(bundle, originalFileName: "test.mapperscan")
        return (project, bundle)
    }

    func testSendingAScanAgainAddsOnlyTheNewDevice() throws {
        var (project, first) = houseWithOneSwitch()
        XCTAssertTrue(project.containsRooms(from: first))
        // Edits made on the Mac in between: the room is moved and turned, the switch renamed and nudged.
        project.floors[0].rooms[0].origin = Point2(20, 5)
        project.floors[0].rooms[0].rotation = 1
        project.devices[0].name = "Renamed on the Mac"
        project.devices[0].position = Point2(0.25, 0.25)
        let roomBefore = project.floors[0].rooms[0], switchBefore = project.devices[0]

        var second = first
        second.rooms[0].devices?.append(ScanDevice(name: "Ceiling", kind: .ceilingLight, position: Point3(2, 2.4, 1.5)))
        let report = project.updateFromScan(second, previous: first, originalFileName: "2-test.mapperscan")

        XCTAssertEqual(report.devicesAdded, 1)
        XCTAssertEqual(report.devicesChanged + report.devicesRemoved + report.roomsAdded, 0)
        XCTAssertEqual(project.floors[0].rooms, [roomBefore], "the room itself must be left exactly as it was")
        XCTAssertEqual(project.devices.count, 2)
        XCTAssertEqual(project.devices[0], switchBefore, "edits made on the Mac must survive")
        // The new light is at the scanned room's centre (2, 1.5), so at the middle of the room wherever it now is.
        let light = project.devices[1]
        XCTAssertEqual(light.roomID, roomBefore.id)
        XCTAssertEqual(light.position.x, 0, accuracy: 1e-9)
        XCTAssertEqual(light.position.y, 0, accuracy: 1e-9)
        XCTAssertEqual(light.height, 2.4, accuracy: 1e-9)
        XCTAssertEqual(project.scans.count, 2)

        // Sending the very same scan once more changes nothing at all.
        let unchanged = project
        XCTAssertTrue(project.updateFromScan(second, previous: second, originalFileName: "3-test.mapperscan").nothingChanged)
        XCTAssertEqual(project, unchanged)
    }

    func testOnlyWhatChangedOnThePhoneIsAppliedToAnExistingDevice() throws {
        var (project, first) = houseWithOneSwitch()
        project.devices[0].name = "Renamed on the Mac"
        var second = first
        second.rooms[0].devices?[0].position = Point3(3, 1.0, 2.5)       // moved on the phone
        second.rooms[0].devices?[0].entityID = "switch.desk_new"          // re-linked on the phone
        let report = project.updateFromScan(second, previous: first, originalFileName: "2-test.mapperscan")
        XCTAssertEqual(report.devicesChanged, 1)
        XCTAssertEqual(project.devices.count, 1)
        XCTAssertEqual(project.devices[0].name, "Renamed on the Mac")
        XCTAssertEqual(project.devices[0].entityID, "switch.desk_new")
        XCTAssertEqual(project.devices[0].position.x, 1, accuracy: 1e-9)
        XCTAssertEqual(project.devices[0].position.y, 1, accuracy: 1e-9)
        XCTAssertEqual(project.devices[0].height, 1.0, accuracy: 1e-9)
    }

    func testDeletionsOnEitherSideAreRespected() throws {
        var (project, first) = houseWithOneSwitch()
        var second = first
        second.rooms[0].devices?.append(ScanDevice(name: "Lamp", kind: .lamp, position: Point3(1, 1, 1)))
        project.updateFromScan(second, previous: first, originalFileName: "2-test.mapperscan")
        XCTAssertEqual(project.devices.count, 2)

        // Deleted on the Mac: sending again must not bring the lamp back.
        project.devices.removeLast()
        XCTAssertTrue(project.updateFromScan(second, previous: second, originalFileName: "3-test.mapperscan").nothingChanged)
        XCTAssertEqual(project.devices.map(\.name), ["Desk Switch"])

        // Deleted on the phone: the switch goes from the Mac too.
        var third = second
        third.rooms[0].devices?.removeFirst()
        let report = project.updateFromScan(third, previous: second, originalFileName: "4-test.mapperscan")
        XCTAssertEqual(report.devicesRemoved, 1)
        XCTAssertTrue(project.devices.isEmpty)
    }

    func testARoomAddedToTheScanArrivesAsANewRoom() throws {
        var (project, first) = houseWithOneSwitch()
        var second = first
        var extra = rectangleRoom()
        extra.id = UUID()
        extra.name = "Hall"
        extra.devices = [ScanDevice(name: "Hall Light", kind: .light, position: Point3(1, 2, 1))]
        second.rooms.append(extra)
        let report = project.updateFromScan(second, previous: first, originalFileName: "2-test.mapperscan")
        XCTAssertEqual(report.roomsAdded, 1)
        XCTAssertEqual(report.devicesAdded, 1)
        XCTAssertEqual(project.allRooms.map(\.name).last, "Hall")
        XCTAssertEqual(project.allRooms.count, 2)
        XCTAssertEqual(project.devices.count, 2)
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

    func testListingEntitiesKeepsOnlyUsableTypesAndSendsTheToken() async throws {
        // An automation is not something Mapper can place, so it is filtered out.
        FakeHomeAssistant.reply = (200, """
        [{"entity_id":"automation.morning","state":"on","attributes":{"friendly_name":"Morning"}},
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

final class ArrangeTests: XCTestCase {
    /// A 6 × 4 m room centred on (10, 10) holding three pieces of furniture and a device, plus their ids.
    private func furnishedRoom(rotation: Double = 0) -> (project: HouseProject, room: UUID, items: [ArrangeItem]) {
        var project = HouseProject(name: "House")
        let roomID = project.addRectangularRoom(name: "Room", center: Point2(10, 10), width: 6, depth: 4)
        let path = project.roomPath(roomID)!
        project.floors[path.floor].rooms[path.room].rotation = rotation
        var items: [ArrangeItem] = []
        for (kind, x, y) in [("sideTable", -2.0, -1.0), ("armchair", 0.0, 0.5), ("sideTable", 1.5, 1.0)] {
            let piece = FurnitureCatalog.make(kind, at: Point2(x, y))
            project.addFurniture(piece, toRoom: roomID)
            items.append(.furniture(piece.id))
        }
        let lamp = Device(name: "Lamp", entityID: "light.lamp", kind: .lamp, roomID: roomID, position: Point2(2, -1.5))
        project.devices.append(lamp)
        items.append(.device(lamp.id))
        return (project, roomID, items)
    }

    func testAligningLinesUpTheChosenEdgeAndLeavesTheOtherDirectionAlone() throws {
        for rotation in [0, 0.6] {
            var (project, _, items) = furnishedRoom(rotation: rotation)
            let before = items.map { project.bounds(of: $0)! }
            let left = project.bounds(of: items)!.min.x
            project.align(items, to: .left)
            for (item, old) in zip(items, before) {
                let box = try XCTUnwrap(project.bounds(of: item))
                XCTAssertEqual(box.min.x, left, accuracy: 1e-9)
                XCTAssertEqual(box.center.y, old.center.y, accuracy: 1e-9)
            }
            let middle = project.bounds(of: items)!.center.y
            project.align(items, to: .centerY)
            for item in items { XCTAssertEqual(project.bounds(of: item)!.center.y, middle, accuracy: 1e-9) }
        }
    }

    func testDistributingMakesTheGapsEqualAndKeepsTheEndsInPlace() throws {
        var (project, _, items) = furnishedRoom()
        let span = project.bounds(of: items)!
        project.distribute(items, along: .horizontal)
        let boxes = items.map { project.bounds(of: $0)! }.sorted { $0.center.x < $1.center.x }
        XCTAssertEqual(boxes.first!.min.x, span.min.x, accuracy: 1e-9)
        XCTAssertEqual(boxes.last!.max.x, span.max.x, accuracy: 1e-9)
        let gaps = zip(boxes, boxes.dropFirst()).map { $1.min.x - $0.max.x }
        for gap in gaps { XCTAssertEqual(gap, gaps[0], accuracy: 1e-9) }
    }

    func testFlippingTwiceRestoresEverythingAndSwapsASidedPiece() throws {
        var (project, roomID, items) = furnishedRoom(rotation: 0.4)
        var desk = FurnitureCatalog.make("lDesk", at: Point2(-1, 1))
        desk.rotation = 0.3
        project.addFurniture(desk, toRoom: roomID)
        items.append(.furniture(desk.id))
        let original = project
        let box = project.bounds(of: items)!

        project.flip(items, .horizontal)
        // The group stays inside the same box, and each item lands on its mirror-image spot.
        let flipped = project.bounds(of: items)!
        XCTAssertEqual(flipped.min.x, box.min.x, accuracy: 1e-9)
        XCTAssertEqual(flipped.max.x, box.max.x, accuracy: 1e-9)
        let first = original.bounds(of: items[0])!.center, firstFlipped = project.bounds(of: items[0])!.center
        XCTAssertEqual(firstFlipped.x, 2 * box.center.x - first.x, accuracy: 1e-9)
        XCTAssertEqual(firstFlipped.y, first.y, accuracy: 1e-9)
        XCTAssertEqual(project.furniture(desk.id)?.options?["side"], 0, "an L-shaped desk's return moves to the other side")

        project.flip(items, .horizontal)
        for item in items {
            let a = original.bounds(of: item)!, b = project.bounds(of: item)!
            XCTAssertEqual(a.min.x, b.min.x, accuracy: 1e-9); XCTAssertEqual(a.min.y, b.min.y, accuracy: 1e-9)
            XCTAssertEqual(a.max.x, b.max.x, accuracy: 1e-9); XCTAssertEqual(a.max.y, b.max.y, accuracy: 1e-9)
        }
        XCTAssertEqual(project.furniture(desk.id)?.options?["side"], 1)

        // Top-bottom: a chair facing down the plan ends up facing up it.
        var chairHouse = furnishedRoom()
        chairHouse.project.flip([chairHouse.items[1]], .vertical)
        guard case .furniture(let chairID) = chairHouse.items[1] else { return XCTFail() }
        XCTAssertEqual(cos(chairHouse.project.furniture(chairID)!.rotation), -1, accuracy: 1e-9)
    }

    func testPastingBesideTheOriginalsAndIntoAnotherRoom() throws {
        var (project, roomID, items) = furnishedRoom()
        let clip = project.clipboard(of: items)
        XCTAssertFalse(clip.isEmpty)

        // Same room: copies sit 0.3 m down and to the right, with new ids; the device copy loses its entity.
        let beside = project.paste(clip, into: roomID)
        XCTAssertEqual(beside.count, 4)
        XCTAssertTrue(Set(beside).isDisjoint(with: items))
        for (old, new) in zip(items, beside) {
            XCTAssertEqual(project.bounds(of: new)!.center.x - project.bounds(of: old)!.center.x, 0.3, accuracy: 1e-9)
        }
        XCTAssertEqual(project.devices.last?.entityID, "")
        XCTAssertEqual(project.devices.first?.entityID, "light.lamp")

        // Another (turned) room: the group arrives centred in it with the same layout.
        let otherID = project.addRectangularRoom(name: "Other", center: Point2(30, 10), width: 8, depth: 8)
        let path = project.roomPath(otherID)!
        project.floors[path.floor].rooms[path.room].rotation = 0.5
        let moved = project.paste(clip, into: otherID)
        XCTAssertEqual(project.room(otherID)?.furniture.count, 3)
        XCTAssertEqual(project.devices.last?.roomID, otherID)
        let group = project.bounds(of: moved)!, source = project.bounds(of: items)!
        // The middle of the items' centre points lands on the middle of the room.
        let centres = Bounds2(points: moved.map { project.bounds(of: $0)!.center })!
        XCTAssertEqual(centres.center.x, 30, accuracy: 1e-9)
        XCTAssertEqual(centres.center.y, 10, accuracy: 1e-9)
        XCTAssertEqual(group.width, source.width, accuracy: 1e-9)
        XCTAssertEqual(group.height, source.height, accuracy: 1e-9)

        // Another house with no rooms has nowhere to put them.
        var empty = HouseProject(name: "Empty")
        XCTAssertTrue(empty.paste(clip, into: nil).isEmpty)
    }
}


final class SmartHomeTests: XCTestCase {

    /// A 4 m × 3 m room centred on (2, 1.5), so its floor runs from (0, 0) to (4, 3) in house coordinates.
    private func oneRoomHouse() -> (project: HouseProject, roomID: UUID) {
        var project = HouseProject(name: "Smart")
        let roomID = project.addRectangularRoom(name: "Den", center: Point2(2, 1.5), width: 4, depth: 3)
        return (project, roomID)
    }

    private func exported(_ project: HouseProject) -> [ExportedView] {
        project.views.map {
            ExportedView(view: $0, imageFileName: "\(slug($0.name)).jpg", imageHash: "abc",
                         controls: project.controlPlacements(for: $0), roomLabels: project.roomLabelPlacements(for: $0))
        }
    }

    func testEachKindAcceptsOnlyItsOwnEntityTypes() {
        func device(_ kind: DeviceKind, _ entity: String) -> Device {
            Device(name: "x", entityID: entity, kind: kind, roomID: nil, position: .zero)
        }
        XCTAssertTrue(device(.lock, "lock.front_door").hasValidEntityID)
        XCTAssertFalse(device(.lock, "light.front_door").hasValidEntityID, "a lock can't be linked to a light")
        XCTAssertTrue(device(.motionSensor, "binary_sensor.hall_motion").hasValidEntityID)
        XCTAssertTrue(device(.temperatureSensor, "sensor.den_temperature").hasValidEntityID)
        XCTAssertTrue(device(.thermostat, "climate.hallway").hasValidEntityID)
        XCTAssertTrue(device(.speaker, "media_player.kitchen").hasValidEntityID)
        XCTAssertFalse(device(.camera, "camera.Front Door").hasValidEntityID, "capitals and spaces are never valid")
        // The original kinds keep accepting both lights and switches, as before.
        XCTAssertTrue(device(.lamp, "switch.lamp_plug").hasValidEntityID)
        XCTAssertTrue(device(.plug, "light.plugged_lamp").hasValidEntityID)
        // Every kind belongs to a family and names at least one entity type.
        for kind in DeviceKind.allCases { XCTAssertFalse(kind.allowedDomains.isEmpty, kind.label) }
    }

    func testHouseFilesSavedBeforeZonesStillOpen() throws {
        // A file from before this feature has no "zones" or "locksToggleOnTap" entries at all.
        var project = SampleHouse.make()
        for i in project.floors[0].rooms.indices { project.floors[0].rooms[i].zones = nil }
        let data = try JSONEncoder().encode(project)
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertFalse(text.contains("\"zones\""))
        XCTAssertFalse(text.contains("locksToggleOnTap"))
        let reopened = try JSONDecoder().decode(HouseProject.self, from: data)
        XCTAssertEqual(reopened, project)
        XCTAssertTrue(reopened.allRooms.allSatisfy { $0.zoneList.isEmpty })
    }

    func testZoneJoinsTheRoomUnderItAndMovesWithIt() throws {
        var (project, roomID) = oneRoomHouse()
        let corners = [Point2(0.5, 0.5), Point2(2, 0.5), Point2(2, 2), Point2(0.5, 2)]
        let zoneID = try XCTUnwrap(project.addZone(corners: corners))
        XCTAssertEqual(project.zoneRoom(zoneID)?.id, roomID)
        XCTAssertEqual(project.zone(zoneID)?.name, "Den Zone 1")
        XCTAssertEqual(project.zoneID(at: Point2(1, 1), in: project.allRooms), zoneID)
        XCTAssertNil(project.zoneID(at: Point2(3.5, 2.5), in: project.allRooms), "inside the room but outside the zone")

        // Moving and turning the room carries the zone along: it is stored in the room's own coordinates.
        let path = try XCTUnwrap(project.roomPath(roomID))
        let before = try XCTUnwrap(project.zone(zoneID)).points
        project.floors[path.floor].rooms[path.room].origin = project.floors[path.floor].rooms[path.room].origin + Point2(10, 0)
        XCTAssertEqual(try XCTUnwrap(project.zone(zoneID)).points, before)
        XCTAssertEqual(project.zoneID(at: Point2(11, 1), in: project.allRooms), zoneID)

        // Too few corners, or no room underneath, adds nothing.
        XCTAssertNil(project.addZone(corners: [Point2(11, 1), Point2(12, 1)]))
        XCTAssertNil(project.addZone(corners: [Point2(50, 50), Point2(51, 50), Point2(51, 51)]))

        // A duplicated room gets its own copy of the zone, not linked to anything.
        project.updateZone(zoneID) { $0.entityID = "light.den" }
        let copyID = try XCTUnwrap(project.duplicateRoom(roomID))
        let copied = try XCTUnwrap(project.room(copyID)?.zoneList.first)
        XCTAssertNotEqual(copied.id, zoneID)
        XCTAssertEqual(copied.entityID, "")

        project.deleteZone(zoneID)
        XCTAssertNil(project.zone(zoneID))
        XCTAssertNil(project.room(roomID)?.zones, "an empty list is stored as nothing at all")
    }

    func testZoneOutlineInAPlanViewMatchesThePicture() throws {
        var (project, roomID) = oneRoomHouse()
        let zoneID = try XCTUnwrap(project.addZone(corners: [Point2(1, 1), Point2(3, 1), Point2(3, 2)]))
        let view = SavedView(name: "Den", scope: .room(roomID), mode: .plan2D)
        project.views = [view]
        let placement = try XCTUnwrap(project.zonePlacements(for: view).first)
        XCTAssertEqual(placement.zoneID, zoneID)
        let proj = try XCTUnwrap(project.projection(for: view))
        let expected = try XCTUnwrap(proj.normalized(for: Point3(3, 0, 2)))
        XCTAssertEqual(placement.outline[2].x, expected.x, accuracy: 1e-9)
        XCTAssertEqual(placement.outline[2].y, expected.y, accuracy: 1e-9)
        // A 3D view places the same three corners, all inside the picture.
        let angled = SavedView(name: "Den 3D", scope: .room(roomID), mode: .dollhouse3D)
        let outline = try XCTUnwrap(project.zonePlacements(for: angled).first).outline
        XCTAssertEqual(outline.count, 3)
        XCTAssertTrue(outline.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) })
    }

    func testDashboardControlsDependOnTheKindOfDevice() throws {
        var (project, roomID) = oneRoomHouse()
        func add(_ kind: DeviceKind, _ entity: String, _ x: Double) {
            project.devices.append(Device(name: kind.label, entityID: entity, kind: kind, roomID: roomID, position: Point2(x, 0)))
        }
        add(.lock, "lock.front_door", -1.5)
        add(.temperatureSensor, "sensor.den_temperature", -0.5)
        add(.thermostat, "climate.den", 0.5)
        add(.motionSensor, "binary_sensor.den_motion", 1.5)
        project.views = [SavedView(name: "Den", scope: .room(roomID), mode: .plan2D)]

        /// The lines of the YAML that describe one entity's main element.
        func element(_ entity: String, in yaml: String) -> String {
            let blocks = yaml.components(separatedBy: "  - type: ")
            return blocks.first { $0.contains("entity: \(entity)\n") && !$0.hasPrefix("conditional") } ?? ""
        }
        var yaml = try XCTUnwrap(HAExporter.files(project: project, views: exported(project)).textFiles["cards/den.yaml"])
        XCTAssertTrue(element("lock.front_door", in: yaml).hasPrefix("state-icon"))
        XCTAssertTrue(element("lock.front_door", in: yaml).contains("tap_action:\n      action: more-info"), "a lock opens the pop-up by default")
        XCTAssertFalse(element("lock.front_door", in: yaml).contains("icon: mdi:"), "Home Assistant picks the open/closed padlock")
        XCTAssertTrue(element("binary_sensor.den_motion", in: yaml).contains("tap_action:\n      action: more-info"))
        XCTAssertTrue(element("binary_sensor.den_motion", in: yaml).contains("icon: mdi:motion-sensor"))
        XCTAssertTrue(element("sensor.den_temperature", in: yaml).hasPrefix("state-label"))
        XCTAssertFalse(element("sensor.den_temperature", in: yaml).contains("attribute:"))
        XCTAssertTrue(element("climate.den", in: yaml).contains("attribute: current_temperature"))
        XCTAssertFalse(yaml.contains("action: toggle"), "nothing in this room toggles on a tap")

        // With the project setting switched on, the lock (and only the lock) toggles on one tap.
        project.homeAssistant.locksToggleOnTap = true
        let files = HAExporter.files(project: project, views: exported(project))
        yaml = try XCTUnwrap(files.textFiles["cards/den.yaml"])
        XCTAssertTrue(element("lock.front_door", in: yaml).contains("tap_action:\n      action: toggle"))
        XCTAssertTrue(element("binary_sensor.den_motion", in: yaml).contains("tap_action:\n      action: more-info"))
        XCTAssertTrue(try XCTUnwrap(files.textFiles["README.md"]).contains("ONE TAP"))
        XCTAssertTrue(files.manifest.skippedDevices.isEmpty)

        // The same indentation rules as the rest of the dashboard.
        var previousIndent = 0
        for line in yaml.split(separator: "\n") where !line.hasPrefix("#") {
            let indent = line.prefix { $0 == " " }.count
            XCTAssertEqual(indent % 2, 0, "odd indentation: \(line)")
            XCTAssertLessThanOrEqual(indent, previousIndent + 4, "indentation jumps too far: \(line)")
            previousIndent = indent
        }
    }

    func testZonesAreWrittenBeneathTheControlsAndUnlinkedOnesAreReported() throws {
        var (project, roomID) = oneRoomHouse()
        project.devices.append(Device(name: "Lamp", entityID: "light.den_lamp", kind: .lamp, roomID: roomID, position: .zero))
        let linked = try XCTUnwrap(project.addZone(corners: [Point2(1, 1), Point2(3, 1), Point2(3, 2)]))
        project.updateZone(linked) { $0.entityID = "light.den_lamp"; $0.name = "Lamp Glow" }
        project.addZone(corners: [Point2(0.2, 0.2), Point2(0.8, 0.2), Point2(0.8, 0.8)])      // never linked
        let view = SavedView(name: "Den", scope: .room(roomID), mode: .plan2D)
        project.views = [view]
        var exportedView = exported(project)[0]
        exportedView.zones = [ExportedZone(name: "Lamp Glow", entityID: "light.den_lamp", imageFileName: "den-zone-1.png",
                                           imageHash: "zz", x: 0.5, y: 0.4, width: 0.25)]
        let files = HAExporter.files(project: project, views: [exportedView])
        let yaml = try XCTUnwrap(files.textFiles["cards/den.yaml"])
        XCTAssertTrue(yaml.contains("image: /local/mapper/smart/den-zone-1.png?v=zz"))
        XCTAssertTrue(yaml.contains("state: \"on\""))
        XCTAssertTrue(yaml.contains("width: 25.00%"))
        let glow = try XCTUnwrap(yaml.range(of: "den-zone-1.png")), control = try XCTUnwrap(yaml.range(of: "type: state-icon"))
        XCTAssertLessThan(glow.lowerBound, control.lowerBound, "the glow is listed first, so it is drawn underneath")
        XCTAssertEqual(files.manifest.skippedDevices.count, 1)
        XCTAssertTrue(files.manifest.skippedDevices[0].hasPrefix("Zone Den Zone 2"))
        XCTAssertTrue(project.deviceWarnings().contains { $0.hasPrefix("Zone Den Zone 2") })
        XCTAssertTrue(try XCTUnwrap(files.textFiles["preview.html"]).contains("den-zone-1.png"))
    }
}

final class StructureTests: XCTestCase {

    func testSplittingAWallKeepsTheRoomClosedAndSharesOutItsOpenings() throws {
        var project = HouseProject(name: "Split")
        let roomID = project.addRectangularRoom(name: "Den", center: .zero, width: 6, depth: 4)
        let north = try XCTUnwrap(project.room(roomID)?.walls[0])
        project.addOpening(Opening(kind: .window, offset: 1.0, width: 1.0), toWall: north.id)
        project.addOpening(Opening(kind: .door, offset: 5.0, width: 0.8), toWall: north.id)
        let areaBefore = try XCTUnwrap(project.room(roomID)).area

        XCTAssertNil(project.splitWall(north.id, at: 1.2), "inside the window")
        XCTAssertNil(project.splitWall(north.id, at: 0.05), "too close to the end")
        let secondID = try XCTUnwrap(project.splitWall(north.id, at: 3.0))

        let room = try XCTUnwrap(project.room(roomID))
        XCTAssertEqual(room.walls.count, 5)
        XCTAssertTrue(room.hasClosedPerimeter)
        XCTAssertEqual(room.area, areaBefore, accuracy: 1e-9)
        let first = try XCTUnwrap(project.wall(north.id)), second = try XCTUnwrap(project.wall(secondID))
        XCTAssertEqual(first.length, 3, accuracy: 1e-9)
        XCTAssertEqual(second.length, 3, accuracy: 1e-9)
        XCTAssertEqual(first.end, second.start)
        XCTAssertEqual(first.openings.map(\.kind), [.window])
        XCTAssertEqual(second.openings.map(\.kind), [.door])
        XCTAssertEqual(second.openings[0].offset, 2.0, accuracy: 1e-9, "now measured from the new corner")

        // Pulling the new corner outwards makes a five-sided room that is bigger than before.
        project.moveCorner(inRoom: roomID, from: first.end, to: first.end + Point2(0, -1))
        let reshaped = try XCTUnwrap(project.room(roomID))
        XCTAssertTrue(reshaped.hasClosedPerimeter)
        XCTAssertEqual(reshaped.floorPolygon.count, 5)
        XCTAssertGreaterThan(reshaped.area, areaBefore + 2.9)
    }

    func testFloorsKeepTheirOwnRoomsDevicesAndViews() throws {
        var project = SampleHouse.make()
        let groundRooms = project.floors[0].rooms.count, groundDevices = project.devices.count
        let upstairs = project.addFloor(name: "Upstairs", copyingLayoutOf: 0)
        XCTAssertEqual(upstairs, 1)
        XCTAssertEqual(project.floors[1].rooms.count, groundRooms)
        XCTAssertTrue(project.floors[1].rooms.allSatisfy { $0.furniture.isEmpty && $0.zoneList.isEmpty && $0.walls.allSatisfy { $0.openings.isEmpty } })
        XCTAssertTrue(Set(project.floors[1].rooms.map(\.id)).isDisjoint(with: project.floors[0].rooms.map(\.id)), "copies get their own ids")
        XCTAssertGreaterThan(project.floors[1].elevation, 2.4)

        let scope = project.scope(forFloor: 1)
        XCTAssertEqual(scope, .floor(project.floors[1].id))
        XCTAssertEqual(project.scope(forFloor: 0), .wholeHouse)
        XCTAssertEqual(project.rooms(in: scope).map(\.id), project.floors[1].rooms.map(\.id))
        XCTAssertEqual(project.name(of: scope), "Upstairs")

        // The same spot on the plan is a different room on each floor.
        let below = try XCTUnwrap(project.roomID(at: Point2(0, 0), onFloor: 0))
        let above = try XCTUnwrap(project.roomID(at: Point2(0, 0), onFloor: 1))
        XCTAssertNotEqual(below, above)
        XCTAssertEqual(project.floorIndex(for: .room(above)), 1)

        // A device upstairs belongs to the upstairs view only.
        project.devices.append(Device(name: "Landing Light", entityID: "light.landing", kind: .ceilingLight, roomID: above, position: .zero))
        XCTAssertEqual(project.devices(in: scope).map(\.entityID), ["light.landing"])
        XCTAssertEqual(project.devices(in: .wholeHouse).count, groundDevices)
        var view = SavedView(name: "Upstairs", scope: scope, mode: .plan2D)
        view.showRoomLabels = true
        project.views.append(view)
        XCTAssertEqual(project.controlPlacements(for: view).map(\.entityID), ["light.landing"])
        XCTAssertEqual(Set(project.roomLabelPlacements(for: view).map(\.roomID)), Set(project.floors[1].rooms.map(\.id)))
        XCTAssertNotNil(project.projection(for: view))

        // An empty new floor, and a house file with two floors, both survive saving and reopening.
        project.addFloor(name: "Attic")
        XCTAssertTrue(project.floors[2].rooms.isEmpty)
        let reopened = try JSONDecoder().decode(HouseProject.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(reopened, project)

        // Deleting the upstairs floor takes its rooms, device and view with it and leaves the ground floor alone.
        let viewsBefore = project.views.count
        project.deleteFloor(1)
        XCTAssertEqual(project.floors.map(\.name), ["Ground Floor", "Attic"])
        XCTAssertEqual(project.devices.count, groundDevices)
        XCTAssertEqual(project.views.count, viewsBefore - 1)
        XCTAssertEqual(project.floors[0].rooms.count, groundRooms)
        // The last floor can never be deleted.
        project.deleteFloor(1); project.deleteFloor(0)
        XCTAssertEqual(project.floors.count, 1)
    }

    func testDeletingTheFirstFloorPromotesTheNextOne() throws {
        var project = SampleHouse.make()
        project.addFloor(name: "Upstairs", copyingLayoutOf: 0)
        let upstairsID = project.floors[1].id
        project.views.append(SavedView(name: "Up", scope: .floor(upstairsID), mode: .plan2D))
        project.deleteFloor(0)
        XCTAssertEqual(project.floors.map(\.id), [upstairsID])
        XCTAssertEqual(project.views.map(\.name), ["Up"], "every ground-floor view went with its floor")
        XCTAssertEqual(project.views[0].scope, .wholeHouse, "the remaining floor is now the first, so its view says so")
        XCTAssertTrue(project.devices.isEmpty)
    }

    func testRoomViewsGoHomeToTheirOwnFloorOnTheDashboard() throws {
        var project = HouseProject(name: "Two Floors")
        let hall = project.addRectangularRoom(name: "Hall", center: .zero, width: 4, depth: 3)
        project.addFloor(name: "Upstairs")
        let bedroom = project.addRectangularRoom(name: "Bedroom", center: .zero, width: 4, depth: 3, floor: 1)
        project.views = [SavedView(name: "Ground", scope: .wholeHouse, mode: .plan2D),
                         SavedView(name: "Upstairs", scope: project.scope(forFloor: 1), mode: .plan2D),
                         SavedView(name: "Hall", scope: .room(hall), mode: .plan2D),
                         SavedView(name: "Bedroom", scope: .room(bedroom), mode: .plan2D)]
        let exported = project.views.map {
            ExportedView(view: $0, imageFileName: "\(slug($0.name)).jpg", imageHash: "h",
                         controls: project.controlPlacements(for: $0), roomLabels: project.roomLabelPlacements(for: $0))
        }
        let files = HAExporter.files(project: project, views: exported).textFiles
        XCTAssertTrue(try XCTUnwrap(files["cards/bedroom.yaml"]).contains("navigation_path: /mapper-home/upstairs"))
        XCTAssertTrue(try XCTUnwrap(files["cards/hall.yaml"]).contains("navigation_path: /mapper-home/ground"))
        XCTAssertTrue(try XCTUnwrap(files["cards/upstairs.yaml"]).contains("navigation_path: /mapper-home/bedroom"))
        XCTAssertFalse(try XCTUnwrap(files["cards/upstairs.yaml"]).contains("/mapper-home/hall"))
    }

    func testTracingPictureScaleKeepsTheFirstPointFixed() {
        // A 1000 × 500 pixel picture, starting at 1 cm per pixel: 10 m × 5 m.
        var trace = TraceImage(fileName: "plan.png", origin: Point2(2, 3), pixelWidth: 1000, pixelHeight: 500, metresPerPixel: 0.01)
        XCTAssertEqual(trace.bounds.max.x, 12, accuracy: 1e-9)
        // Two points on it that are 4 m apart on the plan are really 8 m apart.
        trace.setScale(from: Point2(4, 4), to: Point2(8, 4), realLength: 8)
        XCTAssertEqual(trace.metresPerPixel, 0.02, accuracy: 1e-12)
        XCTAssertEqual(trace.origin.x, 0, accuracy: 1e-9, "the picture grew away from the first point, which stayed at x = 4")
        XCTAssertEqual(trace.origin.y, 2, accuracy: 1e-9)
        XCTAssertEqual(trace.bounds.max.x, 20, accuracy: 1e-9)
        // Nonsense input changes nothing.
        let before = trace
        trace.setScale(from: Point2(1, 1), to: Point2(1, 1), realLength: 3)
        XCTAssertEqual(trace, before)
    }
}

final class AnnotationTests: XCTestCase {

    func testLabelsCanBeAddedFoundChangedCopiedAndDeleted() throws {
        var project = SampleHouse.make()
        project.addFloor(name: "Upstairs")
        let id = try XCTUnwrap(project.addLabel("Fuse box", at: Point2(1, 1)))
        let upstairs = try XCTUnwrap(project.addLabel("Loft hatch", at: Point2(1, 1), onFloor: 1))
        XCTAssertNil(project.addLabel("Nowhere", at: .zero, onFloor: 7))

        // The same spot holds a different label on each floor.
        XCTAssertEqual(project.labelID(at: Point2(1.2, 1.05), onFloor: 0), id)
        XCTAssertEqual(project.labelID(at: Point2(1.2, 1.05), onFloor: 1), upstairs)
        XCTAssertNil(project.labelID(at: Point2(1, 2), onFloor: 0), "below the text")

        project.updateLabel(id) { $0.text = "Fuse box (main)"; $0.textHeight = 0.5 }
        XCTAssertEqual(project.label(id)?.text, "Fuse box (main)")
        XCTAssertNotNil(project.labelID(at: Point2(1, 1.3), onFloor: 0), "bigger text covers more of the plan")

        let copy = try XCTUnwrap(project.duplicateLabel(id))
        XCTAssertNotEqual(copy, id)
        XCTAssertEqual(project.floors[0].labelList.count, 2)
        XCTAssertGreaterThan(try XCTUnwrap(project.label(copy)).position.y, 1)

        // Labels survive saving and reopening, and deleting one leaves the others.
        let reopened = try JSONDecoder().decode(HouseProject.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(reopened, project)
        project.deleteLabel(id)
        XCTAssertNil(project.label(id))
        XCTAssertEqual(project.floors[0].labelList.map(\.id), [copy])
        XCTAssertEqual(project.floors[1].labelList.count, 1)
    }

    func testADimensionLineMeasuresAndSitsOutsideTheRoom() throws {
        var project = HouseProject(name: "Dims")
        project.addRectangularRoom(name: "Den", center: .zero, width: 6, depth: 4)      // x -3...3, y -2...2
        // Along the top wall, in either direction, the line is set off above the room (y < -2), not inside it.
        for (start, end) in [(Point2(-3, -2), Point2(3, -2)), (Point2(3, -2), Point2(-3, -2))] {
            let id = try XCTUnwrap(project.addDimension(from: start, to: end))
            let dimension = try XCTUnwrap(project.dimension(id))
            XCTAssertEqual(dimension.length, 6, accuracy: 1e-9)
            XCTAssertEqual(dimension.lineStart.y, -2.75, accuracy: 1e-9)
            XCTAssertEqual(dimension.lineStart.x, start.x, accuracy: 1e-9)
        }
        XCTAssertNil(project.addDimension(from: Point2(1, 1), to: Point2(1.01, 1)), "too short to be a measurement")

        // Clicking finds the drawn line, not the wall it measures.
        let id = try XCTUnwrap(project.floors[0].dimensionList.first?.id)
        XCTAssertNotNil(project.dimensionID(at: Point2(0, -2.8), onFloor: 0, tolerance: 0.1))
        XCTAssertNil(project.dimensionID(at: Point2(0, -2), onFloor: 0, tolerance: 0.1))
        XCTAssertNil(project.dimensionID(at: Point2(4, -2.75), onFloor: 0, tolerance: 0.1), "past the end of the line")

        // Moving an end changes the length; changing the offset moves the line but not the length.
        project.updateDimension(id) { $0.end = Point2(1, -2); $0.offset = 1 }
        let changed = try XCTUnwrap(project.dimension(id))
        XCTAssertEqual(changed.length, 4, accuracy: 1e-9)
        XCTAssertEqual(abs(changed.lineStart.y - changed.start.y), 1, accuracy: 1e-9)

        // A printed plan has to make room for annotations that stick out past the walls.
        let plain = try XCTUnwrap(project.drawingBounds(of: .wholeHouse, includingAnnotations: false))
        let with = try XCTUnwrap(project.drawingBounds(of: .wholeHouse, includingAnnotations: true))
        XCTAssertLessThan(with.min.y, plain.min.y - 0.3)

        let reopened = try JSONDecoder().decode(HouseProject.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(reopened, project)
        project.deleteDimension(id)
        XCTAssertEqual(project.floors[0].dimensionList.count, 1)
    }

    func testHouseFilesFromBeforeAnnotationsStillOpen() throws {
        // A saved floor with no "labels" or "dimensions" entries at all.
        let project = SampleHouse.make()
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(project)) as? [String: Any])
        var floors = try XCTUnwrap(json["floors"] as? [[String: Any]])
        floors[0].removeValue(forKey: "labels"); floors[0].removeValue(forKey: "dimensions"); floors[0].removeValue(forKey: "traceImage")
        json["floors"] = floors
        let reopened = try JSONDecoder().decode(HouseProject.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertTrue(reopened.floors[0].labelList.isEmpty && reopened.floors[0].dimensionList.isEmpty)
        XCTAssertEqual(reopened.floors[0].rooms.count, project.floors[0].rooms.count)
    }
}

final class OpeningShapeTests: XCTestCase {

    func testEveryStyleHasASensibleStandardSizeAndMenuPlace() {
        for style in OpeningStyle.allCases {
            let size = style.standardSize
            XCTAssertGreaterThan(size.width, 0.3, "\(style)")
            XCTAssertLessThanOrEqual(size.sill + size.height, 2.45, "\(style) must fit under a standard 8 ft ceiling")
            XCTAssertFalse(style.label.isEmpty)
            // A new opening of this style comes out at the standard size and is drawn as that style
            // (except the arched opening, which becomes a plain opening with an arched top).
            let opening = Opening(kind: style.kind, style: style, offset: 2)
            XCTAssertEqual(opening.width, size.width)
            if style == .archway {
                XCTAssertNil(opening.resolvedStyle); XCTAssertEqual(opening.topShape, .arched)
            } else {
                XCTAssertEqual(opening.resolvedStyle, style)
            }
        }
        // Every style appears exactly once in its kind's menu.
        for kind in OpeningKind.allCases {
            let listed = OpeningStyle.menuGroups(for: kind).flatMap(\.styles)
            XCTAssertEqual(Set(listed), Set(OpeningStyle.styles(for: kind)))
            XCTAssertEqual(listed.count, OpeningStyle.styles(for: kind).count)
        }
        XCTAssertEqual(OpeningStyle.styles(for: .door).count, 16)
        XCTAssertEqual(OpeningStyle.styles(for: .window).count, 14)
    }

    func testTheHoleFollowsItsShape() {
        // A plain door: the same rectangle all the way across.
        var door = Opening(kind: .door, style: .hinged, offset: 2, width: 1.0, height: 2.0)
        XCTAssertFalse(door.isShaped)
        XCTAssertEqual(door.holeEdges(at: 0).top, 2.0); XCTAssertEqual(door.holeEdges(at: 0.5).top, 2.0)

        // A round top is a half circle: full height in the middle, and lower by its radius (half the width) at the sides.
        door.topShape = .round
        XCTAssertTrue(door.isShaped)
        XCTAssertEqual(door.holeEdges(at: 0.5).top, 2.0, accuracy: 1e-9)
        XCTAssertEqual(door.holeEdges(at: 0).top, 1.5, accuracy: 1e-9)
        XCTAssertEqual(door.holeEdges(at: 1).top, 1.5, accuracy: 1e-9)
        XCTAssertEqual(door.holeEdges(at: 0.25).top, 1.5 + 0.5 * (0.75).squareRoot(), accuracy: 1e-9, "a point on the circle")
        XCTAssertEqual(door.holeEdges(at: 0.3).bottom, 0)

        // A gentle arch rises a quarter of the width.
        door.topShape = .arched
        XCTAssertEqual(door.holeEdges(at: 0).top, 1.75, accuracy: 1e-9)
        XCTAssertEqual(door.holeEdges(at: 0.5).top, 2.0, accuracy: 1e-9)

        // A round window is a circle: it closes to a point at each side.
        let porthole = Opening(kind: .window, style: .round, offset: 2, width: 0.6, height: 0.6, sill: 1.5)
        XCTAssertTrue(porthole.isShaped)
        XCTAssertEqual(porthole.holeEdges(at: 0.5).bottom, 1.5, accuracy: 1e-9)
        XCTAssertEqual(porthole.holeEdges(at: 0.5).top, 2.1, accuracy: 1e-9)
        XCTAssertEqual(porthole.holeEdges(at: 0).bottom, 1.8, accuracy: 1e-9)
        XCTAssertEqual(porthole.holeEdges(at: 0).top, 1.8, accuracy: 1e-9)
        // A half-round window is flat along the bottom.
        let fan = Opening(kind: .window, style: .halfRound, offset: 2)
        XCTAssertEqual(fan.holeEdges(at: 0.1).bottom, fan.sill)
        XCTAssertEqual(fan.holeEdges(at: 0.5).top, fan.sill + fan.height, accuracy: 1e-9)
        // Styles with their own outline ignore a chosen top shape.
        var bay = Opening(kind: .window, style: .bay, offset: 2)
        bay.topShape = .round
        XCTAssertFalse(bay.isShaped)
    }

    func testSidelightsAndTransomsKeepTheDoorItsSize() {
        var door = Opening(kind: .door, style: .hinged, offset: 2)        // 0.81 m × 2.03 m
        XCTAssertFalse(door.hasGlass)
        door.setSidelights(.both)
        XCTAssertEqual(door.width, 0.81 + 0.6, accuracy: 1e-9)
        XCTAssertEqual(door.sidelightWidths.start, 0.3); XCTAssertEqual(door.sidelightWidths.end, 0.3)
        XCTAssertTrue(door.hasGlass)
        door.setSidelights(.start)
        XCTAssertEqual(door.width, 0.81 + 0.3, accuracy: 1e-9)
        XCTAssertEqual(door.sidelightWidths.end, 0)
        door.setSidelights(.none)
        XCTAssertEqual(door.width, 0.81, accuracy: 1e-9)
        XCTAssertNil(door.sidelights)

        door.setTransom(true); door.setTransom(true)       // asking twice adds it once
        XCTAssertEqual(door.height, 2.03 + 0.36, accuracy: 1e-9)
        XCTAssertEqual(door.transom, 0.36)
        door.setTransom(false)
        XCTAssertEqual(door.height, 2.03, accuracy: 1e-9)
        XCTAssertEqual(door.transom, 0)

        // The ready-made entry door: a 36" door between two 12" sidelights.
        let entry = Opening(kind: .door, style: .entry, offset: 2)
        XCTAssertEqual(entry.width - entry.sidelightWidths.start - entry.sidelightWidths.end, 0.92, accuracy: 0.01)
        // Windows have neither; squeezed sidelights shrink rather than swallow the door.
        var window = Opening(kind: .window, style: .fixed, offset: 2)
        window.sidelights = .both; window.transomHeight = 0.4
        XCTAssertEqual(window.sidelightWidths.start, 0); XCTAssertEqual(window.transom, 0)
        var narrow = Opening(kind: .door, style: .hinged, offset: 2, width: 0.8)
        narrow.sidelights = .both
        XCTAssertEqual(narrow.sidelightWidths.start, 0.1, accuracy: 1e-9, "0.6 m of door is always kept")
    }

    func testBayAndBowWindowsStandOutFromTheWall() {
        let bay = Opening(kind: .window, style: .bay, offset: 2)
        let outline = bay.projectionOutline
        XCTAssertEqual(outline.count, 4, "three flat sides")
        XCTAssertEqual(outline.first, Point2(0, 0)); XCTAssertEqual(outline.last?.x, bay.width); XCTAssertEqual(outline.last?.y, 0)
        XCTAssertEqual(outline[1].y, 0.45, accuracy: 1e-9); XCTAssertEqual(outline[2].y, 0.45, accuracy: 1e-9)
        let bow = Opening(kind: .window, style: .bow, offset: 2)
        XCTAssertEqual(bow.projectionOutline.count, 6, "five sides")
        XCTAssertEqual(bow.projectionOutline.map(\.y).max() ?? 0, 0.4 * sin(.pi * 0.4), accuracy: 1e-9)
        XCTAssertEqual(bow.projectionOutline.last?.y ?? 1, 0, accuracy: 1e-9)
        XCTAssertTrue(Opening(kind: .window, style: .fixed, offset: 2).projectionOutline.isEmpty)
    }

    func testDetailsAreSavedAndOldFilesStillOpen() throws {
        var project = HouseProject(name: "Details")
        let roomID = project.addRectangularRoom(name: "Hall", center: .zero, width: 5, depth: 4)
        let wall = try XCTUnwrap(project.room(roomID)?.walls[0])
        var door = Opening(kind: .door, style: .entry, offset: 2.5)
        door.topShape = .arched; door.grille = .prairie; door.setTransom(true)
        project.addOpening(door, toWall: wall.id)
        let reopened = try JSONDecoder().decode(HouseProject.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(reopened, project)
        let saved = try XCTUnwrap(reopened.room(roomID)?.walls[0].openings.first)
        XCTAssertEqual(saved.topShape, .arched); XCTAssertEqual(saved.sidelights, .both)
        XCTAssertEqual(saved.grille, .prairie); XCTAssertEqual(saved.transomHeight, 0.36)

        // A door saved before any of this existed has none of the new entries, and opens as a plain door.
        let old = #"{"id":"11111111-1111-1111-1111-111111111111","kind":"door","offset":1,"width":0.81,"height":2.03,"sill":0,"style":"hinged"}"#
        let plain = try JSONDecoder().decode(Opening.self, from: Data(old.utf8))
        XCTAssertFalse(plain.isShaped); XCTAssertEqual(plain.transom, 0); XCTAssertEqual(plain.sidelightWidths.start, 0)
        XCTAssertNil(plain.grille)
    }

    func testADoorBetweenTwoRoomsKeepsItsDetailsOnBothSides() throws {
        // Two rooms side by side share a wall; a door put in one appears in the other.
        var project = HouseProject(name: "Pair")
        let left = project.addRectangularRoom(name: "Left", center: Point2(-2, 0), width: 4, depth: 4)
        _ = project.addRectangularRoom(name: "Right", center: Point2(2.1, 0), width: 4, depth: 4)
        let shared = try XCTUnwrap(project.floors[0].sharedWalls().first)
        let wallID = project.room(left)!.walls.contains { $0.id == shared.a.wallID } ? shared.a.wallID : shared.b.wallID
        var door = Opening(kind: .door, style: .hinged, offset: 2)
        door.setSidelights(.start); door.topShape = .round; door.grille = .grid; door.setTransom(true)
        project.addOpening(door, toWall: wallID)
        project.updateOpening(door.id) { _ in }        // any change brings the twin up to date
        let mine = try XCTUnwrap(project.opening(door.id))
        let twinID = try XCTUnwrap(mine.linkedOpeningID)
        let twin = try XCTUnwrap(project.opening(twinID))
        XCTAssertEqual(twin.topShape, .round); XCTAssertEqual(twin.grille, .grid); XCTAssertEqual(twin.transomHeight, mine.transomHeight)
        XCTAssertEqual(twin.width, mine.width, accuracy: 1e-9)
        // The sidelight is at the same end of the real wall: the twin calls that end "start" only if its wall runs the same way.
        let myWall = try XCTUnwrap(project.wall(wallID)), twinWall = try XCTUnwrap(project.openingLocation(twinID).map { project.floors[$0.path.floor].rooms[$0.path.room].walls[$0.wall] })
        let myRoom = try XCTUnwrap(project.room(left)), twinRoom = try XCTUnwrap(project.openingLocation(twinID).map { project.floors[$0.path.floor].rooms[$0.path.room] })
        let sameWay = myRoom.toWorld(myWall.end).distance(to: twinRoom.toWorld(twinWall.end)) < myRoom.toWorld(myWall.end).distance(to: twinRoom.toWorld(twinWall.start))
        XCTAssertEqual(twin.sidelights, sameWay ? .start : .end)
    }
}

final class LibraryAndCurveTests: XCTestCase {

    func testEveryLibraryPieceIsWellFormed() {
        XCTAssertEqual(Set(FurnitureCatalog.all.map(\.id)).count, FurnitureCatalog.all.count, "ids must be unique")
        for entry in FurnitureCatalog.all {
            let piece = FurnitureCatalog.make(entry.id, at: .zero)
            XCTAssertEqual(piece.kind, entry.id); XCTAssertEqual(piece.elevation, entry.elevation)
            let parts = entry.parts(for: piece)
            // Mesh pieces (the Kenney kit) have triangles in place of parts; KenneyLibraryTests checks those.
            XCTAssertFalse(parts.isEmpty && entry.mesh.isEmpty, "\(entry.id) has nothing to draw")
            for part in parts {
                // Parts live in a unit box; a little overhang (a counter top's lip) is fine, a stray part is a typo.
                XCTAssertLessThanOrEqual(abs(part.center.x) + part.size.x / 2, 0.85, "\(entry.id)")
                XCTAssertLessThanOrEqual(abs(part.center.z) + part.size.z / 2, 0.85, "\(entry.id)")
                XCTAssertGreaterThan(part.size.x, 0, entry.id); XCTAssertGreaterThan(part.size.y, 0, entry.id); XCTAssertGreaterThan(part.size.z, 0, entry.id)
                XCTAssertGreaterThanOrEqual(part.center.y - part.size.y / 2, -0.01, "\(entry.id) goes below the floor")
                XCTAssertLessThanOrEqual(part.center.y + part.size.y / 2, 1.25, "\(entry.id)")
            }
        }
        for category in ["Stairs", "Structure", "Kitchen", "Utility", "Leisure", "Outdoors"] {
            XCTAssertTrue(FurnitureCatalog.categories.contains(category), category)
        }
        // Things that hang overhead start up the wall and are marked so the plan draws them as an outline.
        for id in ["upperCabinet", "beam", "skylight", "rangeHood", "closetRod"] {
            XCTAssertTrue(FurnitureCatalog.item(id).isOverhead, id); XCTAssertGreaterThan(FurnitureCatalog.item(id).elevation, 1.3, id)
        }
        XCTAssertFalse(FurnitureCatalog.item("sofa").isOverhead)
    }

    func testStairsKnowWhichWayIsUp() {
        let stairs = FurnitureCatalog.all.filter(\.isStairs)
        XCTAssertEqual(Set(stairs.map(\.id)), ["stairs", "stairsL", "stairsU", "stairsSpiral", "steps", "ramp"])
        for entry in stairs {
            let piece = FurnitureCatalog.make(entry.id, at: .zero)
            let climb = entry.climbPath(for: piece)
            XCTAssertGreaterThanOrEqual(climb.count, 2, entry.id)
            for point in climb {       // the arrow stays on the staircase
                XCTAssertLessThanOrEqual(abs(point.x), piece.size.width / 2 + 1e-9, entry.id)
                XCTAssertLessThanOrEqual(abs(point.y), piece.size.depth / 2 + 1e-9, entry.id)
            }
            // The parts really do climb: the highest part is near the end of the climb line, the lowest near its start.
            let parts = entry.parts(for: piece).filter { $0.shape == .box }
            func spot(_ part: FurniturePart) -> Point2 { Point2(part.center.x * piece.size.width, part.center.z * piece.size.depth) }
            let top = parts.max { $0.center.y + $0.size.y / 2 < $1.center.y + $1.size.y / 2 }!
            let bottom = parts.min { $0.center.y + $0.size.y / 2 < $1.center.y + $1.size.y / 2 }!
            XCTAssertLessThan(spot(top).distance(to: climb.last!), spot(top).distance(to: climb.first!), "\(entry.id): top step should be at the arrow's tip")
            if entry.id != "stairsSpiral" {        // (a spiral ends almost above where it starts)
                XCTAssertLessThan(spot(bottom).distance(to: climb.first!), spot(bottom).distance(to: climb.last!), entry.id)
            }
        }
        XCTAssertTrue(FurnitureCatalog.item("sofa").climbPath(for: FurnitureCatalog.make("sofa", at: .zero)).isEmpty)

        // Turning an L-shaped stair the other way mirrors it.
        var left = FurnitureCatalog.make("stairsL", at: .zero); left.options = ["turn": 0]
        var right = FurnitureCatalog.make("stairsL", at: .zero); right.options = ["turn": 1]
        let entry = FurnitureCatalog.item("stairsL")
        XCTAssertEqual(entry.climbPath(for: left).last!.x, -entry.climbPath(for: right).last!.x, accuracy: 1e-9)
        XCTAssertEqual(entry.parts(for: left).map { -$0.center.x }, entry.parts(for: right).map(\.center.x))
    }

    func testCurvingAWallBendsOneWallIntoAnArc() throws {
        var project = HouseProject(name: "Curve")
        let roomID = project.addRectangularRoom(name: "Den", center: .zero, width: 6, depth: 4)
        let before = try XCTUnwrap(project.room(roomID))
        let wall = before.walls[0]
        let out = before.outwardNormal(of: wall)
        XCTAssertEqual(wall.length, 6, accuracy: 1e-9); XCTAssertFalse(wall.isCurved)

        XCTAssertTrue(project.curveWall(wall.id, bulge: 1.0))
        var room = try XCTUnwrap(project.room(roomID))
        XCTAssertEqual(room.walls.count, 4, "still one wall, not a row of short ones")
        let curved = room.walls[0]
        XCTAssertTrue(curved.isCurved); XCTAssertEqual(curved.start, wall.start); XCTAssertEqual(curved.end, wall.end)
        XCTAssertEqual(room.outwardBulge(of: curved), 1.0, accuracy: 1e-9)
        // The middle of the wall is its old middle pushed out by the bulge.
        XCTAssertEqual(curved.apex.distance(to: wall.midpoint + out * 1.0), 0, accuracy: 1e-9)
        // With a 6 m wall and a 1 m bulge the circle's radius is (3² + 1²) / 2 = 5 m,
        // and the wall's length round the curve is 5 × 2 × asin(3/5) = 6.435 m.
        let arc = try XCTUnwrap(curved.arc)
        XCTAssertEqual(arc.radius, 5, accuracy: 1e-9)
        XCTAssertEqual(arc.centre.distance(to: wall.midpoint - out * 4), 0, accuracy: 1e-9)
        XCTAssertEqual(curved.length, 10 * asin(0.6), accuracy: 1e-9)
        XCTAssertEqual(curved.point(at: 0).distance(to: wall.start), 0, accuracy: 1e-9)
        XCTAssertEqual(curved.point(at: curved.length).distance(to: wall.end), 0, accuracy: 1e-9)
        // Measuring back: the spot nearest a point is found along the curve.
        // (30 cm straight out from the curve, which is the direction away from the circle's centre.)
        let nearby = curved.point(at: 2.2) + (curved.point(at: 2.2) - arc.centre).normalized * 0.3
        XCTAssertEqual(curved.offset(along: nearby), 2.2, accuracy: 1e-9)
        XCTAssertEqual(curved.distance(to: nearby), 0.3, accuracy: 1e-9)
        XCTAssertEqual(curved.distance(to: curved.apex), 0, accuracy: 1e-9)

        // The floor follows the curve: the room gains the area between the arc and the straight wall (4.09 m²).
        XCTAssertTrue(room.hasClosedPerimeter)
        XCTAssertEqual(room.area - before.area, 25 * asin(0.6) - 12, accuracy: 0.06)
        XCTAssertTrue(polygonContains(room.floorPolygon, wall.midpoint + out * 0.8), "a spot in the bay is inside the room")
        XCTAssertEqual(try XCTUnwrap(room.worldBounds).height - (try XCTUnwrap(before.worldBounds)).height, 1.0, accuracy: 0.02)

        // For drawing, the curve is a row of straight facets that all carry the wall's id and meet end to end.
        let facets = curved.facets()
        XCTAssertGreaterThan(facets.count, 8)
        XCTAssertTrue(facets.allSatisfy { $0.id == wall.id && !$0.isCurved })
        XCTAssertEqual(facets.first?.start, wall.start); XCTAssertEqual(facets.last?.end, wall.end)
        for (a, b) in zip(facets, facets.dropFirst()) { XCTAssertEqual(a.end.distance(to: b.start), 0, accuracy: 1e-9) }
        for facet in facets { XCTAssertEqual(facet.end.distance(to: arc.centre), 5, accuracy: 1e-9) }
        // Every facet agrees which way is out of the room, and the wedges between them are small.
        let faceted = room.faceted
        for facet in facets {
            XCTAssertGreaterThan(faceted.outwardNormal(of: facet).dot((facet.midpoint - arc.centre).normalized), 0.99)
            let ext = faceted.cornerExtensions(of: facet)
            XCTAssertLessThan(ext.start, 0.12); XCTAssertLessThan(ext.end, 0.12)
        }

        // A curved wall can hold a door. It gets one flat facet exactly its width, in the right place.
        var door = Opening(kind: .door, offset: curved.length / 2); door.width = 0.9
        let doorID = try XCTUnwrap(project.addOpening(door, toWall: wall.id))
        room = try XCTUnwrap(project.room(roomID))
        let withDoor = room.walls[0].facets()
        let holders = withDoor.filter { !$0.openings.isEmpty }
        XCTAssertEqual(holders.count, 1)
        let holder = try XCTUnwrap(holders.first)
        XCTAssertEqual(holder.openings[0].id, doorID)
        XCTAssertEqual(holder.openings[0].width, holder.length, accuracy: 1e-9)
        XCTAssertEqual(holder.length, 2 * 5 * sin(0.9 / 5 / 2), accuracy: 1e-9, "the straight line across 0.9 m of curve")
        XCTAssertEqual(holder.midpoint.distance(to: room.walls[0].apex), 0, accuracy: 0.03)

        // Changing the curve keeps the door in the middle; straightening puts everything back.
        XCTAssertTrue(project.curveWall(wall.id, bulge: -0.5))
        room = try XCTUnwrap(project.room(roomID))
        XCTAssertEqual(room.outwardBulge(of: room.walls[0]), -0.5, accuracy: 1e-9)
        XCTAssertEqual(room.walls[0].openings[0].offset, room.walls[0].length / 2, accuracy: 1e-9)
        XCTAssertLessThan(room.area, before.area)
        XCTAssertTrue(project.curveWall(wall.id, bulge: 0))
        room = try XCTUnwrap(project.room(roomID))
        XCTAssertFalse(room.walls[0].isCurved)
        XCTAssertEqual(room.area, before.area, accuracy: 1e-9)
        XCTAssertEqual(room.walls[0].openings[0].offset, 3, accuracy: 1e-9)

        // No wall bends past a half circle, and a tiny wall does not bend at all.
        XCTAssertTrue(project.curveWall(wall.id, bulge: 9))
        room = try XCTUnwrap(project.room(roomID))
        XCTAssertEqual(room.outwardBulge(of: room.walls[0]), 3, accuracy: 1e-9)
        XCTAssertEqual(room.walls[0].length, 3 * .pi, accuracy: 1e-9)
    }

    func testCurvedWallsSplitResizeAndSaveLikeOtherWalls() throws {
        var project = HouseProject(name: "Curve")
        let roomID = project.addRectangularRoom(name: "Den", center: .zero, width: 6, depth: 4)
        let wall = try XCTUnwrap(project.room(roomID)).walls[0]
        XCTAssertTrue(project.curveWall(wall.id, bulge: 1.0))
        let curved = try XCTUnwrap(project.wall(wall.id))
        let area = try XCTUnwrap(project.room(roomID)).area

        // Saving and opening keeps the curve; a house saved before curved walls existed still opens.
        let data = try JSONEncoder().encode(project)
        XCTAssertEqual(try JSONDecoder().decode(HouseProject.self, from: data).wall(wall.id)?.bulge, curved.bulge)
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(curved)) as? [String: Any])
        old.removeValue(forKey: "bulge")
        XCTAssertFalse(try JSONDecoder().decode(Wall.self, from: JSONSerialization.data(withJSONObject: old)).isCurved)

        // Adding a corner part-way keeps both halves on the same circle, so the room's shape does not change.
        let secondID = try XCTUnwrap(project.splitWall(wall.id, at: curved.length * 0.3))
        let first = try XCTUnwrap(project.wall(wall.id)), second = try XCTUnwrap(project.wall(secondID))
        XCTAssertEqual(first.arc?.radius ?? 0, 5, accuracy: 1e-9); XCTAssertEqual(second.arc?.radius ?? 0, 5, accuracy: 1e-9)
        XCTAssertEqual(first.length + second.length, curved.length, accuracy: 1e-9)
        XCTAssertEqual(first.end.distance(to: curved.point(at: curved.length * 0.3)), 0, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(project.room(roomID)).area, area, accuracy: 0.02)

        // Typing a new length scales the curve: twice as long, twice as deep, same shape.
        project.setWallLength(secondID, to: second.length * 2)
        let longer = try XCTUnwrap(project.wall(secondID))
        XCTAssertEqual(longer.length, second.length * 2, accuracy: 1e-9)
        XCTAssertEqual(longer.arc?.sweep ?? 0, second.arc?.sweep ?? 1, accuracy: 1e-9)

        // A curved wall between two rooms is not treated as one shared wall (it is drawn by its own room).
        var pair = HouseProject(name: "Pair")
        let a = pair.addRectangularRoom(name: "A", center: Point2(0, 0), width: 4, depth: 4)
        _ = pair.addRectangularRoom(name: "B", center: Point2(4.114, 0), width: 4, depth: 4)
        XCTAssertEqual(pair.floors[0].sharedWalls().count, 1)
        let sharedID = try XCTUnwrap(pair.floors[0].sharedWalls().first).a.wallID
        XCTAssertNotNil(pair.room(a))
        XCTAssertTrue(pair.curveWall(sharedID, bulge: -0.4))
        XCTAssertTrue(pair.floors[0].sharedWalls().isEmpty)
    }
}

final class FlatSpotTests: XCTestCase {

    func testAFloorCanBeCutIntoTrianglesRoundAHole() {
        func area(_ points: [Point2]) -> Double {
            stride(from: 0, to: points.count, by: 3).reduce(0) { $0 + abs(signedArea([points[$1], points[$1 + 1], points[$1 + 2]])) }
        }
        // An L-shaped floor of 5×4 with a 2×2 corner missing: 16 m².
        let floor = [Point2(0, 0), Point2(5, 0), Point2(5, 2), Point2(3, 2), Point2(3, 4), Point2(0, 4)]
        XCTAssertEqual(area(triangles(of: floor, cuttingOut: [])), 16, accuracy: 1e-9)
        // A 1×3 stairwell wholly inside it takes 3 m² away, whichever way round its corners are listed.
        let hole = [Point2(1, 0.5), Point2(2, 0.5), Point2(2, 3.5), Point2(1, 3.5)]
        let cut = triangles(of: floor, cuttingOut: [hole])
        XCTAssertEqual(area(cut), 13, accuracy: 1e-9)
        XCTAssertEqual(area(triangles(of: floor, cuttingOut: [hole.reversed()])), 13, accuracy: 1e-9)
        // No triangle that is left covers the middle of the hole.
        for i in stride(from: 0, to: cut.count, by: 3) {
            XCTAssertFalse(polygonContains([cut[i], cut[i + 1], cut[i + 2]], Point2(1.5, 2)))
        }
        // A hole that sticks out past the edge only removes the part that is on the floor (here 1×1 of a 2×1).
        XCTAssertEqual(area(triangles(of: floor, cuttingOut: [[Point2(4, 1), Point2(6, 1), Point2(6, 2), Point2(4, 2)]])), 15, accuracy: 1e-9)
        // Two holes, and a turned (diamond) one.
        XCTAssertEqual(area(triangles(of: floor, cuttingOut: [hole, [Point2(4, 0.5), Point2(4.5, 1), Point2(4, 1.5), Point2(3.5, 1)]])), 12.5, accuracy: 1e-9)
    }

    func testOnlyFullHeightStairsNeedAnOpeningAbove() throws {
        var project = HouseProject(name: "Stairs")
        let hall = project.addRectangularRoom(name: "Hall", center: Point2(10, 0), width: 6, depth: 6)
        project.addFurniture(FurnitureCatalog.make("steps", at: Point2(-2, 0)), toRoom: hall)
        project.addFurniture(FurnitureCatalog.make("sofa", at: Point2(2, 2)), toRoom: hall)
        XCTAssertTrue(project.stairOpenings(fromFloor: 0).isEmpty)
        var stairs = FurnitureCatalog.make("stairs", at: Point2(1, 0))       // 1.0 wide, 3.0 deep
        stairs.rotation = .pi / 2
        project.addFurniture(stairs, toRoom: hall)
        let openings = project.stairOpenings(fromFloor: 0)
        XCTAssertEqual(openings.count, 1)
        XCTAssertEqual(project.stairsReachingUp(fromFloor: 0).first?.item.kind, "stairs")
        // Turned a quarter turn, the 1×3 staircase covers 3 m across and 1 m deep, centred on (11, 0) in the house.
        let bounds = try XCTUnwrap(Bounds2(points: openings[0]))
        XCTAssertEqual(bounds.width, 3, accuracy: 1e-9); XCTAssertEqual(bounds.height, 1, accuracy: 1e-9)
        XCTAssertEqual(bounds.center.x, 11, accuracy: 1e-9); XCTAssertEqual(bounds.center.y, 0, accuracy: 1e-9)
        XCTAssertTrue(project.stairOpenings(fromFloor: 5).isEmpty)
    }

    func testControlsPushedAgainstTheEdgeOfThePictureDoNotPileUp() throws {
        var project = SampleHouse.make()
        let view = try XCTUnwrap(project.views.first { !$0.scope.isRoom })
        let proj = try XCTUnwrap(project.projection(for: view))
        // Three devices in one spot that is off the right-hand side of the picture.
        var device = project.devices[0]
        let start = device.position
        for step in 1...200 {
            device.position = Point2(start.x + Double(step) * 0.25, start.y)
            if let p = project.worldPosition(of: device).flatMap({ proj.normalized(for: $0) }), p.x > 1.05 { break }
        }
        let spot = try XCTUnwrap(project.worldPosition(of: device).flatMap { proj.normalized(for: $0) })
        try XCTSkipIf(spot.x <= 1.05, "could not find a spot off the right edge in the sample view")
        project.devices = (0..<3).map { i in var copy = device; copy.id = UUID(); copy.name = "Edge \(i)"; return copy }

        let placements = project.controlPlacements(for: view)
        XCTAssertEqual(placements.count, 3)
        let aspect = proj.height / proj.width
        for i in placements.indices { for j in placements.indices where j > i {
            let dx = placements[i].x - placements[j].x, dy = (placements[i].y - placements[j].y) * aspect
            XCTAssertGreaterThan((dx * dx + dy * dy).squareRoot(), 0.06, "\(placements[i].name) is on top of \(placements[j].name)")
        } }
        for c in placements { XCTAssertTrue((0...1).contains(c.x) && (0...1).contains(c.y)) }
    }

    func testANicheIsARecessOnOneSideOnly() throws {
        var project = HouseProject(name: "Pair")
        let a = project.addRectangularRoom(name: "A", center: Point2(0, 0), width: 4, depth: 4)
        _ = project.addRectangularRoom(name: "B", center: Point2(4.114, 0), width: 4, depth: 4)
        let shared = try XCTUnwrap(project.floors[0].sharedWalls().first)
        let wallID = try XCTUnwrap(project.room(a)?.walls.first { $0.id == shared.a.wallID || $0.id == shared.b.wallID }).id
        let partnerID = shared.a.wallID == wallID ? shared.b.wallID : shared.a.wallID

        let niche = Opening(kind: .opening, style: .niche, offset: 2)
        XCTAssertTrue(niche.isNiche); XCTAssertEqual(niche.sill, 0.91); XCTAssertEqual(niche.transom, 0)
        let nicheID = try XCTUnwrap(project.addOpening(niche, toWall: wallID))
        // A door in a shared wall gets a twin in the neighbour's wall; a niche does not go through, so it gets none.
        XCTAssertNil(project.opening(nicheID)?.linkedOpeningID)
        XCTAssertEqual(project.wall(partnerID)?.openings.count, 0)
        project.updateOpening(nicheID) { $0.width = 1.0; $0.topShape = .arched }
        XCTAssertEqual(project.wall(partnerID)?.openings.count, 0)
        XCTAssertTrue(try XCTUnwrap(project.opening(nicheID)).isShaped)
        // Saved and opened again it is still a niche; a plain opening and an arched one are not.
        let reopened = try JSONDecoder().decode(HouseProject.self, from: JSONEncoder().encode(project))
        XCTAssertEqual(reopened.opening(nicheID)?.isNiche, true)
        XCTAssertFalse(Opening(kind: .opening, offset: 1).isNiche)
        XCTAssertFalse(Opening(kind: .opening, style: .archway, offset: 1).isNiche)
        XCTAssertEqual(OpeningStyle.niche.kind, .opening)
    }
}

final class ClosetTests: XCTestCase {

    /// A 4 m × 3 m bedroom centred on the origin. Wall 0 is its bottom wall (y = -1.5), 4 m long.
    private func bedroom() -> (project: HouseProject, roomID: UUID) {
        var project = HouseProject(name: "Test")
        let id = project.addRectangularRoom(name: "Bedroom", center: .zero, width: 4, depth: 3)
        return (project, id)
    }

    func testAClosetInsideTheRoomBelongsToItAndTakesNoExtraArea() throws {
        var (project, roomID) = bedroom()
        let wall = try XCTUnwrap(project.room(roomID)).walls[0]
        let closetID = try XCTUnwrap(project.addCloset(toWall: wall.id, at: 2, inside: true, walkIn: false))
        let closet = try XCTUnwrap(project.room(closetID))
        XCTAssertEqual(closet.parentRoomID, roomID)
        XCTAssertTrue(closet.isCloset)
        XCTAssertEqual(closet.name, "Closet")
        XCTAssertEqual(project.closets(of: roomID).map(\.id), [closetID])
        XCTAssertTrue(project.closetIsInside(closet))
        // 5 ft × 2 ft, sitting against the bottom wall: its middle is 0.305 m in from that wall.
        XCTAssertEqual(closet.area, 1.52 * 0.61, accuracy: 1e-6)
        XCTAssertEqual(closet.origin.x, 0, accuracy: 1e-6)
        XCTAssertEqual(closet.origin.y, -1.5 + 0.305, accuracy: 1e-6)
        // The back is the room's own wall, so only the front and two sides are built, and the front has the door.
        XCTAssertEqual(closet.walls.filter(\.isOpenEdge).count, 1)
        XCTAssertTrue(closet.walls[2].isOpenEdge)
        XCTAssertEqual(closet.walls[0].openings.first?.resolvedStyle, .bifold)
        // The front wall's outward side faces into the bedroom (up the plan, away from the bottom wall).
        let outward = closet.outwardNormal(of: closet.walls[0]).rotated(by: closet.rotation)
        XCTAssertEqual(outward.y, 1, accuracy: 1e-6)
        // It is already part of the bedroom's floor, so the areas don't change.
        XCTAssertEqual(project.floorArea(of: try XCTUnwrap(project.room(roomID))), 12, accuracy: 1e-6)
        XCTAssertEqual(project.totalFloorArea, 12, accuracy: 1e-6)
        // The 3D view cuts the closet's patch out of the bedroom floor.
        let patches = project.insideClosetOutlines(of: try XCTUnwrap(project.room(roomID)))
        XCTAssertEqual(patches.count, 1)
        XCTAssertEqual(abs(signedArea(patches[0])), 1.52 * 0.61, accuracy: 1e-6)
    }

    func testAClosetBehindTheWallGetsADoorThroughBothFaces() throws {
        var (project, roomID) = bedroom()
        let wall = try XCTUnwrap(project.room(roomID)).walls[0]
        let closetID = try XCTUnwrap(project.addCloset(toWall: wall.id, at: 1, inside: false, walkIn: true))
        let closet = try XCTUnwrap(project.room(closetID))
        XCTAssertEqual(closet.name, "Walk-In Closet")
        XCTAssertFalse(project.closetIsInside(closet))
        XCTAssertTrue(closet.walls.allSatisfy { !$0.isOpenEdge })
        // It sits one wall thickness below the bedroom's bottom wall: 6 ft wide, 5 ft deep.
        XCTAssertEqual(closet.origin.y, -1.5 - 0.114 - 0.76, accuracy: 1e-6)
        // Asked for 1 m along the wall. That would leave an 8.5 cm sliver beside the closet, so it goes into the corner instead.
        XCTAssertEqual(closet.origin.x, -2 + 0.915, accuracy: 1e-6)
        // Its front backs onto the bedroom wall, and the door has a twin on each face.
        let partner = try XCTUnwrap(project.sharedPartner(ofWall: wall.id))
        XCTAssertEqual(partner.roomID, closetID)
        let door = try XCTUnwrap(project.wall(wall.id)?.openings.first)
        let twin = try XCTUnwrap(project.wall(partner.wallID)?.openings.first)
        XCTAssertEqual(door.linkedOpeningID, twin.id)
        XCTAssertEqual(twin.linkedOpeningID, door.id)
        // A closet behind the wall adds to its room's floor area.
        XCTAssertEqual(project.floorArea(of: try XCTUnwrap(project.room(roomID))), 12 + 1.83 * 1.52, accuracy: 1e-6)
        XCTAssertEqual(project.totalFloorArea, 12 + 1.83 * 1.52, accuracy: 1e-6)
    }

    func testAClosetInACornerBorrowsBothOfTheRoomsWalls() throws {
        var (project, roomID) = bedroom()
        let wall = try XCTUnwrap(project.room(roomID)).walls[0]
        let closetID = try XCTUnwrap(project.addCloset(toWall: wall.id, at: 0.2, inside: true, walkIn: false))
        let closet = try XCTUnwrap(project.room(closetID))
        // Pushed into the corner: the back and one side are the room's walls, the front and other side are built.
        XCTAssertEqual(closet.walls.filter(\.isOpenEdge).count, 2)
        XCTAssertEqual(closet.area, 1.52 * 0.61, accuracy: 1e-6)
        // The front wall doesn't poke past the open side into the room's wall.
        let front = closet.walls[0], ext = closet.cornerExtensions(of: front)
        XCTAssertEqual(min(ext.start, ext.end), 0, accuracy: 1e-9)
        // A closet as wide as the wall has only a front.
        var (narrow, narrowID) = (HouseProject(name: "Narrow"), UUID())
        narrowID = narrow.addRectangularRoom(name: "Hall", center: .zero, width: 1.2, depth: 3)
        let across = try XCTUnwrap(narrow.addCloset(toWall: try XCTUnwrap(narrow.room(narrowID)).walls[0].id, at: 0.6, inside: true, walkIn: false))
        XCTAssertEqual(try XCTUnwrap(narrow.room(across)).walls.filter(\.isOpenEdge).count, 3)
        XCTAssertEqual(try XCTUnwrap(narrow.room(across)).area, 1.2 * 0.61, accuracy: 1e-6)
    }

    func testClosetsMoveCopyAndGoWithTheirRoom() throws {
        var (project, roomID) = bedroom()
        let wall = try XCTUnwrap(project.room(roomID)).walls[0]
        let closetID = try XCTUnwrap(project.addCloset(toWall: wall.id, at: 2, inside: false, walkIn: false))
        // Slide and turn the room: the closet keeps its place against the same wall.
        let before = try XCTUnwrap(project.room(roomID))
        let path = try XCTUnwrap(project.roomPath(roomID))
        project.floors[path.floor].rooms[path.room].origin = Point2(5, 2)
        project.floors[path.floor].rooms[path.room].rotation = .pi / 2
        project.carryClosets(ofRoom: roomID, movedFrom: before)
        XCTAssertEqual(project.sharedPartner(ofWall: wall.id)?.roomID, closetID)
        XCTAssertNotNil(project.wall(wall.id)?.openings.first?.linkedOpeningID)
        // The room's own closet is not something for it to snap against.
        XCTAssertEqual(project.snapAdjustment(forRoom: roomID).length, 0, accuracy: 1e-9)
        // A view of just the room shows the closet too, and its devices.
        XCTAssertEqual(Set(project.rooms(in: .room(roomID)).map(\.id)), [roomID, closetID])
        project.devices.append(Device(name: "Closet Light", entityID: "light.closet", kind: .light, roomID: closetID, position: .zero))
        XCTAssertEqual(project.devices(in: .room(roomID)).count, 1)
        // The dashboard shows no name for a closet.
        let view = SavedView(name: "Bedroom", scope: .room(roomID), mode: .plan2D)
        XCTAssertEqual(project.roomLabelPlacements(for: view).map(\.roomID), [roomID])
        // Duplicating the room copies the closet, and the copy belongs to the new room.
        let copyID = try XCTUnwrap(project.duplicateRoom(roomID))
        XCTAssertEqual(project.closets(of: copyID).count, 1)
        XCTAssertEqual(project.closets(of: copyID).first?.name, "Closet")
        XCTAssertEqual(project.closets(of: roomID).count, 1)
        // A new floor copied from this one keeps closets attached to the copies of their rooms.
        let upstairs = project.addFloor(name: "Upstairs", copyingLayoutOf: 0)
        let parents = Set(project.floors[upstairs].rooms.compactMap(\.parentRoomID))
        XCTAssertEqual(parents.count, 2)
        XCTAssertTrue(parents.allSatisfy { id in project.floors[upstairs].rooms.contains { $0.id == id } })
        // Deleting the room deletes its closet.
        project.deleteRoom(roomID)
        XCTAssertNil(project.room(closetID))
    }

    func testARoomCanBecomeAClosetAndBack() throws {
        var (project, roomID) = bedroom()
        let other = project.addRectangularRoom(name: "Small Room", center: Point2(0, -2.5), width: 2, depth: 1.5)
        project.setParent(ofRoom: other, to: roomID)
        XCTAssertEqual(project.room(other)?.parentRoomID, roomID)
        XCTAssertEqual(project.floors[0].rooms.last?.id, other)
        // No closet of a closet, and a room with closets can't become one.
        let third = project.addRectangularRoom(name: "Third", center: Point2(9, 9), width: 2, depth: 2)
        project.setParent(ofRoom: third, to: other)
        XCTAssertNil(project.room(third)?.parentRoomID)
        project.setParent(ofRoom: roomID, to: third)
        XCTAssertNil(project.room(roomID)?.parentRoomID)
        project.setParent(ofRoom: other, to: nil)
        XCTAssertNil(project.room(other)?.parentRoomID)
    }

    func testHousesSavedBeforeClosetsStillOpenAndClosetsSurviveSaving() throws {
        var (project, roomID) = bedroom()
        let wall = try XCTUnwrap(project.room(roomID)).walls[0]
        project.addCloset(toWall: wall.id, at: 2, inside: true, walkIn: false)
        let data = try JSONEncoder().encode(project)
        XCTAssertEqual(try JSONDecoder().decode(HouseProject.self, from: data), project)
        // An old file has neither of the new fields.
        var text = try XCTUnwrap(String(data: try JSONEncoder().encode(bedroom().project), encoding: .utf8))
        XCTAssertFalse(text.contains("parentRoomID"))
        XCTAssertFalse(text.contains("openEdge"))
        text = text.replacingOccurrences(of: "\"name\":\"Bedroom\"", with: "\"name\":\"Old Bedroom\"")
        let old = try JSONDecoder().decode(HouseProject.self, from: Data(text.utf8))
        XCTAssertFalse(old.allRooms[0].isCloset)
        XCTAssertFalse(old.allRooms[0].walls[0].isOpenEdge)
    }
}

final class RoomToolTests: XCTestCase {

    /// A 6 m × 4 m room centred on the origin, with a sofa on the left, a table on the right, a door
    /// in the bottom wall near each end, and a device on each side.
    private func bigRoom() throws -> (project: HouseProject, roomID: UUID) {
        var project = HouseProject(name: "Test")
        let id = project.addRectangularRoom(name: "Living Room", center: .zero, width: 6, depth: 4)
        project.addFurniture(FurnitureCatalog.make("sofa", at: Point2(-2, 0)), toRoom: id)
        project.addFurniture(FurnitureCatalog.make("diningTable", at: Point2(2, 0)), toRoom: id)
        let bottom = try XCTUnwrap(project.room(id)).walls[0]
        project.addOpening(Opening(kind: .door, offset: 1), toWall: bottom.id)
        project.addOpening(Opening(kind: .door, offset: 5), toWall: bottom.id)
        project.devices.append(Device(name: "Left Lamp", entityID: "light.left", kind: .light, roomID: id, position: Point2(-2.5, 1)))
        project.devices.append(Device(name: "Right Lamp", entityID: "light.right", kind: .light, roomID: id, position: Point2(2.5, 1)))
        return (project, id)
    }

    func testAStraightLineSplitsARoomInTwo() throws {
        var (project, roomID) = try bigRoom()
        // A line from the bottom wall to the top wall, 1 m right of centre: 4 m on the left, 2 m on the right.
        let newID = try XCTUnwrap(project.splitRoom(roomID, along: [Point2(1, -2), Point2(1, 2)]))
        let kept = try XCTUnwrap(project.room(roomID)), added = try XCTUnwrap(project.room(newID))
        // The bigger (left) part keeps the name; the new wall takes half its thickness from each side.
        XCTAssertEqual(kept.name, "Living Room"); XCTAssertEqual(added.name, "Living Room 2")
        XCTAssertEqual(kept.area, (4 - 0.057) * 4, accuracy: 1e-6)
        XCTAssertEqual(added.area, (2 - 0.057) * 4, accuracy: 1e-6)
        XCTAssertTrue(kept.hasClosedPerimeter); XCTAssertTrue(added.hasClosedPerimeter)
        XCTAssertEqual(kept.walls.count, 4); XCTAssertEqual(added.walls.count, 4)
        // The two new faces are one wall: back to back, a wall's thickness apart.
        let shared = project.floors[0].sharedWalls()
        XCTAssertEqual(shared.count, 1)
        XCTAssertEqual(shared[0].gap, 0.114, accuracy: 1e-6)
        // Furniture, doors and devices are on the side they were on, and the doors have not moved in the house.
        XCTAssertEqual(kept.furniture.map(\.kind), ["sofa"]); XCTAssertEqual(added.furniture.map(\.kind), ["diningTable"])
        func doorPositions(_ room: Room) -> [Point2] { room.walls.flatMap { wall in wall.openings.map { room.toWorld(wall.point(at: $0.offset)) } } }
        XCTAssertEqual(doorPositions(kept).count, 1); XCTAssertEqual(doorPositions(added).count, 1)
        XCTAssertEqual(doorPositions(kept)[0].x, -2, accuracy: 1e-6)
        XCTAssertEqual(doorPositions(added)[0].x, 2, accuracy: 1e-6)
        XCTAssertEqual(project.devices.map(\.roomID), [roomID, newID])
        // Nothing else was lost.
        XCTAssertEqual(project.allRooms.count, 2)
    }

    func testABentLineAndALineFromACornerAlsoSplit() throws {
        var (project, roomID) = try bigRoom()
        // An L-shaped line cutting off the top-right corner: from the top wall down 2 m, then right to the side wall.
        let newID = try XCTUnwrap(project.splitRoom(roomID, along: [Point2(1, 2), Point2(1, 0), Point2(3, 0)]))
        let kept = try XCTUnwrap(project.room(roomID)), added = try XCTUnwrap(project.room(newID))
        XCTAssertTrue(kept.hasClosedPerimeter); XCTAssertTrue(added.hasClosedPerimeter)
        // The corner piece is 2 × 2 less half a wall on each of its two new sides; the rest is L-shaped with six walls.
        XCTAssertEqual(added.area, (2 - 0.057) * (2 - 0.057), accuracy: 1e-6)
        XCTAssertEqual(kept.area, 24 - (2 + 0.057) * (2 + 0.057), accuracy: 1e-6)
        XCTAssertEqual(added.walls.count, 4); XCTAssertEqual(kept.walls.count, 6)
        XCTAssertEqual(project.floors[0].sharedWalls().count, 2)

        // A diagonal from one corner to the opposite corner.
        var square = HouseProject(name: "Square")
        let squareID = square.addRectangularRoom(name: "Room", center: .zero, width: 4, depth: 4)
        let half = try XCTUnwrap(square.splitRoom(squareID, along: [Point2(-2, -2), Point2(2, 2)]))
        XCTAssertEqual(try XCTUnwrap(square.room(half)).walls.count, 3)
        XCTAssertEqual(try XCTUnwrap(square.room(squareID)).walls.count, 3)
        XCTAssertEqual(try XCTUnwrap(square.room(half)).area, try XCTUnwrap(square.room(squareID)).area, accuracy: 1e-6)
    }

    func testALineThatDoesNotCrossTheRoomChangesNothing() throws {
        let (original, roomID) = try bigRoom()
        var project = original
        // Stops short of the far wall; starts outside; runs through a door; both ends at the same corner.
        XCTAssertNil(project.splitRoom(roomID, along: [Point2(1, -2), Point2(1, 1)]))
        XCTAssertNil(project.splitRoom(roomID, along: [Point2(1, -5), Point2(1, 2)]))
        XCTAssertNil(project.splitRoom(roomID, along: [Point2(-2, -2), Point2(-2, 2)]))     // the left door is at x = -2
        XCTAssertNil(project.splitRoom(roomID, along: [Point2(-3, -2), Point2(-3, -2)]))
        XCTAssertEqual(project, original)
    }

    func testSplittingSharesOutClosetsZonesAndPartitions() throws {
        var (project, roomID) = try bigRoom()
        let walls = try XCTUnwrap(project.room(roomID)).walls
        let rightCloset = try XCTUnwrap(project.addCloset(toWall: walls[1].id, at: 2, inside: false, walkIn: false))   // behind the right wall
        let leftCloset = try XCTUnwrap(project.addCloset(toWall: walls[2].id, at: 5, inside: true, walkIn: false))     // inside, top wall, left end
        project.addZone(corners: [Point2(2, -1.5), Point2(2.8, -1.5), Point2(2.8, -1), Point2(2, -1)], onFloor: 0)
        project.addWall(toRoom: roomID, start: Point2(-1, -1), end: Point2(-1, 1))
        let newID = try XCTUnwrap(project.splitRoom(roomID, along: [Point2(1, -2), Point2(1, 2)]))
        XCTAssertEqual(project.room(rightCloset)?.parentRoomID, newID)
        XCTAssertEqual(project.room(leftCloset)?.parentRoomID, roomID)
        XCTAssertEqual(project.room(newID)?.zoneList.count, 1)
        XCTAssertEqual(project.room(roomID)?.zoneList.count, 0)
        XCTAssertEqual(project.room(roomID)?.walls.count, 5)       // four outline walls and the partition
    }

    func testMergingTwoRoomsMakesOne() throws {
        // Split, then merge back: the room is whole again (with the new wall's thickness given back).
        var (project, roomID) = try bigRoom()
        let newID = try XCTUnwrap(project.splitRoom(roomID, along: [Point2(1, -2), Point2(1, 2)]))
        XCTAssertEqual(project.mergeCandidates(for: roomID).map(\.id), [newID])
        project.views.append(SavedView(name: "Right", scope: .room(newID), mode: .plan2D))
        XCTAssertTrue(project.mergeRooms(roomID, with: newID))
        let merged = try XCTUnwrap(project.room(roomID))
        XCTAssertNil(project.room(newID))
        XCTAssertEqual(project.allRooms.count, 1)
        XCTAssertTrue(merged.hasClosedPerimeter)
        XCTAssertEqual(merged.area, 24, accuracy: 1e-6)
        XCTAssertEqual(Set(merged.furniture.map(\.kind)), ["sofa", "diningTable"])
        XCTAssertEqual(merged.walls.flatMap(\.openings).count, 2)
        XCTAssertEqual(project.devices.map(\.roomID), [roomID, roomID])
        XCTAssertEqual(project.devices[1].position.x, 2.5, accuracy: 1e-6)
        XCTAssertEqual(project.views.last?.scope, .room(roomID))
    }

    func testMergingRoomsThatOnlyPartlyTouchAndAreTurned() throws {
        var project = HouseProject(name: "Test")
        let big = project.addRectangularRoom(name: "Big", center: .zero, width: 4, depth: 4)
        // A 2 × 2 room against the right wall (x from 2.114 to 4.114, y from -1 to 1), stored a quarter-turn round.
        let small = project.addRectangularRoom(name: "Small", center: Point2(3.114, 0), width: 2, depth: 2)
        project.floors[0].rooms[1].rotation = .pi / 2
        project.addFurniture(FurnitureCatalog.make("sofa", at: Point2(0.5, 0)), toRoom: small)     // in the house: (3.114, 0.5)
        let wall = try XCTUnwrap(project.sharedPartner(ofWall: project.floors[0].rooms[0].walls[1].id))
        XCTAssertEqual(wall.roomID, small)
        // A door between them goes when they merge.
        project.addOpening(Opening(kind: .door, offset: 2), toWall: project.floors[0].rooms[0].walls[1].id)
        XCTAssertTrue(project.mergeRooms(big, with: small))
        let merged = try XCTUnwrap(project.room(big))
        XCTAssertTrue(merged.hasClosedPerimeter)
        // Both floors plus the 2 m × 0.114 m strip where the wall was.
        XCTAssertEqual(merged.area, 16 + 4 + 2 * 0.114, accuracy: 1e-6)
        XCTAssertEqual(merged.walls.flatMap(\.openings).count, 0)
        // The rest of the big room's right wall is still there, above and below the gap (1 m each).
        XCTAssertEqual(merged.walls.filter { abs($0.length - 1) < 1e-6 }.count, 2)
        // The sofa is where it was in the house, facing the same way.
        let sofa = try XCTUnwrap(merged.furniture.first)
        XCTAssertEqual(merged.toWorld(sofa.position).x, 3.114, accuracy: 1e-6)
        XCTAssertEqual(merged.toWorld(sofa.position).y, 0.5, accuracy: 1e-6)
        XCTAssertEqual(sofa.rotation, .pi / 2, accuracy: 1e-9)
        // Rooms that don't touch can't be merged.
        let far = project.addRectangularRoom(name: "Far", center: Point2(20, 20), width: 2, depth: 2)
        let before = project
        XCTAssertFalse(project.mergeRooms(big, with: far))
        XCTAssertEqual(project, before)
    }

    func testOpeningUpKeepsTwoRoomsWithNoWallBetween() throws {
        var project = HouseProject(name: "Test")
        let kitchen = project.addRectangularRoom(name: "Kitchen", center: .zero, width: 4, depth: 4)
        let dining = project.addRectangularRoom(name: "Dining", center: Point2(4.114, 0), width: 4, depth: 4)
        XCTAssertTrue(project.openUpRooms(kitchen, and: dining))
        let a = try XCTUnwrap(project.room(kitchen)), b = try XCTUnwrap(project.room(dining))
        XCTAssertEqual(project.allRooms.count, 2)
        XCTAssertTrue(a.hasClosedPerimeter); XCTAssertTrue(b.hasClosedPerimeter)
        // Each floor grows half-way across the old wall, so together they cover it with no gap.
        XCTAssertEqual(a.area, 16 + 4 * 0.057, accuracy: 1e-6)
        XCTAssertEqual(b.area, 16 + 4 * 0.057, accuracy: 1e-6)
        let edgeA = try XCTUnwrap(a.walls.first(where: \.isOpenEdge)), edgeB = try XCTUnwrap(b.walls.first(where: \.isOpenEdge))
        XCTAssertEqual(a.toWorld(edgeA.midpoint).x, 2.057, accuracy: 1e-6)
        XCTAssertEqual(b.toWorld(edgeB.midpoint).x, 2.057, accuracy: 1e-6)
        // Opened-up rooms no longer share a wall, so the offer is not made twice.
        XCTAssertTrue(project.mergeCandidates(for: kitchen).isEmpty)
    }

    func testFurnitureMovesToAnotherRoomWithoutMovingInTheHouse() throws {
        var project = HouseProject(name: "Test")
        let a = project.addRectangularRoom(name: "A", center: .zero, width: 4, depth: 4)
        let b = project.addRectangularRoom(name: "B", center: Point2(5, 1), width: 4, depth: 4)
        project.floors[0].rooms[1].rotation = .pi / 2
        var sofa = FurnitureCatalog.make("sofa", at: Point2(1.5, 0.5)); sofa.rotation = 0.3
        let sofaID = try XCTUnwrap(project.addFurniture(sofa, toRoom: a))
        project.devices.append(Device(name: "Lamp", entityID: "light.lamp", kind: .light, roomID: a, position: .zero))
        project.devices[0].furnitureID = sofaID
        project.moveFurniture(sofaID, toRoom: b)
        XCTAssertTrue(try XCTUnwrap(project.room(a)).furniture.isEmpty)
        let roomB = try XCTUnwrap(project.room(b)), moved = try XCTUnwrap(roomB.furniture.first)
        XCTAssertEqual(roomB.toWorld(moved.position).x, 1.5, accuracy: 1e-9)
        XCTAssertEqual(roomB.toWorld(moved.position).y, 0.5, accuracy: 1e-9)
        XCTAssertEqual(moved.rotation + roomB.rotation, 0.3, accuracy: 1e-9)
        XCTAssertEqual(moved.id, sofaID)
        // The lamp on the sofa is now in room B too.
        XCTAssertEqual(project.deviceRoomID(project.devices[0]), b)
    }

    func testRoomTypesAreGuessedFromNamesAndSetFloors() throws {
        XCTAssertEqual(RoomType.guess(fromName: "Main Bathroom"), .bathroom)
        XCTAssertEqual(RoomType.guess(fromName: "Bedroom 2"), .bedroom)
        XCTAssertEqual(RoomType.guess(fromName: "Dining Room"), .dining)
        XCTAssertEqual(RoomType.guess(fromName: "kitchen"), .kitchen)
        XCTAssertEqual(RoomType.guess(fromName: "Den"), .office)
        XCTAssertEqual(RoomType.guess(fromName: "Garden"), .outdoor)        // not "den"
        XCTAssertEqual(RoomType.guess(fromName: "Guest Room"), .bedroom)
        XCTAssertNil(RoomType.guess(fromName: "Room 3"))
        var project = HouseProject(name: "Test")
        let id = project.addRectangularRoom(name: "Room 1", center: .zero, width: 3, depth: 3)
        XCTAssertNil(project.room(id)?.resolvedType)
        // Choosing a type gives an untouched floor that type's usual floor…
        project.setRoomType(id, to: .bathroom)
        XCTAssertEqual(project.room(id)?.resolvedType, .bathroom)
        XCTAssertEqual(project.room(id)?.flooring, RoomType.bathroom.defaultFlooring)
        // …but leaves a floor that has been changed alone.
        project.setRoomType(id, to: .garage)
        XCTAssertEqual(project.room(id)?.flooring, RoomType.bathroom.defaultFlooring)
        // The chosen type beats the name; clearing it goes back to the name.
        project.floors[0].rooms[0].name = "Kitchen"
        XCTAssertEqual(project.room(id)?.resolvedType, .garage)
        project.setRoomType(id, to: nil)
        XCTAssertEqual(project.room(id)?.resolvedType, .kitchen)
        // Old files have no type, and a type survives saving.
        project.setRoomType(id, to: .office)
        XCTAssertEqual(try JSONDecoder().decode(HouseProject.self, from: JSONEncoder().encode(project)), project)
    }
}
