#if os(macOS)
import Foundation
import MapperCore
@testable import MapperRender
import SceneKit
import XCTest

final class ModelImportTests: XCTestCase {
    private func read(_ data: Data, _ ext: String) throws -> FurnitureModel {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        return try ModelImport.read(url)
    }

    func testOBJSurvivesSaveDuplicateAndReplace() throws {
        let obj = """
        v 0 0 0
        v 2 0 0
        v 0 1 0
        v 0 0 3
        f 1 2 3
        f 1 4 2
        f 2 4 3
        f 3 4 1

        """
        let model = try read(Data(obj.utf8), "obj")
        XCTAssertEqual(model.triangles.count, 144)
        var project = HouseProject(name: "Test")
        let room = project.addRectangularRoom(name: "Room", center: .zero, width: 5, depth: 5)
        project.furnitureModels = [model]
        var piece = model.make(at: .zero)
        piece.size = Size3(width: 3, depth: 2, height: 1)
        project.addFurniture(piece, toRoom: room)
        var destination = HouseProject(name: "Other house")
        let target = destination.addRectangularRoom(name: "Office", center: .zero, width: 4, depth: 4)
        let clipboard = project.clipboard(of: [.furniture(piece.id)])
        destination.paste(clipboard, into: target)
        destination.paste(clipboard, into: target)
        XCTAssertEqual(destination.furnitureModels, [model])
        XCTAssertEqual(destination.room(target)?.furniture.compactMap(\.assetRef), [model.id.uuidString, model.id.uuidString])
        let other = try XCTUnwrap(project.duplicateFurniture(piece.id))
        project.replaceFurniture(other, withKind: "desk", keepSize: false)
        XCTAssertNil(project.furniture(other)?.assetRef)
        let copy = try ProjectPackage.decodeProject(ProjectPackage.encodeProject(project))
        XCTAssertEqual(project, copy)
        let scene = SceneBuilder.scene(project: copy, textures: [:], options: SceneOptions())
        let node = try XCTUnwrap(scene.rootNode.childNode(withName: "furniture:\(piece.id)", recursively: true))
        let geometry = try XCTUnwrap(node.childNodes.first?.geometry)
        XCTAssertEqual(geometry.elements.first?.primitiveCount, 4)
        XCTAssertEqual(geometry.boundingBox.min.x, -1.5, accuracy: 0.001)
        XCTAssertEqual(geometry.boundingBox.min.y, 0, accuracy: 0.001)
        XCTAssertEqual(geometry.boundingBox.max.z, 1, accuracy: 0.001)
    }

    func testUSDZ() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = """
        #usda 1.0
        (
            metersPerUnit = 1
            upAxis = "Y"
        )
        def Mesh "Test" {
            int[] faceVertexCounts = [3,3,3,3]
            int[] faceVertexIndices = [0,1,2,0,3,1,1,3,2,2,3,0]
            point3f[] points = [(0,0,0),(2,0,0),(0,1,0),(0,0,3)]
            uniform token subdivisionScheme = "none"
        }
        """
        try source.write(to: dir.appendingPathComponent("test.usda"), atomically: true, encoding: .utf8)
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/usdzip") else { throw XCTSkip("Requires usdzip") }
        let tool = Process()
        tool.executableURL = URL(fileURLWithPath: "/usr/bin/usdzip")
        tool.currentDirectoryURL = dir
        tool.arguments = ["test.usdz", "test.usda"]
        try tool.run()
        tool.waitUntilExit()
        XCTAssertEqual(tool.terminationStatus, 0)
        let asset = try ModelImport.read(dir.appendingPathComponent("test.usdz"))
        XCTAssertEqual(asset.triangles.count, 144)
    }

    func testEmbeddedAndBinaryGLTF() throws {
        let floats: [Float] = [0,0,0, 1,0,0, 0,1,1]
        var data = floats.withUnsafeBytes { Data($0) }
        data.append(contentsOf: [0,1,2,0])
        let json = """
        {"asset":{"version":"2.0"},"scenes":[{"nodes":[0]}],"nodes":[{"children":[1],"scale":[2,3,4]},{"mesh":0}],
        "meshes":[{"primitives":[{"attributes":{"POSITION":0},"indices":1}]}],
        "buffers":[{"byteLength":40}],"bufferViews":[{"buffer":0,"byteLength":36},{"buffer":0,"byteOffset":36,"byteLength":3}],
        "accessors":[{"bufferView":0,"componentType":5126,"count":3,"type":"VEC3"},{"bufferView":1,"componentType":5121,"count":3,"type":"SCALAR"}]}
        """
        let embedded = json.replacingOccurrences(of: #""byteLength":40"#, with: #""byteLength":40,"uri":"data:application/octet-stream;base64,\#(data.base64EncodedString())""#)
        let model = try read(Data(embedded.utf8), "gltf")
        XCTAssertEqual(model.size, Size3(width: 2, depth: 4, height: 3))
        var header = Data(json.utf8)
        while header.count % 4 != 0 { header.append(32) }
        var glb = Data("glTF".utf8)
        func word(_ n: Int) { withUnsafeBytes(of: UInt32(n)) { glb.append(contentsOf: $0) } }
        word(2); word(28 + header.count + data.count)
        word(header.count); word(0x4E4F534A); glb.append(header)
        word(data.count); word(0x004E4942); glb.append(data)
        XCTAssertEqual(try read(glb, "glb").triangles, model.triangles)
        glb[glb.count - 2] = 99
        XCTAssertThrowsError(try read(glb, "glb"))
        XCTAssertThrowsError(try read(Data(glb.dropLast()), "glb"))
        XCTAssertThrowsError(try read(Data(json.utf8), "gltf"))
    }
}
#endif
