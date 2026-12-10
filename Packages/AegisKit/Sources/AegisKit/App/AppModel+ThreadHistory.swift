import AegisCore
import Foundation

/// A long message being read whole, part by part.
struct FullRead {
    var threadID: String
    var itemID: String
    var messageID: String
    var text: String
}

/// Paged history (`thread_history`, `thread_message_get`) for synced
/// threads. The newest page when a thread is opened with nothing (or
/// something of another epoch) shown, older pages on request, and what was
/// written since on reconnect and when another device wrote. Pages and the
/// lines sent or streamed here are merged by AegisCore's `TranscriptMerge`,
/// so no message is shown twice. Transcripts stay in memory only, per
/// identity, bounded.
///
/// A gateway without `threads.v1` keeps the old reads (`session_switch`).
extension AppModel {
    static let historyPrefix = "hist_"
    static let fullReadPrefix = "full_"

    /// Whether thread `index`'s transcript comes from paged history.
    func pagedHistory(_ index: Int) -> Bool {
        guard threads.indices.contains(index) else { return false }
        return threadMode == .synced && !demoMode && threadRound.snapshotThisConnection && !threads[index].localOnly
    }

    // MARK: Asking

    /// The thread was opened, or the list says it moved on: what was
    /// written since, or the newest page when nothing is loaded.
    func refreshHistory(_ threadID: String) {
        guard let index = threads.firstIndex(where: { $0.id == threadID }), pagedHistory(index) else { return }
        loadHistory(threadID, threads[index].history.loaded ? .newer : .newest)
    }

    func loadHistory(_ threadID: String, _ direction: HistoryPager.Direction) {
        guard connection == .online, let gateway, let index = threads.firstIndex(where: { $0.id == threadID }) else { return }
        let requestID = Self.historyPrefix + UUID().uuidString
        let request: ThreadHistoryOut?
        switch direction {
        case .newest: request = threads[index].history.newest(requestID: requestID, threadID: threadID)
        case .older: request = threads[index].history.older(requestID: requestID, threadID: threadID)
        case .newer: request = threads[index].history.newer(requestID: requestID, threadID: threadID)
        }
        guard let request else { return }
        Task { try? await gateway.send(request) }
    }

    /// The thread on screen has older messages the gateway can send.
    public var canLoadEarlier: Bool {
        guard let thread = threads.first(where: { $0.id == activeThreadID }) else { return false }
        return thread.history.loaded && thread.history.hasOlder
    }

    public var loadingEarlier: Bool {
        threads.first { $0.id == activeThreadID }?.history.isLoading(.older) ?? false
    }

    /// Scrolled to the top: the page before the oldest message shown.
    public func loadEarlierMessages() {
        loadHistory(activeThreadID, .older)
    }

    /// After the list changed: a thread whose transcript is of an older
    /// epoch (a reset, a compaction) reads its newest page again.
    func refreshStaleEpochs(_ view: [GatewayThread]) {
        for entry in view {
            guard let index = threads.firstIndex(where: { $0.id == entry.id }), pagedHistory(index),
                  threads[index].history.isStale(epoch: entry.epoch) else { continue }
            loadHistory(entry.id, .newest)
        }
    }

    // MARK: Answers

    /// A page arrived: for an open thread, or for the archived thread being
    /// read.
    func handleHistory(_ page: ThreadHistoryIn) {
        if archivedTranscript?.pager.owns(page.requestID) == true {
            archivedPageArrived(page)
            return
        }
        guard let index = threads.firstIndex(where: { $0.id == page.threadID && $0.history.owns(page.requestID) }),
              let received = threads[index].history.receive(page) else { return }
        let id = threads[index].id
        let lines = threads[index].items.map(Self.transcriptLine)
        let result: TranscriptMerge.Result
        var again = false
        switch received {
        case .replace(let messages): result = TranscriptMerge.replace(lines, with: messages)
        case .prepend(let messages): result = TranscriptMerge.prepend(lines, with: messages)
        case .append(let messages, let more):
            result = TranscriptMerge.append(lines, with: messages)
            again = more
        case .stale:
            loadHistory(id, .newest)
            return
        }
        let before = Set(threads[index].items.compactMap(\.messageID))
        threads[index].items = Self.items(from: result, page: page.messages, old: threads[index].items)
        if result.trimmed {
            threads[index].history.trimmed(oldestID: threads[index].items.first { $0.messageID != nil }?.messageID)
        }
        // Something new from elsewhere in a thread not on screen.
        if case .append = received, id != activeThreadID,
           threads[index].items.contains(where: { $0.messageID != nil && !before.contains($0.messageID ?? "") && $0.role == .assistant }) {
            threads[index].unread = true
        }
        if again { loadHistory(id, .newer) }
    }

    /// A history request failed (its error carries the request id).
    func historyFailed(_ requestID: String) -> Bool {
        if archivedTranscript?.pager.owns(requestID) == true {
            archivedTranscript?.pager.failed(requestID)
            archivedTranscript?.loading = false
            return true
        }
        guard let index = threads.firstIndex(where: { $0.history.owns(requestID) }) else { return false }
        threads[index].history.failed(requestID)
        return true
    }

    // MARK: Long messages

