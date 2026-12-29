import AegisCore
import AegisScene
import Foundation

/// Thread sync Phase 3 (`threads.live.v1`, AegisCore ThreadsLive): another
/// device's turn shown here as it streams, messages folded into a running
/// turn from elsewhere, stopping or interrupting a turn wherever it runs,
/// and approval prompts on every device. A gateway without it sends none
/// of these frames and nothing here changes what the app does. State and
/// answers to questions: AppModel+LiveState.
extension AppModel {
    /// `history: false` on `switch`/`watch`: the transcript comes from
    /// paged history, and the gateway reads `false` there (Phase 3; an
    /// older one cannot).
    func historyOff(_ index: Int) -> Bool {
        pagedHistory(index) && liveNegotiated
    }

    /// Stop is offered while a turn runs in the thread on screen, here or
    /// on another device (`/stop` stops the session's turn wherever it
    /// was started).
    public var canStop: Bool { busy || activeBusyElsewhere }

    /// "Interrupt and send" is offered for `text` (never for an empty
    /// message box, a slash command or an approval reply).
    public func offersInterrupt(_ text: String) -> Bool {
        SendChoice.offersInterrupt(live: liveNegotiated, busy: busy, busyElsewhere: activeBusyElsewhere, text: text)
    }

    /// The device a mirrored turn in the thread on screen runs on.
    public var mirroredOn: String? {
        guard let thread = threads.first(where: { $0.id == activeThreadID }), thread.mirrorRequestID != nil else { return nil }
        return MirrorText.runningOn(thread.mirrorBy)
    }

    /// Stops the running turn of the thread on screen, then sends `text`
    /// as the next turn (`mode: interrupt`). Plain send folds a message
    /// into the running turn instead; a slash command or an approval reply
    /// always goes as itself, without `mode`.
    @discardableResult
    public func interruptAndSend(_ text: String) -> Bool {
        guard offersInterrupt(text) else { return send(text) }
        liveState.stopSentAt[scopeThreadID] = Date()
        return send(text, source: .composer, requestID: nil, mode: ChatMode.interrupt)
    }

    /// The approval cards of the thread on screen: the newest few unless
    /// `expanded`, and how many more there are.
    public func approvalCards(expanded: Bool) -> (cards: [ApprovalCard], more: Int) {
        guard let key = threads.first(where: { $0.id == activeThreadID })?.sessionKey else { return ([], 0) }
        return approvals.visible(in: key, expanded: expanded)
    }

    /// A card that no longer waits, closed by hand.
    public func dismissApproval(_ code: String) { approvals.dismiss(code) }

    /// An explicit tap on Approve or Deny.
    public func answerApproval(_ code: String, approve: Bool) {
        let live = liveNegotiated
        guard let card = approvals.card(code),
              approve ? card.canApprove(live: live) : card.canAnswer(live: live),
              let thread = threads.first(where: { $0.sessionKey == card.sessionKey }),
              let reply = approvals.answer(code, approve: approve, live: live) else { return }
        // An answer is never an interrupt and takes no pictures.
        var sent = false
        withThread(thread.id) { sent = send(reply, source: .approval, requestID: nil) }
        if !sent { approvals.answerFailed(code) }
    }

    // MARK: Frames

