import AegisCore
import AegisScene
import Foundation
import SwiftUI

extension AppModel {
    static let threadsDefaultsKey = "aegis.threads.v1"

    // MARK: What the interface shows

    /// The open threads, in order. The chat column asks each time it is
    /// drawn, so the list is kept until the threads or the approval cards
    /// change.
    public var threadList: [ThreadInfo] {
        if let threadListCache { return threadListCache }
        // Sessions with an approval still waiting for an answer.
        let waiting = Set(approvals.cards.filter(\.isOpen).map(\.sessionKey))
        let list = threads.map {
            ThreadInfo(
                id: $0.id, title: $0.title, busy: $0.busy || $0.remoteBusy, unread: $0.unread, isMain: $0.id == Threads.mainID,
                runningSubAgents: $0.subagents.filter(\.isRunning).count, keep: $0.keep, localOnly: $0.localOnly,
                needsAttention: ThreadInfo.needsAttention(
                    unread: $0.unread, asked: $0.asked, approvalWaiting: $0.sessionKey.map(waiting.contains) ?? false),
                waiting: $0.wait?.line)
        }
        threadListCache = list
        return list
    }

    public var canAddThread: Bool {
        guard threadMode == .synced else { return threads.count < Threads.limit }
        return threads.filter { !$0.localOnly }.count < threadBoard.maxOpen
    }

    /// Sub-agents of the thread on screen: running ones first, then the
    /// most recently finished.
    public var subagents: [SessionSubAgent] {
        let hidden = threads[scopeIndex].dismissedSubAgents
        let all = threads[scopeIndex].subagents.filter { !hidden.contains($0.id) }
        return all.filter(\.isRunning) + all.filter { !$0.isRunning }.reversed()
    }

    // MARK: Scope

    /// Runs `body` with the conversation properties (`items`, `busy`,
    /// `surface`, ...) addressing thread `id`, then points them back. This
    /// is how a frame for a thread that is not on screen is handled by the
    /// same code as one for the thread that is. `body` must not suspend.
    func withThread(_ id: String, _ body: () -> Void) {
        guard threads.contains(where: { $0.id == id }) else { return }
        let previous = scopeThreadID
        scopeThreadID = id
        defer { scopeThreadID = previous }
        body()
    }

    /// Delivers a frame to the thread it belongs to.
    func route(_ frame: Inbound) {
        perfObserve(frame)
        // The frame's kind, for a hang report.
        if let kind = Mirror(reflecting: frame).children.first?.label { HangTrail.shared.note("frame \(kind)") }
        // Streamed text is gathered and shown a few dozen times a second
        // (`streamed`). Any other frame may read or change a reply, so
        // what is waiting goes into its row first: frames keep their
        // order. Device states touch no transcript and are frequent.
        switch frame {
        case .streamDelta, .entityState, .entityResult, .cameraEvent: break
        default: flushStreamedText()
        }
        if case .sessionSwitch(let change) = frame {
            handle(change)
            return
        }
        // A call to one of this app's tools belongs to no thread.
        if case .clientCall(let call) = frame {
            handleClientCall(call)
            return
        }
        // Home devices belong to no thread: the store is gateway-wide.
        if case .entityState(let state) = frame {
            handleEntityState(state)
            return
        }
        // So do the cameras' detections.
        if case .cameraEvent(let event) = frame {
            handleCameraEvent(event)
            return
        }
        if case .entityResult(let result) = frame {
            handleEntityResult(result)
            return
        }
        // The thread list itself (thread sync) belongs to no thread.
        if threadSyncTake(frame) { return }
        // Saved views are gateway-wide, and the answer to an open (by
        // request id) is a short notice, never a line in a transcript.
        if savedViewsTake(frame) { return }
        // The household space, relay notices and a member's read-only
        // tiles are gateway-wide too, and never lines in a transcript.
        if householdTake(frame) { return }
        // Push registration answers and taps (AppModel+Push).
        if pushTake(frame) { return }
        // The shared focus timer (AppModel+Focus).
        if focusTake(frame) { return }
        // The house view (AppModel+House).
        if houseTake(frame) { return }
        // The answer to a button on a plugin's tile is said on the tile.
        if pluginButtonTake(frame) { return }
        guard let target = Threads.route(
            sessionKey: frame.sessionKey, requestID: frame.requestID, sessions: threadSessions,
            requestOwners: requestOwners, active: activeThreadID)
        else {
            // A session no thread here has. A refusal of a message this
            // device sent there (its thread left the list meanwhile) is
            // still said, and the message is put back.
            if case .error(let error) = frame, let sent = sentLog.take(refusedBy: error) {
                sendRefused(sent, error: error)
            }
            return
        }
        withThread(target) { handle(frame) }
    }

