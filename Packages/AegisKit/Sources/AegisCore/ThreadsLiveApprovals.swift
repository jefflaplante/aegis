import Foundation

// Approval cards (thread sync Phase 3, `threads.live.v1`): a turn's
// approval prompt shown as a card on every device of the sign-in that has
// the thread open, answered on any of them, and closed on all of them.

/// What a `command_response` `approval` with an `approval_code` is. The
/// prompt and its result notice ("Approved (CODE) and done: …") both carry
/// the code and nothing else tells them apart on the wire: a prompt that is
/// a frame of a turn carries `seq`, a prompt mirrored from another device
/// carries `mirror`, and a prompt raised outside a turn's delivery reaches
/// the starting device with neither, so its text (the gateway's fixed
/// first line) decides. A result notice never carries `seq` or `mirror`.
public enum ApprovalNotice {
    /// The first words of every prompt the gateway writes.
    public static let promptPrefix = "APPROVAL NEEDED"

    public static func isPrompt(text: String, live: LiveFields?) -> Bool {
        if live?.seq != nil || live?.mirror == true { return true }
        return text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(promptPrefix)
    }
}

/// An approval prompt shown as a card.
public struct ApprovalCard: Equatable, Sendable, Identifiable {
    public enum State: Equatable, Sendable {
        case open
        /// Answered here; waiting for the gateway.
        case answering(approve: Bool)
        /// A "yes" bound it (here or on `by`); the action is running.
        case resolving(by: String?)
        case approved(by: String?)
        case denied(by: String?)
        case expired
        /// Denied without a human "no": its turn was stopped
        /// (`turn_stopped`) or too many wrong codes were sent
        /// (`too_many_bad_replies`).
        case cancelled(reason: String?)
        /// Its result notice came but not (yet) its final state.
        case closed
    }

    public var code: String
    public var sessionKey: String
    /// The gateway's prompt.
    public var text: String
    /// The gateway cut the prompt's text (a catch-up keeps 4 KiB): the cut
    /// part is the end of what would run, so it is not approved from here.
    public var truncated: Bool
    /// The device whose turn asks.
    public var by: String?
    /// The turn that asked: set only for a prompt that was a numbered
    /// frame of a running turn, so only that turn's stop closes it.
    public var turn: String?
    public var state: State
    /// The gateway's final word on it; a later frame changes nothing.
    public var settled: Bool
    /// This device answered, and another answer had already bound it.
    public var alreadyAnswered: Bool
    /// The result notice ("Approved (CODE) and done: …").
    public var result: String?
    /// When it stopped waiting for an answer (approved, denied, expired,
    /// cancelled, closed); it leaves the strip a while after.
    public var doneAt: Date?
    /// When the gateway stops taking an answer, when it said so.
    public var expiresAt: Date? = nil

    /// The prompt as the card shows it. With the time known the card
    /// counts down itself, so the gateway's closing "Expires in 5m0s
    /// (13:51:02)." (true only when it was written) is left out.
    public var shownText: String {
        guard expiresAt != nil, let range = text.range(of: " Expires in ", options: .backwards) else { return text }
        let tail = text[range.upperBound...]
        guard !tail.contains("\n"), tail.count < 60 else { return text }
        return String(text[..<range.lowerBound])
    }

    /// "Expires in 4:59" while the card waits; nil with no time known or
    /// once it no longer waits. At zero the gateway's word is awaited.
    public func countdown(now: Date = Date()) -> String? {
        guard isOpen, let expiresAt else { return nil }
        let left = Int(expiresAt.timeIntervalSince(now).rounded(.up))
        guard left > 0 else { return "Expiring\u{2026}" }
        let hours = left / 3600, minutes = left % 3600 / 60, seconds = left % 60
        let clock = hours > 0
            ? "\(hours):" + String(format: "%02d:%02d", minutes, seconds)
            : "\(minutes):" + String(format: "%02d", seconds)
        return "Expires in \(clock)"
    }

    public var id: String { code }

    /// Still waiting for an answer.
    public var isOpen: Bool { state == .open }

    /// Deny is offered: open, on a live connection (the gateway takes an
    /// answer to a WebSocket ticket from any live connection of the
    /// sign-in, the reconnected one included).
    public func canAnswer(live: Bool) -> Bool { isOpen && live }

