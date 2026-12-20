// HomeAssistant.swift
// Snapshots, live state changes and confirmed light commands. Exports run independently.
// Terms: an "API" is a set of web addresses a program can call to get data; Home Assistant's is
// at http://<your-ha>:8123/api/. A "long-lived access token" is a password-like string that lets
// a program call that API as you. The token is stored in the macOS Keychain (the system's
// encrypted password store) — never in a project file, an export, or a log.

import Foundation
import MapperCore
import Security
import SwiftUI

/// One entity as reported by Home Assistant.
struct HAEntity: Identifiable, Hashable, Decodable {
    struct Attributes: Hashable, Decodable {
        var friendly_name: String?
        var unit_of_measurement: String?
        var brightness: Double?
        var current_temperature: Double?

        var modes: Set<String>
        var kelvin: Int?
        var minimum: Int?
        var maximum: Int?
        var isGroup: Bool
        var configID: String?
        var rgb: [Int]?
        var colorMode: String?
        var supportsRGB: Bool { !modes.isDisjoint(with: ["hs", "xy", "rgb", "rgbw", "rgbww"]) }

        init() { modes = []; isGroup = false }

        var dimmable: Bool {
            !modes.isDisjoint(with: ["brightness", "color_temp", "hs", "xy", "rgb", "rgbw", "rgbww", "white"])
        }

        var temperatureRange: ClosedRange<Int>? {
            guard modes.contains("color_temp"), let minimum, let maximum,
                  minimum > 0, minimum < maximum, maximum <= 100_000 else { return nil }
            return minimum...maximum
        }

        enum Key: CodingKey {
            case friendly_name, unit_of_measurement, brightness, current_temperature, supported_color_modes
            case color_temp_kelvin, min_color_temp_kelvin, max_color_temp_kelvin, entity_id, id, rgb_color, color_mode
        }
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: Key.self)
            configID = try? values.decode(String.self, forKey: .id)
            colorMode = try? values.decode(String.self, forKey: .color_mode)
            if let color = try? values.decode([Int].self, forKey: .rgb_color), color.count == 3,
               color.allSatisfy({ (0...255).contains($0) }) { rgb = color }
            modes = (try? values.decode(Set<String>.self, forKey: .supported_color_modes)) ?? []
            kelvin = try? values.decode(Int.self, forKey: .color_temp_kelvin)
            minimum = try? values.decode(Int.self, forKey: .min_color_temp_kelvin)
            maximum = try? values.decode(Int.self, forKey: .max_color_temp_kelvin)
            isGroup = values.contains(.entity_id)
            friendly_name = try? values.decode(String.self, forKey: .friendly_name)
            unit_of_measurement = try? values.decode(String.self, forKey: .unit_of_measurement)
            brightness = try? values.decode(Double.self, forKey: .brightness)
            current_temperature = try? values.decode(Double.self, forKey: .current_temperature)
        }
    }

    var reading: String {
        if state == "unavailable" || state == "unknown" { return state.capitalized }
        if domain == "climate", let t = attributes.current_temperature { return "\(t.formatted())° · \(state)" }
        if domain == "light", state == "on", attributes.brightness != nil {
            return power.formatted(.percent.precision(.fractionLength(0)))
        }
        guard let unit = attributes.unit_of_measurement, !unit.isEmpty else { return state }
        return state + " " + unit
    }

    var power: Double {
        state == "on" ? min(1, max(0, (attributes.brightness ?? 255) / 255)) : 0
    }
    var entity_id: String
    var state: String
    var attributes: Attributes
    var id: String { entity_id }
    var name: String { attributes.friendly_name ?? entity_id }
    /// The entity's type: the part before the dot ("light" in "light.kitchen").
    var domain: String { entity_id.split(separator: ".").first.map(String.init) ?? "" }
}

/// Reads and writes the access token in the Keychain.
enum Keychain {
    private static let service = "com.mapper.home-assistant"
    private static let account = "access-token"

