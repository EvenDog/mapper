import Foundation

public extension Furniture {
    var isBuildingElement: Bool {
        guard assetRef == nil, kind != "nicheShelf" else { return false }
        let category = FurnitureCatalog.item(kind).category
        return category == "Structure" || category == "Stairs"
    }
}

public extension HouseProject {
    /// Rendering and hit testing only. Keep the source project for editing and saving.
    var structurePlan: HouseProject {
        var plan = self
        plan.devices = []
        for f in plan.floors.indices {
            plan.floors[f].traceImage = nil
            for r in plan.floors[f].rooms.indices {
                var room = plan.floors[f].rooms[r]
                room.furniture.removeAll { !$0.isBuildingElement }
                room.zones = nil
                room.flooring = Flooring(type: .concrete, color: RGBA(hex: 0xF5F6F7))
                plan.floors[f].rooms[r] = room
            }
        }
        return plan
    }
}
