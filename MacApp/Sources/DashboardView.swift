// DashboardView.swift
// The "Dashboard" mode: choose a saved view, see the picture exactly as it will be exported,
// and see where each Home Assistant control will sit on it. Controls can be dragged to nudge
// them, and clicked to flip a SIMULATED state (clearly labelled — nothing here talks to real devices).

import MapperCore
import MapperRender
import SwiftUI

struct DashboardView: View {
    @ObservedObject var model: EditorModel
    @ObservedObject var document: HouseDocument
    @EnvironmentObject private var homeAssistant: HomeAssistantStore

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var designing = false
    @State private var editing: UUID?
    @State private var image: CGImage?
    /// While a control is being dragged: its id and how far it has moved, in fractions of the image.
    @State private var nudging: (id: UUID, delta: CGSize)?

    private var view: SavedView? {
        if case .view(let id) = model.selection { return document.project.views.first { $0.id == id } }
        return nil
    }

    var body: some View {
        VStack(spacing: 0) {
            if let view {
                banner
                GeometryReader { geo in
                    // Fit the picture into the available space, keeping its shape.
                    let aspect = CGFloat(view.imageWidth) / CGFloat(view.imageHeight)
                    let width = min(geo.size.width - 32, (geo.size.height - 32) * aspect)
                    let size = CGSize(width: max(50, width), height: max(50, width) / aspect)
                    ZStack(alignment: .topLeading) {
                        if let image {
                            Image(decorative: image, scale: 1).resizable().frame(width: size.width, height: size.height)
                        } else {
                            Rectangle().fill(.quaternary).frame(width: size.width, height: size.height)
                        }
                        // Zones sit under the controls, as they do on the real dashboard.
                        ForEach(document.project.zonePlacements(for: view), id: \.zoneID) { zone in
                            zoneGlow(zone, size: size)
                        }
                        ForEach(document.project.controlPlacements(for: view), id: \.deviceID) { control in
                            marker(control, in: view, size: size)
                        }
                    }
                    .frame(width: size.width, height: size.height)
                    .shadow(radius: 6)
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)
                }
                // Re-render whenever the house, the view's settings or the view itself changes.
                // (`task(id:)` restarts its work each time the id value changes.)
                .task(id: RenderKey(project: document.project, viewID: view.id)) { render(view) }
            } else {
                ContentUnavailableView {
                    Label("Choose a dashboard view", systemImage: "rectangle.on.rectangle")
                } description: {
                    Text("Pick a view under “Dashboard Views” in the sidebar, or add one. Each view becomes one picture on your Home Assistant dashboard.")
                } actions: {
                    Button("Add Whole-House View") { model.addView(scope: .wholeHouse, mode: .dollhouse3D) }
                }
            }
        }
        .background(Color(nsColor: .underPageBackgroundColor))
        .onAppear { if view == nil, let first = document.project.views.first { model.selection = .view(first.id) } }
    }

    private struct RenderKey: Equatable {
        var project: HouseProject
        var viewID: UUID
        init(project: HouseProject, viewID: UUID) {
            self.project = project
            self.viewID = viewID
            // Overlay changes do not need a new 3D background.
            for i in self.project.views.indices {
                self.project.views[i].illuminateRooms = nil
                self.project.views[i].controlStyles = nil
                self.project.views[i].controlOffsets = [:]
            }
        }
    }

    private func render(_ view: SavedView) {
        // The preview is rendered at up to 1100 px wide: fast, and plenty for the screen.
        let scale = min(1, 1100 / Double(view.imageWidth))
        image = try? ViewRenderer.image(project: document.project, textures: document.textures, view: view,
                                        width: Int(Double(view.imageWidth) * scale), height: Int(Double(view.imageHeight) * scale))
    }

    private var banner: some View {
        HStack {
            Toggle("Design", isOn: $designing).toggleStyle(.button)
                .help("Click a marker to customize it for this view")
            Toggle("Simulated states", isOn: $model.useSimulatedStates).toggleStyle(.switch).controlSize(.small)
            Text(designing ? "Click a marker to style it. Drag to reposition."
                 : model.useSimulatedStates
                 ? "Simulated · Click to test. Option-click for unavailable."
                 : homeAssistant.live ? "Live states · read only. Drag a control to nudge it."
                 : (homeAssistant.isConnected ? "Showing states last fetched from Home Assistant. Drag a control to nudge it."
                                              : "Not connected — states unknown. Drag a control to nudge it."))
                .font(.callout).foregroundStyle(.secondary)
            Spacer()
            Button {
                if let view { model.exportDashboard(views: [view]) }
            } label: { Label("Check View", systemImage: "checklist") }.help("Check links, assets and marker spacing")
            Button("Export…") { model.exportDashboard(views: nil) }.buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(model.useSimulatedStates ? Color.yellow.opacity(0.18) : Color.clear)
    }

    /// The state to draw for a control: pretend, or the last one fetched from Home Assistant.
    private func state(of control: ControlPlacement) -> SimulatedState? {
        if model.useSimulatedStates { return model.simulated[control.entityID] ?? .off }
        switch homeAssistant.status(of: control.entityID) {
        case .ok(let s):
            if s == "unknown" { return .unavailable }
            return control.kind.isActiveState(s) ? .on : .off
        case .unavailable: return .unavailable
        case .missing, .notChecked: return nil
        }
    }

    /// A zone in the preview: glowing in its colour while its entity is on, a faint dashed outline otherwise.
    /// With simulated states on, clicking it flips the pretend state of its entity.
    @ViewBuilder
    private func zoneGlow(_ zone: ZonePlacement, size: CGSize) -> some View {
        let isOn: Bool = {
            if model.useSimulatedStates { return model.simulated[zone.entityID] == .on }
            if case .ok(let state) = homeAssistant.status(of: zone.entityID) { return state == "on" }
            return false
        }()
        let shape = Path { path in
            path.addLines(zone.outline.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) })
            path.closeSubpath()
        }
        let color = Color(red: zone.color.r, green: zone.color.g, blue: zone.color.b)
        ZStack {
            shape.fill(color.opacity(isOn ? (zone.automatic == true ? 0.20 : 0.38) : 0.001))      // never fully clear, so the whole area stays clickable
            if zone.automatic != true {
                shape.stroke(color.opacity(isOn ? 0.85 : 0.6), style: StrokeStyle(lineWidth: isOn ? 2.5 : 1.2, dash: isOn ? [] : [5, 4]))
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: isOn)
        .allowsHitTesting(zone.automatic != true)
        .contentShape(shape)
        .help(zone.entityID.isEmpty ? "\(zone.name) has no entity yet and will be left out of the export" : "\(zone.name) — glows while \(zone.entityID) is on")
        .onTapGesture {
            guard model.useSimulatedStates, !zone.entityID.isEmpty else { return }
            model.simulated[zone.entityID] = model.simulated[zone.entityID] == .on ? .off : .on
        }
    }

    /// A pretend reading for the kinds the dashboard shows as text, or nil for kinds shown as an icon.
    private func sampleReading(_ kind: DeviceKind) -> String? {
        guard case .reading = kind.dashboardControl else { return nil }
        return kind == .humiditySensor ? "45 %" : "21°"
    }

    @ViewBuilder
    private func marker(_ control: ControlPlacement, in view: SavedView, size: CGSize) -> some View {
        let state = state(of: control)
        let design = control.design
        let live = homeAssistant.states[control.entityID]
        let status = model.useSimulatedStates ? (state?.rawValue ?? "?") : (live?.state ?? "?")
        let reading = control.showsReading ? (model.useSimulatedStates ? sampleReading(control.kind) : live?.reading ?? "—") : nil
        let background = design.background?.color ?? (state == .on ? Color(red: 1, green: 0.99, blue: 0.9) : Color.white.opacity(0.9))
        let isExportable = !control.entityID.isEmpty && (document.project.devices.first { $0.id == control.deviceID }?.hasValidEntityID ?? false)
        // On screen the icon is drawn at the size it will have on a ~1000-pixel-wide dashboard.
        let diameter = max(26, (view.iconSize + 18) * size.width / 1000)
        let delta = nudging?.id == control.deviceID ? nudging!.delta : .zero
        ZStack(alignment: .topTrailing) {
            Circle()
                .fill(background)
                .overlay(Circle().stroke(state == .on ? Color.yellow.opacity(0.7) : .clear, lineWidth: 3))
                .shadow(radius: 2)
            DeviceGlyph(kind: design.icon ?? control.kind, active: state == .on, size: diameter * 0.50)
                .font(.system(size: diameter * (reading == nil ? 0.5 : 0.3), weight: .medium))
                .offset(y: reading == nil ? 0 : -diameter * 0.17)
                .overlay {
                    // Use sample values only in simulation.
                    if let reading {
                        Text(reading).font(.system(size: diameter * 0.28, weight: .semibold))
                            .fixedSize().foregroundStyle(.black).padding(.horizontal, 3)
                            .background(background, in: Capsule()).offset(y: diameter * 0.2)
                    }
                }
                .foregroundStyle(state == .on ? Color.orange : (state == .unavailable || state == nil ? Color.gray.opacity(0.6) : Color(red: 0.27, green: 0.45, blue: 0.62)))
                .frame(width: diameter, height: diameter)
            if state == .unavailable || state == nil || !isExportable {
                Image(systemName: isExportable && state == .unavailable ? "exclamationmark.circle.fill" : "questionmark.circle.fill")
                    .foregroundStyle(isExportable ? Color.red : Color.orange)
                    .background(Circle().fill(.white))
                    .offset(x: 4, y: -4)
            }
        }
        .frame(width: diameter, height: diameter)
        .shadow(color: state == .on && control.kind.isLightMarker ? Color.yellow.opacity(0.7) : .clear, radius: diameter * 0.55)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: state)
        .contextMenu {
            if model.useSimulatedStates && isExportable {
                Button("Simulate Active") { model.simulated[control.entityID] = .on }
                Button("Simulate Inactive") { model.simulated[control.entityID] = .off }
                Button("Simulate Unavailable") { model.simulated[control.entityID] = .unavailable }
            }
        }
        .overlay(alignment: .bottom) {
            if design.showLabel || designing {
                Text(control.name + (design.showLabel && reading == nil ? " · " + status : ""))
                .font(.system(size: 10, weight: .semibold)).fixedSize()
                .padding(.horizontal, 5).padding(.vertical, 1)
                .background(Capsule().fill(.black.opacity(0.6))).foregroundStyle(.white)
                .offset(y: control.y > 0.88 ? -diameter-2 : 16)
            }
        }
        .overlay { if model.selection == .device(control.deviceID) { Circle().stroke(Color.mapperAccentLine, lineWidth: 3) } }
        .help(isExportable ? "\(control.name) — \(control.entityID)" : "\(control.name) has no usable entity ID and will be left out of the export")
        .popover(isPresented: Binding(get: { editing == control.deviceID }, set: { if !$0 { editing = nil } })) {
            ControlDesigner(model: model, viewID: view.id, control: control)
        }
        .position(x: control.x * size.width + delta.width * size.width, y: control.y * size.height + delta.height * size.height)
        .gesture(
            DragGesture(minimumDistance: 3)
                .onChanged { value in
                    nudging = (control.deviceID, CGSize(width: value.translation.width / size.width, height: value.translation.height / size.height))
                }
                .onEnded { value in
                    nudging = nil
                    let dx = value.translation.width / size.width, dy = value.translation.height / size.height
                    model.edit("Nudge Control") { p in
                        p.moveControl(control.deviceID, in: view.id, to: Point2(control.x + dx, control.y + dy))
                    }
                }
        )
        .onTapGesture {
            if designing { editing = control.deviceID; return }
            guard model.useSimulatedStates, isExportable else { return }
            if !NSEvent.modifierFlags.contains(.option) {
                let action = control.action(locksToggleOnTap: document.project.homeAssistant.locksToggleOnTap ?? false)
                if action == "none" { return }
                if action == "more-info" {
                    model.alert = AlertInfo(title: control.name, message: "Simulated · " + control.entityID + " · " + (reading ?? state?.rawValue ?? "unknown"))
                    return
                }
            }
            let current = model.simulated[control.entityID] ?? .off
            model.simulated[control.entityID] = NSEvent.modifierFlags.contains(.option) ? .unavailable : (current == .on ? .off : .on)
        }
    }
}

