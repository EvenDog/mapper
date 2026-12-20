import XCTest
@testable import MapperCore

final class PlanRefinementTests: XCTestCase {
    private func house() -> HouseProject {
        var p = HouseProject(name: "Studio")
        _ = p.addRectangularRoom(name: "Main", center: Point2(3, 7), width: 6, depth: 6)
        p.floors[0].rooms[0].rotation = 0.4
        return p
    }

    private func box(_ x: Double, _ y: Double, side: Double = 0.6) -> Furniture {
        var item = FurnitureCatalog.make("chair", at: Point2(x, y))
        item.size = Size3(width: side, depth: side, height: 1)
        return item
    }

    func testRotateAndDuplicateSavedGroup() throws {
        var p = house()
        var a = box(-1, 0), b = box(1, 0)
        a.groupID = UUID()
        b.groupID = a.groupID
        p.floors[0].rooms[0].furniture = [a, b]
        let items: [ArrangeItem] = [.furniture(a.id), .furniture(b.id)]
        p.rotateLayout(items, by: .pi / 2)
        XCTAssertEqual(p.furniture(a.id)!.position.y, -1, accuracy: 1e-8)
        XCTAssertEqual(p.furniture(b.id)!.position.y, 1, accuracy: 1e-8)
        XCTAssertEqual(p.furniture(a.id)!.rotation, .pi / 2)
        _ = p.paste(p.clipboard(of: items), into: nil)
        let room = p.allRooms[0]
        XCTAssertNotEqual(room.furniture[2].groupID, a.groupID)
        XCTAssertNotNil(room.furniture[2].groupID)
        XCTAssertEqual(room.furniture[2].groupID, room.furniture[3].groupID)
        let copy = try XCTUnwrap(p.duplicateRoom(room.id))
        XCTAssertNotEqual(p.room(copy)?.furniture[0].groupID, a.groupID)
        let single = try XCTUnwrap(p.duplicateFurniture(a.id))
        XCTAssertNil(p.furniture(single)?.groupID)
        let reopened = try ProjectPackage.decodeProject(ProjectPackage.encodeProject(p))
        XCTAssertEqual(reopened.furniture(a.id)?.groupID, a.groupID)
    }

    func testGuidesAndClearanceInTurnedRoom() {
        var room = house().allRooms[0]
        room.furniture = [box(-1.5, 0), box(1.5, 0)]
        let result = room.guidedPlacement(of: box(0.03, -0.02))
        XCTAssertLessThan(result.item.position.length, 1e-9)
        XCTAssertEqual(result.guides.filter { $0.kind == .spacing }.count, 2)
        XCTAssertTrue(result.guides.contains { $0.kind == .alignment })
        let gap = result.guides.first { $0.kind == .clearance }!
        XCTAssertEqual(gap.start.distance(to: gap.end), 2.7, accuracy: 1e-8)
        XCTAssertEqual(room.guidedPlacement(of: box(0.15, 0)).item.position.x, 0.15)
        let wall = room.guidedPlacement(of: box(0.02, 2.65))
        XCTAssertFalse(wall.wallIDs.isEmpty)
        XCTAssertEqual(wall.item.position.y, 2.7, accuracy: 1e-8)
    }

    func testRigidGroupUsesOutsideEdges() throws {
        let room = house().allRooms[0]
        let moving = [box(-1, 0), box(1, 0)]
        let delta = Point2(1.65, 0).rotated(by: room.rotation)
        let result = try XCTUnwrap(room.guidedLayout(moving, delta: delta))
        XCTAssertEqual(result.shift.rotated(by: -room.rotation).x, 1.7, accuracy: 1e-8)
        XCTAssertTrue(result.guides.contains { $0.kind == .clearance })
    }

    func testHingeAndSweptArc() {
        var floor = house().floors[0]
        var door = Opening(kind: .door, offset: 3, width: 1)
        var piece = box(-0.4, -2.17, side: 0.12)
        piece.rotation = 0.45
        floor.rooms[0].walls[0].openings = [door]
        floor.rooms[0].furniture = [piece]
        XCTAssertTrue(floor.passageIssues().contains { $0.kind == .swing })
        door.hingeAtEnd = true
        floor.rooms[0].walls[0].openings = [door]
        XCTAssertFalse(floor.passageIssues().contains { $0.kind == .swing })
        door.style = .sliding
        floor.rooms[0].walls[0].openings = [door]
        floor.rooms[0].furniture = [box(0, -2.5)]
        XCTAssertEqual(floor.passageIssues().map(\.kind), [.approach])
        floor.rooms[0].furniture[0].kind = "rug"
        XCTAssertTrue(floor.passageIssues().isEmpty)
        door.style = .hinged
        door.swingsOut = true
        floor.rooms[0].walls[0].openings = [door]
        floor.rooms[0].furniture = [box(0, -3.5)]
        XCTAssertTrue(floor.passageIssues().contains { $0.kind == .swing })
    }

    func testNarrowChannelsAndSharedDoors() {
        var floor = house().floors[0]
        floor.rooms[0].furniture = [box(-0.6, 0), box(0.6, 0)]
        XCTAssertEqual(floor.passageIssues().first?.width ?? 0, 0.6, accuracy: 1e-8)
        XCTAssertTrue(floor.passageIssues(minimum: 0.55).isEmpty)
        var a = Opening(kind: .door, offset: 3, width: 0.64)
        var b = a
        b.id = UUID()
        a.linkedOpeningID = b.id
        b.linkedOpeningID = a.id
        floor.rooms[0].furniture = []
        floor.rooms[0].walls[0].openings = [a, b, Opening(kind: .window, offset: 1, width: 0.5)]
        XCTAssertEqual(floor.passageIssues().count, 1)
    }
}
