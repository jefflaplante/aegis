import XCTest
@testable import AegisCore

/// A clock the test moves.
private final class TestClock: @unchecked Sendable {
    var nanos: UInt64 = 1_000_000_000
    var clock: MetricsClock { { [unowned self] in self.nanos } }
    func advance(ms: Double) { nanos += UInt64(ms * 1_000_000) }
}

final class MetricsTests: XCTestCase {
    private let clock = TestClock()
    private lazy var registry = MetricsRegistry(clock: clock.clock)

    // MARK: Registry

    func testACounterAddsUp() {
        registry.add(.connectionAttempts)
        registry.add(.connectionAttempts, 4)
        registry.add(.connectionAttempts, 0)
        registry.add(.connectionAttempts, -3)
        XCTAssertEqual(registry.snapshot().series(.connectionAttempts)?.count, 5)
    }

    func testALabelledMetricKeepsASeriesPerLabel() {
        registry.add(.mediaLoads, label: .memory)
        registry.add(.mediaLoads, 2, label: .network)
        let snapshot = registry.snapshot()
        XCTAssertEqual(snapshot.series(.mediaLoads, .memory)?.count, 1)
        XCTAssertEqual(snapshot.series(.mediaLoads, .network)?.count, 2)
        XCTAssertEqual(snapshot.series(.mediaLoads, .disk)?.count, 0)
    }

    func testALabelTheMetricDoesNotDeclareIsDropped() {
        registry.add(.mediaLoads, label: .swipe)
        registry.add(.mediaLoads)
        registry.record(.streamJitter, 3, label: .disk)
        let snapshot = registry.snapshot()
        XCTAssertNil(snapshot.series(.mediaLoads, .swipe))
        XCTAssertNil(snapshot.series(.mediaLoads, MetricLabel.none))
        XCTAssertEqual(snapshot.series.map(\.count).reduce(0, +), 0)
    }

    func testAHistogramKeepsCountSumAndExtremes() throws {
        for value in [4.0, 1.0, 9.0] { registry.record(.frameDecode, value, label: .streamDelta) }
        let series = try XCTUnwrap(registry.snapshot().series(.frameDecode, .streamDelta))
        XCTAssertEqual(series.count, 3)
        XCTAssertEqual(series.sum, 14)
        XCTAssertEqual(series.min, 1)
        XCTAssertEqual(series.max, 9)
    }

    func testValuesThatAreNotMeasurementsAreDropped() {
        registry.record(.streamJitter, -1)
        registry.record(.streamJitter, .nan)
        registry.record(.streamJitter, .infinity)
        XCTAssertEqual(registry.snapshot().series(.streamJitter)?.count, 0)
    }

    func testTheInjectedClockTimesAnInterval() throws {
        let start = registry.now()
        clock.advance(ms: 12.5)
        XCTAssertEqual(registry.record(.historyPage, since: start), 12.5)
        let series = try XCTUnwrap(registry.snapshot().series(.historyPage))
        XCTAssertEqual(series.max, 12.5)
        XCTAssertEqual(MetricsRegistry.milliseconds(from: 9, to: 3), 0)
    }

    func testResetForgetsEverythingAndRestartsTheWindow() {
        registry.add(.connectionAttempts)
        registry.record(.streamJitter, 20)
        clock.advance(ms: 3000)
        XCTAssertEqual(registry.snapshot().window, 3)
        registry.reset()
        clock.advance(ms: 500)
        let snapshot = registry.snapshot()
        XCTAssertEqual(snapshot.window, 0.5)
        XCTAssertEqual(snapshot.series.map(\.count).reduce(0, +), 0)
        XCTAssertEqual(snapshot.series(.streamJitter)?.max, 0)
        XCTAssertEqual(snapshot.series(.streamJitter)?.p95, 0)
        // And it records again afterwards.
        registry.record(.streamJitter, 2)
        XCTAssertEqual(registry.snapshot().series(.streamJitter)?.min, 2)
    }

    func testEveryDeclaredSeriesIsInTheSnapshotOnce() {
        let series = registry.snapshot().series
        let expected = Metric.allCases.reduce(0) { $0 + $1.descriptor.labels.count }
        XCTAssertEqual(series.count, expected)
        XCTAssertEqual(Set(series.map { "\($0.metric.name)/\($0.label.name)" }).count, expected)
    }

