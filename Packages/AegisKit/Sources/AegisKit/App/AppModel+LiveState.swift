import AegisCore
import Foundation

/// Thread sync Phase 3 state kept by the app (AppModel+ThreadsLive): the
/// turns being received, this device's own turns, the questions waiting
/// for an answer, interrupts not yet answered, when a stop was sent from
/// each thread, and the timer that ages cards and lost questions.
struct LiveClient {
    var turns = LiveTurns()
    var own = OwnTurns()
    var answers = AnswerRoutes()
    var interruptRequests: Set<String> = []
    /// This device's turn whose `stream_end` is being handled lost a frame
    /// on the way: its end reads history whatever its ids say.
    var ownEndGap: String?
    /// By thread id.
    var stopSentAt: [String: Date] = [:]
    /// When this connection came online (nil while offline).
    var onlineSince: Date?
    var ticker: Task<Void, Never>?
    /// What a confirmed stop or interrupt does.
    var confirmed: (() -> Void)?
}

/// A stop (or an interrupt) of a turn running on another device, waiting
/// for the user to confirm it.
public struct StopConfirmation: Identifiable, Equatable {
    public let id = UUID()
    public let question: String
    public let interrupt: Bool
}

extension AppModel {
    /// The hello asked for `threads.live.v1` and the gateway offers it:
    /// what the gateway honours on this connection.
    var liveOffered: Bool {
        helloBox.live && ThreadsLive.negotiated(declared: [Capability.threadsLiveV1], supports: gatewaySupports)
    }

    /// The connection is live now. Every Phase 3 decision is gated on this.
    var liveNegotiated: Bool { connection == .online && liveOffered }

    /// The Send button's name.
    public var sendLabel: String { SendChoice.sendLabel(running: canStop, live: liveNegotiated) }

    // MARK: Stopping deliberately

    /// Escape stops only a turn this device runs.
    public var escapeStops: Bool { StopChoice.escapeStops(ownTurn: busy) }

    /// Stop in the bar: at once for this device's own turn; a turn running
    /// on another device only after a confirmation.
    public func stopTapped() {
        guard StopChoice.needsConfirmation(ownTurn: busy, elsewhere: activeBusyElsewhere && !activeWaitsHere) else {
            stop()
            return
        }
        askToStop(interrupt: false) { [weak self] in self?.stop() }
    }

    /// "Interrupt and send": `send` runs at once, or after a confirmation
    /// when it would stop a turn running on another device.
    public func interruptTapped(_ send: @escaping () -> Void) {
        guard StopChoice.needsConfirmation(ownTurn: busy, elsewhere: activeBusyElsewhere && !activeWaitsHere) else {
            send()
            return
        }
        askToStop(interrupt: true, send)
    }

    public func answerStopConfirmation(_ confirmed: Bool) {
        let action = liveState.confirmed
        liveState.confirmed = nil
        stopConfirmation = nil
        if confirmed { action?() }
    }

    private func askToStop(interrupt: Bool, _ action: @escaping () -> Void) {
        let device = threads.first { $0.id == activeThreadID }?.mirrorBy
        liveState.confirmed = action
        stopConfirmation = StopConfirmation(question: StopChoice.question(device: device, interrupt: interrupt), interrupt: interrupt)
    }

    // MARK: Sending

    /// A message sent from here: an interrupt waits for its answer; a
    /// message (not a command or an approval answer) may start a turn of
    /// this device's own, and a question from the watch or said aloud
    /// wants its answer back, from whichever turn gives it.
    func liveSent(_ requestID: String, text: String, source: SendSource, isCommand: Bool, interrupt: Bool) {
        if interrupt { liveState.interruptRequests.insert(requestID) }
        guard !isCommand, ApprovalReply.parse(text) == nil else { return }
        liveState.own.sent(requestID)
        switch source {
        case .watch: liveState.answers.asked(requestID, threadID: scopeThreadID, kind: .watch)
        case .voice: liveState.answers.asked(requestID, threadID: scopeThreadID, kind: .voice)
        case .composer, .approval, .tile: break
        }
    }

