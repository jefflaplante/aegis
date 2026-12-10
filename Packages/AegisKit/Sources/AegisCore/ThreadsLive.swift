import Foundation

// The decisions of thread sync Phase 3 (wire: ThreadsLiveWire.swift): which
// turn frames to apply, what a mirrored turn shows, approval cards, and
// whether a message steers or interrupts.

/// The turns this connection is receiving, by `request_id`: each frame is
/// applied once and in order (`seq`), and a frame missing from the middle
/// is noticed so the transcript is read again from history rather than
/// guessed. Frames without `seq` (no Phase 3) are applied as before.
public struct LiveTurns: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case start, delta, tool, end, error, approval
    }

    public struct Turn: Equatable, Sendable {
        public var requestID: String
        /// The highest `seq` applied.
        public var highest: Int
        /// Another device started it.
        public var mirror: Bool
        /// The device it runs on.
        public var by: String?
        /// Its beginning was dropped before this device joined.
        public var truncated: Bool
        /// A frame went missing (a slow connection loses deltas): read
        /// history when it ends.
        public var gap: Bool
    }

    public enum Admission: Equatable, Sendable {
        /// Already applied, or of a turn that has ended.
        case drop
        /// Apply it; the turn as it stands (for `end`: as it ended).
        case apply(Turn?)
    }

    /// Turns that ended are remembered this long (by count), so a late
    /// duplicate is dropped.
    public static let rememberEnded = 64

    public private(set) var running: [String: Turn] = [:]
    private var ended: [String] = []

    public init() {}

    public mutating func admit(requestID: String, kind: Kind, live: LiveFields?) -> Admission {
        guard let seq = live?.seq, !requestID.isEmpty else { return .apply(nil) }
        if ended.contains(requestID) { return .drop }
        let live = live ?? LiveFields()
        var turn = running[requestID]
            ?? Turn(requestID: requestID, highest: 0, mirror: live.mirror, by: live.by, truncated: false, gap: false)
        guard seq > turn.highest else { return .drop }
        // Catch-up merges deltas (its seq jumps on purpose); the first
        // frame seen must be the start.
        if turn.highest == 0 {
            if kind != .start { turn.gap = true }
        } else if seq != turn.highest + 1, !live.catchup {
            turn.gap = true
        }
        turn.highest = seq
        if live.mirror { turn.mirror = true }
        if kind == .start {
            turn.truncated = live.truncated
            if let by = live.by { turn.by = by }
        }
        if kind == .end {
            running.removeValue(forKey: requestID)
            ended.append(requestID)
            if ended.count > Self.rememberEnded { ended.removeFirst(ended.count - Self.rememberEnded) }
            return .apply(turn)
        }
        running[requestID] = turn
        return .apply(turn)
    }

    /// The mirrored turn running in a session, if any (the newest).
    public func mirror(_ requestIDs: Set<String>) -> Turn? {
        running.values.filter { $0.mirror && requestIDs.contains($0.requestID) }.max { $0.highest < $1.highest }
    }

    /// A new connection: a running turn is caught up again from its start.
    public mutating func connectionLost() { running = [:] }

    public mutating func reset() { self = LiveTurns() }
}

/// What a mirrored turn says about itself.
public enum MirrorText {
    /// The device a turn runs on.
    public static func runningOn(_ by: String?) -> String {
        guard let by = clean(by) else { return "Running on another device" }
        return "Running on \(by)"
    }

    /// The notice for a stopped turn. `here`: this device stopped it.
    public static func stopped(by: String?, here: Bool) -> String {
        if here { return "Stopped." }
        guard let by = clean(by) else { return "Stopped on another device." }
        return "Stopped on \(by)."
    }

    /// A catch-up that misses the turn's beginning.
    public static let truncated = "Joined while it was running; the start of this reply comes when it ends."

    /// A client name as shown (it is another device's own words).
    public static func clean(_ by: String?) -> String? {
        let name = (by ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        return String(name.prefix(64))
    }
}

/// What became of a message sent while a turn was running.
public enum SteerNote {
    public static func text(command: String) -> String? {
        switch command {
        case "queued": return "Waiting for the running turn"
        case "steered": return "Added to the running turn"
        case "dropped": return "Dropped: the turn was stopped"
        default: return nil
        }
    }
}

/// Plain send or "Interrupt and send".
public enum SendChoice {
    /// "Interrupt and send" is offered only on a live connection, while a
    /// turn runs in the thread (here or on another device).
    public static func offersInterrupt(live: Bool, busy: Bool, busyElsewhere: Bool) -> Bool {
        live && (busy || busyElsewhere)
    }

