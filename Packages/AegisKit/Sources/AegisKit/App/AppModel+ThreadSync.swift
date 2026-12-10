import AegisCore
import Foundation
import SwiftUI

/// Bookkeeping of thread sync that is not the list itself. The adoption
/// fields last for the identity's run of the app; the connection fields
/// are reset by every new connection.
struct ThreadSyncRound {
    /// A new connection's snapshot has not arrived yet.
    var awaitingSnapshot = false
    /// The device's own reconnect work (reopening every thread) ran on
    /// this connection.
    var localOnlineDone = false
    var lastSyncRequest = Date.distantPast
    /// The `thread_settings` request whose answer is awaited.
    var settingsRequest: String?

    /// This device's threads were offered to the gateway in this run.
    var adoptStarted = false
    var adoptRequests: Set<String> = []
    /// Local threads that had "stop if disconnected" on when they were
    /// offered: the setting is carried to the thread they became.
    var adoptPolicies: Set<String> = []
    /// A refusal that may go away (the cap, a storage error): offer again
    /// at the next connection.
    var adoptRetry = false
    /// A whole adopt request failed: its threads stay as they are.
    var adoptFailed = false
    /// Every adopt request was answered.
    var adoptDone = false
    /// The user was told where this device's earlier Main went.
    var mainMoveNoticed = false

    /// The demo's archive (the demo has no gateway).
    var demoArchive: [GatewayThread] = []
}

/// Thread sync (`threads.v1`, Conduit's docs/rich-client.md "Threads").
///
/// With a gateway that keeps the thread list, that list is the truth for
/// this identity: the gateway's ops are applied in revision order to
/// `threadBoard` (AegisCore), the changes made here are queued in
/// `threadUpdates` and sent one at a time, and what the interface lists is
/// the gateway's list with the unanswered changes laid over it. The
/// conversations (`threads`) are rebuilt from that after every change,
/// keeping each one's transcript, draft and canvas by id or by session.
///
/// A gateway that never sends a snapshot keeps the old behaviour exactly:
/// the device's own list, saved on the device (`ThreadSyncMode.local`).
extension AppModel {
    static let threadSyncFlagsKey = "aegis.threads.sync.v1"
    static let archivedHistoryPrefix = "arch:"

    /// Adoption is over for this identity: a thread the gateway's list does
    /// not have is gone from it, not waiting to be adopted.
    var adoptSettled: Bool { threadFlags.adopted || threadRound.adoptDone }

    // MARK: Identity

    /// Loads the identity's sync flags and shows its saved list until the
    /// gateway's snapshot arrives. Called after the threads are restored.
    func loadThreadSync() {
        snapshotWait?.cancel()
        snapshotWait = nil
        archivedRefresh?.cancel()
        threadFlags = UserDefaults.standard.data(forKey: scoped(Self.threadSyncFlagsKey))
            .flatMap { try? JSONDecoder().decode(ThreadSyncFlags.self, from: $0) } ?? ThreadSyncFlags()
        threadMode = ThreadSyncGate.launchMode(threadFlags)
        threadBoard = ThreadBoard()
        threadUpdates = ThreadUpdates()
        threadRound = ThreadSyncRound()
        archivedThreads.reset()
        archivedOpen = false
        archivedTranscript = nil
        threadSettings = nil
        threadSettingsNote = nil
        archiveConfirmation = nil
        renamingThread = nil
        if threadMode == .synced {
            threadBoard.seed(threads.map(threadSummary))
            rebuildThreads()
        }
    }

    func saveThreadFlags() {
        guard !demoMode, let data = try? JSONEncoder().encode(threadFlags) else { return }
        UserDefaults.standard.set(data, forKey: scoped(Self.threadSyncFlagsKey))
    }

    // MARK: Connection

    /// The connection is up. Returns whether the device's own reconnect
    /// work runs now: at once with a gateway not known to keep threads (as
    /// before thread sync), otherwise after the snapshot, or after
    /// `ThreadSyncGate.snapshotWait` without one.
    func threadSyncCameOnline() -> Bool {
        threadBoard.connectionLost()
        threadUpdates.connectionLost()
        archivedThreads.connectionLost()
        threadRound.awaitingSnapshot = true
        threadRound.localOnlineDone = ThreadSyncGate.reconnectsLocally(threadMode)
        threadRound.settingsRequest = nil
        snapshotWait?.cancel()
        snapshotWait = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(ThreadSyncGate.snapshotWait * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.noThreadSnapshot()
        }
        return threadRound.localOnlineDone
    }

