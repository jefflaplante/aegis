import XCTest
@testable import AegisCore

/// A request's wait in three parts, and hitches counted on the turns they
/// fell in. Every time is handed in.
final class RequestPhasesTests: XCTestCase {
    private func ms(_ value: Double) -> UInt64 { 9_000_000_000 + UInt64(value * 1_000_000) }

    // MARK: A request's parts

    func testTheThreePartsAddUpToTheWhole() {
        let phases = RequestPhases()
        phases.asked("h1", now: ms(0))
        phases.sent("h1", now: ms(3))
        phases.received("h1", now: ms(1753))
        XCTAssertEqual(
            phases.applied("h1", now: ms(1800)),
            RequestPhases.Phases(queueMS: 3, roundTripMS: 1750, applyMS: 47, totalMS: 1800))
        XCTAssertEqual(phases.count, 0)
        XCTAssertNil(phases.applied("h1", now: ms(1900)), "once")
    }

    func testAMainActorThatWasBusyShowsInTheQueueAndTheApplyNotTheRoundTrip() {
        // Asked while the main actor was busy for 400 ms (the send's task
        // starts on it), answered in 2 ms, applied after another 300 ms.
        let phases = RequestPhases()
        phases.asked("h1", now: ms(0))
        phases.sent("h1", now: ms(400))
        phases.received("h1", now: ms(402))
        let parts = phases.applied("h1", now: ms(702))
        XCTAssertEqual(parts, RequestPhases.Phases(queueMS: 400, roundTripMS: 2, applyMS: 300, totalMS: 702))
    }

    func testAMomentNotSeenTakesTheOneAfterIt() {
        let phases = RequestPhases()
        // The socket never said the frame was written.
        phases.asked("a", now: ms(0))
        phases.received("a", now: ms(50))
        XCTAssertEqual(
            phases.applied("a", now: ms(60)), RequestPhases.Phases(queueMS: 50, roundTripMS: 0, applyMS: 10, totalMS: 60))
        // It said so after the answer was read (it says so after the fact).
        phases.asked("b", now: ms(100))
        phases.received("b", now: ms(120))
        phases.sent("b", now: ms(125))
        XCTAssertEqual(
            phases.applied("b", now: ms(130)), RequestPhases.Phases(queueMS: 20, roundTripMS: 0, applyMS: 10, totalMS: 30))
        // Neither moment: the whole is still the whole.
        phases.asked("c", now: ms(200))
        XCTAssertEqual(
            phases.applied("c", now: ms(275)), RequestPhases.Phases(queueMS: 75, roundTripMS: 0, applyMS: 0, totalMS: 75))
    }

    func testOnlyTheFirstOfEachMomentCountsAndUnknownRequestsCostNothing() {
        let phases = RequestPhases()
        phases.sent("never-asked", now: ms(1))
        phases.received("never-asked", now: ms(2))
        XCTAssertEqual(phases.count, 0)
        XCTAssertNil(phases.applied("never-asked", now: ms(3)))

        phases.asked("h1", now: ms(0))
        phases.sent("h1", now: ms(5))
        phases.sent("h1", now: ms(9))
        phases.received("h1", now: ms(20))
        phases.received("h1", now: ms(90))
        XCTAssertEqual(
            phases.applied("h1", now: ms(21)), RequestPhases.Phases(queueMS: 5, roundTripMS: 15, applyMS: 1, totalMS: 21))
    }

    func testRequestsThatFailOrAreLostAreForgotten() {
        let phases = RequestPhases()
        phases.asked("a", now: ms(0))
        phases.asked("b", now: ms(1))
        phases.forget("a")
        XCTAssertNil(phases.applied("a", now: ms(5)))
        XCTAssertEqual(phases.count, 1)
        phases.forget(nil)
        XCTAssertEqual(phases.count, 0)
    }

    func testTheOldestIsForgottenBeyondTheLimit() {
        let phases = RequestPhases()
        for index in 0...RequestPhases.limit { phases.asked("r\(index)", now: ms(Double(index))) }
        XCTAssertEqual(phases.count, RequestPhases.limit)
        XCTAssertNil(phases.applied("r0", now: ms(500)))
        XCTAssertNotNil(phases.applied("r1", now: ms(500)))
    }

