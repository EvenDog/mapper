// ItemGallery.swift
// Persistent furniture library, device picker, and custom model preview.

import MapperCore
import MapperRender
import SwiftUI
import SceneKit

/// Per-window search and category, independent of the project’s undo history.
struct LibraryFilter: Hashable {
    var search = ""
    var category = ""
    var favoritesOnly = false

    func includes(_ id: String, name: String, group: String, favorites: Set<String>) -> Bool {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return id != "box" && (category.isEmpty || category == group)
            && (!favoritesOnly || favorites.contains(id))
            && (term.isEmpty || name.localizedCaseInsensitiveContains(term) || group.localizedCaseInsensitiveContains(term))
    }
}

struct FurnitureGallery: View {
    @ObservedObject var model: EditorModel
    @ObservedObject var document: HouseDocument
    @AppStorage("workspace.favoriteFurniture") private var favoriteIDs = ""
    private let projects = "Project models"
    private let columns = [GridItem(.adaptive(minimum: 88), spacing: 6)]

    private var favorites: Set<String> {
        Set(favoriteIDs.split(separator: ",").map(String.init))
    }

    private func toggleFavorite(_ id: String) {
        var ids = favorites
        if !ids.insert(id).inserted { ids.remove(id) }
        favoriteIDs = ids.sorted().joined(separator: ",")
    }

    var body: some View {
        let filter = model.libraryFilter
        let ids = favorites
        let items = FurnitureCatalog.all.filter { filter.includes($0.id, name: $0.name, group: $0.category, favorites: ids) }
        let imported = (document.project.furnitureModels ?? []).filter {
            filter.includes($0.id.uuidString, name: $0.name, group: projects, favorites: ids)
        }
        VStack(spacing: 0) {
            HStack {
                Picker("Category", selection: $model.libraryFilter.category) {
                    Text("All categories").tag("")
                    Text(projects).tag(projects)
                    Divider()
                    ForEach(FurnitureCatalog.categories, id: \.self) { Text($0).tag($0) }
                }.labelsHidden()
                Button { model.libraryFilter.favoritesOnly.toggle() } label: {
                    Image(systemName: filter.favoritesOnly ? "heart.fill" : "heart")
                        .foregroundStyle(filter.favoritesOnly ? Color.pink : Color.primary)
                }.help("Filter by favorites").accessibilityLabel("Show favorites only")
            }.padding(10)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if !imported.isEmpty {
                        Text(projects).font(.headline)
                        LazyVGrid(columns: columns, spacing: 6) {
                            ForEach(imported) { asset in
                                let ref = asset.id.uuidString
                                let used = document.project.allRooms.contains { $0.furniture.contains { $0.assetRef == ref } }
                                tile(ref, asset.name, asset: asset)
                                    .contextMenu {
                                        Button("Remove from Project", role: .destructive) {
                                            model.edit("Remove Model") { $0.furnitureModels?.removeAll { $0.id == asset.id } }
                                            if model.tool == .addFurniture(ref) { model.tool = .select }
                                        }.disabled(used)
                                    }
                            }
                        }
                    }
                    ForEach(FurnitureCatalog.categories, id: \.self) { category in
                        let matches = items.filter { $0.category == category }
                        if !matches.isEmpty {
                            Text(category).font(.headline).padding(.top, 4)
                            LazyVGrid(columns: columns, spacing: 6) {
                                ForEach(matches) { item in tile(item.id, item.name) }
                            }
                        }
                    }
                    if items.isEmpty && imported.isEmpty {
                        Text(filter.favoritesOnly ? "No favorites here. Click a heart to save a piece." : "No matching furniture.")
                            .foregroundStyle(.secondary)
                        Button("Clear Filters") { model.libraryFilter = LibraryFilter() }
                    }
                }.padding(.horizontal, 10).padding(.bottom, 10)
            }.id(filter)
            Divider()
            HStack {
                Button("Import 3D Model…", systemImage: "plus") { Task { await model.importModel() } }
                    .buttonStyle(.borderless).tint(.mapperAccentLine).disabled(model.importingModel)
                Spacer()
                if model.importingModel { ProgressView().controlSize(.small) }
            }.padding(12)
        }
    }

    private func tile(_ id: String, _ name: String, asset: FurnitureModel? = nil) -> some View {
        let saved = favorites.contains(id)
        let active = model.tool == .addFurniture(id)
        return GalleryTile(name: name, action: { model.pickFurniture(id) }) {
            LibraryPicture(id: id, asset: asset)
        }
        .onDrag { FurnitureDrag.provider(id) } preview: {
            Image(systemName: "plus.circle.fill").foregroundStyle(Color.mapperAccentLine)
        }
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9))
        .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(active ? Color.mapperAccentLine : .clear, lineWidth: 2) }
        .overlay(alignment: .topTrailing) {
            Button { toggleFavorite(id) } label: {
                Image(systemName: saved ? "heart.fill" : "heart").font(.caption)
                    .foregroundStyle(saved ? Color.pink : Color.secondary)
                    .frame(width: 21, height: 21).background(.regularMaterial, in: Circle())
            }.buttonStyle(.plain).padding(3)
            .help(saved ? "Remove from favorites" : "Add to favorites")
            .accessibilityLabel((saved ? "Unfavorite " : "Favorite ") + name)
        }
    }
}

