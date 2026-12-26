import AegisCore
import AegisScene
import Foundation

/// What happens around a lost connection.
///
/// Conduit does not stop a turn when the app goes away: the turn runs on,
/// and its reply is stored in the session. So when the connection comes
/// back the app opens every thread again, reads what it missed, and picks
/// up a turn that is still running. Stopping work when the app goes away
/// is a choice the user makes per thread; the gateway enforces it after a
/// grace period, because an app that crashed cannot say goodbye.
extension AppModel {
    static let catchUpPrefix = "catch:"

    // MARK: Coming back

    /// Opens every thread's session on the new connection. The answer to
    /// each carries the session's recent messages (merged into what is on
    /// screen) and is followed by its state (is a turn still running?).
    func rejoinThreads() {
        guard connection == .online, let gateway, !demoMode else { return }
        var requests: [SessionSwitchOut] = []
        for index in threads.indices {
            guard let key = threads[index].sessionKey else { continue }
            threads[index].mergeNextHistory = true
            threads[index].adoptBusyFromInfo = true
            threads[index].historyRequested = true
            var watch = SessionSwitchOut(action: "watch", sessionKey: key)
            if historyOff(index) { watch.history = false }
            requests.append(watch)
            if threads[index].stopOnDisconnect {
                requests.append(.policy(sessionKey: key, stopOnDisconnect: true, graceSeconds: Threads.disconnectGraceSeconds))
            }
        }
        let active = threads.first { $0.id == activeThreadID }?.sessionKey
        Task {
            for request in requests { try? await gateway.send(request) }
            // The canvas of the thread on screen may have changed too.
            if let active { try? await gateway.send(SurfaceSyncOut(sessionKey: active)) }
        }
    }

    /// The gateway's list arrived on a new connection: paged history is
    /// read for the thread on screen and for the threads that moved while
    /// away (`HistoryCatchUp`), not for every open thread. The others have
    /// nothing new, or nothing shown: those read when they are opened
    /// (`reopenSession`).
    func catchUpHistory() {
        var reading: [String] = []
        for index in threads.indices where pagedHistory(index) {
            let state = catchUpState(index)
            let listed = threadBoard.thread(threads[index].id).map(HistoryMark.init)
            if HistoryCatchUp.reads(state, listed: listed) {
                reading.append(threads[index].id)
            } else if HistoryCatchUp.atListsEnd(state, listed: listed) {
                // Read through the message the list names as its newest:
                // this entry is the one the transcript is at the end at.
                threads[index].history.mark = listed
                threads[index].history.asked = listed
            } else if HistoryCatchUp.movedUnread(state, seen: threads[index].history.seen, listed: listed) {
                // Written to while away and never opened in this run:
                // the list is enough to say so, without reading it.
                threads[index].unread = true
            }
            if threads[index].history.seen != listed { threads[index].history.seen = listed }
        }
        perfCatchUp(read: reading.count, of: threads.indices.filter { pagedHistory($0) }.count)
        for id in reading { refreshHistory(id) }
    }

    private func catchUpState(_ index: Int) -> HistoryCatchUp.Thread {
        let thread = threads[index]
        let listed = threadBoard.thread(thread.id)
        return HistoryCatchUp.Thread(
            onScreen: thread.id == activeThreadID,
            loaded: thread.history.loaded,
            hasLines: !thread.items.isEmpty,
            busy: thread.busy || thread.remoteBusy || thread.reattached || listed?.busy == true,
            midStream: thread.items.contains { $0.streaming || $0.interrupted || ($0.local && $0.messageID == nil) },
            mark: thread.history.mark,
            readThrough: thread.history.tailMissing ? nil : thread.history.afterCursor,
            epoch: thread.history.epoch)
    }

    /// A page that reaches the end of a thread's transcript arrived: the
    /// list's entry now is what the next connection compares with. Not
    /// while the newest lines are dropped (reading far back): then the end
    /// is not shown, and the next connection reads.
    func historyReadToEnd(_ index: Int) {
        guard !threads[index].history.tailMissing else {
            threads[index].history.mark = nil
            return
        }
        // The entry when the page was asked for, not the entry now: a
        // message announced in between may not be on the page.
        threads[index].history.mark = threads[index].history.asked
        // While a turn of this device runs, the entry may count its
        // question already (`OwnTurnPage.Turn.readMidTurn`).
        if threads[index].busy { threads[index].readMidTurn = true }
    }

