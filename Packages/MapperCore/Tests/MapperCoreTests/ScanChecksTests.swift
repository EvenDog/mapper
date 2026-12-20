import XCTest
@testable import MapperCore

final class ScanChecksTests: XCTestCase {
    private func pair() -> ScanBundle {
        var scan = SampleHouse.makeScan()
        var next = SampleHouse.makeScan().rooms[0]
        next.surfaces[4].transform[14] = 0.8
        scan.rooms.append(next)
        return scan
    }

    private func checks(_ scan: ScanBundle) -> [HouseScanIssue.Kind] {
        var floor = Floor(name: "Scan")
        floor.rooms = ScanImporter.rooms(from: scan).rooms
        return floor.scanChecks().map(\.kind)
    }

    func testQuality() {
        var room = pair().rooms[0]
        XCTAssertGreaterThanOrEqual(room.quality.score, 90)
        room.surfaces[0].confidence = .low
        XCTAssertLessThan(room.quality.score, 90)
        room.surfaces.remove(at: 1)
        XCTAssertLessThan(room.quality.score, 70)
        XCTAssertFalse(room.quality.advice.isEmpty)
        room.surfaces = []
        XCTAssertEqual(room.quality.score, 0)
    }

    func testPlacementAndHouseChecks() {
        var scan = pair()
        XCTAssertTrue(checks(scan).contains(.overlap))
        XCTAssertTrue(scan.alignLatestSession())
        XCTAssertEqual(checks(scan), [])
        XCTAssertFalse(scan.alignLatestSession())
        for i in 0..<4 { scan.rooms[1].surfaces[i].dimensions[1] += 0.4 }
        XCTAssertTrue(checks(scan).contains(.height))
        scan.rooms[1].alignOffset.x -= 0.3
        XCTAssertTrue(checks(scan).contains(.gap))
        XCTAssertTrue(checks(scan).contains(.doorway))
        scan.rooms[1].alignOffset.x -= 4
        XCTAssertTrue(checks(scan).contains(.gap))
        scan.rooms[1].surfaces.removeFirst()
        XCTAssertTrue(checks(scan).contains(.outline))
    }

    func testAutoPlacementRejectsAmbiguousUncertainAndContinuous() {
        var scan = pair()
        var extra = SampleHouse.makeScan().rooms[0]
        extra.alignOffset.x = 12
        scan.rooms.insert(extra, at: 0)
        XCTAssertFalse(scan.alignLatestSession())
        scan = pair()
        scan.rooms[1].surfaces[4].confidence = .low
        XCTAssertFalse(scan.alignLatestSession())
        scan = pair()
        scan.rooms[1].sharesCoordinatesWithPrevious = true
        XCTAssertFalse(scan.alignLatestSession())
        scan = pair()
        scan.rooms[1].surfaces[4].transform[14] = 2.2
        XCTAssertFalse(scan.alignLatestSession())
    }

    func testAutomaticPlacementMovesOnlyTheNewGroup() throws {
        var scan = pair()
        let original = scan.rooms[0]
        var extra = SampleHouse.makeScan().rooms[0]
        extra.surfaces.remove(at: 4)
        extra.sharesCoordinatesWithPrevious = true
        for i in extra.surfaces.indices { extra.surfaces[i].transform[12] += 5 }
        scan.rooms.append(extra)
        XCTAssertTrue(scan.alignLatestSession())
        XCTAssertEqual(scan.rooms[0], original)
        let moved = ScanImporter.rooms(from: scan).rooms
        XCTAssertEqual(moved[1].rotation, moved[2].rotation)
        XCTAssertEqual(moved[1].origin.distance(to: moved[2].origin), 5, accuracy: 1e-6)
        let roundTrip = try ScanImporter.decode(ScanImporter.encode(scan))
        XCTAssertEqual(roundTrip.rooms, scan.rooms)
    }

    func testRestoreRespectsManualPlacementAndDeletedDevices() throws {
        var old = pair().rooms[0]
        old.devices = [ScanDevice(name: "Lamp", kind: .light, position: Point3(1, 2, 1))]
        var current = old.replacingCapture(with: pair().rooms[1], turn: .pi / 2)
        current.devices = nil
        current.name = "New name"
        current.alignRotation += 0.4
        let restored = try XCTUnwrap(current.restoring(old))
        XCTAssertNil(restored.devices)
        XCTAssertEqual(restored.name, current.name)
        XCTAssertEqual(restored.alignRotation, 0.4, accuracy: 1e-6)
        XCTAssertEqual(restored.surfaces, old.surfaces)
        XCTAssertNil(current.restoring(pair().rooms[0]))
    }
}
