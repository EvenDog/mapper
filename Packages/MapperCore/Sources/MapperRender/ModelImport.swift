import Foundation
import MapperCore
import SceneKit
import simd

enum ModelError: LocalizedError {
    case invalid, large, unsupported
    var errorDescription: String? {
        switch self {
        case .invalid: "No usable 3D shape found. Check that the model has width, depth and height."
        case .large: "Choose a smaller model (up to 32 MB and 100,000 triangles)."
        case .unsupported: "Use a triangulated OBJ, USDZ, GLB or glTF 2.0 with embedded buffers and no compression."
        }
    }
}

extension FurnitureModel {
    func renderNode(_ piece: Furniture, selected: Bool) -> SCNNode? {
        guard triangles.count <= 3_600_000, triangles.count.isMultiple(of: 36) else { return nil }
        var mesh = Mesh()
        let valid = triangles.withUnsafeBytes { bytes in
            func point(_ i: Int) -> SCNVector3? {
                let v = bytes.loadUnaligned(fromByteOffset: i, as: SIMD3Storage.self)
                guard abs(v.x) <= 0.501, abs(v.z) <= 0.501, (0...1).contains(v.y) else { return nil }
                return SCNVector3(Double(v.x) * piece.size.width, Double(v.y) * piece.size.height, Double(v.z) * piece.size.depth)
            }
            for i in stride(from: 0, to: bytes.count, by: 36) {
                guard let a = point(i), let b = point(i+12), let c = point(i+24) else { return false }
                mesh.triangle(a, b, c)
            }
            return true
        }
        return valid ? mesh.node(color: piece.color, glass: piece.material == .glass, selected: selected) : nil
    }
}

// SIMD3<Float> itself is padded to 16 bytes.
private struct SIMD3Storage { var x, y, z: Float }

#if os(macOS)
public enum ModelImport {
    public static func read(_ url: URL) throws -> FurnitureModel {
        guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 32_000_000 else { throw ModelError.large }
        let points: [SIMD3<Float>]
        switch url.pathExtension.lowercased() {
        case "usdz", "obj":
            let scene = try SCNScene(url: url, options: [.convertToYUp: true, .flattenScene: true])
            points = try corners(scene.rootNode)
        case "gltf", "glb":
            points = try GLTF.corners(Data(contentsOf: url))
        default: throw ModelError.unsupported
        }
        var low = SIMD3<Float>(repeating: .infinity), high = -low
        for p in points {
            guard p.x.isFinite, p.y.isFinite, p.z.isFinite else { throw ModelError.invalid }
            low = simd_min(low, p)
            high = simd_max(high, p)
        }
        let span = high - low
        guard span.min() > 0.000001, span.max().isFinite else { throw ModelError.invalid }
        // Unitless exports often use centimetres or millimetres. Fit outliers proportionally.
        let scale: Float = (0.05...10).contains(span.max()) ? 1 : 1 / span.max()
        var packed = Data(capacity: points.count * 12)
        for p in points {
            let v = (p - low) / span
            var xyz = SIMD3Storage(x: v.x - 0.5, y: v.y, z: v.z - 0.5)
            withUnsafeBytes(of: &xyz) { packed.append(contentsOf: $0) }
        }
        return FurnitureModel(name: url.deletingPathExtension().lastPathComponent,
                              size: Size3(width: Double(span.x * scale), depth: Double(span.z * scale), height: Double(span.y * scale)),
                              triangles: packed)
    }

    private static func corners(_ root: SCNNode) throws -> [SIMD3<Float>] {
        var result: [SIMD3<Float>] = []
        var pending = [root]
        while let node = pending.popLast() {
            guard !node.isHidden else { continue }
            pending += node.childNodes
            guard let geometry = node.geometry, let source = geometry.sources(for: .vertex).first else { continue }
            guard source.usesFloatComponents, source.bytesPerComponent == 4, source.componentsPerVector >= 3 else { throw ModelError.unsupported }
            let transform = node.simdWorldTransform * node.simdPivot.inverse
            let vertices = source.data
            for element in geometry.elements {
                guard element.primitiveType == .triangles else { throw ModelError.unsupported }
                guard element.primitiveCount <= 100_000 - result.count / 3 else { throw ModelError.large }
                try element.data.withUnsafeBytes { indices in
                    try vertices.withUnsafeBytes { bytes in
                        for i in 0..<(element.primitiveCount * 3) {
                            let index = try indices.indexValue(i * element.bytesPerIndex, element.bytesPerIndex)
                            guard index < source.vectorCount else { throw ModelError.invalid }
                            let offset = source.dataOffset + index * source.dataStride
                            guard offset <= bytes.count - 12 else { throw ModelError.invalid }
                            let p = bytes.loadUnaligned(fromByteOffset: offset, as: SIMD3Storage.self)
                            result.append((transform * SIMD4(p.x, p.y, p.z, 1)).xyzPoint)
                        }
                    }
                }
            }
        }
        return result
    }
}

extension SIMD4<Float> {
    var xyzPoint: SIMD3<Float> { SIMD3(x, y, z) }
}

extension UnsafeRawBufferPointer {
    func indexValue(_ offset: Int, _ width: Int) throws -> Int {
        guard offset >= 0, offset <= count - width else { throw ModelError.invalid }
        switch width {
        case 1: return Int(self[offset])
        case 2: return Int(loadUnaligned(fromByteOffset: offset, as: UInt16.self))
        case 4: return Int(loadUnaligned(fromByteOffset: offset, as: UInt32.self))
        default: throw ModelError.unsupported
        }
    }
}
#endif

#if os(macOS)
extension FurnitureModel {
    public func previewScene() -> SCNScene {
        let scene = SCNScene()
        if let node = renderNode(make(at: .zero), selected: false) { scene.rootNode.addChildNode(node) }
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.automaticallyAdjustsZRange = true
        let extent = max(size.width, size.height, size.depth)
        camera.position = SCNVector3(extent, size.height/2 + extent * 0.8, extent * 1.5)
        camera.look(at: SCNVector3(0, size.height/2, 0))
        scene.rootNode.addChildNode(camera)
        return scene
    }
}
#endif
