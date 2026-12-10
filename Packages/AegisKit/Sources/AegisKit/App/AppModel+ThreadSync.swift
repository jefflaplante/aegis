import AegisCore
import Foundation
import SwiftUI

/// Bookkeeping of thread sync that is not the list itself. The connection
/// fields are reset by every new connection; the rest lasts for the
/// identity's run of the app.
struct ThreadSyncRound {
    /// What `gateway_info` decided on this connection (nil: not seen yet).
    var start: ThreadSyncGate.Start?
    /// This connection's first snapshot arrived.
    var snapshotThisConnection = false
    /// The device's own reconnect work (reopening every thread) ran on
    /// this connection.
    var localOnlineDone = false
    var lastSyncRequest = Date.distantPast
    /// `thread_sync` retries after the gateway could not send its list.
    var retryAttempt = 0
    /// The `thread_settings` request whose answer is awaited.
    var settingsRequest: String?
    /// Local threads offered or made on this connection (each at most once
    /// per connection).
    var attempted: Set<String> = []
    /// Told the user that sends wait for the list, on this connection.
    var holdNoticed = false

    /// This device's threads offered to the gateway.
    var adoption = AdoptionRound()
    /// Local ids offered with "stop if disconnected" on.
    var policies: Set<String> = []
    /// Sessions the gateway said left the list (archived, deleted,
    /// expired): their conversations may go.
    var released: Set<String> = []
    /// The user was told where this device's earlier Main went.
    var mainMoveNoticed = false

    /// The demo's archive (the demo has no gateway).
    var demoArchive: [GatewayThread] = []
}

/// Thread sync (`threads.v1`, Conduit's docs/rich-client.md "Threads").
///
/// With a gateway that keeps the thread list, that list is the truth for
/// this identity: its ops are applied in revision order to `threadBoard`
/// (AegisCore), the changes made here are queued in `threadUpdates` and
/// sent one at a time, and the conversations are lined up with the
/// gateway's list plus the changes still waiting (`ThreadListPlan`, in
/// AppModel+ThreadList). A gateway that does not keep threads leaves the
/// device's own list exactly as before (`ThreadSyncMode.local`).
extension AppModel {
    static let threadSyncFlagsKey = "aegis.threads.sync.v1"
    static let archivedHistoryPrefix = "arch:"

    /// Adoption is over for this identity: a thread the gateway's list does
    /// not have is offered again rather than waited for.
    var adoptSettled: Bool { threadFlags.adopted || threadRound.adoption.done }

    // MARK: Identity

