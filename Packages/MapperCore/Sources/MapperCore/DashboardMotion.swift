import Foundation

/// Local, script-free images. The original control underneath keeps all tap and hold actions.
enum DashboardMotion: String, CaseIterable {
    case fan, light, garage, blind, lowering

    var filename: String { "mapper-state-\(rawValue).svg" }
    var svg: String {
        let artwork: String
        switch self {
        case .light:
            artwork = """
            <defs><radialGradient id="glow"><stop stop-color="#ffdd76" stop-opacity=".85"/>
            <stop offset="1" stop-color="#ffc452" stop-opacity="0"/></radialGradient></defs>
            <circle class="fade" cx="32" cy="32" r="32" fill="url(#glow)"/>
            """
        case .fan:
            artwork = """
            <circle cx="32" cy="32" r="30" fill="#fffbe8"/>
            <g class="fan" fill="#167c87">
            <path id="blade" d="M31 30 Q14 11 29 8 Q45 7 35 30 Z"/>
            <use href="#blade" transform="rotate(90 32 32)"/>
            <use href="#blade" transform="rotate(180 32 32)"/>
            <use href="#blade" transform="rotate(270 32 32)"/>
            <circle cx="32" cy="32" r="5"/></g>
            """
        case .garage, .blind, .lowering:
            let top = self == .garage ? "M9 23L32 9L55 23" : "M10 17H54"
            artwork = """
            <circle cx="32" cy="32" r="31" fill="#fffbe8"/>
            <g fill="none" stroke="#17687a" stroke-width="4" stroke-linecap="round">
            <path d="\(top) M13 50V23H51V50"/>
            <path class="\(self == .lowering ? "down" : "up")" d="M18 28H46M18 34H46M18 40H46M18 46H46"/></g>
            """
        }
        return """
        <svg xmlns="http://www.w3.org/2000/svg" width="64" height="64" viewBox="0 0 64 64">
        <style>
        .fan{transform-origin:32px 32px;animation:turn 1.6s linear infinite}
        .up,.down{transform-origin:32px 23px;animation:raise .85s ease both}
        .up{transform:scaleY(.22)} .down{animation-direction:reverse}
        .fade{animation:glow .5s ease both}
        @keyframes turn{to{transform:rotate(360deg)}}
        @keyframes raise{from{transform:scaleY(1)}to{transform:scaleY(.22)}}
        @keyframes glow{from{opacity:0}to{opacity:1}}
        @media (prefers-reduced-motion: reduce){*{animation:none!important}}
        </style>
        \(artwork)
        </svg>
        """
    }

    static func states(for control: ControlPlacement) -> [(String, DashboardMotion)] {
        if control.kind.isLightMarker { return [("on", .light)] }
        guard control.design.icon == nil else { return [] }
        switch control.kind {
        case .fan: return [("on", .fan)]
        case .garageDoor, .blind:
            let image: DashboardMotion = control.kind == .garageDoor ? .garage : .blind
            return [("opening", image), ("open", image), ("closing", .lowering)]
        default: return []
        }
    }

    func layer(_ control: ControlPlacement, state: String, prefix: String, size: Double) -> String {
        let diameter = Int(size * (self == .light ? 3.6 : 1.15))
        return """
          - type: conditional
            conditions:
              - condition: state
                entity: \(control.entityID)
                state: "\(state)"
            elements:
              - type: image
                image: \(prefix)/\(filename)
                tap_action:
                  action: none
                hold_action:
                  action: none
                style:
                  left: \(HAExporter.percent(control.x))
                  top: \(HAExporter.percent(control.y))
                  width: \(diameter)px
                  pointer-events: none

        """
    }
}
