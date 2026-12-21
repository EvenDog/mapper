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
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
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
    func testStructureOnly() {
        let app = XCUIApplication()
        app.launch()
        app.buttons["New House Scan"].tap()
        let name = "Structure " + UUID().uuidString.prefix(6)
        app.alerts.textFields.firstMatch.typeText(name)
        app.alerts.buttons["Create"].tap()
        XCTAssertTrue(app.buttons["Add Simulated Room"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: 5))
        app.buttons["Add Simulated Room"].tap()
        XCTAssertTrue(app.buttons["Save & Finish"].waitForExistence(timeout: 6))
        app.buttons["Save & Finish"].tap()
        XCTAssertTrue(app.buttons["Explore in 2D and 3D"].waitForExistence(timeout: 6))
        app.buttons["Explore in 2D and 3D"].tap()
        app.segmentedControls.buttons["2D Plan"].tap()
        XCTAssertTrue(app.buttons["Display"].waitForExistence(timeout: 6))
        app.buttons["Display"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["Structure Only"].firstMatch.waitForExistence(timeout: 6))
        app.descendants(matching: .any)["Structure Only"].firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["Structure plan"].firstMatch.waitForExistence(timeout: 4))
        app.segmentedControls.buttons["3D Model"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["Structure model"].firstMatch.waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["Display"].waitForExistence(timeout: 6))
        app.buttons["Display"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["Structure Only"].firstMatch.waitForExistence(timeout: 6))
        app.descendants(matching: .any)["Structure Only"].firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["House model"].firstMatch.waitForExistence(timeout: 4))
        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()
        deleteHouse(name, in: app)
    }

    @MainActor
    func testReviewReplacementAndSuggestAlignment() throws {
        let app = XCUIApplication()
        app.launch()
        func tapButton(_ title: String) {
            let button = app.buttons[title]
            XCTAssertTrue(button.waitForExistence(timeout: 6))
            button.tap()
        }
        tapButton("New House Scan")
        let name = "Review " + UUID().uuidString.prefix(6)
        app.alerts.textFields.firstMatch.typeText(name)
        app.alerts.buttons["Create"].tap()
        XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: 5))
        tapButton("Add Simulated Room")
        tapButton("Save & Finish")
        let room = app.buttons["Simulated Room 1"]
        XCTAssertTrue(room.waitForExistence(timeout: 5))
        room.press(forDuration: 1)
        tapButton("Simulate Rescan")
        XCTAssertTrue(app.buttons["Replace Room"].waitForExistence(timeout: 5))
        app.swipeUp()
        let issue = app.descendants(matching: .any)["ScanIssue-0"].firstMatch
        XCTAssertTrue(issue.waitForExistence(timeout: 5))
        issue.tap()
        XCTAssertTrue(app.staticTexts["If the capture looks wrong, rescan before leaving the room."].waitForExistence(timeout: 5))
        tapButton("Back to Review")
        tapButton("Replace Room")
        XCTAssertTrue(room.waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: 5))
        room.press(forDuration: 1)
        tapButton("Scan History")
        XCTAssertTrue(app.staticTexts["Earlier"].waitForExistence(timeout: 5))
        tapButton("Restore Capture")
        app.alerts.buttons["Restore"].tap()
        XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: 5))
        tapButton("Add Simulated Room")
        tapButton("Save & Finish")
        XCTAssertTrue(app.buttons["Simulated Room 2"].waitForExistence(timeout: 5))
        tapButton("Send to Mac")
        XCTAssertTrue(app.buttons["Continue to Macs"].waitForExistence(timeout: 5))
        tapButton("Continue to Macs")
        tapButton("Done")
        tapButton("Line Up Rooms")
        XCTAssertTrue(app.navigationBars["Line Up Rooms"].waitForExistence(timeout: 5))
        tapButton("Suggest Alignment")
        tapButton("Apply Alignment")
        XCTAssertTrue(app.buttons["Suggest Alignment"].exists)
        app.navigationBars["Line Up Rooms"].buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: 5))
        app.navigationBars[name].buttons.firstMatch.tap()
        deleteHouse(name, in: app)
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
        let houseName = "Test House " + UUID().uuidString.prefix(6)
        nameField.typeText(houseName)
        app.alerts.buttons["Create"].tap()
        XCTAssertTrue(app.navigationBars[houseName].waitForExistence(timeout: 5))

        // Add two rooms (simulated).
        let add = app.buttons["Add Simulated Room"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        for i in 1...2 {
            add.tap()
            XCTAssertTrue(app.navigationBars["Review Room"].waitForExistence(timeout: 5))
            if i == 1 {
                let review3D = app.segmentedControls.buttons["3D"]
                review3D.tap()
                XCTAssertTrue(review3D.isSelected)
                app.segmentedControls.buttons["Plan"].tap()
                app.descendants(matching: .any)["ReviewInspector"].firstMatch.tap()
                let model = app.segmentedControls.buttons["3D Model"]
                XCTAssertTrue(model.waitForExistence(timeout: 5))
                model.tap()
                XCTAssertTrue(model.isSelected)
                app.buttons["Overhead"].tap()
                app.buttons["Opposite"].tap()
                app.buttons["Preview lighting"].tap()
                app.buttons["Dusk"].tap()
                snap("ios-3d-dusk")
                app.buttons["Reset view"].tap()
                app.buttons["Opposite"].tap()
                let preview = app.descendants(matching: .any)["House model"].firstMatch
                preview.swipeLeft()
                app.buttons["Reset view"].tap()
                app.buttons["Preview lighting"].tap()
                app.buttons["Daylight"].tap()
                snap("ios-orbit-reset")
                app.segmentedControls.buttons["2D Plan"].tap()
                app.navigationBars.buttons.firstMatch.tap()
            }
            app.buttons["Save & Finish"].tap()
            XCTAssertTrue(app.buttons["Simulated Room \(i)"].waitForExistence(timeout: 5))
        }
        XCTAssertTrue(app.staticTexts["4 walls, 3 objects"].firstMatch.exists)
        snap("ios-2-house")
        XCTAssertTrue(app.segmentedControls.buttons["3D Model"].isSelected)
        app.buttons["Reset house view"].tap()
        app.segmentedControls.buttons["2D Plan"].tap()
        XCTAssertTrue(app.segmentedControls.buttons["2D Plan"].isSelected)
        app.buttons["Explore in 2D and 3D"].tap()
        XCTAssertTrue(app.buttons["Reset view"].waitForExistence(timeout: 5))
        app.buttons["FocusPicker"].tap()
        app.buttons["Simulated Room 2"].tap()
        XCTAssertTrue(app.buttons["Show all"].waitForExistence(timeout: 5))
        app.segmentedControls.buttons["3D Model"].tap()
        XCTAssertTrue(app.buttons["Show all"].exists)
        let roomPicker = app.buttons["FocusPicker"]
        XCTAssertEqual(roomPicker.label, "Simulated Room 2")
        app.buttons["Preview lighting"].tap()
        app.buttons["Dusk"].tap()
        app.buttons["Next room"].tap()
        XCTAssertEqual(roomPicker.label, "Simulated Room 1")
        snap("ios-room-focus")
        let modelView = app.descendants(matching: .any)["House model"].firstMatch
        let normalHeight = modelView.frame.height
        app.buttons["Full screen"].tap()
        let exitFullScreen = app.buttons["Exit full screen"]
        XCTAssertTrue(exitFullScreen.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Reset view"].exists)
        XCTAssertFalse(roomPicker.exists)
        XCTAssertGreaterThan(modelView.frame.height, normalHeight)
        snap("ios-full-screen")
        modelView.swipeLeft()
        exitFullScreen.tap()
        XCTAssertTrue(roomPicker.waitForExistence(timeout: 5))
        XCTAssertEqual(roomPicker.label, "Simulated Room 1")
        snap("ios-after-full-screen")
        app.buttons["Overhead"].tap()
        app.buttons["Favorite angle"].tap()
        app.buttons["Save current angle"].tap()
        app.buttons["Reset view"].tap()
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["Explore in 2D and 3D"].tap()
        app.buttons["FocusPicker"].tap()
        app.buttons["Simulated Room 1"].tap()
        app.segmentedControls.buttons["3D Model"].tap()
        app.buttons["Favorite angle"].tap()
        app.buttons["Go to favorite"].tap()
        XCTAssertTrue(app.buttons["Reset view"].waitForExistence(timeout: 5))
        snap("ios-favorite-angle")
        app.buttons["Next room"].tap()
        app.buttons["Favorite angle"].tap()
        XCTAssertFalse(app.buttons["Go to favorite"].exists)
        app.buttons["Save current angle"].tap()
        app.buttons["Previous room"].tap()
        app.buttons["Favorite angle"].tap()
        app.buttons["Remove favorite"].tap()
        app.buttons["Remove"].tap()
        app.buttons["Reset view"].tap()
        app.segmentedControls.buttons["2D Plan"].tap()
        app.buttons["Previous room"].tap()
        XCTAssertEqual(roomPicker.label, "Simulated Room 2")
        app.segmentedControls.buttons["3D Model"].tap()
        app.buttons["Show all"].tap()
        XCTAssertTrue(app.staticTexts["Tap a room to focus"].waitForExistence(timeout: 5))
        let wholeModel = app.descendants(matching: .any)["House model"].firstMatch
        XCTAssertTrue(wholeModel.waitForExistence(timeout: 5))
        wholeModel.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["Show all"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars[houseName].waitForExistence(timeout: 5))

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
        XCTAssertTrue(app.navigationBars[houseName].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'separate sessions'")).firstMatch.exists)
        app.swipeUp()
        XCTAssertTrue(app.buttons["Share Scan File (.mapperscan)"].waitForExistence(timeout: 5))
        snap("ios-4-share")

        // Clean up so the test can run again from a blank slate.
        app.navigationBars.buttons.firstMatch.tap()
        let row = app.staticTexts[houseName]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        snap("ios-library")
        deleteHouse(houseName, in: app)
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

    /// The review screen lists what the scanner found. Switching a row off leaves that object out of the saved room.
    @MainActor
    func testSwitchingOffFoundFurnitureLeavesItOut() throws {
        let app = XCUIApplication()
        app.launch()
        app.buttons["New House Scan"].tap()
        let nameField = app.alerts.textFields.firstMatch
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        nameField.typeText("Clutter Test House")
        app.alerts.buttons["Create"].tap()

        let add = app.buttons["Add Simulated Room"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        XCTAssertTrue(app.navigationBars["Review Room"].waitForExistence(timeout: 5))
        // The list is below the preview, so scroll until its first switch is on screen.
        let keep = app.switches["FoundFurnitureKeep-0"]
        for _ in 0..<4 where !keep.isHittable { app.swipeUp() }
        XCTAssertTrue(keep.isHittable, "the found furniture list should be on the review screen")
        XCTAssertEqual(keep.value as? String, "1", "the simulated room has nothing doubtful, so everything starts kept")
        keep.switches.firstMatch.tap()
        XCTAssertEqual(keep.value as? String, "0")
        snap("ios-8-found-furniture")
        app.buttons["Save & Finish"].tap()
        XCTAssertTrue(app.staticTexts["4 walls, 2 objects"].waitForExistence(timeout: 5), "one of the three objects was switched off")

        // Clean up.
        app.navigationBars.buttons.firstMatch.tap()
        let house = app.staticTexts["Clutter Test House"]
        XCTAssertTrue(house.waitForExistence(timeout: 5))
        deleteHouse("Clutter Test House", in: app)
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

        XCTAssertTrue(app.navigationBars["Device"].waitForExistence(timeout: 5))
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.staticTexts["Tap the plan to add your first device."].waitForExistence(timeout: 5))
        app.buttons["All device types"].tap()
        XCTAssertTrue(app.buttons["Lamp"].waitForExistence(timeout: 5))
        snap("ios-device-palette")
        app.buttons["Lamp"].tap()
        let finish = app.buttons["Finish placing"]
        XCTAssertTrue(finish.waitForExistence(timeout: 5))
        for x in [0.33, 0.67] {
            plan.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.5)).tap()
        }
        finish.tap()
        let lamp = app.staticTexts["Simulated Room 1 Lamp"].firstMatch
        XCTAssertTrue(lamp.waitForExistence(timeout: 5))
        app.buttons["Undo"].tap()
        XCTAssertTrue(lamp.exists)
        app.buttons["Undo"].tap()
        XCTAssertTrue(lamp.waitForNonExistence(timeout: 5))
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

        app.buttons["Explore in 2D and 3D"].tap()
        app.buttons["Find device"].tap()
        app.buttons[expectedName].tap()
        XCTAssertTrue(app.buttons["Dismiss device"].waitForExistence(timeout: 5))
        snap("ios-3d-device")
        app.buttons["Full screen"].tap()
        XCTAssertTrue(app.buttons["Dismiss device"].waitForNonExistence(timeout: 5))
        app.buttons["Exit full screen"].tap()
        XCTAssertTrue(app.buttons["Dismiss device"].waitForExistence(timeout: 5))
        app.buttons["Move device"].tap()
        let movePlan = app.descendants(matching: .any)["MovePlan"].firstMatch
        XCTAssertTrue(movePlan.waitForExistence(timeout: 5))
        movePlan.coordinate(withNormalizedOffset: CGVector(dx: 0.64, dy: 0.50)).tap()
        XCTAssertTrue(app.buttons["Save Move"].isEnabled)
        app.buttons["Cancel"].tap()
        app.buttons["Edit device"].tap()
        app.buttons["DeviceKind"].tap()
        app.buttons["Lamp"].tap()
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.staticTexts[expectedName].waitForExistence(timeout: 5))
        app.buttons["Find device"].tap()
        app.buttons["Show markers"].tap()
        XCTAssertTrue(app.buttons["Dismiss device"].waitForNonExistence(timeout: 5))
        app.buttons["Find device"].tap()
        app.buttons["Show markers"].tap()
        let viewer = app.descendants(matching: .any)["House model"].firstMatch
        viewer.coordinate(withNormalizedOffset: CGVector(dx: 0.49, dy: 0.46)).tap()
        XCTAssertTrue(app.buttons["Dismiss device"].waitForExistence(timeout: 5))
        app.segmentedControls.buttons["2D Plan"].tap()
        XCTAssertTrue(app.buttons["Dismiss device"].exists)
        app.buttons["Dismiss device"].tap()
        let inspector = app.descendants(matching: .any)["InspectorPlan"].firstMatch
        inspector.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.47)).tap()
        XCTAssertTrue(app.buttons["Dismiss device"].waitForExistence(timeout: 5))
        app.buttons["Edit device"].tap()
        app.buttons["DeviceKind"].tap()
        app.buttons["Lamp"].tap()
        app.buttons["Done"].firstMatch.tap()
        let savedName = expectedName == "Desk Plug" ? expectedName : "Simulated Room 1 Lamp"
        XCTAssertTrue(app.staticTexts[savedName].waitForExistence(timeout: 5))
        app.segmentedControls.buttons["3D Model"].tap()
        XCTAssertTrue(app.staticTexts[savedName].exists)
        app.buttons["Move device"].tap()
        XCTAssertTrue(movePlan.waitForExistence(timeout: 5))
        movePlan.coordinate(withNormalizedOffset: CGVector(dx: 0.68, dy: 0.5)).tap()
        snap("ios-move-device")
        app.buttons["Save Move"].tap()
        XCTAssertTrue(app.buttons["Dismiss device"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        let house = app.staticTexts["Device Test House"]
        XCTAssertTrue(house.waitForExistence(timeout: 10))
        house.tap()
        app.buttons["Devices in Simulated Room 1"].tap()
        XCTAssertTrue(app.staticTexts[savedName].waitForExistence(timeout: 5))
        plan.coordinate(withNormalizedOffset: CGVector(dx: 0.68, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["Delete Device"].waitForExistence(timeout: 5))
        app.buttons["Cancel"].tap()
        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(house.waitForExistence(timeout: 5))
        deleteHouse("Device Test House", in: app)
        XCTAssertFalse(house.waitForExistence(timeout: 2))
    }

    /// Turns an iPad on its side while the 3D model is orbited away from the starting view, and
    /// saves a screenshot at each step. The angle and zoom the user chose should survive both turns.
    /// The iPhone app is portrait only, so this is skipped there.
    @MainActor
    func testRotatingTheIPadKeepsTheModelAngle() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "only the iPad app rotates")
        addTeardownBlock { @MainActor in XCUIDevice.shared.orientation = .portrait }
        let app = XCUIApplication()
        app.launch()
        app.buttons["New House Scan"].tap()
        let nameField = app.alerts.textFields.firstMatch
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        nameField.typeText("Rotation Test House")
        app.alerts.buttons["Create"].tap()
        let add = app.buttons["Add Simulated Room"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        for i in 1...2 {
            add.tap()
            XCTAssertTrue(app.navigationBars["Review Room"].waitForExistence(timeout: 5))
            app.buttons["Save & Finish"].tap()
            XCTAssertTrue(app.buttons["Simulated Room \(i)"].waitForExistence(timeout: 5))
        }
        app.buttons["Explore in 2D and 3D"].tap()
        app.segmentedControls.buttons["3D Model"].tap()
        let modelView = app.descendants(matching: .any)["House model"].firstMatch
        XCTAssertTrue(modelView.waitForExistence(timeout: 5))
        modelView.swipeLeft()
        sleep(2)        // let the orbit coast to a stop
        modelView.pinch(withScale: 1.6, velocity: 1)    // zoom in, so the zoom must survive too
        sleep(1)
        let portraitWidth = modelView.frame.width
        snap("ipad-orbit-portrait")

        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        XCTAssertGreaterThan(modelView.frame.width, portraitWidth)
        snap("ipad-orbit-landscape")

        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        XCTAssertEqual(modelView.frame.width, portraitWidth, accuracy: 1)
        snap("ipad-orbit-portrait-again")

        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()
        deleteHouse("Rotation Test House", in: app)
    }
}