    func threadSyncWentOffline() {
        snapshotWait?.cancel()
        snapshotWait = nil
        threadBoard.connectionLost()
        threadUpdates.connectionLost()
        archivedThreads.connectionLost()
        threadRound.awaitingSnapshot = false
        threadRound.settingsRequest = nil
        if archivedTranscript?.loading == true { archivedTranscript?.loading = false }
        for index in threads.indices { threads[index].remoteBusy = false }
    }

    /// No snapshot came: a gateway without `threads.v1` (an older one, or
    /// one rolled back). The device keeps its own list from here on.
    func noThreadSnapshot() {
        guard connection == .online, threadRound.awaitingSnapshot else { return }
        threadRound.awaitingSnapshot = false
        guard threadMode == .synced || threadFlags.gatewayThreads else { return }
        ThreadSyncGate.noSnapshot(&threadFlags)
        saveThreadFlags()
        threadMode = .local
        threadUpdates.clear()
        archivedOpen = false
        archivedTranscript = nil
        threadSettings = nil
        for index in threads.indices {
            threads[index].remoteBusy = false
            threads[index].localOnly = false
            threads[index].note = nil
        }
        saveThreads()
        if !threadRound.localOnlineDone {
            threadRound.localOnlineDone = true
            threadsCameOnline()
        }
    }

    // MARK: Frames

    /// Takes the frames that belong to thread sync. True when taken.
    func threadSyncTake(_ frame: Inbound) -> Bool {
        switch frame {
        case .threadOp(let op):
            handleThreadOp(op)
        case .threadAck(let ack):
            handleThreadAck(ack)
        case .threadArchived(let page):
            archivedThreads.receive(page)
        case .threadSettings(let settings):
            handleThreadSettings(settings)
        case .error(let error):
            return threadSyncError(error)
        default:
            return false
        }
        return true
    }

    private func threadSyncError(_ error: ErrorResponse) -> Bool {
        if let requestID = error.requestID, !requestID.isEmpty {
            if threadUpdates.owns(requestID) {
                editRefused(requestID, error)
                return true
            }
            if archivedThreads.failed(requestID: requestID, message: error.message) { return true }
            if requestID == threadRound.settingsRequest {
                threadRound.settingsRequest = nil
                threadSettingsNote = error.message
                return true
            }
            return false
        }
        // The list could not be read for the snapshot: none follows, and
        // the wait for it decides what this device does.
        if threadRound.awaitingSnapshot, error.code == "unavailable", (error.sessionKey ?? "").isEmpty { return true }
        return false
    }

    func handleThreadOp(_ op: ThreadOpIn) {
        switch threadBoard.apply(op) {
        case .ignored:
            return
        case .needsSync:
            requestThreadSync()
            return
        case .applied:
            break
        }
        switch op.op {
        case "snapshot":
            threadSnapshotArrived()
        case "thread.busy":
            threadBusyChanged(op)
        default:
            let deleted: String? = op.op == "thread.remove" && op.reason == "deleted"
                ? op.id.flatMap { id in threads.first(where: { $0.id == id })?.title } : nil
            rebuildThreads()
            // Said after the list settles, so it is the notice left shown.
            if let deleted { showSavedViewNotice("\u{201C}\(deleted)\u{201D} was deleted on the gateway.") }
            scheduleArchivedRefresh()
        }
    }

    private func threadSnapshotArrived() {
        let newConnection = threadRound.awaitingSnapshot
        threadRound.awaitingSnapshot = false
        snapshotWait?.cancel()
        snapshotWait = nil
        threadMode = .synced
        if !threadFlags.gatewayThreads {
            ThreadSyncGate.snapshotArrived(&threadFlags)
            saveThreadFlags()
        }
        // What was asked on a connection that dropped is sent again only
        // where the snapshot does not show it done.
        if newConnection { threadUpdates.reconcile(with: threadBoard) }
        if !threadFlags.adopted, !threadRound.adoptStarted { startAdoption() }
        if newConnection { createMissingThreads() }
        rebuildThreads()
        if newConnection {
            // Every thread is reopened on this connection and brought up
            // to date, as after any reconnect (AppModel+Reconnect).
            if !threadRound.localOnlineDone {
                threadRound.localOnlineDone = true
                rejoinThreads()
            }
            requestThreadSettings()
            if archivedOpen { refreshArchived() }
        }
        sendNextThreadEdit()
    }

