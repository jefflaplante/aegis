import Foundation

// The shared focus timer (Conduit's docs/rich-client.md "Focus timer",
// `focus.v1`). The gateway keeps one timer per person: a change made from
// its current revision is accepted, any other is answered with the state
// it lost to. The rules of the timer are the app's (AegisFocus).

extension Capability {
    /// This client shares the focus timer.
    public static let focusV1 = "focus.v1"
}

/// focus.v1 is declared only where the gateway offers it.
public enum FocusNegotiation {
    public static func capabilities(_ declared: [String], supports: [String]?) -> [String] {
        guard supports?.contains(Capability.focusV1) == true, !declared.contains(Capability.focusV1) else {
            return declared
        }
        return declared + [Capability.focusV1]
    }
}

/// The timer on the wire. Times are milliseconds since 1970 on the
/// gateway's clock, lengths milliseconds, the day the person's own date.
public struct FocusWire: Codable, Equatable, Sendable {
    public var phase: String
    public var state: String
    public var endsAt: Int64?
    public var remaining: Int64?
    public var length: Int64
    public var span: Int64
    public var completed: Int
    public var day: String
    public var counted: Bool?
    public var focusMinutes: Int
    public var shortBreakMinutes: Int
    public var longBreakMinutes: Int

    enum CodingKeys: String, CodingKey {
        case phase, state, completed, day, counted
        case endsAt = "ends_at"
        case remaining = "remaining_ms"
        case length = "length_ms"
        case span = "span_ms"
        case focusMinutes = "focus_min"
        case shortBreakMinutes = "short_break_min"
        case longBreakMinutes = "long_break_min"
    }

    public init(
        phase: String, state: String, endsAt: Int64? = nil, remaining: Int64? = nil, length: Int64, span: Int64,
        completed: Int, day: String, counted: Bool? = nil, focusMinutes: Int, shortBreakMinutes: Int,
        longBreakMinutes: Int
    ) {
        self.phase = phase
        self.state = state
        self.endsAt = endsAt
        self.remaining = remaining
        self.length = length
        self.span = span
        self.completed = completed
        self.day = day
        self.counted = counted
        self.focusMinutes = focusMinutes
        self.shortBreakMinutes = shortBreakMinutes
        self.longBreakMinutes = longBreakMinutes
    }
}

// MARK: Client -> gateway

/// Names the install behind the connection and asks for the timer.
public struct FocusGetOut: Encodable, Equatable, Sendable {
    public let type = "focus_get"
    public var deviceID: String

    enum CodingKeys: String, CodingKey {
        case type
        case deviceID = "device_id"
    }

    public init(deviceID: String) { self.deviceID = deviceID }
}

public struct FocusUpdateOut: Encodable, Equatable, Sendable {
    public let type = "focus_update"
    public var requestID: String
    public var opID: String
    public var baseRev: Int64
    public var actedAt: Int64
    public var deviceID: String
    /// Only the day's count goes up.
    public var countOnly: Bool
    public var state: FocusWire

    enum CodingKeys: String, CodingKey {
        case type, state
        case requestID = "request_id"
        case opID = "op_id"
        case baseRev = "base_rev"
        case actedAt = "acted_at"
        case deviceID = "device_id"
        case countOnly = "count_only"
    }

    public init(
        requestID: String, opID: String, baseRev: Int64, actedAt: Int64, deviceID: String, countOnly: Bool = false,
        state: FocusWire
    ) {
        self.requestID = requestID
        self.opID = opID
        self.baseRev = baseRev
        self.actedAt = actedAt
        self.deviceID = deviceID
        self.countOnly = countOnly
        self.state = state
    }
}

/// An ActivityKit push token of this install; an empty one is forgotten.
public struct FocusActivityTokenOut: Encodable, Equatable, Sendable {
    public enum Kind: String, Encodable, Sendable { case start, update }

    public let type = "focus_activity_token"
    public var requestID: String
    public var deviceID: String
    public var kind: Kind
    public var token: String
    public var environment: String
    public var topic: String
    public var activityID: String

    enum CodingKeys: String, CodingKey {
        case type, kind, token, environment, topic
        case requestID = "request_id"
        case deviceID = "device_id"
        case activityID = "activity_id"
    }

    public init(
        requestID: String, deviceID: String, kind: Kind, token: String, environment: PushEnvironment, topic: String,
        activityID: String = ""
    ) {
        self.requestID = requestID
        self.deviceID = deviceID
        self.kind = kind
        self.token = token
        self.environment = environment.rawValue
        self.topic = topic
        self.activityID = activityID
    }
}

// MARK: Gateway -> client

/// The timer as the gateway has it: focus_state, and in focus_result.
public struct FocusSnapshot: Decodable, Equatable, Sendable {
    /// 0, with no state: nobody has used it yet.
    public var rev: Int64
    /// The install that changed it last.
    public var by: String
    public var actedAt: Int64
    public var opID: String
    /// The gateway's clock.
    public var now: Int64
    public var state: FocusWire?

    enum CodingKeys: String, CodingKey {
        case rev, by, now, state
        case actedAt = "acted_at"
        case opID = "op_id"
    }

    public init(rev: Int64, by: String = "", actedAt: Int64 = 0, opID: String = "", now: Int64 = 0, state: FocusWire? = nil) {
        self.rev = rev
        self.by = by
        self.actedAt = actedAt
        self.opID = opID
        self.now = now
        self.state = state
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rev = (try? c.decodeIfPresent(Int64.self, forKey: .rev)) ?? 0
        by = (try? c.decodeIfPresent(String.self, forKey: .by)) ?? ""
        actedAt = (try? c.decodeIfPresent(Int64.self, forKey: .actedAt)) ?? 0
        opID = (try? c.decodeIfPresent(String.self, forKey: .opID)) ?? ""
        now = (try? c.decodeIfPresent(Int64.self, forKey: .now)) ?? 0
        state = try? c.decodeIfPresent(FocusWire.self, forKey: .state)
    }
}

public struct FocusResultIn: Decodable, Equatable, Sendable {
    public var requestID: String
    public var ok: Bool
    public var code: String
    public var snapshot: FocusSnapshot

    enum CodingKeys: String, CodingKey {
        case ok, code
        case requestID = "request_id"
    }

    public init(requestID: String, ok: Bool, code: String = "", snapshot: FocusSnapshot) {
        self.requestID = requestID
        self.ok = ok
        self.code = code
        self.snapshot = snapshot
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        requestID = (try? c.decodeIfPresent(String.self, forKey: .requestID)) ?? ""
        ok = (try? c.decodeIfPresent(Bool.self, forKey: .ok)) ?? false
        code = (try? c.decodeIfPresent(String.self, forKey: .code)) ?? ""
        snapshot = try FocusSnapshot(from: decoder)
    }
}
