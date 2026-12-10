import AegisCore
import Foundation
import SwiftUI

/// An archived thread opened read-only from the recall view.
public struct ArchivedTranscript: Equatable {
    public var thread: GatewayThread
    public var items: [ChatItem]
    /// The gateway has been asked and has not answered yet.
    public var loading: Bool
}

/// What the user does with synced threads: make, rename, reorder, keep and
/// archive them, recall archived ones, and set how long the archive keeps
/// them. Every change goes through `submitThreadEdit` (AppModel+ThreadSync).
extension AppModel {
    /// True when the gateway keeps this identity's thread list.
    public var threadsSynced: Bool { threadMode == .synced }

    /// A turn runs in the thread on screen, started on another device.
    public var activeBusyElsewhere: Bool {
        guard let thread = threads.first(where: { $0.id == activeThreadID }) else { return false }
        return thread.remoteBusy && !thread.busy
    }

    // MARK: The open list

    func newSyncedThread() {
        let id = "t-\(UUID().uuidString)"
        submitThreadEdit(.create(id: id, title: Threads.nextTitle(existing: threads.map(\.title))))
        selectThread(id)
    }

    /// Archives a thread. One with work running asks first: archiving stops
    /// that work, on whichever device it was started.
    func archiveThread(_ id: String) {
        guard let thread = threads.first(where: { $0.id == id }) else { return }
        if thread.busy || thread.remoteBusy || thread.subagents.contains(where: \.isRunning) {
            guard chromeHost != nil || demoMode else {
                // Nowhere to ask: not archived, and said.
                pushNotice("\u{201C}\(thread.title)\u{201D} was not archived: work is running in it. Archive it from the Aegis window to confirm.")
                return
            }
            archiveConfirmation = id
            return
        }
        performArchive(id)
    }

    public func confirmArchive() {
        guard let id = archiveConfirmation else { return }
        archiveConfirmation = nil
        performArchive(id)
    }

    public func cancelArchive() { archiveConfirmation = nil }

    /// The title of the thread waiting for "archive anyway".
    public var archiveConfirmationTitle: String? {
        guard let id = archiveConfirmation else { return nil }
        return threads.first { $0.id == id }?.title
    }

    private func performArchive(_ id: String) {
        guard let entry = threadUpdates.view(of: threadBoard).first(where: { $0.id == id }) else { return }
        let order = threads.filter { !$0.localOnly && $0.id != Threads.mainID }.map(\.id)
        if activeThreadID == id, let index = threads.firstIndex(where: { $0.id == id }) {
            // Leaving it saves what was being written in it.
            selectThread(index > 0 ? threads[index - 1].id : Threads.mainID)
        }
        let draft = threads.first { $0.id == id }?.draft ?? ""
        submitThreadEdit(.archive(id: id))
        pushNotice(
            "Archived \u{201C}\(entry.title)\u{201D}.", actionTitle: "Undo",
            action: .undoArchive(entry, order: order, draft: draft))
    }

    /// Undoes an archive: the thread comes back in its place, with what was
    /// being written in it, and is shown.
    func undoArchive(_ entry: GatewayThread, order: [String], draft: String) {
        guard threadMode == .synced else { return }
        guard canAddThread else {
            pushNotice("At most \(threadBoard.maxOpen) threads can be open. Archive one first.")
            return
        }
        archivedThreads.remove(entry.id)
        submitThreadEdit(.unarchive(entry))
        if !order.isEmpty { submitThreadEdit(.reorder(order)) }
        if let index = threads.firstIndex(where: { $0.id == entry.id }) {
            threads[index].draft = Self.joined(threads[index].draft, draft)
        }
        selectThread(entry.id)
    }

    /// Whether a thread can be renamed (Main never).
    public func canRename(_ id: String) -> Bool {
        id != Threads.mainID && threads.contains { $0.id == id }
    }

    public func beginRename(_ id: String) {
        guard canRename(id) else { return }
        renamingThread = id
    }

    public func title(ofThread id: String) -> String {
        threads.first { $0.id == id }?.title ?? ""
    }

    /// A name given by the user: always applied, and an automatic name
    /// never replaces it.
    public func renameThread(_ id: String, to raw: String) {
        renamingThread = nil
        guard canRename(id), let title = Threads.cleanTitle(raw),
              let index = threads.firstIndex(where: { $0.id == id }), threads[index].title != title else { return }
        if threadMode == .synced, !threads[index].localOnly {
            submitThreadEdit(.rename(id: id, title: title, auto: false))
            return
        }
        threads[index].title = title
        threads[index].titleAuto = false
        saveThreads()
    }

