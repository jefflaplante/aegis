import Foundation

// Push notifications (Conduit's docs/push.md, `push.v1`). The gateway is
// the APNs provider: this app registers its device token over its own
// connection, says whether it is in front, and asks the gateway what a
// tapped notification is about. A notification itself carries no
// conversation text: a fixed title and body by localization key, and `c`
// = {v, k, n} where `n` is an id only the gateway can resolve.

extension Capability {
    /// This client registers for push notifications and reports presence.
    public static let pushV1 = "push.v1"
}

/// What a connection declares: push.v1 is added only where the gateway
/// offers it (while it has an APNs key; not to a guest).
public enum PushNegotiation {
    public static func capabilities(_ declared: [String], supports: [String]?) -> [String] {
        guard supports?.contains(Capability.pushV1) == true, !declared.contains(Capability.pushV1) else {
            return declared
        }
        return declared + [Capability.pushV1]
    }
}

/// The kinds a notification can be about. A device may turn the first
/// six off; `approval_done` and `test` are not switches.
public enum PushKind: String, CaseIterable, Sendable {
    case approval, question, reply, notify, relay, reminder
    case approvalDone = "approval_done"
    case test

    public static let switches: [PushKind] = [.approval, .question, .reply, .notify, .relay, .reminder]

    /// What this app tells the gateway of its kinds. Naming `reminder` says
    /// that it has words for one: without it a due reminder is announced as
    /// a note.
    public static let known = ["reminder": true]
}

/// APNs environment a build's token belongs to.
public enum PushEnvironment: String, Sendable, Equatable {
    case sandbox, production

    /// From the `aps-environment` entitlement as the provisioning profile
    /// embedded in the app states it. No profile (App Store, TestFlight)
    /// means production; a profile without the entitlement is nil.
    public static func from(provisioningProfile data: Data?) -> PushEnvironment? {
        guard let data else { return .production }
        // The profile is a signed CMS envelope around a plist; the plist
        // text is in it verbatim.
        guard let text = String(data: data, encoding: .isoLatin1),
              let key = text.range(of: "<key>aps-environment</key>") else { return nil }
        let rest = text[key.upperBound...]
        guard let open = rest.range(of: "<string>"), let close = rest.range(of: "</string>"),
              open.upperBound <= close.lowerBound else { return nil }
        let between = rest[rest.startIndex..<open.lowerBound]
        guard between.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        switch rest[open.upperBound..<close.lowerBound] {
        case "development": return .sandbox
        case "production": return .production
        default: return nil
        }
    }
}

/// A device token as the gateway takes it: lowercase hex.
public enum PushToken {
    public static func hex(_ token: Data) -> String {
        token.map { String(format: "%02x", $0) }.joined()
    }
}

/// What a notification's payload says, read from `userInfo`.
public struct PushPayload: Equatable, Sendable {
    public var kind: PushKind
    /// The id to resolve; empty for a test.
    public var nid: String

    public init(kind: PushKind, nid: String) {
        self.kind = kind
        self.nid = nid
    }

    /// Nil for a notification that is not the gateway's (a local reminder).
    public init?(userInfo: [AnyHashable: Any]) {
        guard let c = userInfo["c"] as? [String: Any], let k = c["k"] as? String, let kind = PushKind(rawValue: k)
        else { return nil }
        self.kind = kind
        let n = c["n"] as? String ?? ""
        // Only what the gateway makes: 64-bit hex.
        nid = n.range(of: #"^[0-9a-f]{1,32}$"#, options: .regularExpression) != nil ? n : ""
    }
}

/// The app install's id the gateway keys a registration by. Not the
/// device token, which Apple may change.
public enum PushInstallID {
    public static func isValid(_ id: String) -> Bool {
        id.range(of: #"^[A-Za-z0-9_-]{8,64}$"#, options: .regularExpression) != nil
    }

    public static func make() -> String {
        UUID().uuidString.lowercased()
    }
}

/// When to send a registration: once per connection that negotiated
/// push.v1, and again when the token or the permission changes on it.
public struct PushRegistrar: Equatable, Sendable {
    public struct Facts: Equatable, Sendable {
        public var token: String
        public var authorized: Bool
        public var kinds: [String: Bool]

        public init(token: String, authorized: Bool, kinds: [String: Bool] = [:]) {
            self.token = token
            self.authorized = authorized
            self.kinds = kinds
        }
    }

    /// What this connection was last sent.
    public private(set) var sent: Facts?

    public init() {}

    /// A new connection: nothing sent on it yet.
    public mutating func connected() { sent = nil }

    /// Whether `facts` should be sent now; records them when so.
    public mutating func shouldSend(_ facts: Facts?) -> Bool {
        // Notifications turned off are sent too (once): the gateway then
        // drops a registration an earlier connection made.
        guard let facts, facts != sent else { return false }
        sent = facts
        return true
    }
}

// MARK: Client -> gateway

public struct PushPresenceOut: Encodable, Sendable {
    public let type = "push_presence"
    public var state: String

