import XCTest
@testable import MapperCore

final class ReviewRegressionTests: XCTestCase {
    func testExtremeLengthsAreSafe() {
        for number in ["nan", "inf", "1e100m", "-1e100ft"] {
            XCTAssertNil(LengthFormatter.parse(number, units: .imperial))
        }
        XCTAssertEqual(LengthFormatter.string(.greatestFiniteMagnitude, units: .imperial), "—")
    }

    func testRepeatedImportsAreIndependentAndWarnAboutCurves() throws {
        var scan = SampleHouse.makeScan()
        scan.rooms[0].surfaces[0].isCurved = true
        let decoded = try ScanImporter.decode(ScanImporter.encode(scan))
        var project = HouseProject(name: "Imports")
        for i in 1...3 {
            let report = project.importScan(decoded, originalFileName: "\(i).mapperscan")
            XCTAssertTrue(report.notes.contains { $0.contains("curved") })
        }
        let ids = project.allRooms.flatMap(\.walls).flatMap(\.openings).map(\.id)
        XCTAssertEqual(Set(ids).count, 6)
        XCTAssertEqual(Set(project.scans.map(\.id)).count, 3)
        project.deleteOpening(try XCTUnwrap(ids.last))
        XCTAssertEqual(project.allRooms[0].walls.flatMap(\.openings).count, 2)
        XCTAssertEqual(project.allRooms[2].walls.flatMap(\.openings).count, 1)
    }

    func testDeletingRoomOrDetachedOpeningKeepsTheOtherSide() throws {
        for deleteRoom in [true, false] {
            var p = SampleHouse.make()
            let pair = try XCTUnwrap(p.floors[0].sharedWalls().first)
            let a = try XCTUnwrap(p.wall(pair.a.wallID)?.openings.first)
            let b = try XCTUnwrap(a.linkedOpeningID)
            if deleteRoom {
                p.deleteRoom(pair.a.roomID)
            } else {
                let path = try XCTUnwrap(p.roomPath(pair.a.roomID))
                p.floors[0].rooms[path.room].origin.x += 100
                p.deleteOpening(a.id)
            }
            let survivor = try XCTUnwrap(p.opening(b))
            XCTAssertNil(survivor.linkedOpeningID)
            XCTAssertTrue(survivor.drawsItsDoorOrWindow)
        }
    }

    func testEitherRoomDrawsItsOwnOpeningWhenIsolated() throws {
        let p = SampleHouse.make()
        let pairs = p.floors[0].sharedWalls()
        let pair = try XCTUnwrap(pairs.first)
        var count = 0
        for ref in [pair.a, pair.b] {
            let wall = try XCTUnwrap(p.wall(ref.wallID))
            let isolated = p.wallForRendering(wall, scope: .room(ref.roomID), pairs: pairs)
            XCTAssertTrue(isolated.openings[0].drawsItsDoorOrWindow)
            let whole = p.wallForRendering(wall, scope: .wholeHouse, pairs: pairs)
            if whole.openings[0].drawsItsDoorOrWindow { count += 1 }
        }
        XCTAssertEqual(count, 1)
    }

    func testPartialOverlapAndSameDirectionHinge() throws {
        var p = HouseProject(name: "Two rooms")
        p.addRectangularRoom(name: "A", center: .zero, width: 4, depth: 6)
        p.addRectangularRoom(name: "B", center: Point2(4.114, 0), width: 4, depth: 2)
        let pair = try XCTUnwrap(p.floors[0].sharedWalls().first)
        p.updateWall(pair.b.wallID) { wall in
            let start = wall.start
            wall.start = wall.end
            wall.end = start
        }
        let outside = try XCTUnwrap(p.addOpening(Opening(kind: .door, offset: 1), toWall: pair.a.wallID))
        XCTAssertNil(p.opening(outside)?.linkedOpeningID)
        let inside = try XCTUnwrap(p.addOpening(Opening(kind: .door, offset: 3), toWall: pair.a.wallID))
        let twin = try XCTUnwrap(p.opening(inside)?.linkedOpeningID)
        XCTAssertEqual(p.opening(twin)?.hingeAtEnd, false)
        p.updateOpening(inside) { $0.offset = 4.5 }
        XCTAssertEqual(p.opening(inside)?.linkedOpeningID, twin)
        XCTAssertEqual(p.opening(twin)?.linkedOpeningID, inside)
        XCTAssertLessThan(try XCTUnwrap(p.opening(inside)).offset, 3.6)
        p.updateOpening(inside) { $0.offset = 3 }
        XCTAssertEqual(try XCTUnwrap(p.opening(twin)).offset, 1, accuracy: 1e-6)
    }

