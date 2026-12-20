import XCTest
@testable import MapperCore

final class ScanRefinementTests: XCTestCase {
    func testReviewHasIndividualTargetsAndOpenEnds() {
        var room = SampleHouse.makeScan().rooms[0]
        room.surfaces[0].confidence = .low
        room.surfaces[4].confidence = .low
        room.objects[1].confidence = .low
        var report = ScanImportReport()
        let converted = ScanImporter.room(from: room, report: &report)
        let issues = converted.scanIssues(uncertain: report.lowConfidenceIDs)
        XCTAssertEqual(issues.count, 3)
        XCTAssertEqual(Set(issues.map(\.highlight)), report.lowConfidenceIDs)
        room.surfaces.remove(at: 2)
        let open = ScanImporter.room(from: room, report: &report)
        XCTAssertEqual(open.scanIssues(uncertain: []).count, 2)
    }

    func testReplacementPreservesPlacementHeightAndMacEdits() throws {
        var bundle = SampleHouse.makeScan()
        var old = bundle.rooms[0]
        old.alignRotation = 0.3
        old.alignOffset = Point2(5, 8)
        old.devices = [ScanDevice(name: "Desk", kind: .lamp, entityID: "light.desk", position: Point3(1, 2, 1))]
        bundle.rooms = [old]
        var project = HouseProject(name: "Test")
        _ = project.importScan(bundle, originalFileName: "first")
        project.devices[0].position = Point2(0.3, 0.4)
        let edited = project.devices
        var fresh = SampleHouse.makeScan().rooms[0]
        for i in fresh.surfaces.indices {
            fresh.surfaces[i].transform[12] += 7
            fresh.surfaces[i].transform[13] -= 1
        }
        let replacement = old.replacingCapture(with: fresh, turn: .pi / 2)
        var next = bundle
        next.saveCapture(replacement, replacing: true)
        let updated = try ScanImporter.decode(ScanImporter.encode(next))
        XCTAssertEqual(updated.rooms.map(\.id), [old.id])
        XCTAssertEqual(updated.rooms[0].name, old.name)
        XCTAssertEqual(replacement.devices?.first?.entityID, "light.desk")
        let a = ScanImporter.rooms(from: bundle).rooms[0]
        let b = ScanImporter.rooms(from: updated).rooms[0]
        XCTAssertLessThan(a.origin.distance(to: b.origin), 1e-7)
        let marker = ScanImporter.devices(from: replacement, placedIn: b)[0]
        XCTAssertEqual(marker.height, 2, accuracy: 1e-7)
        XCTAssertLessThan(b.toWorld(marker.position).distance(to: a.toWorld(ScanImporter.devices(from: old, placedIn: a)[0].position)), 1e-7)
        _ = project.updateFromScan(updated, previous: bundle, originalFileName: "second")
        XCTAssertEqual(project.devices, edited)
        next.rooms[0].devices?[0].position.x += 1
        _ = project.updateFromScan(next, previous: updated, originalFileName: "third")
        XCTAssertLessThan(project.devices[0].position.distance(to: marker.position.rotated(by: .pi/2) + Point2(0, 1)), 1e-7)
    }

    func testDoorAndWallProposalsKeepContinuousRoomsTogether() throws {
        var scan = SampleHouse.makeScan()
        scan.rooms.append(SampleHouse.makeScan().rooms[0])
        let suggestions = scan.placements(for: scan.rooms[1].id)
        XCTAssertTrue(try XCTUnwrap(suggestions.first).label.hasPrefix("Doorway"))
        XCTAssertTrue(suggestions.contains { $0.label.hasPrefix("Wall") })
        for option in suggestions {
            var copy = scan
            copy.rooms = option.rooms
            let rooms = ScanImporter.rooms(from: copy).rooms
            XCTAssertFalse(rooms[0].overlapsFloor(of: rooms[1]))
        }
        var extra = SampleHouse.makeScan().rooms[0]
        extra.alignOffset = Point2(10, 0)
        extra.sharesCoordinatesWithPrevious = true
        scan.rooms.append(extra)
        let chosen = try XCTUnwrap(scan.placements(for: scan.rooms[1].id).first)
        scan.rooms = chosen.rooms
        let moved = ScanImporter.rooms(from: scan).rooms
        XCTAssertEqual(moved[1].origin.distance(to: moved[2].origin), 10, accuracy: 1e-7)
        scan.saveCapture(scan.rooms[1], replacing: true)
        XCTAssertFalse(scan.rooms[2].sharesCoordinatesWithPrevious)
    }

    func testClearanceRespectsRotatedFootprintAndBounds() throws {
        var project = HouseProject(name: "Furniture")
        let room = project.addRectangularRoom(name: "Test", center: .zero, width: 5, depth: 5)
        var item = FurnitureCatalog.make("chair", at: Point2(1, 0))
        item.rotation = .pi / 4
        let id = try XCTUnwrap(project.addFurniture(item, toRoom: room))
        let wall = try XCTUnwrap(project.nearestClearWall(for: id)).wall
        XCTAssertTrue(project.setFurnitureGap(id, from: wall.id, to: 0.15))
        XCTAssertEqual(try XCTUnwrap(project.nearestClearWall(for: id)).gap, 0.15, accuracy: 1e-7)
        let before = project
        XCTAssertFalse(project.setFurnitureGap(id, from: wall.id, to: 7))
        XCTAssertEqual(project, before)
    }
}
