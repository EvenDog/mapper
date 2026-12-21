import SwiftUI
import MapperCore

extension LightingScene {
    static let palette: [(String, Color)] = [("Amber", .orange), ("Blue", .blue), ("Purple", .purple),
                                             ("Pink", .pink), ("Mint", .mint), ("Indigo", .indigo)]
    var accent: Color { Self.palette.first { $0.0 == tint }?.1 ?? .accentColor }
    var summary: String {
        guard let preset else { return lights.count == 1 ? "1 light" : "\(lights.count) lights" }
        if !preset.on { return "Off · room or floor" }
        if preset.percent == nil && preset.kelvin == nil && preset.rgb == nil { return "On · dimmable lights" }
        return [preset.percent.map { "\($0)%" }, preset.kelvin.map { "\($0) K" }, preset.rgb == nil ? nil : "Color"]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

extension Color {
    init(sceneRGB: [Int]) {
        guard sceneRGB.count == 3 else { self = .white; return }
        self.init(red: Double(sceneRGB[0]) / 255, green: Double(sceneRGB[1]) / 255, blue: Double(sceneRGB[2]) / 255)
    }
}

struct SceneShortcuts: View {
    @ObservedObject var model: EditorModel
    @ObservedObject var document: HouseDocument
    @EnvironmentObject private var store: HomeAssistantStore
    let compact: Bool

    var body: some View {
        HStack(spacing: 10) {
            if let scene = model.previewScene {
                Label("Preview · " + scene.name, systemImage: "eye").lineLimit(1)
                if store.live && document.project.sceneList.contains(scene) {
                    Button("Review…") { model.previewScene = nil; model.reviewScene = scene }
                }
                Button("End") { model.previewScene = nil }.fontWeight(.bold)
            } else {
                if store.streaming {
                    Label(store.live ? "Live" : "Reconnecting", systemImage: store.live ? "wave.3.right" : "wifi.slash")
                        .help(store.statusMessage)
                    Divider().frame(height: 14)
                }
                Button { model.openBrowser(.scenes) } label: { Label("Scenes", systemImage: "film.stack") }
                let pins = document.project.sceneList.filter(\.pinned)
                if !pins.isEmpty {
                    Divider().frame(height: 14)
                    ForEach(pins.prefix(compact ? 2 : 5)) { scene in
                        Button { model.preview(scene) } label: {
                            Image(systemName: scene.symbol).foregroundStyle(scene.accent).frame(width: 18)
                        }.help("Preview " + scene.name).accessibilityLabel("Preview " + scene.name)
                    }
                    if pins.count > (compact ? 2 : 5) {
                        Menu {
                            ForEach(pins) { scene in
                                Button(scene.name) { model.preview(scene) }
                            }
                        } label: { Image(systemName: "ellipsis") }.menuIndicator(.hidden).fixedSize()
                    }
                }
            }
        }.buttonStyle(.plain).font(.caption.weight(.medium))
            .padding(.horizontal, 12).padding(.vertical, 7).background(.regularMaterial, in: Capsule())
    }
}

struct SceneManager: View {
    @ObservedObject var model: EditorModel
    @ObservedObject var document: HouseDocument
    @EnvironmentObject private var store: HomeAssistantStore
    let search: String
    @State private var draft: LightingScene?
    @State private var deleting: LightingScene?
    @State private var importing = false
    @State private var problem: String?

    private var sources: [HAEntity] {
        store.states.values.filter { $0.domain == "scene" && $0.attributes.configID != nil }.sorted { $0.name < $1.name }
    }

    var body: some View {
        VStack(spacing: 0) {
            LiveStatus().padding(10)
            Divider()
            ScrollView {
                LazyVStack(spacing: 9) {
                    let scenes = document.project.sceneList.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
                    if scenes.isEmpty { Text(search.isEmpty ? "Create your first scene." : "No matching scenes").foregroundStyle(.secondary).padding() }
                    ForEach(scenes) { scene in card(scene) }
                }.padding(10)
            }
            Divider()
            HStack {
                Button { draft = LightingScene(name: "New Scene") } label: {
                    Label("New Scene", systemImage: "plus")
                }.buttonStyle(.borderedProminent)
                Spacer()
                if importing { ProgressView().controlSize(.small) }
                Menu {
                    Button("Capture Live Lights…") {
                        do { draft = try LightingScene.captured(store.states, name: "Captured Lights", devices: document.project.devices) }
                        catch { problem = error.localizedDescription }
                    }.disabled(!store.live)
                    Menu("Import from Home Assistant") {
                        if sources.isEmpty { Text("No editable scenes available") }
                        ForEach(sources) { source in
                            Button(source.name) {
                                importing = true
                                Task {
                                    defer { importing = false }
                                    do { draft = try await store.importScene(source, devices: document.project.devices) }
                                    catch { problem = error.localizedDescription }
                                }
                            }
                        }
                    }
                    Menu("Restore Preset") {
                        ForEach([LightingScene.movie, .relax, .off]) { scene in
                            Button(scene.name) { draft = scene }
                        }
                    }
                } label: { Image(systemName: "ellipsis.circle") }
                .fixedSize().disabled(importing).help("Capture, import or restore scenes")
            }.padding(10)
        }
        .sheet(item: $draft) { scene in
            SceneEditor(scene: scene, project: document.project) { model.saveScene($0) }
        }
        .alert("Delete scene?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { scene in
            Button("Delete", role: .destructive) {
                model.previewScene = nil
                model.edit("Delete Lighting Scene") { $0.lightingScenes = $0.sceneList.filter { $0.id != scene.id } }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Remove “\($0.name)” from this project?") }
        .alert("Scene unavailable", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK") {}
        } message: { Text(problem ?? "") }
    }

    private func card(_ scene: LightingScene) -> some View {
        let active = model.previewScene == scene
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: scene.symbol).foregroundStyle(scene.accent)
                    .frame(width: 30, height: 30).background(scene.accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 2) {
                    Text(scene.name).font(.headline).lineLimit(2)
                    Text(scene.summary).foregroundStyle(.secondary).font(.caption)
                }
                Spacer(minLength: 0)
                Button {
                    var copy = scene
                    copy.pinned.toggle()
                    model.saveScene(copy)
                } label: { Image(systemName: scene.pinned ? "pin.fill" : "pin") }
                    .buttonStyle(.plain).help(scene.pinned ? "Unpin" : "Pin to 3D toolbar")
                Menu {
                    Button("Edit or Rename…") { draft = scene }
                    Button("Duplicate…") {
                        var copy = scene
                        copy.id = UUID()
                        copy.name += " Copy"
                        copy.pinned = false
                        draft = copy
                    }
                    Divider()
                    Button("Delete…", role: .destructive) { deleting = scene }
                } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton).tint(.mapperAccentLine).menuIndicator(.hidden).fixedSize()
            }
            HStack {
                Button(active ? "End" : "Preview") {
                    if active { model.previewScene = nil } else { model.preview(scene) }
                }
                Button("Edit") { draft = scene }
                Spacer(minLength: 0)
                Button("Review…") { model.previewScene = nil; model.reviewScene = scene }
                    .disabled(!store.live || store.pending != nil).help("Review changes to real lights")
            }.controlSize(.small)
        }
        .padding(10).background(scene.accent.opacity(active ? 0.16 : 0.055), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(scene.accent.opacity(active ? 0.8 : 0.2)))
    }
}

