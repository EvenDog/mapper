// HomeAssistant.swift
// The optional connection from the Mac app to Home Assistant. It is used ONLY to list your
// entities (so you can search and pick them) and to check which mapped entities are missing or
// unavailable. Exported dashboards never need it — they run inside Home Assistant on their own.
//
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
    struct Attributes: Hashable, Decodable { var friendly_name: String? }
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
    static func saveToken(_ token: String) {
        let base: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
        SecItemDelete(base as CFDictionary)
        guard !token.isEmpty else { return }
        var add = base
        add[kSecValueData] = Data(token.utf8)
        SecItemAdd(add as CFDictionary, nil)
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

/// Shared by all windows: the connection settings and the last list of entities fetched.
@MainActor
final class HomeAssistantStore: ObservableObject {
    /// The server address is not secret, so it lives in ordinary app preferences.
    @AppStorage("homeAssistantURL") var baseURL = ""
    @Published var entities: [HAEntity] = []
    @Published var statusMessage = "Not connected"
    @Published var isLoading = false
    @Published var lastFetched: Date?

    var isConnected: Bool { lastFetched != nil }

    /// The entities of a type Mapper can place: lights, switches, sensors, locks, cameras and so on.
    var supportedEntities: [HAEntity] {
        entities.filter { DeviceKind.allDomains.contains($0.domain) }
    }

    func status(of entityID: String) -> EntityStatus {
        guard isConnected, !entityID.isEmpty else { return .notChecked }
        guard let entity = entities.first(where: { $0.entity_id == entityID }) else { return .missing }
        return entity.state == "unavailable" ? .unavailable : .ok(state: entity.state)
    }

    /// Downloads the list of entities and their current states.
    func refresh() async {
        guard let token = Keychain.loadToken(), !token.isEmpty,
              let url = URL(string: baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) + "/api/states"), url.scheme != nil else {
            statusMessage = "Enter your Home Assistant address and access token first."
            return
        }
        isLoading = true
        defer { isLoading = false }
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        do {
            // `await` pauses this function (without freezing the app) until the network reply arrives.
            let (data, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else {
                statusMessage = code == 401 ? "Home Assistant rejected the access token (401)." : "Home Assistant answered with error \(code)."
                return
            }
            entities = try JSONDecoder().decode([HAEntity].self, from: data).sorted { $0.entity_id < $1.entity_id }
            lastFetched = Date()
            statusMessage = "Connected — \(supportedEntities.count) usable entities found."
        } catch {
            // Only the error description is shown; the token is never included in messages.
            statusMessage = "Couldn’t reach Home Assistant: \(error.localizedDescription)"
        }
    }
}

struct HomeAssistantSettingsView: View {
    @EnvironmentObject private var store: HomeAssistantStore
    @State private var token = ""
    @State private var tokenIsSaved = false

    var body: some View {
        Form {
            Section("Home Assistant connection (optional)") {
                TextField("Address", text: $store.baseURL, prompt: Text("http://homeassistant.local:8123"))
                SecureField("Long-lived access token", text: $token, prompt: Text(tokenIsSaved ? "•••••• saved in Keychain" : "paste token"))
                HStack {
                    Button("Save & Test Connection") {
                        if !token.isEmpty { Keychain.saveToken(token); token = ""; tokenIsSaved = true }
                        Task { await store.refresh() }
                    }
                    if tokenIsSaved {
                        Button("Forget Token", role: .destructive) {
                            Keychain.saveToken(""); tokenIsSaved = false
                            store.entities = []; store.lastFetched = nil; store.statusMessage = "Not connected"
                        }
                    }
                    if store.isLoading { ProgressView().controlSize(.small) }
                }
                Text(store.statusMessage).foregroundStyle(.secondary)
            }
            Section {
                Text("Create a token in Home Assistant: click your name (bottom left) → Security → Long-lived access tokens → Create token. The token is kept in your Mac’s Keychain and is never written into projects or exports. Without a connection you can still type entity IDs by hand.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 520, height: 330)
        .onAppear { tokenIsSaved = Keychain.loadToken() != nil }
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
                Button(store.isConnected ? "Refresh" : "Try to Connect") { Task { await store.refresh() } }
                if store.isLoading { ProgressView().controlSize(.small) }
            }
        }
        .padding()
        .frame(width: 340)
    }
}
