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
        XCTAssertEqual(RangedRead.step(after: part, requested: 10, readSoFar: 5, parts: 1), .more(offset: 15), "offset plus the part's UTF-8 bytes")
        var last = part
        last.truncated = false
        XCTAssertEqual(RangedRead.step(after: last, requested: 10, readSoFar: 5, parts: 1), .done)
        XCTAssertEqual(RangedRead.step(after: part, requested: 10, readSoFar: RangedRead.maxBytes, parts: 1), .cut, "bounded in memory")
        XCTAssertEqual(RangedRead.step(after: part, requested: 10, readSoFar: 5, parts: RangedRead.maxParts), .cut, "bounded in requests")
    }

    /// L1: only the part asked for is joined.
    func testRangedReadingRefusesAnotherPart() {
        let part = HistoryMessage(id: "m", role: "assistant", content: "xyz", truncated: true, length: 100, offset: 12)
        XCTAssertEqual(RangedRead.step(after: part, requested: 10, readSoFar: 3, parts: 1), .more(offset: 15), "moved to a character's start")
        XCTAssertEqual(RangedRead.step(after: part, requested: 20, readSoFar: 3, parts: 1), .invalid, "an earlier part")
        XCTAssertEqual(RangedRead.step(after: part, requested: 0, readSoFar: 3, parts: 1), .invalid, "skipped ahead")
        let empty = HistoryMessage(id: "m", role: "assistant", content: "", truncated: true, length: 100, offset: 10)
        XCTAssertEqual(RangedRead.step(after: empty, requested: 10, readSoFar: 0, parts: 1), .invalid, "nothing, and not the end")
        XCTAssertTrue(RangedRead.rendersMarkdown("short"))
        XCTAssertFalse(RangedRead.rendersMarkdown(String(repeating: "a", count: RangedRead.markdownLimit + 1)), "plain text")
    }

    func testStreamFramesMayNameStoredIDs() throws {
        guard case .streamStart(let start) = try WireCodec.decode(Data(#"""
        {"type":"stream_start","session_key":"s","request_id":"r1","user_message_id":"m-41"}
        """#.utf8)) else { return XCTFail("start") }
        XCTAssertEqual(start.userMessageID, "m-41")
        guard case .streamEnd(let end) = try WireCodec.decode(Data(#"""
        {"type":"stream_end","session_key":"s","request_id":"r1","content":"done","message_id":"m-42"}
        """#.utf8)) else { return XCTFail("end") }
        XCTAssertEqual(end.messageID, "m-42")
        guard case .streamStart(let older) = try WireCodec.decode(Data(#"{"type":"stream_start","session_key":"s","request_id":"r2"}"#.utf8))
        else { return XCTFail("older start") }
        XCTAssertNil(older.userMessageID, "a gateway before Phase 3")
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

    /// H2: a trim while an older page is in flight would put that page
    /// before the new anchor and leave a hole; it is dropped.
    func testATrimCancelsTheOlderPageInFlight() {
        var pager = HistoryPager()
        _ = pager.newest(requestID: "n", threadID: "t")
        _ = pager.receive(page("n", more: true, cursor: "m-60", ["m-11", "m-60"]))
        XCTAssertEqual(pager.older(requestID: "o1", threadID: "t")?.before, "m-11")
        pager.trimmed(oldestID: "m-30")
        XCTAssertFalse(pager.isLoading(.older), "cancelled")
        XCTAssertNil(pager.receive(page("o1", ["m-1", "m-10"])), "its answer is not joined")
        XCTAssertEqual(pager.older(requestID: "o2", threadID: "t")?.before, "m-30", "asked again from the kept anchor")
        XCTAssertEqual(pager.receive(page("o2", more: true, ["m-20", "m-29"])), .prepend([message("m-20"), message("m-29")]))
        XCTAssertEqual(pager.oldestID, "m-20")
    }

    /// H2: an older answer whose `before` is no longer the oldest shown
    /// (the transcript was replaced meanwhile) is dropped.
    func testAnOlderPageForAnotherAnchorIsDropped() {
        var pager = HistoryPager()
        _ = pager.newest(requestID: "n", threadID: "t")
        _ = pager.receive(page("n", more: true, cursor: "m-9", ["m-5", "m-9"]))
        _ = pager.older(requestID: "o", threadID: "t")
        _ = pager.newer(requestID: "w", threadID: "t")
        // A reset answer to the newer request replaces everything.
        _ = pager.receive(page("w", reset: true, more: true, cursor: "m-99", ["m-90", "m-99"]))
        XCTAssertNil(pager.receive(page("o", ["m-1", "m-4"])))
        XCTAssertEqual(pager.oldestID, "m-90")
    }

    /// M3: with no stored line left to anchor on, the pager starts over.
    func testATrimWithoutAnAnchorStartsOver() {
        var pager = HistoryPager()
        _ = pager.newest(requestID: "n", threadID: "t")
        _ = pager.receive(page("n", cursor: "m-2", ["m-1", "m-2"]))
        pager.trimmed(oldestID: nil)
        XCTAssertFalse(pager.loaded)
        XCTAssertNil(pager.older(requestID: "o", threadID: "t"), "no gap read from a stale anchor")
        XCTAssertNil(pager.newer(requestID: "w", threadID: "t")?.after, "the next read is the newest page")
        var clean = HistoryPager()
        clean.reset(clean: true)
        clean.trimmed(oldestID: nil)
        XCTAssertTrue(clean.cleanReplace, "a clean start is kept through a trim")
    }

    /// M1: reading back dropped the newest lines; what is new is the newest
    /// page again, and a page of what was written since in flight is
    /// dropped.
    func testDroppingTheTailRereadsTheNewestPage() {
        var pager = HistoryPager()
        _ = pager.newest(requestID: "n", threadID: "t")
        _ = pager.receive(page("n", more: true, cursor: "m-9", ["m-8", "m-9"]))
        _ = pager.newer(requestID: "w", threadID: "t")
        pager.tailDropped()
        XCTAssertTrue(pager.tailMissing)
        XCTAssertNil(pager.receive(page("w", cursor: "m-10", ["m-10"])))
        let again = pager.newer(requestID: "w2", threadID: "t")
        XCTAssertNil(again?.after, "the newest page, not what is after the cursor")
        XCTAssertTrue(pager.isLoading(.newest))
        _ = pager.receive(page("w2", more: true, cursor: "m-12", ["m-11", "m-12"]))
        XCTAssertFalse(pager.tailMissing)
    }

    /// M4: a long time away reads at most two pages of what was written
    /// since, then the newest page instead.
    func testALongGapFallsBackToTheNewestPage() {
        var pager = HistoryPager()
        _ = pager.newest(requestID: "n", threadID: "t")
        _ = pager.receive(page("n", cursor: "m-9", ["m-9"]))
        _ = pager.newer(requestID: "w1", threadID: "t")
        XCTAssertEqual(pager.receive(page("w1", more: true, cursor: "m-59", ["m-10", "m-59"])),
                       .append([message("m-10"), message("m-59")], again: true))
        _ = pager.newer(requestID: "w2", threadID: "t")
        XCTAssertEqual(pager.receive(page("w2", more: true, cursor: "m-109", ["m-60"])), .stale, "past two pages")
        XCTAssertFalse(pager.isLoading(.newer))
        XCTAssertNotNil(pager.newest(requestID: "n2", threadID: "t"))
        // A short gap is joined page by page as before.
        var short = HistoryPager()
        _ = short.newest(requestID: "n", threadID: "t")
        _ = short.receive(page("n", cursor: "m-9", ["m-9"]))
        _ = short.newer(requestID: "w1", threadID: "t")
        _ = short.receive(page("w1", more: true, cursor: "m-59", ["m-59"]))
        _ = short.newer(requestID: "w2", threadID: "t")
        XCTAssertEqual(short.receive(page("w2", cursor: "m-70", ["m-70"])), .append([message("m-70")], again: false))
    }

    /// The small page after a turn here.
    func testTheOwnTurnPageIsSmall() {
        var pager = HistoryPager()
        _ = pager.newest(requestID: "n", threadID: "t")
        _ = pager.receive(page("n", cursor: "m-9", ["m-9"]))
        XCTAssertEqual(pager.newer(requestID: "w", threadID: "t", limit: HistoryPager.ownTurnLimit)?.limit, HistoryPager.ownTurnLimit)
    }
}

/// M5: requests that get no answer fail.
final class RequestClockTests: XCTestCase {
    func testRequestsTimeOutOnce() {
        var clock = RequestClock()
        let start = Date(timeIntervalSince1970: 1_000)
        XCTAssertNil(clock.nextDeadline)
        clock.sent("a", at: start)
        clock.sent("b", at: start.addingTimeInterval(10))
        XCTAssertEqual(clock.nextDeadline, start.addingTimeInterval(RequestClock.timeout))
        XCTAssertEqual(clock.expired(at: start.addingTimeInterval(29)), [])
        XCTAssertTrue(clock.answered("b"))
        XCTAssertFalse(clock.answered("b"), "answered once")
        XCTAssertEqual(clock.expired(at: start.addingTimeInterval(30)), ["a"])
        XCTAssertEqual(clock.expired(at: start.addingTimeInterval(60)), [], "failed once")
        XCTAssertNil(clock.nextDeadline)
        clock.sent("c", at: start)
        clock.removeAll()
        XCTAssertEqual(clock.expired(at: start.addingTimeInterval(99)), [])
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
        XCTAssertFalse(line.contains("deleted after"), "deletion off: no date (L4)")
        XCTAssertFalse(line.contains("deletion is off"), "said once, by the retention label")
        XCTAssertEqual(MemoText.archivedLine(nil), "")
    }

    func testSettingsCarryTheDeletionModeOnlyFromAMemoGateway() throws {
        guard case .threadSettings(let memoGateway) = try WireCodec.decode(Data(#"""
        {"type":"thread_settings","retention_days":30,"pruning":"memo_first","deletion":"on",
         "deletion_enabled_at":"2026-03-01T10:00:00Z","summary_review_days":7,"clock_anomaly":"clock_jump"}
        """#.utf8)) else { return XCTFail("settings") }
        let status = try XCTUnwrap(memoGateway.deletionStatus)
        XCTAssertEqual(status.summaryReviewDays, 7)
        XCTAssertTrue(MemoText.deletionSummary(status).contains(
            "Deletion is paused: the gateway\u{2019}s clock changed; run `conduit thread retention accept-clock` on the gateway."))
        XCTAssertTrue(MemoSupport.available(supports: nil, settings: memoGateway), "no supports list: judged by the settings")
        XCTAssertFalse(MemoSupport.available(supports: ["threads.v1"], settings: memoGateway), "supports decides when sent")
        XCTAssertEqual(MemoText.reasonWords("summary_review"), "the summary is kept for review first")
        let on = ThreadDeletionStatus(deletion: "on", summariesEnabledAt: "2026-03-01T10:00:00Z", summaryReviewDays: 7)
        XCTAssertTrue(MemoText.deletionSummary(on).contains("Summaries enabled"))
        XCTAssertFalse(MemoText.deletionSummary(on).contains("accept-clock"), "no anomaly, nothing said")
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

/// L3, L5: bounds and failures said plainly.
final class ThreadHistoryBoundsTests: XCTestCase {
    func testTheMemoListIsBounded() {
        var list = MemoList()
        var request = list.start(query: "", requestID: "m0")
        var page = 0
        while true {
            let memos = (0..<MemoList.pageSize).map { ThreadMemoInfo(id: "memo-\(page)-\($0)", title: "T") }
            XCTAssertTrue(list.receive(ThreadMemosIn(requestID: request.requestID, memos: memos, next: "c\(page)")))
            page += 1
            guard let more = list.more(requestID: "m\(page)") else { break }
            request = more
            XCTAssertLessThan(page, 100, "stops")
        }
        XCTAssertEqual(list.entries.count, MemoList.maxEntries)
        XCTAssertFalse(list.canLoadMore, "no more offered past the bound")
    }

    func testAnArchivedTranscriptSaysWhyItIsMissing() {
        XCTAssertEqual(ArchivedThreadText.transcriptFailure(code: "not_found", message: "x"), "This thread is no longer stored on the gateway.")
        XCTAssertTrue(ArchivedThreadText.transcriptFailure(code: "timeout", message: nil).contains("did not answer"))
        XCTAssertEqual(ArchivedThreadText.transcriptFailure(code: "internal", message: "disk full"), "The transcript could not be read: disk full")
        XCTAssertFalse(ArchivedThreadText.transcriptFailure(code: nil, message: nil).contains("Nothing stored"))
    }
}
