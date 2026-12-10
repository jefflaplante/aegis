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
    /// The gateway cut the prompt's text (a catch-up keeps 4 KiB).
    public var truncated: Bool
    /// The device whose turn asks.
    public var by: String?
    /// The turn that asked, when it was running here as the prompt came.
    public var turn: String?
    public var state: State
    /// The prompt came on this connection: only then may it be answered
    /// from this card (the gateway takes an answer only from a connection
    /// it showed the prompt to).
    public var shownHere: Bool
    /// The gateway's final word on it; a later frame changes nothing.
    public var settled: Bool
    /// This device answered, and another answer had already bound it.
    public var alreadyAnswered: Bool
    /// The result notice ("Approved (CODE) and done: …").
    public var result: String?

    public var id: String { code }

    /// Approve and Deny are offered.
    public var isOpen: Bool { state == .open && shownHere }
}

/// The approval cards of this identity. Cleared when the identity changes;
/// the gateway never sends another principal's prompts.
public struct ApprovalCards: Equatable, Sendable {
    public static let maxCards = 20

    public private(set) var cards: [ApprovalCard] = []

    public init() {}

    public func cards(in sessionKey: String) -> [ApprovalCard] { cards.filter { $0.sessionKey == sessionKey } }

    public func card(_ code: String) -> ApprovalCard? { cards.first { $0.code == code } }

    /// A prompt with its code (`command_response` `approval` on a live
    /// connection). One card per code: the same prompt again (a catch-up
    /// after a reconnect) makes a card that is still open answerable
    /// here again, with its whole text if this copy has it.
    public mutating func prompt(
        code: String, sessionKey: String, text: String, by: String?, turn: String? = nil, truncated: Bool = false
    ) {
        guard !code.isEmpty else { return }
        if let index = cards.firstIndex(where: { $0.code == code }) {
            guard cards[index].state == .open else { return }
            cards[index].shownHere = true
            if cards[index].truncated, !truncated {
                cards[index].text = text
                cards[index].truncated = false
            }
            if cards[index].turn == nil { cards[index].turn = turn }
            return
        }
        cards.append(ApprovalCard(
            code: code, sessionKey: sessionKey, text: text, truncated: truncated, by: by, turn: turn, state: .open,
            shownHere: true, settled: false, alreadyAnswered: false, result: nil))
        if cards.count > Self.maxCards { cards.removeFirst(cards.count - Self.maxCards) }
    }

    /// An explicit tap on Approve or Deny: the reply to send, or nil when
    /// the card may not be answered from here.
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

    /// `approval_resolved`. Ignored for a code without a card (a joiner
    /// that was not sent the prompt). `resolving` never undoes a final
    /// state; the gateway's final state replaces anything this device
    /// assumed (a stopped turn, a result notice). `ownName`: this
    /// device's client name, to tell a lost race from a won one.
    public mutating func resolved(
        code: String, decision: String, by: String?, reason: String? = nil, resolving: Bool = false, ownName: String? = nil
    ) {
        guard let index = cards.firstIndex(where: { $0.code == code }), !cards[index].settled else { return }
        let who = MirrorText.clean(by)
        if case .answering = cards[index].state, let who = who, who != MirrorText.clean(ownName) {
            cards[index].alreadyAnswered = true
        }
        if resolving {
            cards[index].state = .resolving(by: who)
            return
        }
        cards[index].settled = true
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
    /// when a card took it. A card still open is no longer answerable.
    @discardableResult
    public mutating func result(code: String, text: String) -> Bool {
        guard let index = cards.firstIndex(where: { $0.code == code }) else { return false }
        cards[index].result = text
        if !cards[index].settled {
            switch cards[index].state {
            case .open, .answering, .resolving: cards[index].state = .closed
            default: break
            }
        }
        return true
    }

    /// A turn was stopped (its cancelled `stream_end`): the gateway
    /// revokes its pending approvals at the stop, so its cards that are
    /// still open close now. The `approval_resolved` for them may come
    /// before this (the card is then settled and stays as it is) or after
    /// (it settles the card).
    public mutating func turnStopped(_ requestID: String) {
        for index in cards.indices where cards[index].turn == requestID && !cards[index].settled {
            switch cards[index].state {
            case .open, .answering: cards[index].state = .cancelled(reason: ApprovalCards.turnStopped)
            default: break
            }
        }
    }

    /// The connection dropped. A card still open stays on screen but may
    /// not be answered from it until the gateway shows its prompt again;
    /// an answer that was on its way is not known to have arrived.
    public mutating func connectionLost() {
        for index in cards.indices {
            switch cards[index].state {
            case .open, .answering:
                cards[index].state = .open
                cards[index].shownHere = false
            default:
                break
            }
        }
    }

    public mutating func clear() { cards = [] }

    public static let turnStopped = "turn_stopped"
    public static let tooManyBadReplies = "too_many_bad_replies"

    /// How a card reads below its prompt.
    public static func line(_ card: ApprovalCard) -> String {
        let state: String
        switch card.state {
        case .open:
            state = card.shownHere ? "Waiting for an answer" : "Shown before reconnecting; answerable here once it is shown again"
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
