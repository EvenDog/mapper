import MapperCore
import MapperRender
import SceneKit
import simd
import SwiftUI

struct ScanInspector: View {
    // Import once. The importer assigns fresh IDs to the rendered walls and rooms.
    @State private var project: HouseProject
    @EnvironmentObject private var store: ScanStore
    @State private var editing: ScanDevice?
    @State private var moving: ScanDevice?
    private let scanID: UUID?
    @State private var model = false
    @State private var fullScreen = false
    @State private var angle = ModelAngle.overview
    @State private var camera = CameraReader()
    @State private var favorites: [String: FavoriteAngle] = [:]
    @State private var confirmRemoval = false
    @State private var lighting = PreviewLight.daylight
    @State private var cameraRequest = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var structureOnly = false
    @State private var furniture = true
    @State private var dimensions = true
    @State private var showDevices = true
    @State private var selection: UUID?
    @State private var focus: UUID?
    @State private var reset = 0
    @AppStorage("metric") private var metric = defaultMetric

    @State private var highlights: Set<UUID>

    init(project: HouseProject, highlights: Set<UUID> = [], startIn3D: Bool = false, scanID: UUID? = nil) {
        self.scanID = scanID
        _model = State(initialValue: startIn3D)
        _highlights = State(initialValue: highlights)
        _project = State(initialValue: project)
        if let scanID, let data = UserDefaults.standard.data(forKey: ScanStore.angleKey(scanID)),
           let saved = try? JSONDecoder().decode([String: FavoriteAngle].self, from: data) {
            _favorites = State(initialValue: saved)
        }
    }

    // Imported room IDs change every time the viewer opens. The scan IDs are stable.
    private var angleScope: String {
        let room = focus.flatMap { project.room($0) } ?? (project.allRooms.count == 1 ? project.allRooms.first : nil)
        return room?.scanRoomID?.uuidString ?? "house"
    }

    private func saveAngle(_ value: FavoriteAngle?) {
        guard let scanID else { return }
        favorites[angleScope] = value
        if let data = try? JSONEncoder().encode(favorites) {
            UserDefaults.standard.set(data, forKey: ScanStore.angleKey(scanID))
        }
    }

    private var angleMenu: some View {
        let saved = favorites[angleScope]
        return Menu {
            if let saved {
                Button("Go to favorite", systemImage: "star.fill") { frame(.favorite(saved)) }
            }
            Button(saved == nil ? "Save current angle" : "Replace favorite angle", systemImage: "star") {
                if let current = camera.angle { saveAngle(current) }
            }
            if saved != nil {
                Button("Remove favorite", systemImage: "trash", role: .destructive) { confirmRemoval = true }
            }
        } label: {
            Label("Favorite angle", systemImage: saved == nil ? "star" : "star.fill")
        }
        .accessibilityLabel("Favorite angle")
        .confirmationDialog("Remove this favorite angle?", isPresented: $confirmRemoval, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { saveAngle(nil) }
        }
    }

    private var focusedProject: HouseProject {
        guard let focus else { return project }
        var copy = project
        copy.devices = project.devices(in: .room(focus))
        copy.floors[0].rooms = project.rooms(in: .room(focus))
        return copy
    }

    private func stepRoom(_ offset: Int) {
        let rooms = project.allRooms
        guard let index = rooms.firstIndex(where: { $0.id == focus }) else { return }
        focus = rooms[(index + offset + rooms.count) % rooms.count].id
    }

