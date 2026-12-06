import Foundation
import Security

/// Where the gateway is and how to reach it.
public struct Endpoint: Codable, Equatable, Sendable {
    /// Base URL of the gateway, e.g. `https://conduit.example.ts.net` or
    /// `http://localhost:18789`. The WebSocket and voice URLs derive from it.
    public var baseURL: String
    /// Dial through the app's own embedded tailnet node instead of the
    /// system network.
    public var useTailnet: Bool

    public init(baseURL: String = "", useTailnet: Bool = true) {
        self.baseURL = baseURL
        self.useTailnet = useTailnet
    }

    public var normalizedBase: URL? {
        var text = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "https://" + text }
        while text.hasSuffix("/") { text.removeLast() }
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http", url.host != nil else { return nil }
        return url
    }

    public var webSocketURL: URL? {
        guard let base = normalizedBase,
              var parts = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        parts.scheme = parts.scheme?.lowercased() == "http" ? "ws" : "wss"
        parts.path = "/ws"
        return parts.url
    }

    public func apiURL(_ path: String) -> URL? {
        normalizedBase?.appendingPathComponent(path)
    }

    /// Plain HTTP sends the token unencrypted unless the hop is already
    /// encrypted (loopback, or WireGuard via the tailnet).
    public var isCleartextOffDevice: Bool {
        guard let base = normalizedBase, base.scheme?.lowercased() == "http" else { return false }
        let host = base.host?.lowercased() ?? ""
        let loopback = host == "localhost" || host == "127.0.0.1" || host == "::1"
        return !loopback && !useTailnet
    }
}

public enum SpeechInputMode: String, Codable, CaseIterable, Sendable {
    case onDevice, server
}

public enum SpeechOutputMode: String, Codable, CaseIterable, Sendable {
    case off, onDevice, server
}

public struct VoiceSettings: Codable, Equatable, Sendable {
    public var input: SpeechInputMode = .onDevice
    public var output: SpeechOutputMode = .onDevice
    /// Speak replies only when the question was spoken.
    public var speakOnlyVoiceTurns: Bool = true

    public init() {}
}

public struct TailnetSettings: Codable, Equatable, Sendable {
    /// Name this device shows on the tailnet.
    public var hostName: String = ""
    /// Empty = Tailscale's control plane.
    public var controlURL: String = ""

    public init() {}
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var endpoint = Endpoint()
    public var voice = VoiceSettings()
    public var tailnet = TailnetSettings()

    public init() {}
}

/// Non-secret settings live in UserDefaults; secrets live in the Keychain.
public final class SettingsStore: @unchecked Sendable {
    public static let shared = SettingsStore()

    private let defaults: UserDefaults
    private let key = "aegis.settings.v1"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load() -> AppSettings {
        guard let data = defaults.data(forKey: key),
              let settings = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return AppSettings()
        }
        return settings
    }

    public func save(_ settings: AppSettings) {
        if let data = try? JSONEncoder().encode(settings) {
            defaults.set(data, forKey: key)
        }
    }
}

/// Secrets the app holds. Stored as generic passwords, readable only on
/// this device and only after first unlock (so a reconnect can happen in
/// the background), never synced to iCloud.
public enum Secret: String, Sendable {
    case gatewayToken = "gateway-token"
    case tailnetAuthKey = "tailnet-auth-key"
}

public enum Keychain {
    private static let service = "dev.aegis.client"

    private static func baseQuery(_ secret: Secret) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: secret.rawValue,
        ]
    }

    public static func read(_ secret: Secret) -> String? {
        var query = baseQuery(secret)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Stores `value`, or removes the item when `value` is nil or empty.
    @discardableResult
    public static func write(_ secret: Secret, _ value: String?) -> Bool {
        SecItemDelete(baseQuery(secret) as CFDictionary)
        guard let value, !value.isEmpty else { return true }
        var query = baseQuery(secret)
        query[kSecValueData as String] = Data(value.utf8)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        query[kSecAttrSynchronizable as String] = false
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }
}