    // MARK: Buckets and percentiles

    func testAValueOnAnEdgeBelongsToThatEdgesBucket() {
        let edges = MetricBuckets.milliseconds
        XCTAssertEqual(MetricBuckets.index(of: 0, in: edges), 0)
        XCTAssertEqual(MetricBuckets.index(of: 0.05, in: edges), 0)
        XCTAssertEqual(MetricBuckets.index(of: 0.051, in: edges), 1)
        XCTAssertEqual(MetricBuckets.index(of: 16, in: edges), edges.firstIndex(of: 16))
        XCTAssertEqual(MetricBuckets.index(of: 16.001, in: edges), edges.firstIndex(of: 33))
        XCTAssertEqual(MetricBuckets.index(of: 60000, in: edges), edges.count - 1)
        // Above every edge: the overflow bucket.
        XCTAssertEqual(MetricBuckets.index(of: 60001, in: edges), edges.count)
        XCTAssertLessThan(edges.count, MetricBuckets.stride)
        XCTAssertLessThan(MetricBuckets.sizes.count, MetricBuckets.stride)
    }

    func testEdgesRise() {
        for edges in [MetricBuckets.milliseconds, MetricBuckets.sizes] {
            XCTAssertEqual(edges, edges.sorted())
            XCTAssertEqual(Set(edges).count, edges.count)
        }
    }

    func testPercentilesOfOneValueAreThatValue() throws {
        registry.record(.streamJitter, 7)
        let series = try XCTUnwrap(registry.snapshot().series(.streamJitter))
        XCTAssertEqual(series.p50, 7)
        XCTAssertEqual(series.p95, 7)
        XCTAssertEqual(series.max, 7)
    }

    func testPercentilesArePlacedWithinTheirBucket() throws {
        // Ten values in the (50, 100] bucket: the median is the fifth of
        // ten, half way up the bucket; the 95th is the tenth, at its top,
        // held to the largest value seen.
        for value in stride(from: 55.0, through: 100, by: 5) { registry.record(.streamDuration, value) }
        let series = try XCTUnwrap(registry.snapshot().series(.streamDuration))
        XCTAssertEqual(series.count, 10)
        XCTAssertEqual(series.p50, 75)
        XCTAssertEqual(series.p95, 100)
    }

    func testPercentilesAcrossBuckets() throws {
        // 90 fast and 10 slow: the median is among the fast, the 95th
        // among the slow.
        for _ in 0..<90 { registry.record(.streamFlushApply, 0.4) }
        for _ in 0..<10 { registry.record(.streamFlushApply, 20) }
        let series = try XCTUnwrap(registry.snapshot().series(.streamFlushApply))
        XCTAssertEqual(series.p50, 0.4)
        XCTAssertGreaterThan(series.p95, 16)
        XCTAssertLessThanOrEqual(series.p95, 20)
        XCTAssertEqual(series.max, 20)
    }

    func testTheOverflowBucketEndsAtTheLargestValue() throws {
        registry.record(.streamDuration, 70_000)
        registry.record(.streamDuration, 90_000)
        let series = try XCTUnwrap(registry.snapshot().series(.streamDuration))
        XCTAssertEqual(series.max, 90_000)
        XCTAssertEqual(series.p95, 90_000)
        XCTAssertGreaterThanOrEqual(series.p50, 70_000)
    }

    func testPercentileOfNothingIsZero() {
        XCTAssertEqual(MetricsRegistry.percentile(0.5, buckets: [0, 0], edges: [1], count: 0, min: 0, max: 0), 0)
    }

    // MARK: Export