    /// A turn started or ended in a thread, here or on another device.
    private func threadBusyChanged(_ op: ThreadOpIn) {
        guard let id = op.id, let index = threads.firstIndex(where: { $0.id == id }) else { return }
        let busy = op.busy ?? false
        threads[index].remoteBusy = busy
        guard !busy else { return }
        threadActivityEnded(id)
    }

    /// A turn ended in a thread. Unless this device received its reply as
    /// a stream, what was written is read from the session so a second
    /// device showing the thread is up to date. A thread with nothing on
    /// screen reads its history when it is opened.
    func threadActivityEnded(_ id: String) {
        guard let thread = threads.first(where: { $0.id == id }), !thread.busy, thread.sessionKey != nil,
              !thread.items.isEmpty || thread.id == activeThreadID else { return }
        if let end = thread.lastStreamEnd, Date().timeIntervalSince(end) < 5 { return }
        fetchMissed(thread: id)
    }

    func requestThreadSync() {
        guard connection == .online, let gateway, !demoMode,
              Date().timeIntervalSince(threadRound.lastSyncRequest) > 1 else { return }
        threadRound.lastSyncRequest = Date()
        let rev = threadBoard.rev
        Task { try? await gateway.send(ThreadSyncOut(rev: rev)) }
    }

    // MARK: Changes made here

    func newThreadRequestID() -> String { "thr_\(UUID().uuidString)" }

    /// Queues a change, shows it at once, and sends it when the changes
    /// before it are answered.
    func submitThreadEdit(_ kind: ThreadEdit.Kind) {
        threadUpdates.enqueue(ThreadEdit(requestID: newThreadRequestID(), kind: kind))
        rebuildThreads()
        sendNextThreadEdit()
    }

    /// Sends the next change, one at a time.
    func sendNextThreadEdit() {
        guard threadMode == .synced else { return }
        if demoMode {
            while let edit = threadUpdates.next() { demoAnswer(edit) }
            rebuildThreads()
            return
        }
        guard connection == .online, threadBoard.synced, let gateway, let edit = threadUpdates.next() else { return }
        let frame = edit.frame
        Task { try? await gateway.send(frame) }
    }

    private func handleThreadAck(_ ack: ThreadAckIn) {
        guard let edit = threadUpdates.answered(ack.requestID) else { return }
        if case .adopt = edit.kind { adoptAnswered(ack) }
        rebuildThreads()
        scheduleArchivedRefresh()
        sendNextThreadEdit()
    }

    private func editRefused(_ requestID: String, _ error: ErrorResponse) {
        guard let edit = threadUpdates.answered(requestID) else { return }
        var text: String
        if case .adopt = edit.kind {
            threadRound.adoptRequests.remove(requestID)
            threadRound.adoptFailed = true
            text = "This device\u{2019}s threads could not be synced (\(error.message)). They stay on this device and are offered again at the next connection."
            if threadRound.adoptRequests.isEmpty { adoptionFinished() }
        } else {
            text = edit.refusalText(code: error.code, message: error.message)
            if case .create(let id, _) = edit.kind, threads.first(where: { $0.id == id })?.outbox.isEmpty == false {
                text += " Its unsent messages were not delivered."
            }
        }
        // The list goes back to the gateway's; the refusal is said last so
        // it is the notice left on screen.
        rebuildThreads()
        showSavedViewNotice(text)
        sendNextThreadEdit()
    }

    // MARK: Adoption

    /// Offers the threads this device kept on its own to the gateway, the
    /// first time the gateway keeps threads for this identity.
    private func startAdoption() {
        threadRound.adoptStarted = true
        let plan = ThreadAdopt.plan(local: threads.map(threadSummary), board: threadBoard.threads)
        threadRound.adoptPolicies = Set(threads.filter(\.stopOnDisconnect).map(\.id))
        for batch in plan.adopt {
            let requestID = newThreadRequestID()
            threadRound.adoptRequests.insert(requestID)
            threadUpdates.enqueue(ThreadEdit(requestID: requestID, kind: .adopt(batch)))
        }
        for thread in plan.create { queueCreate(thread) }
        if threadRound.adoptRequests.isEmpty { adoptionFinished() }
    }

