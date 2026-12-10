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

    /// "Interrupt and send" is offered.
    public var offersInterrupt: Bool {
        SendChoice.offersInterrupt(live: liveNegotiated, busy: busy, busyElsewhere: activeBusyElsewhere)
    }

    /// The device a mirrored turn in the thread on screen runs on.
    public var mirroredOn: String? {
        guard let thread = threads.first(where: { $0.id == activeThreadID }), thread.mirrorRequestID != nil else { return nil }
        return MirrorText.runningOn(thread.mirrorBy)
    }

    /// Stops the running turn of the thread on screen, then sends `text`
    /// as the next turn (`mode: interrupt`). Plain send folds a message
    /// into the running turn instead.
    @discardableResult
    public func interruptAndSend(_ text: String) -> Bool {
        guard offersInterrupt else { return send(text) }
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
        var sent = false
        withThread(thread.id) { sent = send(reply, source: .composer, requestID: nil) }
        if !sent { approvals.answerFailed(code) }
    }

    // MARK: Frames

    /// Takes what Phase 3 handles itself: a duplicate or late turn frame
    /// (dropped), every frame of another device's turn, folded messages
    /// and resolved approvals. False: the frame goes on as before.
    func liveTake(_ frame: Inbound) -> Bool {
        switch frame {
        case .streamStart(let f):
            guard admitted(f.requestID, .start, f.live) else { return true }
            guard f.live?.mirror == true else { return false }
            mirrorStarted(f)
        case .streamDelta(let f):
            guard admitted(f.requestID, .delta, f.live) else { return true }
            guard f.live?.mirror == true else { return false }
            if let index = items.lastIndex(where: { $0.id == f.requestID }) { items[index].text += f.delta }
        case .toolEvent(let f):
            guard admitted(f.requestID ?? "", .tool, f.live) else { return true }
            guard f.live?.mirror == true else { return false }
            mirrorTool(f)
        case .streamEnd(let f):
            let admission = liveTurns.admit(requestID: f.requestID, kind: .end, live: f.live)
            guard case .apply(let turn) = admission else { return true }
            if f.live?.cancelled == true {
                turnCancelled(f)
                return true
            }
            // This device's turn: as before (its end reads what was
            // written since, which covers a gap too).
            guard f.live?.mirror == true else { return false }
            mirrorEnded(f, gap: turn?.gap ?? false)
        case .error(let f):
            guard let id = f.requestID, !id.isEmpty else { return false }
            if interruptRequests.remove(id) != nil, f.code == "invalid_request" {
                interruptRefused(id)
                return true
            }
            guard admitted(id, .error, f.live) else { return true }
            guard f.live?.mirror == true else { return false }
            finishMirror(id, stop: .ended)
            append(ChatItem(role: .fault, text: f.message))
        case .commandResponse(let f):
            guard f.command == "approval" else { return false }
            guard admitted(f.requestID ?? "", .approval, f.live) else { return true }
            guard let code = f.live?.approvalCode, let key = sessionKey else { return false }
            // A card instead of the notice; typed "yes CODE" still works.
            approvals.prompt(code: code, sessionKey: key, text: f.response, by: f.live?.by)
            if !scopeIsActive { threads[scopeIndex].unread = true }
        case .threadMessage(let f):
            folded(f)
        case .approvalResolved(let f):
            approvals.resolved(code: f.approvalCode, decision: f.decision, by: f.by)
        default:
            return false
        }
        return true
    }

    private func admitted(_ requestID: String, _ kind: LiveTurns.Kind, _ live: LiveFields?) -> Bool {
        liveTurns.admit(requestID: requestID, kind: kind, live: live) != .drop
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
    private func turnCancelled(_ end: StreamEnd) {
        let mirrored = end.live?.mirror == true
        let here = stopSentAt.map { Date().timeIntervalSince($0) < 15 } ?? false
        finishMirror(end.requestID, stop: .ended)
        if !mirrored {
            busy = false
            activity.removeAll()
        }
        clearMirror(end.requestID)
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

    /// An old gateway refused `mode`: the line stays, unsent, and says so.
    private func interruptRefused(_ requestID: String) {
        if let index = items.firstIndex(where: { $0.id == UserLineState.lineID(requestID) }) {
            items[index].local = false
            items[index].note = "Not sent: this gateway cannot interrupt"
        }
        pushNotice("The gateway did not take \u{201C}Interrupt and send\u{201D}. Send the message again normally, or stop the turn first.")
    }

    /// A new connection or identity.
    func liveConnectionLost() {
        liveTurns.connectionLost()
        interruptRequests.removeAll()
        for index in threads.indices {
            threads[index].mirrorRequestID = nil
            threads[index].mirrorBy = nil
        }
    }

    func liveReset() {
        liveConnectionLost()
        liveTurns.reset()
        approvals.clear()
        stopSentAt = nil
    }
}
