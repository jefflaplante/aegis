import XCTest
@testable import AegisCore

/// Streamed text reaches the interface a few dozen times a second, whole
/// and in order.
final class StreamCoalescerTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000)

    private func at(_ milliseconds: Double) -> Date { start.addingTimeInterval(milliseconds / 1000) }

    func testTheFirstWordsAreNotHeldBack() {
        var stream = StreamCoalescer<String>(interval: 0.04)
        XCTAssertEqual(stream.add("Hel", requestID: "r1", owner: "main", now: at(0)), .flushNow)
        let chunks = stream.drain(now: at(0))
        XCTAssertEqual(chunks.map(\.text), ["Hel"])
        XCTAssertEqual(chunks.map(\.requestID), ["r1"])
        XCTAssertEqual(chunks.map(\.owner), ["main"])
        XCTAssertTrue(stream.isEmpty)
    }

    func testTextWithinAnIntervalWaitsForOneDrain() {
        var stream = StreamCoalescer<String>(interval: 0.04)
        _ = stream.add("a", requestID: "r1", owner: "main", now: at(0))
        _ = stream.drain(now: at(0))

        // 10 ms after a drain: due when the interval is over.
        guard case .flush(let delay) = stream.add("b", requestID: "r1", owner: "main", now: at(10)) else {
            return XCTFail("expected a delayed drain")
        }
        XCTAssertEqual(delay, 0.03, accuracy: 0.0001)
        // More text meanwhile joins it; no second timer.
        XCTAssertEqual(stream.add("c", requestID: "r1", owner: "main", now: at(20)), .wait)
        XCTAssertEqual(stream.add("d", requestID: "r1", owner: "main", now: at(35)), .wait)
        XCTAssertFalse(stream.isEmpty)

        XCTAssertEqual(stream.drain(now: at(40)).map(\.text), ["bcd"])
        XCTAssertTrue(stream.drain(now: at(41)).isEmpty)
    }

    func testAManyTokenReplyIsDrainedAtMostOncePerInterval() {
        var stream = StreamCoalescer<String>(interval: 0.04)
        var drains = 0
        var due: Double?
        var shown = ""
        var sent = ""
        // A token every 2 ms for a second.
        for tick in 0..<500 {
            let now = Double(tick) * 2
            if let time = due, now >= time {
                shown += stream.drain(now: at(time)).map(\.text).joined()
                drains += 1
                due = nil
            }
            sent += "t\(tick) "
            switch stream.add("t\(tick) ", requestID: "r1", owner: "main", now: at(now)) {
            case .flushNow:
                shown += stream.drain(now: at(now)).map(\.text).joined()
                drains += 1
            case .flush(let delay):
                due = now + delay * 1000
            case .wait:
                break
            }
        }
        shown += stream.drain(now: at(1000)).map(\.text).joined()
        XCTAssertEqual(shown, sent)
        XCTAssertLessThanOrEqual(drains, 26)
        XCTAssertGreaterThanOrEqual(drains, 20)
    }

    func testEachRequestKeepsItsOwnTextAndOwner() {
        var stream = StreamCoalescer<String>(interval: 0.04)
        _ = stream.add("x", requestID: "r0", owner: "main", now: at(0))
        _ = stream.drain(now: at(0))

        _ = stream.add("one ", requestID: "r1", owner: "main", now: at(1))
        _ = stream.add("uno ", requestID: "r2", owner: "t2", now: at(2))
        _ = stream.add("two", requestID: "r1", owner: "main", now: at(3))
        _ = stream.add("dos", requestID: "r2", owner: "t2", now: at(4))

        let chunks = stream.drain(now: at(40))
        XCTAssertEqual(chunks.map(\.requestID), ["r1", "r2"])
        XCTAssertEqual(chunks.map(\.owner), ["main", "t2"])
        XCTAssertEqual(chunks.map(\.text), ["one two", "uno dos"])
    }

    /// A frame that is not text drains what waits first; the text after it
    /// starts a new interval.
    func testADrainAheadOfTimeStartsTheIntervalAgain() {
        var stream = StreamCoalescer<String>(interval: 0.04)
        _ = stream.add("a", requestID: "r1", owner: "main", now: at(0))
        _ = stream.drain(now: at(0))
        _ = stream.add("b", requestID: "r1", owner: "main", now: at(10))
        XCTAssertEqual(stream.drain(now: at(15)).map(\.text), ["b"])

        guard case .flush(let delay) = stream.add("c", requestID: "r1", owner: "main", now: at(20)) else {
            return XCTFail("expected a delayed drain")
        }
        XCTAssertEqual(delay, 0.035, accuracy: 0.0001)
    }

    func testADrainWithNothingWaitingHoldsNothingBack() {
        var stream = StreamCoalescer<String>(interval: 0.04)
        XCTAssertTrue(stream.drain(now: at(0)).isEmpty)
        XCTAssertEqual(stream.add("a", requestID: "r1", owner: "main", now: at(1)), .flushNow)
        _ = stream.drain(now: at(1))
        // Nothing for a while: the next words show at once.
        XCTAssertTrue(stream.drain(now: at(30)).isEmpty)
        XCTAssertEqual(stream.add("b", requestID: "r1", owner: "main", now: at(500)), .flushNow)
    }

    func testEmptyTextAndAClockSetBack() {
        var stream = StreamCoalescer<String>(interval: 0.04)
        XCTAssertEqual(stream.add("", requestID: "r1", owner: "main", now: at(0)), .wait)
        XCTAssertTrue(stream.isEmpty)
        _ = stream.add("a", requestID: "r1", owner: "main", now: at(100))
        _ = stream.drain(now: at(100))
        // The clock went back: text is not held for longer than usual.
        XCTAssertEqual(stream.add("b", requestID: "r1", owner: "main", now: at(50)), .flushNow)
    }
}