    private var roomBar: some View {
        HStack(spacing: 4) {
            if focus != nil {
                Button { stepRoom(-1) } label: {
                    Image(systemName: "chevron.backward").frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel("Previous room")
            }
            Menu {
                Button("Whole house", systemImage: "house") { focus = nil }
                ForEach(project.allRooms) { room in
                    Button(room.name, systemImage: focus == room.id ? "checkmark" : "square.dashed") {
                        focus = room.id
                    }
                }
            } label: {
                HStack {
                    if focus == nil { Image(systemName: "house") }
                    Text(focus.flatMap { project.room($0)?.name } ?? "Whole house").lineLimit(1)
                    Image(systemName: "chevron.down").font(.caption)
                }.frame(maxWidth: .infinity, minHeight: 44, alignment: focus == nil ? .leading : .center)
                    .contentShape(Rectangle())
            }.accessibilityIdentifier("FocusPicker")
                .accessibilityLabel(focus.flatMap { project.room($0)?.name } ?? "Whole house")
            if focus != nil {
                Button { stepRoom(1) } label: {
                    Image(systemName: "chevron.forward").frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel("Next room")
                Button("Show all") { focus = nil }.buttonStyle(.bordered).fixedSize()
            } else if model {
                Text("Tap a room to focus").font(.caption).foregroundStyle(.secondary)
            }
        }.font(.subheadline.weight(.medium)).frame(minHeight: 44).padding(.horizontal)
    }

    @Environment(\.dismiss) private var dismiss

    private var viewerControls: some View {
        VStack(spacing: 8) {
            if model {
                HStack {
                    Button("Overhead", systemImage: "square.grid.2x2") { frame(.overhead) }
                    Button("Opposite", systemImage: "arrow.triangle.2.circlepath") { frame(.opposite) }
                    Menu {
                        Picker("Lighting", selection: $lighting) {
                            ForEach(PreviewLight.allCases, id: \.self) { light in
                                Label(light.rawValue, systemImage: light.icon).tag(light)
                            }
                        }.pickerStyle(.inline)
                    } label: { Label(lighting.rawValue, systemImage: lighting.icon) }
                        .accessibilityLabel("Preview lighting")
                }.font(.subheadline).buttonStyle(.bordered).controlSize(.small).iconsOnly(when: textSize.isAccessibilitySize)
            }
            if !model { Text(details).font(.headline).monospacedDigit() }
            Text(model ? "Drag to orbit · Pinch to zoom · Two fingers to pan" : "Tap a wall or room to measure · Drag to pan · Pinch to zoom")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            HStack {
                Button("Reset view", systemImage: "arrow.counterclockwise") {
                    if model { frame(.overview) }
                    else { reset += 1; selection = nil }
                }
                Spacer()
                if model {
                    Button("Full screen", systemImage: "arrow.up.left.and.arrow.down.right") {
                        fullScreen = true
                    }.labelStyle(.iconOnly)
                    Spacer()
                }
                Menu {
                    Toggle("Structure Only", isOn: $structureOnly)
                    Toggle("Furniture", isOn: $furniture).disabled(structureOnly)
                    if !model { Toggle("Wall lengths", isOn: $dimensions) }
                    Picker("Units", selection: $metric) {
                        Text("Feet and inches").tag(false)
                        Text("Metres").tag(true)
                    }
                } label: { Label("Display", systemImage: "slider.horizontal.3") }
            }.buttonStyle(.bordered).iconsOnly(when: textSize.isAccessibilitySize)
        }.padding()
    }

    private var displayed: HouseProject {
        if structureOnly { return focusedProject.structurePlan }
        var copy = focusedProject
        if !furniture {
            for i in copy.floors[0].rooms.indices { copy.floors[0].rooms[i].furniture = [] }
        }
        return copy
    }

    var body: some View {
        VStack(spacing: 0) {
            if !fullScreen {
                Picker("Preview", selection: $model) {
                    Text("2D Plan").tag(false)
                    Text("3D Model").tag(true)
                }.pickerStyle(.segmented).padding()
                if project.allRooms.count > 1 { roomBar }
            }
            GeometryReader { geo in
                if model {
                    ModelPreview(project: focusedProject, size: geo.size, angle: angle, cameraRequest: cameraRequest,
                                 cameraReader: camera, lighting: lighting, furniture: furniture, structureOnly: structureOnly, reduceMotion: reduceMotion,
                                 showDevices: showDevices && !structureOnly && !fullScreen, selectedDevice: selectedDevice?.id,
                                 onDevice: { selection = $0 },
                                 onRoom: !fullScreen && project.allRooms.count > 1 && focus == nil ? focusRoom : nil)
                        .accessibilityLabel(structureOnly ? "Structure model" : "House model")
                } else {
                    InteractivePlan(project: displayed, dimensions: dimensions, structureOnly: structureOnly, highlights: highlights, showDevices: showDevices && !structureOnly, selection: $selection)
                        .accessibilityElement()
                        .accessibilityLabel(structureOnly ? "Structure plan" : "Floor plan")
                        .accessibilityIdentifier("InspectorPlan")
                }
            }.id(model ? 0 : reset).id(focus)
                .transition(.opacity)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: focus)
                .clipped()
                .ignoresSafeArea(.container, edges: fullScreen ? .all : [])
                .overlay(alignment: .topTrailing) {
                    if fullScreen {
                        Button { fullScreen = false } label: {
                            Image(systemName: "arrow.down.right.and.arrow.up.left")
                                .font(.headline).frame(width: 46, height: 46)
                                .background(.regularMaterial, in: Circle())
                        }
                        .foregroundStyle(.primary)
                        .accessibilityLabel("Exit full screen")
                        .padding()
                    }
                }
                .overlay(alignment: .bottom) {
                    if !fullScreen, let device = selectedDevice { deviceCard(device).padding(10) }
                }
                .onChange(of: focus) { selection = nil }
            if !fullScreen { viewerControls }
        }
        .toolbar(fullScreen ? .hidden : .visible, for: .navigationBar)
        .statusBarHidden(fullScreen)
        .persistentSystemOverlays(fullScreen ? .hidden : .automatic)
        .accessibilityAction(.escape) {
            if fullScreen { fullScreen = false }
            else { dismiss() }
        }
        .navigationTitle(project.name).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if model, scanID != nil {
                ToolbarItem(placement: .topBarTrailing) { angleMenu }
            }
            if !structureOnly && !focusedProject.devices.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Toggle("Show markers", isOn: $showDevices)
                        ForEach(focusedProject.allRooms) { room in
                            let devices = focusedProject.devices.filter { project.deviceRoomID($0) == room.id }
                            if !devices.isEmpty {
                                Section(room.name) {
                                    ForEach(devices) { device in
                                        Button(device.name, systemImage: device.kind.sfSymbol) {
                                            showDevices = true
                                            selection = device.id
                                            if model { frame(.overview) } else { reset += 1 }
                                        }
                                    }
                                }
                            }
                        }
                    } label: { Label("Find device", systemImage: "lightbulb") }
                        .accessibilityLabel("Find device")
                }
            }
        }
        .onChange(of: structureOnly) { selection = nil }
        .onChange(of: showDevices) {
            if !showDevices && selectedDevice != nil { selection = nil }
        }
        .sensoryFeedback(.selection, trigger: selectedDevice?.id)
        .sheet(item: $moving) { device in
            if let scanID, let scan = store.scan(scanID),
               let room = scan.rooms.first(where: { room in room.devices?.contains { $0.id == device.id } == true }) {
                DeviceMoveSheet(room: room, device: device) { saved in
                    save(saved, original: device, roomID: room.id, scanID: scanID)
                }
            } else {
                ContentUnavailableView("Device unavailable", systemImage: "questionmark.folder")
            }
        }
        .sheet(item: $editing) { device in
            if let scanID, let scan = store.scan(scanID),
               let room = scan.rooms.first(where: { room in room.devices?.contains { $0.id == device.id } == true }) {
                let used = Set(scan.rooms.flatMap { $0.devices ?? [] }
                    .filter { $0.id != device.id }.map(\.entityID)).subtracting([""])
                DeviceEditor(device: device, isNew: false, roomName: room.name, entitiesAlreadyUsed: used) { saved in
                    save(saved, original: device, roomID: room.id, scanID: scanID)
                }
            } else {
                ContentUnavailableView("Device unavailable", systemImage: "questionmark.folder")
            }
        }
    }

    // Reimport just the edited marker. A fresh house import would invalidate the focused room IDs.
    private func save(_ saved: ScanDevice, original: ScanDevice, roomID: UUID, scanID: UUID) -> Bool {
        guard let scan = store.scan(scanID),
              let r = scan.rooms.firstIndex(where: { $0.id == roomID }),
              let d = scan.rooms[r].devices?.firstIndex(of: original),
              let room = project.allRooms.first(where: { $0.scanRoomID == roomID }),
              let index = project.devices.firstIndex(where: { $0.id == saved.id }) else {
            store.lastError = "This device changed. Reopen the room and try again."
            return false
        }
        var updated = scan.rooms[r]
        updated.devices?[d] = saved
        guard let marker = ScanImporter.devices(from: updated, placedIn: room, preservingIDs: true)
            .first(where: { $0.id == saved.id }) else {
            store.lastError = "Unable to place the edited device."
            return false
        }
        guard store.update(scanID, { $0.rooms[r] = updated }) else { return false }
        project.devices[index] = marker
        return true
    }

    private var selectedDevice: Device? {
        guard let selection else { return nil }
        return project.devices.first { $0.id == selection }
    }

    private func deviceCard(_ device: Device) -> some View {
        let room = project.deviceRoomID(device).flatMap { project.room($0)?.name } ?? project.name
        let height = LengthFormatter.string(device.height, units: metric ? .metric : .imperial)
        return HStack(spacing: 3) {
            DeviceBadge(kind: device.kind).padding(.trailing, 6)
            VStack(alignment: .leading, spacing: 3) {
                Text(device.name).font(.subheadline.bold())
                Text("\(room) · \(height) above floor").font(.caption).foregroundStyle(.secondary)
                Label(device.entityID.isEmpty ? "Unlinked" : device.entityID,
                      systemImage: device.entityID.isEmpty ? "link.badge.plus" : device.hasValidEntityID ? "link" : "exclamationmark.triangle")
                    .font(.caption).textSelection(.enabled)
                if !device.entityID.isEmpty && !device.hasValidEntityID {
                    Text("Check entity ID or device type").font(.caption.bold())
                }
            }
            Spacer()
            if let scanID, let scan = store.scan(scanID),
               let source = scan.rooms.lazy.compactMap({ $0.devices?.first { $0.id == device.id } }).first {
                Button("Move device", systemImage: "arrow.up.and.down.and.arrow.left.and.right") { moving = source }
                    .labelStyle(.iconOnly).frame(width: 44, height: 44)
                Button("Edit device", systemImage: "pencil") { editing = source }
                    .labelStyle(.iconOnly).frame(width: 44, height: 44)
            }
            Button("Dismiss device", systemImage: "xmark.circle.fill") { selection = nil }
                .labelStyle(.iconOnly).font(.title2).foregroundStyle(.secondary).frame(width: 44, height: 44)
        }
        .padding(.leading, 12).padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
    }

    private func focusRoom(_ scanID: UUID) {
        focus = project.allRooms.first { $0.scanRoomID == scanID }?.id
    }

    private func frame(_ newAngle: ModelAngle) {
        angle = newAngle
        cameraRequest += 1
    }

    private var details: String {
        let units: MapperCore.UnitSystem = metric ? .metric : .imperial
        let rooms = focusedProject.allRooms
        for room in rooms {
            if room.id == selection { return "\(room.name) · \(LengthFormatter.area(room.area, units: units))" }
            if let wall = room.walls.first(where: { $0.id == selection }) {
                return "\(room.name) · \(LengthFormatter.string(wall.length, units: units)) long × \(LengthFormatter.string(wall.height, units: units)) high"
            }
        }
        return LengthFormatter.area(rooms.reduce(0) { $0 + $1.area }, units: units) + " total"
    }
}