    /// "Show full message": reads a message the page cut, part by part.
    public func loadFullMessage(_ itemID: String) {
        guard connection == .online, let gateway else { return }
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
        let requestID = Self.fullReadPrefix + UUID().uuidString
        fullReads[requestID] = FullRead(threadID: threadID, itemID: itemID, messageID: messageID, text: "")
        let request = ThreadMessageGetOut(requestID: requestID, threadID: threadID, messageID: messageID)
        Task { try? await gateway.send(request) }
    }

    func handleMessageGet(_ answer: ThreadMessageGetIn) {
        guard var read = fullReads.removeValue(forKey: answer.requestID), let part = answer.message else { return }
        read.text += part.content
        if let next = RangedRead.nextOffset(after: part, readSoFar: read.text.utf8.count), let gateway, connection == .online {
            let requestID = Self.fullReadPrefix + UUID().uuidString
            fullReads[requestID] = read
            let request = ThreadMessageGetOut(requestID: requestID, threadID: read.threadID, messageID: read.messageID, offset: next)
            Task { try? await gateway.send(request) }
            return
        }
        let whole = !part.truncated
        let text = whole ? read.text : read.text + "\n\n[Cut at \(RangedRead.maxBytes >> 20) MB on this device.]"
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

    func fullReadFailed(_ requestID: String, message: String) -> Bool {
        guard fullReads.removeValue(forKey: requestID) != nil else { return false }
        pushNotice("The whole message could not be read: \(message)")
        return true
    }

    // MARK: Lines and rows

    /// A row as paged history compares it.
    static func transcriptLine(_ item: ChatItem) -> TranscriptLine {
        let role: String
        switch item.role {
        case .user: role = "user"
        case .assistant: role = "assistant"
        case .notice: role = "notice"
        case .fault: role = "fault"
        }
        let origin: TranscriptLine.Origin
        if item.messageID != nil {
            origin = .stored
        } else if item.local, item.role == .user || item.role == .assistant {
            origin = .pending
        } else {
            origin = .other
        }
        return TranscriptLine(key: item.id, origin: origin, messageID: item.messageID, role: role, text: item.text)
    }

    /// The rows for a merge's lines: rows kept are the same rows (confirmed
    /// ones now name their stored message); new lines are rows made from
    /// the page.
    static func items(from result: TranscriptMerge.Result, page: [HistoryMessage], old: [ChatItem]) -> [ChatItem] {
        var byKey: [String: ChatItem] = [:]
        for item in old where byKey[item.id] == nil { byKey[item.id] = item }
        var byID: [String: HistoryMessage] = [:]
        for message in page { byID[message.id] = message }
        return result.lines.compactMap { line in
            if var item = byKey[line.key] {
                if let stored = result.confirmed[line.key] ?? (line.origin == .stored ? line.messageID : nil) {
                    item.messageID = stored
                    item.local = false
                    item.streaming = false
                    if let message = byID[stored], item.role == .assistant, !message.truncated { item.text = message.content }
                }
                return item
            }
            guard let id = line.messageID, let message = byID[id] else { return nil }
            return chatItem(from: message)
        }
    }

    /// A stored message as a row: a user message as typed, with its
    /// pictures; an assistant reply, marked when it is a summary or cut.
    static func chatItem(from message: HistoryMessage) -> ChatItem? {
        let key = "m:" + message.id
        switch message.role {
        case "user":
            let text = CatchUp.displayText(ofStoredUserMessage: message.content)
            let images = message.media.map { ChatImage(id: $0, name: "image", thumbnail: nil, mediaID: $0) }
            let counted = CatchUp.attachmentCount(ofStoredUserMessage: message.content)
            var shown = text
            if images.isEmpty, counted > 0 {
                let note = counted == 1 ? "[1 image]" : "[\(counted) images]"
                shown = text.isEmpty ? note : "\(text)\n\(note)"
            }
            return ChatItem(
                id: key, role: .user, text: shown, images: images, messageID: message.id,
                fullLength: message.truncated ? message.length : nil)
        case "assistant":
            guard !message.content.isEmpty else { return nil }
            return ChatItem(
                id: key, role: .assistant, text: message.content, messageID: message.id, summary: message.isSummary,
                fullLength: message.truncated ? message.length : nil)
        default:
            return nil
        }
    }

    // MARK: Archived threads

    /// The archived thread being read: its first or an older page.
    func archivedPageArrived(_ page: ThreadHistoryIn) {
        guard var open = archivedTranscript, let received = open.pager.receive(page) else { return }
        let rows = page.messages.compactMap(Self.chatItem(from:))
        switch received {
        case .replace: open.items = rows
        case .prepend:
            let shown = Set(open.items.compactMap(\.messageID))
            open.items = rows.filter { !shown.contains($0.messageID ?? "") } + open.items
        case .append(_, _), .stale: break
        }
        open.loading = false
        archivedTranscript = open
    }

    /// Reads the archived thread's page before the oldest message shown.
    public func loadEarlierArchived() {
        guard var open = archivedTranscript, connection == .online, let gateway else { return }
        guard let request = open.pager.older(requestID: Self.historyPrefix + UUID().uuidString, threadID: open.thread.id)
        else { return }
        open.loading = true
        archivedTranscript = open
        Task { try? await gateway.send(request) }
    }
}