    func testTheExportFormat() {
        registry.add(.connectionAttempts, 2)
        registry.record(.frameDecode, 0.5, label: .streamDelta)
        registry.record(.frameDecode, 0.5, label: .streamDelta)
        clock.advance(ms: 1500)
        let text = registry.export()
        let lines = text.components(separatedBy: "\n")
        XCTAssertEqual(Array(lines.prefix(3)), [
            "# aegis client metrics v1",
            "# window_s 1.500",
            "# durations in ms on this device's clock; sizes in bytes or items; fixed labels only",
        ])
        XCTAssertTrue(text.hasSuffix("\n"))
        XCTAssertTrue(text.contains("""
            # HELP connection_attempts_total Socket connects started.
            # TYPE connection_attempts_total counter count
            connection_attempts_total 2

            """))
        XCTAssertTrue(text.contains("""
            # TYPE frame_decode_ms histogram ms
            frame_decode_ms{label="stream_delta"} count=2 sum=1.000 p50=0.500 p95=0.500 max=0.500

            """))
        // A labelled series with nothing in it is left out; a metric
        // without labels is always there.
        XCTAssertFalse(text.contains(#"frame_decode_ms{label="stream_end"}"#))
        XCTAssertTrue(text.contains("stream_jitter_ms count=0 sum=0.000 p50=0.000 p95=0.000 max=0.000\n"))
        XCTAssertTrue(text.contains("connection_reconnects_total 0\n"))
    }

    func testNumbersDoNotFollowTheLocale() {
        XCTAssertEqual(MetricsSnapshot.number(1234.5), "1234.500")
    }

    // MARK: Hygiene

    /// The whole fixed set. A metric or a label added, renamed or removed
    /// fails here until this list says so too: what can be exported is
    /// decided in review, not where something is recorded.
    private static let declaredNames: Set<String> = [
        "connection_attempts_total", "connection_reconnects_total", "connection_handshake_ms",
        "connection_first_frame_ms", "connection_ready_ms", "connection_lan_check_ms", "frame_decode_ms", "frame_bytes", "stream_send_to_start_ms",
        "stream_first_text_ms", "stream_duration_ms", "stream_gateway_duration_ms", "stream_deltas_per_turn",
        "stream_flush_wait_ms", "stream_flush_late_ms", "stream_flush_apply_ms", "stream_flush_bytes", "stream_flush_deltas",
        "stream_jitter_ms", "stream_jitter_worst_ms", "stream_clock_resets_total", "render_markdown_blocks_ms",
        "render_markdown_blocks_bytes", "render_markdown_inline_ms", "render_markdown_inline_bytes",
        "history_page_ms", "history_page_queue_ms", "history_page_round_trip_ms", "history_page_apply_ms", "history_page_merge_ms",
        "history_page_rows", "history_catch_up_threads_total", "history_own_turn_page_total",
        "media_loads_total", "media_load_ms", "media_load_bytes", "media_image_decode_ms",
        "media_image_decode_bytes", "camera_snapshot_ms", "camera_snapshot_bytes",
        "camera_snapshot_failures_total", "entity_state_ms", "entity_state_entities", "home_cache_write_ms",
        "home_cache_bytes", "sheet_opens_total", "sheet_open_ms", "sheet_open_tap_wait_ms", "sheet_open_queue_ms",
        "sheet_open_round_trip_ms", "sheet_open_main_wait_ms", "sheet_open_build_ms", "sheet_open_draw_ms", "sheet_open_bytes", "thread_switch_ms", "main_hitch_ms", "main_hitch_streaming_ms",
        "main_pass_ms", "publishes_total", "view_bodies_total",
        "ridgeline_frame_ms", "ridgeline_gpu_ms", "ridgeline_spectrum_ms",
    ]
    private static let declaredLabels: Set<String> = [
        "none", "stream_start", "stream_delta", "stream_end", "tool_event", "entity_state", "surface_op",
        "thread_history", "thread_op", "session_info", "other", "invalid", "memory", "disk", "network", "joined",
        "failed", "read", "skipped", "read_after_list", "applied", "select", "swipe", "growing", "settled",
        "model", "transcript", "entities", "cameras", "voice", "interface", "home", "tile", "canvas", "chat",
        "opened", "no_answer", "closed", "direct", "tailnet", "lan", "lan_plain",
    ]

    func testTheDeclaredSetIsTheFixedSet() {
        XCTAssertEqual(Set(Metric.allCases.map(\.name)), Self.declaredNames)
        XCTAssertEqual(Metric.allCases.count, Self.declaredNames.count, "two metrics share a name")
        XCTAssertEqual(Set(MetricLabel.allCases.map(\.name)), Self.declaredLabels)
        XCTAssertEqual(MetricLabel.allCases.count, Self.declaredLabels.count, "two labels share a name")
    }

    func testNamesLabelsAndUnitsHaveAFixedShape() {
        let shape = try! NSRegularExpression(pattern: "^[a-z][a-z0-9_]{1,47}$")
        func fits(_ text: String) -> Bool {
            shape.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
        }
        for metric in Metric.allCases {
            let descriptor = metric.descriptor
            XCTAssertTrue(fits(descriptor.name), descriptor.name)
            XCTAssertFalse(descriptor.labels.isEmpty, descriptor.name)
            XCTAssertFalse(descriptor.help.isEmpty, descriptor.name)
            XCTAssertFalse(descriptor.help.contains("\n"), descriptor.name)
            // The name says what the numbers are.
            switch descriptor.unit {
            case .count: XCTAssertTrue(descriptor.name.hasSuffix("_total"), descriptor.name)
            case .milliseconds: XCTAssertTrue(descriptor.name.hasSuffix("_ms"), descriptor.name)
            case .bytes: XCTAssertTrue(descriptor.name.hasSuffix("_bytes"), descriptor.name)
            case .items: break
            }
            XCTAssertEqual(descriptor.kind, descriptor.unit == .count ? .counter : .histogram)
            // Labelled or not, never both.
            if descriptor.labels.contains(MetricLabel.none) { XCTAssertEqual(descriptor.labels, [MetricLabel.none]) }
        }
        for label in MetricLabel.allCases { XCTAssertTrue(fits(label.name), label.name) }
    }

    /// With every series recorded in, each line of the export is a
    /// comment or a declared name with a declared label and numbers:
    /// nothing else can be written.
    func testTheExportHoldsOnlyDeclaredNamesLabelsAndNumbers() throws {
        for metric in Metric.allCases {
            for label in MetricLabel.allCases {
                registry.add(metric, 3, label: label)
                registry.record(metric, 12.25, label: label)
            }
        }
        let line = try NSRegularExpression(
            pattern: #"^([a-z][a-z0-9_]*)(?:\{label="([a-z_]+)"\})?((?: (?:[a-z0-9]+=)?[0-9]+(?:\.[0-9]{3})?)+)$"#)
        var seen: Set<String> = []
        for text in registry.export().split(separator: "\n").map(String.init) where !text.hasPrefix("#") {
            let match = try XCTUnwrap(line.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), text)
            let name = (text as NSString).substring(with: match.range(at: 1))
            XCTAssertTrue(Self.declaredNames.contains(name), text)
            let labelled = match.range(at: 2).location != NSNotFound
            let label = labelled ? (text as NSString).substring(with: match.range(at: 2)) : "none"
            XCTAssertTrue(Self.declaredLabels.contains(label), text)
            let metric = try XCTUnwrap(Metric.allCases.first { $0.name == name })
            XCTAssertTrue(metric.descriptor.labels.map(\.name).contains(label), text)
            seen.insert("\(name)/\(label)")
        }
        XCTAssertEqual(seen.count, Metric.allCases.reduce(0) { $0 + $1.descriptor.labels.count })
        // The comments are the header and the declared help and type.
        let known = Set(Metric.allCases.flatMap { metric -> [String] in
            let descriptor = metric.descriptor
            return [
                "# HELP \(descriptor.name) \(descriptor.help)",
                "# TYPE \(descriptor.name) \(descriptor.kind.rawValue) \(descriptor.unit.rawValue)",
            ]
        })
        for text in registry.export().split(separator: "\n").map(String.init).dropFirst(3) where text.hasPrefix("#") {
            XCTAssertTrue(known.contains(text), text)
        }
    }

    func testEveryFrameTypeHasAFrameLabel() throws {
        let frames: [(String, MetricLabel)] = [
            (#"{"type":"stream_start","session_key":"s","request_id":"r"}"#, .streamStart),
            (#"{"type":"stream_delta","session_key":"s","request_id":"r","delta":"d"}"#, .streamDelta),
            (#"{"type":"stream_end","session_key":"s","request_id":"r","content":"c"}"#, .streamEnd),
            (#"{"type":"entity_state"}"#, .entityState),
            (#"{"type":"health_check"}"#, .otherFrame),
            (#"{"type":"something_new"}"#, .otherFrame),
        ]
        for (raw, label) in frames {
            let frame = try WireCodec.decode(Data(raw.utf8))
            XCTAssertEqual(frame.metricLabel, label, raw)
            XCTAssertTrue(Metric.frameDecode.descriptor.labels.contains(frame.metricLabel))
        }
    }
}
