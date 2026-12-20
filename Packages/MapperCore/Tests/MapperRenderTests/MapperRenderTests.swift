// MapperRenderTests.swift
// Checks the picture-making side: exported images really get written at the right size, device
// states are never painted into them, and the control-position maths agrees with what the 3D
// renderer actually draws.

import CoreGraphics
import ImageIO
import SceneKit
import XCTest
import MapperCore
@testable import MapperRender

final class ExportGenerationTests: XCTestCase {

    private func temporaryFolder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("mapper-export-\(UUID().uuidString)")
    }

    private func imageSize(_ url: URL) throws -> (Int, Int) {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        return (image.width, image.height)
    }

    func testExportWritesEveryFileOfThePackage() throws {
        let project = SampleHouse.make()
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        let manifest = try ViewRenderer.writeExport(project: project, textures: [:], views: project.views, to: folder)

        XCTAssertEqual(manifest.views.count, 5)
        for name in ["dashboard.yaml", "README.md", "preview.html", "export.json", "cards/kitchen.yaml"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path), "\(name) missing")
        }
        for view in manifest.views {
            let url = folder.appendingPathComponent("www/mapper/sample-house/\(view.imageFileName)")
            let (w, h) = try imageSize(url)
            XCTAssertEqual(w, view.imageWidth)
            XCTAssertEqual(h, view.imageHeight)
            let bytes = try Data(contentsOf: url).count
            XCTAssertLessThan(bytes, 900_000, "\(view.name) is \(bytes) bytes — too heavy for a phone dashboard")
            XCTAssertGreaterThan(bytes, 20_000, "\(view.name) looks blank")
        }
        // The manifest on disk reads back.
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let reread = try decoder.decode(ExportManifest.self, from: Data(contentsOf: folder.appendingPathComponent("export.json")))
        XCTAssertEqual(reread.views.map(\.name), manifest.views.map(\.name))
    }

    func testImagesDoNotContainDeviceStates() throws {
        // If devices were painted into the picture, removing them would change the picture.
        let project = SampleHouse.make()
        var withoutDevices = project
        withoutDevices.devices = []
        for view in project.views.prefix(2) {       // one 3D view, one 2D view
            let a = try ViewRenderer.image(project: project, textures: [:], view: view, width: 400, height: 300)
            let b = try ViewRenderer.image(project: withoutDevices, textures: [:], view: view, width: 400, height: 300)
            // The 3D picture is drawn by the graphics card, whose soft shadows differ by a hair from one
            // render to the next, so the two pictures can't be compared byte for byte. A painted-in device
            // marker would change hundreds of values by a lot; shadow noise changes a few by very little.
            let first = try XCTUnwrap(a.dataProvider?.data as Data?), second = try XCTUnwrap(b.dataProvider?.data as Data?)
            XCTAssertEqual(first.count, second.count)
            var clearlyDifferent = 0
            for (x, y) in zip(first, second) {          // `zip` walks two lists side by side, one pair at a time
                let difference = abs(Int(x) - Int(y))
                if difference > 24 { clearlyDifferent += 1 }
            }
            XCTAssertLessThan(clearlyDifferent, 40, "\(view.name): device markers leaked into the image")
        }
    }

    func testFinishChangesShowUpInExportedImages() throws {
        var project = SampleHouse.make()
        let plan = try XCTUnwrap(project.views.first { $0.mode == .plan2D })
        let dollhouse = try XCTUnwrap(project.views.first { $0.mode == .dollhouse3D })
        let before2D = try ViewRenderer.image(project: project, textures: [:], view: plan, width: 400, height: 325)
        let before3D = try ViewRenderer.image(project: project, textures: [:], view: dollhouse, width: 400, height: 300)
        project.floors[0].rooms[0].flooring = Flooring(type: .concrete, color: RGBA(hex: 0x5A6B7A))
        project.updateWall(project.floors[0].rooms[0].walls[0].id) { $0.interiorColor = RGBA(hex: 0xB03A2E) }
        let after2D = try ViewRenderer.image(project: project, textures: [:], view: plan, width: 400, height: 325)
        let after3D = try ViewRenderer.image(project: project, textures: [:], view: dollhouse, width: 400, height: 300)
        XCTAssertNotEqual(before2D.dataProvider?.data as Data?, after2D.dataProvider?.data as Data?)
        XCTAssertNotEqual(before3D.dataProvider?.data as Data?, after3D.dataProvider?.data as Data?)
    }

    func testReExportReplacesImagesInPlaceAndChangesTheirFingerprint() throws {
        var project = SampleHouse.make()
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let views = Array(project.views.prefix(1))
        let first = try ViewRenderer.writeExport(project: project, textures: [:], views: views, to: folder)
        project.floors[0].rooms[0].flooring.color = RGBA(hex: 0x445566)
        let second = try ViewRenderer.writeExport(project: project, textures: [:], views: views, to: folder)
        XCTAssertEqual(first.views[0].imageFileName, second.views[0].imageFileName)
        XCTAssertNotEqual(first.views[0].imageHash, second.views[0].imageHash)
        XCTAssertEqual(first.views[0].controls.map(\.entityID), second.views[0].controls.map(\.entityID))
        let yaml = try String(contentsOf: folder.appendingPathComponent("dashboard.yaml"), encoding: .utf8)
        XCTAssertTrue(yaml.contains("?v=\(second.views[0].imageHash)"))
    }
}

