import XCTest
@testable import AegisCore

/// Whether the page after a turn this device streamed is asked for, and
/// what the pager's cursor and mark say when it is not.
final class OwnTurnPageTests: XCTestCase {
    private let base = HistoryMark(epoch: 3, messageCount: 12, lastActivityAt: "2026-01-01T10:02:09Z")
    private let named = OwnTurnPage.Turn(userID: "m-13", replyID: "m-14")

    private func page(_ request: String, cursor: String, more: Bool = false, _ ids: [String]) -> ThreadHistoryIn {
        ThreadHistoryIn(
            requestID: request, threadID: "t", epoch: 3, hasMore: more, afterCursor: cursor,
            messages: ids.map { HistoryMessage(id: $0, role: "assistant", content: "text of \($0)") })
    }

    /// A transcript read to its end at `base`: the newest page arrived and
    /// was marked.
    private func atEnd() -> HistoryPager {
        var pager = HistoryPager()
        _ = pager.newest(requestID: "n", threadID: "t")
        _ = pager.receive(page("n", cursor: "m-12", ["m-11", "m-12"]))
        pager.asked = base
        pager.mark = base
        return pager
    }

    private func listed(_ more: Int, epoch: Int64 = 3, at: String = "2026-01-01T10:05:00Z") -> HistoryMark {
        HistoryMark(epoch: epoch, messageCount: base.messageCount + more, lastActivityAt: at)
    }

    /// A pager whose turn waits for the list.
    private func waiting() -> HistoryPager {
        var pager = atEnd()
        guard case .wait(let turn) = OwnTurnPage.atEnd(named, pager: pager, listed: base) else {
            XCTFail("the page is skipped")
            return pager
        }
        pager.ownTurnAwaitsList(turn)
        return pager
    }

    // MARK: At the turn's end

    func testBothIdsAtTheEndOfTheTranscriptAskForNoPage() {
        let pager = atEnd()
        XCTAssertEqual(
            OwnTurnPage.atEnd(named, pager: pager, listed: base),
            .wait(HistoryPager.OwnTurn(base: base, replyID: "m-14")))
    }

    func testAMissingIdReadsThePage() {
        let pager = atEnd()
        XCTAssertEqual(OwnTurnPage.atEnd(.init(userID: nil, replyID: "m-14"), pager: pager, listed: base), .read)
        XCTAssertEqual(OwnTurnPage.atEnd(.init(userID: "m-13", replyID: nil), pager: pager, listed: base), .read)
        XCTAssertEqual(OwnTurnPage.atEnd(.init(userID: "", replyID: "m-14"), pager: pager, listed: base), .read)
        XCTAssertEqual(OwnTurnPage.atEnd(.init(userID: "m-13", replyID: ""), pager: pager, listed: base), .read)
    }

    func testWhatOnlyThePageShowsReadsThePage() {
        let pager = atEnd()
        var turn = named
        turn.replyWhole = false
        XCTAssertEqual(OwnTurnPage.atEnd(turn, pager: pager, listed: base), .read, "the stored text of the reply")
        turn = named
        turn.gap = true
        XCTAssertEqual(OwnTurnPage.atEnd(turn, pager: pager, listed: base), .read, "a frame went missing")
        turn = named
        turn.unconfirmed = true
        XCTAssertEqual(OwnTurnPage.atEnd(turn, pager: pager, listed: base), .read, "a folded message without its id")
    }

