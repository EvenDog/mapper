// convert-kenney.swift
// A one-off tool: reads the 3D models of the Kenney Furniture Kit (CC0, www.kenney.nl) and writes
// them as one compact Swift file the apps can carry inside themselves (KenneyData.swift).
//
// Usage (from the project folder), with the kit's zip unpacked somewhere:
//   swift Tools/convert-kenney.swift "/path/to/kit/Models" > Packages/MapperCore/Sources/MapperCore/KenneyData.swift
//
// The kit's models are OBJ files: plain text listing corner points ("v x y z") and faces ("f 1 2 3")
// that join them, with a "usemtl name" line whenever the colour changes. Each has an MTL file beside
// it giving the colours ("newmtl name" then "Kd red green blue").
//
// What is written for each model, all squeezed with zlib and stored as base64 text
// (KenneyLibrary.swift reads it back):
//   name, size in the kit's own units, then one group of triangles per colour.
// Corner positions are stored as whole numbers 0...65535 across the model's own bounding box,
// which is plenty of detail for furniture and a third of the size of full decimals.

import Foundation

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("Usage: swift Tools/convert-kenney.swift <Models folder>\n".utf8))
    exit(2)
}
let folder = URL(fileURLWithPath: CommandLine.arguments[1])

/// Reads an MTL file and returns each material's colour as three 0...1 numbers.
func colours(in url: URL) -> [String: [Double]] {
    var result: [String: [Double]] = [:]
    var current = ""
    for line in ((try? String(contentsOf: url, encoding: .utf8)) ?? "").split(whereSeparator: \.isNewline) {
        let words = line.split(separator: " ")
        if words.first == "newmtl", words.count > 1 { current = String(words[1]) }
        if words.first == "Kd", words.count >= 4 { result[current] = words[1...3].compactMap { Double($0) } }
    }
    return result
}

/// Small helpers that add numbers to the output as raw bytes (lowest byte first).
extension Data {
    mutating func add(_ value: UInt8) { append(value) }
    mutating func add(_ value: UInt16) { append(UInt8(value & 0xFF)); append(UInt8(value >> 8)) }
    mutating func add(_ value: UInt32) { for shift in [0, 8, 16, 24] { append(UInt8((value >> UInt32(shift)) & 0xFF)) } }
    mutating func add(_ value: Float) { add(value.bitPattern) }
}

/// The area of a triangle, used to find which colour covers most of a model.
func area(_ a: [Double], _ b: [Double], _ c: [Double]) -> Double {
    let u = [b[0] - a[0], b[1] - a[1], b[2] - a[2]], v = [c[0] - a[0], c[1] - a[1], c[2] - a[2]]
    let n = [u[1] * v[2] - u[2] * v[1], u[2] * v[0] - u[0] * v[2], u[0] * v[1] - u[1] * v[0]]
    return (n[0] * n[0] + n[1] * n[1] + n[2] * n[2]).squareRoot() / 2
}

let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
    .filter { $0.pathExtension == "obj" }
    .sorted { $0.lastPathComponent < $1.lastPathComponent }

var out = Data()
out.add(UInt16(files.count))
for file in files {
    let name = file.deletingPathExtension().lastPathComponent
    let palette = colours(in: file.deletingPathExtension().appendingPathExtension("mtl"))
    var points: [[Double]] = []
    var material = ""
    var order: [String] = []                          // materials in the order they first appear
    var triangles: [String: [[Double]]] = [:]         // material -> corner points, three per triangle
    for line in try String(contentsOf: file, encoding: .utf8).split(whereSeparator: \.isNewline) {
        let words = line.split(separator: " ")
        switch words.first {
        case "v": points.append(words[1...3].compactMap { Double($0) })
        case "usemtl": material = String(words[1])
        case "f":
            // A face corner looks like "12/5/3": the first number is the point (counted from 1).
            let corners = words.dropFirst().compactMap { Int($0.split(separator: "/")[0]) }.map { points[$0 - 1] }
            if triangles[material] == nil { order.append(material) }
            // A face with more than three corners is cut into a fan of triangles from its first corner.
            for i in 1..<(corners.count - 1) { triangles[material, default: []] += [corners[0], corners[i], corners[i + 1]] }
        default: break
        }
    }
    // The model's bounding box: its lowest and highest point along each direction.
    var low = [Double](repeating: .infinity, count: 3), high = [Double](repeating: -.infinity, count: 3)
    for corner in triangles.values.joined() { for i in 0..<3 { low[i] = min(low[i], corner[i]); high[i] = max(high[i], corner[i]) } }
    let span = (0..<3).map { max(high[$0] - low[$0], 1e-6) }

    // Put the colour that covers the most surface first: that is the part the user may recolour.
    // Glass never counts, so a glass table keeps its glass.
    func covered(_ m: String) -> Double {
        let t = triangles[m]!
        return m == "glass" ? 0 : stride(from: 0, to: t.count, by: 3).reduce(0) { $0 + area(t[$1], t[$1 + 1], t[$1 + 2]) }
    }
    order.sort { covered($0) > covered($1) }

    out.add(UInt8(name.utf8.count)); out.append(contentsOf: Array(name.utf8))
    for i in 0..<3 { out.add(Float(span[i])) }
    out.add(UInt8(order.count))
    for m in order {
        let rgb = palette[m] ?? [0.8, 0.8, 0.8]
        for channel in rgb { out.add(UInt8((channel * 255).rounded())) }
        out.add(UInt8(m == "glass" ? 1 : 0))
        let t = triangles[m]!
        out.add(UInt32(t.count / 3))
        for corner in t { for i in 0..<3 { out.add(UInt16(((corner[i] - low[i]) / span[i] * 65535).rounded())) } }
    }
}

// Squeeze the bytes (zlib is the same method zip files use) and write them as base64, which spells
// any bytes with ordinary letters and digits so they can sit inside a Swift source file.
let packed = try (out as NSData).compressed(using: .zlib) as Data
let text = packed.base64EncodedString(options: [.lineLength76Characters, .endLineWithLineFeed])
print("""
// KenneyData.swift
// GENERATED by Tools/convert-kenney.swift. Do not edit by hand: run the tool again instead.
// The 3D shapes of the Kenney Furniture Kit (CC0, www.kenney.nl), squeezed and written as text.
// KenneyLibrary.swift turns this back into furniture for the Library.

enum KenneyData {
    static let base64 = \"\"\"
\(text)
\"\"\"
}
""")
FileHandle.standardError.write(Data("Packed \(files.count) models: \(out.count) bytes, \(packed.count) squeezed.\n".utf8))