/// The inspector for a saved dashboard view: what it shows, camera angle, framing, picture size.
struct ViewInspector: View {
    @ObservedObject var model: EditorModel
    let view: SavedView

    private func edit(_ name: String, _ change: @escaping (inout SavedView) -> Void) {
        model.edit(name) { p in
            guard let i = p.views.firstIndex(where: { $0.id == view.id }) else { return }
            change(&p.views[i])
        }
    }

    /// A slider that updates the preview while dragging but records one Undo step for the whole drag.
    private func slider(_ label: String, _ value: Double, _ range: ClosedRange<Double>, _ name: String,
                        _ set: @escaping (inout SavedView, Double) -> Void) -> some View {
        LabeledContent(label) {
            Slider(value: Binding(get: { value }, set: { new in
                model.drag { p in
                    guard let i = p.views.firstIndex(where: { $0.id == view.id }) else { return }
                    set(&p.views[i], new)
                }
            }), in: range) { editing in
                if editing { model.beginDrag() } else { model.endDrag(name) }
            }
        }
    }

    private static let sizes: [(label: String, w: Int, h: Int)] = [
        ("Tablet landscape 16:10 — 1600 × 1000", 1600, 1000), ("Tablet 4:3 — 1600 × 1200", 1600, 1200),
        ("Room / phone — 1280 × 1100", 1280, 1100), ("Phone portrait 3:4 — 1200 × 1600", 1200, 1600),
        ("Square — 1400 × 1400", 1400, 1400), ("Small & fast — 1024 × 768", 1024, 768),
    ]