    func testATranscriptNotAtItsEndReadsThePage() {
        XCTAssertEqual(OwnTurnPage.atEnd(named, pager: HistoryPager(), listed: base), .read, "no page yet")

        var empty = HistoryPager()
        _ = empty.newest(requestID: "n", threadID: "t")
        _ = empty.receive(page("n", cursor: "", []))
        empty.mark = base
        XCTAssertEqual(OwnTurnPage.atEnd(named, pager: empty, listed: base), .read, "an empty thread: the newest page")

        var readBack = atEnd()
        readBack.tailDropped()
        XCTAssertEqual(OwnTurnPage.atEnd(named, pager: readBack, listed: base), .read, "the newest lines were dropped")

        var newer = atEnd()
        _ = newer.newer(requestID: "w", threadID: "t")
        XCTAssertEqual(OwnTurnPage.atEnd(named, pager: newer, listed: base), .read, "a page of what is new is on its way")

        var newest = atEnd()
        _ = newest.newest(requestID: "n2", threadID: "t")
        XCTAssertEqual(OwnTurnPage.atEnd(named, pager: newest, listed: base), .read, "the newest page is on its way")
    }

    func testAnOlderPageInFlightDoesNotMatter() {
        var pager = HistoryPager()
        _ = pager.newest(requestID: "n", threadID: "t")
        _ = pager.receive(page("n", cursor: "m-12", more: true, ["m-11", "m-12"]))
        pager.mark = base
        XCTAssertNotNil(pager.older(requestID: "o", threadID: "t"))
        XCTAssertEqual(
            OwnTurnPage.atEnd(named, pager: pager, listed: base),
            .wait(HistoryPager.OwnTurn(base: base, replyID: "m-14")))
    }

    func testAListThatDoesNotMatchTheMarkReadsThePage() {
        var unmarked = atEnd()
        unmarked.mark = nil
        XCTAssertEqual(OwnTurnPage.atEnd(named, pager: unmarked, listed: base), .read, "never read to its end")
        let pager = atEnd()
        XCTAssertEqual(OwnTurnPage.atEnd(named, pager: pager, listed: nil), .read, "the list does not have the thread")
        XCTAssertEqual(OwnTurnPage.atEnd(named, pager: pager, listed: listed(1)), .read, "something no page has read")
        XCTAssertEqual(
            OwnTurnPage.atEnd(named, pager: pager, listed: listed(2)), .read,
            "counted before the end: the two may be the question and someone else's message")
        XCTAssertEqual(OwnTurnPage.atEnd(named, pager: pager, listed: listed(0, epoch: 4)), .read, "a reset or a compaction")
        XCTAssertEqual(OwnTurnPage.atEnd(named, pager: pager, listed: listed(0)), .read, "only the time moved")
    }

    func testASecondTurnBeforeTheListCountedTheFirstReadsThePage() {
        var pager = waiting()
        XCTAssertEqual(OwnTurnPage.atEnd(.init(userID: "m-15", replyID: "m-16"), pager: pager, listed: base), .read)
        // That page starts where the last one ended, so it holds both turns.
        XCTAssertEqual(pager.newer(requestID: "w", threadID: "t", limit: HistoryPager.ownTurnLimit)?.after, "m-12")
        XCTAssertNil(pager.ownTurn)
    }

    // MARK: When the list counts the turn

    func testNothingWaitsWhenThePageWasAskedFor() {
        XCTAssertNil(OwnTurnPage.whenListed(pager: atEnd(), listed: listed(2)))
    }

    func testTheListCountingTheTurnMovesTheCursorAndTheMark() {
        var pager = waiting()
        // Until the list says so, a read still starts before the turn.
        XCTAssertEqual(pager.afterCursor, "m-12")
        XCTAssertEqual(pager.mark, base)

        let counted = listed(2)
        XCTAssertEqual(OwnTurnPage.whenListed(pager: pager, listed: counted), .stored(counted))
        pager.ownTurnListed(as: counted)
        XCTAssertNil(pager.ownTurn)
        XCTAssertEqual(pager.mark, counted, "equal to the list's entry for the turn")
        XCTAssertEqual(pager.asked, counted)
        XCTAssertEqual(pager.newer(requestID: "w", threadID: "t")?.after, "m-14", "the next read starts after the reply")

        // The next connection's list says the same: nothing to read.
        let thread = HistoryCatchUp.Thread(loaded: true, hasLines: true, mark: pager.mark)
        XCTAssertFalse(HistoryCatchUp.reads(thread, listed: counted))
    }

