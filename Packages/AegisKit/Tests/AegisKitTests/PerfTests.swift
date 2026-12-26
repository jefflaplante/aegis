import AegisCore
@testable import AegisScene
import XCTest
@testable import AegisKit

/// The facade over the registry and the signposts. The registry is the
/// app's shared one, so these compare before and after and never reset it.
final class PerfTests: XCTestCase {
    private func series(_ metric: Metric, _ label: MetricLabel = .none) -> MetricSeries {
        Perf.registry.snapshot().series(metric, label)!
    }

    func testASpanRecordsItsDurationAndItsSizeUnderTheLabel() {
        let before = (series(.frameDecode, .toolEvent), series(.frameBytes, .toolEvent))
        let elapsed = Perf.end(Perf.begin(.frameDecode), label: .toolEvent, size: 512)
        XCTAssertGreaterThanOrEqual(elapsed, 0)
        XCTAssertEqual(series(.frameDecode, .toolEvent).count, before.0.count + 1)
        XCTAssertEqual(series(.frameBytes, .toolEvent).count, before.1.count + 1)
        XCTAssertEqual(series(.frameBytes, .toolEvent).sum, before.1.sum + 512)
    }

    func testASizeWithoutLabelsIsKeptOnce() {
        // The duration is by outcome; the number of devices is not.
        let before = (series(.entityState, .skipped), series(.entityStateEntities))
        Perf.end(Perf.begin(.entityState), label: .skipped, size: 4)
        XCTAssertEqual(series(.entityState, .skipped).count, before.0.count + 1)
        XCTAssertEqual(series(.entityStateEntities).sum, before.1.sum + 4)
    }

    func testWorkThatFailedIsNotMeasured() {
        let before = series(.cameraSnapshot)
        XCTAssertEqual(Perf.end(Perf.begin(.cameraSnapshot), size: 9, measured: false), 0)
        XCTAssertEqual(series(.cameraSnapshot), before)
    }

    func testEverySpanBelongsToItsMetricsArea() {
        let spans: [(Perf.Span, MetricArea)] = [
            (.frameDecode, .decode), (.streamFlush, .stream), (.markdownBlocks, .render), (.markdownInline, .render),
            (.mediaLoad, .media), (.imageDecode, .media), (.cameraSnapshot, .media), (.entityState, .entities),
            (.homeCacheWrite, .home),
        ]
        for (span, area) in spans {
            XCTAssertEqual(span.duration.descriptor.area, area, "\(span.name)")
            XCTAssertEqual(span.duration.descriptor.unit, .milliseconds, "\(span.name)")
            XCTAssertEqual(span.size?.descriptor.area, area, "\(span.name)")
        }
        XCTAssertFalse(Perf.subsystem.isEmpty)
    }

    func testTheCopiedTextNamesTraceIDsAsCorrelationIDs() {
        let registry = MetricsRegistry(clock: { 0 })
        let turn = TurnRecord(
            traceID: "0af7651916cd43dd", deltas: 12, clientMS: 900, gatewayMS: 880, firstTextMS: 310, worstJitterMS: 14,
            clockReset: false)
        let text = AppModel.diagnosticsText(registry.snapshot(), turns: [turn])
        XCTAssertTrue(text.hasPrefix("# aegis client metrics v1\n"))
        XCTAssertTrue(text.contains("# last turns, newest first; correlation_id is the gateway's trace_id"))
        XCTAssertTrue(text.hasSuffix(
            "turn correlation_id=0af7651916cd43dd deltas=12 client_ms=900.000 gateway_ms=880.000 first_text_ms=310.000 worst_jitter_ms=14.000 hitches=0\n"))
        // Without turns, the metrics alone.
        XCTAssertEqual(AppModel.diagnosticsText(registry.snapshot(), turns: []), registry.export())
    }

    func testNumbersShortEnoughForAColumn() {
        XCTAssertEqual(DiagnosticsView.short(0.043), "0.04")
        XCTAssertEqual(DiagnosticsView.short(12.34), "12.3")
        XCTAssertEqual(DiagnosticsView.short(148.2), "148")
        XCTAssertEqual(DiagnosticsView.short(12_400), "12.4k")
        XCTAssertEqual(DiagnosticsView.short(2_500_000), "2.5M")
        XCTAssertEqual(DiagnosticsView.window(42), "42 s")
        XCTAssertEqual(DiagnosticsView.window(125), "2 min 5 s")
        XCTAssertEqual(DiagnosticsView.window(7300), "2 h 1 min")
    }
}
