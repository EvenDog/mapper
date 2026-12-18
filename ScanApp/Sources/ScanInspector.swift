import MapperCore
import MapperRender
import SceneKit
import SwiftUI

struct ScanInspector: View {
    // Import once. The importer assigns fresh IDs to the rendered walls and rooms.
    @State private var project: HouseProject
    @State private var model = false
    @State private var furniture = true
    @State private var dimensions = true
    @State private var selection: UUID?
    @State private var reset = 0
    @AppStorage("metric") private var metric = defaultMetric

    @State private var highlights: Set<UUID>

    init(project: HouseProject, highlights: Set<UUID> = []) {
        _highlights = State(initialValue: highlights)
        _project = State(initialValue: project)
    }

    private var displayed: HouseProject {
        var copy = project
        if !furniture {
            for i in copy.floors[0].rooms.indices { copy.floors[0].rooms[i].furniture = [] }
        }
        return copy
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Preview", selection: $model) {
                Text("2D Plan").tag(false)
                Text("3D Model").tag(true)
            }.pickerStyle(.segmented).padding()
            GeometryReader { geo in
                if model {
                    ModelPreview(project: displayed, size: geo.size)
                        .id(furniture).accessibilityLabel("House model")
                } else {
                    InteractivePlan(project: displayed, dimensions: dimensions, highlights: highlights, selection: $selection)
                }
            }.id(reset).clipped()
            VStack(spacing: 8) {
                if !model { Text(details).font(.headline).monospacedDigit() }
                Text(model ? "Drag to orbit · Pinch to zoom · Two fingers to pan" : "Tap a wall or room to measure · Drag to pan · Pinch to zoom")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                HStack {
                    Button("Reset view", systemImage: "arrow.counterclockwise") { reset += 1; selection = nil }
                    Spacer()
                    Menu {
                        Toggle("Furniture", isOn: $furniture)
                        if !model { Toggle("Wall lengths", isOn: $dimensions) }
                        Picker("Units", selection: $metric) {
                            Text("Feet and inches").tag(false)
                            Text("Metres").tag(true)
                        }
                    } label: { Label("Display", systemImage: "slider.horizontal.3") }
                }.buttonStyle(.bordered)
            }.padding()
        }
        .navigationTitle(project.name).navigationBarTitleDisplayMode(.inline)
    }

    private var details: String {
        let units: MapperCore.UnitSystem = metric ? .metric : .imperial
        for room in project.allRooms {
            if room.id == selection { return "\(room.name) · \(LengthFormatter.area(room.area, units: units))" }
            if let wall = room.walls.first(where: { $0.id == selection }) {
                return "\(room.name) · \(LengthFormatter.string(wall.length, units: units)) long × \(LengthFormatter.string(wall.height, units: units)) high"
            }
        }
        return LengthFormatter.area(project.allRooms.reduce(0) { $0 + $1.area }, units: units) + " total"
    }
}

private struct InteractivePlan: View {
    let project: HouseProject
    let dimensions: Bool
    let highlights: Set<UUID>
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
                            highlights: selection.map { [$0] } ?? highlights, viewport: transform)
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

private struct ModelPreview: UIViewRepresentable {
    let project: HouseProject
    let size: CGSize

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        let preset = SavedView(name: "Overview", scope: .wholeHouse, mode: .dollhouse3D)
        var options = SceneOptions()
        options.loweredWalls = project.loweredWalls(for: preset)
        let scene = SceneBuilder.scene(project: project, textures: [:], options: options)
        view.scene = scene
        if let projection = project.projection(for: preset, width: max(1, size.width), height: max(1, size.height)) {
            let camera = SceneBuilder.cameraNode(for: projection)
            scene.rootNode.addChildNode(camera)
            view.pointOfView = camera
        }
        view.antialiasingMode = .multisampling4X
        view.allowsCameraControl = true
        view.defaultCameraController.interactionMode = .orbitTurntable
        view.defaultCameraController.maximumVerticalAngle = 89
        view.defaultCameraController.minimumVerticalAngle = 5
        if let center = project.floors.first?.worldBounds?.center {
            view.defaultCameraController.target = SCNVector3(center.x, 0, center.y)
        }
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {}
}