private struct InteractivePlan: View {
    let project: HouseProject
    let dimensions: Bool
    let structureOnly: Bool
    let highlights: Set<UUID>
    let showDevices: Bool
    @Binding var selection: UUID?
    @State private var zoom = 1.0
    @State private var pan = CGSize.zero
    @GestureState private var pinch = 1.0
    @GestureState private var drag = CGSize.zero

    var body: some View {
        GeometryReader { geo in
            if let fit = PlanPreview.fit(project, in: geo.size) {
                let transform = viewport(fit, size: geo.size)
                PlanPreview(project: project, showWallLengths: dimensions,
                            highlights: selection.map { [$0] } ?? highlights, viewport: transform, showDevices: showDevices, plainFloors: structureOnly)
                    .contentShape(Rectangle())
                    .gesture(DragGesture().updating($drag) { value, state, _ in state = value.translation }
                        .onEnded { pan.width += $0.translation.width; pan.height += $0.translation.height })
                    .simultaneousGesture(MagnifyGesture().updating($pinch) { value, state, _ in state = value.magnification }
                        .onEnded { zoom = bounded(zoom * $0.magnification) })
                    .onTapGesture { point in selection = hit(transform.toWorld(point), tolerance: 16 / transform.scale) }
            } else {
                ContentUnavailableView("No measurable walls", systemImage: "ruler")
            }
        }
    }