    /// Approve is offered too: never for a prompt the gateway shortened.
    public func canApprove(live: Bool) -> Bool { canAnswer(live: live) && !truncated }
}

/// The approval cards of this identity. Cleared when the identity changes;
/// the gateway never sends another principal's prompts.
public struct ApprovalCards: Equatable, Sendable {
    /// Past this many cards the oldest that no longer waits for an answer
    /// goes; a card waiting for an answer is never dropped.
    public static let maxCards = 20
    /// How long a card that no longer waits stays on screen.
    public static let doneLinger: TimeInterval = 20
    /// Cards shown in a thread before "+k more".
    public static let visibleLimit = 3

    public private(set) var cards: [ApprovalCard] = []

    public init() {}

    public func cards(in sessionKey: String) -> [ApprovalCard] { cards.filter { $0.sessionKey == sessionKey } }

    public func card(_ code: String) -> ApprovalCard? { cards.first { $0.code == code } }

    /// The cards a thread shows: all when expanded or few, else the newest
    /// `visibleLimit` and how many more there are.
    public func visible(in sessionKey: String, expanded: Bool) -> (cards: [ApprovalCard], more: Int) {
        let all = cards(in: sessionKey)
        guard !expanded, all.count > Self.visibleLimit else { return (all, 0) }
        return (Array(all.suffix(Self.visibleLimit)), all.count - Self.visibleLimit)
    }

    /// A prompt with its code (`command_response` `approval` on a live
    /// connection). One card per code: the same prompt again (a catch-up
    /// after a reconnect) gives a card still open its whole text when this
    /// copy has it.
    public mutating func prompt(
        code: String, sessionKey: String, text: String, by: String?, turn: String? = nil, truncated: Bool = false,
        expiresAt: Date? = nil
    ) {
        guard !code.isEmpty else { return }
        if let index = cards.firstIndex(where: { $0.code == code }) {
            guard cards[index].isOpen else { return }
            if cards[index].truncated, !truncated {
                cards[index].text = text
                cards[index].truncated = false
            }
            if cards[index].turn == nil { cards[index].turn = turn }
            if cards[index].expiresAt == nil { cards[index].expiresAt = expiresAt }
            return
        }
        cards.append(ApprovalCard(
            code: code, sessionKey: sessionKey, text: text, truncated: truncated, by: by, turn: turn, state: .open,
            settled: false, alreadyAnswered: false, result: nil, doneAt: nil, expiresAt: expiresAt))
        // Evict the oldest card that no longer waits; one that waits for
        // an answer (or for its action) is never dropped.
        while cards.count > Self.maxCards, let old = cards.firstIndex(where: { $0.doneAt != nil }) {
            cards.remove(at: old)
        }
    }

    /// An explicit tap on Approve or Deny: the reply to send, or nil when
    /// the card may not be answered that way from here.
    public mutating func answer(_ code: String, approve: Bool, live: Bool) -> String? {
        guard let index = cards.firstIndex(where: { $0.code == code }),
              approve ? cards[index].canApprove(live: live) : cards[index].canAnswer(live: live) else { return nil }
        cards[index].state = .answering(approve: approve)
        return ApprovalReply.text(approve: approve, code: code)
    }

    /// A reply typed in the message box ("approve CODE") answers its card.
    public mutating func typed(_ text: String, live: Bool) {
        guard let reply = ApprovalReply.parse(text),
              let index = cards.firstIndex(where: { $0.code == reply.code }), cards[index].canAnswer(live: live) else { return }
        cards[index].state = .answering(approve: reply.approve)
    }

    /// The reply could not be sent: the card is open again.
    public mutating func answerFailed(_ code: String) {
        guard let index = cards.firstIndex(where: { $0.code == code }), case .answering = cards[index].state else { return }
        cards[index].state = .open
    }