    func testAnOpThatDoesNotMoveTheEntryKeepsWaiting() {
        let pager = waiting()
        XCTAssertEqual(
            OwnTurnPage.whenListed(pager: pager, listed: base),
            .wait(HistoryPager.OwnTurn(base: base, replyID: "m-14")))
    }

    func testAForeignWriteNextToTheTurnReadsThePage() {
        var pager = waiting()
        XCTAssertEqual(OwnTurnPage.whenListed(pager: pager, listed: listed(3)), .read, "the turn and one more message")
        XCTAssertEqual(OwnTurnPage.whenListed(pager: pager, listed: listed(1)), .read, "not the turn's two lines")
        XCTAssertEqual(OwnTurnPage.whenListed(pager: pager, listed: listed(2, epoch: 4)), .read, "another epoch")
        XCTAssertEqual(OwnTurnPage.whenListed(pager: pager, listed: nil), .read)
        // The page is read from the cursor as it was before the turn, so
        // the foreign message is on it.
        let request = pager.newer(requestID: "w", threadID: "t", limit: HistoryPager.ownTurnLimit)
        XCTAssertEqual(request?.after, "m-12")
        XCTAssertNil(pager.ownTurn)
        XCTAssertEqual(pager.mark, base, "never ahead of what the transcript holds")
    }

    func testAForeignWriteAfterTheTurnWasCountedReadsOnTheNextConnection() {
        var pager = waiting()
        pager.ownTurnListed(as: listed(2))
        let thread = HistoryCatchUp.Thread(loaded: true, hasLines: true, mark: pager.mark)
        XCTAssertTrue(HistoryCatchUp.reads(thread, listed: listed(3, at: "2026-01-01T10:06:00Z")))
    }

    func testWithoutTheListsOpTheNextConnectionReads() {
        var pager = waiting()
        pager.connectionLost()
        XCTAssertNil(pager.ownTurn)
        XCTAssertEqual(pager.mark, base, "one turn behind the list: in doubt")
        let thread = HistoryCatchUp.Thread(loaded: true, hasLines: true, mark: pager.mark)
        XCTAssertTrue(HistoryCatchUp.reads(thread, listed: listed(2)))
        XCTAssertEqual(pager.newer(requestID: "w", threadID: "t")?.after, "m-12")
    }

    func testReadingBackOrAMovedMarkEndsTheWait() {
        var readBack = waiting()
        readBack.tailDropped()
        XCTAssertNil(OwnTurnPage.whenListed(pager: readBack, listed: listed(2)), "the end is no longer shown")
        XCTAssertNil(readBack.mark)

        var moved = waiting()
        moved.mark = listed(1)
        XCTAssertEqual(OwnTurnPage.whenListed(pager: moved, listed: listed(2)), .read)

        var replaced = waiting()
        _ = replaced.newest(requestID: "n2", threadID: "t")
        XCTAssertNil(replaced.ownTurn, "the newest page says it all")

        var counted = waiting()
        counted.ownTurnListed(as: listed(2))
        counted.ownTurnListed(as: listed(4))
        XCTAssertEqual(counted.mark, listed(2), "once per turn")
    }

    func testATranscriptReadWhileTheTurnRanAsksForThePage() {
        var pager = HistoryPager()
        let turn = OwnTurnPage.Turn(userID: "u1", replyID: "a1", readMidTurn: true)
        XCTAssertEqual(OwnTurnPage.atEnd(turn, pager: pager, listed: nil), .read)
        pager.mark = HistoryMark(epoch: 1, messageCount: 4, lastActivityAt: nil)
        XCTAssertEqual(OwnTurnPage.atEnd(turn, pager: pager, listed: pager.mark), .read)
    }
}