    /// Moves a thread one place left (-1) or right (+1). Main stays first.
    public func moveThread(_ id: String, by offset: Int) {
        guard id != Threads.mainID, let index = threads.firstIndex(where: { $0.id == id }) else { return }
        if threadMode == .synced, !threads[index].localOnly {
            var order = threads.filter { !$0.localOnly && $0.id != Threads.mainID }.map(\.id)
            guard let at = order.firstIndex(of: id), order.indices.contains(at + offset) else { return }
            order.swapAt(at, at + offset)
            submitThreadEdit(.reorder(order))
            return
        }
        let target = index + offset
        guard target >= 1, target < threads.count, threads[target].localOnly == threads[index].localOnly else { return }
        threads.swapAt(index, target)
        saveThreads()
    }

    /// Keeps a thread out of archive retention, or lets it expire again.
    public func setKeep(_ id: String, _ on: Bool) {
        guard threadMode == .synced, id != Threads.mainID,
              let thread = threads.first(where: { $0.id == id }), !thread.localOnly, thread.keep != on else { return }
        submitThreadEdit(.keep(id: id, on: on))
    }

    // MARK: Recall

    public func openArchivedThreads() {
        guard threadMode == .synced else { return }
        archivedOpen = true
        archivedTranscript = nil
        refreshArchived()
    }

    public func closeArchivedThreads() {
        archivedOpen = false
        archivedTranscript = nil
        archivedRefresh?.cancel()
    }

    /// Searches archived threads by title and message text; an empty query
    /// lists them all again.
    public func searchArchived(_ query: String) {
        let request = archivedThreads.start(query: query, requestID: newThreadRequestID())
        sendArchived(request)
    }

    public func loadMoreArchived() {
        guard let request = archivedThreads.more(requestID: newThreadRequestID()) else { return }
        sendArchived(request)
    }

    func refreshArchived() {
        searchArchived(archivedThreads.query)
    }

