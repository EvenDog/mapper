import Foundation

public struct FurnitureModel: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var name: String
    public var size: Size3
    /// Triangle corners as packed little-endian XYZ Float32, centred on X/Z, Y from 0 to 1.
    public let triangles: Data

    public init(name: String, size: Size3, triangles: Data) {
        id = UUID()
        self.name = name
        self.size = size
        self.triangles = triangles
    }

    public func make(at point: Point2) -> Furniture {
        var piece = Furniture(name: name, kind: "box", position: point, size: size,
                              color: RGBA(hex: 0xB59778), material: .wood)
        piece.assetRef = id.uuidString
        return piece
    }
}