    func testConcaveNormalsInEitherWinding() throws {
        let points = [Point2.zero, Point2(6, 0), Point2(6, 1), Point2(1, 1), Point2(1, 6), Point2(0, 6)]
        for path in [points, Array(points.reversed())] {
            var p = HouseProject(name: "L")
            let id = try XCTUnwrap(p.addWalls(along: path, closed: true))
            let room = try XCTUnwrap(p.room(id))
            for wall in room.walls {
                let n = room.outwardNormal(of: wall)
                XCTAssertTrue(polygonContains(room.floorPolygon, wall.midpoint - n * 0.01))
                XCTAssertFalse(polygonContains(room.floorPolygon, wall.midpoint + n * 0.01))
            }
        }
    }

    func testInvalidClosedOutlinesDoNotCreateRooms() {
        var p = HouseProject(name: "Empty")
        XCTAssertNil(p.addWalls(along: [.zero, Point2(1, 0), Point2(2, 0)], closed: true))
        XCTAssertNil(p.addWalls(along: [.zero, Point2(4, 3), Point2(0, 3), Point2(2, 0)], closed: true))
        XCTAssertTrue(p.allRooms.isEmpty)
    }

    func testShortPartitionOffCenterLimitsFurnitureClearance() throws {
        var p = HouseProject(name: "Office")
        let room = p.addRectangularRoom(name: "Room", center: .zero, width: 4, depth: 4)
        p.addWall(toRoom: room, start: Point2(1, 0.1), end: Point2(1, 0.2))
        var desk = FurnitureCatalog.make("lDesk", at: .zero)
        desk.size = Size3(width: 1, depth: 0.5, height: 0.75)
        desk.options = ["mainDepth": 1, "returnDepth": 1.2]
        p.addFurniture(desk, toRoom: room)
        let options = FurnitureCatalog.item(desk.kind).optionValues(for: desk)
        XCTAssertEqual(options["mainDepth"], 0.5)
        XCTAssertEqual(options["returnDepth"], 1)
        let gap = try XCTUnwrap(p.furnitureDimensions(desk.id).first { $0.target == .furnitureClearance(desk.id, direction: 1) })
        XCTAssertEqual(gap.value, 0.5, accuracy: 1e-6)
    }

    func testCoincidentControlsSeparateByOneTapDistance() throws {
        var p = SampleHouse.make()
        let device = try XCTUnwrap(p.devices.first)
        var other = device
        other.id = UUID()
        p.devices = [device, other]
        let controls = p.controlPlacements(for: p.views[0])
        XCTAssertEqual(controls.count, 2)
        XCTAssertEqual(abs(controls[0].x - controls[1].x), 0.075, accuracy: 1e-6)
    }
}

extension ReviewRegressionTests {
    func testDraggingAClippedControlUsesOriginalProjection() throws {
        var p = SampleHouse.make()
        let index = try XCTUnwrap(p.views.firstIndex { $0.mode == .plan2D })
        p.views[index].panX = 2
        let view = p.views[index]
        let clipped = try XCTUnwrap(p.controlPlacements(for: view).first)
        XCTAssertEqual(clipped.x, 0.98)
        p.moveControl(clipped.deviceID, in: view.id, to: Point2(0.7, 0.6))
        let result = try XCTUnwrap(p.controlPlacements(for: p.views[index]).first { $0.deviceID == clipped.deviceID })
        XCTAssertEqual(result.x, 0.7, accuracy: 1e-9)
        XCTAssertEqual(result.y, 0.6, accuracy: 1e-9)
    }
}

extension ReviewRegressionTests {
    func testCornerMovementResynchronizesSharedDoor() throws {
        var p = SampleHouse.make()
        let pair = try XCTUnwrap(p.floors[0].sharedWalls().first {
            p.wall($0.a.wallID)?.openings.first?.kind == .door
        })
        let wall = try XCTUnwrap(p.wall(pair.a.wallID))
        let op = try XCTUnwrap(wall.openings.first)
        let twin = try XCTUnwrap(op.linkedOpeningID)
        let before = try XCTUnwrap(p.opening(twin)).offset
        p.moveCorner(inRoom: pair.a.roomID, from: wall.start, to: wall.start + wall.direction * 0.1)
        XCTAssertEqual(try XCTUnwrap(p.opening(twin)).offset, before - 0.1, accuracy: 1e-6)
        p.updateOpening(op.id) { $0.style = .pocket }
        XCTAssertEqual(p.opening(twin)?.style, .pocket)
        p.deleteOpening(op.id)
        XCTAssertNil(p.opening(twin))
    }

