import XCTest
@testable import MapperCore

final class HouseDesignTests: XCTestCase {
    func testCleanupPreviewAndProtection() throws {
        var p = HouseProject(name: "Home")
        let id = p.addRectangularRoom(name: "Study", center: .zero, width: 4, depth: 4)
        var room = try XCTUnwrap(p.room(id))
        room.walls[0].end.y += 0.04
        var duplicate = room.walls[2]
        duplicate.id = UUID()
        room.walls.append(duplicate)
        p.floors[0].rooms = [room]
        let preview = p.cleanupPreview(floor: 0)
        let clean = try XCTUnwrap(preview.project.room(id))
        XCTAssertEqual(p.room(id), room)
        XCTAssertEqual(clean.walls.count, 4)
        XCTAssertTrue(clean.hasClosedPerimeter)
        XCTAssertNotNil(clean.rectangularSpans)
        XCTAssertEqual(preview.highlights, [id])
        XCTAssertTrue(preview.project.cleanupPreview(floor: 0).changes.isEmpty)
        p.floors[0].rooms[0].walls[2].geometryLocked = true
        XCTAssertEqual(p.cleanupPreview(floor: 0).project, p)
    }

    func testAlignOnlyNearNeighbours() throws {
        var p = HouseProject(name: "Home")
        _ = p.addRectangularRoom(name: "A", center: .zero, width: 4, depth: 4)
        let b = p.addRectangularRoom(name: "B", center: Point2(4.16, 0), width: 4, depth: 4)
        let c = p.addRectangularRoom(name: "C", center: Point2(10, 0), width: 4, depth: 4)
        let result = p.cleanupPreview(floor: 0).project
        XCTAssertEqual(try XCTUnwrap(result.room(b)).origin.x, 4.114, accuracy: 1e-6)
        XCTAssertEqual(result.room(c), p.room(c))
        var options = CleanupOptions()
        options.align = false
        XCTAssertEqual(p.cleanupPreview(floor: 0, options: options).project, p)
    }

    func testControlStylesPersistAndExportPerView() throws {
        var p = SampleHouse.make()
        let first = try XCTUnwrap(p.controlPlacements(for: p.views[0]).first { $0.kind.dashboardControl == .toggle })
        var style = DashboardStyle()
        style.label = "Desk & chair"
        style.icon = .lamp
        style.tap = .none
        style.showLabel = true
        style.background = RGBA(hex: 0xd9f6ee)
        let other = p.views[0]
        p.views[0].setStyle(style, for: first.deviceID)
        let loaded = try ProjectPackage.decodeProject(ProjectPackage.encodeProject(p))
        XCTAssertEqual(p.controlPlacements(for: other).first { $0.deviceID == first.deviceID }, first)
        let view = loaded.views[0]
        let controls = loaded.controlPlacements(for: view)
        let item = try XCTUnwrap(controls.first { $0.deviceID == first.deviceID })
        XCTAssertEqual(item.design, style)
        XCTAssertEqual(item.name, style.label)
        let yaml = HAExporter.controlYAML(item, iconSize: 30, pad: 9, locksToggleOnTap: false)
        XCTAssertTrue(yaml.contains("icon: mdi:floor-lamp"))
        XCTAssertTrue(yaml.contains("action: none"))
        XCTAssertTrue(yaml.contains("prefix: \"Desk & chair · \""))
        XCTAssertTrue(yaml.contains("background: rgb(217, 246, 238)"))
        let export = ExportedView(view: view, imageFileName: "test.png", imageHash: "test", controls: controls, roomLabels: [])
        let files = HAExporter.files(project: loaded, views: [export])
        if let output = ProcessInfo.processInfo.environment["MAPPER_REPORT_SAMPLE"] {
            for name in ["dashboard.yaml", "preview.html"] {
                try XCTUnwrap(files.textFiles[name]).write(toFile: output + name, atomically: true, encoding: .utf8)
            }
        }
        var guarded = item
        guarded.kind = .lock
        guarded.style?.tap = .toggle
        XCTAssertEqual(guarded.action(locksToggleOnTap: false), "more-info")
        p.views[0].setStyle(DashboardStyle(), for: first.deviceID)
        XCTAssertEqual(p.views[0], other)
    }
}