    func testThePartsAreDeclaredHistoryMetrics() {
        let parts: [(Metric, String)] = [
            (.historyPage, "history_page_ms"), (.historyPageQueue, "history_page_queue_ms"),
            (.historyPageRoundTrip, "history_page_round_trip_ms"), (.historyPageApply, "history_page_apply_ms"),
        ]
        for (metric, name) in parts {
            XCTAssertEqual(metric.name, name)
            XCTAssertEqual(metric.descriptor.area, .history)
            XCTAssertEqual(metric.descriptor.unit, .milliseconds)
            XCTAssertEqual(metric.descriptor.labels, [.none])
        }
    }

    // MARK: Hitches while a reply streams

    private let registry = MetricsRegistry(clock: { 0 })

    private func streaming() -> MetricSeries { registry.snapshot().series(.mainHitchStreaming)! }

    func testAHitchWithNothingStreamingIsNotCounted() {
        var timeline = StreamTimeline()
        XCTAssertFalse(timeline.hitch(80, passFrom: ms(0), into: registry))
        // A message sent and not yet answered is not a stream.
        timeline.sent("r1", now: ms(100))
        XCTAssertFalse(timeline.streaming)
        XCTAssertFalse(timeline.hitch(80, passFrom: ms(100), into: registry))
        XCTAssertEqual(streaming().count, 0)
    }

    /// The metric counts a hitch while any reply streams; a turn's line
    /// counts its own. The replies still going make up the difference.
    func testHitchesOnRepliesStillStreamingAreListedSoTheCountsAddUp() {
        var timeline = StreamTimeline()
        // A reply in another thread streams the whole time.
        timeline.started("other", timing: nil, replay: false, now: ms(0), into: registry)
        XCTAssertTrue(timeline.hitch(80, passFrom: ms(100), into: registry))
        XCTAssertTrue(timeline.hitch(120, passFrom: ms(300), into: registry))
        timeline.started("r1", timing: nil, replay: false, now: ms(1000), into: registry)
        timeline.delta("r1", gatewayMS: nil, replay: false, now: ms(1010), into: registry)
        XCTAssertTrue(timeline.hitch(90, passFrom: ms(1020), into: registry))
        let record = timeline.ended("r1", gatewayMS: nil, now: ms(2000), into: registry)
        XCTAssertEqual(record?.hitches, 1)
        XCTAssertEqual(streaming().count, 3)
        // A message sent and not yet answered is not listed.
        timeline.sent("waiting", now: ms(2100))
        let going = timeline.underWay
        XCTAssertEqual(going.count, 1)
        XCTAssertEqual(going.first?.hitches, 3)
        XCTAssertEqual(going.first?.worstHitchMS, 120)
        XCTAssertNil(going.first?.clientMS)
        // Every hitch of the metric is on a finished turn or on one still
        // going; one in a pass that two replies share is on both.
        let onTurns = (record?.hitches ?? 0) + (going.first?.hitches ?? 0)
        XCTAssertGreaterThanOrEqual(onTurns, Int(streaming().count))
    }

    func testAHitchBetweenStreamStartAndStreamEndIsCountedOnItsTurn() {
        var timeline = StreamTimeline()
        timeline.started("r1", timing: nil, replay: false, now: ms(1000), into: registry)
        XCTAssertTrue(timeline.streaming)
        for index in 0..<5 { timeline.delta("r1", gatewayMS: nil, replay: false, now: ms(1010 + Double(index)), into: registry) }
        // A pass from 1,020 to 1,110 ms kept the main thread for 90 ms.
        XCTAssertTrue(timeline.hitch(90, passFrom: ms(1020), into: registry))
        XCTAssertTrue(timeline.hitch(140, passFrom: ms(1200), into: registry))
        XCTAssertTrue(timeline.hitch(60, passFrom: ms(1400), into: registry))
        let record = timeline.ended("r1", gatewayMS: nil, now: ms(2000), into: registry)
        XCTAssertEqual(record?.hitches, 3)
        XCTAssertEqual(record?.worstHitchMS, 140)
        XCTAssertEqual(streaming().count, 3)
        XCTAssertEqual(streaming().max, 140)
        XCTAssertEqual(streaming().sum, 290)
        XCTAssertFalse(timeline.streaming)
    }

