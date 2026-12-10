import XCTest
@testable import AegisCore

/// Paged history: the frames, the pager's cursors and epochs, and how a
/// page joins the transcript without a line twice.
final class ThreadHistoryWireTests: XCTestCase {
    func testDecodesAPage() throws {
        guard case .threadHistory(let page) = try WireCodec.decode(Data(#"""
        {"type":"thread_history","request_id":"h3","thread_id":"t-beta","session_key":"s-beta",
         "epoch":3,"reset":false,"has_more":true,"archived":false,"after_cursor":"m-77","messages":[
          {"id":"m-0c","role":"assistant","kind":"summary","content":"[Context Summary]","timestamp":"2026-01-01T09:00:00Z","truncated":true,"length":90210},
          {"id":"m-4f","role":"user","content":"<b>Summarize</b> job A","timestamp":"2026-01-01T10:02:00Z","media":[{"id":"9a8b7c6d5e4f30211203"}]},
          {"role":"user","content":"no id: left out"},
          {"id":"m-77","role":"assistant","content":"Job A ran twice","timestamp":"2026-01-01T10:02:09Z"}]}
        """#.utf8)) else { return XCTFail("history") }
        XCTAssertEqual(page.epoch, 3)
        XCTAssertTrue(page.hasMore)
        XCTAssertEqual(page.afterCursor, "m-77")
        XCTAssertEqual(page.messages.map(\.id), ["m-0c", "m-4f", "m-77"])
        XCTAssertTrue(page.messages[0].isSummary)
        XCTAssertTrue(page.messages[0].truncated)
        XCTAssertEqual(page.messages[0].length, 90210)
        XCTAssertEqual(page.messages[1].media, ["9a8b7c6d5e4f30211203"])
        XCTAssertEqual(page.messages[1].content, "<b>Summarize</b> job A", "HTML is not escaped")
        XCTAssertNil(Inbound.threadHistory(page).sessionKey, "routed by thread, not by session")
    }

    func testEncodesRequests() throws {
        let newest = try JSONSerialization.jsonObject(with: JSONEncoder().encode(
            ThreadHistoryOut(requestID: "h1", threadID: "t-beta", limit: 50))) as? [String: Any]
        XCTAssertEqual(newest?["type"] as? String, "thread_history")
        XCTAssertNil(newest?["before"])
        XCTAssertNil(newest?["epoch"])
        let get = try JSONSerialization.jsonObject(with: JSONEncoder().encode(
            ThreadMessageGetOut(requestID: "g2", threadID: "t-beta", messageID: "m-0c", offset: 1_044_000))) as? [String: Any]
        XCTAssertEqual(get?["message_id"] as? String, "m-0c")
        XCTAssertEqual(get?["offset"] as? Int, 1_044_000)
        guard case .threadMessageGet(let answer) = try WireCodec.decode(Data(#"""
        {"type":"thread_message_get","request_id":"g1","thread_id":"t-beta","message_id":"m-0c",
         "message":{"id":"m-0c","role":"assistant","content":"part","truncated":true,"length":3145728,"offset":1044000}}
        """#.utf8)) else { return XCTFail("get") }
        XCTAssertEqual(answer.message?.offset, 1_044_000)
    }

    func testRangedReadingStopsAtTheEndOrTheBound() {
        let part = HistoryMessage(id: "m", role: "assistant", content: "abc\u{00E9}", truncated: true, length: 100, offset: 10)
        XCTAssertEqual(RangedRead.nextOffset(after: part, readSoFar: 5), 15, "offset plus the part's UTF-8 bytes")
        var last = part
        last.truncated = false
        XCTAssertNil(RangedRead.nextOffset(after: last, readSoFar: 5))
        XCTAssertNil(RangedRead.nextOffset(after: part, readSoFar: RangedRead.maxBytes), "bounded in memory")
    }
}

final class HistoryPagerTests: XCTestCase {
    private func message(_ id: String, _ role: String = "assistant", _ text: String? = nil) -> HistoryMessage {
        HistoryMessage(id: id, role: role, content: text ?? "text of \(id)")
    }

    private func page(_ request: String, epoch: Int64 = 1, reset: Bool = false, more: Bool = false, cursor: String = "", _ ids: [String]) -> ThreadHistoryIn {
        ThreadHistoryIn(requestID: request, threadID: "t", epoch: epoch, reset: reset, hasMore: more, afterCursor: cursor, messages: ids.map { message($0) })
    }

    func testNewestThenOlderThenNewer() {
        var pager = HistoryPager()
        XCTAssertFalse(pager.loaded)
        // Before any page, "what is new" is the newest page.
        XCTAssertNil(pager.newer(requestID: "n0", threadID: "t")?.after)
        XCTAssertTrue(pager.isLoading(.newest))
        XCTAssertEqual(pager.receive(page("n0", more: true, cursor: "m-9", ["m-8", "m-9"])), .replace([message("m-8"), message("m-9")]))
        XCTAssertTrue(pager.loaded)
        let older = pager.older(requestID: "o1", threadID: "t")
        XCTAssertEqual(older?.before, "m-8", "anchored at the oldest shown")
        XCTAssertEqual(older?.epoch, 1)
        XCTAssertNil(pager.older(requestID: "o2", threadID: "t"), "one at a time")
        XCTAssertEqual(pager.receive(page("o1", more: false, ["m-6", "m-7"])), .prepend([message("m-6"), message("m-7")]))
        XCTAssertFalse(pager.hasOlder)
        XCTAssertNil(pager.older(requestID: "o3", threadID: "t"), "nothing older")
        let newer = pager.newer(requestID: "w1", threadID: "t")
        XCTAssertEqual(newer?.after, "m-9", "anchored at the last answer's cursor")
        XCTAssertNil(pager.newer(requestID: "w2", threadID: "t"), "asked again when this one answers")
        XCTAssertEqual(pager.receive(page("w1", cursor: "m-10", ["m-10"])), .append([message("m-10")], again: true))
        XCTAssertEqual(pager.newer(requestID: "w3", threadID: "t")?.after, "m-10")
    }

    func testResetAndEpochReplace() {
        var pager = HistoryPager()
        _ = pager.newest(requestID: "n", threadID: "t")
        _ = pager.receive(page("n", epoch: 1, cursor: "m-2", ["m-1", "m-2"]))
        XCTAssertFalse(pager.isStale(epoch: 1))
        XCTAssertTrue(pager.isStale(epoch: 2), "a /reset or compaction elsewhere")
        _ = pager.newer(requestID: "w", threadID: "t")
        // The cursor's message is gone: the newest page, to replace.
        XCTAssertEqual(pager.receive(page("w", epoch: 2, reset: true, cursor: "m-5", ["m-5"])), .replace([message("m-5")]))
        XCTAssertEqual(pager.epoch, 2)
        // An older page of the old epoch, answered after the reset.
        var other = HistoryPager()
        _ = other.newest(requestID: "n", threadID: "t")
        _ = other.receive(page("n", epoch: 1, more: true, cursor: "m-2", ["m-1", "m-2"]))
        _ = other.older(requestID: "o", threadID: "t")
        XCTAssertEqual(other.receive(page("o", epoch: 2, ["m-0"])), .stale)
    }

    func testAnswersNotAskedForAreIgnored() {
        var pager = HistoryPager()
        _ = pager.newest(requestID: "n1", threadID: "t")
        XCTAssertNil(pager.receive(page("other", ["m-1"])))
        pager.connectionLost()
        XCTAssertNil(pager.receive(page("n1", ["m-1"])), "the connection that asked is gone")
        _ = pager.newest(requestID: "n2", threadID: "t")
        pager.failed("n2")
        XCTAssertFalse(pager.isLoading(.newest))
    }

    func testTrimmingKeepsOlderReachable() {
        var pager = HistoryPager()
        _ = pager.newest(requestID: "n", threadID: "t")
        _ = pager.receive(page("n", cursor: "m-9", ["m-1", "m-9"]))
        XCTAssertFalse(pager.hasOlder)
        pager.trimmed(oldestID: "m-5")
        XCTAssertTrue(pager.hasOlder)
        XCTAssertEqual(pager.older(requestID: "o", threadID: "t")?.before, "m-5")
    }
}

final class TranscriptMergeTests: XCTestCase {
    private func stored(_ id: String, _ role: String = "assistant", _ text: String) -> TranscriptLine {
        TranscriptLine(key: "m:" + id, origin: .stored, messageID: id, role: role, text: text)
    }

    private func pending(_ key: String, _ role: String, _ text: String) -> TranscriptLine {
        TranscriptLine(key: key, origin: .pending, role: role, text: text)
    }

    func testANewestPageReplacesAndKeepsWhatIsStillPending() {
        let local = [
            stored("m-1", "user", "old"),
            TranscriptLine(key: "n", origin: .other, role: "notice", text: "Still working"),
            pending("u1", "user", "question"),
            pending("r1", "assistant", "the answer"),
            pending("u2", "user", "not stored yet"),
        ]
        let page = [
            HistoryMessage(id: "m-7", role: "user", content: "question"),
            HistoryMessage(id: "m-8", role: "assistant", content: "the answer"),
        ]
        let result = TranscriptMerge.replace(local, with: page)
        XCTAssertEqual(result.lines.map(\.key), ["m:m-7", "m:m-8", "u2"], "no line twice; the unsent one stays last")
        XCTAssertEqual(result.confirmed, ["u1": "m-7", "r1": "m-8"])
    }

    /// A reply streamed here and the catch-up page that stores it.
    func testCatchUpConfirmsTheStreamedReplyInPlace() {
        let local = [
            stored("m-1", "user", "earlier"),
            pending("u1", "user", "now this"),
            pending("req-1", "assistant", "Job A ran"),
        ]
        let page = [
            HistoryMessage(id: "m-2", role: "user", content: "now this"),
            HistoryMessage(id: "m-3", role: "assistant", content: "Job A ran twice"),
        ]
        let result = TranscriptMerge.append(local, with: page)
        XCTAssertEqual(result.lines.map(\.key), ["m:m-1", "u1", "req-1"])
        XCTAssertEqual(result.lines.map(\.messageID), ["m-1", "m-2", "m-3"])
        XCTAssertEqual(result.lines[2].text, "Job A ran twice", "the stream was cut: the stored reply completes it")
        XCTAssertEqual(result.confirmed, ["u1": "m-2", "req-1": "m-3"])
    }

    func testAnotherDevicesMessagesGoBeforeWhatIsPendingHere() {
        let local = [stored("m-1", "user", "a"), pending("u9", "user", "mine, not stored yet")]
        let page = [
            HistoryMessage(id: "m-2", role: "user", content: "from the phone"),
            HistoryMessage(id: "m-1", role: "user", content: "a"),
        ]
        let result = TranscriptMerge.append(local, with: page)
        XCTAssertEqual(result.lines.map(\.key), ["m:m-1", "m:m-2", "u9"], "shown once, pending last")
    }

    func testAPhotoMessageMatchesWhatWasTyped() {
        let local = [pending("u1", "user", "look at this")]
        let page = [HistoryMessage(id: "m-5", role: "user", content: "[Photo] look at this\n[Attached image: a.png]")]
        XCTAssertEqual(TranscriptMerge.append(local, with: page).confirmed, ["u1": "m-5"])
    }

    func testOlderPagesSkipWhatIsShown() {
        let local = [stored("m-5", "assistant", "five"), stored("m-6", "assistant", "six")]
        let page = [HistoryMessage(id: "m-4", role: "user", content: "four"), HistoryMessage(id: "m-5", role: "assistant", content: "five")]
        XCTAssertEqual(TranscriptMerge.prepend(local, with: page).lines.map(\.key), ["m:m-4", "m:m-5", "m:m-6"])
    }

    func testTheTranscriptStaysBounded() {
        let local = (0..<TranscriptMerge.maxLines).map { stored("m-\($0)", "assistant", "\($0)") }
        let result = TranscriptMerge.append(local, with: [HistoryMessage(id: "m-new", role: "assistant", content: "new")])
        XCTAssertEqual(result.lines.count, TranscriptMerge.maxLines)
        XCTAssertTrue(result.trimmed)
        XCTAssertEqual(result.lines.first?.messageID, "m-1", "the oldest went")
        XCTAssertEqual(result.lines.last?.messageID, "m-new")
        let scrolled = TranscriptMerge.prepend(local, with: (0..<100).map { HistoryMessage(id: "o-\($0)", role: "user", content: "o") })
        XCTAssertEqual(scrolled.lines.count, TranscriptMerge.maxLines + 100, "reading back may hold more")
    }
}

final class ThreadMemoTests: XCTestCase {
    func testArchivedEntryMemoFieldsAreOptional() throws {
        guard case .threadArchived(let page) = try WireCodec.decode(Data(#"""
        {"type":"thread_archived","request_id":"a1","threads":[
          {"id":"t-a","title":"A","session_key":"s-a","archived_at":"2026-01-01T10:00:00Z","retention_state":"scheduled",
           "memo_id":"memo-1","memo_state":"in_progress","memo_reason":"budget","memo_coverage":"partial",
           "delete_after":"2026-04-02T10:00:00Z","deletion":"off"},
          {"id":"t-b","title":"B","session_key":"s-b"}]}
        """#.utf8)) else { return XCTFail("archived") }
        let memo = try XCTUnwrap(page.threads[0].memo)
        XCTAssertEqual(memo.memoState, "in_progress")
        XCTAssertEqual(memo.deletion, "off")
        XCTAssertNil(page.threads[1].memo, "nothing said: nothing shown")
        let line = MemoText.archivedLine(memo)
        XCTAssertTrue(line.hasPrefix("Summarising (part read)"))
        XCTAssertTrue(line.contains("would be deleted after"))
        XCTAssertTrue(line.contains("deletion is off"))
        XCTAssertEqual(MemoText.archivedLine(nil), "")
    }

    func testSettingsCarryTheDeletionModeOnlyFromAMemoGateway() throws {
        guard case .threadSettings(let memoGateway) = try WireCodec.decode(Data(#"""
        {"type":"thread_settings","retention_days":30,"pruning":"memo_first","deletion":"on",
         "deletion_enabled_at":"2026-03-01T10:00:00Z","summary_review_days":7,"clock_anomaly":"clock_jump"}
        """#.utf8)) else { return XCTFail("settings") }
        let status = try XCTUnwrap(memoGateway.deletionStatus)
        XCTAssertEqual(status.summaryReviewDays, 7)
        XCTAssertTrue(MemoText.deletionSummary(status).contains("accept-clock"))
        XCTAssertTrue(MemoSupport.available(supports: nil, settings: memoGateway))
        guard case .threadSettings(let older) = try WireCodec.decode(Data(#"{"type":"thread_settings","retention_days":90}"#.utf8))
        else { return XCTFail("older settings") }
        XCTAssertNil(older.deletionStatus)
        XCTAssertFalse(MemoSupport.available(supports: ["threads.v1"], settings: older), "no memos: hidden")
        XCTAssertTrue(MemoSupport.available(supports: [MemoSupport.capability], settings: older))
    }

    func testMemoListAndRead() throws {
        guard case .threadMemos(let answer) = try WireCodec.decode(Data(#"""
        {"type":"thread_memos","request_id":"m1","next":"c1","memos":[
          {"id":"memo-1","thread_id":"t-a","title":"Thread alpha","state":"deleted","kind":"summary","coverage":"full",
           "chars_read":10,"total_chars":10,"snippet":"Discussed: Acme","message_count":5,"model":"model-a",
           "deleted_at":"2026-04-02T03:00:00Z","created_at":"x","updated_at":"y"}]}
        """#.utf8)) else { return XCTFail("memos") }
        var list = MemoList()
        _ = list.start(query: "", requestID: "other")
        XCTAssertFalse(list.receive(answer), "not the request awaited")
        _ = list.start(query: "", requestID: "m1")
        XCTAssertTrue(list.receive(answer))
        XCTAssertTrue(list.canLoadMore)
        let memo = try XCTUnwrap(list.entries.first)
        XCTAssertTrue(MemoText.stateLine(memo).hasPrefix("Thread deleted"))
        XCTAssertTrue(MemoText.kindLine(memo).contains("may be incomplete or wrong"), "a model's summary is labelled")
        let read = list.read("memo-1", requestID: "g1")
        XCTAssertEqual(read.memoID, "memo-1")
        guard case .threadMemoGet(let whole) = try WireCodec.decode(Data(#"""
        {"type":"thread_memo_get","request_id":"g1","memo_id":"memo-1","memo":{"id":"memo-1","title":"Thread alpha","kind":"summary","summary":"Discussed: Acme quotes"}}
        """#.utf8)) else { return XCTFail("memo get") }
        XCTAssertTrue(list.receive(whole))
        XCTAssertEqual(list.open?.summary, "Discussed: Acme quotes")
        XCTAssertTrue(list.failed(requestID: list.loading ?? "none", message: "x") == false)
    }
}

/// #34 glue now expressed as decisions.
final class ThreadSyncCarryOverTests: XCTestCase {
    func testAnArchiveUndoSettlesOnce() {
        var salvage = ArchiveSalvage<String>()
        salvage.archived("t-a", draft: "typing", held: [(text: "held", attachments: ["img"])])
        XCTAssertEqual(salvage.settle("t-a", undone: false), .main(.init(text: "held\n\ntyping", attachments: ["img"])))
        XCTAssertEqual(salvage.settle("t-a", undone: true), .nothing, "settled once: Undo after the lapse brings nothing twice")
        salvage.archived("t-b", draft: "x", held: [])
        XCTAssertEqual(salvage.settle("t-b", undone: true), .thread(.init(text: "x", attachments: [])))
    }

    func testDeferredEditsFollowTheClaims() {
        var edits = DeferredThreadEdits()
        edits.add(.rename("Named"), to: "t-local")
        edits.add(.archive, to: "t-other")
        let sent = edits.resolveAll(claims: ["t-gw": "t-local", "main": "main"])
        XCTAssertEqual(sent, [.rename(id: "t-gw", title: "Named", auto: false)])
        XCTAssertFalse(edits.isEmpty, "a thread not yet claimed keeps its change")
        XCTAssertEqual(edits.resolveAll(claims: ["t-x": "t-other"]), [.archive(id: "t-x")])
        XCTAssertTrue(edits.isEmpty)
    }
}
