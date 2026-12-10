import AegisCore
import Foundation
import SwiftUI

/// Something a notice offers to do.
public enum NoticeAction: Equatable, Sendable {
    /// Put an archived thread back in the list.
    case unarchive(GatewayThread)
    /// Undo the archive just made: back in the list, in its place, with
    /// what was being written in it.
    case undoArchive(GatewayThread, order: [String], draft: String)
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
                    if kept.note != note {
                        kept.note = note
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
        if plan.mainMissing, connected { requestThreadSync() }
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
            moveToMainDraft(item.text, attachments: item.attachments)
            // This device's old Main: its text simply continues in Main.
            guard !item.main else { continue }
            let how = item.removed ? reasonWords(reason) : "is no longer in the list"
            let offerUnarchive = item.removed && reason != "deleted" && reason != "expired"
            pushNotice(
                "\u{201C}\(item.title)\u{201D} \(how). What you were writing in it is now in Main\u{2019}s message box.",
                actionTitle: offerUnarchive ? "Unarchive" : nil,
                action: offerUnarchive ? removed.map { NoticeAction.unarchive($0) } : nil)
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
            unsentDraft = threads[index].draft
            composerRestore = ComposerRestore(text: unsentDraft)
            canvasPresented = threads[index].canvasOpen && threads[index].surface.canvas != nil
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
        thread.historyRequested = false
        thread.mergeNextHistory = false
        thread.adoptBusyFromInfo = false
    }

    // MARK: What the user wrote

    /// Puts text (and images) where the user writes: Main's message box,
    /// on screen when Main is.
    func moveToMainDraft(_ text: String, attachments: [PendingAttachment]) {
        guard let index = threads.firstIndex(where: { $0.id == Threads.mainID }) else { return }
        if activeThreadID == Threads.mainID {
            restoreToComposer(text, attachments: attachments)
        } else {
            threads[index].draft = Self.joined(threads[index].draft, text)
            pendingAttachments += attachments
        }
    }

    /// Puts text back in the message box on screen, after what is there.
    func restoreToComposer(_ text: String, attachments: [PendingAttachment]) {
        unsentDraft = Self.joined(unsentDraft, text)
        composerRestore = ComposerRestore(text: unsentDraft)
        pendingAttachments += attachments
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
        if threads[index].id == activeThreadID {
            restoreToComposer(text, attachments: waiting.flatMap(\.attachments))
        } else {
            threads[index].draft = Self.joined(threads[index].draft, text)
            pendingAttachments += waiting.flatMap(\.attachments)
        }
    }

    /// The gateway refused a message of this device (its thread is
    /// archived, or it no longer has it): the text and images go back in
    /// the message box on screen, and the user is told, with Unarchive.
    func sendRefused(_ sent: SentRecord, error: ErrorResponse) {
        let attachments = sentAttachments.removeValue(forKey: sent.requestID) ?? []
        restoreToComposer(sent.text, attachments: attachments)
        var thread: GatewayThread?
        if SendRefusal.isArchived(error), !sent.sessionKey.isEmpty {
            threadRound.released.insert(sent.sessionKey)
            thread = GatewayThread(id: error.threadID ?? sent.threadID, title: sent.title, sessionKey: sent.sessionKey)
        }
        pushNotice(
            SendRefusal.notice(error, title: sent.title),
            actionTitle: thread != nil && threadMode == .synced ? "Unarchive" : nil,
            action: thread.map { NoticeAction.unarchive($0) })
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
        notices.push(text, actionTitle: action == nil ? nil : actionTitle, action: actionTitle == nil ? nil : action)
        showNextNotice()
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
            withAnimation(.easeInOut(duration: 0.2)) { _ = self.notices.pop(current.id) }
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
        case .unarchive(let thread):
            unarchiveThread(thread)
        case .undoArchive(let thread, let order, let draft):
            undoArchive(thread, order: order, draft: draft)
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