    public init(active: Bool) { state = active ? "active" : "inactive" }
}

public struct PushRegisterOut: Encodable, Sendable {
    public let type = "push_register"
    public var requestID: String
    public var deviceID: String
    public var platform: String
    public var topic: String
    public var environment: String
    public var token: String
    public var deviceName: String?
    public var appVersion: String?
    public var osVersion: String?
    public var kinds: [String: Bool]?
    public var authorized: Bool

    enum CodingKeys: String, CodingKey {
        case type, platform, topic, environment, token, kinds, authorized
        case requestID = "request_id"
        case deviceID = "device_id"
        case deviceName = "device_name"
        case appVersion = "app_version"
        case osVersion = "os_version"
    }

    public init(
        requestID: String, deviceID: String, platform: String, topic: String, environment: PushEnvironment,
        token: String, deviceName: String? = nil, appVersion: String? = nil, osVersion: String? = nil,
        kinds: [String: Bool]? = nil, authorized: Bool = true
    ) {
        self.requestID = requestID
        self.deviceID = deviceID
        self.platform = platform
        self.topic = topic
        self.environment = environment.rawValue
        self.token = token
        self.deviceName = deviceName
        self.appVersion = appVersion
        self.osVersion = osVersion
        self.kinds = kinds
        self.authorized = authorized
    }
}

/// Forgets this install on the gateway.
public struct PushUnregisterOut: Encodable, Sendable {
    public let type = "push_unregister"
    public var requestID: String
    public var deviceID: String

    enum CodingKeys: String, CodingKey {
        case type
        case requestID = "request_id"
        case deviceID = "device_id"
    }

    public init(requestID: String, deviceID: String) {
        self.requestID = requestID
        self.deviceID = deviceID
    }
}

public struct PushTestOut: Encodable, Sendable {
    public let type = "push_test"
    public var requestID: String
    public var deviceID: String

    enum CodingKeys: String, CodingKey {
        case type
        case requestID = "request_id"
        case deviceID = "device_id"
    }

    public init(requestID: String, deviceID: String) {
        self.requestID = requestID
        self.deviceID = deviceID
    }
}

public struct PushResolveOut: Encodable, Sendable {
    public let type = "push_resolve"
    public var requestID: String
    public var nid: String

    enum CodingKeys: String, CodingKey {
        case type, nid
        case requestID = "request_id"
    }

    public init(requestID: String, nid: String) {
        self.requestID = requestID
        self.nid = nid
    }
}

// MARK: Gateway -> client

public struct PushResultIn: Decodable, Equatable, Sendable {
    public var requestID: String
    public var ok: Bool
    public var code: String
    public var message: String
    public var deviceID: String
    public var environment: String

    enum CodingKeys: String, CodingKey {
        case ok, code, message, environment
        case requestID = "request_id"
        case deviceID = "device_id"
    }

    public init(requestID: String, ok: Bool, code: String = "", message: String = "", deviceID: String = "",
                environment: String = "") {
        self.requestID = requestID
        self.ok = ok
        self.code = code
        self.message = message
        self.deviceID = deviceID
        self.environment = environment
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        requestID = (try? c.decodeIfPresent(String.self, forKey: .requestID)) ?? ""
        ok = (try? c.decodeIfPresent(Bool.self, forKey: .ok)) ?? false
        code = (try? c.decodeIfPresent(String.self, forKey: .code)) ?? ""
        message = (try? c.decodeIfPresent(String.self, forKey: .message)) ?? ""
        deviceID = (try? c.decodeIfPresent(String.self, forKey: .deviceID)) ?? ""
        environment = (try? c.decodeIfPresent(String.self, forKey: .environment)) ?? ""
    }
}

public struct PushResolvedIn: Decodable, Equatable, Sendable {
    public var requestID: String
    public var found: Bool
    public var kind: String
    public var threadID: String

    enum CodingKeys: String, CodingKey {
        case found, kind
        case requestID = "request_id"
        case threadID = "thread_id"
    }

    public init(requestID: String, found: Bool, kind: String = "", threadID: String = "") {
        self.requestID = requestID
        self.found = found
        self.kind = kind
        self.threadID = threadID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        requestID = (try? c.decodeIfPresent(String.self, forKey: .requestID)) ?? ""
        found = (try? c.decodeIfPresent(Bool.self, forKey: .found)) ?? false
        kind = (try? c.decodeIfPresent(String.self, forKey: .kind)) ?? ""
        threadID = (try? c.decodeIfPresent(String.self, forKey: .threadID)) ?? ""
    }
}

/// The words shown for a `push_result` refusal.
public enum PushResultText {
    public static func describe(_ result: PushResultIn) -> String {
        if result.ok { return "Sent. It should arrive in a few seconds." }
        switch result.code {
        case "unsupported_topic": return "The gateway is not set up to notify this app."
        case "unsupported_environment":
            return "The gateway has no Apple key for this kind of build (\(result.environment.isEmpty ? "this one" : result.environment))."
        case "too_many_devices": return "Too many devices are registered. Remove one with conduit push remove."
        case "rate_limited": return "Too many tries. Wait a while and try again."
        case "not_found": return "This device is not registered yet."
        case "refused": return result.message.isEmpty ? "Apple refused the notification." : result.message
        case "not_allowed", "unavailable": return "Push notifications are not available on this gateway."
        default: return result.message.isEmpty ? "The gateway could not send it." : result.message
        }
    }
}
