import XCTest
@testable import MapperCore

final class AssemblyTests: XCTestCase {
    func testSharedResizeAndLocks() throws {
        var p = HouseProject(name: "Test")
        let a = p.addRectangularRoom(name: "A", center: .zero, width: 4, depth: 3)
        let b = p.addRectangularRoom(name: "B", center: Point2(4.114,0), width: 4, depth: 3)
        let wall = p.room(a)!.walls[1]
        let door = p.addOpening(Opening(kind: .door, offset: 1.5), toWall: wall.id)!
        XCTAssertTrue(p.resizeRectangle(a, width: 5, depth: 3.5))
        XCTAssertEqual(p.room(a)!.rectangularSpans!.width, 5, accuracy: 1e-8)
        XCTAssertEqual(p.room(b)!.rectangularSpans!.width, 3, accuracy: 1e-8)
        XCTAssertEqual(p.room(a)!.rectangularSpans!.depth, 3.5, accuracy: 1e-8)
        XCTAssertNotNil(p.opening(door)?.linkedOpeningID)
        XCTAssertEqual(p.floors[0].sharedWalls().count, 1)
        let locked = p.room(b)!.walls[0].id
        p.updateWall(locked) { $0.geometryLocked = true }
        let before = p
        XCTAssertNil(p.splitWall(locked, at: 1))
        XCTAssertFalse(p.curveWall(locked, bulge: 0.1))
        p.deleteWall(locked)
        p.updateWall(locked) { $0.height = 1.1 }
        XCTAssertFalse(p.resizeRectangle(a, width: 6))
        XCTAssertFalse(p.moveWall(wall.id, by: Point2(-0.3,0)))
        XCTAssertEqual(before,p)
        p.updateWall(locked) { $0.geometryLocked = nil }
        XCTAssertFalse(p.resizeRectangle(a, width: 10))
        let dimension = p.addDimension(from: .zero, to: Point2(4,0))!
        p.updateDimension(dimension) { $0.measurementLocked = true }
        p.updateDimension(dimension) { $0.end = .zero; $0.offset = 1 }
        XCTAssertEqual(p.dimension(dimension)?.length, 4)
        XCTAssertEqual(p.dimension(dimension)?.offset, 1)
        XCTAssertEqual(try JSONDecoder().decode(HouseProject.self, from: JSONEncoder().encode(p)),p)
    }

    func testRotatedDoorPlacementLinksAndRejectsOverlap() throws {
        var p = HouseProject(name: "Test")
        let id = p.addRectangularRoom(name: "A", center: .zero, width: 4, depth: 4)
        let door = p.addOpening(Opening(kind: .door, offset: 2, width: 0.81), toWall: p.room(id)!.walls[0].id)!
        var scan = ScanImporter.rooms(from: SampleHouse.makeScan(), preservingOpeningIDs: false).rooms[0]
        scan.rotation = 0.55
        let match = try XCTUnwrap(p.floors[0].matches(for: [scan]).first)
        let moved = match.placed(scan)
        XCTAssertFalse(moved.overlapsFloor(of: p.room(id)!))
        XCTAssertTrue(moved.overlapsFloor(of: moved))
        var blocked = p.floors[0]
        blocked.rooms.append(moved)
        XCTAssertFalse(blocked.matches(for: [scan]).contains { $0.targetID == door })
        p.floors[0].rooms.append(moved)
        p.linkMatchedDoors(match)
        XCTAssertEqual(p.opening(door)?.linkedOpeningID,match.incomingID)
        XCTAssertEqual(p.opening(match.incomingID)?.linkedOpeningID,door)
        XCTAssertEqual(p.floors[0].sharedWalls().count,1)
    }

    func testCleanOnlySmallErrors() {
        var room = ScanImporter.rooms(from: SampleHouse.makeScan()).rooms[0]
        let door = room.walls[3].openings[0]
        room.walls[3].openings.append(door)
        room.cleanScanGeometry()
        XCTAssertEqual(room.walls[3].openings.count,1)
        XCTAssertNotNil(room.rectangularSpans)
        XCTAssertEqual(room.suggestedScanName,"Office")
        room.walls[0].end.x += 0.6
        room.walls[1].start = room.walls[0].end
        let angled = room
        room.cleanScanGeometry()
        XCTAssertEqual(room,angled)
        room.walls[0].bulge = 0.4
        let curved = room
        room.cleanScanGeometry()
        XCTAssertEqual(room,curved)
    }

    func testNewRoomsUseChosenFloorAndMarkerFollowsRoom() {
        var p = HouseProject(name: "Test")
        _ = p.addFloor(name: "Upstairs")
        _ = p.addRectangularRoom(name: "Hall", center: .zero, width: 5, depth: 6, floor: 1)
        var bundle = SampleHouse.makeScan()
        bundle.rooms[0].devices = [ScanDevice(name: "A",kind: .light,position: Point3(1.6,2,1.5))]
        p.importScan(bundle, originalFileName: "first", floor: 1)
        XCTAssertLessThan(p.devices[0].position.length,0.03)
        let first = bundle
        bundle.rooms.append(SampleHouse.makeScan().rooms[0])
        _ = p.updateFromScan(bundle, previous: first, originalFileName: "second", floor: 1)
        XCTAssertTrue(p.floors[0].rooms.isEmpty)
        XCTAssertEqual(p.floors[1].rooms.count,3)
    }

    func testMultipleMatchesAndRigidGroup() throws {
        var p = HouseProject(name: "Test")
        let id = p.addRectangularRoom(name: "A", center: .zero, width: 4, depth: 4)
        let a = p.room(id)!
        for w in [a.walls[0], a.walls[2]] {
            _ = p.addOpening(Opening(kind: .door, offset: 2, width: 0.81), toWall: w.id)
        }
        let r = ScanImporter.rooms(from: SampleHouse.makeScan()).rooms[0]
        let matches = p.floors[0].matches(for: [r])
        XCTAssertEqual(matches.count,2)
        var neighbor = Room(name: "Follower")
        neighbor.origin = r.origin + Point2(4,0)
        for m in matches {
            XCTAssertEqual(m.placed(neighbor).origin.distance(to: m.placed(r).origin),4,accuracy: 1e-8)
        }
    }

    func testMergeReversedFragmentsAndPreserveDoor() {
        var p = HouseProject(name: "Test")
        let id = p.addRectangularRoom(name: "R", center: .zero, width: 5, depth: 4)
        let wall = p.room(id)!.walls[0]
        _ = p.addOpening(Opening(kind: .door, offset: 3.5), toWall: wall.id)
        _ = p.splitWall(wall.id, at: 1.5)
        var room = p.room(id)!
        room.cleanScanGeometry()
        XCTAssertEqual(room.walls.count,4)
        XCTAssertTrue(room.hasClosedPerimeter)
        let host = room.walls.first { !$0.openings.isEmpty }!
        XCTAssertEqual(host.point(at: host.openings[0].offset).distance(to: wall.point(at: 3.5)),0,accuracy: 1e-6)
    }
}