final class ProjectionAgreementTests: XCTestCase {

    /// The export's own camera maths must land on the same pixel as SceneKit's renderer, otherwise
    /// the Home Assistant controls would float away from the lamps in the picture.
    func testCoreProjectionMatchesSceneKitWithinOnePixel() throws {
        let project = SampleHouse.make()
        for view in project.views where view.mode == .dollhouse3D {
            let proj = try XCTUnwrap(project.projection(for: view))
            let scene = SCNScene()
            let camera = SceneBuilder.cameraNode(for: proj)
            scene.rootNode.addChildNode(camera)
            let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
            renderer.scene = scene
            renderer.pointOfView = camera
            // projectPoint needs to know the picture size; rendering once at that size sets it.
            _ = renderer.snapshot(atTime: 0, with: CGSize(width: proj.width, height: proj.height), antialiasingMode: .none)
            for device in project.devices(in: view.scope) {
                let world = try XCTUnwrap(project.worldPosition(of: device))
                let mine = try XCTUnwrap(proj.pixel(for: world))
                let theirs = renderer.projectPoint(SCNVector3(world.x, world.y, world.z))
                XCTAssertEqual(mine.x, Double(theirs.x), accuracy: 1.0, "\(view.name) / \(device.name) x")
                // SceneKit measures y up from the BOTTOM of the picture; this app measures down from the top.
                XCTAssertEqual(mine.y, proj.height - Double(theirs.y), accuracy: 1.0, "\(view.name) / \(device.name) y")
            }
        }
    }
}

final class TextureTests: XCTestCase {
    func testEveryFlooringTypeProducesATexture() {
        for type in FlooringType.allCases {
            XCTAssertNotNil(TextureFactory.procedural(type, color: RGBA(hex: 0xC49A6C)), "\(type)")
        }
    }

    func testImportedImageIsUsedAsFloorTexture() throws {
        // Make a small solid-red PNG in memory and use it as a floor.
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        let png = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(png, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, try XCTUnwrap(ctx.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))

        var project = SampleHouse.make()
        let asset = TextureAsset(name: "Red sample", fileName: "red.png")
        project.textures.append(asset)
        project.floors[0].rooms[0].flooring.type = .image
        project.floors[0].rooms[0].flooring.textureID = asset.id
        let image = try XCTUnwrap(TextureFactory.floorImage(for: project.floors[0].rooms[0].flooring, project: project,
                                                            textures: ["red.png": png as Data]))
        XCTAssertEqual(image.width, 8)
    }
}

extension ExportGenerationTests {
    func testCollidingNamesProduceDistinctImagesCardsAndNavigation() throws {
        let project = SampleHouse.make()
        var views = Array(project.views.prefix(3))
        for i in views.indices {
            views[i].mode = .plan2D
            views[i].name = ["Room", "Room 2", "Room!"][i]
        }
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let manifest = try ViewRenderer.writeExport(project: project, textures: [:], views: views, to: folder)
        let yaml = try String(contentsOf: folder.appendingPathComponent("dashboard.yaml"), encoding: .utf8)
        XCTAssertEqual(Set(manifest.views.map(\.imageFileName)), ["room.jpg", "room-2.jpg", "room-3.jpg"])
        for stem in ["room", "room-2", "room-3"] {
            XCTAssertTrue(yaml.contains("path: \(stem)\n"))
            XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("cards/\(stem).yaml").path))
            _ = try imageSize(folder.appendingPathComponent("www/mapper/sample-house/\(stem).jpg"))
        }
        XCTAssertTrue(yaml.contains("navigation_path: /\(manifest.dashboardPath)/room-3"))
    }
}

