import AegisCore
import Foundation
import SwiftUI

/// Something a notice offers to do.
public enum NoticeAction: Equatable, Sendable {
    /// Put an archived thread back in the list; `carry` is text put back in
    /// the message box on screen that belongs in that thread.
    case unarchive(GatewayThread, carry: String)
    /// Undo the archive just made: back in the list, in its place, with
    /// what was being written in it (kept in `archiveSalvage`).
    case undoArchive(GatewayThread, order: [String])
}

/// Text put back in the message box (a refused send, a thread that left
/// the list); the composer takes it when the id changes.
public struct ComposerRestore: Equatable {
    public let id = UUID()
    public var text: String
}

/// Where the thread-sync questions (archive anyway, rename, the archive)
/// can be shown.
public enum ThreadChromeHost: Equatable, Sendable {
    case window
    case menuBar
}

/// Lining the conversations up with the gateway's list, and keeping what
/// the user wrote when a thread leaves it.
extension AppModel {
    // MARK: The list on screen

    /// Lines the conversations up with the gateway's list and the changes
    /// still waiting (`ThreadListPlan`). Each conversation keeps its
    /// transcript, draft and canvas; one the gateway knows under another id
    /// or session follows it; one with a session is kept (LOCAL, offered
    /// again) unless the gateway released it or the user archived it, and
    /// then what was written in it moves to Main's message box.
    func rebuildThreads(removed: GatewayThread? = nil, reason: String? = nil) {
        guard threadMode == .synced else { return }
        let view = threadUpdates.view(of: threadBoard)
        let refs = threads.map(localRef)
        let connected = threadBoard.synced && threadRound.snapshotThisConnection
        let plan = ThreadListPlan.make(
            view: view, local: refs, adoptSettled: adoptSettled, released: threadRound.released,
            archiving: threadUpdates.archiving, creating: threadUpdates.creating,
            attempted: connected ? threadRound.attempted : Set(threads.map(\.id)))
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
            if let localID = plan.claims[entry.id], var kept = held[localID] {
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
            thread.localRetry = false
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
        var salvaged: [(title: String, text: String, attachments: [PendingAttachment], removed: Bool, main: Bool)] = []
        for ref in refs {
            guard let fate = plan.fates[ref.id], var kept = held[ref.id] else { continue }
            switch fate {
            case .synced:
                continue
            case .dropped:
                // The user's own archive carries its draft in the Undo; one
                // released by the gateway keeps what was written here.
                guard !threadUpdates.archiving.contains(ref.id) else { continue }
                let text = salvage(kept, active: ref.id == activeBefore)
                if !text.text.isEmpty || !text.attachments.isEmpty {
                    let main = kept.id == Threads.mainID || kept.origin == Threads.mainID
                    salvaged.append((kept.title, text.text, text.attachments, removed?.id == kept.id, main))
                }
                continue
            case .keptLocal:
                if !kept.localOnly {
                    kept.localOnly = true
                    kept.localRetry = true
                    let note = "Not in the synced list: kept on this device and offered to the gateway again."
                    kept.note = note
                    // Said once, not after every fall back and resync.
                    if kept.notedLocal != note {
                        kept.notedLocal = note
                        kept.items.append(ChatItem(role: .notice, text: note))
                    }
                }
            case .kept:
                break
            }
            if taken.contains(kept.id) {
                let newID = ThreadAdopt.localID(for: kept.id, taken: taken)
                if kept.origin == nil { kept.origin = kept.id }
                if kept.id == Threads.mainID { kept.title = ThreadAdopt.localMainTitle }
                renamed[kept.id] = renamed[kept.id] ?? newID
                kept.id = newID
            }
            taken.insert(kept.id)
            next.append(kept)
        }
        // Main is always there and first (a list without it is asked for
        // again).
        if let index = next.firstIndex(where: { $0.id == Threads.mainID }), index > 0 {
            next.insert(next.remove(at: index), at: 0)
        } else if !next.contains(where: { $0.id == Threads.mainID }) {
            next.insert(Conversation(id: Threads.mainID, title: Threads.mainTitle), at: 0)
        }
        if plan.mainMissing, connected {
            scheduleMainResync()
        } else if !plan.mainMissing {
            threadRound.mainMissingAttempt = 0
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
        // Changes made while a thread waited for its adopt answer go to the
        // thread it became.
        let resolved = deferredEdits.resolveAll(claims: plan.claims)
        threads = next
        settleActiveThread(was: activeBefore, key: activeKeyBefore, renamed: renamed, quiet: !salvaged.isEmpty)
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
        for item in salvaged {
            let overflow = moveToMainDraft(item.text, attachments: item.attachments)
            // This device's old Main: its text simply continues in Main.
            guard !item.main else { continue }
            let how = item.removed ? reasonWords(reason) : "is no longer in the list"
            let offerUnarchive = item.removed && reason != "deleted" && reason != "expired"
            pushNotice(
                "\u{201C}\(item.title)\u{201D} \(how). What you were writing in it is now in Main\u{2019}s message box."
                    + Self.overflowWords(overflow),
                actionTitle: offerUnarchive ? "Unarchive" : nil,
                action: offerUnarchive ? removed.map { NoticeAction.unarchive($0, carry: "") } : nil)
        }
        if let movedMain {
            threadRound.mainMoveNoticed = true
            pushNotice(
                "Main is now shared by all your devices. This device\u{2019}s earlier Main conversation is the thread \u{201C}\(movedMain.title)\u{201D}.")
        }
        if connected {
            for id in plan.create {
                if let thread = threads.first(where: { $0.id == id || $0.origin == id }) { queueCreate(thread.id, title: thread.title) }
            }
            let entries: [ThreadSpecOut] = plan.offer.compactMap { id in
                guard let thread = threads.first(where: { $0.id == id || $0.origin == id }), let key = thread.sessionKey else { return nil }
                if thread.origin == Threads.mainID || thread.id == Threads.mainID {
                    return ThreadSpecOut(id: thread.id, title: ThreadAdopt.localMainTitle, sessionKey: key)
                }
                return ThreadSpecOut(id: thread.id, title: thread.title, titleAuto: Threads.isPlaceholder(thread.title) ? true : nil, sessionKey: key)
            }
            if !entries.isEmpty { offer(Array(entries.prefix(ThreadAdopt.batchSize))) }
            if (!entries.isEmpty || !plan.create.isEmpty), !demoMode { sendNextThreadEdit() }
        }
        scenesChanged()
        saveThreads()
        refreshStaleEpochs(view)
        for kind in resolved { submitThreadEdit(kind) }
    }

    /// The gateway's list had no Main: asked again with backoff, not on
    /// every change.
    private func scheduleMainResync() {
        guard threadRound.mainResync == nil else { return }
        let delay = ThreadSyncGate.retryDelay(attempt: threadRound.mainMissingAttempt, suggestedMs: nil)
        threadRound.mainMissingAttempt += 1
        threadRound.mainResync = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.threadRound.mainResync = nil
            self.threadRound.lastSyncRequest = .distantPast
            self.requestThreadSync()
        }
    }

    private func reasonWords(_ reason: String?) -> String {
        switch reason {
        case "deleted": return "was deleted on the gateway"
        case "expired": return "reached the end of its retention and was summarised"
        default: return "was archived on another device"
        }
    }

    /// What was being written in a thread that leaves the list: its draft
    /// (the message box, when it is on screen) and anything waiting to be
    /// sent.
    private func salvage(_ thread: Conversation, active: Bool) -> (text: String, attachments: [PendingAttachment]) {
        var parts: [String] = []
        let draft = (active ? unsentDraft : thread.draft).trimmingCharacters(in: .whitespacesAndNewlines)
        parts += thread.outbox.map(\.text).filter { !$0.isEmpty }
        if !draft.isEmpty { parts.append(draft) }
        if active { unsentDraft = "" }
        return (parts.joined(separator: "\n\n"), thread.outbox.flatMap(\.attachments))
    }

    /// After the list changed: the thread on screen is the same one if it
    /// is still there (under a new id if it got one), else Main.
    private func settleActiveThread(was previous: String, key previousKey: String?, renamed: [String: String], quiet: Bool) {
        var active = previous
        if !threads.contains(where: { $0.id == active }) {
            if let moved = renamed[active], threads.contains(where: { $0.id == moved }) {
                active = moved
            } else {
                active = Threads.mainID
                if !quiet { pushNotice("The thread on screen was archived on another device.") }
            }
        }
        let sameConversation = active == previous || renamed[previous] == active
        activeThreadID = active
        scopeThreadID = active
        guard let index = threads.firstIndex(where: { $0.id == active }) else { return }
        sessionBox.value = threads[index].sessionKey
        if !sameConversation {
            openSubAgent = nil
            threads[index].unread = false
            threads[index].asked = false
            unsentDraft = threads[index].draft
            composerRestore = ComposerRestore(text: unsentDraft)
            canvasPresented = threads[index].canvasOpen && threads[index].surface.canvas != nil
            if !threads[index].draftAttachments.isEmpty {
                let waiting = threads[index].draftAttachments
                threads[index].draftAttachments = []
                addToTray(waiting, about: threads[index].title)
            }
        }
        if let key = threads[index].sessionKey, key != previousKey || !sameConversation {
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
        thread.canvasDrawPending = false
        thread.historyRequested = false
        thread.mergeNextHistory = false
        thread.adoptBusyFromInfo = false
        thread.history.reset()
    }

    // MARK: What the user wrote

    /// Puts text (and images) in Main's message box: on screen when Main
    /// is, else kept with Main and shown when it is opened. Returns how
    /// many images did not fit.
    @discardableResult
    func moveToMainDraft(_ text: String, attachments: [PendingAttachment]) -> Int {
        guard let index = threads.firstIndex(where: { $0.id == Threads.mainID }) else { return attachments.count }
        if activeThreadID == Threads.mainID { return restoreToComposer(text, attachments: attachments) }
        threads[index].draft = Self.joined(threads[index].draft, text)
        return stash(attachments, in: index)
    }

    /// Puts text back in the message box on screen, after what is there,
    /// and images in its tray. Returns how many images did not fit.
    @discardableResult
    func restoreToComposer(_ text: String, attachments: [PendingAttachment]) -> Int {
        unsentDraft = Self.joined(unsentDraft, text)
        composerRestore = ComposerRestore(text: unsentDraft)
        return addToTray(attachments, about: nil)
    }

    /// Adds images to the message box's tray, up to its limit. Returns how
    /// many did not fit, and says so when `about` names their thread.
    @discardableResult
    func addToTray(_ attachments: [PendingAttachment], about title: String?) -> Int {
        let fit = AttachmentRoom.fit(existing: pendingAttachments.count, adding: attachments.count, max: Self.maxAttachments)
        pendingAttachments += attachments.prefix(fit.taken)
        if fit.overflow > 0, let title {
            pushNotice("\u{201C}\(title)\u{201D} had \(attachments.count) images waiting;" + Self.overflowWords(fit.overflow))
        }
        return fit.overflow
    }

    /// Keeps images with a thread that is not on screen, up to the limit.
    /// Returns how many did not fit.
    func stash(_ attachments: [PendingAttachment], in index: Int) -> Int {
        let fit = AttachmentRoom.fit(
            existing: threads[index].draftAttachments.count, adding: attachments.count, max: Self.maxAttachments)
        threads[index].draftAttachments += attachments.prefix(fit.taken)
        return fit.overflow
    }

    static func overflowWords(_ overflow: Int) -> String {
        guard overflow > 0 else { return "" }
        return overflow == 1
            ? " One image did not fit in the message box (at most \(maxAttachments)) and was left out."
            : " \(overflow) images did not fit in the message box (at most \(maxAttachments)) and were left out."
    }

    static func joined(_ first: String, _ second: String) -> String {
        let a = first.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = second.trimmingCharacters(in: .whitespacesAndNewlines)
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        return a + "\n\n" + b
    }

    /// A thread kept here after a refused `create`: what waited to be sent
    /// goes back to its message box instead.
    func returnOutboxToDraft(_ index: Int) {
        let waiting = threads[index].outbox
        guard !waiting.isEmpty else { return }
        threads[index].outbox = []
        let text = waiting.map(\.text).joined(separator: "\n\n")
        let images = waiting.flatMap(\.attachments)
        let overflow: Int
        if threads[index].id == activeThreadID {
            overflow = restoreToComposer(text, attachments: images)
        } else {
            threads[index].draft = Self.joined(threads[index].draft, text)
            overflow = stash(images, in: index)
        }
        if overflow > 0 { pushNotice("\u{201C}\(threads[index].title)\u{201D}:" + Self.overflowWords(overflow)) }
    }

    /// The gateway refused a message of this device (its thread is
    /// archived, or it no longer has it): the text and images go back in
    /// the message box on screen, and the user is told, with Unarchive.
    func sendRefused(_ sent: SentRecord, error: ErrorResponse) {
        let attachments = sentAttachments.removeValue(forKey: sent.requestID) ?? []
        let overflow = restoreToComposer(sent.text, attachments: attachments)
        var thread: GatewayThread?
        if SendRefusal.isArchived(error), !sent.sessionKey.isEmpty {
            threadRound.released.insert(sent.sessionKey)
            thread = GatewayThread(id: error.threadID ?? sent.threadID, title: sent.title, sessionKey: sent.sessionKey)
        }
        pushNotice(
            SendRefusal.notice(error, title: sent.title) + Self.overflowWords(overflow),
            actionTitle: thread != nil && threadMode == .synced ? "Unarchive" : nil,
            action: thread.map { NoticeAction.unarchive($0, carry: sent.text) })
        rebuildThreads()
    }

    /// Sends what waited for this connection's list (or for a session).
    func releaseHeldSends() {
        for index in threads.indices where !threads[index].outbox.isEmpty && threads[index].sessionKey != nil {
            let id = threads[index].id
            let waiting = threads[index].outbox
            threads[index].outbox = []
            for message in waiting { transmit(message, thread: id) }
        }
    }

    // MARK: Notices

    /// Shows a short notice at the bottom of the window, after any already
    /// waiting.
    func pushNotice(_ text: String, actionTitle: String? = nil, action: NoticeAction? = nil) {
        let evicted = notices.push(text, actionTitle: action == nil ? nil : actionTitle, action: actionTitle == nil ? nil : action)
        for notice in evicted { noticeLapsed(notice) }
        showNextNotice()
    }

    /// A notice went without its action being chosen: an archive's Undo
    /// that lapses sends what was being written to Main's message box.
    private func noticeLapsed(_ notice: NoticeQueue<NoticeAction>.Notice) {
        if case .undoArchive(let thread, _) = notice.action { archiveUndoLapsed(thread) }
    }

    /// The notice on screen, if any.
    public var currentNotice: NoticeQueue<NoticeAction>.Notice? { notices.current }

    private func showNextNotice() {
        guard let current = notices.current, shownNotice != current.id else { return }
        shownNotice = current.id
        savedViewNoticeTimer?.cancel()
        let lifetime = current.action == nil ? Self.savedViewNoticeLifetime : Self.savedViewNoticeLifetime * 2.5
        savedViewNoticeTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(lifetime * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            var lapsed: NoticeQueue<NoticeAction>.Notice?
            withAnimation(.easeInOut(duration: 0.2)) { lapsed = self.notices.pop(current.id) }
            if let lapsed { self.noticeLapsed(lapsed) }
            self.showNextNotice()
        }
    }

    /// The notice's action was chosen.
    public func performNoticeAction(_ id: Int) {
        guard let notice = notices.pop(id) else { return }
        savedViewNoticeTimer?.cancel()
        shownNotice = nil
        showNextNotice()
        switch notice.action {
        case .unarchive(let thread, let carry):
            // Text put back on screen for this thread goes with it.
            var moved = ""
            if !carry.isEmpty, threadMode == .synced, canAddThread,
               let range = unsentDraft.range(of: carry, options: .backwards) {
                unsentDraft.removeSubrange(range)
                unsentDraft = unsentDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                composerRestore = ComposerRestore(text: unsentDraft)
                moved = carry
            }
            unarchiveThread(thread, draft: moved)
        case .undoArchive(let thread, let order):
            undoArchive(thread, order: order)
        case nil:
            break
        }
    }

    // MARK: Where questions are shown

    /// A window or the menu-bar conversation that shows the questions
    /// appeared or went away. A question left open where it can no longer
    /// be answered is cleared and said, never kept to pop up later.
    func chromeAppeared(_ host: ThreadChromeHost) {
        chromeHosts[host, default: 0] += 1
    }

    func chromeDisappeared(_ host: ThreadChromeHost) {
        let wasShowing = chromeHost == host
        chromeHosts[host] = max(0, (chromeHosts[host] ?? 0) - 1)
        guard wasShowing, chromeHost != host else { return }
        if let title = archiveConfirmationTitle {
            archiveConfirmation = nil
            pushNotice("\u{201C}\(title)\u{201D} was not archived: the question was closed before it was answered.")
        }
        renamingThread = nil
        threadMenu = nil
        if archivedOpen { closeArchivedThreads() }
    }

    /// Where the questions go now: the menu-bar conversation while it is
    /// open, else a window.
    public var chromeHost: ThreadChromeHost? {
        if (chromeHosts[.menuBar] ?? 0) > 0 { return .menuBar }
        if (chromeHosts[.window] ?? 0) > 0 { return .window }
        return nil
    }
}
