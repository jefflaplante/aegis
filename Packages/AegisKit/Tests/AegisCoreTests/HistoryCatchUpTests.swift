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

    func testAPagerForgetsItsMarkWhenItStartsOver() {
        var pager = HistoryPager()
        pager.mark = mark
        pager.connectionLost()
        XCTAssertEqual(pager.mark, mark, "kept across connections: it is what the next one compares with")
        pager.reset()
        XCTAssertNil(pager.mark)
    }
}
