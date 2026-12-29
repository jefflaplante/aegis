import AegisCore
import Foundation
import SwiftUI

/// An archived thread opened read-only from the recall view.
public struct ArchivedTranscript: Equatable {
    public var thread: GatewayThread
    public var items: [ChatItem]
    /// The gateway has been asked and has not answered yet.
    public var loading: Bool
    /// Its pages (`thread_history` reads archived threads too).
    var pager = HistoryPager()
    /// Why it could not be read (not "nothing stored").
    public var failure: String?
    /// Reading back reached `TranscriptMerge.maxScrolledLines`.
    public var capped = false

    /// Older messages can be read.
    public var canLoadEarlier: Bool { pager.loaded && pager.hasOlder && !capped }

    static func failureText(code: String?, message: String?) -> String {
        ArchivedThreadText.transcriptFailure(code: code, message: message)
    }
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

    /// The thread on screen is busy only because this device's own message
    /// waits in it: the gateway runs one turn at a time for a household
    /// member, and the running one is in another thread.
    public var activeWaitsHere: Bool {
        guard activeBusyElsewhere, liveNegotiated,
              threads.first(where: { $0.id == activeThreadID })?.mirrorBy == nil else { return false }
        return items.last { $0.role == .user }?.note == SteerNote.waiting
    }

    // MARK: The open list

    func newSyncedThread() {
        let id = "t-\(UUID().uuidString)"
        submitThreadEdit(.create(id: id, title: Threads.nextTitle(existing: threads.map(\.title))))
        selectThread(id)
    }