    /// Takes what Phase 3 handles itself: a duplicate or late turn frame
    /// (dropped), every frame of another device's turn, folded messages,
    /// approval cards and their states. False: the frame goes on as
    /// before. A turn this device started that comes back as a mirror
    /// after a reconnect is still this device's own (`OwnTurns`). Mirror
    /// and card handling only on a live connection.
    func liveTake(_ frame: Inbound) -> Bool {
        switch frame {
        case .streamStart(let f):
            liveState.interruptRequests.remove(f.requestID)
            guard admitted(f.requestID, f.sessionKey, .start, f.live) else { return true }
            liveState.answers.resumed(f.requestID)
            liveState.answers.stored(f.requestID, userMessageID: f.userMessageID)
            if others(f.requestID, f.live) {
                mirrorStarted(f)
            } else if f.live?.mirror == true, liveNegotiated {
                ownCaughtUp(f)
            } else {
                return false
            }
        case .streamDelta(let f):
            guard admitted(f.requestID, f.sessionKey, .delta, f.live) else { return true }
            liveState.answers.resumed(f.requestID)
            guard others(f.requestID, f.live) else { return false }
            streamed(f.delta, into: f.requestID)
        case .toolEvent(let f):
            guard admitted(f.requestID ?? "", f.sessionKey, .tool, f.live) else { return true }
            guard others(f.requestID, f.live) else { return false }
            record(f)
        case .streamEnd(let f):
            let admission = liveState.turns.admit(requestID: f.requestID, sessionKey: f.sessionKey, kind: .end, live: f.live)
            guard case .apply(let turn) = admission else { return true }
            let mirrored = others(f.requestID, f.live)
            if !mirrored { liveState.own.ended(f.requestID) }
            if f.live?.cancelled == true {
                turnCancelled(f, mirrored: mirrored)
                return true
            }
            // This device's turn: as before. After a gap its end reads
            // what was written since (`ownTurnEnded(streamed:)`).
            guard mirrored else {
                liveState.ownEndGap = turn?.gap == true ? f.requestID : nil
                return false
            }
            mirrorEnded(f, gap: turn?.gap ?? false)
        case .error(let f):
            guard let id = f.requestID, !id.isEmpty else { return false }
            if liveState.interruptRequests.remove(id) != nil, f.code == "invalid_request" {
                interruptRefused(id, reason: f.message)
                return true
            }
            guard admitted(id, f.sessionKey ?? "", .error, f.live) else { return true }
            if f.live?.seq != nil { deliver(liveState.answers.turnEnded(id, .failed(f.message))) }
            guard others(id, f.live) else { return false }
            finishMirror(id, stop: .ended)
            activity.removeAll { $0.phase == .running }
            Trace.settle(&trace, requestID: id)
            if scopeIsActive { pulse(.fault) }
            append(ChatItem(role: .fault, text: f.message))
        case .commandResponse(let f):
            return liveCommand(f)
        case .threadMessage(let f):
            guard liveNegotiated else { return true }
            let admission = liveState.turns.admit(
                requestID: f.intoRequestID ?? "", sessionKey: f.sessionKey, kind: .message, live: f.live)
            guard admission != .drop else { return true }
            folded(f)
        case .approvalResolved(let f):
            guard liveNegotiated else { return true }
            approvals.resolved(
                code: f.approvalCode, decision: f.decision, by: f.by, reason: f.reason, resolving: f.resolving,
                ownName: Self.clientName)
            liveTicker()
        default:
            return false
        }
        return true
    }

    /// Another device's turn: marked `mirror`, not sent from here, on a
    /// live connection.
    private func others(_ requestID: String?, _ live: LiveFields?) -> Bool {
        liveNegotiated && liveState.own.isOthers(requestID, live: live)
    }

    /// `command_response` frames of Phase 3: a message of this device
    /// folded into a running turn (its answer is that turn's reply, and
    /// its number is skipped here) or dropped by a stop, approval prompts
    /// (a card) and their result notices (kept on the card).
    private func liveCommand(_ f: CommandResponse) -> Bool {
        let key = (f.sessionKey ?? "").isEmpty ? (sessionKey ?? "") : (f.sessionKey ?? "")
        if let id = f.requestID, !id.isEmpty {
            liveState.interruptRequests.remove(id)
            switch f.command {
            case "steered":
                liveState.turns.steered(inSession: key)
                let into = liveState.turns.turn(inSession: key)?.requestID
                    ?? items.last(where: { $0.role == .assistant && $0.streaming })?.id
                liveState.answers.steered(id, into: into, userMessageID: f.live?.messageID)
            case "dropped":
                deliver(liveState.answers.dropped(id).map { [$0] } ?? [])
            default:
                break
            }
        }
        guard liveNegotiated, f.command == "approval", let code = f.live?.approvalCode, !key.isEmpty else { return false }
        guard ApprovalNotice.isPrompt(text: f.response, live: f.live) else {
            // The result notice: on its card, else a notice as before.
            let taken = approvals.result(code: code, text: f.response)
            liveTicker()
            return taken
        }
        guard liveState.turns.admit(inSession: key, kind: .approval, live: f.live) != .drop else { return true }
        // Only a prompt numbered in a turn belongs to that turn; any other
        // is closed only by its own resolution.
        let turn = f.live?.seq == nil ? nil : liveState.turns.turn(inSession: key)?.requestID
        // A card instead of the notice; typed "yes CODE" still works.
        approvals.prompt(
            code: code, sessionKey: key, text: f.response, by: f.live?.by, turn: turn, truncated: f.live?.truncated ?? false,
            expiresAt: f.live?.approvalExpiresAt)
        if !scopeIsActive { threads[scopeIndex].unread = true }
        return true
    }

