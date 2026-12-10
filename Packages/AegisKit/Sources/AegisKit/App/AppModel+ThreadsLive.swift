import AegisCore
import Foundation

/// Thread sync Phase 3 (`threads.live.v1`, AegisCore ThreadsLive): another
/// device's turn shown here as it streams, messages folded into a running
/// turn from elsewhere, stopping or interrupting a turn wherever it runs,
/// and approval prompts on every device. A gateway without it sends none
/// of these frames and nothing here changes what the app does.
extension AppModel {
    /// This connection asked for `threads.live.v1` and the gateway offers
    /// it (synced threads only).
    var liveNegotiated: Bool {
        connection == .online && threadMode == .synced && helloBox.live
            && ThreadsLive.negotiated(declared: [Capability.threadsLiveV1], supports: gatewaySupports)
    }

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
        stopSentAt = Date()
        return send(text, source: .composer, requestID: nil, mode: ChatMode.interrupt)
    }

    /// The approval cards of the thread on screen.
    public var approvalCards: [ApprovalCard] {
        guard let key = threads.first(where: { $0.id == activeThreadID })?.sessionKey else { return [] }
        return approvals.cards(in: key)
    }

    /// An explicit tap on Approve or Deny.
    public func answerApproval(_ code: String, approve: Bool) {
        guard let card = approvals.cards.first(where: { $0.code == code }), card.isOpen,
              let thread = threads.first(where: { $0.sessionKey == card.sessionKey }),
              let reply = approvals.answer(code, approve: approve) else { return }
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
    /// after a reconnect is still this device's own (`OwnTurns`).
    func liveTake(_ frame: Inbound) -> Bool {
        switch frame {
        case .streamStart(let f):
            interruptRequests.remove(f.requestID)
            guard admitted(f.requestID, f.sessionKey, .start, f.live) else { return true }
            if f.live?.mirror == true, ownTurns.contains(f.requestID) {
                ownCaughtUp(f)
                return true
            }
            guard ownTurns.isOthers(f.requestID, live: f.live) else { return false }
            mirrorStarted(f)
        case .streamDelta(let f):
            guard admitted(f.requestID, f.sessionKey, .delta, f.live) else { return true }
            guard ownTurns.isOthers(f.requestID, live: f.live) else { return false }
            if let index = items.lastIndex(where: { $0.id == f.requestID }) { items[index].text += f.delta }
        case .toolEvent(let f):
            guard admitted(f.requestID ?? "", f.sessionKey, .tool, f.live) else { return true }
            guard ownTurns.isOthers(f.requestID, live: f.live) else { return false }
            mirrorTool(f)
        case .streamEnd(let f):
            let admission = liveTurns.admit(requestID: f.requestID, sessionKey: f.sessionKey, kind: .end, live: f.live)
            guard case .apply(let turn) = admission else { return true }
            let others = ownTurns.isOthers(f.requestID, live: f.live)
            if !others { ownTurns.ended(f.requestID) }
            if f.live?.cancelled == true {
                turnCancelled(f, mirrored: others)
                return true
            }
            // This device's turn: as before (its end reads what was
            // written since, which covers a gap too).
            guard others else { return false }
            mirrorEnded(f, gap: turn?.gap ?? false)
        case .error(let f):
            guard let id = f.requestID, !id.isEmpty else { return false }
            if interruptRequests.remove(id) != nil, f.code == "invalid_request" {
                interruptRefused(id, reason: f.message)
                return true
            }
            guard admitted(id, f.sessionKey ?? "", .error, f.live) else { return true }
            guard ownTurns.isOthers(id, live: f.live) else { return false }
            finishMirror(id, stop: .ended)
            append(ChatItem(role: .fault, text: f.message))
        case .commandResponse(let f):
            return liveCommand(f)
        case .threadMessage(let f):
            let admission = liveTurns.admit(
                requestID: f.intoRequestID ?? "", sessionKey: f.sessionKey, kind: .message, live: f.live)
            guard admission != .drop else { return true }
            folded(f)
        case .approvalResolved(let f):
            approvals.resolved(
                code: f.approvalCode, decision: f.decision, by: f.by, reason: f.reason, resolving: f.resolving,
                ownName: Self.clientName)
        default:
            return false
        }
        return true
    }

    /// `command_response` frames of Phase 3: a message of this device
    /// folded into a running turn (its number is skipped here), approval
    /// prompts (a card) and their result notices (kept on the card).
    private func liveCommand(_ f: CommandResponse) -> Bool {
        if let id = f.requestID { interruptRequests.remove(id) }
        let key = (f.sessionKey ?? "").isEmpty ? (sessionKey ?? "") : (f.sessionKey ?? "")
        if f.command == "steered" { liveTurns.steered(inSession: key) }
        guard f.command == "approval", let code = f.live?.approvalCode, !key.isEmpty else { return false }
        guard ApprovalNotice.isPrompt(text: f.response, live: f.live) else {
            // The result notice: on its card, else a notice as before.
            return approvals.result(code: code, text: f.response)
        }
        guard liveTurns.admit(inSession: key, kind: .approval, live: f.live) != .drop else { return true }
        // A card instead of the notice; typed "yes CODE" still works.
        approvals.prompt(
            code: code, sessionKey: key, text: f.response, by: f.live?.by,
            turn: liveTurns.turn(inSession: key)?.requestID, truncated: f.live?.truncated ?? false)
        if !scopeIsActive { threads[scopeIndex].unread = true }
        return true
    }

    private func admitted(_ requestID: String, _ sessionKey: String, _ kind: LiveTurns.Kind, _ live: LiveFields?) -> Bool {
        liveTurns.admit(requestID: requestID, sessionKey: sessionKey, kind: kind, live: live) != .drop
    }

    /// This device's own turn caught up after a reconnect: the gateway
    /// sends it as a mirror (the connection that started it is gone). It
    /// streams into its own line again, and its later frames take the
    /// usual path: busy here, spoken, relayed to the watch.
    private func ownCaughtUp(_ start: StreamStart) {
        busy = true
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

    private func mirrorTool(_ event: ToolEvent) {
        switch event.eventType {
        case "start":
            activity.append(ToolActivity(id: UUID().uuidString, name: event.toolName, phase: .running))
        case "complete", "error":
            if let index = activity.lastIndex(where: { $0.name == event.toolName && $0.phase == .running }) {
                activity[index].phase = event.eventType == "error" ? .failed : .done
            }
        default:
            break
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
        if !scopeIsActive, !end.content.isEmpty { threads[scopeIndex].unread = true }
        // A frame went missing, or the reply has no id: history says.
        if gap || end.messageID == nil { ownTurnEnded() }
    }

    /// A turn was stopped (here or elsewhere): what streamed stays as a
    /// line of this device only, and who stopped it is said.
    private func turnCancelled(_ end: StreamEnd, mirrored: Bool) {
        let here = stopSentAt.map { Date().timeIntervalSince($0) < 15 } ?? false
        finishMirror(end.requestID, stop: .ended)
        if !mirrored {
            busy = false
            activity.removeAll()
        }
        clearMirror(end.requestID)
        // Its pending approvals were revoked at the stop; their
        // approval_resolved may come before or after this.
        approvals.turnStopped(end.requestID)
        if mirrored || !here { append(ChatItem(role: .notice, text: MirrorText.stopped(by: end.live?.by, here: here))) }
    }

    private func finishMirror(_ requestID: String, stop: StreamStop) {
        guard let index = items.lastIndex(where: { $0.id == requestID }), items[index].streaming else { return }
        items[index].streaming = false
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
        return true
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
    /// running here any more, and a card still open cannot be answered
    /// from here until the gateway shows its prompt again. This device's
    /// own turns are kept (`ownTurns`): they come back as mirrors.
    func liveConnectionLost() {
        liveTurns.connectionLost()
        interruptRequests.removeAll()
        approvals.connectionLost()
        for index in threads.indices where threads[index].mirrorRequestID != nil {
            threads[index].mirrorRequestID = nil
            threads[index].mirrorBy = nil
            threads[index].remoteBusy = false
        }
    }

    func liveReset() {
        liveConnectionLost()
        liveTurns.reset()
        ownTurns.reset()
        approvals.clear()
        stopSentAt = nil
    }
}