extension ExportGenerationTests {
    func testIsolatedSharedDoorHasGeometryOnBothSides() throws {
        let project = SampleHouse.make()
        let pair = try XCTUnwrap(project.floors[0].sharedWalls().first {
            project.wall($0.a.wallID)?.openings.first?.kind == .door
        })
        for ref in [pair.a, pair.b] {
            var options = SceneOptions()
            options.scope = .room(ref.roomID)
            func panelCount(_ p: HouseProject) throws -> Int {
                let scene = SceneBuilder.scene(project: p, textures: [:], options: options)
                let node = try XCTUnwrap(scene.rootNode.childNode(withName: "wall:\(ref.wallID.uuidString)", recursively: true))
                return node.childNodes.count
            }
            var plain = project
            plain.updateWall(ref.wallID) { $0.openings[0].kind = .opening }
            XCTAssertGreaterThan(try panelCount(project), try panelCount(plain))
        }
    }
}

extension TextureTests {
    func testLargeTexturedPlanRendersAtThumbnailSize() throws {
        var p = HouseProject(name: "Large plan")
        p.addRectangularRoom(name: "Room", center: .zero, width: 100_000, depth: 100_000)
        p.floors[0].rooms[0].flooring = Flooring(type: .wood, color: RGBA(hex: 0xAABBCC), scale: 0.05)
        let view = SavedView(name: "Plan", scope: .wholeHouse, mode: .plan2D)
        let image = try ViewRenderer.image(project: p, textures: [:], view: view, width: 320, height: 200)
        XCTAssertEqual(image.width, 320)
    }
}

/// Checks on the 2D plan drawing of a door in a wall shared by two rooms.
final class SharedDoorPlanTests: XCTestCase {

    /// Draws the plan into an off-screen picture and returns which pixels are dark (lines), row by row.
    private func darkPixels(_ project: HouseProject, _ options: PlanOptions, width: Int, height: Int) throws -> [Bool] {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // 100 pixels per metre, shifted so the whole two-room house is on the picture.
        PlanRenderer(project: project).draw(in: ctx, transform: PlanTransform(scale: 100, offset: CGPoint(x: 300, y: 300)),
                                            options: options, visible: CGRect(x: 0, y: 0, width: width, height: height))
        let bytes = try XCTUnwrap(ctx.data).bindMemory(to: UInt8.self, capacity: width * height * 4)
        return (0..<(width * height)).map { Int(bytes[$0 * 4]) + Int(bytes[$0 * 4 + 1]) + Int(bytes[$0 * 4 + 2]) < 380 }
    }

    /// The door's swing symbol must be in the same place whichever room is being viewed. Each room stores
    /// its own half of the door; in single-room view the selected room draws it, and it used to put the
    /// hinge in the middle of the wall instead of on the face of the room the door opens into.
    func testDoorSwingIsDrawnInTheSamePlaceWhicheverRoomIsSelected() throws {
        var project = HouseProject(name: "Two rooms")
        project.addRectangularRoom(name: "A", center: .zero, width: 4, depth: 4)
        project.addRectangularRoom(name: "B", center: Point2(4.114, 0), width: 4, depth: 4)
        // Plain white floors, so the only dark lines inside the rooms are the door symbol (wood has dark plank seams).
        for i in project.floors[0].rooms.indices {
            project.floors[0].rooms[i].flooring = Flooring(type: .concrete, color: RGBA(1, 1, 1))
        }
        let pair = try XCTUnwrap(project.floors[0].sharedWalls().first)
        let doorID = try XCTUnwrap(project.addOpening(Opening(kind: .door, offset: 2), toWall: pair.a.wallID))
        let door = try XCTUnwrap(project.opening(doorID)), twin = try XCTUnwrap(project.opening(try XCTUnwrap(door.linkedOpeningID)))

        // "Secondary" = the half that does NOT draw the door in the whole-house view. Selecting its room
        // makes it the one that draws, which is the case being checked.
        let secondary = door.drawsItsDoorOrWindow ? twin : door
        let secondaryLocation = try XCTUnwrap(project.openingLocation(secondary.id))
        let secondaryRoom = project.floors[0].rooms[secondaryLocation.path.room]
        let rooms = project.floors[0].rooms

        var options = PlanOptions()
        options.showGrid = false; options.showWallLengths = false; options.showDevices = false; options.showRoomLabels = false
        let width = 900, height = 600
        let wholeHouse = try darkPixels(project, options, width: width, height: height)
        options.scope = .room(secondaryRoom.id)       // the editor's single-room view: other rooms are drawn faintly
        options.ghostOtherRooms = true
        let otherRoomSelected = try darkPixels(project, options, width: width, height: height)

        // Compare only the insides of the two rooms (15 cm in from their walls): the swing is the only line there.
        var linePixels = 0, different = 0
        for y in 0..<height {
            for x in 0..<width {
                let metres = Point2(Double(x - 300) / 100, Double(y - 300) / 100)
                guard rooms.contains(where: { abs(metres.x - $0.origin.x) < 1.85 && abs(metres.y - $0.origin.y) < 1.85 }) else { continue }
                let a = wholeHouse[y * width + x], b = otherRoomSelected[y * width + x]
                if a { linePixels += 1 }
                if a != b { different += 1 }
            }
        }
        XCTAssertGreaterThan(linePixels, 50, "the door swing should be visible inside a room")
        XCTAssertLessThan(different, linePixels / 20, "the swing moved: \(different) of \(linePixels) line pixels differ")
    }
}