    /// Loads the identity's sync flags and shows its saved list until the
    /// gateway's snapshot arrives. Called after the threads are restored.
    func loadThreadSync() {
        snapshotWait?.cancel()
        snapshotWait = nil
        threadSyncRetry?.cancel()
        archivedRefresh?.cancel()
        threadFlags = UserDefaults.standard.data(forKey: scoped(Self.threadSyncFlagsKey))
            .flatMap { try? JSONDecoder().decode(ThreadSyncFlags.self, from: $0) } ?? ThreadSyncFlags()
        threadMode = ThreadSyncGate.launchMode(threadFlags)
        threadBoard = ThreadBoard()
        threadUpdates = ThreadUpdates()
        threadRound = ThreadSyncRound()
        sentLog = SentLog()
        sentAttachments = [:]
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

    /// The connection is up. What happens next waits for `gateway_info`,
    /// its first frame (`threadSyncInfo`); if none can be read, the old
    /// rule applies after `ThreadSyncGate.snapshotWait`.
    func threadSyncCameOnline() {
        threadBoard.connectionLost()
        threadUpdates.connectionLost()
        archivedThreads.connectionLost()
        threadRound.start = nil
        threadRound.snapshotThisConnection = false
        threadRound.localOnlineDone = false
        threadRound.retryAttempt = 0
        threadRound.settingsRequest = nil
        threadRound.attempted = []
        threadRound.holdNoticed = false
        if threadRound.adoption.started, !threadRound.adoption.done {
            // An offering cut off by the drop starts over (adopt is
            // idempotent), with what is on the device now.
            threadRound.adoption.reset()
            threadUpdates.removeAdopts()
        }
        threadSyncRetry?.cancel()
        armSnapshotWait()
    }

    private func armSnapshotWait() {
        snapshotWait?.cancel()
        snapshotWait = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(ThreadSyncGate.snapshotWait * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.snapshotWaitEnded()
        }
    }

    /// `gateway_info` arrived: whether the gateway said it keeps threads.
    func threadSyncInfo(_ info: GatewayInfo) {
        guard !demoMode, threadRound.start == nil, connection == .online else { return }
        let start = ThreadSyncGate.start(supports: info.supports, mode: threadMode)
        threadRound.start = start
        switch start {
        case .awaitPromised, .awaitThenFallBack:
            // Promised: the snapshot (or `thread_op unavailable`) will come,
            // and the wait only lets the threads catch up meanwhile.
            break
        case .local:
            snapshotWait?.cancel()
            snapshotWait = nil
            if threadMode == .synced {
                // The gateway says it does not keep threads for us now.
                fallBackToLocal()
            } else if !threadRound.localOnlineDone {
                threadRound.localOnlineDone = true
                threadsCameOnline()
            }
        }
    }

    func threadSyncWentOffline() {
        snapshotWait?.cancel()
        snapshotWait = nil
        threadSyncRetry?.cancel()
        threadBoard.connectionLost()
        threadUpdates.connectionLost()
        archivedThreads.connectionLost()
        threadRound.start = nil
        threadRound.snapshotThisConnection = false
        threadRound.settingsRequest = nil
        if archivedTranscript?.loading == true { archivedTranscript?.loading = false }
        for index in threads.indices { threads[index].remoteBusy = false }
    }

    /// The wait for a snapshot ended without one.
    private func snapshotWaitEnded() {
        guard connection == .online, !threadRound.snapshotThisConnection else { return }
        // No readable gateway_info: the old rule.
        let start = threadRound.start ?? ThreadSyncGate.start(supports: nil, mode: threadMode)
        threadRound.start = start
        switch start {
        case .awaitPromised:
            // Never a fall back on a timer: the list is still to come. The
            // threads shown catch up meanwhile (no sessions are made).
            if !threadRound.localOnlineDone {
                threadRound.localOnlineDone = true
                if threadMode == .local { threadsCameOnline() } else { rejoinThreads() }
            }
        case .awaitThenFallBack:
            fallBackToLocal()
        case .local:
            if !threadRound.localOnlineDone {
                threadRound.localOnlineDone = true
                threadsCameOnline()
            }
        }
    }

    /// The gateway does not keep threads (any more). The device keeps its
    /// own list from here on. Nothing is dropped silently: changes that
    /// still mean something wait for sync to return, and the user is told.
    func fallBackToLocal() {
        guard threadMode == .synced else { return }
        ThreadSyncGate.noSnapshot(&threadFlags)
        saveThreadFlags()
        threadMode = .local
        let paused = threadUpdates.pauseForFallback().filter {
            if case .adopt = $0.kind { return false }
            return true
        }
        // Threads made while synced, or here from now on, are offered when
        // sync returns.
        threadRound.adoption.reset()
        threadRound.attempted = []
        archivedOpen = false
        archivedTranscript = nil
        threadSettings = nil
        for index in threads.indices {
            threads[index].remoteBusy = false
            threads[index].localOnly = false
            threads[index].localRetry = false
            threads[index].note = nil
        }
        saveThreads()
        let waiting = threadUpdates.queue.count
        if waiting > 0 || !paused.isEmpty {
            var text = "The gateway is not syncing threads now; this device keeps its own list."
            if waiting > 0 {
                text += waiting == 1 ? " One change waits until it syncs again." : " \(waiting) changes wait until it syncs again."
            }
            if !paused.isEmpty { text += " New and unarchived threads stay here and are offered to it then." }
            pushNotice(text)
        }
        releaseHeldSends()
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
        }
        // A message of this device refused because its thread is archived.
        if SendRefusal.isArchived(error), let sent = sentLog.take(refusedBy: error) {
            sendRefused(sent, error: error)
            return true
        }
        // The list could not be read for the snapshot (before addendum A3).
        if (error.requestID ?? "").isEmpty, (error.sessionKey ?? "").isEmpty, error.code == "unavailable",
           !threadRound.snapshotThisConnection, threadRound.start == .awaitPromised {
            scheduleThreadSyncRetry(suggestedMs: nil)
            return true
        }
        return false
    }

