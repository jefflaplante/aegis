import Foundation

// Which turn answers a question asked from the watch or aloud (thread sync
// Phase 3). A question sent while a turn runs is folded into that turn
// (steering), possibly one running on another device; its answer is then
// that turn's reply, not a turn of its own. After a dropped connection the
// answer comes from the turn caught up again, else from history, else the
// question fails in good time.

/// Questions waiting for an answer, and the turn whose reply answers each.
public struct AnswerRoutes: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// Asked on the watch: relayed back, or failed with a message.
        case watch
        /// Said aloud here: the answer is spoken.
        case voice
    }

    public struct Question: Equatable, Sendable {
        public var requestID: String
        public var threadID: String
        public var kind: Kind
        /// The turn whose reply answers it: its own, until it is folded
        /// into a running turn.
        public var turn: String
        /// Its stored row, once the gateway named it.
        public var userMessageID: String?
        /// The connection dropped while it waited.
        public var lostAt: Date?
        /// History was read for its answer.
        public var lookedUpAt: Date?
    }

    /// What to tell whoever asked.
    public enum Delivery: Equatable, Sendable {
        case reply(requestID: String, kind: Kind, text: String)
        case failed(requestID: String, kind: Kind, message: String)
    }

    /// How a turn ended.
    public enum Outcome: Equatable, Sendable {
        case reply(String)
        /// Stopped, or the turn failed: the message says which.
        case failed(String)
    }

    /// After a dropped connection.
    public enum Action: Equatable, Sendable {
        /// No live turn came back for it: read the thread's history.
        case lookUp(requestID: String, threadID: String)
        case deliver(Delivery)
    }

    public static let capacity = 16
    /// After reconnecting, how long a question waits for its turn to be
    /// caught up before history is read.
    public static let resumeGrace: TimeInterval = 8
    /// How long history may take to bring the answer.
    public static let lookUpWait: TimeInterval = 10
    /// How long a question waits for the connection to come back. Well
    /// under the watch's own two minutes.
    public static let offlineLimit: TimeInterval = 45

    public static let droppedMessage = "Your question was dropped: the running turn was stopped before it was answered."
    public static let noReplyMessage = "No answer came back after the connection to the gateway dropped."
    public static let offlineMessage = "The connection to the gateway dropped and did not come back."
    public static let emptyMessage = "The turn ended without an answer."

    public private(set) var questions: [Question] = []

    public init() {}

    /// A question sent from here that wants its answer relayed or spoken.
    public mutating func asked(_ requestID: String, threadID: String, kind: Kind) {
        guard !requestID.isEmpty else { return }
        questions.removeAll { $0.requestID == requestID }
        questions.append(Question(requestID: requestID, threadID: threadID, kind: kind, turn: requestID))
        if questions.count > Self.capacity { questions.removeFirst(questions.count - Self.capacity) }
    }

    public func question(_ requestID: String) -> Question? { questions.first { $0.requestID == requestID } }

    /// The gateway named the question's stored row.
    public mutating func stored(_ requestID: String, userMessageID: String?) {
        guard let id = userMessageID, !id.isEmpty, let index = index(requestID) else { return }
        questions[index].userMessageID = id
    }

    /// Folded into the running turn `turn` (`command_response` `steered`):
    /// that turn's reply answers it. Queued and then run as a turn of its
    /// own, it keeps its own request as its turn.
    public mutating func steered(_ requestID: String, into turn: String?, userMessageID: String? = nil) {
        guard let index = index(requestID) else { return }
        if let turn, !turn.isEmpty { questions[index].turn = turn }
        stored(requestID, userMessageID: userMessageID)
    }

    /// A stop dropped it before it ran (`command_response` `dropped`).
    public mutating func dropped(_ requestID: String) -> Delivery? {
        guard let index = index(requestID) else { return nil }
        let question = questions.remove(at: index)
        return .failed(requestID: question.requestID, kind: question.kind, message: Self.droppedMessage)
    }

    /// The questions a turn's reply answers.
    public func answered(by turn: String) -> [Question] { questions.filter { $0.turn == turn } }

    /// A turn ended (its reply, a stop, a failure): what to tell each
    /// question it answers. They are done.
    public mutating func turnEnded(_ turn: String, _ outcome: Outcome) -> [Delivery] {
        let done = answered(by: turn)
        questions.removeAll { $0.turn == turn }
        return done.map { question in
            switch outcome {
            case .reply(let text) where !text.isEmpty:
                return .reply(requestID: question.requestID, kind: question.kind, text: text)
            case .reply:
                return .failed(requestID: question.requestID, kind: question.kind, message: Self.emptyMessage)
            case .failed(let message):
                return .failed(requestID: question.requestID, kind: question.kind, message: message)
            }
        }
    }

    /// The connection dropped: every question waits for it to come back.
    public mutating func connectionLost(now: Date = Date()) {
        for index in questions.indices {
            questions[index].lostAt = now
            questions[index].lookedUpAt = nil
        }
    }

    /// A frame of a turn came on the new connection: its questions are
    /// answered live again.
    public mutating func resumed(_ turn: String) {
        for index in questions.indices where questions[index].turn == turn {
            questions[index].lostAt = nil
            questions[index].lookedUpAt = nil
        }
    }

    /// History holds the answer to a question that lost its turn.
    public mutating func found(_ requestID: String, reply: String) -> Delivery? {
        guard !reply.isEmpty, let index = index(requestID), questions[index].lostAt != nil else { return nil }
        let question = questions.remove(at: index)
        return .reply(requestID: question.requestID, kind: question.kind, text: reply)
    }

    /// What is due for the questions that lost their turn. `onlineSince`:
    /// when the connection came back (nil while it is down).
    public mutating func due(now: Date = Date(), onlineSince: Date?) -> [Action] {
        var actions: [Action] = []
        var failed: Set<String> = []
        for index in questions.indices {
            guard let lost = questions[index].lostAt else { continue }
            let question = questions[index]
            guard let online = onlineSince, online >= lost else {
                if now.timeIntervalSince(lost) >= Self.offlineLimit {
                    failed.insert(question.requestID)
                    actions.append(.deliver(.failed(requestID: question.requestID, kind: question.kind, message: Self.offlineMessage)))
                }
                continue
            }
            if let looked = question.lookedUpAt {
                if now.timeIntervalSince(looked) >= Self.lookUpWait {
                    failed.insert(question.requestID)
                    actions.append(.deliver(.failed(requestID: question.requestID, kind: question.kind, message: Self.noReplyMessage)))
                }
            } else if now.timeIntervalSince(online) >= Self.resumeGrace {
                questions[index].lookedUpAt = now
                actions.append(.lookUp(requestID: question.requestID, threadID: question.threadID))
            }
        }
        questions.removeAll { failed.contains($0.requestID) }
        return actions
    }

    /// Some question waits for a connection that dropped.
    public var waitingAfterLoss: Bool { questions.contains { $0.lostAt != nil } }

    public mutating func reset() { questions = [] }

    private func index(_ requestID: String) -> Int? { questions.firstIndex { $0.requestID == requestID } }
}

