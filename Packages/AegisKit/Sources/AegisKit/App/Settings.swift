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

    /// SHA-256 fingerprint of the one certificate to accept from this
    /// gateway, as bare hex. Empty means the system decides. This is how a
    /// gateway's self-signed certificate is trusted.
    public var pinnedFingerprint: String = ""

    /// With the tailnet on: whether the local network may be used instead
    /// when the gateway is on it (RouteResolver).
    public var route: RouteMode = .automatic
    /// Whether that may be without encryption.
    public var allowPlainLAN: Bool = false
    /// Where the gateway is on the local network, when it does not know
    /// itself (a container, a port forward). Empty: as the gateway says.
    public var lanAddress: String = ""

    public init(baseURL: String = "", useTailnet: Bool = true) {
        self.baseURL = baseURL
        self.useTailnet = useTailnet
    }

    // Tolerates settings saved before a key existed (see VoiceSettings).
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        baseURL = try values.decodeIfPresent(String.self, forKey: .baseURL) ?? ""
        useTailnet = try values.decodeIfPresent(Bool.self, forKey: .useTailnet) ?? true
        pinnedFingerprint = try values.decodeIfPresent(String.self, forKey: .pinnedFingerprint) ?? ""
        // A mode of a later version is no reason to lose the settings.
        route = (try? values.decodeIfPresent(RouteMode.self, forKey: .route)) ?? .automatic
        allowPlainLAN = try values.decodeIfPresent(Bool.self, forKey: .allowPlainLAN) ?? false
        lanAddress = try values.decodeIfPresent(String.self, forKey: .lanAddress) ?? ""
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
    /// Listen all the time for the wake phrase and take what follows as a
    /// request. Always recognized on this device.
    public var wakeWordEnabled: Bool = false
    /// The wake phrase, or several separated by commas. Empty means "Hey"
    /// plus the assistant's name as the gateway reports it.
    public var wakePhrase: String = ""

    public init() {}

    // Settings saved by an earlier build lack the newer keys. Decoding must
    // not fail on that, or every saved setting would be reset.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        input = try values.decodeIfPresent(SpeechInputMode.self, forKey: .input) ?? .onDevice
        output = try values.decodeIfPresent(SpeechOutputMode.self, forKey: .output) ?? .onDevice
        speakOnlyVoiceTurns = try values.decodeIfPresent(Bool.self, forKey: .speakOnlyVoiceTurns) ?? true
        wakeWordEnabled = try values.decodeIfPresent(Bool.self, forKey: .wakeWordEnabled) ?? false
        wakePhrase = try values.decodeIfPresent(String.self, forKey: .wakePhrase) ?? ""
    }
}

public struct TailnetSettings: Codable, Equatable, Sendable {
    /// Name this device shows on the tailnet.
    public var hostName: String = ""
    /// Empty = Tailscale's control plane.
    public var controlURL: String = ""

    public init() {}
}

/// What happens when the assistant finishes a reply.
public struct ReplySettings: Codable, Equatable, Sendable {
    /// A short sound: one note for a reply, two rising for a question.
    public var sound: Bool = true
    /// The window's edge lights up for a moment.
    public var flash: Bool = true
    /// Mac: open the menu bar conversation when the window is not in view.
    public var openMenuBar: Bool = false

    public init() {}

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        sound = try values.decodeIfPresent(Bool.self, forKey: .sound) ?? true
        flash = try values.decodeIfPresent(Bool.self, forKey: .flash) ?? true
        openMenuBar = try values.decodeIfPresent(Bool.self, forKey: .openMenuBar) ?? false
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var endpoint = Endpoint()
    public var replies = ReplySettings()
    /// The clack of a split-flap board changing (FlapSound). This device's
    /// own setting.
    public var flapSound: Bool = true
    public var voice = VoiceSettings()
    public var tailnet = TailnetSettings()
    /// Wall-display mode: full screen, no controls, voice only.
    public var kiosk: Bool = false

    public init() {}

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        endpoint = try values.decodeIfPresent(Endpoint.self, forKey: .endpoint) ?? Endpoint()
        voice = try values.decodeIfPresent(VoiceSettings.self, forKey: .voice) ?? VoiceSettings()
        tailnet = try values.decodeIfPresent(TailnetSettings.self, forKey: .tailnet) ?? TailnetSettings()
        kiosk = try values.decodeIfPresent(Bool.self, forKey: .kiosk) ?? false
        replies = try values.decodeIfPresent(ReplySettings.self, forKey: .replies) ?? ReplySettings()
        flapSound = try values.decodeIfPresent(Bool.self, forKey: .flapSound) ?? true
    }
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
        // A test run never reads the saved settings (TestGateway).
        if let test = TestGateway.current { return test.settings }
        guard let data = defaults.data(forKey: key),
              let settings = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return AppSettings()
        }
        return settings
    }

    public func save(_ settings: AppSettings) {
        // Nor writes them.
        guard TestGateway.current == nil else { return }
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
    /// This install's id for push registrations (AppModel+Push). Not a
    /// secret, but kept to this device the same way.
    case pushInstallID = "push-install-id"
}

public enum Keychain {
    static let service = "dev.aegis.client"

    private static func baseQuery(_ secret: Secret) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: secret.rawValue,
        ]
    }

    public static func read(_ secret: Secret) -> String? {
        // A test run has its own token and no other secret; the Keychain
        // is not asked (TestGateway).
        if let test = TestGateway.current { return secret == .gatewayToken ? test.token : nil }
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
        guard TestGateway.current == nil else { return true }
        SecItemDelete(baseQuery(secret) as CFDictionary)
        guard let value, !value.isEmpty else { return true }
        var query = baseQuery(secret)
        query[kSecValueData as String] = Data(value.utf8)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        query[kSecAttrSynchronizable as String] = false
        return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }
}
