import Foundation

public enum DashboardTap: String, Codable, CaseIterable, Sendable {
    case automatic, details, none, toggle
    public var title: String {
        switch self {
        case .automatic: "Device default"
        case .details: "More info"
        case .none: "No action"
        case .toggle: "Toggle"
        }
    }
}

public struct DashboardStyle: Codable, Equatable, Sendable {
    public var icon: DeviceKind?
    public var label = ""
    public var showLabel = false
    public var background: RGBA?
    public var tap: DashboardTap = .automatic
    public init() {}

    public var cssBackground: String {
        guard let background else { return "rgba(255, 255, 255, 0.88)" }
        func byte(_ value: Double) -> Int { Int((min(1, max(0, value)) * 255).rounded()) }
        return "rgb(\(byte(background.r)), \(byte(background.g)), \(byte(background.b)))"
    }
}

public extension ControlPlacement {
    var design: DashboardStyle { style ?? DashboardStyle() }
    var showsReading: Bool {
        if case .reading = kind.dashboardControl { return design.icon == nil }
        return false
    }
    func action(locksToggleOnTap: Bool) -> String {
        switch design.tap {
        case .none: return "none"
        case .details: return "more-info"
        case .toggle, .automatic:
            let allowed = kind.dashboardControl == .toggle || (kind.dashboardControl == .guarded && locksToggleOnTap)
            return allowed ? "toggle" : "more-info"
        }
    }
}

public extension SavedView {
    mutating func setStyle(_ style: DashboardStyle, for id: UUID) {
        var styles = controlStyles ?? [:]
        styles[id] = style == DashboardStyle() ? nil : style
        controlStyles = styles.isEmpty ? nil : styles
    }
}