    func testAPassTheStreamStartedInCounts() {
        // The pass began before stream_start and is still going: the frame
        // was handled in it.
        var timeline = StreamTimeline()
        timeline.started("r1", timing: nil, replay: false, now: ms(1050), into: registry)
        XCTAssertTrue(timeline.hitch(70, passFrom: ms(1000), into: registry))
        XCTAssertEqual(timeline.ended("r1", gatewayMS: nil, now: ms(1100), into: registry)?.hitches, 1)
    }

    func testAPassTheStreamEndedInCountsAndALaterOneDoesNot() {
        var timeline = StreamTimeline()
        timeline.started("r1", timing: nil, replay: false, now: ms(1000), into: registry)
        // stream_end is handled at 2,000 ms in a pass that began at 1,990
        // and runs on for 200 ms (the whole reply drawn again).
        timeline.ended("r1", gatewayMS: nil, now: ms(2000), into: registry)
        XCTAssertTrue(timeline.hitch(200, passFrom: ms(1990), into: registry))
        XCTAssertEqual(timeline.recent.last?.hitches, 1)
        XCTAssertEqual(timeline.recent.last?.worstHitchMS, 200)
        // A pass that began at the very moment it ended still overlaps.
        XCTAssertTrue(timeline.hitch(55, passFrom: ms(2000), into: registry))
        // The next pass began after the end: not the stream's.
        XCTAssertFalse(timeline.hitch(300, passFrom: ms(2001), into: registry))
        XCTAssertEqual(timeline.recent.last?.hitches, 2)
        XCTAssertEqual(timeline.recent.last?.worstHitchMS, 200)
        XCTAssertEqual(streaming().count, 2)
    }

    func testAHitchIsCountedOnEveryTurnItOverlapsAndOnceInTheMetric() {
        var timeline = StreamTimeline()
        timeline.started("r1", timing: nil, replay: false, now: ms(1000), into: registry)
        timeline.ended("r1", gatewayMS: nil, now: ms(1500), into: registry)
        timeline.started("r2", timing: nil, replay: false, now: ms(1400), into: registry)
        timeline.started("r3", timing: nil, replay: false, now: ms(1450), into: registry)
        // One pass over the end of the first and into the other two.
        XCTAssertTrue(timeline.hitch(120, passFrom: ms(1480), into: registry))
        XCTAssertEqual(streaming().count, 1)
        XCTAssertEqual(timeline.recent.last?.hitches, 1)
        XCTAssertEqual(timeline.ended("r2", gatewayMS: nil, now: ms(1700), into: registry)?.hitches, 1)
        XCTAssertEqual(timeline.ended("r3", gatewayMS: nil, now: ms(1800), into: registry)?.hitches, 1)
    }

    func testAStoppedReplyIsNoLongerStreaming() {
        // No stream_end comes for a stopped or failed turn.
        var timeline = StreamTimeline()
        timeline.started("r1", timing: nil, replay: false, now: ms(1000), into: registry)
        XCTAssertTrue(timeline.hitch(70, passFrom: ms(1100), into: registry))
        XCTAssertTrue(timeline.dropped("r1"))
        XCTAssertFalse(timeline.streaming)
        XCTAssertFalse(timeline.hitch(90, passFrom: ms(5000), into: registry), "a hitch long after the stop")
        XCTAssertEqual(streaming().count, 1)
        // Nothing was recorded for it, and it is not among the last turns.
        XCTAssertTrue(timeline.recent.isEmpty)
        XCTAssertEqual(registry.snapshot().series(.streamDuration)?.count, 0)
        XCTAssertEqual(registry.snapshot().series(.streamDeltasPerTurn)?.count, 0)
        // Frames that still arrive for it are not counted and do not bring
        // it back; a late stream_end records nothing.
        XCTAssertEqual(timeline.delta("r1", gatewayMS: nil, replay: false, now: ms(5100), into: registry), StreamTimeline.Delta())
        XCTAssertFalse(timeline.streaming)
        XCTAssertNil(timeline.ended("r1", gatewayMS: nil, now: ms(5200), into: registry))
        XCTAssertFalse(timeline.dropped("r1"), "once")
        // Another turn under way is left alone.
        timeline.started("r2", timing: nil, replay: false, now: ms(6000), into: registry)
        timeline.started("r3", timing: nil, replay: false, now: ms(6000), into: registry)
        timeline.dropped("r2")
        XCTAssertTrue(timeline.hitch(60, passFrom: ms(6100), into: registry))
        XCTAssertEqual(timeline.ended("r3", gatewayMS: nil, now: ms(6500), into: registry)?.hitches, 1)
    }

