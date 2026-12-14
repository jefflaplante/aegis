import XCTest
@testable import AegisCore

/// Which threads read paged history when the list arrives on a new
/// connection.
final class HistoryCatchUpTests: XCTestCase {
    private let mark = HistoryMark(epoch: 3, messageCount: 12, lastActivityAt: "2026-01-01T10:02:09Z")

    private func loaded(_ mark: HistoryMark?) -> HistoryCatchUp.Thread {
        HistoryCatchUp.Thread(loaded: true, hasLines: true, mark: mark)
    }

    func testTheThreadOnScreenAlwaysReads() {
        XCTAssertTrue(HistoryCatchUp.reads(.init(onScreen: true), listed: nil))
        XCTAssertTrue(HistoryCatchUp.reads(.init(onScreen: true, loaded: true, hasLines: true, mark: mark), listed: mark))
    }

    func testAThreadThatDidNotMoveDoesNotRead() {
        XCTAssertFalse(HistoryCatchUp.reads(loaded(mark), listed: mark))
    }

    func testAThreadThatMovedReads() {
        var more = mark
        more.messageCount = 14
        XCTAssertTrue(HistoryCatchUp.reads(loaded(mark), listed: more), "messages were written")
        var later = mark
        later.lastActivityAt = "2026-01-01T11:00:00Z"
        XCTAssertTrue(HistoryCatchUp.reads(loaded(mark), listed: later), "something happened in it")
        var reset = mark
        reset.epoch = 4
        XCTAssertTrue(HistoryCatchUp.reads(loaded(mark), listed: reset), "a reset or a compaction")
        var fewer = mark
        fewer.messageCount = 2
        XCTAssertTrue(HistoryCatchUp.reads(loaded(mark), listed: fewer), "any difference, not only more")
    }

    func testAListThatSaysNothingOfAThreadWithLinesReads() {
        let silent = HistoryMark(epoch: 3, messageCount: 0, lastActivityAt: nil)
        XCTAssertTrue(HistoryCatchUp.reads(loaded(silent), listed: silent), "a gateway that does not count")
        XCTAssertFalse(
            HistoryCatchUp.reads(.init(loaded: true, hasLines: false, mark: silent), listed: silent),
            "an empty thread that is still empty")
    }

    func testAThreadNeverOpenedIsMarkedUnreadWhenTheListMoved() {
        let unopened = HistoryCatchUp.Thread()
        var more = mark
        more.messageCount = 14
        XCTAssertTrue(HistoryCatchUp.movedUnread(unopened, seen: mark, listed: more))
        XCTAssertFalse(HistoryCatchUp.movedUnread(unopened, seen: mark, listed: mark), "nothing was written")
        var compacted = more
        compacted.epoch = 4
        XCTAssertFalse(HistoryCatchUp.movedUnread(unopened, seen: mark, listed: compacted), "a reset or a compaction")
        var fewer = mark
        fewer.messageCount = 2
        XCTAssertFalse(HistoryCatchUp.movedUnread(unopened, seen: mark, listed: fewer))
        var later = mark
        later.lastActivityAt = "2026-01-01T11:00:00Z"
        XCTAssertFalse(HistoryCatchUp.movedUnread(unopened, seen: mark, listed: later), "only the time moved")
        XCTAssertFalse(HistoryCatchUp.movedUnread(unopened, seen: nil, listed: more), "the first list of a run")
        XCTAssertFalse(HistoryCatchUp.movedUnread(unopened, seen: mark, listed: nil))
        XCTAssertFalse(HistoryCatchUp.movedUnread(.init(onScreen: true), seen: mark, listed: more), "it reads instead")
        XCTAssertFalse(HistoryCatchUp.movedUnread(loaded(mark), seen: mark, listed: more), "it reads instead")
    }

    func testWithoutAMarkOrAnEntryItReads() {
        XCTAssertTrue(HistoryCatchUp.reads(loaded(nil), listed: mark), "never read to the end")
        XCTAssertTrue(HistoryCatchUp.reads(loaded(mark), listed: nil), "the list does not have it")
    }

    func testAThreadWithNothingShownWaitsUntilItIsOpened() {
        XCTAssertFalse(HistoryCatchUp.reads(.init(), listed: mark))
        XCTAssertFalse(HistoryCatchUp.reads(.init(), listed: nil))
    }

    func testLinesWithoutAPageRead() {
        // Lines kept while the device had its own transcript: the newest
        // page replaces them.
        XCTAssertTrue(HistoryCatchUp.reads(.init(hasLines: true), listed: mark))
    }

    func testABusyThreadReadsEvenWhenTheListDidNotMove() {
        var thread = loaded(mark)
        thread.busy = true
        XCTAssertTrue(HistoryCatchUp.reads(thread, listed: mark))
        XCTAssertTrue(HistoryCatchUp.reads(.init(busy: true), listed: mark), "also with nothing shown")
    }

    func testAThreadCutOffMidReplyReads() {
        var thread = loaded(mark)
        thread.midStream = true
        XCTAssertTrue(HistoryCatchUp.reads(thread, listed: mark))
    }

    func testTheMarkIsTheListsEntry() {
        let entry = GatewayThread(
            id: "t-beta", title: "Beta", epoch: 3, messageCount: 12, lastActivityAt: "2026-01-01T10:02:09Z")
        XCTAssertEqual(HistoryMark(entry), mark)
    }

