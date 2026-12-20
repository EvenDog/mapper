import Foundation

public struct DashboardFinding: Sendable {
    public enum Kind: Sendable { case view, link, unavailable, asset, overlap }
    public let kind: Kind
    public let viewID: UUID
    public let title: String
    public let detail: String
}

public extension HouseProject {
    /// nil states means offline. An empty, fetched state list has a different meaning.
    func dashboardChecks(views chosen: [SavedView], textures available: [String: Data],
                         states: [String: String]?) -> [DashboardFinding] {
        var findings: [DashboardFinding] = []
        for view in chosen {
            func add(_ kind: DashboardFinding.Kind, _ title: String, _ detail: String) {
                findings.append(.init(kind: kind, viewID: view.id, title: title, detail: detail))
            }
            func check(_ title: String, _ id: String, _ valid: Bool) {
                guard valid else {
                    add(.link, title, id.isEmpty ? "No entity linked. This item will be skipped." : "Invalid entity for this type · \(id). This item will be skipped.")
                    return
                }
                guard let states else { return }
                guard let state = states[id] else {
                    add(.link, title, "Missing from Home Assistant · \(id)")
                    return
                }
                if state == "unavailable" || state == "unknown" { add(.unavailable, title, "\(id) · \(state)") }
            }

            if case .floor(let id) = view.scope, !floors.contains(where: { $0.id == id }) {
                add(.view, view.name, "The selected floor no longer exists.")
                continue
            }
            guard view.imageWidth > 0, view.imageHeight > 0, projection(for: view) != nil else {
                add(.view, view.name, "No renderable plan. Check the view scope and image size.")
                continue
            }
            let controls = controlPlacements(for: view)
            for device in devices(in: view.scope) {
                check(device.name, device.entityID, device.hasValidEntityID)
                if !controls.contains(where: { $0.deviceID == device.id }) {
                    add(.link, device.name, "The marker cannot be placed. Check its attachment.")
                }
            }
            for room in rooms(in: view.scope) {
                for zone in room.zoneList { check(zone.name, zone.entityID, zone.hasValidEntityID) }
                if room.flooring.type == .image {
                    let texture = textures.first { $0.id == room.flooring.textureID }
                    if texture.flatMap({ available[$0.fileName] })?.isEmpty != false {
                        add(.asset, room.name, "Missing floor image · \(texture?.fileName ?? "Choose a new image")")
                    }
                }
                for item in room.furniture where item.assetRef != nil && furnitureModel(item.assetRef)?.triangles.isEmpty != false {
                    add(.asset, item.name, "Missing 3D model in \(room.name). Replace the piece or import its model again.")
                }
            }
            // Compare the final, nudged positions at the target phone or tablet size.
            let width = view.scope.isRoom ? 390.0 : 800.0
            let height = width * Double(view.imageHeight) / Double(view.imageWidth)
            let diameter = view.iconSize + 2 * min(14, max(4, ((48 - view.iconSize) / 2).rounded(.down)))
            for (i, a) in controls.enumerated() {
                for b in controls.dropFirst(i + 1) {
                    if hypot((a.x - b.x) * width, (a.y - b.y) * height) < diameter - 0.1 {
                        add(.overlap, "\(a.name) and \(b.name)", "Controls overlap at \(Int(width)) pt. Drag one marker clear of the other.")
                    }
                }
            }
        }
        return findings
    }
}

public extension DeviceKind {
    var isLightMarker: Bool { self == .light || self == .lamp || self == .ceilingLight }
    func isActiveState(_ state: String) -> Bool {
        switch self {
        case .garageDoor, .blind: return state == "open" || state == "opening"
        case .lock: return state == "unlocked" || state == "unlocking"
        default: return state == "on"
        }
    }
}