    private func bounded(_ value: Double) -> Double { min(12, max(0.5, value)) }

    private func viewport(_ fit: PlanTransform, size: CGSize) -> PlanTransform {
        let factor = bounded(zoom * pinch)
        let x = (fit.offset.x - size.width / 2) * factor + size.width / 2 + pan.width + drag.width
        let y = (fit.offset.y - size.height / 2) * factor + size.height / 2 + pan.height + drag.height
        return PlanTransform(scale: fit.scale * factor, offset: CGPoint(x: x, y: y))
    }

    private func hit(_ p: Point2, tolerance: Double) -> UUID? {
        if showDevices {
            let candidates = project.devices.compactMap { device -> (UUID, Double)? in
                guard let world = project.worldPosition(of: device) else { return nil }
                return (device.id, Point2(world.x, world.z).distance(to: p))
            }
            if let closest = candidates.min(by: { $0.1 < $1.1 }), closest.1 <= tolerance * 1.4 { return closest.0 }
        }
        var nearest = tolerance
        var wallID: UUID?
        for room in project.allRooms {
            for wall in room.walls {
                let d = distance(from: p, toSegment: room.toWorld(wall.start), room.toWorld(wall.end))
                if d <= nearest { nearest = d; wallID = wall.id }
            }
        }
        return wallID ?? project.allRooms.last { polygonContains($0.floorPolygon.map($0.toWorld), p) }?.id
    }
}

