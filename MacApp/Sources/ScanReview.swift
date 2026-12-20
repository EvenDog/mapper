// A proposed import lives outside the document until the user applies the preview.
import SwiftUI
import MapperCore
import MapperRender

struct ScanReview: Identifiable {
    let id = UUID()
    let original: HouseProject
    let bundle: ScanBundle
    let data: Data
    let fileName: String
    let floor: Int
    let updating: Bool
    var incoming: [Room] = []
    var changes: [Change] = []
    var notes: [String] = []
    var uncertain = Set<UUID>()
    var groups: [[Room]] = []

    struct Change: Identifiable {
        let id: UUID
        let title: String
        let preferred: Bool
        let apply: (inout HouseProject) -> Void
    }

    struct Choices {
        var comparing: UUID?
        var turns = 0
        var cleanup = false
        var names = Set<UUID>()
        var selected = Set<UUID>()
        var placement: [UUID:Int] = [:]
        var parents: [UUID:UUID] = [:]
    }

    struct Proposal {
        var project: HouseProject
        var edits: [Change] = []
        var suggestedParents: [UUID:UUID] = [:]
        var automatic: [UUID:String] = [:]
        var matchDetails: [UUID:String] = [:]
        var options: [UUID:[String]] = [:]
        var warnings: [String] = []
        var highlights = Set<UUID>()
        var changed: Bool
    }

    init(project: HouseProject, floor: Int, bundle: ScanBundle, previous: ScanBundle?, file: String, data: Data) {
        original = project
        self.floor = floor
        self.bundle = bundle
        fileName = file
        self.data = data
        updating = project.containsRooms(from: bundle)
        var staged = project
        if updating {
            let info = staged.updateFromScan(bundle, previous: previous, originalFileName: file, floor: floor)
            notes = info.notes
        } else {
            let info = staged.importScan(bundle, originalFileName: file, floor: floor)
            notes = info.notes
            uncertain = info.lowConfidenceIDs
        }
        notes.removeAll { $0.hasPrefix("New rooms were placed") }
        incoming = Array(staged.floors[floor].rooms.dropFirst(project.floors[floor].rooms.count))
        for room in incoming {
            guard let source = bundle.rooms.first(where: { $0.id == room.scanRoomID }) else { continue }
            let priorID = bundle.rooms.firstIndex(where: { $0.id == source.id }).flatMap { $0 > 0 ? bundle.rooms[$0-1].id : nil }
            if source.sharesCoordinatesWithPrevious && priorID != nil && groups.last?.last?.scanRoomID == priorID {
                groups[groups.count-1].append(room)
            } else { groups.append([room]) }
            if source.surfaces.contains(where: { $0.confidence == .low }) {
                notes.append("\(room.name) has uncertain surfaces. Check the highlighted measurements and rescan from another angle.")
            }
        }
        for device in staged.devices {
            let before = project.devices.first(where: { $0.id == device.id })
            guard before != device else { continue }
            let verb = before == nil ? "Add" : before?.position != device.position ? "Move" : "Update"
            changes.append(Change(id: device.id, title: "\(verb) device · \(device.name)", preferred: true) { p in
                if let i = p.devices.firstIndex(where: { $0.id == device.id }) { p.devices[i] = device }
                else { p.devices.append(device) }
            })
        }
        for removed in project.devices where !staged.devices.contains(where: { $0.id == removed.id }) {
            changes.append(Change(id: removed.id, title: "Remove device · \(removed.name)", preferred: false) { p in
                p.devices.removeAll { $0.id == removed.id }
            })
        }
        for scan in bundle.rooms {
            guard let existing = project.allRooms.first(where: { $0.scanRoomID == scan.id }),
                  let prior = previous?.rooms.first(where: { $0.id == scan.id }) else { continue }
            // Compare both captures in the axes of the original Mac room.
            func localCapture(_ source: ScanRoom) -> Room {
                var info = ScanImportReport()
                var value = ScanImporter.room(from: source, report: &info)
                let angle = (source.captureHeading ?? 0) - (existing.importedCaptureHeading ?? 0)
                guard angle != 0 else { return value }
                for i in value.walls.indices {
                    value.walls[i].start = value.walls[i].start.rotated(by: angle)
                    value.walls[i].end = value.walls[i].end.rotated(by: angle)
                }
                for i in value.furniture.indices {
                    value.furniture[i].position = value.furniture[i].position.rotated(by: angle)
                    value.furniture[i].rotation += angle
                }
                return value
            }
            let old = localCapture(prior)
            let new = localCapture(scan)
            let replacement = scan.captureHeading != nil && scan.surfaces != prior.surfaces
            if replacement {
                notes.append("Rescan of \(existing.name) · Check new furniture against existing pieces before adding it.")
            }
            if scan.surfaces != prior.surfaces {
                notes.append("\(existing.name) has revised surfaces. Check the outline and door positions. Existing walls and finishes are retained.")
                if let before = old.rectangularSpans, let after = new.rectangularSpans, existing.rectangularSpans != nil,
                   abs(before.width-after.width) > 0.01 || abs(before.depth-after.depth) > 0.01 {
                    let size = LengthFormatter.string(after.width, units: project.units) + " × " + LengthFormatter.string(after.depth, units: project.units)
                    var test = project
                    if test.resizeRectangle(existing.id, width: after.width, depth: after.depth) {
                        changes.append(Change(id: existing.id, title: "Resize \(existing.name) to \(size) including shared sides", preferred: false) {
                            $0.resizeRectangle(existing.id, width: after.width, depth: after.depth)
                        })
                    }
                }
            }
            for item in new.furniture {
                let before = old.furniture.first { $0.scanObjectID == item.scanObjectID }
                let current = existing.furniture.first { $0.scanObjectID == item.scanObjectID }
                if let before, let current {
                    let moved = before.position.distance(to: item.position) > 0.005 ||
                        abs(before.rotation-item.rotation) > 0.005 || abs(before.elevation-item.elevation) > 0.005
                    let resized = before.size != item.size
                    guard moved || resized else { continue }
                    let verb = moved && resized ? "Move and resize" : moved ? "Move" : "Resize"
                    changes.append(Change(id: current.id, title: "\(verb) \(current.name) · \(existing.name)", preferred: false) { p in
                        p.updateFurniture(current.id) {
                            if moved {
                                if before.position != item.position { $0.position = item.position }
                                if before.rotation != item.rotation { $0.rotation = item.rotation }
                                if before.elevation != item.elevation { $0.elevation = item.elevation }
                            }
                            if resized { $0.size = item.size }
                        }
                    })
                } else if before == nil && !project.allRooms.contains(where: { $0.furniture.contains { $0.scanObjectID == item.scanObjectID } }) {
                    changes.append(Change(id: item.id, title: "Add \(item.name) · \(existing.name)", preferred: !replacement) {
                        $0.addFurniture(item, toRoom: existing.id)
                    })
                }
            }
            for current in existing.furniture {
                guard let id = current.scanObjectID, old.furniture.contains(where: { $0.scanObjectID == id }),
                      !new.furniture.contains(where: { $0.scanObjectID == id }) else { continue }
                changes.append(Change(id: current.id, title: "Remove \(current.name) · \(existing.name)", preferred: false) {
                    $0.deleteFurniture(current.id)
                })
            }
        }
    }