    /// Remembers which thread sent a request.
    func own(_ requestID: String) {
        requestOwners[requestID] = scopeThreadID
        requestOrder.append(requestID)
        while requestOrder.count > 300 {
            requestOwners.removeValue(forKey: requestOrder.removeFirst())
        }
    }

    /// Names a thread after the first thing said in it.
    func nameThread(after text: String) {
        let index = scopeIndex
        if threadMode == .synced {
            // The gateway applies a name from the first message only while
            // the title is still automatic, so two devices naming a new
            // thread at once do not fight, and a manual name always wins.
            guard threads[index].id != Threads.mainID, !threads[index].localOnly, threads[index].titleAuto,
                  Threads.isPlaceholder(threads[index].title),
                  let title = Threads.title(fromFirstMessage: text) else { return }
            submitThreadEdit(.rename(id: threads[index].id, title: title, auto: true))
            return
        }
        guard threads[index].id != Threads.mainID, Threads.isPlaceholder(threads[index].title),
              let title = Threads.title(fromFirstMessage: text) else { return }
        threads[index].title = title
        saveThreads()
    }

    // MARK: Sending

    /// Uploads a message's images and sends it in the thread's session.
    func transmit(_ message: Conversation.Outgoing, thread threadID: String) {
        guard let gateway, let index = threads.firstIndex(where: { $0.id == threadID }) else { return }
        let key = threads[index].sessionKey ?? ""
        Task { [weak self] in
            var ids: [String] = []
            if !message.attachments.isEmpty {
                guard let self else { return }
                do {
                    ids = try await self.upload(message.attachments)
                } catch {
                    self.sendFailed("The image could not be uploaded, so the message was not sent. \(error.localizedDescription)", thread: threadID)
                    return
                }
            }
            do {
                // `interrupt` only on a live connection and only for text
                // that interrupts (never a command or an approval reply).
                let mode = SendChoice.mode(
                    interrupt: message.mode == ChatMode.interrupt, live: self?.liveNegotiated == true, text: message.text)
                if message.mode != nil, mode == nil {
                    self?.interruptDropped(
                        message.requestID, notice: "Sent as a normal message: this connection cannot interrupt, so nothing was stopped.")
                }
                self?.perfSent(message.requestID)
                try await gateway.send(ChatMessageOut(
                    sessionKey: key, requestID: message.requestID, text: message.text, attachments: ids, mode: mode))
            } catch {
                self?.sendFailed("The message could not be sent.", thread: threadID)
            }
        }
    }

    /// Reports a failed send in the thread the message was sent from,
    /// wherever the user is by then.
    private func sendFailed(_ text: String, thread threadID: String) {
        withThread(threadID) { append(ChatItem(role: .fault, text: text)) }
        onTurnError?(text)
    }

    // MARK: Sessions

    /// Asks the gateway to create a session for a thread. The answer names
    /// the thread by its id.
    func requestSession(for threadID: String) {
        // A synced thread gets its session from the gateway's `create`.
        guard threadMode == .local || threads.first(where: { $0.id == threadID })?.localOnly == true else { return }
        guard connection == .online, let gateway,
              let index = threads.firstIndex(where: { $0.id == threadID }),
              threads[index].sessionKey == nil, !threads[index].awaitingSession else { return }
        threads[index].awaitingSession = true
        Task { try? await gateway.send(SessionSwitchOut(action: "create", requestID: threadID)) }
    }