    // MARK: A list that names its newest message

    private var namedMark: HistoryMark {
        var named = mark
        named.lastMessageID = "m-12"
        return named
    }

    /// The list's entry `more` messages on, naming `id` as its newest.
    private func listed(_ more: Int, newest id: String?, epoch: Int64 = 3) -> HistoryMark {
        HistoryMark(
            epoch: epoch, messageCount: mark.messageCount + more, lastActivityAt: "2026-01-01T11:00:00Z",
            lastMessageID: id)
    }

    /// A thread read to its end at `namedMark`, through `cursor`.
    private func read(through cursor: String?, epoch: Int64? = 3, mark: HistoryMark? = nil) -> HistoryCatchUp.Thread {
        HistoryCatchUp.Thread(
            loaded: true, hasLines: true, mark: mark ?? namedMark, readThrough: cursor, epoch: epoch)
    }

    func testTheMarkKeepsTheListsNewestMessage() {
        let entry = GatewayThread(
            id: "t-beta", title: "Beta", epoch: 3, messageCount: 12, lastActivityAt: "2026-01-01T10:02:09Z",
            lastMessageID: "m-12")
        XCTAssertEqual(HistoryMark(entry), namedMark)
        XCTAssertNotEqual(HistoryMark(entry), mark)
        XCTAssertNil(HistoryMark(epoch: 3, messageCount: 12, lastActivityAt: nil, lastMessageID: "").lastMessageID)
        XCTAssertFalse(HistoryCatchUp.reads(read(through: "m-12"), listed: namedMark))
    }

    func testTheSameCountAndTimeWithAnotherNewestMessageReads() {
        var other = namedMark
        other.lastMessageID = "x-9"
        XCTAssertTrue(HistoryCatchUp.reads(read(through: "m-12"), listed: other))
        XCTAssertFalse(HistoryCatchUp.atListsEnd(read(through: "m-12"), listed: other))
        // A mark from a list that named none, and a list that names one
        // now (the gateway was replaced): in doubt.
        XCTAssertTrue(HistoryCatchUp.reads(read(through: "m-9", mark: mark), listed: namedMark))
        XCTAssertTrue(HistoryCatchUp.reads(read(through: "m-12"), listed: mark), "and the other way round")
    }

    func testAMovedEntryWhoseNewestTheTranscriptWasReadThroughDoesNotRead() {
        // The page that set the cursor held two messages the list had not
        // announced when it was asked for: the mark is behind, the
        // transcript is not.
        let thread = read(through: "m-14")
        let moved = listed(2, newest: "m-14")
        XCTAssertFalse(HistoryCatchUp.reads(thread, listed: moved))
        XCTAssertTrue(HistoryCatchUp.atListsEnd(thread, listed: moved), "that entry is the mark now")
        XCTAssertFalse(HistoryCatchUp.atListsEnd(read(through: "m-12"), listed: namedMark), "already the mark")

        XCTAssertTrue(HistoryCatchUp.reads(thread, listed: listed(3, newest: "m-15")), "a newer message")
        XCTAssertFalse(HistoryCatchUp.atListsEnd(thread, listed: listed(3, newest: "m-15")))
        XCTAssertTrue(HistoryCatchUp.reads(thread, listed: listed(2, newest: nil)), "no newest named: by the count")
        XCTAssertTrue(HistoryCatchUp.reads(thread, listed: listed(2, newest: "m-14", epoch: 4)), "another epoch")
        XCTAssertTrue(HistoryCatchUp.reads(read(through: "m-14", epoch: 2), listed: moved), "pages of another epoch")
        XCTAssertTrue(HistoryCatchUp.reads(read(through: "m-14", epoch: nil), listed: moved))
        XCTAssertTrue(HistoryCatchUp.reads(read(through: nil), listed: moved), "no cursor")
        XCTAssertTrue(HistoryCatchUp.reads(read(through: ""), listed: moved))
        XCTAssertFalse(HistoryCatchUp.atListsEnd(read(through: nil), listed: moved))

        // The cursor, not the newest line shown: a turn of this device
        // whose list op never came leaves the cursor before its lines.
        XCTAssertTrue(HistoryCatchUp.reads(read(through: "m-12"), listed: moved))
    }

    func testReadingThroughTheNewestDoesNotReplaceTheOtherRules() {
        let moved = listed(2, newest: "m-14")
        var thread = read(through: "m-14")
        thread.mark = nil
        XCTAssertTrue(HistoryCatchUp.reads(thread, listed: moved), "never read to its end")
        XCTAssertFalse(HistoryCatchUp.atListsEnd(thread, listed: moved))
        for change in [\HistoryCatchUp.Thread.onScreen, \.busy, \.midStream] {
            var busy = read(through: "m-14")
            busy[keyPath: change] = true
            XCTAssertTrue(HistoryCatchUp.reads(busy, listed: moved))
            XCTAssertFalse(HistoryCatchUp.atListsEnd(busy, listed: moved))
        }
        XCTAssertFalse(HistoryCatchUp.atListsEnd(read(through: "m-14"), listed: nil))
    }

    func testAPagerForgetsItsMarkWhenItStartsOver() {
        var pager = HistoryPager()
        pager.mark = mark
        pager.connectionLost()
        XCTAssertEqual(pager.mark, mark, "kept across connections: it is what the next one compares with")
        pager.reset()
        XCTAssertNil(pager.mark)
    }
}
