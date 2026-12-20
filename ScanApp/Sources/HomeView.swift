import MapperCore
import RoomPlan
import MapperRender
import SceneKit
import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var store: ScanStore
    @State private var newName = ""
    @State private var askingForName = false
    @State private var editing: UUID?
    @State private var deleting: ScanBundle?
    @State private var path: UUID?
    @State private var archived = false
    @State private var query = ""
    @AppStorage("scanGrid") private var grid = true
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("archivedScans") private var archive = ""

    private var archiveIDs: Set<String> { Set(archive.components(separatedBy: ",").filter { !$0.isEmpty }) }

    private func setArchived(_ id: UUID, _ value: Bool) {
        var ids = archiveIDs
        if value { ids.insert(id.uuidString) } else { ids.remove(id.uuidString) }
        archive = ids.sorted().joined(separator: ",")
    }

    var body: some View {
        let scans = store.scans.filter {
            archiveIDs.contains($0.id.uuidString) == archived && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query))
        }.sorted { (store.modified[$0.id] ?? $0.createdAt) > (store.modified[$1.id] ?? $1.createdAt) }
        let tiles = grid && !typeSize.isAccessibilitySize
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                if !archiveIDs.isEmpty {
                    Picker("Collection", selection: $archived) {
                        Text("Active").tag(false)
                        Text("Archived").tag(true)
                    }.pickerStyle(.segmented)
                }
                if !RoomCaptureSession.isSupported {
                    Label("This device can’t scan rooms without LiDAR. Try a simulated room to explore the tools.", systemImage: "viewfinder")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let latest = scans.first {
                    Text(archived ? "Archived" : query.isEmpty ? "Recently edited" : "Search results").font(.title2.bold())
                    card(latest, featured: true)
                    LazyVGrid(columns: tiles ? [GridItem(.adaptive(minimum: 154), spacing: 12)] : [GridItem(.flexible())], spacing: 14) {
                        ForEach(scans.dropFirst()) { scan in card(scan, featured: !tiles) }
                    }
                } else if !query.isEmpty {
                    ContentUnavailableView.search(text: query)
                } else if archived {
                    ContentUnavailableView("No archived scans", systemImage: "archivebox")
                } else {
                    VStack(spacing: 14) {
                        Image(systemName: "house.and.flag.fill").font(.system(size: 52)).foregroundStyle(.teal.gradient)
                            .padding(24).background(.thinMaterial, in: Circle())
                        Text("Map your home").font(.title.bold())
                        Text("Scan one room at a time, explore your house in 3D, then send it to Mapper on your Mac.")
                            .foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }.padding(28).frame(maxWidth: .infinity).scanCard().padding(.top, 24)
                }
            }.padding(.horizontal, 16).padding(.vertical, 10)
        }
        .background(ScanBackdrop())
        .navigationTitle("Mapper Scan")
        .searchable(text: $query, prompt: "Search houses")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Layout", selection: $grid) {
                        Label("Grid", systemImage: "square.grid.2x2").tag(true)
                        Label("List", systemImage: "list.bullet").tag(false)
                    }
                    Picker("Measurements", selection: $metric) {
                        Text("Feet and inches").tag(false)
                        Text("Metres").tag(true)
                    }
                } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("Library options")
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button { editing = nil; newName = ""; askingForName = true } label: {
                Label("New Scan", systemImage: "plus.viewfinder").font(.headline).padding(.horizontal, 20).frame(minHeight: 28)
            }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.large)
                .accessibilityLabel("New House Scan").shadow(color: .blue.opacity(0.28), radius: 14, y: 6).padding(.vertical, 12)
        }
        .navigationDestination(item: $path) { HouseView(scanID: $0) }
        .alert(editing == nil ? "Name this house" : "Rename house", isPresented: $askingForName) {
            TextField("My House", text: $newName)
            Button(editing == nil ? "Create" : "Save") {
                let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                if let editing {
                    store.update(editing) { $0.name = name }
                } else {
                    archived = false
                    query = ""
                    path = store.create(name: name)?.id
                }
            }.disabled(editing != nil && newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) {}
        }
        .alert("Delete house?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { scan in
            Button("Delete House", role: .destructive) {
                store.delete(scan.id)
                if store.scan(scan.id) == nil { setArchived(scan.id, false); if archiveIDs.isEmpty { archived = false } }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This permanently removes \($0.name) and all its rooms.") }
        .scanErrors(store, active: path == nil)
    }

    private func card(_ scan: ScanBundle, featured: Bool) -> some View {
        let edited = store.modified[scan.id] ?? scan.createdAt
        return ZStack(alignment: .topTrailing) {
            Button { path = scan.id } label: {
                VStack(alignment: .leading, spacing: 5) {
                    ScanThumbnail(scan: scan, edited: edited)
                        .frame(maxWidth: .infinity).frame(height: scan.rooms.isEmpty ? 85 : featured ? 205 : 126)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(scan.name).font(featured ? .title2.bold() : .headline).lineLimit(2)
                        Text(summary(scan)).font(featured ? .subheadline : .caption).foregroundStyle(.secondary)
                        if featured { Text("Edited \(edited, style: .relative) ago").font(.caption).foregroundStyle(.secondary) }
                    }.padding(.horizontal, 14).padding(.bottom, 15)
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
            manage(scan).padding(4)
        }.scanCard()
    }

    private func manage(_ scan: ScanBundle) -> some View {
        Menu {
            Button("Rename", systemImage: "pencil") {
                editing = scan.id
                newName = scan.name
                askingForName = true
            }
            Button("Duplicate", systemImage: "plus.square.on.square") {
                path = store.create(name: scan.name + " Copy", copying: scan)?.id
                if path != nil { archived = false }
            }
            ShareLink(item: store.fileURL(for: scan))
            Button(archived ? "Restore" : "Archive", systemImage: "archivebox") {
                setArchived(scan.id, !archived)
                if archiveIDs.isEmpty { archived = false }
            }
            Button("Delete", systemImage: "trash", role: .destructive) { deleting = scan }
        } label: {
            Image(systemName: "ellipsis.circle").font(.title2).frame(width: 44, height: 44)
        }.accessibilityLabel("Manage \(scan.name)")
    }

    @AppStorage("metric") private var metric = defaultMetric
    private func summary(_ scan: ScanBundle) -> String {
        let project = scan.previewProject
        let rooms = project.allRooms
        if rooms.isEmpty { return "Ready for your first room" }
        let area = LengthFormatter.area(rooms.reduce(0) { $0 + $1.area }, units: metric ? .metric : .imperial)
        let n = scan.rooms.reduce(0) { $0 + ($1.devices?.count ?? 0) }
        let approximate = rooms.contains { !$0.hasClosedPerimeter } ? "≈ " : ""
        return "\(rooms.count) \(rooms.count == 1 ? "room" : "rooms") · \(approximate)\(area)" + (n == 0 ? "" : " · \(n) \(n == 1 ? "device" : "devices")")
    }
}

extension View {
    func scanErrors(_ store: ScanStore, active: Bool = true) -> some View {
        alert("Scan file problem", isPresented: Binding(get: { active && store.lastError != nil },
            set: { if !$0 { store.lastError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(store.lastError ?? "") }
    }
}


struct ScanBackdrop: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        ZStack {
            Color(uiColor: .systemGroupedBackground)
            LinearGradient(colors: [.cyan.opacity(scheme == .dark ? 0.16 : 0.15), .clear, .teal.opacity(0.09)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }.ignoresSafeArea()
    }
}

extension View {
    func scanCard() -> some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        return background(.thinMaterial, in: shape)
            .overlay(shape.stroke(.primary.opacity(0.09), lineWidth: 1)).clipShape(shape)
    }
}

/// Serialize GPU snapshots and keep only a small, disposable thumbnail cache.
private actor ScanThumbnailRenderer {
    static let shared = ScanThumbnailRenderer()
    private let cache = NSCache<NSString, UIImage>()
    private lazy var renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)

    func image(for scan: ScanBundle, key: String) -> UIImage? {
        guard !Task.isCancelled else { return nil }
        if let existing = cache.object(forKey: key as NSString) { return existing }
        let project = scan.previewProject
        let preset = SavedView(name: "Overview", scope: .wholeHouse, mode: .dollhouse3D)
        guard let projection = project.projection(for: preset, width: 780, height: 510) else { return nil }
        var options = SceneOptions()
        options.loweredWalls = project.loweredWalls(for: preset)
        let scene = SceneBuilder.scene(project: project, textures: [:], options: options)
        scene.background.contents = UIColor.clear
        let camera = SceneBuilder.cameraNode(for: projection)
        scene.rootNode.addChildNode(camera)
        renderer.scene = scene
        renderer.pointOfView = camera
        defer { renderer.scene = nil; renderer.pointOfView = nil }
        let image = renderer.snapshot(atTime: 0, with: CGSize(width: 780, height: 510), antialiasingMode: .multisampling2X)
        cache.countLimit = 16
        cache.setObject(image, forKey: key as NSString)
        return image
    }
}

private struct ScanThumbnail: View {
    let scan: ScanBundle
    let edited: Date
    @State private var failed = false
    @State private var image: UIImage?

    var body: some View {
        let key = "\(scan.id)-\(edited.timeIntervalSince1970)"
        ZStack {
            RadialGradient(colors: [.teal.opacity(0.25), .clear], center: .center, startRadius: 5, endRadius: 170)
            if scan.rooms.isEmpty {
                Image(systemName: "viewfinder").font(.largeTitle).foregroundStyle(.teal)
            } else if let image {
                Image(uiImage: image).resizable().scaledToFit().shadow(color: .black.opacity(0.18), radius: 7, y: 6)
            } else if failed {
                PlanPreview(project: scan.previewProject, showWallLengths: false)
            } else {
                ProgressView()
            }
        }.task(id: key) {
            image = nil
            failed = false
            guard !scan.rooms.isEmpty else { return }
            let result = await ScanThumbnailRenderer.shared.image(for: scan, key: key)
            if !Task.isCancelled { image = result; failed = result == nil }
        }
    }
}
