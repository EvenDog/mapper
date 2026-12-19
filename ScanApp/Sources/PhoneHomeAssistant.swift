// PhoneHomeAssistant.swift
// The phone's optional connection to Home Assistant: it lists your real devices so a marked
// device can be linked by picking it from a list, and can "blink" a light or switch (switch it
// on/off briefly) so you can check you picked the right one while standing in the room.
//
// The access token is kept in the iPhone's Keychain (the system's encrypted password store) —
// never in a scan file. The web calls themselves are in MapperCore's HomeAssistantClient.swift.

import MapperCore
import Security
import SwiftUI

/// Reads and writes the access token in the Keychain. (Same approach as the Mac app's HomeAssistant.swift.)
enum TokenKeychain {
    private static let base: [CFString: Any] = [kSecClass: kSecClassGenericPassword,
                                                kSecAttrService: "com.mapper.home-assistant", kSecAttrAccount: "access-token"]

    static func load() -> String? {
        var query = base
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Saves the token; an empty string deletes it.
    static func save(_ token: String) {
        SecItemDelete(base as CFDictionary)
        guard !token.isEmpty else { return }
        var add = base
        add[kSecValueData] = Data(token.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }
}

/// The connection settings and the last list of entities fetched. One shared copy for the whole app.
@MainActor
final class PhoneHomeAssistant: ObservableObject {
    static let shared = PhoneHomeAssistant()

    /// The server address is not secret, so it lives in ordinary app settings.
    @AppStorage("homeAssistantURL") var address = ""
    @Published var entities: [HomeAssistantEntity] = []
    @Published var message = "Not connected yet."
    @Published var isLoading = false
    /// The entity being blinked right now, so its button can show it is busy.
    @Published var blinking: String?

    private var client: HomeAssistantClient? {
        guard let token = TokenKeychain.load(), !token.isEmpty, !address.isEmpty else { return nil }
        return HomeAssistantClient(baseURL: address, token: token)
    }

    /// Downloads the list of entities Mapper can use (lights, switches, sensors, locks, cameras…).
    func refresh() async {
        guard let client else {
            message = "Enter your Home Assistant address and access token first."
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            entities = try await client.entities()
            message = "Connected — \(entities.count) usable entities found."
        } catch {
            // Only the error's description is shown; the token is never part of a message.
            entities = []
            message = error.localizedDescription
        }
    }

    /// Switches a real device on/off briefly so you can see which one it is.
    func blink(_ entityID: String) async {
        guard let client, blinking == nil else { return }
        blinking = entityID
        defer { blinking = nil }
        do { try await client.blink(entityID) } catch { message = error.localizedDescription }
    }
}

/// Where you enter the Home Assistant address and access token.
struct HomeAssistantConnectionView: View {
    @ObservedObject private var homeAssistant = PhoneHomeAssistant.shared
    @Environment(\.dismiss) private var dismiss
    @State private var token = ""
    @State private var tokenIsSaved = TokenKeychain.load() != nil

    var body: some View {
        Form {
            Section {
                TextField("http://homeassistant.local:8123", text: $homeAssistant.address)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    .accessibilityIdentifier("HAAddress")
                SecureField(tokenIsSaved ? "•••••• saved in Keychain" : "Long-lived access token", text: $token)
                    .accessibilityIdentifier("HAToken")
            } header: {
                Text("Home Assistant connection")
            } footer: {
                Text("In Home Assistant, open your profile → Security → Long-lived access tokens → Create Token, then paste it here. It is stored in this iPhone's Keychain and only sent to the address above.")
            }
            Section {
                Button("Save & Test Connection") {
                    if !token.isEmpty { TokenKeychain.save(token); token = ""; tokenIsSaved = true }
                    Task { await homeAssistant.refresh() }
                }
                if tokenIsSaved {
                    Button("Forget Token", role: .destructive) {
                        TokenKeychain.save("")
                        tokenIsSaved = false
                        homeAssistant.entities = []
                        homeAssistant.message = "Not connected yet."
                    }
                }
                HStack {
                    if homeAssistant.isLoading { ProgressView() }
                    Text(homeAssistant.message).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Connection")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }
}

/// A searchable list of the Home Assistant entities that suit one kind of device (a lock only lists
/// locks). Tapping one links it to the device being edited.
struct EntityPickerView: View {
    @Binding var entityID: String
    /// The kind of device being linked; it decides which entity types are listed.
    let kind: DeviceKind
    /// Entities already linked to other devices in this house, so the same one isn't picked twice by accident.
    let alreadyUsed: Set<String>
    let onPick: (HomeAssistantEntity) -> Void

    @ObservedObject private var homeAssistant = PhoneHomeAssistant.shared
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var showingConnection = false

    private var shown: [HomeAssistantEntity] {
        let suitable = homeAssistant.entities.filter { kind.allowedDomains.contains($0.domain) }
        guard !search.isEmpty else { return suitable }
        return suitable.filter {
            $0.name.localizedCaseInsensitiveContains(search) || $0.entityID.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        List {
            if homeAssistant.entities.isEmpty {
                Section {
                    HStack {
                        if homeAssistant.isLoading { ProgressView() }
                        Text(homeAssistant.message).foregroundStyle(.secondary)
                    }
                    Button("Set Up Connection") { showingConnection = true }
                }
            } else {
                Section {
                    ForEach(shown) { entity in
                        HStack {
                            Button {
                                entityID = entity.entityID
                                onPick(entity)
                                dismiss()
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(entity.name).foregroundStyle(.primary)
                                    Text(entity.entityID + " · " + (alreadyUsed.contains(entity.entityID) ? "already placed" : entity.state))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.borderless).accessibilityIdentifier("Pick \(entity.entityID)")
                            Spacer()
                            if entity.entityID == entityID { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                            // Only lights and switches can be blinked; nobody wants a lock flipped to identify it.
                            if entity.canBlink {
                                Button { Task { await homeAssistant.blink(entity.entityID) } } label: {
                                    Image(systemName: homeAssistant.blinking == entity.entityID ? "bolt.fill" : "bolt")
                                        .frame(width: 44, height: 44)
                                }
                                .buttonStyle(.borderless).disabled(homeAssistant.blinking != nil)
                                .accessibilityLabel("Blink \(entity.name)")
                            }
                        }
                    }
                } footer: {
                    Text("Tap a name to link it. For lights and switches, the bolt blinks the real device — it switches it on or off for a moment and then back — so you can see which one it is.")
                }
            }
        }
        .searchable(text: $search, prompt: "Search \(kind.label.lowercased()) entities")
        .refreshable { await homeAssistant.refresh() }
        .navigationTitle("Home Assistant")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .primaryAction) { Button("Connection") { showingConnection = true } } }
        .sheet(isPresented: $showingConnection) { NavigationStack { HomeAssistantConnectionView() } }
        // `.task` runs when the screen appears: fetch the list once if we don't have it yet.
        .task { if homeAssistant.entities.isEmpty { await homeAssistant.refresh() } }
    }
}