    var body: some View {
        let project = model.project
        Section("Dashboard view") {
            NameField(label: "Name", value: view.name) { name in edit("Rename View") { $0.name = name } }
            Picker("Shows", selection: Binding(get: { view.scope }, set: { new in edit("Change View Scope") { $0.scope = new; $0.controlOffsets = [:] } })) {
                let hasFloors = project.floors.count > 1
                ForEach(Array(project.floors.enumerated()), id: \.element.id) { index, floor in
                    Text(hasFloors ? floor.name : "Whole house").tag(project.scope(forFloor: index))
                    ForEach(floor.rooms.filter { !$0.isCloset }) { Text(hasFloors ? "    \($0.name)" : $0.name).tag(ViewScope.room($0.id)) }
                }
            }
            Picker("Style", selection: Binding(get: { view.mode }, set: { new in edit("Change View Style") { $0.mode = new; $0.controlOffsets = [:] } })) {
                ForEach(ViewMode.allCases, id: \.self) { Text($0.label).tag($0) }
            }
        }
        Section("Camera & framing") {
            if view.mode == .dollhouse3D {
                slider("Turn", view.yawDegrees, -180...180, "Turn Camera") { $0.yawDegrees = $1 }
                slider("Tilt", view.pitchDegrees, 15...89, "Tilt Camera") { $0.pitchDegrees = $1 }
            }
            slider("Zoom", view.zoom, 0.5...3, "Zoom View") { $0.zoom = $1 }
            slider("Slide ↔", view.panX, -0.5...0.5, "Slide View") { $0.panX = $1 }
            slider("Slide ↕", view.panY, -0.5...0.5, "Slide View") { $0.panY = $1 }
            Button("Reset Framing") { edit("Reset Framing") { $0.zoom = 1; $0.panX = 0; $0.panY = 0 } }
        }
        Section("Walls & ceilings") {
            if view.mode == .dollhouse3D {
                Toggle("Lower walls that block the camera", isOn: Binding(get: { view.hideWallsFacingCamera }, set: { new in edit("Change Wall Visibility") { $0.hideWallsFacingCamera = new } }))
                Toggle("Show ceilings", isOn: Binding(get: { view.showCeilings }, set: { new in edit("Change Ceilings") { $0.showCeilings = new } }))
                // Per-wall choice for this view only.
                let rooms = project.rooms(in: view.scope)
                DisclosureGroup("Hide individual walls (\(view.hiddenWallIDs.count))") {
                    ForEach(rooms) { room in
                        ForEach(Array(room.walls.enumerated()).filter { !$0.element.isOpenEdge }, id: \.element.id) { index, wall in
                            Toggle("\(room.name) — wall \(index + 1) (\(LengthFormatter.string(wall.length, units: project.units)))",
                                   isOn: Binding(get: { view.hiddenWallIDs.contains(wall.id) }, set: { hide in
                                edit("Change Wall Visibility") { if hide { $0.hiddenWallIDs.insert(wall.id) } else { $0.hiddenWallIDs.remove(wall.id) } }
                            }))
                        }
                    }
                }
            }
            Toggle("Light up rooms", isOn: Binding(get: { view.illuminateRooms == true }, set: { value in
                edit("Room Lighting") { $0.illuminateRooms = value ? true : nil }
            }))
            Text("Linked lamps and lights illuminate the room floor. Draw a zone to limit a light to a smaller area.")
                .font(.caption).foregroundStyle(.secondary)
            Toggle("Room names in the picture", isOn: Binding(get: { view.showRoomLabels }, set: { new in edit("Change Labels") { $0.showRoomLabels = new } }))
        }
        Section("Picture") {
            Picker("Size", selection: Binding(get: { "\(view.imageWidth)x\(view.imageHeight)" }, set: { new in
                if let s = Self.sizes.first(where: { "\($0.w)x\($0.h)" == new }) { edit("Change Picture Size") { $0.imageWidth = s.w; $0.imageHeight = s.h } }
            })) {
                ForEach(Self.sizes, id: \.label) { Text($0.label).tag("\($0.w)x\($0.h)") }
                if !Self.sizes.contains(where: { $0.w == view.imageWidth && $0.h == view.imageHeight }) {
                    Text("Custom — \(view.imageWidth) × \(view.imageHeight)").tag("\(view.imageWidth)x\(view.imageHeight)")
                }
            }
            NumberField(label: "Width", value: Double(view.imageWidth), suffix: "px") { v in edit("Change Picture Size") { $0.imageWidth = Int(min(4096, max(320, v))) } }
            NumberField(label: "Height", value: Double(view.imageHeight), suffix: "px") { v in edit("Change Picture Size") { $0.imageHeight = Int(min(4096, max(320, v))) } }
        }
        Section("Device controls") {
            slider("Icon size", view.iconSize, 20...44, "Change Icon Size") { $0.iconSize = $1.rounded() }
            LabeledContent("Controls in this view", value: "\(project.controlPlacements(for: view).count)")
            Button("Reset Nudged Positions (\(view.controlOffsets.count))") { edit("Reset Control Positions") { $0.controlOffsets = [:] } }
                .disabled(view.controlOffsets.isEmpty)
            Text("Positions are calculated from the camera. Drag a control in the preview to nudge it clear of others; nudges are kept when you re-export.")
                .font(.caption).foregroundStyle(.secondary)
        }
        Section {
            Button("Export This View…") { model.exportDashboard(views: [view]) }
            Button("Export All Views…") { model.exportDashboard(views: nil) }
            Button("Duplicate View") { model.duplicateSelection() }
            Button("Delete View", role: .destructive) { model.deleteSelection() }
        }
    }
}