    private func admitted(_ requestID: String, _ sessionKey: String, _ kind: LiveTurns.Kind, _ live: LiveFields?) -> Bool {
        liveState.turns.admit(requestID: requestID, sessionKey: sessionKey, kind: kind, live: live) != .drop
    }

    /// This device's own turn caught up after a reconnect: the gateway
    /// sends it as a mirror (the connection that started it is gone). It
    /// streams into its own line again, and its later frames take the
    /// usual path: busy here, spoken, relayed to the watch.
    private func ownCaughtUp(_ start: StreamStart) {
        busy = true
        // Its tool calls come again too.
        Trace.restart(&trace, requestID: start.requestID)
        if let message = start.live?.userMessage,
           items.contains(where: { $0.id == UserLineState.lineID(start.requestID) }) {
            // Its question is this device's own line: confirmed by id (a
            // row history added for it meanwhile goes).
            confirmLine(UserLineState.lineID(start.requestID), as: message.id)
        }
        if start.live?.truncated == true { append(ChatItem(role: .notice, text: MirrorText.truncated)) }
        if let index = items.lastIndex(where: { $0.id == start.requestID }) {
            // The text comes again whole (as far as the gateway kept it).
            items[index].text = ""
            items[index].streaming = true
            items[index].interrupted = false
        } else {
            append(ChatItem(id: start.requestID, role: .assistant, text: "", streaming: true, local: true))
        }
    }

    // MARK: Another device's turn

    /// A turn of another device starts (or is caught up): its user message
    /// in place, then the reply as it streams. Never this device's busy
    /// state, its voice or its focus.
    private func mirrorStarted(_ start: StreamStart) {
        let live = start.live ?? LiveFields()
        threads[scopeIndex].remoteBusy = true
        threads[scopeIndex].mirrorRequestID = start.requestID
        threads[scopeIndex].mirrorBy = MirrorText.clean(live.by)
        if let message = live.userMessage, !items.contains(where: { $0.messageID == message.id }) {
            if let mine = items.firstIndex(where: { $0.id == UserLineState.lineID(start.requestID) }) {
                // This device's own message, now followed from here.
                confirmLine(items[mine].id, as: message.id)
            } else if let row = Self.chatItem(from: message) {
                append(row)
            }
        }
        // The activity log follows the turn as it does on the device that
        // started it; a catch-up sends its tool calls again.
        Trace.restart(&trace, requestID: start.requestID)
        if let message = live.userMessage {
            Trace.mirroredRequest(
                &trace, requestID: start.requestID, by: MirrorText.clean(live.by),
                text: CatchUp.displayText(ofStoredUserMessage: message.content))
        }
        if live.truncated { append(ChatItem(role: .notice, text: MirrorText.truncated)) }
        if let index = items.lastIndex(where: { $0.id == start.requestID }) {
            // Caught up again (a reconnect): the text comes again whole.
            items[index].text = ""
            items[index].streaming = true
            items[index].interrupted = false
        } else {
            var row = ChatItem(id: start.requestID, role: .assistant, text: "", streaming: true, local: true)
            row.note = MirrorText.clean(live.by).map { "on \($0)" }
            append(row)
        }
    }