private extension View {
    /// Drops button titles, keeping the icons, when `largeText` is true. A row of titled buttons
    /// no longer fits on a phone at the accessibility text sizes. VoiceOver still reads the titles.
    @ViewBuilder func iconsOnly(when largeText: Bool) -> some View {
        if largeText { labelStyle(.iconOnly) } else { self }
    }
}

struct FavoriteAngle: Codable {
    let yaw, pitch: Double
}

@MainActor
final class CameraReader {
    weak var view: SCNView?

    var angle: FavoriteAngle? {
        guard let axes = view?.pointOfView?.presentation.simdWorldTransform else { return nil }
        let back = axes.columns.2
        let yaw = atan2(-axes.columns.0.z, axes.columns.0.x)
        let pitch = atan2(back.y, hypot(back.x, back.z))
        return FavoriteAngle(yaw: Double(yaw) * 180 / .pi, pitch: Double(pitch) * 180 / .pi)
    }
}

enum ModelAngle { case overview, overhead, opposite, favorite(FavoriteAngle) }

enum PreviewLight: String, CaseIterable {
    case daylight = "Daylight", warm = "Warm", dusk = "Dusk"

    var icon: String {
        switch self {
        case .daylight: "sun.max"
        case .warm: "sunset"
        case .dusk: "moon.stars"
        }
    }

    func apply(to scene: SCNScene) {
        for node in scene.rootNode.childNodes {
            guard let light = node.light else { continue }
            let ambient = light.type == .ambient
            switch self {
            case .daylight:
                light.color = UIColor.white
                light.intensity = 620
            case .warm:
                light.color = ambient ? UIColor.white : UIColor(red: 1, green: 0.78, blue: 0.52, alpha: 1)
                light.intensity = ambient ? 490 : 820
            case .dusk:
                light.color = ambient ? UIColor(red: 0.63, green: 0.74, blue: 1, alpha: 1)
                                      : UIColor(red: 1, green: 0.72, blue: 0.52, alpha: 1)
                light.intensity = ambient ? 480 : 440
            }
            if !ambient {
                node.eulerAngles = self == .daylight ? SCNVector3(-1.05, 0.6, 0) : SCNVector3(-0.57, -0.85, 0)
            }
        }
        scene.background.contents = self == .dusk ? UIColor(red: 0.09, green: 0.12, blue: 0.2, alpha: 1)
                                                   : UIColor.secondarySystemBackground
    }
}

// Blend framing in camera coordinates so a half-turn keeps its distance from the
// house. Separate yaw from tilt to keep the horizon level even near overhead.
private struct CameraOrbit {
    let center: SIMD3<Float>
    let startYaw, turn: Float
    let startTilt, endTilt: simd_quatf
    let startOffset, endOffset: SIMD3<Float>

    private static func yaw(_ angle: Float) -> simd_quatf {
        simd_quatf(angle: angle, axis: [0, 1, 0])
    }

    init(from: simd_float4x4, to: simd_float4x4, center: SIMD3<Float>) {
        self.center = center
        // The right axis stays horizontal when the camera points straight down.
        startYaw = atan2(-from.columns.0.z, from.columns.0.x)
        let endYaw = atan2(-to.columns.0.z, to.columns.0.x)
        let delta = endYaw - startYaw
        turn = atan2(sin(delta), cos(delta))
        let start = simd_quatf(from), end = simd_quatf(to)
        startTilt = Self.yaw(-startYaw) * start
        endTilt = Self.yaw(-endYaw) * end
        startOffset = start.inverse.act(SIMD3(from.columns.3.x, from.columns.3.y, from.columns.3.z) - center)
        endOffset = end.inverse.act(SIMD3(to.columns.3.x, to.columns.3.y, to.columns.3.z) - center)
    }

