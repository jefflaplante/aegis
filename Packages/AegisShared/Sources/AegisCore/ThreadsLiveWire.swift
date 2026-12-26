import Foundation

// Thread sync Phase 3 (`threads.live.v1`; Conduit's docs/rich-client.md
// "Live mirror, steering, interrupt"): another device's turn mirrored as
// it streams, cross-device steering, interrupt, and approvals on every
// device. All of the wire for it is here (plus the `live` field the turn
// frames in Protocol.swift carry, and `ChatMessageOut.mode` /
// `SessionSwitchOut.history`). Every field is optional: a gateway without
// Phase 3 sends none of it, and the frames read exactly as before.

extension Capability {
    /// Asked for in `client_hello` only when `gateway_info.supports` offers
    /// it; honoured only next to `threads.v1`. No frame confirms it.
    public static let threadsLiveV1 = "threads.live.v1"
}

/// `chat_message.mode`.
public enum ChatMode {
    /// Stop the session's running turn (and those queued behind it), then
    /// run this message. Sent only on a live connection.
    public static let interrupt = "interrupt"
}

/// What a connection asks for: what this build declares, plus
/// `threads.live.v1` when the gateway offers it (and `threads.v1` is
/// declared too).
public enum ThreadsLive {
    public static func capabilities(_ declared: [String], supports: [String]?) -> [String] {
        guard declared.contains(Capability.threadsV1), supports?.contains(Capability.threadsLiveV1) == true,
              !declared.contains(Capability.threadsLiveV1) else { return declared }
        return declared + [Capability.threadsLiveV1]
    }

    /// Whether this connection is live: offered by the gateway and asked
    /// for here.
    public static func negotiated(declared: [String], supports: [String]?) -> Bool {
        declared.contains(Capability.threadsLiveV1) && supports?.contains(Capability.threadsLiveV1) == true
    }
}

/// Frames that carry the Phase 3 fields.
public protocol LiveStamped {
    var live: LiveFields? { get set }
}

/// The Phase 3 fields of a turn's frames (`stream_start`, `stream_delta`,
/// `tool_event`, `stream_end`, the turn's `error_response`, and
/// `command_response`). `message_id` on `command_response` `steered` and
/// the ids on `stream_start`/`stream_end` reach every connection; the rest
/// only live ones.
public struct LiveFields: Decodable, Equatable, Sendable {
    /// Per turn (`request_id`), from 1, strictly increasing.
    public var seq: Int?
    /// This connection did not start the turn.
    public var mirror: Bool
    /// The client name of the device that started the turn (or that stopped
    /// it, on a cancelled `stream_end`; or that answered, on an approval).
    public var by: String?
    /// Part of a late join's catch-up.
    public var catchup: Bool
    /// Catch-up `stream_start`: the beginning of the turn was dropped.
    /// Catch-up `tool_event`: its args or result were cut to 2 KiB (the
    /// stored history has the whole result). Catch-up `command_response`
    /// `approval`: the prompt's text was cut to 4 KiB.
    public var truncated: Bool
    /// `stream_end`: the turn was stopped; nothing of it was stored.
    public var cancelled: Bool
    /// Mirrored `stream_start`: the stored user message the turn answers.
    public var userMessage: HistoryMessage?
    /// `command_response` `approval` on a live connection: the code, on
    /// the prompt and on its result notice.
    public var approvalCode: String?
    /// An approval prompt: when it stops taking an answer (a gateway that
    /// says so; an older one only writes it in the prompt's text).
    public var approvalExpiresAt: Date?
    /// `command_response` `steered`: the stored row of the folded message.
    public var messageID: String?

    enum CodingKeys: String, CodingKey {
        case seq, mirror, by, catchup, truncated, cancelled
        case userMessage = "user_message"
        case approvalCode = "approval_code"
        case approvalExpiresAt = "approval_expires_at"
        case messageID = "message_id"
    }

    public init(
        seq: Int? = nil, mirror: Bool = false, by: String? = nil, catchup: Bool = false, truncated: Bool = false,
        cancelled: Bool = false, userMessage: HistoryMessage? = nil, approvalCode: String? = nil, messageID: String? = nil,
        approvalExpiresAt: Date? = nil
    ) {
        self.approvalExpiresAt = approvalExpiresAt
        self.seq = seq
        self.mirror = mirror
        self.by = by
        self.catchup = catchup
        self.truncated = truncated
        self.cancelled = cancelled
        self.userMessage = userMessage
        self.approvalCode = approvalCode
        self.messageID = messageID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) -> String? {
            let value = (try? c.decodeIfPresent(String.self, forKey: key)) ?? nil
            return (value ?? "").isEmpty ? nil : value
        }
        seq = (try? c.decodeIfPresent(Int.self, forKey: .seq)) ?? nil
        mirror = ((try? c.decodeIfPresent(Bool.self, forKey: .mirror)) ?? nil) ?? false
        by = text(.by)
        catchup = ((try? c.decodeIfPresent(Bool.self, forKey: .catchup)) ?? nil) ?? false
        truncated = ((try? c.decodeIfPresent(Bool.self, forKey: .truncated)) ?? nil) ?? false
        cancelled = ((try? c.decodeIfPresent(Bool.self, forKey: .cancelled)) ?? nil) ?? false
        userMessage = (try? c.decodeIfPresent(HistoryMessage.self, forKey: .userMessage)) ?? nil
        approvalCode = text(.approvalCode)
        approvalExpiresAt = text(.approvalExpiresAt).flatMap(Self.time)
        messageID = text(.messageID)
    }

    /// An RFC 3339 time, with or without fractions of a second.
    static func time(_ text: String) -> Date? {
        let whole = ISO8601DateFormatter()
        if let date = whole.date(from: text) { return date }
        let fine = ISO8601DateFormatter()
        fine.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fine.date(from: text)
    }

    /// The fields of a frame; nil when it carries none (a gateway or a
    /// connection without Phase 3).
    public static func read(_ data: Data) -> LiveFields? {
        guard let fields = try? JSONDecoder().decode(LiveFields.self, from: data), fields != LiveFields() else { return nil }
        return fields
    }

    /// The same, from the decoder the frame itself is being read from.
    static func read(from decoder: Decoder) -> LiveFields? {
        guard let fields = try? LiveFields(from: decoder), fields != LiveFields() else { return nil }
        return fields
    }
}