    /// Reopens a thread's session on this connection, so its canvas and
    /// session info keep arriving, and asks for its recent messages when
    /// the thread has none on screen (after a relaunch).
    func reopenSession(of threadID: String) {
        guard connection == .online, let gateway,
              let index = threads.firstIndex(where: { $0.id == threadID }),
              let key = threads[index].sessionKey else { return }
        threads[index].historyRequested = true
        var open = SessionSwitchOut(action: "switch", sessionKey: key)
        if historyOff(index) { open.history = false }
        Task {
            try? await gateway.send(open)
            try? await gateway.send(SurfaceSyncOut(sessionKey: key))
        }
        // With paged history the transcript comes from the gateway's pages,
        // not from the switch's answer.
        if pagedHistory(index) { refreshHistory(threadID) }
    }

    func handle(_ change: SessionSwitchIn) {
        switch change.action {
        case "created":
            guard let threadID = change.requestID, let key = change.sessionKey, !key.isEmpty,
                  let index = threads.firstIndex(where: { $0.id == threadID }) else { return }
            // Asked for before the gateway's list arrived: a synced thread
            // gets its session from the list (its `create`), and its
            // waiting messages go there.
            guard threadMode == .local || threads[index].localOnly else { return }
            threads[index].awaitingSession = false
            withThread(threadID) { sessionKey = key }
            let waiting = threads[index].outbox
            threads[index].outbox = []
            for message in waiting { transmit(message, thread: threadID) }
            savedViewSessionCreated(thread: threadID, sessionKey: key)
        case "watched":
            // A thread reopened after a reconnect (AppModel+Reconnect).
            guard let key = change.sessionKey,
                  let index = threads.firstIndex(where: { $0.sessionKey == key }) else { return }
            caughtUp(thread: threads[index].id, history: change.history ?? [])
        case "history":
            if let request = change.requestID, request.hasPrefix(Self.catchUpPrefix) {
                caughtUp(thread: String(request.dropFirst(Self.catchUpPrefix.count)), history: change.history ?? [])
                return
            }
            // A sub-agent's transcript, asked for by showSubAgent.
            guard var open = openSubAgent, open.agent.sessionKey == change.sessionKey else { return }
            open.items = Self.chatItems(from: change.history ?? [])
            open.loading = false
            openSubAgent = open
        case "switched":
            guard let key = change.sessionKey,
                  let index = threads.firstIndex(where: { $0.sessionKey == key }) else { return }
            // History fills a thread that has nothing on screen. One that
            // already shows its conversation keeps what it has; one with
            // paged history gets its pages instead.
            guard !pagedHistory(index), threads[index].items.isEmpty, let history = change.history else { return }
            threads[index].items = Self.chatItems(from: history.suffix(100))
        default:
            break
        }
    }

    /// Stored messages as conversation rows: what was asked and what was
    /// answered. Other roles (tool records, system notes) are left out.
    static func chatItems(from history: some Sequence<SessionSwitchIn.Message>) -> [ChatItem] {
        history.compactMap { message in
            switch message.role {
            case "user":
                // Shown as it was typed; a message that came with pictures
                // says how many instead of showing the gateway's notes.
                let text = CatchUp.displayText(ofStoredUserMessage: message.content)
                let pictures = CatchUp.attachmentCount(ofStoredUserMessage: message.content)
                if pictures == 0 { return ChatItem(role: .user, text: text) }
                let note = pictures == 1 ? "[1 image]" : "[\(pictures) images]"
                return ChatItem(role: .user, text: text.isEmpty ? note : "\(text)\n\(note)")
            case "assistant": return message.content.isEmpty ? nil : ChatItem(role: .assistant, text: message.content)
            default: return nil
            }
        }
    }

    // MARK: Sub-agents

    /// Opens a sub-agent's transcript in place of the conversation and asks
    /// the gateway for it. A sub-agent has its own session; reading it does
    /// not move this connection there.
    public func showSubAgent(_ agent: SessionSubAgent) {
        openSubAgent = SubAgentTranscript(agent: agent, items: openSubAgent?.agent.id == agent.id ? openSubAgent?.items ?? [] : [], loading: true)
        guard connection == .online, let gateway, !demoMode else {
            openSubAgent?.loading = false
            return
        }
        let key = agent.sessionKey
        Task { try? await gateway.send(SessionSwitchOut(action: "history", sessionKey: key, requestID: "sub:\(key)")) }
    }

