import MapperCore
import RoomPlan
import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var store: ScanStore
    @State private var newName = ""
    @State private var askingForName = false
    @State private var editing: UUID?
    @State private var deleting: ScanBundle?
    @State private var path: UUID?
    @State private var archived = false
    @AppStorage("archivedScans") private var archive = ""

    private var archiveIDs: Set<String> { Set(archive.components(separatedBy: ",").filter { !$0.isEmpty }) }

    private func setArchived(_ id: UUID, _ value: Bool) {
        var ids = archiveIDs
        if value { ids.insert(id.uuidString) } else { ids.remove(id.uuidString) }
        archive = ids.sorted().joined(separator: ",")
    }

    var body: some View {
        let scans = store.scans.filter { archiveIDs.contains($0.id.uuidString) == archived }
        List {
            if !archiveIDs.isEmpty {
                Picker("Collection", selection: $archived) {
                    Text("Active").tag(false)
                    Text("Archived").tag(true)
                }.pickerStyle(.segmented).listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            }
            if !RoomCaptureSession.isSupported {
                Label("This device can’t scan rooms without LiDAR. Try a simulated room to explore the tools.", systemImage: "viewfinder")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if scans.isEmpty {
                ContentUnavailableView(archived ? "No archived scans" : "Map your home",
                    systemImage: "house.lodge",
                    description: Text(archived ? "Archive a house from its menu." : "Create a house, scan one room at a time, then share your plan with Mapper on your Mac."))
                    .listRowBackground(Color.clear)
            }
            ForEach(scans) { scan in
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        let project = scan.previewProject
                        Button { path = scan.id } label: {
                            VStack(alignment: .leading, spacing: 10) {
                                if !scan.rooms.isEmpty {
                                    PlanPreview(project: project, showWallLengths: false)
                                        .frame(height: 144).clipShape(RoundedRectangle(cornerRadius: 14))
                                        .accessibilityHidden(true)
                                }
                                Text(scan.name).font(.title3.bold())
                                Text(summary(project)).font(.subheadline).foregroundStyle(.secondary)
                            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel(scan.name)
                        HStack {
                            Text("Edited \(store.modified[scan.id] ?? scan.createdAt, style: .relative) ago")
                                .font(.caption).foregroundStyle(.secondary)
                            Spacer()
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
                    }.padding(.top, 6)
                }
            }
        }
        .navigationTitle("Mapper Scan")
        .safeAreaInset(edge: .bottom) {
            Button { editing = nil; newName = ""; askingForName = true } label: {
                Label("New House Scan", systemImage: "plus.viewfinder").frame(maxWidth: .infinity)
            }.buttonStyle(.borderedProminent).controlSize(.large).padding().background(.bar)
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

    @AppStorage("metric") private var metric = defaultMetric
    private func summary(_ project: HouseProject) -> String {
        let rooms = project.allRooms
        if rooms.isEmpty { return "Ready for your first room" }
        let area = LengthFormatter.area(rooms.reduce(0) { $0 + $1.area }, units: metric ? .metric : .imperial)
        return "\(rooms.count) \(rooms.count == 1 ? "room" : "rooms") · \(area) total"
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