    static func loadToken() -> String? {
        let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service,
                                      kSecAttrAccount: account, kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Saves the token; an empty string deletes it.
    static func saveToken(_ token: String) -> Bool {
        let base: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
        if token.isEmpty {
            let result = SecItemDelete(base as CFDictionary)
            return result == errSecSuccess || result == errSecItemNotFound
        }
        let value = [kSecValueData: Data(token.utf8)]
        let result = SecItemUpdate(base as CFDictionary, value as CFDictionary)
        guard result == errSecItemNotFound else { return result == errSecSuccess }
        var add = base
        add[kSecValueData] = Data(token.utf8)
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
}

/// How a mapped device looks from Home Assistant's side.
enum EntityStatus: Equatable {
    case notChecked            // not connected, so nothing is known
    case missing               // Home Assistant has no entity with this ID
    case unavailable           // it exists but is offline
    case ok(state: String)     // it exists; state is "on", "off", …

    var label: String {
        switch self {
        case .notChecked: "Not checked (offline)"
        case .missing: "Missing in Home Assistant"
        case .unavailable: "Unavailable"
        case .ok(let state): "Found — currently \(state)"
        }
    }
    var color: Color {
        switch self {
        case .notChecked: .secondary; case .missing: .red; case .unavailable: .orange; case .ok: .green
        }
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// Freeze the requested action at confirmation time. Never send a relative toggle.
struct LightCommand: Hashable {
    let connection: UUID
    let targets: [HAEntity]
    let turnOn: Bool
    let percent: Int?
    let kelvin: Int?
    private(set) var rgb: [Int]? = nil
    var ids: [String] { targets.map(\.id) }
    var title: String { turnOn ? "Turn On" : "Turn Off" }
    var desiredState: String { turnOn ? "on" : "off" }

    static func eligible(_ device: Device, _ entity: HAEntity?) -> HAEntity? {
        guard device.sceneLight,
              let entity, !entity.attributes.isGroup, device.entityID == entity.id,
              ["on", "off"].contains(entity.state) else { return nil }
        return entity
    }

    init?(device: Device, entity: HAEntity?, connection: UUID, percent: Int? = nil, kelvin: Int? = nil) {
        guard let light = Self.eligible(device, entity) else { return nil }
        if let percent {
            guard light.attributes.dimmable, (1...100).contains(percent) else { return nil }
        }
        if let kelvin {
            guard light.attributes.temperatureRange?.contains(kelvin) == true else { return nil }
        }
        self.connection = connection
        targets = [light]
        self.percent = percent
        self.kelvin = kelvin
        turnOn = percent != nil || kelvin != nil || light.state == "off"
    }

    init?(devices: [Device], states: [String: HAEntity], connection: UUID, turnOn: Bool) {
        var lights = [String: HAEntity]()
        for device in devices {
            guard let entity = Self.eligible(device, states[device.entityID]),
                  entity.state == (turnOn ? "off" : "on") else { continue }
            lights[entity.id] = entity
        }
        guard !lights.isEmpty else { return nil }
        self.connection = connection
        targets = lights.values.sorted { $0.id < $1.id }
        self.turnOn = turnOn
        percent = nil
        kelvin = nil
    }

    fileprivate init(group: [HAEntity], connection: UUID, setting: SceneLight) {
        self.connection = connection
        targets = group.sorted { $0.id < $1.id }
        turnOn = setting.on
        percent = setting.percent
        kelvin = setting.kelvin
        rgb = setting.rgb
    }

    func matches(_ states: [String: HAEntity]) -> Bool {
        targets.allSatisfy { target in
            guard let current = states[target.id], current.state == desiredState else { return false }
            if let rgb {
                guard let actual = current.attributes.rgb, current.attributes.colorMode != "color_temp",
                      zip(actual, rgb).allSatisfy({ abs($0 - $1) <= 5 }) else { return false }
            }
            if let percent {
                guard current.attributes.brightness != nil, abs(current.power * 100 - Double(percent)) <= 0.5 else { return false }
            }
            if let kelvin {
                // Some lamps quantize white temperature to whole reciprocal megakelvins.
                guard let actual = current.attributes.kelvin, actual > 0,
                      abs(1e6 / Double(actual) - 1e6 / Double(kelvin)) <= 1.1 else { return false }
            }
            return true
        }
    }

    func payload(id: Int) throws -> String {
        let target: Any = ids.count == 1 ? ids[0] as Any : ids
        var message: [String: Any] = ["id": id, "type": "call_service", "domain": "light",
                                      "service": turnOn ? "turn_on" : "turn_off",
                                      "target": ["entity_id": target]]
        var data = [String: Any]()
        data["rgb_color"] = rgb
        data["brightness_pct"] = percent
        data["color_temp_kelvin"] = kelvin
        if !data.isEmpty { message["service_data"] = data }
        return String(decoding: try JSONSerialization.data(withJSONObject: message), as: UTF8.self)
    }
}

extension LightingScene {
    func setting(for entity: HAEntity) -> SceneLight? {
        guard var value = preset ?? lights[entity.id] else { return nil }
        guard value.on else { return SceneLight(on: false) }
        let info = entity.attributes
        if preset != nil && !info.dimmable { return nil }
        if let percent = value.percent {
            value.percent = info.dimmable ? min(100, max(1, percent)) : nil
        }
        if let rgb = value.rgb, info.supportsRGB, rgb.count == 3, rgb.allSatisfy({ (0...255).contains($0) }) {
            value.kelvin = nil
        } else {
            value.rgb = nil
            if let k = value.kelvin {
                value.kelvin = info.temperatureRange.map { min($0.upperBound, max($0.lowerBound, k)) }
            }
        }
        return value
    }

    func commands(devices: [Device], states: [String: HAEntity], connection: UUID) -> [LightCommand] {
        var seen = Set<String>()
        var groups = [SceneLight: [HAEntity]]()
        for device in devices {
            guard let entity = LightCommand.eligible(device, states[device.entityID]),
                  seen.insert(entity.id).inserted, let value = setting(for: entity) else { continue }
            let change = LightCommand(group: [entity], connection: connection, setting: value)
            if !change.matches(states) { groups[value, default: []].append(entity) }
        }
        return groups.map { LightCommand(group: $0.value, connection: connection, setting: $0.key) }
            .sorted { ($0.kelvin ?? 0, $0.ids[0]) < ($1.kelvin ?? 0, $1.ids[0]) }
    }
}

struct LightBatch: Equatable {
    let commands: [LightCommand]
    var ids: [String] { commands.flatMap(\.ids) }
}

struct HAStream {
    enum Failure: Error { case credentials, subscription, invalid }
    enum Action {
        case authenticate, subscribe, fetch, snapshot([String: HAEntity]), change(String, HAEntity?), reply(Int, Bool), ignore
    }
    private enum Stage { case greeting, authentication, subscription, snapshot, active }
    private var stage = Stage.greeting
    private struct Frame: Decodable {
        let type: String
        let id: Int?
        let success: Bool?
        // Only get_states returns an array. Service replies can contain a context object.
        struct Snapshot: Decodable { let result: [HAEntity] }
        let event: Event?
        struct Event: Decodable {
            let data: Change
            struct Change: Decodable {
                let entity_id: String
                let new_state: HAEntity?
            }
        }
    }

    // Subscribe first so no changes can fall between the snapshot and subscription.
    mutating func receive(_ data: Data) throws -> Action {
        let frame = try JSONDecoder().decode(Frame.self, from: data)
        switch (stage, frame.type) {
        case (.greeting, "auth_required"):
            stage = .authentication
            return .authenticate
        case (.authentication, "auth_invalid"): throw Failure.credentials
        case (.authentication, "auth_ok"):
            stage = .subscription
            return .subscribe
        case (.subscription, "result") where frame.id == 1:
            guard frame.success == true else { throw Failure.subscription }
            stage = .snapshot
            return .fetch
        case (.snapshot, "result") where frame.id == 2:
            guard frame.success == true else { throw Failure.subscription }
            let entities = try JSONDecoder().decode(Frame.Snapshot.self, from: data).result
            stage = .active
            var index = [String: HAEntity]()
            for entity in entities where entity.domain == "scene" || DeviceKind.allDomains.contains(entity.domain) { index[entity.id] = entity }
            return .snapshot(index)
        case (.active, "result"):
            guard let id = frame.id, id > 2, let success = frame.success else { throw Failure.invalid }
            return .reply(id, success)
        case (.snapshot, "event"): return .ignore
        case (.active, "event") where frame.id == 1:
            guard let change = frame.event?.data,
                  change.new_state == nil || change.new_state?.id == change.entity_id else { throw Failure.invalid }
            return .change(change.entity_id, change.new_state)
        default: throw Failure.invalid
        }
    }
}

@MainActor
final class HomeAssistantStore: ObservableObject {
    @AppStorage("homeAssistantURL") var baseURL = ""
    @Published private(set) var states = [String: HAEntity]()
    @Published var statusMessage = "Not connected"
    @Published var isLoading = false
    @Published var lastFetched: Date?
    @Published private(set) var streaming = false
    private let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
    private var connection: Task<Void, Never>?
    private var generation = UUID()

    private var liveSocket: URLSessionWebSocketTask?
    private var connectionID = UUID()
    private var requestID = 2
    private var deadline: Task<Void, Never>?
    private var awaitingReplies = Set<Int>()
    @Published private(set) var pending: LightBatch?
    @Published private(set) var commandError: (ids: [String], message: String)?

    func lightCommand(for device: Device, percent: Int? = nil, kelvin: Int? = nil) -> LightCommand? {
        guard live, liveSocket != nil else { return nil }
        return LightCommand(device: device, entity: states[device.entityID], connection: connectionID, percent: percent, kelvin: kelvin)
    }

    func roomCommand(_ devices: [Device], turnOn: Bool) -> LightCommand? {
        guard live, liveSocket != nil else { return nil }
        return LightCommand(devices: devices, states: states, connection: connectionID, turnOn: turnOn)
    }

    func sendConfirmed(_ command: LightCommand, for device: Device) {
        send(command, current: lightCommand(for: device, percent: command.percent, kelvin: command.kelvin))
    }

    func sendConfirmed(_ command: LightCommand, roomDevices: [Device]) {
        send(command, current: roomCommand(roomDevices, turnOn: command.turnOn))
    }

    func sceneCommands(_ scene: LightingScene, devices: [Device]) -> [LightCommand] {
        guard live, liveSocket != nil else { return [] }
        return scene.commands(devices: devices, states: states, connection: connectionID)
    }

    func sendConfirmed(_ commands: [LightCommand], scene: LightingScene, devices: [Device]) {
        sendBatch(commands, current: sceneCommands(scene, devices: devices))
    }

    private func send(_ command: LightCommand, current: LightCommand?) {
        sendBatch([command], current: current.map { [$0] } ?? [])
    }

    private func sendBatch(_ commands: [LightCommand], current: [LightCommand]) {
        guard !commands.isEmpty, pending == nil, let socket = liveSocket else { return }
        let batch = LightBatch(commands: commands)
        guard current == commands else {
            commandError = (batch.ids, "Lights changed. Review the current settings and try again.")
            return
        }
        let firstID = requestID + 1
        requestID += commands.count
        let lastID = requestID
        awaitingReplies = Set(firstID...lastID)
        commandError = nil
        pending = batch
        deadline = Task {
            do { try await Task.sleep(for: .seconds(12)) } catch { return }
            guard lastID == requestID else { return }
            finishCommand("No confirmation. Check the affected lights before trying again.")
        }
        Task {
            for (offset, command) in commands.enumerated() {
                guard lastID == requestID, pending == batch, liveSocket === socket else { return }
                do {
                    try await socket.send(.string(try command.payload(id: firstID + offset)))
                } catch {
                    if lastID == requestID { finishCommand("Couldn’t confirm delivery. Check the affected lights.") }
                    return
                }
            }
        }
    }

    // The state events can arrive before or after their service replies.
    private func checkCommand() {
        guard let pending, awaitingReplies.isEmpty, pending.commands.allSatisfy({ $0.matches(states) }) else { return }
        finishCommand(nil)
    }

    private func finishCommand(_ error: String?) {
        guard let pending else { return }
        deadline?.cancel()
        deadline = nil
        if let error { commandError = (pending.ids, error) }
        self.pending = nil
    }

    private func disconnectControls() {
        liveSocket = nil
        connectionID = UUID()
        finishCommand("Connection lost. Check the affected lights before trying again.")
    }

    var isConnected: Bool { lastFetched != nil }
    var live: Bool { streaming && isConnected }
    var supportedEntities: [HAEntity] {
        states.values.filter { DeviceKind.allDomains.contains($0.domain) }.sorted { $0.id < $1.id }
    }

    func status(of entityID: String) -> EntityStatus {
        guard isConnected, !entityID.isEmpty else { return .notChecked }
        guard let entity = states[entityID] else { return .missing }
        return entity.state == "unavailable" ? .unavailable : .ok(state: entity.state)
    }

    static func endpoint(_ address: String, live: Bool) -> URL? {
        guard var parts = URLComponents(string: address), let scheme = parts.scheme?.lowercased(),
              ["http", "https"].contains(scheme), parts.host?.isEmpty == false,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil else { return nil }
        if live { parts.scheme = scheme == "https" ? "wss" : "ws" }
        return parts.url?.appendingPathComponent(live ? "api/websocket" : "api/states")
    }

    func stop() {
        generation = UUID()
        disconnectControls()
        commandError = nil
        connection?.cancel()
        connection = nil
        streaming = false
        isLoading = false
        states = [:]
        lastFetched = nil
        statusMessage = "Not connected"
    }

    func start() {
        guard !streaming else { return }
        guard let url = Self.endpoint(baseURL, live: true),
              let token = Keychain.loadToken(), !token.isEmpty else {
            statusMessage = "Save your address and token in Settings first."
            return
        }
        stop()
        streaming = true
        statusMessage = "Connecting…"
        connection = Task {
            var delay = 2
            while !Task.isCancelled {
                do {
                    try await subscribe(url, token: token)
                } catch {
                    guard !Task.isCancelled else { return }
                    if let failure = error as? HAStream.Failure, failure != .invalid {
                        stop()
                        statusMessage = failure == .credentials ? "Token rejected. Check Settings." : "Live access denied."
                        return
                    }
                    disconnectControls()
                    if live { delay = 2 }
                    lastFetched = nil
                    states = [:]
                    statusMessage = "Offline · retrying in \(delay)s"
                    do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                    delay = min(60, delay * 2)
                }
            }
        }
    }

    private func subscribe(_ url: URL, token: String) async throws {
        let socket = session.webSocketTask(with: url)
        socket.maximumMessageSize = 32 * 1024 * 1024
        socket.resume()
        let monitor = Task {
            try await Task.sleep(for: .seconds(20))
            guard live else { socket.cancel(); return }
            while !Task.isCancelled {
                let timeout = Task {
                    try await Task.sleep(for: .seconds(10))
                    socket.cancel()
                }
                do {
                    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                        socket.sendPing { error in
                            if let error { continuation.resume(throwing: error) }
                            else { continuation.resume() }
                        }
                    }
                } catch { socket.cancel(); return }
                timeout.cancel()
                try await Task.sleep(for: .seconds(25))
            }
        }
        defer { monitor.cancel(); socket.cancel() }
        try await withTaskCancellationHandler {
            var stream = HAStream()
            while !Task.isCancelled {
                let data: Data
                switch try await socket.receive() {
                case .string(let string): data = Data(string.utf8)
                case .data(let bytes): data = bytes
                @unknown default: throw HAStream.Failure.invalid
                }
                try Task.checkCancellation()
                switch try stream.receive(data) {
                case .authenticate:
                    guard socket.currentRequest?.url?.host == url.host else { throw HAStream.Failure.invalid }
                    let auth = try JSONEncoder().encode(["type": "auth", "access_token": token])
                    try await socket.send(.string(String(decoding: auth, as: UTF8.self)))
                case .subscribe:
                    try await socket.send(.string(#"{"id":1,"type":"subscribe_events","event_type":"state_changed"}"#))
                case .fetch:
                    try await socket.send(.string(#"{"id":2,"type":"get_states"}"#))
                case .snapshot(let index):
                    states = index
                    lastFetched = Date()
                    liveSocket = socket
                    statusMessage = "Live · connected"
                case .reply(let id, let success):
                    guard pending != nil, awaitingReplies.remove(id) != nil else { continue }
                    if success {
                        checkCommand()
                    } else {
                        finishCommand("Home Assistant rejected the request. Check light permissions.")
                    }
                case .change(let id, let entity):
                    if let entity, entity.domain != "scene", !DeviceKind.allDomains.contains(entity.domain) { continue }
                    if states[id] != entity { states[id] = entity }
                    if pending?.ids.contains(id) == true { checkCommand() }
                case .ignore: continue
                }
            }
        } onCancel: { socket.cancel() }
    }

    func importScene(_ scene: HAEntity, devices: [Device]) async throws -> LightingScene {
        guard scene.domain == "scene", states[scene.id] == scene, let id = scene.attributes.configID,
              !id.isEmpty, id.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }),
              let token = Keychain.loadToken(), let url = Self.endpoint(baseURL, live: false) else {
            throw SceneImportError.unreadable
        }
        let current = generation
        let endpoint = url.deletingLastPathComponent().appendingPathComponent("config/scene/config").appendingPathComponent(id)
        var request = URLRequest(url: endpoint, timeoutInterval: 12)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: request)
        guard generation == current, (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw SceneImportError.unreadable
        }
        return try LightingScene.imported(data, name: scene.name, devices: devices)
    }

    func refresh() async {
        guard !streaming, !isLoading else { return }
        guard let token = Keychain.loadToken(), !token.isEmpty, let url = Self.endpoint(baseURL, live: false) else {
            statusMessage = "Enter your Home Assistant address and access token first."
            return
        }
        let current = generation
        isLoading = true
        defer { if generation == current { isLoading = false } }
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        do {
            let (data, response) = try await session.data(for: request)
            guard generation == current else { return }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else {
                statusMessage = code == 401 ? "Home Assistant rejected the access token (401)." : "Home Assistant answered with error \(code)."
                return
            }
            let entities = try JSONDecoder().decode([HAEntity].self, from: data)
            states = Dictionary(entities.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
            lastFetched = Date()
            statusMessage = "Snapshot · \(supportedEntities.count) usable entities found."
        } catch {
            if generation == current { statusMessage = "Couldn’t fetch Home Assistant states." }
        }
    }
}

struct LiveStatus: View {
    @EnvironmentObject var store: HomeAssistantStore
    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text("Live states").font(.headline)
                Text(store.statusMessage).font(.caption).foregroundStyle(store.live ? Color.green : .secondary)
            }
            Spacer()
            if store.baseURL.isEmpty {
                SettingsLink { Text("Set up…") }
            } else {
                Toggle("Live states", isOn: Binding(get: { store.streaming }, set: { $0 ? store.start() : store.stop() }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
        }
    }
}

struct HomeAssistantSettingsView: View {
    @EnvironmentObject private var store: HomeAssistantStore
    @State private var address = ""
    @State private var token = ""
    @State private var tokenIsSaved = false

    var body: some View {
        Form {
            Section("Home Assistant connection (optional)") {
                TextField("Address", text: $address, prompt: Text("http://homeassistant.local:8123"))
                SecureField("Long-lived access token", text: $token, prompt: Text(tokenIsSaved ? "•••••• saved in Keychain" : "paste token"))
                HStack {
                    Button("Save & Test Connection") {
                        let url = address.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard HomeAssistantStore.endpoint(url, live: false) != nil else {
                            store.statusMessage = "Enter an HTTP or HTTPS server address."
                            return
                        }
                        store.stop()
                        if !token.isEmpty {
                            guard Keychain.saveToken(token) else {
                                store.statusMessage = "Couldn’t save the token in Keychain."
                                return
                            }
                            token = ""
                            tokenIsSaved = true
                        }
                        store.baseURL = url
                        Task { await store.refresh() }
                    }
                    .disabled(token.isEmpty && (!tokenIsSaved || address != store.baseURL))
                    if tokenIsSaved {
                        Button("Forget Token", role: .destructive) {
                            store.stop()
                            guard Keychain.saveToken("") else {
                                store.statusMessage = "Couldn’t remove the token from Keychain."
                                return
                            }
                            tokenIsSaved = false
                            token = ""
                            address = ""
                            store.baseURL = ""
                        }
                    }
                    if store.isLoading { ProgressView().controlSize(.small) }
                }
                if address != store.baseURL && tokenIsSaved {
                    Text("Enter a token for the new address.").font(.caption)
                }
                if tokenIsSaved { LiveStatus().disabled(!store.streaming && (address != store.baseURL || !token.isEmpty)) }
                else { Text(store.statusMessage).foregroundStyle(.secondary) }
            }
            Section {
                Text("Create a token in Home Assistant: click your name (bottom left) → Security → Long-lived access tokens → Create token. The token is kept in your Mac’s Keychain and is never written into projects or exports. Without a connection you can still type entity IDs by hand.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 410)
        .onAppear { address = store.baseURL; tokenIsSaved = Keychain.loadToken() != nil }
    }
}

/// A searchable list of Home Assistant entities; clicking one fills in the entity ID.
/// Only entities of the given types are listed (a lock only offers `lock.*` entities).
struct EntityPicker: View {
    @EnvironmentObject private var store: HomeAssistantStore
    let domains: [String]
    let onPick: (HAEntity) -> Void
    @State private var search = ""

    private var matches: [HAEntity] {
        let q = search.lowercased()
        return store.supportedEntities.filter {
            domains.contains($0.domain) && (q.isEmpty || $0.entity_id.contains(q) || $0.name.lowercased().contains(q))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if store.isConnected {
                TextField("Search \(domains.joined(separator: ", "))", text: $search).textFieldStyle(.roundedBorder)
                List(matches) { entity in
                    Button { onPick(entity) } label: {
                        VStack(alignment: .leading) {
                            Text(entity.name)
                            Text("\(entity.entity_id) — \(entity.state)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
                .frame(minHeight: 220)
            } else {
                Text("Not connected to Home Assistant.").font(.headline)
                Text(store.statusMessage).foregroundStyle(.secondary)
                Text("Open Mapper → Settings… to connect, or just type the entity ID by hand.").font(.callout)
            }
            HStack {
                if store.streaming { Text(store.statusMessage) }
                else { Button(store.isConnected ? "Refresh" : "Try to Connect") { Task { await store.refresh() } } }
                if store.isLoading { ProgressView().controlSize(.small) }
            }
        }
        .padding()
        .frame(width: 340)
    }
}

enum SceneImportError: LocalizedError {
    case unreadable, empty
    var errorDescription: String? {
        switch self {
        case .unreadable: "Couldn’t read that scene. Check Home Assistant scene editing access."
        case .empty: "No supported lights in this scene are mapped in this project."
        }
    }
}

extension Device {
    var sceneLight: Bool {
        [.lamp, .light, .ceilingLight].contains(kind) && hasValidEntityID && domain == "light" && entityID != "light.all"
    }
}

extension HAEntity {
    var sceneValue: SceneLight? {
        guard !attributes.isGroup, domain == "light", state == "on" || state == "off" else { return nil }
        guard state == "on" else { return SceneLight(on: false) }
        let percent = attributes.brightness.map { _ in max(1, Int((power * 100).rounded())) }
        let color = attributes.colorMode == "color_temp" || attributes.kelvin != nil ? nil : attributes.rgb
        return SceneLight(percent: percent, kelvin: attributes.kelvin, rgb: color)
    }
}

extension LightingScene {
    static func captured(_ states: [String: HAEntity], name: String, devices: [Device]) throws -> LightingScene {
        var result = LightingScene(name: name)
        for device in devices where device.sceneLight {
            result.lights[device.entityID] = states[device.entityID]?.sceneValue
        }
        guard !result.lights.isEmpty else { throw SceneImportError.empty }
        return result
    }

    static func imported(_ data: Data, name: String, devices: [Device]) throws -> LightingScene {
        guard let config = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entities = config["entities"] as? [String: Any] else { throw SceneImportError.unreadable }
        var index = [String: HAEntity]()
        for (id, raw) in entities where id.hasPrefix("light.") {
            let attrs = raw as? [String: Any] ?? [:]
            guard let state = raw as? String ?? attrs["state"] as? String else { continue }
            let bytes = try JSONSerialization.data(withJSONObject: attrs)
            let attributes = try JSONDecoder().decode(HAEntity.Attributes.self, from: bytes)
            index[id] = HAEntity(entity_id: id, state: state, attributes: attributes)
        }
        return try captured(index, name: name, devices: devices)
    }

    /// Simulate locally, even without a connection. Keep unrelated live readings intact.
    func preview(devices: [Device], states: [String: HAEntity]?) -> [String: HAEntity] {
        var result = states ?? [:]
        for device in devices where device.sceneLight {
            let id = device.entityID
            if states != nil && result[id] == nil { continue }
            var entity = result[id] ?? HAEntity(entity_id: id, state: "on", attributes: .init())
            if states == nil {
                entity.attributes.modes = ["rgb", "color_temp"]
                entity.attributes.minimum = 1000
                entity.attributes.maximum = 10000
            }
            guard LightCommand.eligible(device, entity) != nil, let setting = setting(for: entity) else { continue }
            entity.state = setting.on ? "on" : "off"
            if let p = setting.percent { entity.attributes.brightness = Double(p) * 2.55 }
            if setting.kelvin != nil || setting.rgb != nil {
                entity.attributes.kelvin = setting.kelvin
                entity.attributes.rgb = setting.rgb
                entity.attributes.colorMode = setting.rgb == nil ? "color_temp" : "rgb"
            }
            result[id] = entity
        }
        return result
    }
}
