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

    /// The list's entry changed (`AppModel.ownTurnListed`): true when the
    /// page is asked for after all.
    @discardableResult
    private func list(_ listed: HistoryMark, in pager: inout HistoryPager, request: String = "w") -> Bool {
        switch OwnTurnPage.whenListed(pager: pager, listed: listed) {
        case .stored(let mark): pager.ownTurnListed(as: mark)
        case .wait: break
        case .read:
            if pager.newer(requestID: request, threadID: "t", limit: HistoryPager.ownTurnLimit) != nil { pager.asked = listed }
            return true
        case nil: pager.readTurnsListed(as: listed)
        }
        return false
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

    func testASecondTurnBeforeTheListCountedTheFirstWaitsWithIt() {
        var pager = waiting()
        XCTAssertNil(end(second, in: &pager, listed: base), "no page for the second either")
        XCTAssertEqual(pager.ownTurn, HistoryPager.OwnTurn(base: base, replyID: "m-16", turns: 2))
        // Nothing moved yet: a read still starts before both turns.
        XCTAssertEqual(pager.afterCursor, "m-12")
        XCTAssertEqual(pager.mark, base)

        // The first turn's op: on the way, settles nothing.
        XCTAssertEqual(OwnTurnPage.whenListed(pager: pager, listed: listed(2)), .wait(pager.ownTurn!))
        XCTAssertFalse(list(listed(2), in: &pager))
        XCTAssertEqual(pager.afterCursor, "m-12")
        XCTAssertEqual(pager.mark, base)

        // The second's: both turns and nothing else.
        XCTAssertEqual(OwnTurnPage.whenListed(pager: pager, listed: listed(4)), .stored(listed(4)))
        XCTAssertFalse(list(listed(4), in: &pager))
        XCTAssertNil(pager.ownTurn)
        XCTAssertEqual(pager.mark, listed(4))
        XCTAssertEqual(pager.afterCursor, "m-16")
        XCTAssertFalse(reads(pager, listed: listed(4)))

        // And a third turn goes without its page again.
        XCTAssertNil(end(third, in: &pager, listed: listed(4)))
        XCTAssertEqual(pager.ownTurn, HistoryPager.OwnTurn(base: listed(4), replyID: "m-18"))
    }

    func testTheFirstTurnsOpArrivingWhileTheSecondRunsIsCountedAtItsEnd() {
        // The op came while the second turn ran and nobody looked at it:
        // the entry already counts the first turn when the second ends.
        var pager = waiting()
        XCTAssertNil(end(second, in: &pager, listed: listed(2)))
        XCTAssertEqual(pager.ownTurn, HistoryPager.OwnTurn(base: base, replyID: "m-16", turns: 2))
        XCTAssertFalse(list(listed(4), in: &pager))
        XCTAssertEqual(pager.mark, listed(4))
        XCTAssertEqual(pager.afterCursor, "m-16")
    }

    func testOneOpForTwoTurnsCountsBoth() {
        var pager = waiting()
        end(second, in: &pager, listed: base)
        XCTAssertFalse(list(listed(4), in: &pager))
        XCTAssertNil(pager.ownTurn)
        XCTAssertEqual(pager.mark, listed(4))
        XCTAssertEqual(pager.afterCursor, "m-16")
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

    func testThreeTurnsWithEveryOpLateAskForNoPage() {
        var pager = waiting()
        XCTAssertNil(end(second, in: &pager, listed: base))
        XCTAssertNil(end(third, in: &pager, listed: base))
        XCTAssertEqual(pager.ownTurn, HistoryPager.OwnTurn(base: base, replyID: "m-18", turns: 3))
        XCTAssertFalse(list(listed(2), in: &pager))
        XCTAssertFalse(list(listed(4), in: &pager))
        XCTAssertEqual(pager.mark, base, "still before the first turn")
        XCTAssertEqual(pager.afterCursor, "m-12")
        XCTAssertFalse(list(listed(6), in: &pager))
        XCTAssertNil(pager.ownTurn)
        XCTAssertEqual(pager.mark, listed(6))
        XCTAssertEqual(pager.afterCursor, "m-18")
        XCTAssertFalse(reads(pager, listed: listed(6)))
    }

    func testThreeTurnsWithEachOpArrivingAfterTheNextTurnEnded() {
        var pager = waiting()
        XCTAssertNil(end(second, in: &pager, listed: base))
        XCTAssertFalse(list(listed(2), in: &pager), "the first turn's op, after the second ended")
        XCTAssertNil(end(third, in: &pager, listed: listed(2)))
        XCTAssertEqual(pager.ownTurn, HistoryPager.OwnTurn(base: base, replyID: "m-18", turns: 3))
        XCTAssertFalse(list(listed(4), in: &pager), "the second's, after the third ended")
        XCTAssertNotNil(pager.ownTurn)
        XCTAssertFalse(list(listed(6), in: &pager))
        XCTAssertEqual(pager.mark, listed(6))
        XCTAssertEqual(pager.afterCursor, "m-18")
    }

    func testAnotherWriterBetweenTwoTurnsReadsThePage() {
        // One message of another device between the turns: five more.
        var late = waiting()
        end(second, in: &late, listed: base)
        XCTAssertFalse(list(listed(2), in: &late))
        XCTAssertTrue(list(listed(5), in: &late), "the page is asked for")
        XCTAssertNil(late.ownTurn)
        XCTAssertEqual(late.mark, base, "never ahead of what the transcript holds")
        XCTAssertEqual(late.pending.count, 1)

        // The same in one op.
        var once = waiting()
        end(second, in: &once, listed: base)
        XCTAssertEqual(OwnTurnPage.whenListed(pager: once, listed: listed(5)), .read)
        // The page starts before the first turn, so the message is on it.
        XCTAssertEqual(once.newer(requestID: "w", threadID: "t", limit: HistoryPager.ownTurnLimit)?.after, "m-12")

        // Its op came first: the entry is odd when the second turn ends.
        var early = waiting()
        XCTAssertEqual(OwnTurnPage.atEnd(second, pager: early, listed: listed(3)), .read)
        XCTAssertEqual(end(second, in: &early, listed: listed(3))?.after, "m-12")
        XCTAssertNil(early.ownTurn)
        XCTAssertNil(early.readTurns, "what the list counted cannot be told")

        // Two more than the first turn wrote when the second ends: its
        // question and someone else's message, for all the count says.
        XCTAssertEqual(OwnTurnPage.atEnd(second, pager: waiting(), listed: listed(4)), .read)
    }

    func testAnotherWriterAmongThreeTurnsReadsThePage() {
        var pager = waiting()
        end(second, in: &pager, listed: base)
        end(third, in: &pager, listed: base)
        XCTAssertFalse(list(listed(2), in: &pager))
        XCTAssertFalse(list(listed(4), in: &pager))
        XCTAssertTrue(list(listed(7), in: &pager), "six of this device and one of another")
        XCTAssertEqual(pager.mark, base)

        var more = waiting()
        end(second, in: &more, listed: base)
        end(third, in: &more, listed: base)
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

    func testAPageReadBeforeTheListCountedTheTurnDoesNotLeaveTheMarkBehind() {
        var pager = atEnd()
        XCTAssertEqual(end(gapped(named), in: &pager, listed: base)?.after, "m-12")
        XCTAssertEqual(pager.readTurns, HistoryPager.ReadTurns(base: base, turns: 1, named: true))
        land("w", cursor: "m-14", ["m-13", "m-14"], in: &pager)
        XCTAssertEqual(pager.mark, base)
        XCTAssertFalse(list(listed(2), in: &pager))
        XCTAssertEqual(pager.mark, listed(2))
        XCTAssertNil(pager.readTurns)
        // Once: the next change is someone else's.
        XCTAssertFalse(list(listed(3), in: &pager))
        XCTAssertEqual(pager.mark, listed(2))
        XCTAssertTrue(reads(pager, listed: listed(3)))
    }

    func testTheOpArrivingBeforeThePageMarksItWhenItLands() {
        var pager = atEnd()
        end(gapped(named), in: &pager, listed: base)
        XCTAssertFalse(list(listed(2), in: &pager))
        XCTAssertEqual(pager.mark, base)
        land("w", cursor: "m-14", ["m-13", "m-14"], in: &pager)
        XCTAssertEqual(pager.mark, listed(2))
    }

    func testATurnAfterOneWhosePageWasReadAndIsNotCountedYetReadsItsPage() {
        // What the first stored is only known from its page; the list has
        // not said. The second does not wait on a count it cannot trust.
        var pager = atEnd()
        end(gapped(named), in: &pager, listed: base)
        land("w", cursor: "m-14", ["m-13", "m-14"], in: &pager)
        XCTAssertEqual(OwnTurnPage.atEnd(second, pager: pager, listed: base), .read)
        XCTAssertEqual(end(second, in: &pager, listed: base, request: "w2")?.after, "m-14")
        XCTAssertEqual(pager.readTurns, HistoryPager.ReadTurns(base: base, turns: 2, named: true))
        land("w2", cursor: "m-16", ["m-15", "m-16"], in: &pager)

        // One op for each: the mark follows both, and the skip is back.
        XCTAssertFalse(list(listed(2), in: &pager))
        XCTAssertEqual(pager.mark, listed(2))
        XCTAssertEqual(pager.readTurns, HistoryPager.ReadTurns(base: listed(2), turns: 1, named: true))
        XCTAssertFalse(list(listed(4), in: &pager))
        XCTAssertEqual(pager.mark, listed(4))
        XCTAssertNil(pager.readTurns)
        XCTAssertNil(end(third, in: &pager, listed: listed(4)), "no page for the third")

        // A change after that is someone else's.
        var other = pager
        other.connectionLost()
        XCTAssertTrue(reads(other, listed: listed(7)))
    }

    func testAnOpThatCameWhileTheNextTurnRanIsCountedAtThatTurnsEnd() {
        // The first turn read its page; its op came while the second ran
        // and nobody looked at it.
        var pager = atEnd()
        end(gapped(named), in: &pager, listed: base)
        land("w", cursor: "m-14", ["m-13", "m-14"], in: &pager)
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
        XCTAssertEqual(end(gapped(second), in: &pager, listed: base)?.after, "m-12", "the page holds both turns")
        XCTAssertNil(pager.ownTurn)
        XCTAssertEqual(pager.readTurns, HistoryPager.ReadTurns(base: base, turns: 2, named: true))
        land("w", cursor: "m-16", ["m-13", "m-14", "m-15", "m-16"], in: &pager)
        XCTAssertFalse(list(listed(4), in: &pager), "one op for both")
        XCTAssertEqual(pager.mark, listed(4))
        XCTAssertNil(pager.readTurns)
    }

    func testAnotherWriterNextToTurnsWhosePageWasReadLeavesNothingWaiting() {
        var pager = waiting()
        end(gapped(second), in: &pager, listed: base)
        land("w", cursor: "m-16", ["m-13", "m-14", "m-15", "m-16"], in: &pager)
        // Not whole turns: the first change is taken, as before, and no
        // later one.
        XCTAssertFalse(list(listed(3), in: &pager))
        XCTAssertNil(pager.readTurns)
        XCTAssertEqual(pager.mark, listed(3))
        XCTAssertFalse(list(listed(5), in: &pager))
        XCTAssertEqual(pager.mark, listed(3))
        XCTAssertEqual(OwnTurnPage.atEnd(third, pager: pager, listed: listed(5)), .read)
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
        XCTAssertFalse(list(listed(2), in: &pager))
        XCTAssertEqual(pager.mark, listed(2))
        XCTAssertNil(pager.readTurns, "how many it stored is not known")
        XCTAssertFalse(list(listed(4), in: &pager))
        XCTAssertEqual(pager.mark, listed(2))

        // And a list that moved since the mark says nothing about them.
        var moved = atEnd()
        end(unnamed, in: &moved, listed: base)
        land("w", cursor: "m-14", ["m-13", "m-14"], in: &moved)
        XCTAssertNil(OwnTurnPage.readAtEnd(named: false, pager: moved, listed: listed(2)))
        XCTAssertNil(OwnTurnPage.readAtEnd(named: true, pager: atEnd(), listed: listed(2)), "no turn waited")
        XCTAssertNil(OwnTurnPage.readAtEnd(named: true, pager: HistoryPager(), listed: base), "never read to its end")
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