/// One renderer serializes work off the UI thread. Tiles share a bounded image cache.
private actor LibraryRenderer {
    static let shared = LibraryRenderer()
    private let cache = NSCache<NSString, CGImage>()
    private var renderer: SCNRenderer?

    private init() { cache.countLimit = 160 }

    func picture(_ id: String, asset: FurnitureModel?) -> CGImage? {
        if let cached = cache.object(forKey: id as NSString) { return cached }
        guard !Task.isCancelled else { return nil }
        if renderer == nil {
            guard let device = MTLCreateSystemDefaultDevice() else { return nil }
            renderer = SCNRenderer(device: device, options: nil)
            renderer?.autoenablesDefaultLighting = true
        }
        guard let renderer else { return nil }
        let scene = SceneBuilder.libraryScene(kind: id, model: asset)
        renderer.scene = scene
        renderer.pointOfView = scene.rootNode.childNodes.first { $0.camera != nil }
        defer { renderer.pointOfView = nil; renderer.scene = nil }
        let image = renderer.snapshot(atTime: 0, with: CGSize(width: 228, height: 168), antialiasingMode: .multisampling4X)
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        cache.setObject(cg, forKey: id as NSString)
        return cg
    }
}

private struct LibraryPicture: View {
    let id: String
    let asset: FurnitureModel?
    @State private var picture: CGImage?

    var body: some View {
        Group {
            if let picture {
                Image(decorative: picture, scale: 3).resizable().scaledToFit()
            } else if asset != nil {
                Image(systemName: "cube").foregroundStyle(.gray)
            } else {
                FurniturePicture(item: FurnitureCatalog.item(id))
            }
        }.task(id: id) {
            let rendered = await LibraryRenderer.shared.picture(id, asset: asset)
            if !Task.isCancelled { picture = rendered }
        }
    }
}

/// The kinds of Home Assistant device as a searchable grid of pictures, grouped by family
/// (lights, sensors, climate, security, media).
struct DeviceGallery: View {
    let onPick: (DeviceKind) -> Void
    @State private var search = ""

    /// The kinds in one family that match the search box (all of them when it is empty).
    private func kinds(in group: DeviceGroup) -> [DeviceKind] {
        DeviceKind.allCases.filter { $0.group == group && (search.isEmpty || $0.label.localizedCaseInsensitiveContains(search)) }
    }

    var body: some View {
        let sections = DeviceGroup.allCases.map { (group: $0, kinds: kinds(in: $0)) }.filter { !$0.kinds.isEmpty }
        VStack(spacing: 0) {
            TextField("Search devices", text: $search)
                .textFieldStyle(.roundedBorder)
                .padding(10)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(sections, id: \.group) { section in
                        Text(section.group.rawValue).font(.headline).padding(.top, 4)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 6)], spacing: 6) {
                            ForEach(section.kinds, id: \.self) { kind in
                                GalleryTile(name: kind.label, action: { onPick(kind) }) {
                                    // The same coloured disc that marks this family of device on the plan, with the device's icon on it.
                                    let color = kind.group.color
                                    Image(systemName: kind.sfSymbol)
                                        .font(.system(size: 20))
                                        .foregroundStyle(.black)
                                        .frame(width: 44, height: 44)
                                        .background(Color(red: color.r, green: color.g, blue: color.b), in: Circle())
                                }
                            }
                        }
                    }
                    if sections.isEmpty {
                        Text("No device matches “\(search)”.").foregroundStyle(.secondary).padding(.top, 20)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(width: 430, height: 470)
    }
}

