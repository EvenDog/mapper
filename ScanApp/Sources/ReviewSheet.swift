// ReviewSheet.swift
// Shown after each room is scanned: what RoomPlan found, anything it was unsure about, a
// top-down preview, and a place to name the room before saving it — or to throw it away and rescan.

import MapperCore
import SwiftUI

struct ReviewSheet: View {
    enum Decision {
        case save(ScanRoom, scanAnother: Bool)
        case discardAndRescan
    }

    @EnvironmentObject private var store: ScanStore
    @AppStorage("metric") private var metric = defaultMetric
    let simulated: Bool
    let room: ScanRoom
    let onDecision: (Decision) -> Void
    @State private var confirming = false
    @State private var name: String

    init(room: ScanRoom, suggestedName: String, simulated: Bool = false, onDecision: @escaping (Decision) -> Void) {
        self.simulated = simulated
        self.room = room
        self.onDecision = onDecision
        _name = State(initialValue: suggestedName)
    }

    /// The scanned room run through the real importer, so the numbers here match what the Mac will get.
    private var imported: (room: Room, report: ScanImportReport, project: HouseProject) {
        var report = ScanImportReport()
        let converted = ScanImporter.room(from: room, report: &report)
        var project = HouseProject(name: room.name)
        project.floors[0].rooms = [converted]
        return (converted, report, project)
    }

    var body: some View {
        let result = imported
        let units: UnitSystem = metric ? .metric : .imperial
        NavigationStack {
            Form {
                Section("Room name") {
                    TextField("Name", text: $name)
                }
                Section("What was captured") {
                    PlanPreview(project: result.project, highlights: result.report.lowConfidenceIDs)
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
                        Button("Save & Scan Next Room") { save(scanAnother: true) }
                            .buttonStyle(.borderedProminent).controlSize(.large)
                    }
                    HStack {
                        Button("Save & Finish") { save(scanAnother: false) }.buttonStyle(.bordered)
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

    private func save(scanAnother: Bool) {
        var saved = room
        saved.name = name.trimmingCharacters(in: .whitespaces).isEmpty ? "Room" : name.trimmingCharacters(in: .whitespaces)
        onDecision(.save(saved, scanAnother: scanAnother))
    }
}
