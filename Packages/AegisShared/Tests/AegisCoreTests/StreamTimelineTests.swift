import XCTest
@testable import AegisCore

final class StreamTimelineTests: XCTestCase {
    private let registry = MetricsRegistry(clock: { 0 })
    private var timeline = StreamTimeline()

    private func ms(_ value: Double) -> UInt64 { UInt64(value * 1_000_000) }

    private func series(_ metric: Metric) -> MetricSeries {
        registry.snapshot().series(metric)!
    }

    // MARK: The wire

    private func decode(_ raw: String) throws -> Inbound {
        try WireCodec.decode(Data(raw.utf8))
    }

    func testStreamFramesWithoutTheFieldsReadAsBefore() throws {
        guard case .streamStart(let start) = try decode(#"{"type":"stream_start","session_key":"s","request_id":"r"}"#),
              case .streamDelta(let delta) = try decode(
                  #"{"type":"stream_delta","session_key":"s","request_id":"r","delta":"d"}"#),
              case .streamEnd(let end) = try decode(
                  #"{"type":"stream_end","session_key":"s","request_id":"r","content":"c"}"#)
        else { return XCTFail("not stream frames") }
        XCTAssertNil(start.timing)
        XCTAssertNil(delta.timing)
        XCTAssertNil(end.timing)
        XCTAssertEqual(delta.delta, "d")
    }

    func testStreamFramesCarryTheTraceIDAndTheGatewaysClock() throws {
        guard case .streamStart(let start) = try decode(
            #"{"type":"stream_start","session_key":"s","request_id":"r","trace_id":"4bf92f3577b34da6","t_ms":120034}"#),
            case .streamDelta(let delta) = try decode(
                #"{"type":"stream_delta","session_key":"s","request_id":"r","delta":"d","t_ms":120090,"seq":2}"#),
            case .streamEnd(let end) = try decode(
                #"{"type":"stream_end","session_key":"s","request_id":"r","content":"c","t_ms":121500}"#)
        else { return XCTFail("not stream frames") }
        XCTAssertEqual(start.timing, GatewayTiming(traceID: "4bf92f3577b34da6", tMS: 120_034))
        XCTAssertEqual(delta.timing, GatewayTiming(tMS: 120_090))
        // The Phase 3 fields are still read beside them.
        XCTAssertEqual(delta.live?.seq, 2)
        XCTAssertEqual(end.timing?.tMS, 121_500)
        XCTAssertNil(end.timing?.traceID)
    }

    func testFieldsOfTheWrongShapeReadAsAbsentAndNeverFailTheFrame() throws {
        let odd: [(String, GatewayTiming?)] = [
            (#""trace_id":17,"t_ms":"soon""#, nil),
            (#""trace_id":"","t_ms":-5"#, nil),
            (#""trace_id":null,"t_ms":null"#, nil),
            (#""trace_id":{"a":1},"t_ms":[1]"#, nil),
            (#""trace_id":"abc","t_ms":true"#, GatewayTiming(traceID: "abc")),
            (#""t_ms":1500.75"#, GatewayTiming(tMS: 1500)),
            (#""t_ms":0"#, GatewayTiming(tMS: 0)),
            (#""trace_id":"\#(String(repeating: "x", count: 129))","t_ms":4"#, GatewayTiming(tMS: 4)),
            (#""trace_id":"\#(String(repeating: "x", count: 128))""#, GatewayTiming(traceID: String(repeating: "x", count: 128))),
            (#""trace_id":"Ab0_-z9""#, GatewayTiming(traceID: "Ab0_-z9")),
            // Only letters, digits, "_" and "-" make an id.
            (#""trace_id":"abc def","t_ms":4"#, GatewayTiming(tMS: 4)),
            (#""trace_id":"abc.def""#, nil),
            (#""trace_id":"a/b""#, nil),
            (#""trace_id":"name@example""#, nil),
            (#""trace_id":"abc\ndef""#, nil),
            (#""trace_id":"tr\u00e4ce""#, nil),
        ]
        for (fields, expected) in odd {
            let raw = #"{"type":"stream_start","session_key":"s","request_id":"r",\#(fields)}"#
            guard case .streamStart(let start) = try decode(raw) else { return XCTFail(raw) }
            XCTAssertEqual(start.timing, expected, fields)
            XCTAssertEqual(start.requestID, "r")
        }
    }

    // MARK: Jitter

    func testJitterIsTheReceiveIntervalMinusTheSendInterval() {
        var jitter = FrameJitter()
        XCTAssertEqual(jitter.observe(clientNanos: ms(1000), gatewayMS: 50_000), .none)
        // Sent 40 ms apart, received 55 ms apart: 15 ms late.
        XCTAssertEqual(jitter.observe(clientNanos: ms(1055), gatewayMS: 50_040), .jitter(15))
        // Sent 40 ms apart, received 25 ms apart: catching up.
        XCTAssertEqual(jitter.observe(clientNanos: ms(1080), gatewayMS: 50_080), .jitter(-15))
        XCTAssertEqual(jitter.observe(clientNanos: ms(1120), gatewayMS: 50_120), .jitter(0))
    }

    func testTheTwoClocksAreNeverComparedOnlyTheirIntervals() {
        // The gateway has been up for a moment, the device for days, and
        // the other way round: the same jitter.
        var one = FrameJitter()
        _ = one.observe(clientNanos: ms(900_000_000), gatewayMS: 10)
        var other = FrameJitter()
        _ = other.observe(clientNanos: ms(10), gatewayMS: 900_000_000)
        XCTAssertEqual(one.observe(clientNanos: ms(900_000_030), gatewayMS: 30), .jitter(10))
        XCTAssertEqual(other.observe(clientNanos: ms(40), gatewayMS: 900_000_020), .jitter(10))
    }

    func testAGatewayRestartIsDiscardedNotMeasured() {
        var jitter = FrameJitter()
        _ = jitter.observe(clientNanos: ms(1000), gatewayMS: 7_200_000)
        // The gateway restarted: its clock starts again near zero.
        XCTAssertEqual(jitter.observe(clientNanos: ms(1040), gatewayMS: 350), .reset)
        // The next interval is measured from the frame after the restart.
        XCTAssertEqual(jitter.observe(clientNanos: ms(1090), gatewayMS: 390), .jitter(10))
    }

    func testAFrameWithoutAStampBreaksTheChain() {
        var jitter = FrameJitter()
        _ = jitter.observe(clientNanos: ms(1000), gatewayMS: 100)
        XCTAssertEqual(jitter.observe(clientNanos: ms(1040), gatewayMS: nil), .none)
        XCTAssertEqual(jitter.observe(clientNanos: ms(1080), gatewayMS: 180), .none)
        XCTAssertEqual(jitter.observe(clientNanos: ms(1100), gatewayMS: 200), .jitter(0))
    }

    func testADeviceClockThatWentBackIsNotMeasured() {
        var jitter = FrameJitter()
        _ = jitter.observe(clientNanos: ms(1000), gatewayMS: 100)
        XCTAssertEqual(jitter.observe(clientNanos: ms(900), gatewayMS: 140), .none)
    }

    // MARK: A turn

    func testATurnThisDeviceSentIsTimedFromItsSend() throws {
        timeline.sent("r", now: ms(1000))
        let toStart = timeline.started(
            "r", timing: GatewayTiming(traceID: "abc123", tMS: 5000), replay: false, now: ms(1200), into: registry)
        XCTAssertEqual(toStart, 200)
        let first = timeline.delta("r", gatewayMS: 5300, replay: false, now: ms(1500), into: registry)
        XCTAssertTrue(first.first)
        XCTAssertEqual(first.firstTextMS, 500)
        XCTAssertEqual(first.jitterMS, 0)
        // 40 ms apart at the gateway, 70 ms apart here.
        let second = timeline.delta("r", gatewayMS: 5340, replay: false, now: ms(1570), into: registry)
        XCTAssertFalse(second.first)
        XCTAssertEqual(second.jitterMS, 30)
        // Early: a held frame catching up is recorded as no delay.
        XCTAssertEqual(timeline.delta("r", gatewayMS: 5380, replay: false, now: ms(1580), into: registry).jitterMS, 0)
        let record = try XCTUnwrap(timeline.ended("r", gatewayMS: 6000, now: ms(2230), into: registry))
        XCTAssertEqual(record, TurnRecord(
            traceID: "abc123", deltas: 3, clientMS: 1030, gatewayMS: 1000, firstTextMS: 500, worstJitterMS: 30,
            clockReset: false))
        XCTAssertEqual(timeline.recent, [record])

        XCTAssertEqual(series(.streamSendToStart).max, 200)
        XCTAssertEqual(series(.streamFirstText).max, 500)
        XCTAssertEqual(series(.streamDuration).max, 1030)
        XCTAssertEqual(series(.streamGatewayDuration).max, 1000)
        XCTAssertEqual(series(.streamDeltasPerTurn).sum, 3)
        // Start to first delta, three deltas apart, and the end.
        XCTAssertEqual(series(.streamJitter).count, 4)
        XCTAssertEqual(series(.streamJitter).max, 30)
        XCTAssertEqual(series(.streamJitterWorst).max, 30)
        XCTAssertEqual(series(.streamClockResets).count, 0)
    }

    func testAGatewayWithoutStampsStillGetsThisDevicesNumbers() throws {
        timeline.sent("r", now: ms(0))
        timeline.started("r", timing: nil, replay: false, now: ms(100), into: registry)
        XCTAssertNil(timeline.delta("r", gatewayMS: nil, replay: false, now: ms(300), into: registry).jitterMS)
        let record = try XCTUnwrap(timeline.ended("r", gatewayMS: nil, now: ms(900), into: registry))
        XCTAssertNil(record.traceID)
        XCTAssertNil(record.gatewayMS)
        XCTAssertNil(record.worstJitterMS)
        XCTAssertEqual(record.clientMS, 800)
        XCTAssertEqual(series(.streamJitter).count, 0)
        XCTAssertEqual(series(.streamJitterWorst).count, 0)
        XCTAssertEqual(series(.streamGatewayDuration).count, 0)
        XCTAssertEqual(series(.streamFirstText).max, 300)
    }

    func testAGatewayRestartMidTurnRecordsNoNonsense() throws {
        timeline.started("r", timing: GatewayTiming(tMS: 9_000_000), replay: false, now: ms(0), into: registry)
        timeline.delta("r", gatewayMS: 9_000_040, replay: false, now: ms(45), into: registry)
        // t_ms goes backwards.
        let after = timeline.delta("r", gatewayMS: 120, replay: false, now: ms(90), into: registry)
        XCTAssertNil(after.jitterMS)
        timeline.delta("r", gatewayMS: 160, replay: false, now: ms(135), into: registry)
        let record = try XCTUnwrap(timeline.ended("r", gatewayMS: 400, now: ms(380), into: registry))
        XCTAssertTrue(record.clockReset)
        // No gateway-side duration from two different clocks, and no
        // jitter of hours.
        XCTAssertNil(record.gatewayMS)
        XCTAssertEqual(series(.streamGatewayDuration).count, 0)
        XCTAssertEqual(series(.streamClockResets).count, 1)
        XCTAssertEqual(series(.streamJitter).count, 3)
        XCTAssertEqual(series(.streamJitter).max, 5)
        XCTAssertEqual(record.worstJitterMS, 5)
        XCTAssertEqual(record.clientMS, 380)
    }

    func testAnotherDevicesTurnHasNoSendTimes() throws {
        timeline.started("m", timing: GatewayTiming(tMS: 10), replay: false, now: ms(0), into: registry)
        let first = timeline.delta("m", gatewayMS: 20, replay: false, now: ms(10), into: registry)
        XCTAssertTrue(first.first)
        XCTAssertNil(first.firstTextMS)
        let record = try XCTUnwrap(timeline.ended("m", gatewayMS: 30, now: ms(20), into: registry))
        XCTAssertNil(record.firstTextMS)
        XCTAssertEqual(series(.streamSendToStart).count, 0)
        XCTAssertEqual(series(.streamFirstText).count, 0)
        XCTAssertEqual(series(.streamDuration).count, 1)
    }

    func testACatchUpTimesNothing() throws {
        timeline.sent("r", now: ms(0))
        timeline.started("r", timing: GatewayTiming(traceID: "t1", tMS: 100), replay: false, now: ms(50), into: registry)
        timeline.delta("r", gatewayMS: 140, replay: false, now: ms(90), into: registry)
        // After a reconnect the turn is sent again from its start, in a
        // burst.
        XCTAssertNil(timeline.started("r", timing: GatewayTiming(tMS: 100), replay: true, now: ms(5000), into: registry))
        timeline.delta("r", gatewayMS: 140, replay: true, now: ms(5001), into: registry)
        timeline.delta("r", gatewayMS: 900, replay: false, now: ms(5002), into: registry)
        let record = try XCTUnwrap(timeline.ended("r", gatewayMS: 950, now: ms(5050), into: registry))
        XCTAssertEqual(record.traceID, "t1")
        XCTAssertNil(record.clientMS)
        XCTAssertNil(record.gatewayMS)
        XCTAssertEqual(series(.streamDuration).count, 0)
        XCTAssertEqual(series(.streamJitterWorst).count, 0)
        // Only what was measured before the connection dropped.
        XCTAssertEqual(series(.streamJitter).count, 1)
    }

    func testFramesOfATurnNotFollowedAreIgnored() {
        XCTAssertEqual(timeline.delta("x", gatewayMS: 5, replay: false, now: ms(1), into: registry), StreamTimeline.Delta())
        XCTAssertNil(timeline.ended("x", gatewayMS: 9, now: ms(2), into: registry))
        XCTAssertTrue(timeline.recent.isEmpty)
        XCTAssertEqual(registry.snapshot().series.map(\.count).reduce(0, +), 0)
    }

    func testOnlyTheLastFewTurnsAreKept() {
        for number in 0..<(StreamTimeline.recentLimit + 3) {
            let id = "r\(number)"
            timeline.started(id, timing: GatewayTiming(traceID: "trace\(number)"), replay: false, now: ms(0), into: registry)
            timeline.ended(id, gatewayMS: nil, now: ms(1), into: registry)
        }
        XCTAssertEqual(timeline.recent.count, StreamTimeline.recentLimit)
        XCTAssertEqual(timeline.recent.first?.traceID, "trace3")
        timeline.clearRecent()
        XCTAssertTrue(timeline.recent.isEmpty)
    }

    func testMessagesThatNeverGotAReplyAreForgotten() {
        for number in 0..<(StreamTimeline.activeLimit + 5) { timeline.sent("r\(number)", now: ms(Double(number))) }
        // The oldest is gone: its start is timed as someone else's turn.
        XCTAssertNil(timeline.started("r0", timing: nil, replay: false, now: ms(100), into: registry))
        XCTAssertNotNil(timeline.started("r20", timing: nil, replay: false, now: ms(100), into: registry))
    }

    func testADroppedConnectionForgetsTheTurnsUnderWay() {
        timeline.started("r", timing: nil, replay: false, now: ms(0), into: registry)
        timeline.connectionLost()
        XCTAssertNil(timeline.ended("r", gatewayMS: nil, now: ms(10), into: registry))
    }

    // MARK: What is kept and written

    func testTheTraceIDIsNowhereInTheMetrics() throws {
        timeline.sent("request-one", now: ms(0))
        timeline.started(
            "request-one", timing: GatewayTiming(traceID: "trace-secret-1", tMS: 1), replay: false, now: ms(1), into: registry)
        timeline.delta("request-one", gatewayMS: 2, replay: false, now: ms(2), into: registry)
        timeline.ended("request-one", gatewayMS: 3, now: ms(3), into: registry)
        let text = registry.export()
        XCTAssertFalse(text.contains("trace-secret-1"))
        XCTAssertFalse(text.contains("request-one"))
        // The turn's own line names it as a correlation id.
        let line = try XCTUnwrap(timeline.recent.first?.line)
        XCTAssertTrue(line.hasPrefix("correlation_id=trace-secret-1 deltas=1 client_ms=2.000 gateway_ms=2.000"), line)
        XCTAssertFalse(line.contains("request-one"))
    }

    // MARK: Cost

    /// What the instrumentation adds to one `stream_delta`: the turn found
    /// by its id, the delta counted, its jitter worked out and recorded in
    /// the registry (one lock, one bucket). The number is printed. The
    /// bound is there to catch work that grows with the reply, not to hold
    /// a debug build under sanitizers on a loaded machine to a budget.
    func testTheCostPerDeltaIsNegligible() {
        let registry = MetricsRegistry()
        var timeline = StreamTimeline()
        timeline.sent("req_3F2504E0-4F89-11D3-9A0C-0305E82C3301", now: registry.now())
        timeline.started(
            "req_3F2504E0-4F89-11D3-9A0C-0305E82C3301", timing: GatewayTiming(tMS: 0), replay: false,
            now: registry.now(), into: registry)
        let count = 200_000
        // The id as each frame brings it: another string with the same text.
        let ids = (0..<8).map { _ in String(decoding: Array("req_3F2504E0-4F89-11D3-9A0C-0305E82C3301".utf8), as: UTF8.self) }
        let start = DispatchTime.now().uptimeNanoseconds
        for index in 0..<count {
            timeline.delta(ids[index & 7], gatewayMS: index, replay: false, now: registry.now(), into: registry)
        }
        let perDelta = Double(DispatchTime.now().uptimeNanoseconds - start) / Double(count)
        print("per-delta instrumentation: \(Int(perDelta)) ns (\(count) deltas)")
        XCTAssertEqual(registry.snapshot().series(.streamJitter)?.count, UInt64(count))
        XCTAssertLessThan(perDelta, 50000, "more than 50 µs per delta")
    }

    /// What reading `t_ms` adds to decoding one `stream_delta`: the same
    /// frame with and without the field. Printed, not bounded.
    func testTheCostOfReadingTheStampIsPrinted() throws {
        let plain = Data(#"{"type":"stream_delta","session_key":"s-1","request_id":"req_1","delta":"some text "}"#.utf8)
        let stamped = Data(
            #"{"type":"stream_delta","session_key":"s-1","request_id":"req_1","delta":"some text ","t_ms":120090}"#.utf8)
        let count = 20000
        func each(_ data: Data) throws -> Double {
            let start = DispatchTime.now().uptimeNanoseconds
            for _ in 0..<count { _ = try WireCodec.decode(data) }
            return Double(DispatchTime.now().uptimeNanoseconds - start) / Double(count)
        }
        _ = try each(plain) // warm
        let without = try each(plain)
        let with = try each(stamped)
        print("stream_delta decode: \(Int(without)) ns without t_ms, \(Int(with)) ns with (\(count) frames each)")
        guard case .streamDelta(let delta) = try WireCodec.decode(stamped) else { return XCTFail("not a delta") }
        XCTAssertEqual(delta.timing, GatewayTiming(tMS: 120_090))
    }
}