    func transform(at t: Float) -> simd_float4x4 {
        let rotation = Self.yaw(startYaw + turn * t) * simd_slerp(startTilt, endTilt, t)
        let offset = startOffset + (endOffset - startOffset) * t
        var result = simd_float4x4(rotation)
        result.columns.3 = SIMD4(center + rotation.act(offset), 1)
        return result
    }
}

struct ModelPreview: UIViewRepresentable {
    let project: HouseProject
    let size: CGSize

    var angle = ModelAngle.overview
    var cameraRequest = 0
    var cameraReader: CameraReader?
    var lighting = PreviewLight.daylight
    var furniture = true
    var structureOnly = false
    var reduceMotion = false
    var transparent = false
    var showDevices = false
    var selectedDevice: UUID?
    var onDevice: ((UUID) -> Void)?
    var onRoom: ((UUID) -> Void)?

    private var preset: SavedView {
        var view = SavedView(name: "Overview", scope: .wholeHouse, mode: .dollhouse3D)
        switch angle {
        case .overview: break
        case .opposite: view.yawDegrees += 180
        case .overhead: view.pitchDegrees = 89; view.yawDegrees = 0
        case .favorite(let saved):
            view.yawDegrees = saved.yaw
            view.pitchDegrees = saved.pitch
        }
        return view
    }

    final class Coordinator: NSObject {
        var parent: ModelPreview
        var cutaway: OrbitCutaway?
        var markers: [UUID: SCNNode] = [:]
        var pins: [DeviceKind: SCNPlane] = [:]
        var selectedPins: [DeviceKind: SCNPlane] = [:]
        init(_ parent: ModelPreview) { self.parent = parent }

        @MainActor @objc func interruptOrbit(_ gesture: UIGestureRecognizer) {
            guard gesture.state == .began, let view = gesture.view as? SCNView else { return }
            view.pointOfView?.removeAction(forKey: "presetOrbit")
        }

        @MainActor @objc func tapped(_ recognizer: UITapGestureRecognizer) {
            guard let view = recognizer.view as? SCNView else { return }
            let point = recognizer.location(in: view)
            if parent.showDevices {
                let hits = markers.compactMap { id, marker -> (UUID, CGFloat)? in
                    let p = view.projectPoint(marker.worldPosition)
                    guard p.z >= 0, p.z <= 1 else { return nil }
                    return (id, hypot(CGFloat(p.x) - point.x, CGFloat(p.y) - point.y))
                }
                if let nearest = hits.min(by: { $0.1 < $1.1 }), nearest.1 <= 22 {
                    parent.onDevice?(nearest.0)
                    return
                }
            }
            var node = view.hitTest(point, options: [.ignoreHiddenNodes: true]).first?.node
            while let current = node {
                if let part = SceneBuilder.parse(nodeName: current.name), part.type == "room",
                   let id = parent.project.room(part.id)?.scanRoomID {
                    parent.onRoom?(id)
                    return
                }
                node = current.parent
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        cameraReader?.view = view
        var options = SceneOptions()
        options.includeWallBases = true
        options.showDeviceMarkers = onDevice != nil
        let scene = SceneBuilder.scene(project: project, textures: [:], options: options)
        let cutaway = OrbitCutaway(scene: scene, project: project)
        context.coordinator.cutaway = cutaway
        view.delegate = cutaway
        lighting.apply(to: scene)
        showFurniture(in: scene)
        if transparent {
            scene.background.contents = UIColor.clear
            view.backgroundColor = .clear
            view.isOpaque = false
        }
        if onDevice != nil {
            for node in scene.rootNode.childNodes {
                if let part = SceneBuilder.parse(nodeName: node.name), part.type == "device" {
                    context.coordinator.markers[part.id] = node
                }
            }
            updateMarkers(context.coordinator)
        }
        if onRoom != nil || onDevice != nil {
            view.addGestureRecognizer(UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:))))
        }
        view.scene = scene
        if let projection = project.projection(for: preset, width: max(1, size.width), height: max(1, size.height)) {
            let camera = SceneBuilder.cameraNode(for: projection)
            scene.rootNode.addChildNode(camera)
            view.pointOfView = camera
        }
        view.antialiasingMode = .multisampling4X
        view.allowsCameraControl = true
        for gesture in view.gestureRecognizers ?? [] where !(gesture is UITapGestureRecognizer) {
            gesture.addTarget(context.coordinator, action: #selector(Coordinator.interruptOrbit(_:)))
        }
        view.defaultCameraController.interactionMode = .orbitTurntable
        view.defaultCameraController.maximumVerticalAngle = 89
        view.defaultCameraController.minimumVerticalAngle = 5
        if let center = project.floors.first?.worldBounds?.center {
            view.defaultCameraController.target = SCNVector3(center.x, 0, center.y)
        }
        return view
    }

