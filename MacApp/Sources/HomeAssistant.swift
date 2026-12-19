// HomeAssistant.swift
// Optional read-only snapshots and live state changes. Exports run independently.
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

        enum Key: CodingKey { case friendly_name, unit_of_measurement, brightness, current_temperature }
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: Key.self)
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

struct HAStream {
    enum Failure: Error { case credentials, subscription, invalid }
    enum Action {
        case authenticate, subscribe, fetch, snapshot([String: HAEntity]), change(String, HAEntity?), ignore
    }
    private enum Stage { case greeting, authentication, subscription, snapshot, active }
    private var stage = Stage.greeting
    private struct Frame: Decodable {
        let type: String
        let id: Int?
        let success: Bool?
        let result: [HAEntity]?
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
            guard frame.success == true, let entities = frame.result else { throw Failure.subscription }
            stage = .active
            var index = [String: HAEntity]()
            for entity in entities where DeviceKind.allDomains.contains(entity.domain) { index[entity.id] = entity }
            return .snapshot(index)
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
                    statusMessage = "Live · read only"
                case .change(let id, let entity):
                    if let entity, !DeviceKind.allDomains.contains(entity.domain) { continue }
                    if states[id] != entity { states[id] = entity }
                case .ignore: continue
                }
            }
        } onCancel: { socket.cancel() }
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