struct SceneEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: LightingScene
    let project: HouseProject
    let save: (LightingScene) -> Void

    init(scene: LightingScene, project: HouseProject, save: @escaping (LightingScene) -> Void) {
        _draft = State(initialValue: scene)
        self.project = project
        self.save = save
    }

    private var lamps: [Device] {
        var ids = Set<String>()
        return project.devices.filter { $0.sceneLight && ids.insert($0.entityID).inserted }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: draft.symbol).foregroundStyle(draft.accent).font(.title)
                TextField("Scene name", text: $draft.name).font(.title2).textFieldStyle(.plain)
                Toggle(isOn: $draft.pinned) { Label("Pin", systemImage: "pin") }.toggleStyle(.button)
            }
            HStack(spacing: 10) {
                ForEach(["lightbulb", "film", "moon.stars", "lightbulb.slash", "sun.max", "book", "music.note", "heart", "fork.knife"], id: \.self) { icon in
                    Button { draft.symbol = icon } label: {
                        Image(systemName: icon).frame(width: 22, height: 26)
                            .background(draft.symbol == icon ? draft.accent.opacity(0.2) : .clear, in: RoundedRectangle(cornerRadius: 5))
                    }.buttonStyle(.plain).accessibilityLabel(icon)
                }
                Spacer()
                ForEach(LightingScene.palette, id: \.0) { name, tint in
                    Button { draft.tint = name } label: {
                        Circle().fill(tint).frame(width: 20, height: 20)
                            .overlay { if draft.tint == name { Image(systemName: "checkmark").foregroundStyle(.white).bold() } }
                    }.buttonStyle(.plain).accessibilityLabel(name)
                }
            }
            Picker("Targets", selection: Binding(get: { draft.preset != nil }, set: { scoped in
                if scoped { draft.preset = SceneLight(percent: 50, kelvin: 3000) }
                else {
                    if draft.lights.isEmpty, let preset = draft.preset {
                        for lamp in lamps { draft.lights[lamp.entityID] = preset }
                    }
                    draft.preset = nil
                }
            })) {
                Text("Choose lights").tag(false)
                Text("Room or floor preset").tag(true)
            }.pickerStyle(.segmented).labelsHidden()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if draft.preset != nil {
                        Text("Choose the location when applying. On settings affect dimmable lights. Off affects every mapped light in that location.")
                        SceneLightFields(value: Binding(get: { draft.preset ?? SceneLight() }, set: { draft.preset = $0 }))
                    } else {
                        Text("Choose lights across rooms. Only supported settings are sent. Saving doesn’t operate devices.").foregroundStyle(.secondary)
                        if lamps.isEmpty { Text("Map a lamp to a light entity in Devices first.") }
                        ForEach(lamps) { lamp in
                            let id = lamp.entityID
                            Divider()
                            Toggle(isOn: Binding(get: { draft.lights[id] != nil }, set: { draft.lights[id] = $0 ? SceneLight(percent: 75) : nil })) {
                                VStack(alignment: .leading) {
                                    Text(lamp.name).fontWeight(.medium)
                                    Text([project.deviceRoomID(lamp).flatMap { project.room($0)?.name }, id].compactMap { $0 }.joined(separator: " · "))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            if draft.lights[id] != nil {
                                SceneLightFields(value: Binding(get: { draft.lights[id] ?? SceneLight() }, set: { draft.lights[id] = $0 })).padding(.leading, 20)
                            }
                        }
                        ForEach(draft.lights.keys.filter { id in !lamps.contains { $0.entityID == id } }.sorted(), id: \.self) { id in
                            HStack { Text("Unmapped · " + id); Spacer(); Button("Remove") { draft.lights[id] = nil } }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(4)
            }
            Divider()
            HStack {
                Text(draft.summary).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save Scene") {
                    draft.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    if draft.preset != nil { draft.lights = [:] }
                    save(draft)
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (draft.preset == nil && draft.lights.isEmpty))
            }
        }.padding(22).frame(width: 560, height: 490)
    }
}