    /// The list now counts a turn this device streamed. The page that
    /// confirmed its lines was asked for at the turn's end, before the
    /// list said so, and would leave a mark one turn behind: the thread
    /// would read again on the next connection for nothing
    /// (`HistoryPager.readTurnsListed`).
    ///
    /// Turns whose page was not asked for (`OwnTurnPage`) are settled
    /// here: the list counts their two lines each and nothing else, so the
    /// last reply is the transcript's end and this entry is the mark; any
    /// other count reads the page after all. A list that names its newest
    /// message must name that reply too, and for turns whose page was
    /// read it must name the newest stored line held here.
    ///
    /// With no turn waiting, an op that moved the entry past the one the
    /// last page was asked at is someone else's writing in the moments
    /// after a turn here (a message outside a turn, another device's
    /// turn): it is read now, not at the next connection. The gateway's
    /// second op for the same end (its runner letting go) leaves the
    /// entry's messages as they are, whatever its time says, and costs
    /// nothing (`HistoryMark.sameMessages`).
    func ownTurnListed(_ id: String) {
        guard let index = threads.firstIndex(where: { $0.id == id }), pagedHistory(index) else { return }
        let listed = threadBoard.thread(id).map(HistoryMark.init)
        if let decision = OwnTurnPage.whenListed(pager: threads[index].history, listed: listed) {
            if case .read = decision { Perf.count(.historyOwnTurnPage, label: .readAfterList) }
            switch decision {
            case .stored(let mark):
                threads[index].history.ownTurnListed(
                    as: mark, oldest: threads[index].items.first { $0.messageID != nil }?.messageID)
            case .wait: break
            case .read: loadHistory(id, .newer, limit: HistoryPager.ownTurnLimit)
            }
            return
        }
        let missed: Bool
        if threads[index].history.readTurns != nil {
            missed = threads[index].history.readTurnsListed(
                as: listed, newest: threads[index].items.last { $0.messageID != nil }?.messageID)
        } else {
            // The same messages at another time are the same entry (the
            // runner letting go moves the session's time, not its
            // messages).
            let asked = threads[index].history.asked
            if let listed, let asked { missed = !listed.sameMessages(as: asked) } else { missed = listed != asked }
        }
        if missed { fetchMissed(thread: id) }
    }

    /// A thread's stored messages arrived after a reconnect. A thread with
    /// nothing on screen takes them as they are; one showing a transcript
    /// gets what it is missing.
    func caughtUp(thread threadID: String, history: [SessionSwitchIn.Message]) {
        guard let index = threads.firstIndex(where: { $0.id == threadID }) else { return }
        if pagedHistory(index) {
            // What was written since comes from paged history (`after`),
            // asked once for the threads that need it when the list
            // arrived (`catchUpHistory`), not again for every answer here.
            threads[index].mergeNextHistory = false
            return
        }
        let wanted = threads[index].mergeNextHistory
        threads[index].mergeNextHistory = false
        if threads[index].items.isEmpty {
            threads[index].items = Self.chatItems(from: history.suffix(100))
            return
        }
        guard wanted else { return }
        // Line the transcript up with the stored messages.
        let rows = threads[index].items.indices.filter {
            threads[index].items[$0].role == .user || threads[index].items[$0].role == .assistant
        }
        let local = rows.map {
            CatchUp.Line(role: threads[index].items[$0].role == .user ? "user" : "assistant", text: threads[index].items[$0].text)
        }
        let stored = history.compactMap { message -> CatchUp.Line? in
            guard message.role == "user" || message.role == "assistant", !message.content.isEmpty else { return nil }
            // Compare what was typed with what was typed: the gateway
            // stores a message with pictures in a longer form.
            let text = message.role == "user"
                ? CatchUp.displayText(ofStoredUserMessage: message.content) : message.content
            return CatchUp.Line(role: message.role, text: text)
        }
        let result = CatchUp.merge(local: local, history: stored)
        guard !result.isEmpty else { return }
        for (row, text) in result.replace where row < rows.count {
            threads[index].items[rows[row]].text = text
            threads[index].items[rows[row]].streaming = false
        }
        var gainedReply = false
        for line in result.append {
            threads[index].items.append(ChatItem(role: line.role == "user" ? .user : .assistant, text: line.text))
            if line.role == "assistant" { gainedReply = true }
        }
        if (gainedReply || !result.replace.isEmpty), threadID != activeThreadID {
            threads[index].unread = true
        }
    }