/// A line of a transcript, as far as finding an answer needs it.
public struct TranscriptLine: Equatable, Sendable {
    public var id: String
    public var messageID: String?
    public var isUser: Bool
    public var isReply: Bool
    public var text: String
    public var final: Bool

    public init(id: String, messageID: String?, isUser: Bool, isReply: Bool, text: String, final: Bool) {
        self.id = id
        self.messageID = messageID
        self.isUser = isUser
        self.isReply = isReply
        self.text = text
        self.final = final
    }
}

public enum ReplyLookup {
    /// The reply that answers a question: the first finished reply after
    /// its line (by line id, or by stored id once history replaced it),
    /// before the next question.
    public static func reply(lineID: String, messageID: String?, in lines: [TranscriptLine]) -> String? {
        guard let at = lines.lastIndex(where: {
            $0.id == lineID || (messageID != nil && $0.messageID == messageID)
        }) else { return nil }
        for line in lines[(at + 1)...] {
            if line.isUser { return nil }
            if line.isReply, line.final, !line.text.isEmpty { return line.text }
        }
        return nil
    }
}

/// Stopping a turn is deliberate: one running on another device is
/// stopped only after a confirmation (its unfinished reply and its
/// pending approvals are dropped); this device's own turn is not asked
/// about.
public enum StopChoice {
    public static func needsConfirmation(ownTurn: Bool, elsewhere: Bool) -> Bool { !ownTurn && elsewhere }

    /// Escape stops only a turn this device runs.
    public static func escapeStops(ownTurn: Bool) -> Bool { ownTurn }

    public static func question(device: String?, interrupt: Bool) -> String {
        let on = MirrorText.clean(device).map { "on \($0)" } ?? "on another device"
        let what = interrupt ? "Interrupt the turn running \(on) and send this instead?" : "Stop the turn running \(on)?"
        return what + " Its unfinished reply and pending approvals are dropped."
    }
}
