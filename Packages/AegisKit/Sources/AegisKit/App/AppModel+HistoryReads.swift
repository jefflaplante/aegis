import AegisCore
import Foundation

/// A long message being read whole, part by part.
struct FullRead {
    var threadID: String
    var itemID: String
    var messageID: String
    var role: ChatItem.Role
    var text: String
    /// The offset the part in flight was asked for.
    var requested: Int
    /// Parts asked so far.
    var parts: Int
}

/// Reading a long message whole (`thread_message_get`, AegisCore
/// `RangedRead`), and an archived thread's transcript read-only.
extension AppModel {
    // MARK: Long messages

    /// "Show full message": reads a message the page cut, part by part.
    public func loadFullMessage(_ itemID: String) {
        guard connection == .online, gateway != nil else { return }
        let threadID: String
        let item: ChatItem?
        if let open = archivedTranscript, let found = open.items.first(where: { $0.id == itemID }) {
            threadID = open.thread.id
            item = found
        } else {
            threadID = activeThreadID
            item = threads.first { $0.id == activeThreadID }?.items.first { $0.id == itemID }
        }
        guard let item, let messageID = item.messageID, item.fullLength != nil,
              !fullReads.values.contains(where: { $0.itemID == itemID }) else { return }
        let read = FullRead(threadID: threadID, itemID: itemID, messageID: messageID, role: item.role, text: "", requested: 0, parts: 0)
        askPart(of: read, from: 0)
    }

    private func askPart(of read: FullRead, from offset: Int) {
        var read = read
        read.requested = offset
        read.parts += 1
        let requestID = Self.fullReadPrefix + UUID().uuidString
        fullReads[requestID] = read
        let request = ThreadMessageGetOut(
            requestID: requestID, threadID: read.threadID, messageID: read.messageID, offset: offset == 0 ? nil : offset,
            maxBytes: RangedRead.partBytes)
        sendTracked(request, requestID: requestID)
    }

    func handleMessageGet(_ answer: ThreadMessageGetIn) {
        guard var read = fullReads.removeValue(forKey: answer.requestID), let part = answer.message else { return }
        // Only for what is still on screen.
        guard read.threadID == activeThreadID || archivedTranscript?.thread.id == read.threadID else { return }
        let step = RangedRead.step(
            after: part, requested: read.requested, readSoFar: read.text.utf8.count + part.content.utf8.count, parts: read.parts)
        if step != .invalid { read.text += part.content }
        if case .more(let next) = step, connection == .online, gateway != nil {
            askPart(of: read, from: next)
            return
        }
        var text = read.text
        switch step {
        case .done: break
        case .invalid:
            pushNotice("The whole message could not be read: the gateway sent another part than the one asked for.")
            guard !text.isEmpty else { return }
            text += "\n\n[Cut: the rest could not be read.]"
        case .cut:
            text += "\n\n[Cut at \(RangedRead.maxBytes >> 20) MB on this device.]"
        case .more:
            text += "\n\n[Cut: the connection dropped before the rest was read.]"
        }
        // A user message is shown as typed (no image markers).
        if read.role == .user { text = CatchUp.displayText(ofStoredUserMessage: text) }
        if archivedTranscript?.thread.id == read.threadID, let at = archivedTranscript?.items.firstIndex(where: { $0.id == read.itemID }) {
            archivedTranscript?.items[at].text = text
            archivedTranscript?.items[at].fullLength = nil
            return
        }
        guard let index = threads.firstIndex(where: { $0.id == read.threadID }),
              let at = threads[index].items.firstIndex(where: { $0.id == read.itemID }) else { return }
        threads[index].items[at].text = text
        threads[index].items[at].fullLength = nil
    }

    @discardableResult
    func fullReadFailed(_ requestID: String, message: String) -> Bool {
        guard fullReads.removeValue(forKey: requestID) != nil else { return false }
        pushNotice("The whole message could not be read: \(message)")
        return true
    }

    /// Another thread is shown: reads for the one left are dropped.
    func cancelFullReads(keeping threadID: String) {
        let archived = archivedTranscript?.thread.id
        for (requestID, read) in fullReads where read.threadID != threadID && read.threadID != archived {
            fullReads.removeValue(forKey: requestID)
            requestClock.answered(requestID)
        }
    }

    // MARK: Archived threads

    /// The archived thread being read: its first or an older page. Reading
    /// back stops at `TranscriptMerge.maxScrolledLines`, and says so.
    func archivedPageArrived(_ page: ThreadHistoryIn) {
        guard var open = archivedTranscript, let received = open.pager.receive(page) else { return }
        let rows = page.messages.compactMap(Self.chatItem(from:))
        switch received {
        case .replace:
            open.items = Array(rows.suffix(TranscriptMerge.maxScrolledLines))
            open.capped = false
        case .prepend:
            let shown = Set(open.items.compactMap(\.messageID))
            let older = rows.filter { !shown.contains($0.messageID ?? "") }
            let room = max(0, TranscriptMerge.maxScrolledLines - open.items.count)
            open.items = Array(older.suffix(room)) + open.items
            if older.count >= room, open.pager.hasOlder { open.capped = true }
        case .stale:
            open.loading = false
            archivedTranscript = open
            retryArchivedTranscript()
            return
        case .append(_, _): break
        }
        open.loading = false
        open.failure = nil
        archivedTranscript = open
    }

    /// Reads the archived thread's page before the oldest message shown.
    public func loadEarlierArchived() {
        guard var open = archivedTranscript, !open.capped, connection == .online, gateway != nil else { return }
        guard let request = open.pager.older(requestID: Self.historyPrefix + UUID().uuidString, threadID: open.thread.id)
        else { return }
        open.loading = true
        archivedTranscript = open
        sendTracked(request, requestID: request.requestID)
    }

    /// Reads the archived thread's newest page again (after a failure, or
    /// a reconnect while it was open).
    public func retryArchivedTranscript() {
        guard var open = archivedTranscript, !demoMode, connection == .online, gateway != nil else { return }
        open.pager.reset()
        guard let request = open.pager.newest(requestID: Self.historyPrefix + UUID().uuidString, threadID: open.thread.id)
        else { return }
        open.loading = true
        open.failure = nil
        archivedTranscript = open
        sendTracked(request, requestID: request.requestID)
    }
}