    /// Archives a thread. One with work running asks first: archiving stops
    /// that work, on whichever device it was started. One still waiting
    /// for the gateway's adopt answer is archived once it is answered.
    func archiveThread(_ id: String) {
        guard let thread = threads.first(where: { $0.id == id }) else { return }
        if editTarget(id) == .deferred {
            deferredEdits.add(.archive, to: id)
            pushNotice("\u{201C}\(thread.title)\u{201D} is still being added to the synced list; it is archived as soon as it is.")
            return
        }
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

    /// Where a change to thread `id` goes (AegisCore `ThreadEditTarget`).
    func editTarget(_ id: String) -> ThreadEditTarget {
        let thread = threads.first { $0.id == id }
        let listed = threadUpdates.view(of: threadBoard).contains { $0.id == id }
        return ThreadEditTarget.decide(synced: threadMode == .synced, inList: listed, localOnly: thread?.localOnly ?? true)
    }

    /// The gateway did not take a thread that had changes waiting for its
    /// answer: they are made here.
    func applyDeferredLocally(_ id: String) {
        for change in deferredEdits.refused(id) {
            guard let index = threads.firstIndex(where: { $0.id == id }) else { return }
            switch change {
            case .rename(let title):
                threads[index].title = title
                threads[index].titleAuto = false
            case .keep:
                break
            case .archive:
                pushNotice("\u{201C}\(threads[index].title)\u{201D} was not synced, so it was closed on this device only.")
                forgetThread(id)
                return
            }
        }
        saveThreads()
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
        // What was being written, and messages still waiting to go (held
        // for the list or for a session), are kept for Undo, else go to
        // Main's message box: never sent to an archived thread, never lost.
        if let index = threads.firstIndex(where: { $0.id == id }) {
            let held = threads[index].outbox.map { (text: $0.text, attachments: $0.attachments) }
            archiveSalvage.archived(
                id, draft: threads[index].draft, held: held + [(text: "", attachments: threads[index].draftAttachments)])
            if !held.isEmpty {
                threads[index].items.append(ChatItem(role: .fault, text: "Not sent: the thread was archived first. The text is kept: Undo brings it back here, otherwise it goes to Main\u{2019}s message box."))
            }
            for message in threads[index].outbox {
                sentLog.accepted(message.requestID)
                sentAttachments.removeValue(forKey: message.requestID)
            }
            threads[index].outbox = []
            threads[index].draft = ""
            threads[index].draftAttachments = []
        }
        submitThreadEdit(.archive(id: id))
        pushNotice("Archived \u{201C}\(entry.title)\u{201D}.", actionTitle: "Undo", action: .undoArchive(entry, order: order))
    }

    /// Undo was not chosen in time: what was being written in the thread
    /// goes to Main's message box.
    func archiveUndoLapsed(_ thread: GatewayThread) {
        guard case .main(let item) = archiveSalvage.settle(thread.id, undone: false) else { return }
        let overflow = moveToMainDraft(item.text, attachments: item.attachments)
        pushNotice("What you were writing in \u{201C}\(thread.title)\u{201D} is now in Main\u{2019}s message box." + Self.overflowWords(overflow))
    }

    /// The archive was refused: what was being written goes back to it.
    func returnArchiveSalvage(_ id: String) {
        guard let item = archiveSalvage.take(id), let index = threads.firstIndex(where: { $0.id == id }) else { return }
        threads[index].draft = Self.joined(threads[index].draft, item.text)
        _ = stash(item.attachments, in: index)
    }

    /// Undoes an archive: the thread comes back in its place, with what was
    /// being written in it, and is shown.
    func undoArchive(_ entry: GatewayThread, order: [String]) {
        guard threadMode == .synced else { return }
        guard canAddThread else {
            archiveUndoLapsed(entry)
            pushNotice("At most \(threadBoard.maxOpen) threads can be open. Archive one first.")
            return
        }
        archivedThreads.remove(entry.id)
        submitThreadEdit(.unarchive(entry))
        if !order.isEmpty { submitThreadEdit(.reorder(order)) }
        if case .thread(let item) = archiveSalvage.settle(entry.id, undone: true),
           let index = threads.firstIndex(where: { $0.id == entry.id }) {
            threads[index].draft = Self.joined(threads[index].draft, item.text)
            let overflow = stash(item.attachments, in: index)
            if overflow > 0 { pushNotice("\u{201C}\(entry.title)\u{201D}:" + Self.overflowWords(overflow)) }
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
        switch editTarget(id) {
        case .gateway:
            submitThreadEdit(.rename(id: id, title: title, auto: false))
            return
        case .deferred:
            // Shown at once, and sent to the thread it becomes.
            deferredEdits.add(.rename(title), to: id)
        case .local:
            break
        }
        threads[index].title = title
        threads[index].titleAuto = false
        saveThreads()
    }

    /// Moves a thread left (negative) or right by that many places. Main
    /// stays first.
    public func moveThread(_ id: String, by offset: Int) {
        guard id != Threads.mainID, let index = threads.firstIndex(where: { $0.id == id }) else { return }
        switch editTarget(id) {
        case .deferred:
            pushNotice("\u{201C}\(threads[index].title)\u{201D} can be moved once it is in the synced list (a moment after connecting).")
            return
        case .gateway:
            var order = threads.filter { !$0.localOnly && $0.id != Threads.mainID }.map(\.id)
            guard let at = order.firstIndex(of: id), order.indices.contains(at + offset) else { return }
            order.insert(order.remove(at: at), at: at + offset)
            submitThreadEdit(.reorder(order))
            return
        case .local:
            break
        }
        let target = index + offset
        guard target >= 1, target < threads.count, threads[target].localOnly == threads[index].localOnly else { return }
        threads.insert(threads.remove(at: index), at: target)
        saveThreads()
    }

    /// Keeps a thread out of archive retention, or lets it expire again.
    public func setKeep(_ id: String, _ on: Bool) {
        guard threadMode == .synced, id != Threads.mainID,
              let index = threads.firstIndex(where: { $0.id == id }), !threads[index].localOnly, threads[index].keep != on else { return }
        if editTarget(id) == .deferred {
            deferredEdits.add(.keep(on), to: id)
            threads[index].keep = on
            return
        }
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
    public func unarchiveThread(_ entry: GatewayThread) { unarchiveThread(entry, draft: "") }

    /// Unarchives and puts `draft` in its message box.
    func unarchiveThread(_ entry: GatewayThread, draft: String) {
        guard threadMode == .synced else { return }
        guard canAddThread else {
            pushNotice("At most \(threadBoard.maxOpen) threads can be open. Archive one first.")
            return
        }
        archivedThreads.remove(entry.id)
        archivedOpen = false
        archivedTranscript = nil
        submitThreadEdit(.unarchive(entry))
        if !draft.isEmpty, let index = threads.firstIndex(where: { $0.id == entry.id }) {
            threads[index].draft = Self.joined(threads[index].draft, draft)
        }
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
        guard connection == .online, gateway != nil,
              let request = archivedTranscript?.pager.newest(requestID: Self.historyPrefix + UUID().uuidString, threadID: entry.id)
        else {
            archivedTranscript?.loading = false
            archivedTranscript?.failure = ArchivedTranscript.failureText(code: "offline", message: nil)
            return
        }
        sendTracked(request, requestID: request.requestID)
    }

    public func closeArchivedTranscript() { archivedTranscript = nil }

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
