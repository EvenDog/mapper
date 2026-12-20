// PlanPreview.swift
// A top-down drawing of scanned rooms, using the same PlanRenderer as the Mac editor — so the
// phone shows exactly what the Mac will import.

import MapperCore
import MapperRender
import SwiftUI

let defaultMetric = Locale.current.measurementSystem == .metric

extension ScanBundle {
    /// The scan converted to editable rooms inside a throw-away project (for previewing and measuring).
    var previewProject: HouseProject {
        var project = HouseProject(name: name)
        let converted = ScanImporter.rooms(from: self).rooms
        project.floors[0].rooms = converted
        // Devices marked on the phone, keeping their ids so a marker can be matched back to its device.
        project.devices = zip(rooms, converted).flatMap { ScanImporter.devices(from: $0, placedIn: $1, preservingIDs: true) }
        return project
    }
}

struct PlanPreview: View {
    let project: HouseProject
    var selectedRoomID: UUID?
    var showWallLengths = true
    var highlights: Set<UUID> = []
    var viewport: PlanTransform?
    var showDevices = false
    var showRoomLabels = true
    var plainFloors = false
    @AppStorage("metric") private var metric = defaultMetric

    var body: some View {
        // Canvas is SwiftUI's free-drawing view; withCGContext hands over a CoreGraphics context for the shared renderer.
        Canvas { context, size in
            guard let transform = viewport ?? Self.fit(project, in: size) else { return }
            context.withCGContext { cg in
                var options = PlanOptions()
                options.units = metric ? .metric : .imperial
                options.showGrid = false
                options.plainFloors = plainFloors
                options.showDevices = showDevices
                options.showRoomLabels = showRoomLabels
                options.showWallLengths = showWallLengths
                options.selection = highlights
                if let selectedRoomID { options.selection.insert(selectedRoomID) }
                PlanRenderer(project: project).draw(in: cg, transform: transform, options: options,
                                                    visible: CGRect(origin: .zero, size: size))
            }
        }
        .background(Color(white: 0.97))
    }

    /// The pan/zoom that fits every room into a view of the given size.
    static func fit(_ project: HouseProject, in size: CGSize) -> PlanTransform? {
        guard let bounds = project.floors[0].worldBounds?.expanded(by: 0.7), size.width > 10, size.height > 10 else { return nil }
        let scale = min(size.width / bounds.width, size.height / bounds.height)
        return PlanTransform(scale: scale, offset: CGPoint(x: size.width / 2 - bounds.center.x * scale,
                                                           y: size.height / 2 - bounds.center.y * scale))
    }
}

extension ScanRoom {
    var previewProject: HouseProject {
        var scan = ScanBundle(name: name)
        scan.rooms = [self]
        return scan.previewProject
    }
}
