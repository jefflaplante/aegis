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

    // MARK: Turns one after another

    private let second = OwnTurnPage.Turn(userID: "m-15", replyID: "m-16")
    private let third = OwnTurnPage.Turn(userID: "m-17", replyID: "m-18")

    /// A turn ends: the pager as the app leaves it, and whether the page
    /// was asked for (`AppModel.ownTurnEnded(streamed:)`).
    @discardableResult
    private func end(
        _ turn: OwnTurnPage.Turn, in pager: inout HistoryPager, listed: HistoryMark, request: String = "w"
    ) -> ThreadHistoryOut? {
        if case .wait(let waiting) = OwnTurnPage.atEnd(turn, pager: pager, listed: listed) {
            pager.ownTurnAwaitsList(waiting)
            return nil
        }
        pager.ownTurnRead(OwnTurnPage.readAtEnd(named: turn.named, pager: pager, listed: listed))
        let asked = pager.newer(requestID: request, threadID: "t", limit: HistoryPager.ownTurnLimit)
        if asked != nil { pager.asked = listed }
        return asked
    }

    /// The list's op arrived (`AppModel.ownTurnListed`): true when a page
    /// is asked for. `newest`: the newest stored id the transcript holds.
    @discardableResult
    private func list(
        _ listed: HistoryMark, in pager: inout HistoryPager, request: String = "w", newest: String? = nil
    ) -> Bool {
        let read: Bool
        switch OwnTurnPage.whenListed(pager: pager, listed: listed) {
        case .stored(let mark):
            pager.ownTurnListed(as: mark)
            read = false
        case .wait: read = false
        case .read: read = true
        case nil:
            read = pager.readTurns != nil ? pager.readTurnsListed(as: listed, newest: newest) : listed != pager.asked
        }
        if read, pager.newer(requestID: request, threadID: "t", limit: HistoryPager.ownTurnLimit) != nil {
            pager.asked = listed
        }
        return read
    }

    /// A page of what was written since arrived and reached the end
    /// (`AppModel.historyReadToEnd`).
    private func land(_ request: String, cursor: String, _ ids: [String], in pager: inout HistoryPager) {
        XCTAssertEqual(pager.receive(page(request, cursor: cursor, ids)), .append(ids.map {
            HistoryMessage(id: $0, role: "assistant", content: "text of \($0)")
        }, again: false))
        pager.mark = pager.asked
    }

    private func reads(_ pager: HistoryPager, listed: HistoryMark) -> Bool {
        HistoryCatchUp.reads(.init(loaded: true, hasLines: true, mark: pager.mark), listed: listed)
    }

    func testTwoTurnsWithTheListsOpBetweenThemAskForNoPage() {
        var pager = atEnd()
        XCTAssertNil(end(named, in: &pager, listed: base))
        XCTAssertFalse(list(listed(2), in: &pager))
        XCTAssertEqual(pager.mark, listed(2))

        XCTAssertNil(end(second, in: &pager, listed: listed(2)), "the skip is back for the next turn")
        XCTAssertEqual(pager.ownTurn, HistoryPager.OwnTurn(base: listed(2), replyID: "m-16"))
        XCTAssertFalse(list(listed(4), in: &pager))
        XCTAssertNil(pager.ownTurn)
        XCTAssertEqual(pager.mark, listed(4))
        XCTAssertEqual(pager.afterCursor, "m-16")
        XCTAssertFalse(reads(pager, listed: listed(4)))
    }

    func testTheFirstTurnsOpArrivingWhileTheSecondRunsIsCountedAtItsEnd() {
        // The op came while the second turn ran and nobody looked at it:
        // the entry counts the first turn when the second ends.
        var pager = waiting()
        XCTAssertNil(end(second, in: &pager, listed: listed(2)), "no page for the second either")
        XCTAssertEqual(pager.ownTurn, HistoryPager.OwnTurn(base: base, replyID: "m-16", turns: 2))
        // Nothing moved yet: a read still starts before both turns.
        XCTAssertEqual(pager.afterCursor, "m-12")
        XCTAssertEqual(pager.mark, base)

        // One op: both turns and nothing else.
        XCTAssertEqual(OwnTurnPage.whenListed(pager: pager, listed: listed(4)), .stored(listed(4)))
        XCTAssertFalse(list(listed(4), in: &pager))
        XCTAssertNil(pager.ownTurn)
        XCTAssertEqual(pager.mark, listed(4))
        XCTAssertEqual(pager.afterCursor, "m-16")
        XCTAssertFalse(reads(pager, listed: listed(4)))

        // The gateway says the end again when the runner lets go: the same
        // entry, and nothing is asked for.
        XCTAssertFalse(list(listed(4), in: &pager))
        XCTAssertTrue(pager.pending.isEmpty)

        // And a third turn goes without its page again.
        XCTAssertNil(end(third, in: &pager, listed: listed(4)))
        XCTAssertEqual(pager.ownTurn, HistoryPager.OwnTurn(base: listed(4), replyID: "m-18"))
    }

    func testThreeTurnsWithTheListsOpBetweenThemAskForNoPage() {
        var pager = atEnd()
        let turns = [named, second, third]
        for (index, turn) in turns.enumerated() {
            let before = listed(2 * index, at: "2026-01-01T10:0\(index):00Z")
            let after = listed(2 * index + 2, at: "2026-01-01T10:0\(index + 1):00Z")
            if index == 0 { pager.mark = before; pager.asked = before }
            XCTAssertNil(end(turn, in: &pager, listed: before), "turn \(index + 1)")
            XCTAssertEqual(pager.ownTurn?.turns, 1)
            XCTAssertFalse(list(after, in: &pager))
            XCTAssertEqual(pager.mark, after)
            XCTAssertEqual(pager.afterCursor, turn.replyID)
        }
    }

    func testThreeTurnsEachCountedWhileTheNextRanAskForNoPage() {
        var pager = waiting()
        XCTAssertNil(end(second, in: &pager, listed: listed(2)))
        XCTAssertNil(end(third, in: &pager, listed: listed(4)))
        XCTAssertEqual(pager.ownTurn, HistoryPager.OwnTurn(base: base, replyID: "m-18", turns: 3))
        XCTAssertEqual(pager.mark, base, "still before the first turn")
        XCTAssertEqual(pager.afterCursor, "m-12")
        XCTAssertFalse(list(listed(6), in: &pager))
        XCTAssertNil(pager.ownTurn)
        XCTAssertEqual(pager.mark, listed(6))
        XCTAssertEqual(pager.afterCursor, "m-18")
        XCTAssertFalse(reads(pager, listed: listed(6)))
    }

    // Ops that lag behind the stream: not the order the counting relies
    // on, so nothing is settled by a count and the page is read.

    func testASecondTurnEndingBeforeTheListCountedTheFirstReadsThePage() {
        // In order, the second turn's start brings the first one's count.
        var pager = waiting()
        XCTAssertEqual(OwnTurnPage.atEnd(second, pager: pager, listed: base), .read)
        XCTAssertEqual(end(second, in: &pager, listed: base)?.after, "m-12", "the page holds both turns")
        XCTAssertNil(pager.ownTurn)
        XCTAssertEqual(pager.mark, base)
    }

    func testThreeTurnsWithEveryOpLateReadThePage() {
        var pager = waiting()
        XCTAssertEqual(end(second, in: &pager, listed: base)?.after, "m-12")
        land("w", cursor: "m-16", ["m-13", "m-14", "m-15", "m-16"], in: &pager)
        XCTAssertEqual(OwnTurnPage.atEnd(third, pager: pager, listed: base), .read)
        XCTAssertEqual(end(third, in: &pager, listed: base, request: "w2")?.after, "m-16")
        XCTAssertNil(pager.ownTurn)
    }

    func testThreeTurnsWithEachOpArrivingAfterTheNextTurnEndedReadThePage() {
        var pager = waiting()
        XCTAssertNil(end(second, in: &pager, listed: listed(2)))
        // The third ends and the entry does not count the second yet.
        XCTAssertEqual(OwnTurnPage.atEnd(third, pager: pager, listed: listed(2)), .read)
        XCTAssertEqual(end(third, in: &pager, listed: listed(2))?.after, "m-12", "from before the first turn")
        XCTAssertNil(pager.ownTurn)
        XCTAssertEqual(pager.mark, base)
    }

    func testAnOpThatCountsOnlySomeOfTheTurnsThatWaitReadsThePage() {
        var two = waiting()
        end(second, in: &two, listed: listed(2))
        XCTAssertEqual(OwnTurnPage.whenListed(pager: two, listed: listed(2)), .read, "one of two")
        XCTAssertTrue(list(listed(2), in: &two))
        XCTAssertNil(two.ownTurn)
        XCTAssertEqual(two.mark, base, "never ahead of what the transcript holds")
        XCTAssertEqual(two.pending.count, 1)

        var three = waiting()
        end(second, in: &three, listed: listed(2))
        end(third, in: &three, listed: listed(4))
        XCTAssertEqual(OwnTurnPage.whenListed(pager: three, listed: listed(2)), .read, "one of three")
        XCTAssertEqual(OwnTurnPage.whenListed(pager: three, listed: listed(4)), .read, "two of three")
        XCTAssertEqual(three.newer(requestID: "w", threadID: "t", limit: HistoryPager.ownTurnLimit)?.after, "m-12")
    }

    func testAnotherWritersTurnBetweenTwoTurnsWithLaggingOpsReadsThePage() {
        // The first turn, two messages of another writer, the second turn,
        // and the ops only then: two, four and six more. Four would be
        // two turns of this device, and is the first turn and the other
        // writer's two.
        var pager = waiting()
        XCTAssertEqual(end(second, in: &pager, listed: base)?.after, "m-12", "the page is asked for at the end")
        XCTAssertNil(pager.ownTurn)
        land("w", cursor: "m-18", ["m-13", "m-14", "x-1", "x-2", "m-17", "m-18"], in: &pager)
        XCTAssertEqual(pager.mark, base)
        // No count moves the mark past what the list said when the page
        // was asked for; each asks again.
        XCTAssertTrue(list(listed(2), in: &pager, request: "w2"))
        XCTAssertEqual(pager.mark, base)
        land("w2", cursor: "m-18", [], in: &pager)
        XCTAssertTrue(list(listed(4), in: &pager, request: "w3"))
        land("w3", cursor: "m-18", [], in: &pager)
        XCTAssertTrue(list(listed(6), in: &pager, request: "w4"))
        land("w4", cursor: "m-18", [], in: &pager)
        XCTAssertEqual(pager.mark, listed(6), "from a page, not from a count")

        // The first turn's op came in order, while the second ran, and
        // the others lag: one of two is not waited on.
        var mixed = waiting()
        XCTAssertNil(end(second, in: &mixed, listed: listed(2)))
        XCTAssertTrue(list(listed(2), in: &mixed), "an op that leaves the entry short of both turns")
        XCTAssertNil(mixed.ownTurn)
        XCTAssertEqual(mixed.mark, base)
    }

    func testAnotherWriterBetweenTwoTurnsReadsThePage() {
        // In order, the second turn's start brings the count before its
        // question: the first turn and the other writer's message.
        var early = waiting()
        XCTAssertEqual(OwnTurnPage.atEnd(second, pager: early, listed: listed(3)), .read)
        XCTAssertEqual(end(second, in: &early, listed: listed(3))?.after, "m-12")
        XCTAssertNil(early.ownTurn)
        XCTAssertNil(early.readTurns, "what the list counted cannot be told")

        // Two more than the first turn wrote when the second ends: its
        // question and someone else's message, or another writer's turn.
        XCTAssertEqual(OwnTurnPage.atEnd(second, pager: waiting(), listed: listed(4)), .read)

        // Written while the second turn ran: five more at its end's op.
        var during = waiting()
        end(second, in: &during, listed: listed(2))
        XCTAssertEqual(OwnTurnPage.whenListed(pager: during, listed: listed(5)), .read)
        XCTAssertTrue(list(listed(5), in: &during))
        XCTAssertNil(during.ownTurn)
        XCTAssertEqual(during.mark, base, "never ahead of what the transcript holds")
        // The page starts before the first turn, so the message is on it.
        XCTAssertEqual(during.pending.count, 1)
        XCTAssertEqual(during.afterCursor, "m-12")
    }

    func testAnotherWriterAmongThreeTurnsReadsThePage() {
        // Two turns, another writer's two messages, a third turn: the
        // entry passes through six more, which three turns of this device
        // would be, before the third is counted at eight.
        var pager = waiting()
        XCTAssertNil(end(second, in: &pager, listed: listed(2)))
        XCTAssertEqual(OwnTurnPage.atEnd(third, pager: pager, listed: listed(6)), .read, "more than the two turns before")
        XCTAssertEqual(end(third, in: &pager, listed: listed(6))?.after, "m-12")
        XCTAssertNil(pager.ownTurn)
        XCTAssertNil(pager.readTurns)
        XCTAssertEqual(pager.mark, base)

        // One message of another writer while the third ran.
        var during = waiting()
        end(second, in: &during, listed: listed(2))
        end(third, in: &during, listed: listed(4))
        XCTAssertTrue(list(listed(7), in: &during), "six of this device and one of another")
        XCTAssertEqual(during.mark, base)

        var more = waiting()
        end(second, in: &more, listed: listed(2))
        end(third, in: &more, listed: listed(4))
        XCTAssertEqual(OwnTurnPage.whenListed(pager: more, listed: listed(8)), .read, "another device's whole turn")
        XCTAssertEqual(OwnTurnPage.whenListed(pager: more, listed: listed(6, epoch: 4)), .read, "another epoch")
        XCTAssertEqual(OwnTurnPage.whenListed(pager: more, listed: listed(0)), .read, "only the time moved")
        XCTAssertEqual(OwnTurnPage.whenListed(pager: more, listed: listed(-2)), .read, "fewer messages")
    }

    func testAMarkMovedWhileTurnsWaitReadsThePage() {
        var pager = waiting()
        pager.mark = listed(2)
        XCTAssertEqual(OwnTurnPage.atEnd(second, pager: pager, listed: listed(2)), .read)
        XCTAssertEqual(OwnTurnPage.readAtEnd(named: true, pager: pager, listed: listed(2))?.turns, 1, "only this turn")
    }

    // MARK: Turns whose page was read

    /// A turn that has to read its page: a frame went missing.
    private func gapped(_ turn: OwnTurnPage.Turn) -> OwnTurnPage.Turn {
        var turn = turn
        turn.gap = true
        return turn
    }

    /// The first turn's page was read and has landed; the list has yet to
    /// count it.
    private func readAndLanded() -> HistoryPager {
        var pager = atEnd()
        XCTAssertEqual(end(gapped(named), in: &pager, listed: base)?.after, "m-12")
        XCTAssertEqual(pager.readTurns, HistoryPager.ReadTurns(base: base, turns: 1, named: true))
        land("w", cursor: "m-14", ["m-13", "m-14"], in: &pager)
        XCTAssertEqual(pager.mark, base)
        return pager
    }

    func testAPageReadBeforeTheListCountedTheTurnDoesNotLeaveTheMarkBehind() {
        var pager = readAndLanded()
        XCTAssertFalse(list(listed(2), in: &pager))
        XCTAssertEqual(pager.mark, listed(2))
        XCTAssertNil(pager.readTurns)
        XCTAssertTrue(pager.pending.isEmpty)
        // The same entry again (the runner letting go) costs nothing.
        XCTAssertFalse(list(listed(2), in: &pager))
        XCTAssertTrue(pager.pending.isEmpty)
        // The next change is someone else's: it is read, and the mark
        // waits for that page.
        XCTAssertTrue(list(listed(3), in: &pager, request: "w2"))
        XCTAssertEqual(pager.mark, listed(2))
        XCTAssertTrue(reads(pager, listed: listed(3)))
        land("w2", cursor: "x-1", ["x-1"], in: &pager)
        XCTAssertEqual(pager.mark, listed(3))
    }

    func testAnOpThatLeavesTheEntryAsItWasKeepsTheTurnWaiting() {
        var pager = readAndLanded()
        XCTAssertFalse(pager.readTurnsListed(as: base))
        XCTAssertEqual(pager.readTurns, HistoryPager.ReadTurns(base: base, turns: 1, named: true))
        XCTAssertFalse(list(base, in: &pager))
        XCTAssertTrue(pager.pending.isEmpty)
        XCTAssertFalse(list(listed(2), in: &pager))
        XCTAssertEqual(pager.mark, listed(2))
    }

    func testTheOpArrivingBeforeThePageMarksItWhenItLands() {
        var pager = atEnd()
        end(gapped(named), in: &pager, listed: base)
        XCTAssertFalse(list(listed(2), in: &pager))
        XCTAssertEqual(pager.mark, base)
        land("w", cursor: "m-14", ["m-13", "m-14"], in: &pager)
        XCTAssertEqual(pager.mark, listed(2))
    }

    func testAnotherWritersOpArrivingFirstDoesNotMoveTheMarkWithoutAPage() {
        // The turn's page was read; another writer's turn ended next and
        // its op, counting both, is the first to arrive.
        for other in [1, 2, 5] {
            var pager = readAndLanded()
            let counted = listed(2 + other)
            XCTAssertTrue(pager.readTurnsListed(as: counted), "\(other) of another writer: read what was missed")
            XCTAssertEqual(pager.mark, base, "not moved by the count")
            XCTAssertEqual(pager.asked, base)
            XCTAssertNil(pager.readTurns)
            XCTAssertTrue(reads(pager, listed: counted))

            // The caller reads; the mark is that page's.
            var read = readAndLanded()
            XCTAssertTrue(list(counted, in: &read, request: "w2"))
            XCTAssertEqual(read.pending.count, 1)
            XCTAssertEqual(read.mark, base)
            land("w2", cursor: "x-9", ["x-9"], in: &read)
            XCTAssertEqual(read.mark, counted)
        }

        // The same while the turn's own page is still on its way: it is
        // not marked with that entry.
        var loading = atEnd()
        end(gapped(named), in: &loading, listed: base)
        XCTAssertTrue(loading.readTurnsListed(as: listed(4)))
        XCTAssertEqual(loading.asked, base)

        // Another epoch, or the thread gone from the list.
        var reset = readAndLanded()
        XCTAssertTrue(reset.readTurnsListed(as: listed(2, epoch: 4)))
        XCTAssertEqual(reset.mark, base)
        var gone = readAndLanded()
        XCTAssertTrue(gone.readTurnsListed(as: nil))
        XCTAssertEqual(gone.mark, base)
    }

    func testATurnAfterOneWhosePageWasReadAndIsNotCountedYetReadsItsPage() {
        // What the first stored is only known from its page; the list has
        // not said. The second does not wait on a count it cannot trust.
        var pager = readAndLanded()
        XCTAssertEqual(OwnTurnPage.atEnd(second, pager: pager, listed: base), .read)
        XCTAssertEqual(end(second, in: &pager, listed: base, request: "w2")?.after, "m-14")
        XCTAssertEqual(pager.readTurns, HistoryPager.ReadTurns(base: base, turns: 2, named: true))
        land("w2", cursor: "m-16", ["m-15", "m-16"], in: &pager)

        // One of the two is not what waits: read, the mark stays.
        var one = pager
        XCTAssertTrue(list(listed(2), in: &one, request: "w3"))
        XCTAssertEqual(one.mark, base)
        XCTAssertNil(one.readTurns)

        // Both: the mark follows, and the skip is back.
        XCTAssertFalse(list(listed(4), in: &pager))
        XCTAssertEqual(pager.mark, listed(4))
        XCTAssertNil(pager.readTurns)
        XCTAssertNil(end(third, in: &pager, listed: listed(4)), "no page for the third")
    }

    func testAnOpThatCameWhileTheNextTurnRanIsCountedAtThatTurnsEnd() {
        // The first turn read its page; its op came while the second ran
        // and nobody looked at it.
        var pager = readAndLanded()
        XCTAssertEqual(end(second, in: &pager, listed: listed(2), request: "w2")?.after, "m-14", "the mark is behind: the page")
        XCTAssertEqual(pager.readTurns, HistoryPager.ReadTurns(base: listed(2), turns: 1, named: true))
        land("w2", cursor: "m-16", ["m-15", "m-16"], in: &pager)
        XCTAssertEqual(pager.mark, listed(2))
        XCTAssertFalse(list(listed(4), in: &pager))
        XCTAssertEqual(pager.mark, listed(4), "level with the list again")
        XCTAssertNil(end(third, in: &pager, listed: listed(4)))
    }

    func testATurnThatMustReadWhileAnotherWaitsCountsBoth() {
        var pager = waiting()
        XCTAssertEqual(end(gapped(second), in: &pager, listed: listed(2))?.after, "m-12", "the page holds both turns")
        XCTAssertNil(pager.ownTurn)
        XCTAssertEqual(pager.readTurns, HistoryPager.ReadTurns(base: listed(2), turns: 1, named: true))
        land("w", cursor: "m-16", ["m-13", "m-14", "m-15", "m-16"], in: &pager)
        XCTAssertEqual(pager.mark, listed(2))
        XCTAssertFalse(list(listed(4), in: &pager))
        XCTAssertEqual(pager.mark, listed(4))
        XCTAssertNil(pager.readTurns)
    }

    func testAnotherWriterNextToTurnsWhosePageWasReadIsRead() {
        var pager = waiting()
        end(gapped(second), in: &pager, listed: listed(2))
        land("w", cursor: "m-16", ["m-13", "m-14", "m-15", "m-16"], in: &pager)
        XCTAssertTrue(list(listed(5), in: &pager, request: "w2"), "the second turn and one more message")
        XCTAssertNil(pager.readTurns)
        XCTAssertEqual(pager.mark, listed(2))
        land("w2", cursor: "x-1", ["x-1"], in: &pager)
        XCTAssertEqual(pager.mark, listed(5))
        XCTAssertNil(end(third, in: &pager, listed: listed(5)), "read to its end at this entry")
    }

    func testTurnsTheGatewayDidNotNameAreCountedByTheFirstChangeOnly() {
        var pager = atEnd()
        let unnamed = OwnTurnPage.Turn(userID: nil, replyID: nil)
        end(unnamed, in: &pager, listed: base)
        XCTAssertEqual(pager.readTurns, HistoryPager.ReadTurns(base: base, turns: 1, named: false))
        land("w", cursor: "m-14", ["m-13", "m-14"], in: &pager)
        end(unnamed, in: &pager, listed: base, request: "w2")
        XCTAssertEqual(pager.readTurns, HistoryPager.ReadTurns(base: base, turns: 2, named: false))
        land("w2", cursor: "m-16", ["m-15", "m-16"], in: &pager)
        XCTAssertFalse(list(base, in: &pager), "an op that changes nothing")
        XCTAssertNotNil(pager.readTurns)
        XCTAssertFalse(list(listed(3), in: &pager), "how many rows they stored is not known")
        XCTAssertEqual(pager.mark, listed(3))
        XCTAssertNil(pager.readTurns)
        XCTAssertTrue(list(listed(5), in: &pager, request: "w3"), "a later change is read")
        XCTAssertEqual(pager.mark, listed(3))

        // And a list that moved since the mark says nothing about them.
        var moved = atEnd()
        end(unnamed, in: &moved, listed: base)
        land("w", cursor: "m-14", ["m-13", "m-14"], in: &moved)
        XCTAssertNil(OwnTurnPage.readAtEnd(named: false, pager: moved, listed: listed(2)))
        XCTAssertNil(OwnTurnPage.readAtEnd(named: true, pager: atEnd(), listed: listed(2)), "no turn waited")
        XCTAssertNil(OwnTurnPage.readAtEnd(named: true, pager: HistoryPager(), listed: base), "never read to its end")
    }

    func testNothingWaitsOnceTheTranscriptStartsOverOrLosesItsEnd() {
        var newest = readAndLanded()
        XCTAssertNotNil(newest.newest(requestID: "n2", threadID: "t"))
        XCTAssertNil(newest.readTurns)

        var reset = atEnd()
        end(gapped(named), in: &reset, listed: base)
        var answer = page("w", cursor: "m-14", ["m-13", "m-14"])
        answer.reset = true
        XCTAssertNotNil(reset.receive(answer))
        XCTAssertNil(reset.readTurns)

        var readBack = readAndLanded()
        readBack.tailDropped()
        XCTAssertNil(readBack.readTurns)

        var lost = readAndLanded()
        lost.connectionLost()
        XCTAssertNil(lost.readTurns)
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

    // MARK: A list that names its newest message

    /// `base` from a gateway that names the newest stored message.
    private var namedBase: HistoryMark {
        var mark = base
        mark.lastMessageID = "m-12"
        return mark
    }

    /// The entry `more` messages past the base, naming `id` as its newest.
    private func listed(_ more: Int, newest id: String?, epoch: Int64 = 3) -> HistoryMark {
        var mark = listed(more, epoch: epoch)
        mark.lastMessageID = id
        return mark
    }

    /// A transcript read to its end at an entry that names its newest.
    private func atNamedEnd() -> HistoryPager {
        var pager = atEnd()
        pager.asked = namedBase
        pager.mark = namedBase
        return pager
    }

    /// A pager whose turn waits for a list that names its newest message.
    private func waitingForNewest() -> HistoryPager {
        var pager = atNamedEnd()
        XCTAssertNil(end(named, in: &pager, listed: namedBase))
        XCTAssertEqual(pager.ownTurn, HistoryPager.OwnTurn(base: namedBase, replyID: "m-14"))
        return pager
    }

    func testTheReplyAsTheListsNewestWithTheTurnsCountSettlesTheTurn() {
        var pager = waitingForNewest()
        let counted = listed(2, newest: "m-14")
        XCTAssertEqual(OwnTurnPage.whenListed(pager: pager, listed: counted), .stored(counted))
        XCTAssertFalse(list(counted, in: &pager))
        XCTAssertNil(pager.ownTurn)
        XCTAssertEqual(pager.mark, counted)
        XCTAssertEqual(pager.mark?.lastMessageID, "m-14", "the mark keeps the id")
        XCTAssertEqual(pager.afterCursor, "m-14")
        XCTAssertFalse(reads(pager, listed: counted))
        // The next turn goes without its page from there.
        XCTAssertNil(end(second, in: &pager, listed: counted))
        XCTAssertEqual(pager.ownTurn, HistoryPager.OwnTurn(base: counted, replyID: "m-16"))
    }

    func testAnEntryThatHasNotMovedStillWaits() {
        let pager = waitingForNewest()
        XCTAssertEqual(
            OwnTurnPage.whenListed(pager: pager, listed: namedBase),
            .wait(HistoryPager.OwnTurn(base: namedBase, replyID: "m-14")))
        // The same count and time with another newest message is not the
        // entry that waits.
        var other = namedBase
        other.lastMessageID = "x-1"
        XCTAssertEqual(OwnTurnPage.whenListed(pager: pager, listed: other), .read)
    }

    func testAnotherNewestMessageReadsThePageWhateverTheCount() {
        var pager = waitingForNewest()
        XCTAssertEqual(
            OwnTurnPage.whenListed(pager: pager, listed: listed(2, newest: "x-2")), .read,
            "the count of the turn, and the newest is someone else's")
        XCTAssertEqual(
            OwnTurnPage.whenListed(pager: pager, listed: listed(2, newest: "m-13")), .read,
            "the count of the turn, and the newest is not its reply")
        XCTAssertEqual(OwnTurnPage.whenListed(pager: pager, listed: listed(3, newest: "x-1")), .read)
        XCTAssertEqual(
            OwnTurnPage.whenListed(pager: pager, listed: listed(2, newest: "m-14", epoch: 4)), .read, "another epoch")
        // Read from the cursor as it was before the turn; nothing moved.
        XCTAssertTrue(list(listed(2, newest: "x-2"), in: &pager))
        XCTAssertNil(pager.ownTurn)
        XCTAssertEqual(pager.mark, namedBase)
        XCTAssertEqual(pager.pending.count, 1)
        var again = waitingForNewest()
        XCTAssertEqual(again.newer(requestID: "w", threadID: "t", limit: HistoryPager.ownTurnLimit)?.after, "m-12")
    }

    func testTheReplyAsTheNewestIsNotEnoughWithoutTheCount() {
        // Someone else's message stored before the question: the reply is
        // still the newest, and only the count shows the other one.
        let pager = waitingForNewest()
        XCTAssertEqual(OwnTurnPage.whenListed(pager: pager, listed: listed(3, newest: "m-14")), .read)
        XCTAssertEqual(OwnTurnPage.whenListed(pager: pager, listed: listed(4, newest: "m-14")), .read)
        XCTAssertEqual(OwnTurnPage.whenListed(pager: pager, listed: listed(1, newest: "m-14")), .read)
    }

    func testTurnsOneAfterAnotherAreSettledByTheLastReplyAndTheCountOfAll() {
        var pager = waitingForNewest()
        XCTAssertNil(end(second, in: &pager, listed: listed(2, newest: "m-14")), "the first was counted meanwhile")
        XCTAssertEqual(pager.ownTurn, HistoryPager.OwnTurn(base: namedBase, replyID: "m-16", turns: 2))
        XCTAssertEqual(pager.afterCursor, "m-12")

        // Another writer between the two leaves the last reply the newest:
        // six more, not four.
        XCTAssertEqual(OwnTurnPage.whenListed(pager: pager, listed: listed(6, newest: "m-16")), .read)
        XCTAssertEqual(OwnTurnPage.whenListed(pager: pager, listed: listed(5, newest: "m-16")), .read)
        // The first turn's reply as the newest is not the last one's.
        XCTAssertEqual(OwnTurnPage.whenListed(pager: pager, listed: listed(4, newest: "m-14")), .read)
        XCTAssertEqual(OwnTurnPage.whenListed(pager: pager, listed: listed(2, newest: "m-14")), .read, "one of two")

        let both = listed(4, newest: "m-16")
        XCTAssertEqual(OwnTurnPage.whenListed(pager: pager, listed: both), .stored(both))
        XCTAssertFalse(list(both, in: &pager))
        XCTAssertEqual(pager.mark, both)
        XCTAssertEqual(pager.afterCursor, "m-16")

        XCTAssertNil(end(third, in: &pager, listed: both))
        XCTAssertFalse(list(listed(6, newest: "m-18"), in: &pager))
        XCTAssertEqual(pager.mark, listed(6, newest: "m-18"))
    }

    func testAnOpOutOfOrderWhoseCountMatchesAndWhoseNewestDoesNotReadsThePage() {
        // The first turn, two messages of another writer, the second turn:
        // two, four and six more. The op with four, arriving after the
        // second turn's end, has the count of both turns of this device;
        // its newest message is the other writer's.
        var pager = waitingForNewest()
        XCTAssertNil(end(second, in: &pager, listed: listed(2, newest: "m-14")))
        let stale = listed(4, newest: "x-2")
        XCTAssertEqual(OwnTurnPage.whenListed(pager: pager, listed: stale), .read)
        XCTAssertTrue(list(stale, in: &pager))
        XCTAssertNil(pager.ownTurn)
        XCTAssertEqual(pager.mark, namedBase, "never ahead of what the transcript holds")
        XCTAssertEqual(pager.afterCursor, "m-12")

        // The same op by the count alone (a gateway that names no newest
        // message) is what cannot be told apart.
        var counting = waiting()
        XCTAssertNil(end(second, in: &counting, listed: listed(2)))
        XCTAssertEqual(OwnTurnPage.whenListed(pager: counting, listed: listed(4)), .stored(listed(4)))
    }

    func testTheEntryAtTheNextTurnsEndMustNameTheReplyBefore() {
        // Two more than the base when the second turn ends, as the first
        // turn would count, with another newest message.
        var pager = waitingForNewest()
        XCTAssertEqual(OwnTurnPage.atEnd(second, pager: pager, listed: listed(2, newest: "x-2")), .read)
        XCTAssertEqual(end(second, in: &pager, listed: listed(2, newest: "x-2"))?.after, "m-12")
        XCTAssertNil(pager.ownTurn)
        XCTAssertNil(pager.readTurns, "what the list counted cannot be told")
    }

    func testAnEntryThatStopsNamingItsNewestReadsThePage() {
        let pager = waitingForNewest()
        XCTAssertEqual(OwnTurnPage.whenListed(pager: pager, listed: listed(2)), .read)
        XCTAssertEqual(OwnTurnPage.atEnd(second, pager: pager, listed: listed(2)), .read)
    }

    func testABaseThatNamedNoneIsSettledByAnEntryThatNamesTheReply() {
        // A thread without a message names none; its first turn's entry
        // names the reply.
        let pager = waiting()
        let counted = listed(2, newest: "m-14")
        XCTAssertEqual(OwnTurnPage.whenListed(pager: pager, listed: counted), .stored(counted))
        XCTAssertEqual(OwnTurnPage.whenListed(pager: pager, listed: listed(2, newest: "x-2")), .read)
    }

    /// A turn whose page was read at an entry that names its newest; the
    /// page has landed unless `landed` is false.
    private func readAtNamedEnd(_ turn: OwnTurnPage.Turn, landed: Bool = true) -> HistoryPager {
        var pager = atNamedEnd()
        XCTAssertEqual(end(turn, in: &pager, listed: namedBase)?.after, "m-12")
        if landed { land("w", cursor: "m-14", ["m-13", "m-14"], in: &pager) }
        XCTAssertEqual(pager.mark, namedBase)
        return pager
    }

    func testAPageReadTurnsMarkMovesOnlyToAnEntryWhoseNewestIsHeld() {
        let counted = listed(2, newest: "m-14")
        var pager = readAtNamedEnd(gapped(named))
        XCTAssertFalse(list(counted, in: &pager, newest: "m-14"))
        XCTAssertEqual(pager.mark, counted)
        XCTAssertTrue(pager.pending.isEmpty)

        // The count of the turn with someone else's message as the newest.
        var other = readAtNamedEnd(gapped(named))
        XCTAssertTrue(other.readTurnsListed(as: listed(2, newest: "x-2"), newest: "m-14"))
        XCTAssertEqual(other.mark, namedBase)
        XCTAssertEqual(other.asked, namedBase)
        XCTAssertNil(other.readTurns)
        // The caller reads, and the mark is that page's.
        var read = readAtNamedEnd(gapped(named))
        XCTAssertTrue(list(listed(2, newest: "x-2"), in: &read, request: "w2", newest: "m-14"))
        land("w2", cursor: "x-2", ["x-2"], in: &read)
        XCTAssertEqual(read.mark, listed(2, newest: "x-2"))

        // The reply as the newest with another count: the count still
        // decides for turns the gateway named.
        var more = readAtNamedEnd(gapped(named))
        XCTAssertTrue(more.readTurnsListed(as: listed(3, newest: "m-14"), newest: "m-14"))
        XCTAssertEqual(more.mark, namedBase)

        // An id nobody says is held.
        var unknown = readAtNamedEnd(gapped(named))
        XCTAssertTrue(unknown.readTurnsListed(as: counted))
        XCTAssertEqual(unknown.mark, namedBase)

        // The entry stops naming its newest.
        var silent = readAtNamedEnd(gapped(named))
        XCTAssertTrue(silent.readTurnsListed(as: listed(2), newest: "m-14"))
        XCTAssertEqual(silent.mark, namedBase)
    }

    func testAPageStillOnItsWayIsMarkedWithTheEntryWhenTheReplyIsHeld() {
        // The frames named the reply, so it is held before the page lands.
        var pager = readAtNamedEnd(gapped(named), landed: false)
        let counted = listed(2, newest: "m-14")
        XCTAssertFalse(list(counted, in: &pager, newest: "m-14"))
        XCTAssertEqual(pager.mark, namedBase)
        land("w", cursor: "m-14", ["m-13", "m-14"], in: &pager)
        XCTAssertEqual(pager.mark, counted)
    }

    func testTurnsTheGatewayDidNotNameMoveTheMarkOnlyToAnEntryWhoseNewestIsHeld() {
        let unnamed = OwnTurnPage.Turn(userID: nil, replyID: nil)
        var pager = readAtNamedEnd(unnamed)
        XCTAssertEqual(pager.readTurns, HistoryPager.ReadTurns(base: namedBase, turns: 1, named: false))
        XCTAssertFalse(list(listed(3, newest: "m-14"), in: &pager, newest: "m-14"), "the first change, as before")
        XCTAssertEqual(pager.mark, listed(3, newest: "m-14"))

        var other = readAtNamedEnd(unnamed)
        XCTAssertTrue(list(listed(3, newest: "x-1"), in: &other, request: "w2", newest: "m-14"))
        XCTAssertEqual(other.mark, namedBase)
        XCTAssertEqual(other.pending.count, 1)

        // Its page still on its way: the reply's id is not held yet, so
        // the entry is not taken and what was written since is asked for
        // again when the page lands.
        var loading = readAtNamedEnd(unnamed, landed: false)
        XCTAssertTrue(loading.readTurnsListed(as: listed(3, newest: "m-14"), newest: "m-12"))
        XCTAssertEqual(loading.asked, namedBase)
        XCTAssertNil(loading.readTurns)
    }

    // MARK: The entry at a turn's end has another time

    /// The gateway's op at a turn's start: the messages of `mark`, and the
    /// time the start moved the session to.
    private func started(from mark: HistoryMark, at: String = "2026-01-01T10:09:30Z") -> HistoryMark {
        HistoryMark(epoch: mark.epoch, messageCount: mark.messageCount, lastActivityAt: at, lastMessageID: mark.lastMessageID)
    }

    /// A transcript read to its end at an entry that names its newest
    /// message.
    private func readToNamedEnd() -> (HistoryPager, HistoryMark) {
        let mark = HistoryMark(epoch: 3, messageCount: 12, lastActivityAt: "2026-01-01T10:02:09Z", lastMessageID: "m-12")
        var pager = atEnd()
        pager.asked = mark
        pager.mark = mark
        return (pager, mark)
    }

    func testTheSameMessagesAtAnotherTimeAreTheSameEntryWhenTheNewestIsNamed() {
        let (_, mark) = readToNamedEnd()
        XCTAssertTrue(started(from: mark).sameMessages(as: mark))
        XCTAssertTrue(mark.sameMessages(as: mark))
        var other = started(from: mark)
        other.messageCount += 1
        XCTAssertFalse(other.sameMessages(as: mark), "one more message")
        other = started(from: mark)
        other.lastMessageID = "x-1"
        XCTAssertFalse(other.sameMessages(as: mark), "another newest message")
        other = started(from: mark)
        other.epoch += 1
        XCTAssertFalse(other.sameMessages(as: mark), "another epoch")
        // A list that names no message: the time is all there is to tell
        // two entries with the same count apart.
        XCTAssertFalse(started(from: base).sameMessages(as: base))
        other = started(from: mark)
        other.lastMessageID = nil
        XCTAssertFalse(other.sameMessages(as: mark), "the name is gone")
    }

    func testATurnStartingMovesTheTimeAndThePageIsStillSkipped() {
        var (pager, mark) = readToNamedEnd()
        guard case .wait(let turn) = OwnTurnPage.atEnd(named, pager: pager, listed: started(from: mark)) else {
            return XCTFail("the entry at the turn's end holds what the mark holds")
        }
        XCTAssertEqual(turn, HistoryPager.OwnTurn(base: mark, replyID: "m-14"), "the base is the mark, not the op's entry")
        pager.ownTurnAwaitsList(turn)
        // Another op with nothing new waits on; the one that counts the
        // turn and names its reply settles it.
        XCTAssertEqual(
            OwnTurnPage.whenListed(pager: pager, listed: started(from: mark, at: "2026-01-01T10:09:40Z")), .wait(turn))
        let counted = HistoryMark(epoch: 3, messageCount: 14, lastActivityAt: "2026-01-01T10:09:41Z", lastMessageID: "m-14")
        XCTAssertEqual(OwnTurnPage.whenListed(pager: pager, listed: counted), .stored(counted))
        pager.ownTurnListed(as: counted)

        // The next turn starts from the entry that settled the first.
        let next = OwnTurnPage.Turn(userID: "m-15", replyID: "m-16")
        XCTAssertEqual(
            OwnTurnPage.atEnd(next, pager: pager, listed: started(from: counted, at: "2026-01-01T10:12:00Z")),
            .wait(HistoryPager.OwnTurn(base: counted, replyID: "m-16")))
    }

    func testAnEntryThatNamesNoMessageAtAnotherTimeStillReads() {
        // Before the list named any message, the same count at another
        // time read the page. It still does.
        let pager = atEnd()
        XCTAssertEqual(OwnTurnPage.atEnd(named, pager: pager, listed: started(from: base)), .read)
        XCTAssertNil(OwnTurnPage.counted(from: base, to: started(from: base), of: 1))
    }

    func testAnEntryThatMovedInMoreThanItsTimeStillReads() {
        let (pager, mark) = readToNamedEnd()
        var moved = started(from: mark)
        moved.messageCount += 1
        XCTAssertEqual(OwnTurnPage.atEnd(named, pager: pager, listed: moved), .read, "the question, or someone else's line")
        moved = started(from: mark)
        moved.lastMessageID = "x-1"
        XCTAssertEqual(OwnTurnPage.atEnd(named, pager: pager, listed: moved), .read)
    }

    func testAPageReadAtTheEndOfATurnKeepsCountWhenOnlyTheTimeMoved() {
        // The page is read (a frame was lost): the turns the list has yet
        // to count are still known, from the entry the start left.
        var (pager, mark) = readToNamedEnd()
        let entry = started(from: mark)
        let turns = OwnTurnPage.readAtEnd(named: true, pager: pager, listed: entry)
        XCTAssertEqual(turns, HistoryPager.ReadTurns(base: entry, turns: 1, named: true))
        pager.ownTurnRead(turns)
        pager.asked = entry
        // The runner letting go a second later says nothing new.
        XCTAssertFalse(pager.readTurnsListed(as: started(from: mark, at: "2026-01-01T10:09:31Z"), newest: "m-12"))
        XCTAssertNotNil(pager.readTurns)
    }

    // MARK: An empty thread

    private let nothing = HistoryMark(epoch: 3, messageCount: 0, lastActivityAt: "2026-01-01T10:00:00Z")
    private let firstTurn = OwnTurnPage.Turn(userID: "m-1", replyID: "m-2")

    /// A thread whose newest page came back with no messages, read at an
    /// entry that counts none.
    private func emptyAtEnd() -> HistoryPager {
        var pager = HistoryPager()
        _ = pager.newest(requestID: "n", threadID: "t")
        _ = pager.receive(page("n", cursor: "", []))
        pager.asked = nothing
        pager.mark = nothing
        return pager
    }

    func testEntriesThatCountNothingHoldTheSameNothing() {
        let later = HistoryMark(epoch: 3, messageCount: 0, lastActivityAt: "2026-01-01T10:09:00Z")
        XCTAssertTrue(nothing.isEmpty)
        XCTAssertTrue(later.sameMessages(as: nothing))
        XCTAssertFalse(HistoryMark(epoch: 4, messageCount: 0, lastActivityAt: nil).sameMessages(as: nothing), "another epoch")
        XCTAssertFalse(HistoryMark(epoch: 3, messageCount: 1, lastActivityAt: nil).sameMessages(as: nothing))
        XCTAssertFalse(HistoryMark(epoch: 3, messageCount: 0, lastActivityAt: nil, lastMessageID: "x").isEmpty)
    }

    func testTheFirstTurnOfAnEmptyThreadIsSettledByAnEntryThatNamesItsReply() {
        var pager = emptyAtEnd()
        let started = HistoryMark(epoch: 3, messageCount: 0, lastActivityAt: "2026-01-01T10:09:00Z")
        guard case .wait(let turn) = OwnTurnPage.atEnd(firstTurn, pager: pager, listed: started) else {
            return XCTFail("an empty thread read to its end is at its end")
        }
        XCTAssertEqual(turn, HistoryPager.OwnTurn(base: nothing, replyID: "m-2"))
        pager.ownTurnAwaitsList(turn)
        let counted = HistoryMark(epoch: 3, messageCount: 2, lastActivityAt: "2026-01-01T10:09:10Z", lastMessageID: "m-2")
        XCTAssertEqual(OwnTurnPage.whenListed(pager: pager, listed: counted), .stored(counted))
        pager.ownTurnListed(as: counted, oldest: "m-1")
        XCTAssertEqual(pager.afterCursor, "m-2")
        XCTAssertEqual(pager.oldestID, "m-1")
        XCTAssertFalse(pager.hasOlder)
        XCTAssertEqual(pager.mark, counted)
    }

    func testAnEmptyThreadIsNotSettledByACountAloneOrAnotherNewestMessage() {
        var pager = emptyAtEnd()
        guard case .wait(let turn) = OwnTurnPage.atEnd(firstTurn, pager: pager, listed: nothing) else {
            return XCTFail("waits")
        }
        pager.ownTurnAwaitsList(turn)
        let unnamed = HistoryMark(epoch: 3, messageCount: 2, lastActivityAt: "2026-01-01T10:09:10Z")
        XCTAssertEqual(OwnTurnPage.whenListed(pager: pager, listed: unnamed), .read, "a list that names no message")
        let other = HistoryMark(epoch: 3, messageCount: 2, lastActivityAt: "2026-01-01T10:09:10Z", lastMessageID: "x-1")
        XCTAssertEqual(OwnTurnPage.whenListed(pager: pager, listed: other), .read)
        let more = HistoryMark(epoch: 3, messageCount: 3, lastActivityAt: "2026-01-01T10:09:10Z", lastMessageID: "m-2")
        XCTAssertEqual(OwnTurnPage.whenListed(pager: pager, listed: more), .read)
    }

    func testAnEmptyPageAtAnEntryThatCountsSomethingStillReads() {
        // The page was empty and the list was not: something is unread.
        var pager = emptyAtEnd()
        pager.mark = base
        XCTAssertEqual(OwnTurnPage.atEnd(firstTurn, pager: pager, listed: base), .read)
        // Something was stored before the question.
        let one = HistoryMark(epoch: 3, messageCount: 1, lastActivityAt: nil, lastMessageID: "x-1")
        XCTAssertEqual(OwnTurnPage.atEnd(firstTurn, pager: emptyAtEnd(), listed: one), .read)
    }
}
