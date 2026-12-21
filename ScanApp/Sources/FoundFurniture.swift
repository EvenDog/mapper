// FoundFurniture.swift
// The "Furniture found" list on the review screen. A scan sometimes mistakes clutter (a laundry pile,
// a stack of boxes) for furniture, so every object the scanner found gets a row here: switch it off
// to leave it out of the room, or tap its name to say what it really is.

import MapperCore
import SwiftUI

struct FoundFurnitureSection: View {
    /// Everything the scanner found in this room, untouched.
    let objects: [ScanObject]
    /// The ids of the objects to leave out when the room is saved.
    @Binding var removed: Set<UUID>
    /// Catalogue kinds picked by hand, by object id (see `ScanObject.kindOverride`).
    @Binding var kinds: [UUID: String]
    let units: UnitSystem

    /// Doubtful objects first, so the ones worth a look are at the top.
    private var sorted: [ScanObject] {
        objects.filter { $0.clutterReason != nil } + objects.filter { $0.clutterReason == nil }
    }

    var body: some View {
        Section {
            ForEach(Array(sorted.enumerated()), id: \.element.id) { index, object in
                row(object, index: index)
            }
        } header: {
            Text("Furniture found (\(objects.count - removed.count) of \(objects.count) kept)")
        } footer: {
            Text("Switch off anything that is clutter, not furniture. Doubtful ones start switched off. Tap a name to change what it is.")
        }
    }

    private func row(_ object: ScanObject, index: Int) -> some View {
        let kind = kinds[object.id] ?? object.catalogKind
        let kept = !removed.contains(object.id)
        return HStack {
            // A menu of every catalogue piece, grouped the same way as the Mac's furniture library.
            Menu {
                ForEach(FurnitureCatalog.categories, id: \.self) { category in
                    Menu(category) {
                        ForEach(FurnitureCatalog.all.filter { $0.category == category }) { entry in
                            Button(entry.name) { kinds[object.id] = entry.id }
                        }
                    }
                }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Label(FurnitureCatalog.item(kind).name, systemImage: "chevron.up.chevron.down")
                        .labelStyle(.titleAndIcon).font(.body.weight(.medium))
                    Text(detail(object)).font(.caption).foregroundStyle(object.clutterReason == nil ? Color.secondary : Color.orange)
                }
            }
            .foregroundStyle(kept ? Color.primary : Color.secondary)
            .accessibilityIdentifier("FoundFurnitureKind-\(index)")
            Spacer()
            Toggle("Keep \(FurnitureCatalog.item(kind).name)", isOn: Binding(
                get: { !removed.contains(object.id) },
                set: { keep in if keep { removed.remove(object.id) } else { removed.insert(object.id) } }
            )).labelsHidden().accessibilityIdentifier("FoundFurnitureKeep-\(index)")
        }
    }

    /// "0.9 m × 0.6 m", followed by the reason it looks doubtful, if there is one.
    private func detail(_ object: ScanObject) -> String {
        var text = ""
        if let size = object.size {
            text = "\(LengthFormatter.string(size.width, units: units)) × \(LengthFormatter.string(size.depth, units: units))"
        }
        if let reason = object.clutterReason { text += (text.isEmpty ? "" : " · ") + reason.label }
        return text
    }
}

extension ScanRoom {
    /// This room with the review screen's choices applied: some objects left out, some given a different kind.
    func keepingFurniture(except removed: Set<UUID>, kinds: [UUID: String]) -> ScanRoom {
        var room = self
        room.objects = objects.filter { !removed.contains($0.id) }.map { object in
            var object = object
            if let kind = kinds[object.id] { object.kindOverride = kind }
            return object
        }
        return room
    }
}