    // A new capture can have entirely new identifiers. Match only within the
    // explicitly chosen room and only by catalog kind. Nothing is preselected.
    func comparison(with room: Room, turns: Int) -> [Change] {
        guard incoming.count == 1, let source = incoming.first else { return [] }
        func axis(_ room: Room) -> Double {
            guard let w = room.walls.max(by: { $0.length < $1.length }) else { return 0 }
            return atan2(w.direction.y, w.direction.x).remainder(dividingBy: .pi/2)
        }
        let rotation = axis(room) - axis(source) + Double(turns) * .pi / 2
        let center = Bounds2(points: room.floorPolygon)?.center ?? room.centroid
        let origin = Bounds2(points: source.floorPolygon)?.center ?? source.centroid
        var available = room.furniture
        var result: [Change] = []
        for raw in source.furniture {
            var item = raw
            item.position = (item.position - origin).rotated(by: rotation) + center
            item.rotation += rotation
            let compatible = available.filter { $0.kind == item.kind }
            let nearest = compatible.min { $0.position.distance(to: item.position) < $1.position.distance(to: item.position) }
            if let existing = nearest {
                available.removeAll { $0.id == existing.id }
                let delta = existing.position.distance(to: item.position)
                let turn = (existing.rotation - item.rotation).remainder(dividingBy: 2 * .pi)
                if delta > 0.04 || abs(turn) > 0.05 || abs(existing.elevation-item.elevation) > 0.04 {
                    let distance = LengthFormatter.string(delta, units: original.units)
                    result.append(Change(id: existing.id, title: "Move \(existing.name) · \(distance), turn \(Int(-turn*180 / .pi))°", preferred: false) { p in
                        p.updateFurniture(existing.id) {
                            $0.position = item.position; $0.rotation = item.rotation; $0.elevation = item.elevation
                        }
                    })
                }
                if abs(existing.size.width-item.size.width) > 0.04 || abs(existing.size.depth-item.size.depth) > 0.04 ||
                    abs(existing.size.height-item.size.height) > 0.04 {
                    result.append(Change(id: item.id, title: "Resize \(existing.name)", preferred: false) { p in
                        p.updateFurniture(existing.id) { $0.size = item.size }
                    })
                }
            } else {
                result.append(Change(id: item.id, title: "Add \(item.name)", preferred: false) {
                    $0.addFurniture(item, toRoom: room.id)
                })
            }
        }
        for old in available {
            result.append(Change(id: old.id, title: "Remove unmatched \(old.name)", preferred: false) {
                $0.deleteFurniture(old.id)
            })
        }
        return result
    }

