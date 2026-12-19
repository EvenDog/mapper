import XCTest
@testable import MapperCore

final class FurniturePlacementTests: XCTestCase {
    private func room() -> Room {
        var house = HouseProject(name: "Test")
        let id = house.addRectangularRoom(name: "Studio", center: .zero, width: 6, depth: 4)
        return house.room(id)!
    }

    func testCornerSnapAndRotation() {
        let room = room()
        var piece = FurnitureCatalog.make("desk", at: Point2(2.57, -1.25))
        piece.rotation = .pi / 2
        let result = room.placement(of: piece)
        XCTAssertEqual(result.wallIDs.count, 2)
        XCTAssertEqual(result.item.position.x, 2.65, accuracy: 1e-8)
        XCTAssertEqual(result.item.position.y, -1.3, accuracy: 1e-8)
        XCTAssertEqual(room.placement(of: piece, tolerance: 0).item, piece)
        piece.rotation = .pi / 4
        XCTAssertEqual(room.placement(of: piece).item, piece)
    }

    func testDoorAndOpenEdgeDoNotAttractFurniture() {
        var r = room()
        let desk = FurnitureCatalog.make("desk", at: Point2(0, -1.6))
        let top = r.walls.firstIndex { $0.midpoint.y < -1.9 }!
        XCTAssertEqual(r.placement(of: desk).wallIDs, [r.walls[top].id])
        r.walls[top].openEdge = true
        XCTAssertTrue(r.placement(of: desk).wallIDs.isEmpty)
        r.walls[top].openEdge = nil
        r.walls[top].openings = [Opening(kind: .door, offset: 3)]
        XCTAssertTrue(r.placement(of: desk).wallIDs.isEmpty)
    }

    func testNoSnapIfFootprintCannotFitBetweenWalls() {
        var house = HouseProject(name: "Small")
        let id = house.addRectangularRoom(name: "Hall", center: .zero, width: 2, depth: 4)
        let sofa = FurnitureCatalog.make("sofa", at: .zero)
        let placement = house.room(id)!.placement(of: sofa)
        XCTAssertTrue(placement.wallIDs.isEmpty)
        XCTAssertEqual(placement.item.position, .zero)
    }

    func testTopAndWarning() {
        var r = room()
        var desk = FurnitureCatalog.make("standingDesk", at: .zero)
        desk.rotation = .pi/2
        desk.elevation = 0.1
        r.furniture = [desk]
        var laptop = FurnitureCatalog.make("laptop", at: .zero)
        let proposal = r.placement(of: laptop)
        XCTAssertEqual(proposal.support, desk.name)
        XCTAssertEqual(proposal.item.elevation, 1.2, accuracy: 1e-8)
        XCTAssertNil(proposal.overlap)
        XCTAssertNil(r.placement(of: laptop, surfaces: false).support)
        laptop.position.x = 0.34
        XCTAssertNil(r.placement(of: laptop).support)
        XCTAssertEqual(r.placement(of: FurnitureCatalog.make("sofa", at: .zero)).overlap, desk.name)
        XCTAssertNil(r.placement(of: desk).overlap)
        XCTAssertNil(r.placement(of: FurnitureCatalog.make("rug", at: .zero)).overlap)
    }
}

extension FurniturePlacementTests {
    func testLinkedSizeAndPersistence() throws {
        var piece = FurnitureCatalog.make("desk", at: Point2(1, 2))
        piece.size = Size3(width: 2, depth: 1, height: 0.75)
        let old = try JSONEncoder().encode(piece)
        XCTAssertNil(try JSONDecoder().decode(Furniture.self, from: old).lockProportions)
        piece.lockProportions = true
        piece.resize(\.depth, to: 2)
        XCTAssertEqual(piece.size, Size3(width: 4, depth: 2, height: 1.5))
        piece.resize(\.height, to: 0.75)
        piece.resizeFootprint(width: 3, depth: 4)
        XCTAssertEqual(piece.size, Size3(width: 4, depth: 2, height: 1.5))
        piece.resize(\.width, to: 2)
        XCTAssertEqual(piece.size, Size3(width: 2, depth: 1, height: 0.75))
        let saved = try JSONEncoder().encode(piece)
        XCTAssertEqual(try JSONDecoder().decode(Furniture.self, from: saved), piece)
        piece.lockProportions = nil
        piece.resize(\.depth, to: 3)
        XCTAssertEqual(piece.size, Size3(width: 2, depth: 3, height: 0.75))
    }

    func testProportionalResizeLimits() {
        var piece = FurnitureCatalog.make("rug", at: .zero)
        piece.lockProportions = true
        let start = piece
        piece.resize(\.width, to: .infinity)
        piece.resize(\.height, to: -2)
        XCTAssertEqual(start, piece)
        piece.resizeFootprint(width: 0, depth: 0)
        XCTAssertGreaterThan(piece.size.height, 0)
        XCTAssertEqual(piece.size.width / piece.size.height, start.size.width / start.size.height, accuracy: 1e-9)
    }
}