    /// A thread's `session_info` arrived (the model is addressing that
    /// thread). Right after a reconnect it says whether a turn is still
    /// running there; later it says when that turn is over.
    func sessionStateArrived(_ info: SessionInfo) {
        let index = scopeIndex
        if let on = info.stopOnDisconnect { threads[index].stopOnDisconnect = on } else if info.sessionKey != nil,
            threads[index].stopOnDisconnect, !threads[index].adoptBusyFromInfo {
            // The gateway no longer has the setting (it restarted): say it
            // again.
            sendDisconnectPolicy(for: threads[index].id)
        }
        if let stopped = info.disconnectStoppedAt, !stopped.isEmpty {
            busy = false
            threads[index].reattached = false
            finishStreamingItems(.ended)
            activity.removeAll()
            append(ChatItem(
                role: .notice,
                text: "The work in this thread was stopped because Aegis had been disconnected for more than \(Threads.disconnectGraceSeconds) seconds. That is this thread's \"Stop if disconnected\" setting."))
        }
        if threads[index].adoptBusyFromInfo {
            threads[index].adoptBusyFromInfo = false
            if info.busy == true, !busy {
                // A turn started before the connection dropped is still
                // running. Its stream went to the old connection, so the
                // reply is read from the session when the turn ends.
                busy = true
                threads[index].reattached = true
                append(ChatItem(role: .notice, text: "Still working on this. The reply will appear here when it is done."))
            }
            return
        }
        if threads[index].reattached, info.busy != true {
            threads[index].reattached = false
            busy = false
            activity.removeAll()
            pulse(.done)
            fetchMissed(thread: threads[index].id)
        }
    }

    /// Reads a thread's stored messages and merges what is missing.
    func fetchMissed(thread threadID: String) {
        guard connection == .online, let gateway,
              let index = threads.firstIndex(where: { $0.id == threadID }),
              let key = threads[index].sessionKey else { return }
        if pagedHistory(index) {
            refreshHistory(threadID)
            return
        }
        threads[index].mergeNextHistory = true
        Task {
            try? await gateway.send(SessionSwitchOut(action: "history", sessionKey: key, requestID: Self.catchUpPrefix + threadID))
        }
    }

    // MARK: Stopping work when the app goes away

    /// Whether the thread on screen asks the gateway to stop its work once
    /// the app has been disconnected for a while.
    public var stopsOnDisconnect: Bool {
        threads.first { $0.id == activeThreadID }?.stopOnDisconnect ?? false
    }

    public func setStopsOnDisconnect(_ on: Bool) {
        guard let index = threads.firstIndex(where: { $0.id == activeThreadID }) else { return }
        if threadMode == .synced, !threads[index].localOnly {
            // Stored on the gateway's row: every device shows it, and it
            // outlives a gateway restart.
            submitThreadEdit(.policy(id: activeThreadID, on: on, graceSeconds: Threads.disconnectGraceSeconds))
        } else {
            threads[index].stopOnDisconnect = on
            saveThreads()
            sendDisconnectPolicy(for: activeThreadID)
        }
        withThread(activeThreadID) {
            append(ChatItem(role: .notice, text: on
                ? "If Aegis is disconnected for more than \(Threads.disconnectGraceSeconds) seconds, the gateway will stop the work in this thread."
                : "Work in this thread carries on when Aegis is disconnected; the reply will be here when you come back."))
        }
    }

    func sendDisconnectPolicy(for threadID: String) {
        guard connection == .online, let gateway, !demoMode,
              let index = threads.firstIndex(where: { $0.id == threadID }),
              let key = threads[index].sessionKey else { return }
        let on = threads[index].stopOnDisconnect
        Task {
            try? await gateway.send(SessionSwitchOut.policy(
                sessionKey: key, stopOnDisconnect: on, graceSeconds: Threads.disconnectGraceSeconds))
        }
    }

    /// True when a turn or a sub-agent is running in any thread.
    public var hasRunningWork: Bool {
        threads.contains { $0.busy || $0.subagents.contains(where: \.isRunning) }
    }

    /// Stops the work in every thread: running turns, queued turns and
    /// sub-agents. Used by "Quit and Stop Work"; returns once the requests
    /// have been handed to the connection.
    public func stopAllWork() async {
        guard connection == .online, let gateway else { return }
        for thread in threads {
            guard thread.busy || thread.subagents.contains(where: \.isRunning), let key = thread.sessionKey else { continue }
            try? await gateway.send(ChatMessageOut(sessionKey: key, requestID: "req_\(UUID().uuidString)", text: "/stop"))
        }
        // Give the frames a moment to leave before the process does.
        try? await Task.sleep(nanoseconds: 400_000_000)
    }
}