private struct ControlDesigner: View {
    @ObservedObject var model: EditorModel
    let viewID: UUID
    let control: ControlPlacement
    @Environment(\.dismiss) private var dismiss

    private var style: DashboardStyle {
        model.project.views.first { $0.id == viewID }?.controlStyles?[control.deviceID] ?? DashboardStyle()
    }

    private func change(_ edit: (inout DashboardStyle) -> Void) {
        model.edit("Style Dashboard Control") { project in
            guard let i = project.views.firstIndex(where: { $0.id == viewID }) else { return }
            var next = project.views[i].controlStyles?[control.deviceID] ?? DashboardStyle()
            edit(&next)
            project.views[i].setStyle(next, for: control.deviceID)
        }
    }

    private func binding<T>(_ key: WritableKeyPath<DashboardStyle, T>) -> Binding<T> {
        Binding(get: { style[keyPath: key] }, set: { value in change { $0[keyPath: key] = value } })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(model.project.devices.first { $0.id == control.deviceID }?.name ?? control.name).font(.headline)
            Text(control.entityID.isEmpty ? "No entity linked" : control.entityID).font(.caption).foregroundStyle(.secondary)
            NameField(label: "Label", value: style.label, prompt: "Use device name") { value in
                change { $0.label = value; if !value.isEmpty { $0.showLabel = true } }
            }
            Toggle("Show label and state", isOn: binding(\.showLabel))
            Picker("Icon", selection: binding(\.icon)) {
                Text("Device default").tag(DeviceKind?.none)
                ForEach(DeviceKind.allCases, id: \.self) { kind in
                    Label(kind.label, systemImage: kind.sfSymbol).tag(Optional(kind))
                }
            }
            ColorRow(label: "Background", value: style.background ?? .white,
                     swatches: [0xffffff,0xffedbc,0xd9f6ee,0xdceaff,0xefe1ff,0xffded7].map { RGBA(hex: $0) }) { color in
                change { $0.background = color }
            }
            Picker("Tap", selection: binding(\.tap)) {
                ForEach(DashboardTap.allCases, id: \.self) { action in
                    if action != .toggle || control.kind.dashboardControl == .toggle {
                        Text(action.title).tag(action)
                    }
                }
            }
            Text("Applies to this view only. Holding opens device details.").font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Reset") { change { $0 = DashboardStyle() } }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding().frame(width: 310)
    }
}