    /// Asks again for the open sub-agent's transcript.
    public func refreshSubAgent() {
        if let agent = openSubAgent?.agent { showSubAgent(agent) }
    }

    public func closeSubAgent() { openSubAgent = nil }

    /// Stops one sub-agent of the thread on screen (and any it spawned),
    /// leaving the thread's own turn and its other sub-agents running.
    public func stopSubAgent(_ agent: SessionSubAgent) {
        guard agent.isRunning else { return }
        send("/stop \(agent.sessionKey)")
    }

    /// Sends a running sub-agent a message. It reads it before its next
    /// step; the thread's own turn is not touched.
    public func tellSubAgent(_ agent: SessionSubAgent, _ text: String) -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // By its label where that is one word no other sub-agent has: the
        // line stays in the conversation.
        let label = agent.label ?? ""
        let named = !label.isEmpty && !label.contains(where: \.isWhitespace)
            && threads[scopeIndex].subagents.filter { $0.label == label }.count == 1
        guard agent.isRunning, !text.isEmpty,
              send("/tell \(named ? label : agent.sessionKey) \(text)") else { return false }
        if openSubAgent?.agent.id == agent.id { openSubAgent?.items.append(ChatItem(role: .user, text: text)) }
        return true
    }

    /// The work of the turn running in the thread on screen, once there is
    /// enough of it to follow.
    public var activeRun: RunState? {
        guard threads[scopeIndex].busy || demoMode, let run = threads[scopeIndex].run, run.worthShowing else { return nil }
        return run
    }

    /// Closes a sub-agent: it is taken off the list, and stopped first if
    /// it is still running. The gateway keeps its session.
    public func closeSubAgent(_ agent: SessionSubAgent) {
        if agent.isRunning, !demoMode { stopSubAgent(agent) }
        if openSubAgent?.agent.id == agent.id { openSubAgent = nil }
        threads[scopeIndex].dismissedSubAgents.insert(agent.id)
    }

    /// The gateway sent a thread's sub-agent list. If the one whose
    /// transcript is open is in it, its status is brought up to date, and
    /// when it has just finished its transcript is fetched again: the
    /// result is stored when the sub-agent ends.
    func subAgentsChanged(_ list: [SessionSubAgent]) {
        guard let open = openSubAgent, let current = list.first(where: { $0.id == open.agent.id }) else { return }
        let finished = open.agent.isRunning && !current.isRunning
        openSubAgent?.agent = current
        if finished { showSubAgent(current) }
    }

    /// The connection is up: threads still waiting for a session ask
    /// again, and the thread on screen is reopened if the hello did not
    /// already name it.
    func threadsCameOnline() {
        for index in threads.indices { threads[index].awaitingSession = false }
        for thread in threads where thread.id != Threads.mainID && thread.sessionKey == nil {
            requestSession(for: thread.id)
        }
        // Every thread with a session is opened on the new connection and
        // brought up to date (AppModel+Reconnect.swift).
        rejoinThreads()
    }

    // MARK: Opening, switching, closing

    /// Starts a new thread and shows it. Its session is made on the
    /// gateway right away when connected, or with the next connection.
    public func newThread() {
        guard canAddThread else { return }
        if threadMode == .synced {
            newSyncedThread()
            return
        }
        let thread = Conversation(id: "t-\(UUID().uuidString)", title: Threads.nextTitle(existing: threads.map(\.title)))
        threads.append(thread)
        saveThreads()
        selectThread(thread.id)
        requestSession(for: thread.id)
    }

    /// Shows another thread. The one left behind keeps running.
    public func selectThread(_ id: String) {
        guard id != activeThreadID, let next = threads.firstIndex(where: { $0.id == id }) else { return }
        perfThreadSwitch(to: id)
        if let current = threads.firstIndex(where: { $0.id == activeThreadID }) {
            threads[current].draft = unsentDraft
            threads[current].canvasOpen = canvasPresented
        }
        voice.stopSpeaking()
        openSubAgent = nil
        // The thread coming on screen shows all that has streamed into it.
        flushStreamedText()
        cancelFullReads(keeping: id)
        activeThreadID = id
        scopeThreadID = id
        sessionBox.value = threads[next].sessionKey
        threads[next].unread = false
        threads[next].asked = false
        unsentDraft = threads[next].draft
        canvasPresented = threads[next].canvasOpen && threads[next].surface.canvas != nil
        // Images put back for it while it was not on screen.
        if !threads[next].draftAttachments.isEmpty {
            let waiting = threads[next].draftAttachments
            threads[next].draftAttachments = []
            addToTray(waiting, about: threads[next].title)
        }
        // Reopen it on the gateway: this connection's active session moves
        // with the thread on screen, and a thread with nothing on screen
        // gets its history.
        reopenSession(of: id)
    }

    /// Shows the next or previous thread.
    public func cycleThread(forward: Bool) {
        if let id = Threads.neighbor(of: activeThreadID, in: threads.map(\.id), forward: forward) { selectThread(id) }
    }

    /// Shows the thread beside the one on screen, for a swipe on the
    /// conversation: the chips' order, with no way round at the ends. It
    /// is the same change as a tap on that thread's chip, made once for
    /// the swipe.
    public func swipeThread(forward: Bool) {
        guard let id = ThreadSwipe.neighbor(of: activeThreadID, in: threads.map(\.id), forward: forward) else { return }
        threadSwipeEntry = ThreadSwipeEntry(id: id, forward: forward, at: Date())
        selectThread(id)
    }

    /// Whether the thread on screen was just brought by a swipe, and which
    /// way: it slides in from that side. Asked as its view is made; a view
    /// made later for another reason (the text size) does not slide.
    func swipeEntry(now: Date = Date()) -> Bool? {
        guard let entry = threadSwipeEntry, entry.id == activeThreadID,
              now.timeIntervalSince(entry.at) < 0.5 else { return nil }
        return entry.forward
    }

    /// The names of the threads before and after the one on screen.
    var threadNeighbors: (previous: String?, next: String?) {
        guard let index = threads.firstIndex(where: { $0.id == activeThreadID }) else { return (nil, nil) }
        return (index > 0 ? threads[index - 1].title : nil, index + 1 < threads.count ? threads[index + 1].title : nil)
    }

    /// Shows the thread at a position in the list (1 is the first).
    public func selectThread(number: Int) {
        guard number >= 1, number <= threads.count else { return }
        selectThread(threads[number - 1].id)
    }

    /// Closes a thread. A turn still running in it is stopped. Its session
    /// stays on the gateway; only this app lets go of it. The main thread
    /// cannot be closed.
    public func closeThread(_ id: String) {
        guard id != Threads.mainID, let index = threads.firstIndex(where: { $0.id == id }) else { return }
        // With a gateway that keeps the list, closing is archiving: the
        // thread leaves every device and can be recalled.
        if threadMode == .synced, !threads[index].localOnly {
            archiveThread(id)
            return
        }
        if threads[index].busy, let key = threads[index].sessionKey, let gateway, connection == .online {
            Task { try? await gateway.send(ChatMessageOut(sessionKey: key, requestID: "req_\(UUID().uuidString)", text: "/stop")) }
        }
        if activeThreadID == id {
            let fallback = index > 0 ? threads[index - 1].id : Threads.mainID
            selectThread(fallback)
        }
        forgetThread(id)
    }

    /// Takes a thread off this device's list.
    func forgetThread(_ id: String) {
        // Main is always there.
        guard id != Threads.mainID else { return }
        if activeThreadID == id, let index = threads.firstIndex(where: { $0.id == id }) {
            selectThread(index > 0 ? threads[index - 1].id : Threads.mainID)
        }
        threads.removeAll { $0.id == id }
        scenesChanged() // its canvas and widgets bound no more sparks
        saveThreads()
    }

    // MARK: Saved on the device

    func saveThreads() {
        guard !demoMode else { return }
        let summaries = threads.map(threadSummary)
        if let data = try? JSONEncoder().encode(summaries) {
            UserDefaults.standard.set(data, forKey: scoped(Self.threadsDefaultsKey))
        }
    }

    static func loadThreads(key: String) -> [ThreadSummary] {
        guard let data = UserDefaults.standard.data(forKey: key),
              var saved = try? JSONDecoder().decode([ThreadSummary].self, from: data) else { return [] }
        // The main thread is always there and always first.
        if !saved.contains(where: { $0.id == Threads.mainID }) {
            saved.insert(ThreadSummary(id: Threads.mainID, title: Threads.mainTitle), at: 0)
        }
        return Array(saved.prefix(Threads.savedLimit))
    }

    /// What is saved of a thread, and what thread sync compares.
    func threadSummary(_ thread: Conversation) -> ThreadSummary {
        ThreadSummary(
            id: thread.id, title: thread.title, sessionKey: thread.sessionKey,
            stopOnDisconnect: thread.stopOnDisconnect ? true : nil,
            localOnly: thread.localOnly ? true : nil, note: thread.localOnly ? thread.note : nil)
    }

    // MARK: Demo

    /// Demo only: a second thread working in the background with a
    /// sub-agent, and a third with an unread reply.
    func loadDemoThreads() {
        var survey = Conversation(id: "t-demo-1", title: "Survey the alpha logs", sessionKey: "demo-1")
        survey.busy = true
        survey.items = [
            ChatItem(role: .user, text: "Survey the alpha logs for the last day and tell me what stands out."),
            ChatItem(role: .assistant, text: "Reading the logs", streaming: true),
        ]
        var notes = Conversation(id: "t-demo-2", title: "Draft the release note", sessionKey: "demo-2")
        notes.unread = true
        notes.items = [ChatItem(role: .assistant, text: "The draft is ready: three changes, one known issue.")]
        threads = [threads[0], survey, notes]
        threads[0].subagents = [
            SessionSubAgent(sessionKey: "sub-1", label: "rollout-history", task: "Collect the rollout history", status: "running", run: .demoSubAgent),
            SessionSubAgent(sessionKey: "sub-2", label: "error-rates", task: "Compare error rates", status: "completed"),
        ]
        if ProcessInfo.processInfo.arguments.contains("--demo-run") { threads[0].run = .demo }
        // The list is shown as the gateway keeps it, with an archive.
        loadDemoThreadSync()
    }

    /// Demo only (`--demo-threads=12`): this many open threads, more than a
    /// narrow bar has room for, the last one waiting on the user.
    public func loadDemoThreadCrowd(_ count: Int) {
        guard demoMode, threadMode == .synced else { return }
        let titles = [
            "Porch lights schedule", "Compare error rates", "Plan the Acme migration", "Rollout notes for job A",
            "Weekly summary", "Garage door routine", "Review projects.alpha", "Pack list", "Backup check",
        ]
        var rev = threadBoard.rev
        while threadBoard.threads.count < min(count, threadBoard.maxOpen) {
            let number = threadBoard.threads.count
            rev += 1
            var op = ThreadOpIn(op: "thread.put", thread: GatewayThread(
                id: "t-demo-c\(number)", title: titles[number % titles.count], titleAuto: false,
                sessionKey: "demo-c\(number)", position: number))
            op.rev = rev
            threadBoard.apply(op)
        }
        rebuildThreads()
        if let last = threads.indices.last, threads[last].id != activeThreadID {
            threads[last].unread = true
            threads[last].asked = true
        }
    }

    /// Demo only: a running sub-agent's transcript open.
    public func loadDemoSubAgent() {
        guard let agent = threads[0].subagents.first else { return }
        openSubAgent = SubAgentTranscript(agent: agent, items: [
            ChatItem(role: .user, text: "Collect the rollout history of the worker deployment for the last day and list each revision with its image."),
            ChatItem(role: .assistant, text: "Revisions so far:\n\n1. `41` at 19:12, image `v2.4.1`\n2. `40` at 09:03, image `v2.4.0`\n\nStill reading the events for revision 39."),
        ], loading: false)
    }
}

/// A thread brought on screen by a swipe on the conversation.
struct ThreadSwipeEntry {
    var id: String
    /// Towards the next thread (true) or the one before.
    var forward: Bool
    var at: Date
}