final class RailingTests: XCTestCase {
    func testRailingPostsAndHalfWallHeight() {
        var p = HouseProject(name: "Railing")
        let id = p.addRectangularRoom(name: "Room", center: .zero, width: 4, depth: 3)
        let room = p.room(id)!
        p.updateWall(room.walls[0].id) { $0.railing = true; $0.height = 1 }
        p.updateWall(room.walls[1].id) { $0.height = 1.1 }
        XCTAssertNil(p.addOpening(Opening(kind: .door, offset: 1), toWall: room.walls[0].id))
        let root = SceneBuilder.scene(project: p, textures: [:], options: SceneOptions()).rootNode
        let rail = root.childNode(withName: "wall:\(room.walls[0].id)", recursively: true)!
        let low = root.childNode(withName: "wall:\(room.walls[1].id)", recursively: true)!
        XCTAssertGreaterThan(rail.childNodes.count,10)
        XCTAssertEqual(rail.boundingBox.max.y,1,accuracy: 0.001)
        XCTAssertEqual(low.boundingBox.max.y,1.1,accuracy: 0.001)
    }
}

final class LabelPlacementTests: XCTestCase {
    /// A room or zone name moves out from under a device marker, stays inside its room, and stays put when nothing is in the way.
    func testLabelsKeepClearOfDeviceMarkers() {
        let room = [CGPoint(x: 0, y: 0), CGPoint(x: 400, y: 0), CGPoint(x: 400, y: 300), CGPoint(x: 0, y: 300)]
        let size = CGSize(width: 90, height: 36), preferred = CGPoint(x: 200, y: 150)
        func marker(_ x: CGFloat, _ y: CGFloat) -> CGRect { CGRect(x: x - 9, y: y - 9, width: 18, height: 18) }
        func box(_ c: CGPoint) -> CGRect { CGRect(x: c.x - 45, y: c.y - 18, width: 90, height: 36) }

        // Nothing near: the name does not move.
        XCTAssertEqual(PlanRenderer.clearLabelCenter(size: size, preferred: preferred, inside: room, avoiding: [marker(20, 20)]), preferred)

        // A marker on the name: it moves, clears the marker, stays in the room and does not go far.
        let onTop = [marker(210, 155)]
        let moved = PlanRenderer.clearLabelCenter(size: size, preferred: preferred, inside: room, avoiding: onTop)
        XCTAssertNotEqual(moved, preferred)
        XCTAssertFalse(box(moved).intersects(onTop[0]))
        XCTAssertTrue(CGRect(x: 0, y: 0, width: 400, height: 300).contains(box(moved)))
        XCTAssertLessThan(hypot(moved.x - preferred.x, moved.y - preferred.y), 50)

        // A room too small to hold the name anywhere else: it stays where it was.
        let tiny = [CGPoint(x: 150, y: 130), CGPoint(x: 250, y: 130), CGPoint(x: 250, y: 170), CGPoint(x: 150, y: 170)]
        XCTAssertEqual(PlanRenderer.clearLabelCenter(size: size, preferred: preferred, inside: tiny, avoiding: onTop), preferred)
    }
}