    /// A change that moves the archive (an archive, an unarchive, a keep,
    /// another retention) reads the list again, once for a burst.
    func scheduleArchivedRefresh() {
        guard archivedOpen else { return }
        archivedRefresh?.cancel()
        archivedRefresh = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            self?.refreshArchived()
        }
    }

    private func sendArchived(_ request: ThreadArchivedOut) {
        if demoMode {
            let query = (request.query ?? "").lowercased()
            let entries = threadRound.demoArchive.filter { query.isEmpty || $0.title.lowercased().contains(query) }
            archivedThreads.receive(ThreadArchivedIn(requestID: request.requestID, query: request.query, threads: entries))
            return
        }
        guard connection == .online, let gateway else {
            archivedThreads.failed(requestID: request.requestID, message: "Not connected to the gateway.")
            return
        }
        Task { try? await gateway.send(request) }
    }

    /// Back to the open list, at its end, on every device; its history is
    /// read when it opens.
    public func unarchiveThread(_ entry: GatewayThread) {
        guard threadMode == .synced else { return }
        guard canAddThread else {
            pushNotice("At most \(threadBoard.maxOpen) threads can be open. Archive one first.")
            return
        }
        archivedThreads.remove(entry.id)
        archivedOpen = false
        archivedTranscript = nil
        submitThreadEdit(.unarchive(entry))
        selectThread(entry.id)
    }

    public func setArchivedKeep(_ entry: GatewayThread, _ on: Bool) {
        guard threadMode == .synced, entry.keep != on else { return }
        archivedThreads.setKeep(entry.id, on)
        if archivedTranscript?.thread.id == entry.id, let updated = archivedThreads.entries.first(where: { $0.id == entry.id }) {
            archivedTranscript?.thread = updated
        } else if archivedTranscript?.thread.id == entry.id {
            archivedTranscript?.thread.keep = on
            archivedTranscript?.thread.retentionState = on ? "kept" : nil
        }
        submitThreadEdit(.keep(id: entry.id, on: on))
    }

    /// Opens an archived thread read-only: its stored messages, no sending.
    public func openArchivedTranscript(_ entry: GatewayThread) {
        archivedTranscript = ArchivedTranscript(thread: entry, items: [], loading: true)
        if demoMode {
            archivedTranscript?.items = ThreadSyncDemo.archivedTranscript().map {
                ChatItem(role: $0.role == "user" ? .user : .assistant, text: $0.text)
            }
            archivedTranscript?.loading = false
            return
        }
        guard connection == .online, let gateway, !entry.sessionKey.isEmpty else {
            archivedTranscript?.loading = false
            return
        }
        let request = SessionSwitchOut(action: "history", sessionKey: entry.sessionKey, requestID: Self.archivedHistoryPrefix + entry.id)
        Task { try? await gateway.send(request) }
    }

    public func closeArchivedTranscript() { archivedTranscript = nil }

    func archivedHistoryArrived(thread id: String, history: [SessionSwitchIn.Message]) {
        guard archivedTranscript?.thread.id == id else { return }
        archivedTranscript?.items = Self.chatItems(from: history)
        archivedTranscript?.loading = false
    }

    // MARK: Retention

    func requestThreadSettings(retention: Int? = nil) {
        guard threadMode == .synced, !demoMode, connection == .online, let gateway else { return }
        let requestID = newThreadRequestID()
        threadRound.settingsRequest = requestID
        Task { try? await gateway.send(ThreadSettingsOut(requestID: requestID, retentionDays: retention)) }
    }

    /// Sets how long archived threads are kept, for every device.
    public func setThreadRetention(_ days: Int) {
        guard let current = threadSettings, current.retentionDays != days || !current.chosen,
              ThreadRetention.allowed(days, maxDays: current.maxDays) else { return }
        if demoMode {
            threadSettings?.retentionDays = days
            threadSettings?.chosen = true
            return
        }
        guard connection == .online else {
            threadSettingsNote = "Not connected to the gateway."
            return
        }
        threadSettingsNote = "Saving\u{2026}"
        requestThreadSettings(retention: days)
    }

    /// The settings: the answer to this device, or a change made on another
    /// device (no request id).
    func handleThreadSettings(_ settings: ThreadSettingsIn) {
        if let requestID = settings.requestID {
            guard requestID == threadRound.settingsRequest else { return }
            threadRound.settingsRequest = nil
            threadSettingsNote = nil
        }
        let moved = threadSettings.map { $0.retentionDays != settings.retentionDays } ?? false
        threadSettings = settings
        // Expiry is archived_at plus the current setting.
        if moved { scheduleArchivedRefresh() }
    }

    // MARK: Demo

    /// Demo only: the threads are synced, with an archive to recall.
    func loadDemoThreadSync() {
        let now = Date()
        threadMode = .synced
        threadBoard = ThreadBoard()
        threadBoard.apply(ThreadOpIn(op: "snapshot", rev: 1, maxOpen: ThreadBoard.defaultMaxOpen, threads: ThreadSyncDemo.open(now: now)))
        threadUpdates = ThreadUpdates()
        threadRound = ThreadSyncRound()
        threadRound.adoption.begin()
        threadRound.snapshotThisConnection = true
        threadRound.demoArchive = ThreadSyncDemo.archived(now: now)
        threadSettings = ThreadSyncDemo.settings
        rebuildThreads()
    }

    /// Demo only: what the gateway would do with a change.
    func demoAnswer(_ edit: ThreadEdit) {
        var rev = threadBoard.rev
        func emit(_ op: ThreadOpIn) {
            rev += 1
            var stamped = op
            stamped.rev = rev
            threadBoard.apply(stamped)
        }
        switch edit.kind {
        case .create(let id, let title):
            emit(ThreadOpIn(op: "thread.put", thread: GatewayThread(
                id: id, title: title, titleAuto: true, sessionKey: "demo-\(id)", position: threadBoard.threads.count)))
        case .rename(let id, let title, let auto):
            if var thread = threadBoard.thread(id), !auto || thread.titleAuto {
                thread.title = title
                thread.titleAuto = auto
                emit(ThreadOpIn(op: "thread.put", thread: thread))
            }
        case .archive(let id):
            if var thread = threadBoard.thread(id) {
                emit(ThreadOpIn(op: "thread.remove", id: id, reason: "archived"))
                thread.archivedAt = ThreadSyncDemo.stamp(Date())
                if !thread.keep {
                    thread.expiresAt = ThreadSyncDemo.stamp(Date().addingTimeInterval(90 * 86_400))
                    thread.retentionState = "scheduled"
                } else {
                    thread.retentionState = "kept"
                }
                threadRound.demoArchive.insert(thread, at: 0)
            }
        case .unarchive(var thread):
            threadRound.demoArchive.removeAll { $0.id == thread.id }
            thread.archivedAt = nil
            thread.expiresAt = nil
            thread.retentionState = nil
            thread.position = threadBoard.threads.count
            emit(ThreadOpIn(op: "thread.put", thread: thread))
        case .keep(let id, let on):
            if var thread = threadBoard.thread(id) {
                thread.keep = on
                emit(ThreadOpIn(op: "thread.put", thread: thread))
            } else if let index = threadRound.demoArchive.firstIndex(where: { $0.id == id }) {
                threadRound.demoArchive[index].keep = on
                threadRound.demoArchive[index].retentionState = on ? "kept" : "scheduled"
            }
        case .reorder(let order):
            emit(ThreadOpIn(op: "thread.order", order: ThreadBoard.reordered(threadBoard.threads, by: order).map(\.id)))
        case .policy(let id, let on, let grace):
            if var thread = threadBoard.thread(id) {
                thread.stopOnDisconnect = on
                thread.graceSeconds = on ? grace : nil
                emit(ThreadOpIn(op: "thread.put", thread: thread))
            }
        case .adopt:
            break
        }
        threadUpdates.answered(edit.requestID)
    }
}
