// ReviewSheet.swift
// Shown after each room is scanned: what RoomPlan found, anything it was unsure about, a
// top-down preview, and a place to name the room before saving it — or to throw it away and rescan.

import MapperCore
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
    let room: ScanRoom
    let onDecision: (Decision) -> Void
    /// Names already used in this house, so a tapped room type becomes "Bedroom 2" rather than a second "Bedroom".
    let existingNames: Set<String>
    /// The one-tap room names offered under the name field.
    private static let roomTypes = ["Living Room", "Kitchen", "Bedroom", "Bathroom", "Dining Room", "Hallway", "Office", "Laundry", "Closet", "Garage"]
    @State private var confirming = false
    @State private var name: String

    init(room: ScanRoom, suggestedName: String, existingNames: [String] = [], simulated: Bool = false, onDecision: @escaping (Decision) -> Void) {
        self.existingNames = Set(existingNames)
        self.simulated = simulated
        self.room = room
        self.onDecision = onDecision
        _name = State(initialValue: suggestedName)
    }

    /// The scanned room run through the real importer, so the numbers here match what the Mac will get.
    private var imported: (room: Room, report: ScanImportReport, project: HouseProject) {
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
        let units: UnitSystem = metric ? .metric : .imperial
        NavigationStack {
            Form {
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
                Section("What was captured") {
                    PlanPreview(project: result.project, highlights: result.report.lowConfidenceIDs, showDevices: true)
                        .frame(height: 240)
                        .listRowInsets(EdgeInsets())
                    if result.room.hasClosedPerimeter {
                        Label("Room outline closes", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Label("Check for gaps in the walls. The floor area is an estimate.", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                    if !result.report.lowConfidenceIDs.isEmpty {
                        Label("Check the blue highlights against the room before saving.", systemImage: "exclamationmark.triangle")
                            .font(.callout).foregroundStyle(.orange)
                    }
                    NavigationLink {
                        ScanInspector(project: result.project, highlights: result.report.lowConfidenceIDs)
                    } label: {
                        Text("Explore in 2D and 3D")
                    }.accessibilityIdentifier("ReviewInspector")
                    LabeledContent("Walls", value: "\(result.room.walls.count)")
                    LabeledContent("Doors", value: "\(count(.door))")
                    LabeledContent("Windows", value: "\(count(.window))")
                    LabeledContent("Open doorways", value: "\(count(.opening))")
                    LabeledContent("Furniture & appliances", value: "\(room.objects.count)")
                    if let devices = room.devices, !devices.isEmpty {
                        LabeledContent("Devices marked", value: "\(devices.count)")
                    }
                    LabeledContent("Floor area", value: LengthFormatter.area(result.room.area, units: units))
                }
                let lowConfidence = room.surfaces.filter { $0.confidence == .low }.count + room.objects.filter { $0.confidence == .low }.count
                if !result.report.notes.isEmpty || lowConfidence > 0 {
                    Section("Worth checking") {
                        if lowConfidence > 0 {
                            Label("Low confidence in \(lowConfidence) \(lowConfidence == 1 ? "item" : "items"). Rescan if the preview looks wrong, or correct it on the Mac.", systemImage: "exclamationmark.triangle")
                        }
                        ForEach(Array(Set(result.report.notes)).sorted(), id: \.self) { Label($0, systemImage: "info.circle") }
                    }
                    .font(.callout)
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack {
                    if !simulated {
                        Button("Save & Scan Next Room") { save(then: .scanNextRoom) }
                            .buttonStyle(.borderedProminent).controlSize(.large)
                    }
                    Button { save(then: .sendToMac) } label: { Label("Save & Send to Mac", systemImage: "laptopcomputer.and.arrow.down") }
                        .buttonStyle(.bordered).controlSize(.large)
                    HStack {
                        Button("Save & Finish") { save(then: .finish) }.buttonStyle(.bordered)
                        Button(simulated ? "Discard" : "Rescan", role: .destructive) { confirming = true }
                    }
                }.padding().frame(maxWidth: .infinity).background(.bar)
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
        for i in (saved.devices ?? []).indices {
            guard let kind = saved.devices?[i].kind, saved.devices?[i].name == kind.label else { continue }
            countByKind[kind, default: 0] += 1
            let number = countByKind[kind]!
            saved.devices?[i].name = "\(saved.name) \(kind.label)" + (number == 1 ? "" : " \(number)")
        }
        onDecision(.save(saved, then: next))
    }
}
