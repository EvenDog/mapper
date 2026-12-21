// ClutterChecksTests.swift
// Checks the clutter rules, changing a scanned object's kind, and the cabinet door styles.

import XCTest
@testable import MapperCore

final class ClutterChecksTests: XCTestCase {

    /// A scanned object standing on the floor at the origin (identity transform).
    private func object(_ category: String, _ width: Double, _ height: Double, _ depth: Double, _ confidence: ScanConfidence = .high) -> ScanObject {
        ScanObject(category: category, confidence: confidence, dimensions: [width, height, depth],
                   transform: scanTransform(planCenter: .zero, centerHeight: height / 2, planAngle: 0))
    }

    func testDoubtfulObjectsAreFlaggedAndRealFurnitureIsNot() {
        XCTAssertNil(object("sofa", 2, 0.8, 0.9).clutterReason)
        XCTAssertEqual(object("sofa", 2, 0.8, 0.9, .low).clutterReason, .unsure)
        XCTAssertEqual(object("table", 0.25, 0.3, 0.2).clutterReason, .tiny)
        XCTAssertEqual(object("somethingNew", 1, 1, 1).clutterReason, .unrecognised)
        // A narrow but long piece (a console table) is not tiny.
        XCTAssertNil(object("table", 1.2, 0.8, 0.25).clutterReason)
    }

    func testAKindPickedOnThePhoneIsUsedByTheImport() {
        var scan = ScanRoom(name: "Den")
        var pile = object("table", 1, 0.5, 0.6, .low)
        pile.kindOverride = "laundryBasket"
        scan.objects = [pile, object("storage", 0.9, 0.9, 0.6)]
        var report = ScanImportReport()
        let room = ScanImporter.room(from: scan, report: &report)
        XCTAssertEqual(room.furniture.map(\.kind), ["laundryBasket", "cabinet"])
        XCTAssertEqual(room.furniture[0].size.width, 1, accuracy: 1e-9, "keeps the measured size")
        XCTAssertEqual(room.furniture[0].scanUncertain, true)
        XCTAssertEqual(room.furniture[0].clutterReason, .unsure)
        XCTAssertNil(room.furniture[1].clutterReason)
        // An older scan file has no "kindOverride" entry and still opens.
        let old = Data(#"{"id":"\#(UUID().uuidString)","category":"sofa","attributes":[],"confidence":"high","dimensions":[2,1,1],"transform":[]}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(ScanObject.self, from: old).kindOverride)
    }

    func testCleanUpRemovesAndRetypesScannedFurniture() {
        var project = HouseProject(name: "Tidy")
        let roomID = project.addRectangularRoom(name: "Den", center: .zero, width: 5, depth: 4)
        var pile = FurnitureCatalog.make("diningTable", at: Point2(1, 1)); pile.scanObjectID = UUID(); pile.scanUncertain = true
        var shelf = FurnitureCatalog.make("cabinet", at: Point2(-1, 0)); shelf.scanObjectID = UUID()
        shelf.options = ["doors": 3]
        let byHand = FurnitureCatalog.make("sofa", at: .zero)
        for item in [pile, shelf, byHand] { project.addFurniture(item, toRoom: roomID) }

        XCTAssertEqual(project.scannedFurniture(onFloor: 0).map(\.item.id), [pile.id, shelf.id], "hand-placed furniture is left out")
        XCTAssertEqual(project.scannedFurniture(onFloor: 0).first?.room, "Den")
        XCTAssertNil(byHand.clutterReason)

        project.cleanUpFurniture(removing: [pile.id], retyping: [shelf.id: "bookshelf"])
        XCTAssertNil(project.furniture(pile.id))
        let changed = project.furniture(shelf.id)
        XCTAssertEqual(changed?.kind, "bookshelf"); XCTAssertEqual(changed?.name, "Bookshelf")
        XCTAssertEqual(changed?.size, shelf.size); XCTAssertEqual(changed?.position, shelf.position)
        XCTAssertNil(changed?.options)
        XCTAssertNotNil(project.furniture(byHand.id))
    }

    func testCabinetDoorStyles() {
        for kind in ["cabinet", "wardrobe", "kitchenCounter", "baseCabinet", "upperCabinet", "pantry"] {
            let entry = FurnitureCatalog.item(kind)
            XCTAssertTrue(entry.options.contains { $0.id == "doorStyle" }, kind)
            var piece = FurnitureCatalog.make(kind, at: .zero)
            func parts(_ style: Int) -> [FurniturePart] { piece.options = ["doorStyle": Double(style), "doors": 2]; return entry.parts(for: piece) }
            XCTAssertFalse(parts(0).contains { $0.role == .glass }, kind)
            XCTAssertEqual(parts(1).filter { $0.role == .glass }.count, 2, "\(kind): one glass pane per door")
            // Open doors stand out in front of the piece; solid ones stay within it.
            XCTAssertGreaterThan(parts(2).map { $0.center.z + $0.size.z / 2 }.max() ?? 0, 0.8, kind)
            XCTAssertLessThan(parts(0).map { $0.center.z + $0.size.z / 2 }.max() ?? 0, 0.61, kind)
            // With no doors nothing is left at the front except the case itself and its worktop.
            XCTAssertFalse(parts(3).contains { $0.role == .glass || ($0.center.z > 0.45 && $0.size.z < 0.1) }, kind)
        }
    }

    func testNewEverydayPiecesAreInTheLibrary() {
        for id in ["ceilingFan", "ceilingLight", "pendantLight", "blinds", "curtains", "wallAC", "baseboardHeater", "mirror", "towelRail",
                   "shelvingRack", "shoeRack", "coatRack", "workbench", "trashCan", "laundryBasket", "petCrate", "bicycle"] {
            XCTAssertEqual(FurnitureCatalog.item(id).id, id, "\(id) is missing")
        }
        for id in ["ceilingFan", "ceilingLight", "pendantLight", "wallAC"] { XCTAssertTrue(FurnitureCatalog.item(id).isOverhead, id) }
    }
}