/// `thread_message`: a user message another device folded into the
/// running turn (`into_request_id`). It is a frame of that turn: `seq`
/// numbers it among the turn's frames, and a late joiner's catch-up
/// replays it with `catchup`. The device that sent it does not get it, so
/// its own count skips that number.
public struct ThreadLiveMessageIn: Decodable, Equatable, Sendable {
    public var sessionKey: String
    /// The folded message's own request.
    public var requestID: String?
    public var intoRequestID: String?
    public var steered: Bool
    public var by: String?
    public var message: HistoryMessage?
    public var seq: Int?
    public var catchup: Bool

    enum CodingKeys: String, CodingKey {
        case steered, by, message, seq, catchup
        case sessionKey = "session_key"
        case requestID = "request_id"
        case intoRequestID = "into_request_id"
    }

    public init(
        sessionKey: String, requestID: String? = nil, intoRequestID: String? = nil, steered: Bool = true,
        by: String? = nil, message: HistoryMessage?, seq: Int? = nil, catchup: Bool = false
    ) {
        self.sessionKey = sessionKey
        self.requestID = requestID
        self.intoRequestID = intoRequestID
        self.steered = steered
        self.by = by
        self.message = message
        self.seq = seq
        self.catchup = catchup
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sessionKey = (try? c.decodeIfPresent(String.self, forKey: .sessionKey)) ?? ""
        requestID = (try? c.decodeIfPresent(String.self, forKey: .requestID)) ?? nil
        intoRequestID = (try? c.decodeIfPresent(String.self, forKey: .intoRequestID)) ?? nil
        steered = ((try? c.decodeIfPresent(Bool.self, forKey: .steered)) ?? nil) ?? false
        by = (try? c.decodeIfPresent(String.self, forKey: .by)) ?? nil
        message = (try? c.decodeIfPresent(HistoryMessage.self, forKey: .message)) ?? nil
        seq = (try? c.decodeIfPresent(Int.self, forKey: .seq)) ?? nil
        catchup = ((try? c.decodeIfPresent(Bool.self, forKey: .catchup)) ?? nil) ?? false
    }

    /// Its place in the running turn, as the turn's other frames carry it.
    public var live: LiveFields? {
        guard let seq else { return nil }
        return LiveFields(seq: seq, mirror: true, catchup: catchup)
    }
}

/// `approval_resolved`: how an approval prompt stands. `resolving`: a
/// "yes" bound it and the action is being carried out (the final frame
/// follows). `reason`: why it was denied without a human "no"
/// (`turn_stopped`, `too_many_bad_replies`).
public struct ApprovalResolvedIn: Decodable, Equatable, Sendable {
    public var sessionKey: String
    public var approvalCode: String
    /// `approved`, `denied` or `expired`.
    public var decision: String
    /// The client name of the answer that bound it; absent for expiry and
    /// revocation.
    public var by: String?
    public var reason: String?
    public var resolving: Bool

    enum CodingKeys: String, CodingKey {
        case decision, by, reason, resolving
        case sessionKey = "session_key"
        case approvalCode = "approval_code"
    }

    public init(
        sessionKey: String, approvalCode: String, decision: String, by: String? = nil, reason: String? = nil,
        resolving: Bool = false
    ) {
        self.sessionKey = sessionKey
        self.approvalCode = approvalCode
        self.decision = decision
        self.by = by
        self.reason = reason
        self.resolving = resolving
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sessionKey = (try? c.decodeIfPresent(String.self, forKey: .sessionKey)) ?? ""
        approvalCode = ((try? c.decodeIfPresent(String.self, forKey: .approvalCode)) ?? nil) ?? ""
        decision = ((try? c.decodeIfPresent(String.self, forKey: .decision)) ?? nil) ?? ""
        by = (try? c.decodeIfPresent(String.self, forKey: .by)) ?? nil
        let reason = ((try? c.decodeIfPresent(String.self, forKey: .reason)) ?? nil) ?? ""
        self.reason = reason.isEmpty ? nil : reason
        resolving = ((try? c.decodeIfPresent(Bool.self, forKey: .resolving)) ?? nil) ?? false
    }
}