    // Draw the pins over furniture and walls so a plug behind a desk remains selectable.
    private func updateMarkers(_ coordinator: Coordinator) {
        for device in project.devices {
            guard let node = coordinator.markers[device.id] else { continue }
            if let position = project.worldPosition(of: device) {
                node.position = SCNVector3(position.x, position.y - (project.floors.first?.elevation ?? 0), position.z)
            }
            node.isHidden = !showDevices
            guard showDevices else { continue }
            let active = selectedDevice == device.id
            if let cached = active ? coordinator.selectedPins[device.kind] : coordinator.pins[device.kind] {
                node.geometry = cached
            } else {
                let plane = pin(for: device.kind, active: active)
                if active { coordinator.selectedPins[device.kind] = plane }
                else { coordinator.pins[device.kind] = plane }
                node.geometry = plane
            }
            if node.constraints?.isEmpty != false { node.constraints = [SCNBillboardConstraint()] }
            node.renderingOrder = active ? 102 : 101
        }
    }

    private func pin(for kind: DeviceKind, active: Bool) -> SCNPlane {
        let color = kind.group.color
        let fill = active ? UIColor.systemBlue : UIColor(red: color.r, green: color.g, blue: color.b, alpha: 1)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { context in
            UIColor.white.setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 0, y: 0, width: 64, height: 64))
            fill.setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 4, y: 4, width: 56, height: 56))
            if let icon = UIImage(systemName: kind.sfSymbol)?.withTintColor(active ? .white : .black, renderingMode: .alwaysOriginal) {
                let scale = 34 / max(icon.size.width, icon.size.height)
                let w = icon.size.width * scale, h = icon.size.height * scale
                icon.draw(in: CGRect(x: 32 - w / 2, y: 32 - h / 2, width: w, height: h))
            }
        }
        let diameter: CGFloat = active ? 0.54 : 0.38
        let plane = SCNPlane(width: diameter, height: diameter)
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = image
        material.readsFromDepthBuffer = false
        material.writesToDepthBuffer = false
        plane.materials = [material]
        return plane
    }

    private func showFurniture(in scene: SCNScene) {
        for room in scene.rootNode.childNodes {
            for node in room.childNodes where node.name?.hasPrefix("furniture:") == true {
                if structureOnly, let id = SceneBuilder.parse(nodeName: node.name)?.id {
                    node.isHidden = project.furniture(id)?.isBuildingElement != true
                } else { node.isHidden = !furniture }
            }
        }
    }

    /// How far back the camera must sit to fit the whole house in a viewport of this size when
    /// looking from this direction. Returns nil when the viewport is empty or there are no rooms.
    private func fitDistance(_ direction: FavoriteAngle, _ size: CGSize) -> CGFloat? {
        var view = SavedView(name: "Live", scope: .wholeHouse, mode: .dollhouse3D)
        view.yawDegrees = direction.yaw
        view.pitchDegrees = direction.pitch
        guard let fit = project.projection(for: view, width: size.width, height: size.height),
              let (bounds, wallHeight) = project.bounds(of: .wholeHouse) else { return nil }
        // The fit starts aimed at this point and only ever slides sideways or up from it, so
        // the point's depth straight ahead of the camera is exactly the camera's distance.
        let x = bounds.center.x - fit.cameraPosition.x
        let y = wallHeight * 0.4 - fit.cameraPosition.y
        let z = bounds.center.y - fit.cameraPosition.z
        return CGFloat(x * fit.forward.x + y * fit.forward.y + z * fit.forward.z)
    }

    func updateUIView(_ view: SCNView, context: Context) {
        let previous = context.coordinator.parent
        context.coordinator.parent = self
        guard let scene = view.scene else { return }
        if previous.selectedDevice != selectedDevice || previous.showDevices != showDevices || previous.project.devices != project.devices {
            updateMarkers(context.coordinator)
        }
        if previous.furniture != furniture || previous.structureOnly != structureOnly { showFurniture(in: scene) }
        if previous.lighting != lighting { lighting.apply(to: scene) }
        // Keep the live orbit, pan and zoom when the viewport changes shape (controls hiding for
        // full screen, iPad rotation or a window resize). Widen or narrow the lens by as much as
        // the fitted camera would have stepped back or forward, so the house fills the same share
        // of the new shape. One rule for every resize, so in-between sizes cancel out exactly.
        if cameraReader != nil, cameraRequest == previous.cameraRequest, size != previous.size,
           let direction = cameraReader?.angle, let lens = view.pointOfView?.camera,
           let before = fitDistance(direction, previous.size), let after = fitDistance(direction, size) {
            let halfAngle = lens.fieldOfView * .pi / 360
            lens.fieldOfView = atan(tan(halfAngle) * after / before) * 360 / .pi
            return
        }
        guard cameraRequest != previous.cameraRequest || size != previous.size,
              let projection = project.projection(for: preset, width: size.width, height: size.height) else { return }
        view.defaultCameraController.stopInertia()
        if let center = project.floors.first?.worldBounds?.center {
            view.defaultCameraController.target = SCNVector3(center.x, 0, center.y)
        }
        guard let camera = view.pointOfView else { return }
        camera.camera?.fieldOfView = CGFloat(projection.fovYDegrees)
        camera.removeAction(forKey: "presetOrbit")
        let destination = SceneBuilder.cameraNode(for: projection).simdTransform
        guard !reduceMotion, cameraRequest != previous.cameraRequest else {
            camera.simdTransform = destination
            return
        }
        let orbit = CameraOrbit(from: camera.simdTransform, to: destination,
                                center: SIMD3<Float>(view.defaultCameraController.target))
        let duration = 0.32 + 0.24 * Double(abs(orbit.turn) / .pi)
        let move = SCNAction.customAction(duration: duration) { node, elapsed in
            let t = min(Float(elapsed / duration), 1)
            node.simdTransform = orbit.transform(at: t * t * (3 - 2 * t))
        }
        camera.runAction(.sequence([move, .run { $0.simdTransform = destination }]), forKey: "presetOrbit")
    }
}

