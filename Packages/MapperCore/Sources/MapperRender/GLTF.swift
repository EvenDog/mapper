#if os(macOS)
import Foundation
import simd

/// Static glTF 2.0 scenes. Only embedded buffers are read, never paths or network URLs.
struct GLTF: Decodable {
    struct Asset: Decodable { let version: String }
    struct Buffer: Decodable { let uri: String?; let byteLength: Int }
    struct View: Decodable { let buffer, byteLength: Int; let byteOffset, byteStride: Int? }
    struct Accessor: Decodable {
        let bufferView, componentType, count: Int
        let byteOffset: Int?
        let type: String
        let sparse: Ignored?
    }
    struct Ignored: Decodable {}
    struct Primitive: Decodable { let attributes: [String: Int]; let indices, mode: Int? }
    struct Shape: Decodable { let primitives: [Primitive] }
    struct Scene: Decodable { let nodes: [Int] }
    struct Node: Decodable {
        let mesh, skin: Int?
        let children: [Int]?
        let translation, rotation, scale, matrix: [Float]?

        func transform() throws -> simd_float4x4 {
            if let m = matrix {
                guard m.count == 16 else { throw ModelError.invalid }
                func column(_ i: Int) -> SIMD4<Float> { SIMD4(m[i], m[i+1], m[i+2], m[i+3]) }
                return simd_float4x4(column(0), column(4), column(8), column(12))
            }
            let t = translation ?? [0,0,0], r = rotation ?? [0,0,0,1], s = scale ?? [1,1,1]
            guard t.count == 3, r.count == 4, s.count == 3 else { throw ModelError.invalid }
            var m = simd_float4x4(simd_quatf(ix: r[0], iy: r[1], iz: r[2], r: r[3]))
            for i in 0..<3 { m[i] *= s[i] }
            m[3] = SIMD4(t[0], t[1], t[2], 1)
            return m
        }
    }
    let asset: Asset
    let buffers: [Buffer]
    let bufferViews: [View]
    let accessors: [Accessor]
    let meshes: [Shape]
    let nodes: [Node]
    let scenes: [Scene]
    let scene: Int?
    let extensionsRequired: [String]?

    static func corners(_ data: Data) throws -> [SIMD3<Float>] {
        var json = data, binary: Data?
        if data.starts(with: "glTF".utf8) {
            try data.withUnsafeBytes { bytes in
                guard try bytes.indexValue(4, 4) == 2, try bytes.indexValue(8, 4) == data.count else { throw ModelError.invalid }
                var offset = 12
                func chunk(_ type: Int) throws -> Data {
                    let n = try bytes.indexValue(offset, 4)
                    guard try bytes.indexValue(offset + 4, 4) == type, offset + 8 + n <= data.count else { throw ModelError.invalid }
                    offset += 8 + n
                    return data.subdata(in: (offset-n)..<offset)
                }
                json = try chunk(0x4E4F534A)
                if offset < data.count { binary = try chunk(0x004E4942) }
            }
        }
        guard let file = try? JSONDecoder().decode(GLTF.self, from: json),
              file.asset.version == "2.0", file.extensionsRequired?.isEmpty != false else { throw ModelError.unsupported }
        let contents = try file.buffers.enumerated().map { i, buffer -> Data in
            let bytes: Data?
            if let uri = buffer.uri {
                guard let comma = uri.firstIndex(of: ","), uri.hasPrefix("data:"), uri[..<comma].hasSuffix(";base64") else { throw ModelError.unsupported }
                bytes = Data(base64Encoded: String(uri[uri.index(after: comma)...]))
            } else { bytes = i == 0 ? binary : nil }
            guard let bytes, buffer.byteLength >= 0, buffer.byteLength <= bytes.count else { throw ModelError.invalid }
            return bytes
        }
        return try file.readScene(contents)
    }

    private func readScene(_ contents: [Data]) throws -> [SIMD3<Float>] {
        func stream(_ id: Int, positions: Bool) throws -> (data: Data, offset: Int, step: Int, width: Int, count: Int) {
            let a = try accessors.checked(id)
            let v = try bufferViews.checked(a.bufferView)
            let data = try contents.checked(v.buffer)
            let width = positions ? 12 : [5121:1, 5123:2, 5125:4][a.componentType] ?? 0
            guard a.sparse == nil, width > 0, positions ? (a.type == "VEC3" && a.componentType == 5126) : a.type == "SCALAR" else { throw ModelError.unsupported }
            let start = v.byteOffset ?? 0, skip = a.byteOffset ?? 0, step = v.byteStride ?? width
            guard (0...data.count).contains(start), (0...(data.count-start)).contains(v.byteLength),
                  (0...v.byteLength).contains(skip), (width...252).contains(step),
                  (1...data.count).contains(a.count), skip + (a.count-1)*step + width <= v.byteLength else { throw ModelError.invalid }
            return (data, start+skip, step, width, a.count)
        }
        var result: [SIMD3<Float>] = [], visited = Set<Int>()
        var pending = try scenes.checked(scene ?? 0).nodes.map { ($0, matrix_identity_float4x4) }
        while let (id, parent) = pending.popLast() {
            guard visited.insert(id).inserted else { throw ModelError.invalid }
            let node = try nodes.checked(id)
            guard node.skin == nil else { throw ModelError.unsupported }
            let world = try parent * node.transform()
            pending += (node.children ?? []).map { ($0, world) }
            guard let mesh = node.mesh else { continue }
            for part in try meshes.checked(mesh).primitives {
                guard part.mode ?? 4 == 4, let pos = part.attributes["POSITION"] else { throw ModelError.unsupported }
                let vertices = try stream(pos, positions: true)
                let indices = try part.indices.map { try stream($0, positions: false) }
                let count = indices?.count ?? vertices.count
                guard count % 3 == 0 else { throw ModelError.invalid }
                guard count <= 300_000 - result.count else { throw ModelError.large }
                try vertices.data.withUnsafeBytes { bytes in
                    for i in 0..<count {
                        var j = i
                        if let indices {
                            j = try indices.data.withUnsafeBytes { try $0.indexValue(indices.offset + i * indices.step, indices.width) }
                        }
                        guard j < vertices.count else { throw ModelError.invalid }
                        let offset = vertices.offset + j * vertices.step
                        func f(_ n: Int) -> Float { bytes.loadUnaligned(fromByteOffset: offset+n, as: Float.self) }
                        result.append((world * SIMD4(f(0), f(4), f(8), 1)).xyzPoint)
                    }
                }
            }
        }
        return result
    }
}

private extension Array {
    func checked(_ i: Int) throws -> Element {
        guard indices.contains(i) else { throw ModelError.invalid }
        return self[i]
    }
}
#endif