    /// Threads made here that never got a session (made offline, or while
    /// the gateway was being asked) are made on the gateway with their ids.
    private func createMissingThreads() {
        for thread in threads where thread.id != Threads.mainID && !thread.localOnly && thread.sessionKey == nil {
            queueCreate(threadSummary(thread))
        }
    }

    private func queueCreate(_ thread: ThreadSummary) {
        guard threadBoard.thread(thread.id) == nil else { return }
        let queued = threadUpdates.queue.contains {
            if case .create(let id, _) = $0.kind { return id == thread.id }
            return false
        }
        guard !queued else { return }
        threadUpdates.enqueue(ThreadEdit(requestID: newThreadRequestID(), kind: .create(id: thread.id, title: thread.title)))
    }

    private func adoptAnswered(_ ack: ThreadAckIn) {
        threadRound.adoptRequests.remove(ack.requestID)
        for adopted in ack.adopted where threadRound.adoptPolicies.contains(adopted.localID) {
            if let held = threadBoard.thread(adopted.id), !held.main, !held.stopOnDisconnect {
                threadUpdates.enqueue(ThreadEdit(
                    requestID: newThreadRequestID(),
                    kind: .policy(id: adopted.id, on: true, graceSeconds: Threads.disconnectGraceSeconds)))
            }
        }
        for refused in ack.refused { adoptRefused(refused) }
        if threadRound.adoptRequests.isEmpty { adoptionFinished() }
    }

    private func adoptRefused(_ refused: ThreadAckIn.Refused) {
        guard let index = threads.firstIndex(where: { $0.id == refused.localID || $0.origin == refused.localID }) else { return }
        let id = threads[index].id
        switch ThreadAdopt.refusal(code: refused.code, message: refused.message) {
        case .archived:
            let title = threads[index].title
            forgetThread(id)
            showSavedViewNotice("\u{201C}\(title)\u{201D} is archived on the gateway. Find it under Archived threads.")
        case .keepLocal(let note, let retry):
            if retry { threadRound.adoptRetry = true }
            threads[index].localOnly = true
            threads[index].note = note
            withThread(id) { append(ChatItem(role: .notice, text: note)) }
        }
    }

    private func adoptionFinished() {
        threadRound.adoptDone = !threadRound.adoptFailed
        if threadRound.adoptDone, !threadRound.adoptRetry, !threadFlags.adopted {
            threadFlags.adopted = true
            saveThreadFlags()
        }
    }

    // MARK: The list on screen