    /// A message held until its thread is ready never interrupts: by then
    /// the turn it meant to stop may be another one.
    func held(_ message: Conversation.Outgoing) -> Conversation.Outgoing {
        guard message.mode != nil else { return message }
        var plain = message
        plain.mode = nil
        interruptDropped(message.requestID, notice: "Held until the thread is ready, so it goes as a normal message and stops nothing.")
        return plain
    }

    /// `mode` was left off a message (not live any more, or held).
    func interruptDropped(_ requestID: String, notice: String) {
        guard liveState.interruptRequests.remove(requestID) != nil else { return }
        pushNotice(notice)
    }

    // MARK: Answers

    /// A turn's reply so far (`final`: whole). The watch gets it for the
    /// question the turn answers (its own, or one folded into it), and a
    /// question said aloud makes the reply spoken.
    func replyProgress(_ turn: String, _ text: String, final: Bool) {
        let routed = liveState.answers.answered(by: turn)
        if !routed.contains(where: { $0.requestID == turn }) { onReplyProgress?(turn, text, final) }
        guard final else {
            for question in routed where question.kind == .watch { onReplyProgress?(question.requestID, text, false) }
            return
        }
        for question in routed where question.kind == .voice && question.requestID != turn {
            if spokenRequests.remove(question.requestID) != nil { spokenRequests.insert(turn) }
        }
        deliver(liveState.answers.turnEnded(turn, .reply(text)))
    }

    /// Tells each asker how its question ended. `speak`: an answer found
    /// in history after a dropped connection is said aloud here.
    func deliver(_ deliveries: [AnswerRoutes.Delivery], speak: Bool = false) {
        for delivery in deliveries {
            switch delivery {
            case .reply(let id, let kind, let text):
                if kind == .watch { onReplyProgress?(id, text, true) }
                if kind == .voice, speak { speakIfWanted(requestID: id, reply: text) }
            case .failed(let id, let kind, let message):
                if kind == .watch { onRequestFailed?(id, message) } else { spokenRequests.remove(id) }
            }
        }
    }

    // MARK: Connection

    func liveCameOnline() {
        liveState.onlineSince = Date()
        liveTicker()
    }

    /// Runs while a card is to leave or a question waits after a dropped
    /// connection.
    func liveTicker() {
        guard liveState.ticker == nil, liveState.answers.waitingAfterLoss || approvals.lingering else { return }
        liveState.ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self else { return }
                if !self.liveTick() {
                    self.liveState.ticker = nil
                    return
                }
            }
        }
    }

    /// One second: cards that are done leave after a while; a question
    /// whose turn did not come back is answered from history or fails.
    /// False when nothing is left to wait for.
    func liveTick() -> Bool {
        if approvals.lingering { approvals.prune() }
        let online = connection == .online ? liveState.onlineSince : nil
        for action in liveState.answers.due(onlineSince: online) {
            switch action {
            case .lookUp(_, let threadID):
                withThread(threadID) { ownTurnEnded() }
            case .deliver(let delivery):
                deliver([delivery])
            }
        }
        if online != nil { findLostAnswers() }
        return liveState.answers.waitingAfterLoss || approvals.lingering
    }

    /// A stored reply after a question that lost its turn answers it.
    private func findLostAnswers() {
        for question in liveState.answers.questions where question.lostAt != nil {
            var reply: String?
            withThread(question.threadID) {
                let lines = items.map {
                    AnswerLine(
                        id: $0.id, messageID: $0.messageID, isUser: $0.role == .user, isReply: $0.role == .assistant,
                        text: $0.text, final: !$0.streaming && $0.messageID != nil)
                }
                reply = ReplyLookup.reply(
                    lineID: UserLineState.lineID(question.requestID), messageID: question.userMessageID, in: lines)
            }
            if let reply, let delivery = liveState.answers.found(question.requestID, reply: reply) {
                deliver([delivery], speak: true)
            }
        }
    }
}