/// SceneKit renders on its own thread. Cache geometry once and only touch the paired wall
/// nodes during the render callback, including while the camera coasts after a gesture.
final class OrbitCutaway: NSObject, SCNSceneRendererDelegate {
    private var normals: [UUID: Point2] = [:]
    private var panels: [(id: UUID, base: Bool, node: SCNNode)] = []
    private let shared: [SharedWall]
    private var lastDirection: Point2?

    init(scene: SCNScene, project: HouseProject) {
        shared = project.floors.first?.sharedWalls() ?? []
        super.init()
        for room in project.allRooms {
            for wall in room.walls {
                normals[wall.id] = room.outwardNormal(of: wall).rotated(by: room.rotation)
            }
        }
        for room in scene.rootNode.childNodes {
            for node in room.childNodes {
                guard let part = SceneBuilder.parse(nodeName: node.name),
                      part.type == "base" || part.type == "wall" else { continue }
                panels.append((part.id, part.type == "base", node))
                if part.type == "base" { node.isHidden = true; node.opacity = 1 }
            }
        }
    }

    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        guard let axis = renderer.pointOfView?.presentation.simdWorldTransform.columns.2 else { return }
        let horizontal = Point2(Double(axis.x), Double(axis.z))
        let direction = horizontal.length < sin(10 * Double.pi / 180) ? Point2.zero : horizontal.normalized
        guard direction != lastDirection else { return }
        lastDirection = direction
        var low = Set(normals.compactMap { $0.value.dot(direction) > 0.2 ? $0.key : nil })
        for pair in shared where low.contains(pair.a.wallID) || low.contains(pair.b.wallID) {
            low.insert(pair.a.wallID)
            low.insert(pair.b.wallID)
        }
        for panel in panels {
            let hidden = panel.base != low.contains(panel.id)
            if panel.node.isHidden != hidden { panel.node.isHidden = hidden }
        }
    }
}