    func testClearanceIgnoresTangencyAndDetectsParallelStub() throws {
        var p = HouseProject(name: "Clearance")
        let room = p.addRectangularRoom(name: "Room", center: .zero, width: 6, depth: 4)
        var desk = FurnitureCatalog.make("lDesk", at: .zero)
        desk.size = Size3(width: 1, depth: 1, height: 0.75)
        p.addFurniture(desk, toRoom: room)
        func rightGap() throws -> Double {
            try XCTUnwrap(p.furnitureDimensions(desk.id).first {
                $0.target == .furnitureClearance(desk.id, direction: 1)
            }).value
        }
        p.addWall(toRoom: room, start: Point2(1, 0.5), end: Point2(1, 1))
        XCTAssertEqual(try rightGap(), 2.5, accuracy: 1e-6)
        p.addWall(toRoom: room, start: Point2(2, 0.2), end: Point2(1, 0.2))
        XCTAssertEqual(try rightGap(), 0.5, accuracy: 1e-6)
    }

    func testNearlyRepeatedCornerCannotCloseEarly() {
        var p = HouseProject(name: "Outline")
        let path = [Point2.zero, Point2(2, 0), Point2(2, 2), Point2(0.01, 0.01), Point2(-1, 1)]
        XCTAssertNil(p.addWalls(along: path, closed: true))
    }

    func testLoadingLegacyScanDuplicatesRepairsOpeningIdentity() throws {
        var p = HouseProject(name: "Legacy")
        let scan = SampleHouse.makeScan()
        p.floors[0].rooms = ScanImporter.rooms(from: scan).rooms + ScanImporter.rooms(from: scan).rooms
        let loaded = try ProjectPackage.decodeProject(ProjectPackage.encodeProject(p))
        let ids = loaded.allRooms.flatMap(\.walls).flatMap(\.openings).map(\.id)
        XCTAssertEqual(Set(ids).count, 4)
        XCTAssertEqual(try ProjectPackage.decodeProject(ProjectPackage.encodeProject(loaded)), loaded)
    }
}

extension ReviewRegressionTests {
    /// A door in a wall shared by two rooms is stored twice (one "twin" per room). If one room is nudged
    /// a little along that wall, the twins drift out of line. Editing the door should pull the twin back
    /// into line — not cut the link and leave two different doors in the same wall.
    func testEditingADoorAfterNudgingARoomResyncsItsTwin() throws {
        var p = HouseProject(name: "Two rooms")
        let a = p.addRectangularRoom(name: "A", center: .zero, width: 4, depth: 4)
        let b = p.addRectangularRoom(name: "B", center: Point2(4.114, 0), width: 4, depth: 4)
        let pair = try XCTUnwrap(p.floors[0].sharedWalls().first)
        let wallOfA = pair.a.roomID == a ? pair.a.wallID : pair.b.wallID
        let door = try XCTUnwrap(p.addOpening(Opening(kind: .door, offset: 2), toWall: wallOfA))
        let twin = try XCTUnwrap(p.opening(door)?.linkedOpeningID)

        // Slide room B 10 cm along the shared wall, then widen the door from room A's side.
        let pathOfB = try XCTUnwrap(p.roomPath(b))
        p.floors[0].rooms[pathOfB.room].origin.y += 0.10
        p.updateOpening(door) { $0.width = 0.9 }

        XCTAssertEqual(p.opening(door)?.linkedOpeningID, twin, "the two halves stay linked")
        XCTAssertEqual(try XCTUnwrap(p.opening(twin)).width, 0.9, accuracy: 1e-9, "the twin takes the new width")
        // Both halves now sit at the same spot in the house.
        let doorLocation = try XCTUnwrap(p.openingLocation(door)), twinLocation = try XCTUnwrap(p.openingLocation(twin))
        let roomA = p.floors[0].rooms[doorLocation.path.room], roomB = p.floors[0].rooms[twinLocation.path.room]
        let doorCentre = roomA.toWorld(roomA.walls[doorLocation.wall].point(at: try XCTUnwrap(p.opening(door)).offset))
        let twinCentre = roomB.toWorld(roomB.walls[twinLocation.wall].point(at: try XCTUnwrap(p.opening(twin)).offset))
        XCTAssertEqual(doorCentre.y, twinCentre.y, accuracy: 1e-6)

        // Deleting the door after another nudge still removes both halves.
        p.floors[0].rooms[pathOfB.room].origin.y += 0.10
        p.deleteOpening(door)
        XCTAssertNil(p.opening(twin), "deleting a door in a shared wall removes it from both rooms")
    }
}