    func testADroppedConnectionEndsTheScope() {
        var timeline = StreamTimeline()
        timeline.started("r1", timing: nil, replay: false, now: ms(1000), into: registry)
        timeline.connectionLost()
        XCTAssertFalse(timeline.streaming)
        XCTAssertFalse(timeline.hitch(90, passFrom: ms(1100), into: registry))
    }

    func testTheTurnsLineSaysItsHitches() {
        let quiet = TurnRecord(traceID: "abc123", deltas: 4, clientMS: 900)
        XCTAssertEqual(quiet.line, "correlation_id=abc123 deltas=4 client_ms=900.000 hitches=0")
        let rough = TurnRecord(traceID: nil, deltas: 1055, clientMS: 31000, worstJitterMS: 40, hitches: 7, worstHitchMS: 218.5)
        XCTAssertEqual(
            rough.line,
            "correlation_id=none deltas=1055 client_ms=31000.000 worst_jitter_ms=40.000 hitches=7 worst_hitch_ms=218.500")
        // Forgetting the turns forgets when they ended.
        var timeline = StreamTimeline()
        timeline.started("r1", timing: nil, replay: false, now: ms(0), into: registry)
        timeline.ended("r1", gatewayMS: nil, now: ms(10), into: registry)
        timeline.clearRecent()
        XCTAssertFalse(timeline.hitch(60, passFrom: ms(5), into: registry))
    }

    // MARK: A gateway that gathers deltas

    /// A gateway that gathers the model's deltas for 25 ms sends fewer,
    /// larger `stream_delta` frames, each stamped when it is sent. The
    /// counts are frames, and the jitter compares frame with frame.
    func testFramesThatCarrySeveralDeltasAreCountedAndTimedAsFrames() {
        var timeline = StreamTimeline()
        timeline.sent("r1", now: ms(0))
        timeline.started("r1", timing: GatewayTiming(traceID: "t1", tMS: 5000), replay: false, now: ms(300), into: registry)
        // Three frames 25 ms apart on the gateway's clock; the third
        // arrives 12 ms later than its spacing.
        let first = timeline.delta("r1", gatewayMS: 5325, replay: false, now: ms(625), into: registry)
        XCTAssertTrue(first.first)
        XCTAssertEqual(first.firstTextMS, 625, "to the first frame with text, the gateway's gathering included")
        XCTAssertEqual(first.jitterMS, 0)
        XCTAssertEqual(timeline.delta("r1", gatewayMS: 5350, replay: false, now: ms(650), into: registry).jitterMS, 0)
        XCTAssertEqual(timeline.delta("r1", gatewayMS: 5375, replay: false, now: ms(687), into: registry).jitterMS, 12)
        let record = timeline.ended("r1", gatewayMS: 5400, now: ms(700), into: registry)
        XCTAssertEqual(record?.deltas, 3, "frames, however many of the model's deltas each carried")
        XCTAssertEqual(record?.gatewayMS, 400)
        XCTAssertEqual(record?.worstJitterMS, 12)
        XCTAssertEqual(registry.snapshot().series(.streamDeltasPerTurn)?.sum, 3)
    }
}
