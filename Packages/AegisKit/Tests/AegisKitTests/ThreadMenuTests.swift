import XCTest
@testable import AegisKit

final class ThreadMenuTests: XCTestCase {
    private func thread(_ id: String, main: Bool = false, keep: Bool = false, localOnly: Bool = false) -> ThreadInfo {
        ThreadInfo(
            id: id, title: id, busy: false, unread: false, isMain: main, runningSubAgents: 0, keep: keep,
            localOnly: localOnly)
    }

    private func items(_ threads: [ThreadInfo], at index: Int, synced: Bool?) -> [ThreadMenu.Item] {
        ThreadMenu.items(for: threads[index], in: threads, synced: synced, at: index)
    }

    func testNoActionsNoMenu() {
        let threads = [thread("main", main: true), thread("a")]
        XCTAssertEqual(items(threads, at: 1, synced: nil), [])
    }

    func testMainOffersOnlyTheArchiveAndOnlyWhenSynced() {
        let threads = [thread("main", main: true), thread("a")]
        XCTAssertEqual(items(threads, at: 0, synced: true), [.archived])
        XCTAssertEqual(items(threads, at: 0, synced: false), [])
    }

    func testSyncedThreadInTheMiddle() {
        let threads = [thread("main", main: true), thread("a"), thread("b"), thread("c")]
        XCTAssertEqual(items(threads, at: 2, synced: true), [.rename, .keep, .moveLeft, .moveRight, .close, .archived])
    }

    func testMovesStayBehindMainAndInsideTheRow() {
        let threads = [thread("main", main: true), thread("a"), thread("b")]
        XCTAssertEqual(items(threads, at: 1, synced: false), [.rename, .moveRight, .close])
        XCTAssertEqual(items(threads, at: 2, synced: false), [.rename, .moveLeft, .close])
    }

    func testLocalOnlyThreadIsNotKeptAndDoesNotCrossTheSyncedOnes() {
        let threads = [thread("main", main: true), thread("a"), thread("l", localOnly: true)]
        XCTAssertEqual(items(threads, at: 2, synced: true), [.rename, .close, .archived])
        XCTAssertEqual(items(threads, at: 1, synced: true), [.rename, .keep, .close, .archived])
    }

    func testTitlesFollowTheThread() {
        let kept = thread("a", keep: true)
        XCTAssertEqual(ThreadMenu.Item.keep.title(for: kept, synced: true), "Let It Expire When Archived")
        XCTAssertEqual(ThreadMenu.Item.keep.title(for: thread("a"), synced: true), "Keep Forever")
        XCTAssertEqual(ThreadMenu.Item.close.title(for: kept, synced: true), "Archive")
        XCTAssertEqual(ThreadMenu.Item.close.title(for: kept, synced: false), "Close")
    }

    func testPerformCallsTheMatchingAction() {
        var calls: [String] = []
        let actions = ThreadChipActions(
            synced: true,
            rename: { calls.append("rename \($0)") },
            keep: { calls.append("keep \($0) \($1)") },
            move: { calls.append("move \($0) \($1)") },
            openArchived: { calls.append("archived") })
        let kept = thread("a", keep: true)
        for item in ThreadMenu.Item.allCases {
            ThreadMenu.perform(item, on: kept, actions: actions) { calls.append("close") }
        }
        XCTAssertEqual(calls, ["rename a", "keep a false", "move a -1", "move a 1", "close", "archived"])
    }
}