    /// Another device's turn ended: the whole reply, confirmed by its id.
    /// Not spoken, not this device's reply; a thread not on screen gets
    /// its unread dot.
    private func mirrorEnded(_ end: StreamEnd, gap: Bool) {
        if let index = items.lastIndex(where: { $0.id == end.requestID }) {
            if !end.content.isEmpty { items[index].text = end.content }
            items[index].streaming = false
            if items[index].text.isEmpty {
                items.remove(at: index)
            } else if let stored = end.messageID, !stored.isEmpty {
                confirmLine(end.requestID, as: stored)
            }
        } else if !end.content.isEmpty {
            append(ChatItem(id: end.requestID, role: .assistant, text: end.content, local: true, expectedMessageID: end.messageID))
        }
        clearMirror(end.requestID)
        activity.removeAll { $0.phase != .running }
        session.apply(turnModel: end.model, contextTokens: end.contextTokens, contextWindow: end.contextWindow)
        closeTrace(end)
        pulse(.done)
        if !scopeIsActive, !end.content.isEmpty {
            threads[scopeIndex].unread = true
            threads[scopeIndex].asked = ReplyCue.kind(of: end.content, awaitingUser: end.awaitingUser) == .question
        }
        // A question of this device folded into it is answered by it:
        // relayed to the watch, and spoken when it was said aloud here.
        let reply = items.last(where: { $0.id == end.requestID })?.text ?? end.content
        replyProgress(end.requestID, reply, final: true)
        if scopeIsActive, spokenRequests.contains(end.requestID) { speakIfWanted(requestID: end.requestID, reply: reply) }
        // A frame went missing, or the reply has no id: history says.
        if gap || end.messageID == nil { ownTurnEnded() }
    }

    /// A turn was stopped (here or elsewhere): what streamed stays as a
    /// line of this device only, and who stopped it is said once (not when
    /// this device stopped it: the stop's own answer says so). This
    /// device's own turn ends as any turn does, with a stopped outcome:
    /// its trace settles, nothing is spoken, history is read; the
    /// questions it answers (the watch's included) are told it stopped.
    private func turnCancelled(_ end: StreamEnd, mirrored: Bool) {
        let here = MirrorText.stoppedHere(
            by: end.live?.by, ownName: Self.clientName, stopSentAt: liveState.stopSentAt[scopeThreadID])
        finishMirror(end.requestID, stop: .ended)
        clearMirror(end.requestID)
        // Its pending approvals were revoked at the stop; their
        // approval_resolved may come before or after this.
        approvals.turnStopped(end.requestID)
        liveTicker()
        let notice = MirrorText.stopNotice(by: end.live?.by, here: here)
        deliver(liveState.answers.turnEnded(end.requestID, .failed(notice ?? MirrorText.stopped(by: nil, here: true))))
        activity.removeAll()
        Trace.settle(&trace, requestID: end.requestID)
        if !mirrored {
            busy = false
            spokenRequests.remove(end.requestID)
            ownTurnEnded()
        }
        if let notice { append(ChatItem(role: .notice, text: notice)) }
    }

    private func finishMirror(_ requestID: String, stop: StreamStop) {
        guard let index = items.lastIndex(where: { $0.id == requestID }), items[index].streaming else { return }
        items[index].streaming = false
        // Not followed any more (a turn that had its stream_end is not).
        perfTurnDropped(requestID)
        if stop == .ended { items[index].local = false }
        if items[index].text.isEmpty { items.remove(at: index) }
    }

    private func clearMirror(_ requestID: String) {
        guard threads[scopeIndex].mirrorRequestID == requestID else { return }
        threads[scopeIndex].mirrorRequestID = nil
        threads[scopeIndex].mirrorBy = nil
        threads[scopeIndex].remoteBusy = false
    }