    func handleThreadOp(_ op: ThreadOpIn) {
        if op.op == "unavailable" {
            // Addendum A3: the gateway keeps threads but could not send the
            // list; it is asked again.
            threadRound.start = .awaitPromised
            scheduleThreadSyncRetry(suggestedMs: op.retryAfterMs)
            return
        }
        // What the op is about, before the board forgets it.
        let removed = op.op == "thread.remove" ? op.id.flatMap { threadBoard.thread($0) } : nil
        let mainBefore = threadBoard.thread(Threads.mainID)?.sessionKey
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
            if let removed, !removed.sessionKey.isEmpty { threadRound.released.insert(removed.sessionKey) }
            if let put = op.thread, !put.sessionKey.isEmpty { threadRound.released.remove(put.sessionKey) }
            rebuildThreads(removed: removed, reason: op.reason)
            if let put = op.thread, put.main, let before = mainBefore, before != put.sessionKey,
               op.by != Self.clientName {
                pushNotice("Main switched to another conversation" + (op.by.map { " on \($0)" } ?? "") + ".")
            }
            scheduleArchivedRefresh()
        }
    }

    private func threadSnapshotArrived() {
        let firstOnConnection = !threadRound.snapshotThisConnection
        threadRound.snapshotThisConnection = true
        threadRound.retryAttempt = 0
        snapshotWait?.cancel()
        snapshotWait = nil
        threadSyncRetry?.cancel()
        threadMode = .synced
        if !threadFlags.gatewayThreads {
            ThreadSyncGate.snapshotArrived(&threadFlags)
            saveThreadFlags()
        }
        // What was asked earlier is sent again only where the snapshot does
        // not show it done.
        if firstOnConnection { threadUpdates.reconcile(with: threadBoard) }
        if !threadFlags.adopted, !threadRound.adoption.started { startAdoption() }
        rebuildThreads()
        if firstOnConnection {
            // Every thread is reopened on this connection and brought up to
            // date, as after any reconnect (AppModel+Reconnect). This also
            // runs for a snapshot that comes after a fall back.
            if !threadRound.localOnlineDone {
                threadRound.localOnlineDone = true
                rejoinThreads()
            }
            requestThreadSettings()
            if archivedOpen { refreshArchived() }
            releaseHeldSends()
        }
        sendNextThreadEdit()
    }

    /// A turn started or ended in a thread, here or on another device, or
    /// a message was written to it outside a turn (addendum A6).
    private func threadBusyChanged(_ op: ThreadOpIn) {
        guard let id = op.id, let index = threads.firstIndex(where: { $0.id == id }) else { return }
        if let busy = op.busy { threads[index].remoteBusy = busy }
        guard op.busy != true else { return }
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

    func scheduleThreadSyncRetry(suggestedMs: Int?) {
        let delay = ThreadSyncGate.retryDelay(attempt: threadRound.retryAttempt, suggestedMs: suggestedMs)
        threadRound.retryAttempt += 1
        threadSyncRetry?.cancel()
        threadSyncRetry = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self, !self.threadRound.snapshotThisConnection else { return }
            self.threadRound.lastSyncRequest = .distantPast
            self.requestThreadSync()
        }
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
        var text = edit.refusalText(code: error.code, message: error.message)
        switch edit.kind {
        case .adopt:
            threadRound.adoption.requestFailed(requestID)
            text = "This device\u{2019}s threads could not be synced (\(error.message)). They stay on this device and are offered again at the next connection."
        case .create(let id, _):
            // Kept here, LOCAL, with what was waiting to be sent.
            if let index = threads.firstIndex(where: { $0.id == id }) {
                keepLocal(index, note: text, retry: error.code == "thread_limit" || error.code == "unavailable")
                returnOutboxToDraft(index)
            }
        case .unarchive(let thread):
            // Still archived: what was written in it here is kept (moved to
            // Main's message box when the thread leaves the list).
            if !thread.sessionKey.isEmpty { threadRound.released.insert(thread.sessionKey) }
        default:
            break
        }
        // The list goes back to the gateway's; the refusal is said after
        // anything the list change said.
        rebuildThreads()
        pushNotice(text)
        sendNextThreadEdit()
    }

    // MARK: Adoption

    /// Offers the threads this device kept on its own to the gateway, the
    /// first time the gateway keeps threads for this identity (and again
    /// after a fall back).
    private func startAdoption() {
        threadRound.adoption.begin()
        let plan = ThreadAdopt.plan(local: threads.map(threadSummary), board: threadBoard.threads)
        for batch in plan.adopt { offer(batch) }
        for thread in plan.create { queueCreate(thread.id, title: thread.title) }
        finishAdoptionIfDone()
    }

    /// Queues one `adopt` of these entries.
    func offer(_ entries: [ThreadSpecOut]) {
        guard !entries.isEmpty else { return }
        let requestID = newThreadRequestID()
        threadRound.adoption.offered(requestID: requestID, entries: entries)
        for entry in entries {
            threadRound.attempted.insert(entry.id)
            if threads.first(where: { $0.id == entry.id })?.stopOnDisconnect == true { threadRound.policies.insert(entry.id) }
        }
        threadUpdates.enqueue(ThreadEdit(requestID: requestID, kind: .adopt(entries)))
    }

    func queueCreate(_ id: String, title: String) {
        threadRound.attempted.insert(id)
        guard threadBoard.thread(id) == nil, !threadUpdates.creating.contains(id) else { return }
        threadUpdates.enqueue(ThreadEdit(requestID: newThreadRequestID(), kind: .create(id: id, title: title)))
    }

    private func adoptAnswered(_ ack: ThreadAckIn) {
        var retry = false
        for adopted in ack.adopted {
            let target = adopted.mappedTo ?? adopted.id
            let mapped = ack.threads.first(where: { $0.id == target }) ?? threadBoard.thread(target)
            if let offer = threadRound.adoption.offers[adopted.localID],
               AdoptionRound.releasesOffer(offeredKey: offer.sessionKey, mapped: mapped) {
                // Taken into a thread on another session (this device's Main
                // into the shared Main's home): the gateway holds it.
                threadRound.released.insert(offer.sessionKey)
            }
            if threadRound.policies.contains(adopted.localID), let mapped, !mapped.main, !mapped.stopOnDisconnect {
                threadUpdates.enqueue(ThreadEdit(
                    requestID: newThreadRequestID(),
                    kind: .policy(id: mapped.id, on: true, graceSeconds: Threads.disconnectGraceSeconds)))
            }
        }
        for refused in ack.refused {
            if let registered = refused.registeredAs, let thread = threadBoard.thread(registered),
               let offer = threadRound.adoption.offers[refused.localID] {
                // Already a thread of the list: nothing of it is lost.
                if AdoptionRound.releasesOffer(offeredKey: offer.sessionKey, mapped: thread) {
                    threadRound.released.insert(offer.sessionKey)
                }
                continue
            }
            if adoptRefused(refused) { retry = true }
        }
        threadRound.adoption.answered(ack.requestID, retryNeeded: retry)
        finishAdoptionIfDone()
    }

    /// Applies a refusal to the conversation that was offered (never to the
    /// gateway's own Main). Returns whether it is to be offered again.
    private func adoptRefused(_ refused: ThreadAckIn.Refused) -> Bool {
        let refs = threads.map(localRef)
        guard let id = threadRound.adoption.conversation(for: refused.localID, in: refs),
              let index = threads.firstIndex(where: { $0.id == id }) else { return false }
        let mainEntry = refused.localID == Threads.mainID || threads[index].origin == Threads.mainID
        switch ThreadAdopt.refusal(code: refused.code, message: refused.message, mainEntry: mainEntry) {
        case .archived:
            // In the archive: the local copy goes when the list is lined up
            // (what was being written in it moves to Main's message box).
            let thread = threads[index]
            if let key = thread.sessionKey, !key.isEmpty { threadRound.released.insert(key) }
            pushNotice("\u{201C}\(thread.title)\u{201D} is archived on the gateway. Find it under Archived threads.")
            return false
        case .keepLocal(let note, let retry):
            keepLocal(index, note: note, retry: retry)
            return retry
        }
    }

    private func finishAdoptionIfDone() {
        if threadRound.adoption.complete, !threadFlags.adopted {
            threadFlags.adopted = true
            saveThreadFlags()
        }
    }

    /// Marks a thread as kept on this device only, saying why once.
    func keepLocal(_ index: Int, note: String, retry: Bool) {
        let said = threads[index].note == note
        threads[index].localOnly = true
        threads[index].localRetry = retry
        threads[index].note = note
        if !said { withThread(threads[index].id) { append(ChatItem(role: .notice, text: note)) } }
    }

    func localRef(_ thread: Conversation) -> LocalThreadRef {
        LocalThreadRef(
            id: thread.id, sessionKey: thread.sessionKey, origin: thread.origin, localOnly: thread.localOnly,
            retry: thread.localRetry)
    }
}