private struct SceneLightFields: View {
    @Binding var value: SceneLight
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Toggle("On", isOn: $value.on).toggleStyle(.switch)
                if value.on {
                    Text("Brightness")
                    Slider(value: Binding(get: { Double(value.percent ?? 100) }, set: { value.percent = Int($0) }), in: 1...100, step: 1)
                    Text(value.percent.map { "\($0)%" } ?? "Keep").monospacedDigit()
                    Button("Keep") { value.percent = nil }.controlSize(.small).disabled(value.percent == nil)
                }
            }
            if value.on {
                HStack {
                    Picker("Color", selection: Binding(get: { value.rgb != nil ? 2 : value.kelvin != nil ? 1 : 0 }, set: { mode in
                        value.rgb = mode == 2 ? [255, 110, 65] : nil
                        value.kelvin = mode == 1 ? 3000 : nil
                    })) {
                        Text("Keep").tag(0); Text("White").tag(1); Text("Color").tag(2)
                    }.labelsHidden().frame(width: 110)
                    if let k = value.kelvin {
                        Slider(value: Binding(get: { Double(min(10000, max(1000, k))) }, set: { value.kelvin = Int($0) }), in: 1000...10000, step: 50)
                        Text("\(k) K").monospacedDigit()
                    } else if let rgb = value.rgb {
                        ColorPicker("Light color", selection: Binding(get: { Color(sceneRGB: rgb) }, set: { color in
                            guard let c = NSColor(color).usingColorSpace(.sRGB) else { return }
                            let v = [c.redComponent, c.greenComponent, c.blueComponent]
                            guard let peak = v.max(), peak > 0 else { return }
                            value.rgb = v.map { Int((max(0, $0) * 255 / peak).rounded()) }
                        }), supportsOpacity: false)
                    }
                }
            }
        }
    }
}