/// One clickable square in a gallery: a picture with its name underneath.
private struct GalleryTile<Picture: View>: View {
    let name: String
    let action: () -> Void
    @ViewBuilder let picture: Picture
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                picture
                    .frame(width: 76, height: 56)
                    // Always the plan's near-white paper colour, so pictures look the same in light and dark mode.
                    .background(Color(white: 0.985), in: RoundedRectangle(cornerRadius: 6))
                Text(name)
                    .font(.caption)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(height: 28, alignment: .top)
            }
            .padding(6)
            .frame(maxWidth: .infinity)
            .background(Color.primary.opacity(isHovering ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(name)
    }
}

/// A top-down drawing of one catalog piece at its standard size and colour, scaled to fit its tile.
private struct FurniturePicture: View {
    let item: CatalogItem

    var body: some View {
        // Canvas is SwiftUI's free-drawing view; withCGContext hands over the same kind of drawing
        // surface (a CGContext) that the plan renderer draws on.
        Canvas { context, size in
            let piece = FurnitureCatalog.make(item.id, at: .zero)
            let pointsPerMetre = min((size.width - 12) / piece.size.width, (size.height - 12) / piece.size.depth)
            let toTile = CGAffineTransform(translationX: size.width / 2, y: size.height / 2)
                .scaledBy(x: pointsPerMetre, y: pointsPerMetre)
            context.withCGContext { PlanRenderer.drawFurnitureParts($0, piece, transform: toTile) }
        }
    }
}

struct ModelPreview: View {
    let asset: FurnitureModel
    let units: UnitSystem
    let accept: (FurnitureModel) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var scene = SCNScene()
    @State private var name = ""
    @State private var width = ""

    private var resized: FurnitureModel? {
        let original = LengthFormatter.string(asset.size.width, units: units)
        guard let w = width == original ? asset.size.width : LengthFormatter.parse(width, units: units), w > 0 else { return nil }
        var copy = asset
        copy.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let factor = w / asset.size.width
        copy.size = Size3(width: w, depth: asset.size.depth * factor, height: asset.size.height * factor)
        guard [w, copy.size.depth, copy.size.height].allSatisfy({ (0.001...100).contains($0) }) else { return nil }
        return copy
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Import 3D Model").font(.title2.bold())
            SceneView(scene: scene, options: [.autoenablesDefaultLighting, .allowsCameraControl])
                .frame(height: 240).clipShape(RoundedRectangle(cornerRadius: 10))
            Text("Drag to orbit. Mapper imports the shape and applies one editable finish.").font(.callout)
            TextField("Name", text: $name)
            HStack {
                Text("Width")
                TextField("Width", text: $width).frame(width: 96)
                if let size = resized?.size {
                    Text("Depth \(LengthFormatter.string(size.depth, units: units))   Height \(LengthFormatter.string(size.height, units: units))")
                } else { Text("Check size (1 mm to 100 m)").foregroundStyle(.orange) }
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Import") { if let resized { accept(resized) } }
                    .disabled(resized?.name.isEmpty != false).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 480)
        .onAppear {
            name = asset.name
            width = LengthFormatter.string(asset.size.width, units: units)
            scene = asset.previewScene()
        }
    }
}

/// A private pasteboard format keeps ordinary text, files and links out of the editor.
enum FurnitureDrag {
    static let type = NSPasteboard.PasteboardType("com.mapper.furniture-kind")

    static func provider(_ kind: String) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: type.rawValue, visibility: .all) { completion in
            completion(Data(kind.utf8), nil)
            return nil
        }
        return provider
    }

    static func kind(_ sender: NSDraggingInfo) -> String? {
        guard let data = sender.draggingPasteboard.data(forType: type), data.count <= 128 else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
