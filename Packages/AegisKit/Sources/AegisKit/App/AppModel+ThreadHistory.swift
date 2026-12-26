import AegisCore
import AegisScene
import Foundation

/// Paged history (`thread_history`) for synced threads. The newest page
/// when a thread is opened with nothing (or something of another epoch)
/// shown, older pages on request, and what was written since on reconnect,
/// when another device wrote, and after a turn here unless the gateway
/// named the turn's lines on its frames (`OwnTurnPage`). Pages and the lines
/// sent or streamed here are merged by AegisCore's `TranscriptMerge`, so no
/// message is shown twice. Transcripts stay in memory only, per identity,
/// bounded. Long messages and archived threads: AppModel+HistoryReads.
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

    func loadHistory(_ threadID: String, _ direction: HistoryPager.Direction, limit: Int = HistoryPager.pageLimit) {
        guard connection == .online, gateway != nil, let index = threads.firstIndex(where: { $0.id == threadID }) else { return }
        let requestID = Self.historyPrefix + UUID().uuidString
        let request: ThreadHistoryOut?
        switch direction {
        case .newest: request = threads[index].history.newest(requestID: requestID, threadID: threadID)
        case .older: request = threads[index].history.older(requestID: requestID, threadID: threadID)
        case .newer: request = threads[index].history.newer(requestID: requestID, threadID: threadID, limit: limit)
        }
        guard let request else { return }
        if direction != .older {
            // What the list says now is what a page reaching the end is
            // marked with (`historyReadToEnd`).
            threads[index].history.asked = threadBoard.thread(threadID).map(HistoryMark.init)
        }
        sendTracked(request, requestID: request.requestID)
    }

    /// A turn ended here (its `stream_end`): one small page of what was
    /// written since confirms the lines just shown, so they have stored ids
    /// (the anchor for reading back, no gap, nothing marked unread later).
    ///
    /// `named`: the gateway named both of the turn's lines.
    func ownTurnEnded(named: Bool = false) {
        guard pagedHistory(scopeIndex) else { return }
        // The turns the list has yet to count, this one with those before
        // it that still wait: the page is asked for before the list says
        // so and leaves the mark behind them (`ownTurnListed`). Worked out
        // before asking, which ends the wait of turns no page was asked
        // for.
        let listed = threadBoard.thread(scopeThreadID).map(HistoryMark.init)
        threads[scopeIndex].readMidTurn = false
        threads[scopeIndex].history.ownTurnRead(
            OwnTurnPage.readAtEnd(named: named, pager: threads[scopeIndex].history, listed: listed))
        Perf.count(.historyOwnTurnPage, label: .read)
        loadHistory(scopeThreadID, .newer, limit: HistoryPager.ownTurnLimit)
    }

    /// This device's turn ended with the `stream_end` of `end`. When the
    /// gateway named both of its lines on the stream's frames, they have
    /// their stored ids already and the page is not asked for
    /// (`OwnTurnPage`): the list's op for the turn then says whether
    /// anything else was written (`ownTurnListed`). A turn that ran
    /// while the list's op for the one before came, unseen, waits with
    /// it. In every other case the page is read as before.
    func ownTurnEnded(streamed end: StreamEnd) {
        guard pagedHistory(scopeIndex) else { return }
        let gap = liveState.ownEndGap == end.requestID
        liveState.ownEndGap = nil
        let turn = OwnTurnPage.Turn(
            userID: items.first { $0.id == UserLineState.lineID(end.requestID) }?.messageID,
            replyID: items.last { $0.id == end.requestID }?.messageID,
            replyWhole: !end.content.isEmpty,
            gap: gap,
            unconfirmed: items.contains { $0.streaming || $0.interrupted || ($0.local && $0.messageID == nil) },
            readMidTurn: threads[scopeIndex].readMidTurn)
        threads[scopeIndex].readMidTurn = false
        let listed = threadBoard.thread(scopeThreadID).map(HistoryMark.init)
        guard case .wait(let waiting) = OwnTurnPage.atEnd(turn, pager: threads[scopeIndex].history, listed: listed) else {
            ownTurnEnded(named: turn.named)
            return
        }
        threads[scopeIndex].history.ownTurnAwaitsList(waiting)
        Perf.count(.historyOwnTurnPage, label: .skipped)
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

    /// Reading back dropped the newest lines of the thread on screen.
    public var newestMissing: Bool {
        threads.first { $0.id == activeThreadID }?.history.tailMissing ?? false
    }

    /// Back to the newest page after reading far back.
    public func loadNewestMessages() {
        loadHistory(activeThreadID, .newest)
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
    /// read. Matched by request id alone.
    func handleHistory(_ page: ThreadHistoryIn) {
        if archivedTranscript?.pager.owns(page.requestID) == true {
            archivedPageArrived(page)
            return
        }
        guard let index = threads.firstIndex(where: { $0.history.owns(page.requestID) }) else { return }
        let clean = threads[index].history.cleanReplace
        guard let received = threads[index].history.receive(page) else { return }
        let id = threads[index].id
        let lines = threads[index].items.map(Self.transcriptLine)
        let result: TranscriptMerge.Result
        var again = false
        switch received {
        case .replace(let messages): result = TranscriptMerge.replace(lines, with: messages, clean: clean)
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
            // The oldest stored line kept is the anchor; with none the
            // pager starts over (the next read is the newest page).
            threads[index].history.trimmed(oldestID: threads[index].items.first { $0.messageID != nil }?.messageID)
        }
        if result.trimmedTail { threads[index].history.tailDropped() }
        // Something new from elsewhere in a thread not on screen; a line of
        // this device that history confirmed is not news.
        if case .append = received, id != activeThreadID,
           threads[index].items.contains(where: { item in
               guard item.role == .assistant, let stored = item.messageID else { return false }
               return !before.contains(stored) && result.confirmed[item.id] == nil
           }) {
            threads[index].unread = true
        }
        if again {
            loadHistory(id, .newer)
        } else if case .prepend = received {
            // An older page says nothing about the transcript's end.
        } else {
            historyReadToEnd(index)
        }
    }

    /// A history request failed, timed out or could not be sent.
    @discardableResult
    func historyFailed(_ requestID: String, code: String? = nil, message: String? = nil) -> Bool {
        if archivedTranscript?.pager.owns(requestID) == true {
            archivedTranscript?.pager.failed(requestID)
            archivedTranscript?.loading = false
            archivedTranscript?.failure = ArchivedTranscript.failureText(code: code, message: message)
            return true
        }
        guard let index = threads.firstIndex(where: { $0.history.owns(requestID) }) else { return false }
        threads[index].history.failed(requestID)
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
        return TranscriptLine(
            key: item.id, origin: origin, messageID: item.messageID, role: role, text: item.text,
            streaming: item.streaming, interrupted: item.interrupted, imageCount: item.images.count,
            expectedID: item.expectedMessageID)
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
                    item.interrupted = false
                    item.expectedMessageID = nil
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
}
