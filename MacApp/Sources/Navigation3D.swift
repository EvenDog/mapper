// Navigation3D.swift — camera state, Mac input and floating controls for the editor.
import AppKit
import SwiftUI
import simd
import SceneKit
import MapperCore

enum ExplorationMode: String, Codable, CaseIterable {
    case orbit = "Dollhouse", iso = "Isometric", walk = "Walkthrough", stack = "Exploded Floors"
}

struct CameraPose: Codable, Equatable {
    var mode = ExplorationMode.orbit
    var center = SIMD3<Double>(0, 1, 0)
    var yaw = 35.0
    var pitch = 50.0
    var distance = 20.0
    var focus: UUID?
    var radians: Double { yaw * .pi / 180 }
    var right: SIMD3<Double> { .init(cos(radians), 0, -sin(radians)) }
    var back: SIMD3<Double> { .init(sin(radians), 0, cos(radians)) }
    var eye: SIMD3<Double> {
        let angle = pitch * .pi / 180
        return center + (back * cos(angle) + SIMD3(0, sin(angle), 0)) * distance
    }
    var planPoint: Point2 { .init(center.x, center.z) }

    mutating func zoom(_ factor: Double, toward anchor: SIMD3<Double>?) {
        if mode == .walk {
            center -= back * log(factor) * 2
            return
        }
        let next = min(800, max(0.5, distance / factor))
        if let anchor { center += (anchor - center) * (1 - next / distance) }
        distance = next
    }

    mutating func walk(keys: Set<String>, seconds: Double) {
        let forward = (keys.contains("w") ? 1.0 : 0) - (keys.contains("s") ? 1.0 : 0)
        let side = (keys.contains("d") ? 1.0 : 0) - (keys.contains("a") ? 1.0 : 0)
        center += (right * side - back * forward) * (seconds * 2.2 / max(1, hypot(side, forward)))
    }
}

@MainActor
final class Navigation3D: ObservableObject {
    typealias Driver = Scene3DView.Coordinator
    weak var driver: Driver?
    @Published private(set) var pose = CameraPose()
    @Published private(set) var past: [CameraPose] = []
    @Published private(set) var future: [CameraPose] = []
    @Published private(set) var favorites: [String: CameraPose] = [:]
    @Published private(set) var measuring = false
    @Published private(set) var points: [SIMD3<Double>] = []
    var distance3D: Double? { points.count == 2 ? simd_distance(points[0], points[1]) : nil }

    func setMeasuring(_ active: Bool) {
        measuring = active
        points = []
        if active { driver?.model.moveIn3D = false }
        driver?.drawTape()
    }

    func measure(_ point: SIMD3<Double>) {
        if points.count == 2 { points = [] }
        points.append(point)
        driver?.drawTape()
    }

    @Published var lighting = StudioSettings() { didSet { driver?.updateLighting() } }
    @Published var mapVisible = true
    @Published var wallStyle = WallStyle.smart { didSet { driver?.updateVisibility() } }
    @Published var cutHeight = 1.1 { didSet { driver?.updateVisibility() } }
    enum WallStyle: String, CaseIterable { case smart = "Smart", glass = "Glass", low = "Cut height", full = "Full" }
    private var key = ""
    private var lastZoom = -1.0

    func configure(project: HouseProject, scope: ViewScope) {
        let next = "CameraFavorites.\(project.id).\(scope)"
        guard next != key else { return }
        key = next
        past = []; future = []
        favorites = UserDefaults.standard.data(forKey: key).flatMap {
            try? JSONDecoder().decode([String: CameraPose].self, from: $0)
        } ?? [:]
    }

    func favorite(_ name: String, save: Bool) {
        favorites[name] = save ? pose : nil
        UserDefaults.standard.set(try? JSONEncoder().encode(favorites), forKey: key)
    }

    func remember() {
        if past.last != pose { past = Array((past + [pose]).suffix(60)) }
        future = []
    }

    func go(_ next: CameraPose, record: Bool = true, animate: Bool = true) {
        if measuring && next.mode == .stack { setMeasuring(false) }
        if record && pose != next { remember() }
        let previous = pose
        pose = next
        driver?.apply(previous: previous, animate: animate)
    }