    /// Lines the conversations up with the gateway's list and the changes
    /// still waiting. Each conversation keeps its transcript, draft and
    /// canvas; one the gateway knows under another id or session follows
    /// it; the thread on screen stays on screen when it still exists.
    func rebuildThreads() {
        guard threadMode == .synced else { return }
        let view = threadUpdates.view(of: threadBoard)
        let settled = adoptSettled
        let claims = ThreadAdopt.claims(gateway: view, local: threads.map(threadSummary), adoptSettled: settled)
        var held: [String: Conversation] = [:]
        for thread in threads where held[thread.id] == nil { held[thread.id] = thread }
        let activeBefore = activeThreadID
        let scopeBefore = scopeThreadID
        let activeKeyBefore = held[activeBefore]?.sessionKey
        var renamed: [String: String] = [:]
        var next: [Conversation] = []
        var flush: [String] = []
        for entry in view {
            var thread: Conversation
            if let localID = claims.byGateway[entry.id], var kept = held[localID] {
                if localID != entry.id {
                    renamed[localID] = entry.id
                    if kept.origin == nil { kept.origin = localID }
                }
                kept.id = entry.id
                thread = kept
            } else {
                thread = Conversation(id: entry.id, title: entry.title)
            }
            thread.title = entry.title
            thread.titleAuto = entry.titleAuto
            thread.keep = entry.keep
            thread.localOnly = false
            thread.note = nil
            thread.stopOnDisconnect = entry.stopOnDisconnect
            thread.remoteBusy = entry.busy
            if !entry.sessionKey.isEmpty, entry.sessionKey != thread.syncedKey {
                thread.syncedKey = entry.sessionKey
                if thread.sessionKey != entry.sessionKey {
                    // Another conversation now (Main followed /topic or
                    // /home on another device): what was shown is not it.
                    if thread.sessionKey != nil { Self.clearConversation(&thread) }
                    thread.sessionKey = entry.sessionKey
                    if !thread.outbox.isEmpty { flush.append(thread.id) }
                }
            }
            next.append(thread)
        }
        var taken = Set(next.map(\.id))
        for localID in claims.unclaimed {
            guard var kept = held[localID], ThreadAdopt.keepsUnclaimed(threadSummary(kept), adoptSettled: settled) else { continue }
            if taken.contains(kept.id) {
                let newID = ThreadAdopt.localID(for: kept.id, taken: taken)
                if kept.origin == nil { kept.origin = kept.id }
                if kept.id == Threads.mainID { kept.title = ThreadAdopt.localMainTitle }
                kept.id = newID
            }
            taken.insert(kept.id)
            next.append(kept)
        }
        // This device's earlier Main became a thread of its own (the
        // gateway chose another device's Main as the shared one): said once.
        let listed = Set(view.map(\.id))
        let movedMain: Conversation? = threadRound.mainMoveNoticed ? nil : next.first(where: {
            $0.origin == Threads.mainID && $0.id != Threads.mainID && listed.contains($0.id)
        })
        for (request, owner) in requestOwners {
            if let moved = renamed[owner] { requestOwners[request] = moved }
        }
        threads = next
        settleActiveThread(was: activeBefore, key: activeKeyBefore, renamed: renamed)
        // Called while another thread is addressed (a reply naming its
        // thread): that one stays addressed.
        if scopeBefore != activeBefore {
            let scoped = renamed[scopeBefore] ?? scopeBefore
            if threads.contains(where: { $0.id == scoped }) { scopeThreadID = scoped }
        }
        for id in flush {
            guard let index = threads.firstIndex(where: { $0.id == id }) else { continue }
            let waiting = threads[index].outbox
            threads[index].outbox = []
            for message in waiting { transmit(message, thread: id) }
        }
        if let movedMain {
            threadRound.mainMoveNoticed = true
            showSavedViewNotice(
                "Main is now shared by all your devices. This device\u{2019}s earlier Main conversation is the thread \u{201C}\(movedMain.title)\u{201D}.")
        }
        scenesChanged()
        saveThreads()
    }

    /// After the list changed: the thread on screen is the same one if it
    /// is still there (under a new id if it got one), else Main.
    private func settleActiveThread(was previous: String, key previousKey: String?, renamed: [String: String]) {
        var active = previous
        if !threads.contains(where: { $0.id == active }) {
            if let moved = renamed[active], threads.contains(where: { $0.id == moved }) {
                active = moved
            } else {
                active = threads.contains(where: { $0.id == Threads.mainID }) ? Threads.mainID : threads.first?.id ?? Threads.mainID
                showSavedViewNotice("The thread on screen was archived on another device.")
            }
        }
        let wasSameConversation = active == previous || renamed[previous] == active
        activeThreadID = active
        scopeThreadID = active
        guard let index = threads.firstIndex(where: { $0.id == active }) else { return }
        sessionBox.value = threads[index].sessionKey
        if !wasSameConversation {
            openSubAgent = nil
            threads[index].unread = false
            unsentDraft = threads[index].draft
            canvasPresented = threads[index].canvasOpen && threads[index].surface.canvas != nil
        }
        if let key = threads[index].sessionKey, key != previousKey || !wasSameConversation {
            reopenSession(of: active)
        }
    }

    /// Forgets what a thread showed of a session it no longer has.
    static func clearConversation(_ thread: inout Conversation) {
        thread.items = []
        thread.activity = []
        thread.trace = []
        thread.surface = SurfaceState()
        thread.session = SessionStatus()
        thread.subagents = []
        thread.dismissedSubAgents = []
        thread.busy = false
        thread.reattached = false
        thread.canvasOpen = false
        thread.historyRequested = false
        thread.mergeNextHistory = false
        thread.adoptBusyFromInfo = false
    }
}