private struct DeviceGlyph: View {
    let kind: DeviceKind
    let active: Bool
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        switch kind {
        case .fan:
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !active || reduceMotion)) { tick in
                let turn = tick.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6)
                Image(systemName: kind.sfSymbol).rotationEffect(.degrees(active && !reduceMotion ? turn * 225 : 0))
            }
        case .garageDoor, .blind:
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 2).stroke(lineWidth: 1.4)
                VStack(spacing: size * 0.08) {
                    ForEach(0..<5) { _ in Capsule().frame(height: size * 0.08) }
                }.padding(.horizontal, 2).padding(.top, size * 0.13)
                    .scaleEffect(x: 1, y: active ? 0.18 : 1, anchor: .top)
            }.frame(width: size, height: size)
        default: Image(systemName: kind.sfSymbol)
        }
    }
}

struct DashboardReviewSheet: View {
    @ObservedObject var model: EditorModel
    let views: [SavedView]
    @EnvironmentObject private var connection: HomeAssistantStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let states = connection.isConnected ? connection.states.mapValues(\.state) : nil
        let findings = model.project.dashboardChecks(views: views, textures: model.document.textures, states: states)
        VStack(alignment: .leading, spacing: 12) {
            Text("Dashboard Check").font(.title2.bold())
            Text(connection.live ? "Checking live states" : connection.isConnected ? "Using the last Home Assistant snapshot" :
                "Offline · Link formats, assets and layout checked. Device availability is unknown.")
                .font(.callout).foregroundStyle(.secondary)
            if findings.isEmpty {
                ContentUnavailableView("No issues found", systemImage: "checkmark.circle", description: Text("Checked \(views.count) dashboard view(s)."))
            } else {
                List {
                    ForEach(views) { view in
                        let rows = findings.filter { $0.viewID == view.id }
                        if !rows.isEmpty {
                            Section(view.name) {
                                ForEach(rows.indices, id: \.self) { i in
                                    let issue = rows[i]
                                    HStack {
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(issue.title).font(.headline)
                                            Text(issue.detail).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Button("Open View") { model.select(.view(view.id)); dismiss() }
                                    }.padding(.vertical, 4)
                                }
                            }
                        }
                    }
                }
            }
            HStack {
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(findings.isEmpty ? "Export…" : "Export Anyway…") {
                    model.reviewedExport = views
                    dismiss()
                }.buttonStyle(.borderedProminent).disabled(findings.contains { $0.kind == .view })
            }
        }.padding(20).frame(width: 590, height: 440)
    }
}
