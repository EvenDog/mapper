import Foundation

/// Explicit settings only. Live readings are never serialized automatically.
public struct SceneLight: Codable, Hashable, Sendable {
    public var on: Bool
    public var percent: Int?
    public var kelvin: Int?
    public var rgb: [Int]?

    public init(on: Bool = true, percent: Int? = nil, kelvin: Int? = nil, rgb: [Int]? = nil) {
        self.on = on
        self.percent = percent
        self.kelvin = kelvin
        self.rgb = rgb
    }
}

public struct LightingScene: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var symbol: String
    public var tint: String
    public var pinned = false
    /// A scoped preset adapts to a room or floor. Custom scenes address an explicit list.
    public var preset: SceneLight?
    public var lights: [String: SceneLight] = [:]

    public init(id: UUID = UUID(), name: String, symbol: String = "lightbulb", tint: String = "Amber", preset: SceneLight? = nil) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.tint = tint
        self.preset = preset
    }

    public static let movie = LightingScene(id: UUID(uuidString: "C8C0B022-D445-40F1-A381-A472B491D1A1")!,
        name: "Movie Night", symbol: "film", tint: "Purple", preset: SceneLight(percent: 15, kelvin: 2400))
    public static let relax = LightingScene(id: UUID(uuidString: "C8C0B022-D445-40F1-A381-A472B491D1A2")!,
        name: "Relax", symbol: "moon.stars", preset: SceneLight(percent: 45, kelvin: 3000))
    public static let off = LightingScene(id: UUID(uuidString: "C8C0B022-D445-40F1-A381-A472B491D1A3")!,
        name: "All Off", symbol: "lightbulb.slash", tint: "Blue", preset: SceneLight(on: false))
}

public extension HouseProject {
    var sceneList: [LightingScene] { lightingScenes ?? [.movie, .relax, .off] }
}