    /// `approval_resolved`. Ignored for a code without a card (a joiner
    /// that was not sent the prompt). `resolving` never undoes a final
    /// state; the gateway's final state replaces anything this device
    /// assumed (a stopped turn, a result notice). `ownName`: this
    /// device's client name, to tell a lost race from a won one.
    public mutating func resolved(
        code: String, decision: String, by: String?, reason: String? = nil, resolving: Bool = false, ownName: String? = nil,
        now: Date = Date()
    ) {
        guard let index = cards.firstIndex(where: { $0.code == code }), !cards[index].settled else { return }
        let who = MirrorText.clean(by)
        if case .answering = cards[index].state, let who = who, who != MirrorText.clean(ownName) {
            cards[index].alreadyAnswered = true
        }
        if resolving {
            cards[index].state = .resolving(by: who)
            cards[index].doneAt = nil
            return
        }
        cards[index].settled = true
        cards[index].doneAt = now
        let why: String? = (reason ?? "").isEmpty ? nil : reason
        switch decision {
        case "approved":
            cards[index].state = .approved(by: who)
        case "denied":
            cards[index].state = why == nil ? .denied(by: who) : .cancelled(reason: why)
        case "expired":
            cards[index].state = .expired
        default:
            cards[index].state = .closed
        }
    }

    /// The result notice of a code (it carries the code on a live
    /// connection): kept on its card instead of a second notice. True
    /// when a card took it. A card still waiting no longer is.
    @discardableResult
    public mutating func result(code: String, text: String, now: Date = Date()) -> Bool {
        guard let index = cards.firstIndex(where: { $0.code == code }) else { return false }
        cards[index].result = text
        if !cards[index].settled {
            switch cards[index].state {
            case .open, .answering, .resolving:
                cards[index].state = .closed
                cards[index].doneAt = now
            default:
                break
            }
        }
        return true
    }

    /// A turn was stopped (its cancelled `stream_end`): the gateway
    /// revokes its pending approvals at the stop, so its cards that are
    /// still open close now. The `approval_resolved` for them may come
    /// before this (the card is then settled and stays as it is) or after
    /// (it settles the card). A prompt not numbered in a turn has no
    /// `turn` and is closed only by its own resolution.
    public mutating func turnStopped(_ requestID: String, now: Date = Date()) {
        for index in cards.indices where cards[index].turn == requestID && !cards[index].settled {
            switch cards[index].state {
            case .open, .answering:
                cards[index].state = .cancelled(reason: ApprovalCards.turnStopped)
                cards[index].doneAt = now
            default:
                break
            }
        }
    }

    /// The connection dropped: an answer that was on its way is not known
    /// to have arrived, so its card waits again.
    public mutating func connectionLost() {
        for index in cards.indices {
            if case .answering = cards[index].state { cards[index].state = .open }
        }
    }

    /// Cards that stopped waiting `doneLinger` ago leave. True when any
    /// did.
    @discardableResult
    public mutating func prune(now: Date = Date()) -> Bool {
        let before = cards.count
        cards.removeAll { card in card.doneAt.map { now.timeIntervalSince($0) >= Self.doneLinger } ?? false }
        return cards.count != before
    }

    /// Some card will leave by itself.
    public var lingering: Bool { cards.contains { $0.doneAt != nil } }

    /// Closed by hand: only a card that no longer waits for an answer.
    public mutating func dismiss(_ code: String) {
        cards.removeAll { $0.code == code && $0.doneAt != nil }
    }

    public mutating func clear() { cards = [] }

    public static let turnStopped = "turn_stopped"
    public static let tooManyBadReplies = "too_many_bad_replies"

    /// How a card reads below its prompt. `live`: this connection may
    /// answer.
    public static func line(_ card: ApprovalCard, live: Bool = true) -> String {
        let state: String
        switch card.state {
        case .open:
            if !live {
                state = "Not answerable from this connection"
            } else if card.truncated {
                state = "The request was shortened here. Approve it on the device that started it, or deny."
            } else {
                state = "Waiting for an answer"
            }
        case .answering(let approve):
            state = approve ? "Approving\u{2026}" : "Denying\u{2026}"
        case .resolving(let by):
            state = "Approved" + on(by) + ", running\u{2026}"
        case .approved(let by):
            state = "Approved" + on(by)
        case .denied(let by):
            state = "Denied" + on(by)
        case .expired:
            state = "Expired"
        case .cancelled(let reason):
            if reason == turnStopped {
                state = "Cancelled: the turn was stopped"
            } else if reason == tooManyBadReplies {
                state = "Cancelled: too many wrong codes"
            } else {
                state = "Cancelled"
            }
        case .closed:
            state = "Answered"
        }
        return card.alreadyAnswered ? "Already answered. " + state : state
    }

    private static func on(_ by: String?) -> String { by.map { " on \($0)" } ?? "" }
}