    /// A message another device folded into the running turn, before the
    /// reply it changes (where history keeps it).
    private func folded(_ message: ThreadLiveMessageIn) {
        guard let stored = message.message, !items.contains(where: { $0.messageID == stored.id }),
              var row = Self.chatItem(from: stored) else { return }
        row.note = MirrorText.clean(message.by).map { "Added on \($0)" } ?? "Added on another device"
        if let into = message.intoRequestID, let at = items.lastIndex(where: { $0.id == into && $0.streaming }) {
            items.insert(row, at: at)
        } else {
            append(row)
        }
    }

    // MARK: Lines

    /// The line `key` is the stored message `messageID`, as the gateway
    /// said: confirmed now (a row history already added for it goes).
    func confirmLine(_ key: String, as messageID: String) {
        items.removeAll { $0.messageID == messageID && $0.id != key }
        guard let index = items.firstIndex(where: { $0.id == key }) else { return }
        items[index].messageID = messageID
        items[index].local = false
        items[index].expectedMessageID = nil
    }

    /// What became of a message sent while a turn ran, on its line. True
    /// when the line says it (no notice needed).
    func steerAnswered(_ requestID: String, command: String) -> Bool {
        guard let note = SteerNote.text(command: command),
              let index = items.firstIndex(where: { $0.id == UserLineState.lineID(requestID) }) else { return false }
        items[index].note = note
        if command == "dropped" { items[index].local = false }
        if command == "steered" { placeFolded(lineAt: index) }
        return true
    }

    /// The turn of a message that waited has started: its line no longer
    /// says that it waits.
    func waitEnded(_ requestID: String) {
        guard let index = items.firstIndex(where: { $0.id == UserLineState.lineID(requestID) }),
              items[index].note == SteerNote.waiting else { return }
        items[index].note = nil
    }

    /// A message of this device folded into the running turn: the gateway
    /// stores it before that turn's reply, which goes on streaming into
    /// the row it started in. The line moves before that row, as a message
    /// folded in from another device is put (`folded`) and as history has
    /// it; left where it was typed, the answer to it grew above it, and
    /// the next read of the newest page turned the two around.
    private func placeFolded(lineAt index: Int) {
        guard let reply = items.lastIndex(where: { $0.role == .assistant && $0.streaming }), reply < index else { return }
        var rows = items
        rows.insert(rows.remove(at: index), at: reply)
        items = rows
    }

    /// The gateway refused an interrupt (`invalid_request`, before it
    /// stopped anything): the line stays, unsent, and says so.
    private func interruptRefused(_ requestID: String, reason: String) {
        if let index = items.firstIndex(where: { $0.id == UserLineState.lineID(requestID) }) {
            items[index].local = false
            items[index].note = "Not sent: the gateway refused the interrupt"
        }
        let why = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        pushNotice("The gateway did not take \u{201C}Interrupt and send\u{201D}" + (why.isEmpty ? "." : ": \(why).")
            + " Send the message again normally, or stop the turn first.")
    }

    /// The connection dropped (or the identity changed; a member disabled
    /// mid-turn is disconnected too): nothing of another device's turn is
    /// running here any more, and no tool chip is left running (a
    /// catch-up replays them). This device's own turns are kept: they
    /// come back as mirrors, and the questions waiting on them wait for
    /// that, for history, or fail in good time.
    func liveConnectionLost() {
        // Streamed text still waiting belongs to the threads as they are
        // now (an identity change replaces them next).
        flushStreamedText()
        liveState.turns.connectionLost()
        liveState.interruptRequests.removeAll()
        liveState.onlineSince = nil
        approvals.connectionLost()
        if liveOffered {
            liveState.answers.connectionLost()
        } else {
            liveState.answers.reset()
        }
        for index in threads.indices {
            threads[index].activity.removeAll { $0.phase == .running }
            guard threads[index].mirrorRequestID != nil else { continue }
            threads[index].mirrorRequestID = nil
            threads[index].mirrorBy = nil
            threads[index].remoteBusy = false
        }
        liveTicker()
    }

    func liveReset() {
        liveConnectionLost()
        liveState.ticker?.cancel()
        liveState = LiveClient()
        approvals.clear()
        stopConfirmation = nil
    }
}
