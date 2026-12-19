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

    /// Deletes a house from the home screen through its "Manage" menu, confirming the alert.
    @MainActor
    private func deleteHouse(_ name: String, in app: XCUIApplication) {
        app.buttons["Manage \(name)"].tap()
        app.buttons["Delete"].tap()
        app.alerts.buttons["Delete House"].tap()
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
        deleteHouse("UI Test House", in: app)
        XCTAssertFalse(row.waitForExistence(timeout: 2))
    }

    /// "Save & Send to Mac" saves the room and opens the send sheet.
    ///
    /// The sending itself is only checked when the MAPPER_TEST_MAC environment variable names a Mac
    /// that has Mapper open on this network (pass it to xcodebuild as TEST_RUNNER_MAPPER_TEST_MAC).
    /// Then the first send needs a tap on that Mac, and the second must go to it without one.
    /// Start from a fresh install of the app, so no Mac is remembered from an earlier run.
    @MainActor
    func testSaveAndSendToMac() throws {
        let app = XCUIApplication()
        app.launch()
        app.buttons["New House Scan"].tap()
        let nameField = app.alerts.textFields.firstMatch
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        nameField.typeText("Send Test House")
        app.alerts.buttons["Create"].tap()

        let add = app.buttons["Add Simulated Room"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        XCTAssertTrue(app.navigationBars["Review Room"].waitForExistence(timeout: 5))
        app.buttons["Kitchen"].tap()        // a one-tap room type instead of typing a name
        snap("ios-5-review")
        app.buttons["Save & Send to Mac"].tap()
        XCTAssertTrue(app.navigationBars["Send to Mac"].waitForExistence(timeout: 5), "the send sheet should open by itself")
        snap("ios-6-send")

        let sent = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Sent to'")).firstMatch
        if let mac = ProcessInfo.processInfo.environment["MAPPER_TEST_MAC"] {
            let row = app.buttons[mac]
            XCTAssertTrue(row.waitForExistence(timeout: 10), "\(mac) should be listed")
            row.tap()
            XCTAssertTrue(sent.waitForExistence(timeout: 10))
            snap("ios-7-sent")
        }
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["Kitchen"].waitForExistence(timeout: 5), "the room should have been saved under the tapped name")

        if ProcessInfo.processInfo.environment["MAPPER_TEST_MAC"] != nil {
            // Second time: the remembered Mac is used without tapping anything.
            app.buttons["Send to Mac"].tap()
            XCTAssertTrue(sent.waitForExistence(timeout: 10), "the remembered Mac should be used automatically")
            app.buttons["Done"].tap()
        }

        // Clean up.
        app.navigationBars.buttons.firstMatch.tap()
        let house = app.staticTexts["Send Test House"]
        XCTAssertTrue(house.waitForExistence(timeout: 5))
        deleteHouse("Send Test House", in: app)
        XCTAssertFalse(house.waitForExistence(timeout: 2))
    }

    /// Marks a device by tapping a room's plan, changes its kind, and checks it is saved with the room.
    @MainActor
    func testMarkADeviceOnThePlan() throws {
        let app = XCUIApplication()
        app.launch()
        app.buttons["New House Scan"].tap()
        let nameField = app.alerts.textFields.firstMatch
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        nameField.typeText("Device Test House")
        app.alerts.buttons["Create"].tap()
        let add = app.buttons["Add Simulated Room"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        XCTAssertTrue(app.navigationBars["Review Room"].waitForExistence(timeout: 5))
        app.buttons["Save & Finish"].tap()

        app.buttons["Devices in Simulated Room 1"].tap()
        let plan = app.descendants(matching: .any)["DevicePlan"].firstMatch
        XCTAssertTrue(plan.waitForExistence(timeout: 5))
        plan.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.45)).tap()

        // The new device's sheet opens by itself. Make it a switch; the automatic name follows.
        XCTAssertTrue(app.navigationBars["Device"].waitForExistence(timeout: 5))
        app.buttons["DeviceKind"].tap()             // opens the drop-down list of kinds
        XCTAssertTrue(app.buttons["Switch"].waitForExistence(timeout: 5))
        app.buttons["Switch"].tap()

        // Optional: with MAPPER_TEST_HA set to the address of a (fake) Home Assistant, connect to it,
        // blink a device and link it. Pass it to xcodebuild as TEST_RUNNER_MAPPER_TEST_HA.
        var expectedName = "Simulated Room 1 Switch"
        if let address = ProcessInfo.processInfo.environment["MAPPER_TEST_HA"] {
            app.swipeUp()
            app.buttons["Choose from Home Assistant"].tap()
            let pick = app.buttons["Pick switch.desk_plug"]
            if !pick.waitForExistence(timeout: 3) {
                // Not connected yet on this simulator: fill in the connection first.
                app.buttons["Set Up Connection"].tap()
                let addressField = app.textFields["HAAddress"]
                XCTAssertTrue(addressField.waitForExistence(timeout: 5))
                addressField.tap()
                addressField.typeText(address)
                let tokenField = app.secureTextFields["HAToken"]
                tokenField.tap()
                tokenField.typeText("test-token")
                app.buttons["Save & Test Connection"].tap()
                XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Connected'")).firstMatch.waitForExistence(timeout: 10))
                app.buttons["Done"].firstMatch.tap()
            }
            XCTAssertTrue(pick.waitForExistence(timeout: 5))
            app.buttons["Blink Desk Plug"].tap()
            sleep(3)        // a blink is two calls a moment apart
            snap("ios-9-entities")
            pick.tap()
            expectedName = "Desk Plug"
        }
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts[expectedName].waitForExistence(timeout: 5))
        snap("ios-8-devices")

        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["4 walls, 3 objects, 1 device"].waitForExistence(timeout: 5))

        app.navigationBars.buttons.firstMatch.tap()
        let house = app.staticTexts["Device Test House"]
        XCTAssertTrue(house.waitForExistence(timeout: 5))
        deleteHouse("Device Test House", in: app)
        XCTAssertFalse(house.waitForExistence(timeout: 2))
    }
}
