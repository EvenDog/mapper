// ReviewSheet.swift
// Shown after each room is scanned: what RoomPlan found, anything it was unsure about, a
// top-down preview, and a place to name the room before saving it — or to throw it away and rescan.

import MapperCore
import MapperRender
import SwiftUI

struct ReviewSheet: View {
    enum Decision {
        case save(ScanRoom, then: AfterSave)
        case discardAndRescan
    }

    /// What should happen once the room has been saved.
    enum AfterSave {
        case scanNextRoom
        case finish
        case sendToMac      // finish, then open the Send to Mac sheet straight away
    }

    @EnvironmentObject private var store: ScanStore
    @AppStorage("metric") private var metric = defaultMetric
    let simulated: Bool
    let capture: ScanRoom
    let original: ScanRoom?
    @State private var degrees = 0.0
    /// Scanned objects switched off in "Furniture found", and kinds changed there (see FoundFurniture.swift).
    @State private var removedObjects: Set<UUID>
    @State private var objectKinds: [UUID: String] = [:]
    private var room: ScanRoom {
        let reviewed = capture.keepingFurniture(except: removedObjects, kinds: objectKinds)
        return original?.replacingCapture(with: reviewed, turn: degrees * .pi / 180) ?? reviewed
    }
    let onDecision: (Decision) -> Void
    /// Names already used in this house, so a tapped room type becomes "Bedroom 2" rather than a second "Bedroom".
    let existingNames: Set<String>
    /// The one-tap room names offered under the name field.
    private static let roomTypes = ["Living Room", "Kitchen", "Bedroom", "Bathroom", "Dining Room", "Hallway", "Office", "Laundry", "Closet", "Garage"]
    @State private var threeD = false
    @State private var confirming = false
    @State private var name: String

    init(room: ScanRoom, suggestedName: String, existingNames: [String] = [], simulated: Bool = false, original: ScanRoom? = nil, onDecision: @escaping (Decision) -> Void) {
        self.existingNames = Set(existingNames)
        self.simulated = simulated
        self.capture = room
        self.original = original
        self.onDecision = onDecision
        _name = State(initialValue: original?.name ?? suggestedName)
        // Anything that looks like clutter starts switched off; the list lets the user switch it back on.
        _removedObjects = State(initialValue: Set(room.objects.filter { $0.clutterReason != nil }.map(\.id)))
    }

    /// The scanned room run through the real importer, so the numbers here match what the Mac will get.
    private var imported: (room: Room, report: ScanImportReport, project: HouseProject) {
        let room = self.room
        var report = ScanImportReport()
        var converted = ScanImporter.room(from: room, report: &report)
        // Show the name as typed (or picked) so far, so the label on the preview keeps up with the name field.
        let typed = name.trimmingCharacters(in: .whitespaces)
        if !typed.isEmpty { converted.name = typed }
        var project = HouseProject(name: room.name)
        project.floors[0].rooms = [converted]
        project.devices = ScanImporter.devices(from: room, placedIn: converted, preservingIDs: true)
        return (converted, report, project)
    }