    func history(back: Bool) {
        if back, let next = past.popLast() {
            future.append(pose); go(next, record: false)
        } else if !back, let next = future.popLast() {
            past.append(pose); go(next, record: false)
        }
    }

    func zoom(_ factor: Double, toward point: CGPoint? = nil) {
        let now = ProcessInfo.processInfo.systemUptime
        var next = pose
        next.zoom(factor, toward: point.flatMap { driver?.anchor(at: $0) })
        go(next, record: now - lastZoom > 0.35, animate: point == nil)
        lastZoom = now
    }

    func jump(_ point: Point2) {
        var next = pose
        next.center.x = point.x; next.center.z = point.y
        next.focus = nil
        go(next)
    }

    func snap(_ yaw: Double, _ pitch: Double) {
        var next = pose
        if next.mode == .walk && pitch != 90 {
            next.yaw = yaw; next.pitch = pitch
            go(next)
            return
        }
        if next.mode == .walk { next = driver?.framed(.orbit) ?? CameraPose() }
        next.yaw = yaw; next.pitch = pitch
        go(next)
    }
}

/// Give the canvas keyboard focus only when the user navigates it.
final class ExplorationView: SCNView {
    weak var driver: Scene3DView.Coordinator?
    private var keys = Set<String>()
    private var clock: Timer?
    private var previousTime = 0.0
    private var dragged = false
    private var panning = false
    override var acceptsFirstResponder: Bool { true }
    private var previousSize: CGSize?
    override func setFrameSize(_ newSize: NSSize) {
        let oldSize = bounds.size
        super.setFrameSize(newSize)
        guard oldSize != newSize, previousSize == nil, driver != nil else { return }
        previousSize = oldSize
        DispatchQueue.main.async { [weak self] in
            guard let self, let old = previousSize else { return }
            previousSize = nil
            driver?.resize(from: old)
        }
    }

    private func proposal(_ sender: NSDraggingInfo) -> FurniturePlacement? {
        guard let kind = FurnitureDrag.kind(sender) else { driver?.clearPlacement(); return nil }
        return driver?.preview(kind: kind, at: convert(sender.draggingLocation, from: nil),
                               bypass: NSEvent.modifierFlags.contains(.option))
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { proposal(sender) == nil ? [] : .copy }
    override func draggingExited(_ sender: NSDraggingInfo?) { driver?.clearPlacement() }
    override func draggingEnded(_ sender: NSDraggingInfo) { driver?.clearPlacement() }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { driver?.clearPlacement() }
        guard let candidate = proposal(sender) else { return false }
        return driver?.model.place(candidate) ?? false
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        dragged = false
        if event.clickCount == 2 { driver?.focus(at: convert(event.locationInWindow, from: nil)) }
    }
    override func mouseDragged(with event: NSEvent) {
        guard let driver, !driver.model.moveIn3D else { return }
        let nav = driver.navigation
        if !dragged { nav.remember(); dragged = true }
        var next = nav.pose
        if event.modifierFlags.contains(.option), next.mode != .walk {
            let scale = next.distance * 0.5 / max(1, bounds.height)
            next.center -= (next.right * event.deltaX + next.back * event.deltaY) * scale
        } else {
            next.yaw -= event.deltaX * 0.35
            let walking = next.mode == .walk
            next.pitch = min(walking ? 85 : 90, max(walking ? -85 : 2, next.pitch + event.deltaY * (walking ? 0.35 : -0.35)))
        }
        nav.go(next, record: false, animate: false)
    }
    override func scrollWheel(with event: NSEvent) {
        if let nav = driver?.navigation, event.hasPreciseScrollingDeltas, nav.pose.mode != .walk {
            if event.phase.contains(.began) {
                panning = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) || event.modifierFlags.contains(.option)
                if panning { nav.remember() }
            }
            if panning {
                var next = nav.pose
                let scale = next.distance * 0.5 / max(1, bounds.height)
                next.center -= (next.right * event.scrollingDeltaX + next.back * event.scrollingDeltaY) * scale
                nav.go(next, record: false, animate: false)
                return
            }
        }
        let velocity = event.hasPreciseScrollingDeltas ? 0.008 : 0.12
        driver?.navigation.zoom(exp(min(1, max(-1, event.scrollingDeltaY * velocity))),
                                toward: convert(event.locationInWindow, from: nil))
    }
    override func magnify(with event: NSEvent) {
        driver?.navigation.zoom(max(0.1, 1 + event.magnification), toward: convert(event.locationInWindow, from: nil))
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, driver?.navigation.measuring == true {
            driver?.navigation.setMeasuring(false)
            return
        }
        guard let driver, driver.navigation.pose.mode == .walk,
              !event.modifierFlags.contains(.command) else { super.keyDown(with: event); return }
        if event.keyCode == 53 { driver.choose(.orbit); return }
        guard let key = event.charactersIgnoringModifiers?.lowercased(), ["w","a","s","d"].contains(key)
        else { super.keyDown(with: event); return }
        keys.insert(key)
        guard clock == nil else { return }
        driver.navigation.remember()
        previousTime = ProcessInfo.processInfo.systemUptime
        clock = Timer.scheduledTimer(withTimeInterval: 1/60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.step() }
        }
    }
    private func step() {
        guard window?.isKeyWindow == true, let nav = driver?.navigation, nav.pose.mode == .walk else { stop(); return }
        let now = ProcessInfo.processInfo.systemUptime
        var next = nav.pose
        next.walk(keys: keys, seconds: min(0.05, now - previousTime))
        previousTime = now
        nav.go(next, record: false, animate: false)
    }
    override func keyUp(with event: NSEvent) {
        keys.remove(event.charactersIgnoringModifiers?.lowercased() ?? "")
        if keys.isEmpty { stop() }
    }
    override func resignFirstResponder() -> Bool { stop(); return super.resignFirstResponder() }
    func stop() { clock?.invalidate(); clock = nil; keys = [] }
}