    var initial: Choices {
        var result = Choices()
        result.selected = Set(changes.filter(\.preferred).map(\.id))
        return result
    }

    func proposal(_ choices: Choices) -> Proposal {
        var plan = Proposal(project: original, warnings: notes, highlights: uncertain, changed: !groups.isEmpty)
        if let target = choices.comparing.flatMap(original.room) {
            plan.edits = comparison(with: target, turns: choices.turns)
            plan.warnings = ["Furniture is paired by type and proximity. Verify each match, especially repeated chairs or cabinets. Walls, finishes and device assignments stay in place."]
        } else { plan.edits = changes }
        for change in plan.edits where choices.selected.contains(change.id) {
            change.apply(&plan.project)
            plan.highlights.insert(change.id)
        }
        if choices.comparing != nil {
            plan.changed = plan.project != original
            return plan
        }
        for raw in groups {
            let key = raw[0].id
            var rooms = raw
            for i in rooms.indices {
                let source = bundle.rooms.first { $0.id == rooms[i].scanRoomID }
                if choices.cleanup && source?.surfaces.contains(where: { $0.isCurved == true }) != true {
                    rooms[i].cleanScanGeometry()
                }
                if choices.names.contains(rooms[i].id), let name = rooms[i].suggestedScanName { rooms[i].name = name }
            }
            // On a later transfer a continuous scan may begin in a room already
            // moved or rotated in the editor. Reuse its transform as the anchor.
            var anchored = false
            if let index = bundle.rooms.firstIndex(where: { $0.id == rooms[0].scanRoomID }), index > 0,
               bundle.rooms[index].sharesCoordinatesWithPrevious,
               let anchor = original.floors[floor].rooms.first(where: { $0.scanRoomID == bundle.rooms[index-1].id }) {
                var unused = ScanImportReport()
                let prior = ScanImporter.room(from: bundle.rooms[index-1], report: &unused)
                let shift = rooms[0].origin - ScanImporter.room(from: bundle.rooms[index], report: &unused).origin
                let rotation = anchor.rotation - prior.rotation
                for i in rooms.indices {
                    rooms[i].origin = anchor.origin + (rooms[i].origin - shift - prior.origin).rotated(by: rotation)
                    rooms[i].rotation += rotation
                }
                anchored = true
            }
            let placed = plan.project.floors[floor]
            let matches = placed.matches(for: rooms)
            let labels = matches.enumerated().map { i, match in
                "\(i+1). \(match.roomName) → \(match.targetName)"
            }
            plan.options[key] = ["Place beside house", "Keep scan layout"] + labels
            let overlaps = rooms.contains { r in placed.rooms.contains { r.overlapsFloor(of: $0) } }
            let automatic = anchored && !overlaps ? 1 : matches.count == 1 ? 2 : overlaps ? 0 : 1
            plan.automatic[key] = "Auto · " + (plan.options[key]?[automatic] ?? "")
            let index = choices.placement[key] ?? automatic
            var chosen: DoorMatch?
            if matches.indices.contains(index-2) {
                let match = matches[index-2]
                rooms = rooms.map(match.placed)
                chosen = match
                let delta = LengthFormatter.string(match.difference, units: original.units)
                plan.matchDetails[key] = match.difference < 0.001
                    ? "Door widths match. The two openings will be linked."
                    : "Door widths differ by \(delta). The existing doorway’s size and style will be used."
            } else if index == 0 || index > 1 {
                if let b = placed.worldBounds, let first = rooms.compactMap(\.worldBounds).first {
                    let box = rooms.compactMap(\.worldBounds).reduce(first) { $0.union($1) }
                    let delta = Point2(b.max.x-box.min.x+0.6, b.min.y-box.min.y)
                    for i in rooms.indices { rooms[i].origin = rooms[i].origin + delta }
                }
            }
            if matches.count > 1 && choices.placement[key] == nil {
                plan.warnings.append("\(rooms[0].name) has several possible door matches. Compare the placements before choosing one.")
            }
            plan.project.floors[floor].rooms += rooms
            plan.highlights.formUnion(rooms.map(\.id))
            if let chosen { plan.project.linkMatchedDoors(chosen) }
        }
        for r in incoming {
            if let parent = choices.parents[r.id], parent != r.id, choices.parents[parent] == nil {
                plan.project.setParent(ofRoom: r.id, to: parent)
            }
        }
        let result = plan.project.floors[floor]
        let shared = result.sharedWalls()
        for r in result.rooms where incoming.contains(where: { $0.id == r.id }) {
            if r.suggestedScanName == "Closet" || r.name.localizedCaseInsensitiveContains("closet") {
                let candidates = result.rooms.filter { host in
                    host.id != r.id && !host.isCloset && host.area > r.area &&
                    (polygonContains(host.floorPolygon,host.toLocal(r.toWorld(r.centroid))) ||
                     shared.contains { Set([$0.a.roomID,$0.b.roomID]) == Set([r.id,host.id]) })
                }
                if candidates.count == 1 { plan.suggestedParents[r.id] = candidates[0].id }
            }
            for other in result.rooms where other.id != r.id && other.id != r.parentRoomID && other.parentRoomID != r.id {
                if r.overlapsFloor(of: other) {
                    plan.warnings.append("\(r.name) overlaps \(other.name). Try another door or place it beside the house.")
                }
            }
            if r.crossesItself || !r.hasClosedPerimeter { plan.warnings.append("Rescan the gaps or crossed corners in \(r.name).") }
            for wall in r.walls {
                let passages = wall.openings.filter { $0.kind != .window && !$0.isNiche }
                let neighbors = shared.filter { $0.a.wallID == wall.id || $0.b.wallID == wall.id }
                if !passages.isEmpty && neighbors.isEmpty {
                    plan.highlights.insert(wall.id)
                    plan.warnings.append("\(r.name) has an unmatched doorway. Check whether it leads outside or into an unscanned room.")
                }
                if wall.length < 0.15 || wall.openings.contains(where: { $0.height+$0.sill > wall.height+0.02 || $0.width > wall.length }) {
                    plan.highlights.insert(wall.id)
                    plan.warnings.append("Verify the short wall or oversized opening in \(r.name).")
                }
                for pair in neighbors {
                    let id = pair.a.wallID == wall.id ? pair.b.wallID : pair.a.wallID
                    if let adjacent = plan.project.wall(id), let loc = plan.project.wallLocation(id) {
                        let neighbor = plan.project.floors[loc.path.floor].rooms[loc.path.room]
                        for passage in passages where passage.linkedOpeningID == nil {
                            let center = r.toWorld(wall.point(at: passage.offset))
                            if adjacent.openings.contains(where: { op in
                                let p = neighbor.toWorld(adjacent.point(at: op.offset))
                                return op.kind != .window && p.distance(to: center) < 0.4 && abs(passage.width - op.width) > 0.05
                            }) {
                                plan.highlights.insert(passage.id)
                                plan.warnings.append("Check the doorway between \(r.name) and \(neighbor.name). Its widths differ by more than 5 cm.")
                            }
                        }
                    }
                    if let adjacent = plan.project.wall(id), abs(wall.height-adjacent.height) > 0.15 {
                        plan.highlights.formUnion([id,wall.id])
                        plan.warnings.append("Shared wall heights disagree by more than 15 cm in \(r.name). Check both sides.")
                    }
                }
            }
        }
        plan.changed = plan.project != original
        plan.warnings = Array(Set(plan.warnings)).sorted()
        return plan
    }
}