    var body: some View {
        let result = imported
        let room = self.room
        let issues = result.room.scanIssues(uncertain: result.report.lowConfidenceIDs)
        let units: UnitSystem = metric ? .metric : .imperial
        NavigationStack {
            Form {
                if let original {
                    Section("Rescan · \(original.name)") {
                        Text("Check the orientation against the original plan. Existing markers stay in place. The old capture will be saved in Scan History.")
                        PlanPreview(project: original.previewProject, showWallLengths: false, showDevices: true)
                            .frame(height: 110).accessibilityLabel("Original plan")
                        Stepper("Rotate new scan · \(Int(degrees))°", value: $degrees, step: 1)
                        HStack {
                            Button("⟲ 90°") { degrees -= 90 }
                            Button("Reset") { degrees = 0 }
                            Button("⟳ 90°") { degrees += 90 }
                        }.buttonStyle(.bordered)
                    }
                } else {
                    Section("Room name") {
                        TextField("Name", text: $name)
                        // A sideways-scrolling row of room types: tap one instead of typing.
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack {
                                ForEach(Self.roomTypes, id: \.self) { type in
                                    Button(type) { name = uniqueName(type) }.buttonStyle(.bordered)
                                }
                            }
                        }
                    }
                }
                Section("What was captured") {
                    VStack(spacing: 8) {
                        Picker("Room preview", selection: $threeD) {
                            Text("Plan").tag(false)
                            Text("3D").tag(true)
                        }.pickerStyle(.segmented).frame(maxWidth: 200)
                        if threeD {
                            GeometryReader { geo in
                                ModelPreview(project: result.project, size: geo.size)
                            }.frame(height: 190).clipShape(RoundedRectangle(cornerRadius: 14))
                        } else {
                            PlanPreview(project: result.project, highlights: Set(issues.map(\.highlight)), showDevices: true)
                                .frame(height: 190).clipShape(RoundedRectangle(cornerRadius: 14))
                        }
                        HStack {
                            Label(LengthFormatter.area(result.room.area, units: units), systemImage: "square.dashed")
                            Spacer()
                            Text("\(result.room.walls.count) walls")
                            Spacer()
                            Text("\(room.objects.count) objects")
                        }.font(.subheadline.weight(.medium)).monospacedDigit()
                    }
                    NavigationLink {
                        ScanInspector(project: result.project, highlights: Set(issues.map(\.highlight)))
                    } label: {
                        Text("Explore in 2D and 3D")
                    }.accessibilityIdentifier("ReviewInspector")
                    let quality = room.quality(of: result.room)
                    VStack(alignment: .leading, spacing: 6) {
                        LabeledContent("Scan quality", value: "\(quality.rating) · \(quality.score)/100")
                            .font(.subheadline.bold())
                        ProgressView(value: Double(quality.score), total: 100)
                            .tint(quality.score >= 90 ? .green : .orange)
                        ForEach(quality.advice, id: \.self) { Text($0).font(.callout) }
                        Text("Based on the outline and detection confidence. Check measurements before relying on them.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if !result.room.hasClosedPerimeter {
                        Label("Floor area is an estimate.", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                    if !result.report.lowConfidenceIDs.isEmpty {
                        Label("Check the blue highlights in Plan before saving.", systemImage: "exclamationmark.triangle")
                            .font(.callout).foregroundStyle(.orange)
                    }
                    DisclosureGroup("Capture details") {
                        LabeledContent("Doors", value: "\(count(.door))")
                        LabeledContent("Windows", value: "\(count(.window))")
                        LabeledContent("Open doorways", value: "\(count(.opening))")
                        LabeledContent("Furniture & appliances", value: "\(room.objects.count)")
                        LabeledContent("Devices marked", value: "\(room.devices?.count ?? 0)")
                    }
                }
                if !capture.objects.isEmpty {
                    FoundFurnitureSection(objects: capture.objects, removed: $removedObjects, kinds: $objectKinds, units: units)
                }
                if !issues.isEmpty {
                    Section("Review issues (\(issues.count))") {
                        ForEach(issues.indices, id: \.self) { index in
                            let issue = issues[index]
                            NavigationLink {
                                IssueDetail(project: result.project, issue: issue)
                            } label: {
                                Label("\(index + 1). \(issue.title)", systemImage: "scope")
                            }.accessibilityIdentifier("ScanIssue-\(index)")
                        }
                    }
                }
                let notes = Set(result.report.notes.filter { !$0.contains("low confidence") }).sorted()
                if !notes.isEmpty {
                    Section("Capture notes") {
                        ForEach(notes, id: \.self) { Label($0, systemImage: "info.circle") }
                    }.font(.callout)
                }
            }
            .scrollContentBackground(.hidden).background(ScanBackdrop())
            .safeAreaInset(edge: .bottom) {
                VStack {
                    if original != nil {
                        Button("Replace Room") { save(then: .finish) }.buttonStyle(.borderedProminent).controlSize(.large)
                    } else if !simulated {
                        Button("Save & Scan Next Room") { save(then: .scanNextRoom) }
                            .buttonStyle(.borderedProminent).controlSize(.large)
                    }
                    if original == nil {
                        Button { save(then: .sendToMac) } label: { Label("Save & Send to Mac", systemImage: "laptopcomputer.and.arrow.down") }
                            .buttonStyle(.bordered).controlSize(.large)
                    }
                    HStack {
                        if original == nil { Button("Save & Finish") { save(then: .finish) }.buttonStyle(.bordered) }
                        Button(simulated ? "Discard" : "Rescan", role: .destructive) { confirming = true }
                    }
                }.buttonBorderShape(.capsule).padding(12).frame(maxWidth: .infinity).background(.ultraThinMaterial)
            }
            .alert("Discard this room?", isPresented: $confirming) {
                Button("Discard", role: .destructive) { onDecision(.discardAndRescan) }
                Button("Cancel", role: .cancel) {}
            }
            .scanErrors(store)
            .navigationTitle("Review Room")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func count(_ category: ScanSurfaceCategory) -> Int { room.surfaces.filter { $0.category == category }.count }

    /// "Bedroom" → "Bedroom 2" if this house already has a Bedroom.
    private func uniqueName(_ base: String) -> String {
        guard existingNames.contains(base) else { return base }
        var number = 2
        while existingNames.contains("\(base) \(number)") { number += 1 }
        return "\(base) \(number)"
    }

    private func save(then next: AfterSave) {
        var saved = room
        saved.name = name.trimmingCharacters(in: .whitespaces).isEmpty ? "Room" : name.trimmingCharacters(in: .whitespaces)
        // Devices marked while scanning only know their kind so far. Now the room has a name, call them
        // "Kitchen Switch", numbering them ("Kitchen Switch 2") when there are several of one kind.
        var countByKind: [DeviceKind: Int] = [:]
        let retained = Set(original?.devices?.map(\.id) ?? [])
        for i in (saved.devices ?? []).indices {
            if let id = saved.devices?[i].id, retained.contains(id) { continue }
            guard let kind = saved.devices?[i].kind, saved.devices?[i].name == kind.label else { continue }
            countByKind[kind, default: 0] += 1
            let number = countByKind[kind]!
            saved.devices?[i].name = "\(saved.name) \(kind.label)" + (number == 1 ? "" : " \(number)")
        }
        onDecision(.save(saved, then: next))
    }
}

private struct IssueDetail: View {
    let project: HouseProject
    let issue: ScanIssue
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 16) {
            Text(issue.advice).frame(maxWidth: .infinity, alignment: .leading)
            GeometryReader { geo in
                let scale = min(geo.size.width, geo.size.height) / issue.span
                let viewport = PlanTransform(scale: scale, offset: CGPoint(
                    x: geo.size.width / 2 - issue.center.x * scale,
                    y: geo.size.height / 2 - issue.center.y * scale))
                PlanPreview(project: project, highlights: [issue.highlight], viewport: viewport, showRoomLabels: false)
                    .overlay { Circle().stroke(.orange, lineWidth: 3).frame(width: 42, height: 42) }
                    .clipShape(RoundedRectangle(cornerRadius: 16))
            }
            PlanPreview(project: project, showWallLengths: false, highlights: [issue.highlight], showRoomLabels: false)
                .frame(height: 135).clipShape(RoundedRectangle(cornerRadius: 12))
            Text("If the capture looks wrong, rescan before leaving the room.").font(.callout).foregroundStyle(.secondary)
            Button("Back to Review") { dismiss() }.buttonStyle(.borderedProminent)
        }.padding().navigationTitle(issue.title).navigationBarTitleDisplayMode(.inline)
    }
}
