// FurnitureCleanup.swift
// The "Clean Up Furniture" sheet. A room scan sometimes turns clutter into furniture, or guesses the
// wrong kind of furniture. This sheet lists every scanned piece on the current floor, ticks the
// doubtful ones for removal, and lets you change what a piece is. Nothing changes until Apply.

import SwiftUI
import MapperCore
import MapperRender

struct FurnitureCleanupSheet: View {
    @ObservedObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    /// The pieces ticked for removal.
    @State private var removing: Set<UUID>
    /// New catalogue kinds chosen for pieces, by furniture id.
    @State private var kinds: [UUID: String] = [:]

    init(model: EditorModel) {
        self.model = model
        // Doubtful pieces start ticked (see ClutterChecks.swift for what counts as doubtful).
        let doubtful = model.project.scannedFurniture(onFloor: model.floorIndex).filter { $0.item.clutterReason != nil }
        _removing = State(initialValue: Set(doubtful.map(\.item.id)))
    }

    var body: some View {
        let source = model.project
        let index = model.floorIndex
        let scanned = source.scannedFurniture(onFloor: index)
        // Doubtful pieces first, so the ones worth a look are at the top.
        let rows = scanned.filter { $0.item.clutterReason != nil } + scanned.filter { $0.item.clutterReason == nil }
        VStack(alignment: .leading, spacing: 16) {
            Text("Clean Up Furniture · \(source.floors[index].name)").font(.title2.bold())
            if rows.isEmpty {
                Text("There is no scanned furniture on this floor. Furniture you placed by hand is never listed here.")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(alignment: .top, spacing: 20) {
                    VStack {
                        preview(source, floor: index)
                        Text("Blue outlines mark the pieces that would be removed.").font(.caption)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Tick anything that is clutter, not furniture.").font(.headline)
                        ScrollView {
                            VStack(alignment: .leading, spacing: 10) {
                                ForEach(rows, id: \.item.id) { row in self.row(row.item, room: row.room, units: source.units) }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                        HStack {
                            Button("Tick Doubtful") { removing = Set(rows.filter { $0.item.clutterReason != nil }.map(\.item.id)) }
                            Button("Untick All") { removing = [] }
                        }
                    }.frame(width: 330)
                }
            }
            HStack {
                Text("One Undo brings everything back.").foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(removing.isEmpty ? "Apply" : "Remove \(removing.count) and Apply") {
                    model.edit("Clean Up Furniture") { $0.cleanUpFurniture(removing: removing, retyping: kinds) }
                    // Don't leave a removed piece selected.
                    if case .furniture(let id) = model.selection, model.project.furniture(id) == nil { model.select(nil) }
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(removing.isEmpty && kinds.isEmpty)
            }
        }.padding(20).frame(width: 900, height: 590)
    }

    /// One piece: a tick box to remove it, what it is, why it looks doubtful, and a menu to change its kind.
    private func row(_ item: Furniture, room: String, units: UnitSystem) -> some View {
        let kind = kinds[item.id] ?? item.kind
        let size = "\(LengthFormatter.string(item.size.width, units: units)) × \(LengthFormatter.string(item.size.depth, units: units))"
        return HStack(alignment: .top) {
            Toggle(isOn: Binding(
                get: { removing.contains(item.id) },
                set: { remove in if remove { removing.insert(item.id) } else { removing.remove(item.id) } }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    // A changed kind shows its new name; otherwise the piece keeps the name it already has.
                    Text(kinds[item.id] == nil ? item.name : FurnitureCatalog.item(kind).name)
                    Text("\(room.isEmpty ? "Room" : room) · \(size)").font(.caption).foregroundStyle(.secondary)
                    if let reason = item.clutterReason {
                        Text(reason.label).font(.caption).foregroundStyle(.orange)
                    }
                }
            }.toggleStyle(.checkbox)
            Spacer()
            // Every catalogue piece, grouped the same way as the furniture library.
            Menu("Change") {
                ForEach(FurnitureCatalog.categories, id: \.self) { category in
                    Menu(category) {
                        ForEach(FurnitureCatalog.all.filter { $0.category == category }) { entry in
                            Button(entry.name) { kinds[item.id] = entry.id }
                        }
                    }
                }
            }.fixedSize().disabled(removing.contains(item.id))
        }
    }

    /// A small plan of the floor with furniture shown, kinds already changed, and removals outlined.
    private func preview(_ source: HouseProject, floor index: Int) -> some View {
        var shown = source
        shown.cleanUpFurniture(removing: [], retyping: kinds)
        let scope = source.scope(forFloor: index)
        return Canvas { context, size in
            guard let box = source.bounds(of: scope)?.bounds else { return }
            let scale = min(size.width / (box.width + 1), size.height / (box.height + 1))
            let t = PlanTransform(scale: scale, offset: CGPoint(x: size.width / 2 - box.center.x * scale,
                                                              y: size.height / 2 - box.center.y * scale))
            var plan = PlanOptions()
            plan.scope = scope
            plan.units = shown.units
            plan.showDevices = false
            plan.showGrid = false
            plan.showZones = false
            plan.selection = removing
            context.withCGContext { cg in
                PlanRenderer(project: shown).draw(in: cg, transform: t, options: plan, visible: CGRect(origin: .zero, size: size))
            }
        }.background(.white).clipShape(RoundedRectangle(cornerRadius: 12))
    }
}
