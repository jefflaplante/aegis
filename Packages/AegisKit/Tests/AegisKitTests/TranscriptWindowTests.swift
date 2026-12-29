import XCTest
@testable import AegisKit

final class TranscriptWindowTests: XCTestCase {
    private func rows(_ range: Range<Int>, bytes: Int = 100) -> [ChatItem] {
        range.map { ChatItem(id: "m\($0)", role: .assistant, text: String(repeating: "a", count: bytes)) }
    }

    /// What the view does each time it is drawn: the answer, and the row
    /// kept for the next time.
    private func shown(_ window: inout TranscriptWindow, _ items: [ChatItem]) -> Int {
        let start = window.start(in: items)
        window.keep(start < items.count ? items[start].id : nil)
        XCTAssertEqual(window.start(in: items), start, "asked again, the answer is the same")
        return start
    }

    func testAShortConversationIsShownWhole() {
        var window = TranscriptWindow()
        XCTAssertEqual(shown(&window, []), 0)
        XCTAssertEqual(shown(&window, rows(0..<12)), 0)
        XCTAssertEqual(shown(&window, rows(0..<TranscriptWindow.rows)), 0)
    }

    func testALongOneShowsItsNewestRows() {
        var window = TranscriptWindow()
        XCTAssertEqual(shown(&window, rows(0..<400)), 400 - TranscriptWindow.rows)
    }

    /// The oldest row does not leave each time one comes, and the rows
    /// never pass the limit.
    func testRowsComingInLeaveTheOldestWhereItIsForAWhile() {
        var window = TranscriptWindow()
        var starts: Set<Int> = []
        for count in 100...400 {
            let start = shown(&window, rows(0..<count))
            starts.insert(start)
            XCTAssertLessThanOrEqual(count - start, TranscriptWindow.rows + TranscriptWindow.spareRows)
            XCTAssertGreaterThanOrEqual(count - start, TranscriptWindow.rows)
        }
        XCTAssertLessThan(starts.count, 30)
    }

    func testLongRowsAreFewer() {
        var window = TranscriptWindow()
        XCTAssertEqual(shown(&window, rows(0..<100, bytes: 4_000)), 100 - 8)
        var few = TranscriptWindow()
        XCTAssertEqual(shown(&few, rows(0..<100, bytes: 1_000_000)), 100 - TranscriptWindow.fewest)
    }

    /// History read in above a conversation that was short fills it up.
    func testHistoryAboveAShortConversationIsShown() {
        var window = TranscriptWindow()
        XCTAssertEqual(shown(&window, rows(97..<100)), 0)
        XCTAssertEqual(shown(&window, rows(0..<100)), 100 - TranscriptWindow.rows)
    }

    func testEarlierRowsCanAllBeReached() {
        for bytes in [100, 4_000, 1_000_000] {
            let items = rows(0..<200, bytes: bytes)
            var window = TranscriptWindow()
            var start = shown(&window, items), taps = 0
            while start > 0, taps < 100 {
                taps += 1
                window.showEarlier(in: items)
                let next = shown(&window, items)
                XCTAssertLessThanOrEqual(next, max(0, start - TranscriptWindow.fewest), "\(bytes) bytes")
                XCTAssertGreaterThanOrEqual(next, start - TranscriptWindow.pageRows)
                start = next
            }
            XCTAssertEqual(start, 0)
        }
    }

    func testBackAtTheNewestMessageItIsShortAgain() {
        let items = rows(0..<300)
        var window = TranscriptWindow()
        _ = shown(&window, items)
        window.showEarlier(in: items)
        window.showEarlier(in: items)
        XCTAssertEqual(shown(&window, items), 300 - TranscriptWindow.rows - 2 * TranscriptWindow.pageRows)
        window.reset()
        XCTAssertEqual(shown(&window, items), 300 - TranscriptWindow.rows)
    }

    /// The row the rows shown began at is gone (history replaced).
    func testAnotherHistoryStartsAfresh() {
        var window = TranscriptWindow()
        _ = shown(&window, rows(0..<100))
        XCTAssertEqual(shown(&window, rows(1000..<1500)), 500 - TranscriptWindow.rows)
    }
}
