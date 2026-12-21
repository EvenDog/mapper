// KenneyLibraryTests.swift
// Checks that the Kenney Furniture Kit pieces unpack from KenneyData.swift and are usable Library entries.

import XCTest
@testable import MapperCore

final class KenneyLibraryTests: XCTestCase {
    private var pieces: [CatalogItem] { FurnitureCatalog.all.filter { $0.id.hasPrefix("kenney.") } }

    func testEveryModelInTheKitBecomesALibraryPiece() {
        // The kit has 120 models; a damaged data file or a missing name row would lower this.
        XCTAssertEqual(pieces.count, 120)
        XCTAssertEqual(Set(pieces.map(\.id)).count, 120, "two pieces share an id")
        XCTAssertEqual(Set(FurnitureCatalog.all.map(\.id)).count, FurnitureCatalog.all.count, "a Kenney id clashes with a built-in one")
    }

    func testPiecesHaveAShapeAColourAndASensibleSize() {
        for piece in pieces {
            XCTAssertFalse(piece.mesh.isEmpty, "\(piece.id) has no shape")
            XCTAssertFalse(piece.meshTop.isEmpty, "\(piece.id) has nothing to draw on a plan")
            XCTAssertTrue(piece.mesh.allSatisfy { $0.corners.count.isMultiple(of: 9) }, "\(piece.id) has a broken triangle")
            // Every corner sits inside the unit box the drawing code stretches to the piece's size.
            for group in piece.mesh {
                for (i, value) in group.corners.enumerated() {
                    let range: ClosedRange<Float> = i % 3 == 1 ? 0...1 : -0.5...0.5
                    XCTAssertTrue(range.contains(value), "\(piece.id) has a corner outside its box")
                }
            }
            let longest = max(piece.size.width, piece.size.depth, piece.size.height)
            XCTAssertTrue((0.05...4).contains(longest), "\(piece.id) is \(longest) m, which is not furniture-sized")
        }
    }

    func testTheMainColourFollowsThePieceAndGlassStaysGlass() {
        // The sofa's fabric is its biggest colour, so it is the part the user can recolour (stored as nil).
        let sofa = FurnitureCatalog.item("kenney.loungeSofa")
        XCTAssertNil(sofa.mesh[0].color)
        XCTAssertTrue(sofa.mesh.dropFirst().allSatisfy { $0.color != nil })
        let glassTable = FurnitureCatalog.item("kenney.tableCoffeeGlass")
        XCTAssertTrue(glassTable.mesh.contains { $0.isGlass && $0.color != nil })
    }

    func testCeilingPiecesStartOverhead() {
        let fan = FurnitureCatalog.make("kenney.ceilingFan", at: .zero)
        XCTAssertGreaterThan(fan.elevation, 1.8)
        XCTAssertTrue(FurnitureCatalog.item("kenney.ceilingFan").isOverhead)
        XCTAssertFalse(FurnitureCatalog.item("kenney.loungeSofa").isOverhead)
    }
}