extension ReviewRegressionTests {
    /// An L-shaped room whose FIRST stored wall is a free-standing partition (not part of the outline).
    /// The outline must still be found, so every outline wall knows which side is outside.
    func testConcaveNormalsWhenAPartitionIsTheFirstWall() throws {
        let points = [Point2.zero, Point2(6, 0), Point2(6, 1), Point2(1, 1), Point2(1, 6), Point2(0, 6)]
        var p = HouseProject(name: "L")
        let id = try XCTUnwrap(p.addWalls(along: points, closed: true))
        let path = try XCTUnwrap(p.roomPath(id))
        let origin = p.floors[0].rooms[path.room].origin
        // A short partition standing inside the long arm of the L, touching nothing, put first in the list.
        let partition = Wall(start: Point2(3, 0.4) - origin, end: Point2(4, 0.4) - origin)
        p.floors[0].rooms[path.room].walls.insert(partition, at: 0)

        let room = try XCTUnwrap(p.room(id))
        XCTAssertTrue(room.hasClosedPerimeter, "the outline is still closed; the partition is just extra")
        for wall in room.walls where wall.id != partition.id {
            let n = room.outwardNormal(of: wall)
            XCTAssertTrue(polygonContains(room.floorPolygon, wall.midpoint - n * 0.01), "a step inward lands on the floor")
            XCTAssertFalse(polygonContains(room.floorPolygon, wall.midpoint + n * 0.01), "a step outward leaves the floor")
        }
    }

    /// A door that only just fits the shared part of a wall must not be permanently narrowed
    /// when a room is slid a few centimetres along that wall and then slid back.
    func testSlidingARoomAwayAndBackKeepsATightDoorsWidth() throws {
        var p = HouseProject(name: "Two rooms")
        let a = p.addRectangularRoom(name: "A", center: .zero, width: 4, depth: 4)
        // Room B sits 3.06 m further along, so the two rooms only share a 0.94 m stretch of wall
        // (from y = 1.06 to y = 2): a 0.90 m door centred in that stretch just fits.
        let b = p.addRectangularRoom(name: "B", center: Point2(4.114, 3.06), width: 4, depth: 4)
        let pair = try XCTUnwrap(p.floors[0].sharedWalls().first)
        let wallOfA = try XCTUnwrap(p.wall(pair.a.roomID == a ? pair.a.wallID : pair.b.wallID))
        let doorOffset = (Point2(2, 1.53) - wallOfA.start).dot(wallOfA.direction)
        let door = try XCTUnwrap(p.addOpening(Opening(kind: .door, offset: doorOffset, width: 0.90), toWall: wallOfA.id))
        XCTAssertEqual(try XCTUnwrap(p.opening(door)).width, 0.90, accuracy: 1e-9)
        let twin = try XCTUnwrap(p.opening(door)?.linkedOpeningID)
        let twinOffsetBefore = try XCTUnwrap(p.opening(twin)).offset

        let pathOfB = try XCTUnwrap(p.roomPath(b))
        p.floors[0].rooms[pathOfB.room].origin.y += 0.03       // slide 3 cm: the door no longer fits the shared span
        p.alignOpenings(inRoom: b)
        XCTAssertEqual(try XCTUnwrap(p.opening(door)).width, 0.90, accuracy: 1e-9, "moving a room never resizes a door")
        XCTAssertEqual(p.opening(door)?.linkedOpeningID, twin, "the pair stays linked while it waits to fit again")

        p.floors[0].rooms[pathOfB.room].origin.y -= 0.03       // slide back
        p.alignOpenings(inRoom: b)
        XCTAssertEqual(try XCTUnwrap(p.opening(door)).width, 0.90, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(p.opening(twin)).width, 0.90, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(p.opening(door)).offset, doorOffset, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(p.opening(twin)).offset, twinOffsetBefore, accuracy: 1e-9)
    }
}
