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

    // MARK: A drain that is late

    func testTextArrivingAfterADrainWasDueAsksForItAtOnce() {
        var stream = StreamCoalescer<String>(interval: 0.04)
        _ = stream.add("a", requestID: "r1", owner: "main", now: at(0))
        _ = stream.drain(now: at(0))
        // Due at 40 ms; the timer has not run (a burst keeps its thread).
        guard case .flush = stream.add("b", requestID: "r1", owner: "main", now: at(10)) else {
            return XCTFail("expected a delayed drain")
        }
        XCTAssertEqual(stream.add("c", requestID: "r1", owner: "main", now: at(39)), .wait)
        XCTAssertEqual(stream.add("d", requestID: "r1", owner: "main", now: at(41)), .flushNow)
        XCTAssertEqual(stream.drain(now: at(41)).map(\.text), ["bcd"])
        // The next batch has a time of its own.
        guard case .flush = stream.add("e", requestID: "r1", owner: "main", now: at(50)) else {
            return XCTFail("expected a delayed drain")
        }
        XCTAssertEqual(stream.add("f", requestID: "r1", owner: "main", now: at(60)), .wait)
        XCTAssertEqual(stream.add("g", requestID: "r1", owner: "main", now: at(95)), .flushNow)
    }

    func testABurstIsDrainedOnTimeWithoutItsTimer() {
        // 300 deltas 1 ms apart and no timer ever running: the text is
        // never held more than one interval and one delta.
        var stream = StreamCoalescer<String>(interval: 0.04)
        var oldest: Double?
        var worst = 0.0
        var drains = 0
        for tick in 0..<300 {
            let now = Double(tick)
            if oldest == nil { oldest = now }
            if stream.add("x", requestID: "r1", owner: "main", now: at(now)) == .flushNow {
                worst = max(worst, now - (oldest ?? now))
                oldest = nil
                drains += 1
                XCTAssertFalse(stream.drain(now: at(now)).isEmpty)
            }
        }
        XCTAssertLessThanOrEqual(worst, 41)
        XCTAssertLessThanOrEqual(drains, 9)
        XCTAssertGreaterThanOrEqual(drains, 7)
    }

    // MARK: The flush clock

    private func nanos(_ milliseconds: Double) -> UInt64 { 5_000_000_000 + UInt64(milliseconds * 1_000_000) }

    func testAFlushOnTimeWaitedWhatWasLeftOfTheIntervalAndIsNotLate() {
        var clock = StreamFlushClock()
        XCTAssertFalse(clock.waiting)
        clock.began(now: nanos(0), dueIn: 0.03)
        clock.counted()
        XCTAssertTrue(clock.waiting)
        // More text does not move the start or the time it is due.
        clock.began(now: nanos(20), dueIn: 0.04)
        clock.counted()
        let flush = clock.flushed(now: nanos(30))
        XCTAssertEqual(flush, StreamFlushClock.Flush(waitMS: 30, lateMS: 0, deltas: 2))
        XCTAssertFalse(clock.waiting)
        XCTAssertNil(clock.flushed(now: nanos(31)), "nothing waited")
    }

    func testAFlushAfterItsTimeIsLateByTheDifference() {
        var clock = StreamFlushClock()
        clock.began(now: nanos(0), dueIn: 0.04)
        clock.counted()
        XCTAssertEqual(clock.flushed(now: nanos(127)), StreamFlushClock.Flush(waitMS: 127, lateMS: 87, deltas: 1))
        // Due at once (the first words, or an interval already over).
        clock.began(now: nanos(200), dueIn: 0)
        clock.counted()
        XCTAssertEqual(clock.flushed(now: nanos(200.5)), StreamFlushClock.Flush(waitMS: 0.5, lateMS: 0.5, deltas: 1))
    }

    func testAFlushAskedForEarlyByAnotherFrameIsNotLate() {
        var clock = StreamFlushClock()
        clock.began(now: nanos(0), dueIn: 0.04)
        clock.counted()
        XCTAssertEqual(clock.flushed(now: nanos(5)), StreamFlushClock.Flush(waitMS: 5, lateMS: 0, deltas: 1))
    }

    func testOnlyTextStartsTheWait() {
        // The model starts the clock for a delta with text and for nothing
        // else; a flush with no text waiting records nothing.
        var clock = StreamFlushClock()
        XCTAssertNil(clock.flushed(now: nanos(100)))
        clock.began(now: nanos(100), dueIn: 0.04)
        clock.counted()
        clock.reset()
        XCTAssertFalse(clock.waiting)
        XCTAssertEqual(clock.deltas, 0)
        XCTAssertNil(clock.flushed(now: nanos(400)), "a dropped connection leaves nothing waiting")
    }

    func testTheWaitAndTheLatenessAreDeclaredMetrics() {
        XCTAssertEqual(Metric.streamFlushWait.name, "stream_flush_wait_ms")
        XCTAssertEqual(Metric.streamFlushLate.name, "stream_flush_late_ms")
        XCTAssertEqual(Metric.streamFlushLate.descriptor.area, .stream)
        XCTAssertEqual(Metric.streamFlushLate.descriptor.unit, .milliseconds)
    }
}
