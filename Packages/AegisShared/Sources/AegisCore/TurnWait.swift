import Foundation

// Why a turn is waiting (`turn.wait.v1`; Conduit's docs/rich-client.md
// "Waiting turns"): the model takes only so many requests at once, and a
// person who waits is told so instead of being left to think it is slow.

extension Capability {
    /// Asked for in `client_hello` only when `gateway_info.supports` offers
    /// it. No frame confirms it.
    public static let turnWaitV1 = "turn.wait.v1"
}

public enum TurnWaitNegotiation {
    public static func capabilities(_ declared: [String], supports: [String]?) -> [String] {
        guard supports?.contains(Capability.turnWaitV1) == true, !declared.contains(Capability.turnWaitV1) else { return declared }
        return declared + [Capability.turnWaitV1]
    }
}

/// `turn_wait`: what a turn waits for now. The latest frame of a session
/// counts; one without a reason ends the wait, and so does the turn's end.
public struct TurnWaitIn: Decodable, Equatable, Sendable {
    public var sessionKey: String
    public var requestID: String?
    /// `model`, `own_chat`, `provider_busy`, `model_loading`; "" when over.
    public var reason: String
    /// How many requests go first (`model`). Never whose.
    public var ahead: Int
    /// It has taken half a minute: time to offer Stop.
    public var long: Bool
    /// The gateway's words, for a reason this build does not know.
    public var text: String

    enum CodingKeys: String, CodingKey {
        case reason, ahead, long, text
        case sessionKey = "session_key"
        case requestID = "request_id"
    }

    public init(sessionKey: String, requestID: String? = nil, reason: String, ahead: Int = 0, long: Bool = false, text: String = "") {
        self.sessionKey = sessionKey
        self.requestID = requestID
        self.reason = reason
        self.ahead = ahead
        self.long = long
        self.text = text
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sessionKey = ((try? c.decodeIfPresent(String.self, forKey: .sessionKey)) ?? nil) ?? ""
        requestID = (try? c.decodeIfPresent(String.self, forKey: .requestID)) ?? nil
        reason = ((try? c.decodeIfPresent(String.self, forKey: .reason)) ?? nil) ?? ""
        ahead = max(0, ((try? c.decodeIfPresent(Int.self, forKey: .ahead)) ?? nil) ?? 0)
        long = ((try? c.decodeIfPresent(Bool.self, forKey: .long)) ?? nil) ?? false
        text = ((try? c.decodeIfPresent(String.self, forKey: .text)) ?? nil) ?? ""
    }

    public var isOver: Bool { reason.isEmpty }

    /// The wait in words, as every device shows it.
    public var line: String {
        switch reason {
        case "model":
            return ahead == 0 ? "Waiting for the model: you're next" : "Waiting for the model: \(ahead) ahead of you"
        case "own_chat": return "Waiting for your other conversation to finish"
        case "provider_busy": return "The model server is busy; trying again"
        case "model_loading": return "The model is still loading"
        default: return text.isEmpty ? "Waiting" : String(text.prefix(120))
        }
    }

    /// The same said aloud, once: without a number that has changed by the
    /// time it is heard.
    public var spoken: String {
        switch reason {
        case "model", "provider_busy": return "The model is busy. One moment."
        case "own_chat": return "I'm still busy in your other conversation. One moment."
        case "model_loading": return "The model is still loading. One moment."
        default: return "One moment."
        }
    }
}
