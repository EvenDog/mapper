// ScanFlowUITests.swift
// An automated walk through the iPhone app in the Xcode simulator: create a house, add two
// rooms, rename one, line them up, and check the share button is offered.
//
// The simulator has no LiDAR sensor, so this uses the app's "Add Simulated Room" button.
// It therefore tests the app's screens and file handling — NOT real scanning.
//
// Run with:
//   xcodebuild test -project Mapper.xcodeproj -scheme MapperScan -destination 'platform=iOS Simulator,name=iPhone Air'

import XCTest

final class ScanFlowUITests: XCTestCase {

    /// Saves a screenshot when the SCREENSHOT_DIR environment variable is set (handy for a visual check).
    private func snap(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }

    @MainActor
    func testCreateHouseAddRoomsAlignAndShare() throws {
        let app = XCUIApplication()
        app.launch()

        XCTAssertTrue(app.staticTexts["Mapper Scan"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'can’t scan rooms'")).firstMatch.exists,
                      "the simulator has no LiDAR, so the compatibility notice must be shown")
        snap("ios-1-home")

        // Create a house.
        app.buttons["New House Scan"].tap()
        let nameField = app.alerts.textFields.firstMatch
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        nameField.typeText("UI Test House")
        app.alerts.buttons["Create"].tap()
        XCTAssertTrue(app.navigationBars["UI Test House"].waitForExistence(timeout: 5))

        // Add two rooms (simulated).
        let add = app.buttons["Add Simulated Room"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        for i in 1...2 {
            add.tap()
            XCTAssertTrue(app.navigationBars["Review Room"].waitForExistence(timeout: 5))
            if i == 1 {
                app.descendants(matching: .any)["ReviewInspector"].firstMatch.tap()
                let model = app.segmentedControls.buttons["3D Model"]
                XCTAssertTrue(model.waitForExistence(timeout: 5))
                model.tap()
                XCTAssertTrue(model.isSelected)
                app.buttons["Reset view"].tap()
                app.segmentedControls.buttons["2D Plan"].tap()
                app.navigationBars.buttons.firstMatch.tap()
            }
            app.buttons["Save & Finish"].tap()
            XCTAssertTrue(app.buttons["Simulated Room \(i)"].waitForExistence(timeout: 5))
        }
        XCTAssertTrue(app.staticTexts["4 walls, 3 objects"].firstMatch.exists)
        snap("ios-2-house")

        // Rename the first room.
        app.buttons["Rename"].firstMatch.tap()
        let rename = app.alerts.textFields.firstMatch
        XCTAssertTrue(rename.waitForExistence(timeout: 5))
        rename.typeText(" Office")
        app.alerts.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["Simulated Room 1 Office"].waitForExistence(timeout: 5))

        // Both rooms sit on top of each other (separate "sessions"), so the line-up hint must appear.
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'separate sessions'")).firstMatch.exists)
        app.buttons["Line Up Rooms"].tap()
        XCTAssertTrue(app.navigationBars["Line Up Rooms"].waitForExistence(timeout: 5))
        // Drag the selected (last) room to the right, then snap it against its neighbour.
        let plan = app.windows.firstMatch
        plan.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
            .press(forDuration: 0.1, thenDragTo: plan.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.3)))
        app.buttons["⟳ 90°"].tap()
        app.buttons["⟲ 90°"].tap()
        app.buttons["Snap to Neighbour"].tap()
        snap("ios-3-align")
        app.navigationBars.buttons.firstMatch.tap()

        // After placing the room by hand the hint goes away, and sharing is offered.
        XCTAssertTrue(app.navigationBars["UI Test House"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'separate sessions'")).firstMatch.exists)
        app.swipeUp()
        XCTAssertTrue(app.buttons["Share Scan File (.mapperscan)"].waitForExistence(timeout: 5))
        snap("ios-4-share")

        // Clean up so the test can run again from a blank slate.
        app.navigationBars.buttons.firstMatch.tap()
        let row = app.staticTexts["UI Test House"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.swipeLeft()
        app.buttons["Delete"].tap()
        XCTAssertFalse(row.waitForExistence(timeout: 2))
    }
}