struct ScanReviewSheet: View {
    @ObservedObject var model: EditorModel
    let review: ScanReview
    @State private var choices: ScanReview.Choices
    @State private var before = false

    init(model: EditorModel, review: ScanReview) {
        self.model = model
        self.review = review
        _choices = State(initialValue: review.initial)
    }

    var body: some View {
        let plan = review.proposal(choices)
        VStack(alignment: .leading, spacing: 12) {
            Text(review.updating ? "Review scan changes" : "Place scanned rooms").font(.title2.bold())
            Text("\(review.bundle.name)  ·  \(review.original.floors[review.floor].name)").foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 16) {
                VStack {
                    Picker("Plan", selection: $before) {
                        Text("Before").tag(true)
                        Text("Preview").tag(false)
                    }.pickerStyle(.segmented).labelsHidden()
                    Canvas { context, size in
                        let scope = plan.project.scope(forFloor: review.floor)
                        let project = before ? review.original : plan.project
                        let box = plan.project.bounds(of: scope)?.bounds ?? Bounds2(min: .zero, max: Point2(1,1))
                        let scale = min(size.width/(box.width+1),size.height/(box.height+1))
                        let transform = PlanTransform(scale: scale, offset: CGPoint(x: size.width/2-box.center.x*scale, y: size.height/2-box.center.y*scale))
                        var options = PlanOptions()
                        options.scope = scope
                        options.units = project.units
                        options.showWallLengths = false
                        options.selection = before ? choices.selected : plan.highlights
                        context.withCGContext { cg in
                            PlanRenderer(project: project, textures: model.document.textures).draw(in: cg, transform: transform,
                                options: options, visible: CGRect(origin: .zero, size: size))
                        }
                    }.background(Color.white).clipShape(RoundedRectangle(cornerRadius: 10))
                    Text("Blue marks new rooms, selected changes and surfaces to check.").font(.caption).foregroundStyle(.secondary)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if !review.updating && review.incoming.count == 1 && !review.original.floors[review.floor].rooms.isEmpty {
                            Picker("Use scan", selection: Binding(get: { choices.comparing }, set: { target in
                                choices = review.initial
                                choices.comparing = target
                                if target != nil { choices.selected = [] }
                            })) {
                                Text("Add as a room").tag(UUID?.none)
                                ForEach(review.original.floors[review.floor].rooms) {
                                    Text("Compare furniture · \($0.name)").tag(Optional($0.id))
                                }
                            }
                            if choices.comparing != nil {
                                Picker("Turn scan", selection: Binding(get: { choices.turns }, set: { choices.turns = $0; choices.selected = [] })) {
                                    ForEach(0..<4) { Text("\($0 * 90)°").tag($0) }
                                }.pickerStyle(.segmented)
                                Text("Furniture only. Choose changes to preview them.").font(.caption)
                            }
                        }
                        if !review.groups.isEmpty && choices.comparing == nil {
                            Toggle("Clean up new walls and openings", isOn: $choices.cleanup)
                            Text("Join straight fragments, remove duplicate openings and square nearly rectangular corners. Curved scans are skipped.").font(.caption).foregroundStyle(.secondary)
                            forGroups(plan)
                        }
                        if !plan.edits.isEmpty {
                            Divider()
                            Text("Changes to apply").font(.headline)
                            ForEach(plan.edits) { change in
                                Toggle(change.title, isOn: membership($choices.selected, change.id))
                            }
                            Text("Existing finishes stay in place. Unchecked changes are skipped for this scan version.").font(.caption).foregroundStyle(.secondary)
                        }
                        if !plan.warnings.isEmpty {
                            Divider()
                            Label("Worth checking", systemImage: "exclamationmark.triangle").font(.headline)
                            ForEach(plan.warnings, id: \.self) { Text($0).font(.callout) }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 8)
                }.frame(width: 322)
            }
            Divider()
            HStack {
                Text("Applied as one undoable edit").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { model.scanReview = nil }.keyboardShortcut(.cancelAction)
                Button(review.updating || choices.comparing != nil ? "Apply Changes" : "Import") { model.commitScan(review, choices: choices) }
                    .keyboardShortcut(.defaultAction).disabled(!plan.changed)
            }
        }.padding(20).frame(width: 858, height: 552).background(Color(nsColor: .windowBackgroundColor))
    }

    private func membership(_ set: Binding<Set<UUID>>, _ id: UUID) -> Binding<Bool> {
        Binding(get: { set.wrappedValue.contains(id) }, set: { selected in
            if selected { set.wrappedValue.insert(id) } else { set.wrappedValue.remove(id) }
        })
    }

    private func forGroups(_ plan: ScanReview.Proposal) -> some View {
        ForEach(review.groups, id: \.first?.id) { group in
            let key = group[0].id
            Divider()
            Text(group.map(\.name).joined(separator: " + ")).font(.headline)
            Picker("Placement", selection: Binding(get: { choices.placement[key] ?? -1 }, set: { value in
                choices.placement[key] = value == -1 ? nil : value
            })) {
                Text(plan.automatic[key] ?? "Automatic").tag(-1)
                ForEach(Array((plan.options[key] ?? []).enumerated()), id: \.offset) { index, label in
                    Text(label).tag(index)
                }
            }.labelsHidden()
            if let detail = plan.matchDetails[key] {
                Label(detail, systemImage: "link").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(group) { room in
                if let suggestion = room.suggestedScanName, suggestion != room.name {
                    Toggle("Name \(room.name) “\(suggestion)”", isOn: membership($choices.names, room.id))
                }
                if room.suggestedScanName == "Closet" || room.name.localizedCaseInsensitiveContains("closet") {
                    let candidates = plan.project.floors[review.floor].rooms.filter { $0.id != room.id && !$0.isCloset }
                    if !candidates.isEmpty {
                        Picker("\(room.name) belongs to", selection: Binding(get: { choices.parents[room.id] }, set: { choices.parents[room.id] = $0 })) {
                            Text("Separate room").tag(UUID?.none)
                            ForEach(candidates) { candidate in
                                Text(candidate.name + (plan.suggestedParents[room.id] == candidate.id ? " (suggested)" : "")).tag(Optional(candidate.id))
                            }
                        }
                    }
                }
            }
        }
    }
}

