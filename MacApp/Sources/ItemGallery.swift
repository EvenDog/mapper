// ItemGallery.swift
// The picture galleries that open from the tool rail's Furniture and Device buttons: a grid of
// small top-down drawings to pick from. Furniture pictures are drawn by the same code that
// draws furniture on the 2D plan, so what you pick is what you get.

import MapperCore
import MapperRender
import SwiftUI

/// The furniture library as a searchable grid of pictures, grouped by category.
struct FurnitureGallery: View {
    /// Called with the piece that was clicked.
    let onPick: (CatalogItem) -> Void
    @State private var search = ""

    /// The pieces in one category that match the search box (all of them when it is empty).
    private func items(in category: String) -> [CatalogItem] {
        FurnitureCatalog.all.filter {
            $0.category == category && $0.id != "box"       // "box" is the stand-in for unknown scanned objects
                && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        let sections = FurnitureCatalog.categories.map { (name: $0, items: items(in: $0)) }.filter { !$0.items.isEmpty }
        VStack(spacing: 0) {
            TextField("Search furniture", text: $search)
                .textFieldStyle(.roundedBorder)
                .padding(10)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(sections, id: \.name) { section in
                        Text(section.name).font(.headline).padding(.top, 4)
                        // An "adaptive" grid fits as many columns of at least this width as there is room for.
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 6)], spacing: 6) {
                            ForEach(section.items) { item in
                                GalleryTile(name: item.name, action: { onPick(item) }) { FurniturePicture(item: item) }
                            }
                        }
                    }
                    if sections.isEmpty {
                        Text("No furniture matches “\(search)”.").foregroundStyle(.secondary).padding(.top, 20)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(width: 430, height: 470)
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