    /// The `mode` a message goes with: never without a live connection.
    public static func mode(interrupt: Bool, live: Bool) -> String? {
        interrupt && live ? ChatMode.interrupt : nil
    }
}

/// An approval reply as the gateway reads it ("yes AB12CD", "no ab12cd",
/// "/approve AB12CD"): a code of six letters and digits, mixed.
public enum ApprovalReply {
    public static func parse(_ text: String) -> (approve: Bool, code: String)? {
        let pattern = #"^\s*/?(yes|y|approve|no|n|deny|reject|cancel)[\s:_-]+([A-Za-z0-9]{6})\s*[.!]?\s*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              let verbRange = Range(match.range(at: 1), in: text), let codeRange = Range(match.range(at: 2), in: text)
        else { return nil }
        let code = String(text[codeRange])
        guard code.contains(where: \.isLetter), code.contains(where: \.isNumber) else { return nil }
        let verb = text[verbRange].lowercased()
        return (["yes", "y", "approve"].contains(verb), code.uppercased())
    }

    /// The reply a card sends.
    public static func text(approve: Bool, code: String) -> String {
        (approve ? "yes " : "no ") + code
    }
}

/// An approval prompt shown as a card on every device with the session
/// open.
public struct ApprovalCard: Equatable, Sendable, Identifiable {
    public enum State: Equatable, Sendable {
        case open
        /// Answered here; waiting for `approval_resolved`.
        case answering(approve: Bool)
        /// `approved`, `denied` or `expired`, and the device that answered.
        case resolved(decision: String, by: String?)
    }

    public var code: String
    public var sessionKey: String
    /// The gateway's prompt.
    public var text: String
    /// The device whose turn asks.
    public var by: String?
    public var state: State

    public var id: String { code }

    public var isOpen: Bool { state == .open }
}

/// The approval cards of this identity. Cleared when the identity changes;
/// the gateway never sends another principal's prompts.
public struct ApprovalCards: Equatable, Sendable {
    public static let maxCards = 20

    public private(set) var cards: [ApprovalCard] = []

    public init() {}

    public func cards(in sessionKey: String) -> [ApprovalCard] { cards.filter { $0.sessionKey == sessionKey } }

    /// A prompt with its code (`command_response` `approval` on a live
    /// connection). Shown once per code.
    public mutating func prompt(code: String, sessionKey: String, text: String, by: String?) {
        guard !code.isEmpty, !cards.contains(where: { $0.code == code }) else { return }
        cards.append(ApprovalCard(code: code, sessionKey: sessionKey, text: text, by: by, state: .open))
        if cards.count > Self.maxCards { cards.removeFirst(cards.count - Self.maxCards) }
    }

    /// An explicit tap on Approve or Deny: the reply to send, or nil when
    /// the card is not open.
    public mutating func answer(_ code: String, approve: Bool) -> String? {
        guard let index = cards.firstIndex(where: { $0.code == code }), cards[index].isOpen else { return nil }
        cards[index].state = .answering(approve: approve)
        return ApprovalReply.text(approve: approve, code: code)
    }

    /// A reply typed in the message box ("approve CODE") answers its card.
    public mutating func typed(_ text: String) {
        guard let reply = ApprovalReply.parse(text),
              let index = cards.firstIndex(where: { $0.code == reply.code }), cards[index].isOpen else { return }
        cards[index].state = .answering(approve: reply.approve)
    }

    /// The reply could not be sent: the card is open again.
    public mutating func answerFailed(_ code: String) {
        guard let index = cards.firstIndex(where: { $0.code == code }), case .answering = cards[index].state else { return }
        cards[index].state = .open
    }

    public mutating func resolved(code: String, decision: String, by: String?) {
        guard let index = cards.firstIndex(where: { $0.code == code }) else { return }
        cards[index].state = .resolved(decision: decision, by: MirrorText.clean(by))
    }

    public mutating func clear() { cards = [] }

    /// How a resolved card reads.
    public static func line(_ card: ApprovalCard) -> String {
        switch card.state {
        case .open: return "Waiting for an answer"
        case .answering(let approve): return approve ? "Approving\u{2026}" : "Denying\u{2026}"
        case .resolved(let decision, let by):
            let on = by.map { " on \($0)" } ?? ""
            switch decision {
            case "approved": return "Approved" + on
            case "denied": return "Denied" + on
            case "expired": return "Expired"
            default: return "Answered" + on
            }
        }
    }
}