struct HouseCleanupSheet: View {
    @ObservedObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var options = CleanupOptions()
    @State private var before = false

    var body: some View {
        let source = model.project
        let index = model.floorIndex
        let preview = source.cleanupPreview(floor: index, options: options)
        let shown = before ? source : preview.project
        let scope = source.scope(forFloor: index)
        VStack(alignment: .leading, spacing: 16) {
            Text("Clean Up Floor · \(source.floors[index].name)").font(.title2.bold())
            HStack(alignment: .top, spacing: 20) {
                VStack {
                    Picker("Compare", selection: $before) {
                        Text("Before").tag(true)
                        Text("After").tag(false)
                    }.labelsHidden().pickerStyle(.segmented)
                    Canvas { context, size in
                        guard let box = source.bounds(of: scope)?.bounds else { return }
                        let scale = min(size.width / (box.width + 1), size.height / (box.height + 1))
                        let t = PlanTransform(scale: scale, offset: CGPoint(x: size.width/2-box.center.x*scale,
                                                                          y: size.height/2-box.center.y*scale))
                        var plan = PlanOptions()
                        plan.scope = scope
                        plan.units = shown.units
                        plan.showDevices = false
                        plan.showGrid = false
                        plan.showFurniture = false
                        plan.showZones = false
                        plan.selection = preview.highlights
                        context.withCGContext { cg in
                            PlanRenderer(project: shown).draw(in: cg, transform: t, options: plan,
                                                              visible: CGRect(origin: .zero, size: size))
                        }
                    }.background(.white).clipShape(RoundedRectangle(cornerRadius: 12))
                    Text("Blue outlines mark rooms that would change.").font(.caption)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle("Merge duplicate walls and openings", isOn: $options.duplicates)
                        Toggle("Join corners under 6 cm apart", isOn: $options.gaps)
                        Toggle("Straighten near-square outlines", isOn: $options.straighten)
                        Toggle("Align nearby rooms", isOn: $options.align)
                        Divider()
                        Text(preview.changes.isEmpty ? "No changes to apply" : "Proposed changes").font(.headline)
                        ForEach(preview.changes.indices, id: \.self) { Text(preview.changes[$0]) }
                        if !preview.protectedRooms.isEmpty {
                            Divider()
                            Text("Left unchanged").font(.headline)
                            Text(preview.protectedRooms.joined(separator: ", "))
                            Text("Protected geometry, closets, linked openings and unresolved outlines need manual review.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(width: 278)
            }
            HStack {
                Text("One Undo restores the original floor.").foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply Cleanup") {
                    model.edit("Clean Up Floor") { $0.floors[index] = preview.project.floors[index] }
                    if case .wall(let id) = model.selection, model.project.wall(id) == nil { model.select(nil) }
                    if case .opening(let id) = model.selection, model.project.opening(id) == nil { model.select(nil) }
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(preview.changes.isEmpty)
            }
        }.padding(20).frame(width: 900, height: 590)
    }
}