struct ExplorationControls: View {
    @ObservedObject var model: EditorModel
    @ObservedObject var navigation: Navigation3D
    @State private var saving = false
    @State private var name = ""
    @State private var showingWalls = false
    @State private var showingLight = false

    var body: some View {
        GeometryReader { geometry in
            controls(compact: geometry.size.width < 420)
        }
    }

    private func controls(compact: Bool) -> some View {
        VStack {
            HStack(alignment: .top) {
                HStack(spacing: 9) {
                    Button { navigation.history(back: true) } label: { Image(systemName: "chevron.left") }
                        .disabled(navigation.past.isEmpty).help("Previous camera")
                    Button { navigation.history(back: false) } label: { Image(systemName: "chevron.right") }
                        .disabled(navigation.future.isEmpty).help("Next camera")
                    Menu {
                        ForEach(ExplorationMode.allCases, id: \.self) { mode in
                            Button(mode.rawValue) { navigation.driver?.choose(mode) }
                                .disabled(mode == .stack && model.project.floors.count < 2)
                        }
                        Divider()
                        Menu("Focus Room") {
                            ForEach(model.project.rooms(in: model.scope)) { room in
                                Button(room.name) { navigation.driver?.focusRoom(room.id) }
                            }
                        }
                        Button(navigation.measuring ? "End Measurement" : "Measure in 3D") {
                            navigation.setMeasuring(!navigation.measuring)
                        }.disabled(navigation.pose.mode == .stack)
                        Button("Fit Floor") { navigation.driver?.choose(.orbit) }
                        if compact {
                            Button("Top View") { navigation.snap(0,90) }
                            Button("Front View") { navigation.snap(0,5) }
                            Button("Right View") { navigation.snap(90,5) }
                            Button("Zoom In") { navigation.zoom(1.25) }
                            Button("Zoom Out") { navigation.zoom(0.8) }
                            Toggle("Move Objects", isOn: $model.moveIn3D)
                                .disabled(navigation.pose.mode == .walk || navigation.pose.mode == .stack)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            if compact { Image(systemName: "cube") } else { Text(navigation.pose.mode.rawValue) }
                            Image(systemName: "chevron.down").font(.caption2)
                        }
                    }.menuIndicator(.hidden).fixedSize().help("3D view and navigation")
                    Button { showingLight.toggle() } label: { Image(systemName: "sun.max.fill") }
                        .help("Lighting and materials")
                        .popover(isPresented: $showingLight) { StudioPanel(settings: $navigation.lighting) }
                    Button { showingWalls.toggle() } label: { Image(systemName: "square.3.layers.3d") }
                        .help("Wall visibility").disabled(navigation.pose.mode == .walk)
                        .popover(isPresented: $showingWalls) { wallControls }
                    Button { navigation.mapVisible.toggle() } label: {
                        Image(systemName: navigation.mapVisible ? "map.fill" : "map")
                    }.help("Toggle minimap").disabled(navigation.pose.mode == .stack)
                    Menu {
                        Button("Save Camera…") { name = ""; saving = true }
                        ForEach(navigation.favorites.keys.sorted(), id: \.self) { key in
                            Button(key) { if let pose = navigation.favorites[key] { navigation.go(pose) } }
                        }
                        if !navigation.favorites.isEmpty {
                            Menu("Remove Favorite") {
                                ForEach(navigation.favorites.keys.sorted(), id: \.self) { key in
                                    Button(key) { navigation.favorite(key, save: false) }
                                }
                            }
                        }
                    } label: { Image(systemName: "star") }
                    .menuIndicator(.hidden).fixedSize().help("Favorite cameras")
                }
                .buttonStyle(.plain).padding(10)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                Spacer()
                if !compact { ViewCube(navigation: navigation) }
            }
            SceneShortcuts(model: model, document: model.document, compact: compact)
            if navigation.measuring {
                HStack {
                    Text(navigation.distance3D.map { LengthFormatter.string($0, units: model.project.units) }
                         ?? (navigation.points.isEmpty ? "Click a surface" : "Click the end point"))
                        .monospacedDigit()
                    Button("Done") { navigation.setMeasuring(false) }
                }.padding(8).background(.regularMaterial, in: Capsule())
            }
            Spacer()
            HStack(alignment: .bottom) {
                if navigation.mapVisible && navigation.pose.mode != .stack,
                   let box = model.project.bounds(of: model.scope)?.bounds {
                    MiniPlan(rooms: model.project.rooms(in: model.scope), box: box, navigation: navigation)
                        .scaleEffect(compact ? 0.68 : 1, anchor: .bottomLeading)
                        .frame(width: compact ? 109 : 160, height: compact ? 79 : 116, alignment: .bottomLeading)
                }
                Spacer()
                if navigation.pose.mode == .walk {
                    Button(compact ? "Exit" : "WASD · Drag to look · Exit (Esc)") { navigation.driver?.choose(.orbit) }
                } else if navigation.pose.focus != nil || navigation.pose.mode == .stack {
                    Button(compact ? "Return" : "Return to Floor") { navigation.driver?.choose(.orbit) }
                }
            }
        }
        .padding(12)
        .onChange(of: model.moveIn3D) { _, move in if move { navigation.setMeasuring(false) } }
        .onChange(of: model.scope) { _, _ in navigation.setMeasuring(false) }
        .onDisappear { navigation.setMeasuring(false) }
        .alert("Save Camera", isPresented: $saving) {
            TextField("Camera name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button(navigation.favorites[name] == nil ? "Save" : "Replace") { navigation.favorite(name, save: true) }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } message: { Text("Saved on this Mac for the current floor or room.") }
    }

    private var wallControls: some View {
        VStack(alignment: .leading) {
            Text("Walls").font(.headline)
            Picker("Walls", selection: Binding(get: { model.cutaway ? navigation.wallStyle : .full }, set: {
                navigation.wallStyle = $0 == .full ? .smart : $0
                model.cutaway = $0 != .full
            })) {
                ForEach(Navigation3D.WallStyle.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden().pickerStyle(.segmented)
            if model.cutaway && navigation.wallStyle == .low {
                HStack {
                    Slider(value: $navigation.cutHeight, in: 0.12...3.5)
                    Text(LengthFormatter.string(navigation.cutHeight, units: model.project.units)).monospacedDigit()
                }
            }
            Toggle("Ceilings", isOn: $model.showCeilings)
        }.frame(width: 280).padding()
    }
}

/// Project a unit cube along the same sight line as the main camera. Each visible
/// face is a button with its projected outline as the hit area.
private struct ViewCube: View {
    @ObservedObject var navigation: Navigation3D

    private struct Face: Identifiable {
        let id: String
        let normal: SIMD3<Double>
        let yaw: Double
    }
    private let faces = [
        Face(id: "Top", normal: .init(0,1,0), yaw: 0),
        Face(id: "Front", normal: .init(0,0,1), yaw: 0),
        Face(id: "Right", normal: .init(1,0,0), yaw: 90),
        Face(id: "Back", normal: .init(0,0,-1), yaw: 180),
        Face(id: "Left", normal: .init(-1,0,0), yaw: -90)
    ]

    var body: some View {
        VStack(spacing: 3) {
            ZStack {
                ForEach(faces) { face in projectedFace(face) }
            }
            .frame(width: 86, height: 86)
            HStack(spacing: 9) {
                Button { navigation.snap(navigation.pose.yaw - 90, navigation.pose.pitch) } label: { Image(systemName: "rotate.left") }
                    .help("Rotate left 90°")
                Button { navigation.driver?.choose(.orbit) } label: { Image(systemName: "house") }.help("Fit floor")
                Button { navigation.snap(navigation.pose.yaw + 90, navigation.pose.pitch) } label: { Image(systemName: "rotate.right") }
                    .help("Rotate right 90°")
            }.buttonStyle(.plain)
        }.padding(5).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder private func projectedFace(_ face: Face) -> some View {
        let pose = navigation.pose
        let pitch = max(5, pose.pitch) * .pi / 180
        let vertical = SIMD3<Double>(0,1,0)
        let back = pose.back * cos(pitch) + vertical * sin(pitch)
        let facing = simd_dot(face.normal, back)
        if facing > 0.001 {
            let up = simd_cross(back, pose.right)
            let top = face.normal.y == 1
            let axis = top ? SIMD3<Double>(1,0,0) : simd_cross(vertical, face.normal)
            let other = simd_cross(face.normal, axis)
            let project: (SIMD3<Double>) -> CGPoint = { point in
                CGPoint(x: 43 + 24 * simd_dot(point, pose.right), y: 43 - 24 * simd_dot(point, up))
            }
            let path = Path { p in
                for (i, corner) in [axis+other, axis-other, -axis-other, -axis+other].enumerated() {
                    let location = project(face.normal + corner)
                    if i == 0 { p.move(to: location) } else { p.addLine(to: location) }
                }
                p.closeSubpath()
            }
            Button { navigation.snap(face.yaw, top ? 90 : 5) } label: {
                path.fill(Color(white: top ? 1 : face.normal.x == 0 ? 0.87 : 0.77))
                    .overlay(path.stroke(.gray, lineWidth: 0.7))
                    .overlay {
                        if facing > 0.43 {
                            Text(face.id).font(.system(size: 9, weight: .medium))
                                .foregroundStyle(.black).position(project(face.normal))
                        }
                    }
                    .contentShape(path)
            }.buttonStyle(.plain).accessibilityLabel(face.id).help(face.id)
        }
    }
}

private struct MiniPlan: View {
    let rooms: [Room]
    let box: Bounds2
    @ObservedObject var navigation: Navigation3D
    private var scale: Double { min(138 / max(0.1, box.width), 94 / max(0.1, box.height)) }
    private func screen(_ point: Point2) -> CGPoint {
        let d = (point - box.center) * scale
        return CGPoint(x: 80 + d.x, y: 58 + d.y)
    }
    var body: some View {
        Canvas { context, _ in
            for room in rooms {
                var path = Path()
                path.addLines(room.floorPolygon.map { screen(room.toWorld($0)) })
                path.closeSubpath()
                context.fill(path, with: .color(room.id == navigation.pose.focus ? Color.mapperAccentLine.opacity(0.35) : .secondary.opacity(0.12)))
                context.stroke(path, with: .color(.primary.opacity(0.6)), lineWidth: 1)
            }
            let point = screen(navigation.pose.planPoint)
            context.translateBy(x: min(151, max(9, point.x)), y: min(107, max(9, point.y)))
            context.rotate(by: .degrees(-navigation.pose.yaw))
            var arrow = Path()
            arrow.addLines([CGPoint(x: 0,y: -9), CGPoint(x: 7,y: 7), CGPoint(x: 0,y: 4), CGPoint(x: -7,y: 7)])
            arrow.closeSubpath()
            context.fill(arrow, with: .color(.mapperAccentLine))
            context.stroke(arrow, with: .color(.white), lineWidth: 1)
        }
        .frame(width: 160, height: 116)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
        .onTapGesture { point in
            navigation.jump(box.center + Point2(point.x - 80, point.y - 58) * (1 / scale))
        }
        .help("Click to move the camera here")
    }
}


struct LightingScenesView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: HomeAssistantStore
    @ObservedObject var model: EditorModel
    @ObservedObject var document: HouseDocument
    @State private var roomID: UUID?
    let scene: LightingScene
    @State private var reviewed = [LightCommand]()
    @State private var submitted = false

    init(model: EditorModel, document: HouseDocument, initialScene: LightingScene) {
        scene = initialScene
        self.model = model
        self.document = document
        _roomID = State(initialValue: model.sceneRoomID)
    }

    private var rooms: [Room] { document.project.rooms(in: model.scope) }
    private var devices: [Device] { model.sceneDevices(scene, roomID: roomID) }

    private func refresh() {
        submitted = false
        reviewed = store.sceneCommands(scene, devices: devices)
    }

    var body: some View {
        let current = store.sceneCommands(scene, devices: devices)
        let changed = reviewed != current || !document.project.sceneList.contains(scene)
        let count = reviewed.reduce(0) { $0 + $1.targets.count }
        VStack(alignment: .leading, spacing: 14) {
            Label(scene.name, systemImage: scene.symbol).font(.title2.bold()).foregroundStyle(scene.accent)
            if scene.preset != nil {
                Picker("Location", selection: $roomID) {
                    if !model.scope.isRoom {
                        Text("Entire floor · " + document.project.name(of: model.scope)).tag(UUID?.none)
                    }
                    ForEach(rooms) { room in Text(room.name).tag(Optional(room.id)) }
                }.disabled(store.pending != nil)
            } else {
                Text("Selected lights across all rooms and floors").font(.headline)
            }
            Text("Only listed changes will be sent. Missing, unavailable and unchanged lights are skipped.")
                .font(.callout).foregroundStyle(.secondary)
            Divider()
            Text("\(count) real \(count == 1 ? "light" : "lights") · Home Assistant").font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(reviewed, id: \.self) { command in
                        ForEach(command.targets) { light in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(light.name).fontWeight(.medium)
                                    Text(light.id).font(.caption.monospaced()).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(light.reading).foregroundStyle(.secondary)
                                Image(systemName: "arrow.right").font(.caption)
                                Text(command.percent.map { "\($0)%" } ?? (command.turnOn ? "On" : "Off")).bold()
                                if let color = command.rgb {
                                    Circle().fill(Color(sceneRGB: color)).frame(width: 16, height: 16)
                                    Text(color.map(String.init).joined(separator: ",")).font(.caption)
                                }
                                if let kelvin = command.kelvin { Text("\(kelvin) K") }
                            }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: 160)
            if !document.project.sceneList.contains(scene) {
                Text("This scene changed. Close and reopen it.").foregroundStyle(.orange)
            } else if !store.live {
                Text("Live connection lost. Reconnect and review before applying.").foregroundStyle(.orange)
            } else if store.pending != nil {
                ProgressView("Waiting for Home Assistant…").controlSize(.small)
            } else if submitted {
                if let error = store.commandError {
                    Text(error.message).foregroundStyle(.orange)
                } else if reviewed.allSatisfy({ $0.matches(store.states) }) {
                    Label("Scene confirmed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                } else {
                    Text("Lights changed since applying. Review again.")
                }
            } else if changed {
                Text("Lights changed. Refresh the list before applying.").foregroundStyle(.orange)
            } else if reviewed.isEmpty {
                Text("No available lights need this change.").foregroundStyle(.secondary)
            } else {
                Text("Apply will operate the listed lights.").foregroundStyle(.secondary)
            }
            HStack {
                Button(submitted ? "Done" : "Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if changed || submitted {
                    Button("Refresh List") { refresh() }.disabled(!store.live || store.pending != nil)
                } else {
                    Button("Apply to Lights") {
                        store.sendConfirmed(reviewed, scene: scene, devices: devices)
                        submitted = true
                    }.buttonStyle(.borderedProminent)
                        .disabled(reviewed.isEmpty || !store.live || store.pending != nil)
                }
            }
        }
        .padding(22).frame(width: 510)
        .onAppear { refresh() }

        .onChange(of: roomID) { _, _ in refresh() }
    }
}
