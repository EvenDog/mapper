// HomeAssistantClient.swift
// Talks to Home Assistant's web API: lists the entities Mapper can use, and can flip a light or switch on or off
// (used by the phone's "blink to identify"). It needs your Home Assistant address and a
// long-lived access token; the apps keep the token in the Keychain and pass it in here.
// The token is only ever sent to the address you entered, and never appears in error messages.

import Foundation

/// One entity (a light, sensor, lock…) as Home Assistant reports it.
public struct HomeAssistantEntity: Identifiable, Hashable, Sendable, Decodable {
    /// Home Assistant's own name for it, e.g. "light.kitchen_ceiling".
    public var entityID: String
    /// "on", "off", "unavailable", …
    public var state: String
    /// The name shown in Home Assistant, e.g. "Kitchen Ceiling".
    public var name: String
    public var id: String { entityID }

    public init(entityID: String, state: String, name: String) {
        self.entityID = entityID; self.state = state; self.name = name
    }

    /// The entity's type: the part before the dot ("light" in "light.kitchen").
    public var domain: String { entityID.split(separator: ".").first.map(String.init) ?? "" }
    /// Only lights and switches may be blinked: flipping a lock or a garage door to identify it would be a bad idea.
    public var canBlink: Bool { ["light", "switch"].contains(domain) }

    // Home Assistant's JSON uses different field names and nests the display name, so we read it by hand.
    private enum Keys: String, CodingKey { case entity_id, state, attributes }
    private struct Attributes: Decodable { var friendly_name: String? }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Keys.self)
        entityID = try values.decode(String.self, forKey: .entity_id)
        state = try values.decode(String.self, forKey: .state)
        name = (try? values.decode(Attributes.self, forKey: .attributes))?.friendly_name ?? entityID
    }
}

public enum HomeAssistantError: LocalizedError, Equatable {
    case badAddress
    case rejectedToken
    case serverError(Int)

    public var errorDescription: String? {
        switch self {
        case .badAddress: "That Home Assistant address doesn’t look right. It should be like http://homeassistant.local:8123"
        case .rejectedToken: "Home Assistant rejected the access token."
        case .serverError(let code): "Home Assistant answered with error \(code)."
        }
    }
}

public struct HomeAssistantClient: Sendable {
    public var baseURL: String
    public var token: String
    /// `URLSession` is Apple's object for making web requests; tests pass in a fake one.
    var session: URLSession

    public init(baseURL: String, token: String, session: URLSession = .shared) {
        self.baseURL = baseURL; self.token = token; self.session = session
    }

    /// Every entity of a type Mapper can place (lights, switches, sensors, locks, cameras…), sorted by name.
    public func entities() async throws -> [HomeAssistantEntity] {
        let data = try await send(path: "/api/states", body: nil)
        return try JSONDecoder().decode([HomeAssistantEntity].self, from: data)
            .filter { DeviceKind.allDomains.contains($0.domain) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Flips a light or switch: on becomes off, off becomes on. This really operates the device.
    public func toggle(_ entityID: String) async throws {
        // The part before the dot ("light" or "switch") picks which Home Assistant service to call.
        guard let domain = entityID.split(separator: ".").first, ["light", "switch"].contains(String(domain)) else {
            throw HomeAssistantError.serverError(400)
        }
        let body = try JSONEncoder().encode(["entity_id": entityID])
        _ = try await send(path: "/api/services/\(domain)/toggle", body: body)
    }

    /// Flips a device, waits a moment, and flips it back, so you can see which one it is.
    public func blink(_ entityID: String, pause: Duration = .seconds(1.2)) async throws {
        try await toggle(entityID)
        try await Task.sleep(for: pause)
        try await toggle(entityID)
    }

    /// Makes one call to Home Assistant and returns the reply. A body makes it a POST (sending data); none makes it a GET (asking for data).
    private func send(path: String, body: Data?) async throws -> Data {
        let trimmed = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let url = URL(string: trimmed + path), let scheme = url.scheme, ["http", "https"].contains(scheme), url.host != nil else {
            throw HomeAssistantError.badAddress
        }
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 { throw HomeAssistantError.rejectedToken }
        guard (200..<300).contains(code) else { throw HomeAssistantError.serverError(code) }
        return data
    }
}
