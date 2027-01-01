import Foundation
import XCTest
@testable import AegisCore

/// A sheet's opening in its parts, and the openings that come to nothing.
final class SheetPhasesTests: XCTestCase {
    private let registry = MetricsRegistry(clock: { 0 })
    private lazy var phases = SheetPhases(registry: registry)
    private let at = Date(timeIntervalSince1970: 1_798_000_000.25)

    private func ms(_ value: Double) -> UInt64 { UInt64(value * 1_000_000) }
    private func ask(_ id: String, at now: Double, tapWait: Double? = nil) {
        phases.asked(id, now: ms(now), at: at, uptimeS: 61.9, tapWaitMS: tapWait)
    }
    private func count(_ metric: Metric, _ label: MetricLabel = .none) -> UInt64 {
        registry.snapshot().series(metric, label)?.count ?? 0
    }

    func testAnOpeningIsTimedInItsParts() throws {
        ask("a", at: 100, tapWait: 7)
        phases.sent("a", now: ms(103))
        phases.received("a", now: ms(180), bytes: 4321)
        phases.handled("a", now: ms(230))
        phases.built("a", now: ms(241))
        phases.built("a", now: ms(255))
        phases.end("a", .opened, now: ms(260))
        let record = try XCTUnwrap(phases.recent.first)
        XCTAssertEqual(record, SheetPhases.Record(
            at: at, uptimeS: 61.9, outcome: .opened, tapWaitMS: 7, queueMS: 3, roundTripMS: 77, mainWaitMS: 50,
            buildMS: 11, drawMS: 30, wait: SheetPhases.Wait(), totalMS: 160, bytes: 4321))
        XCTAssertEqual(
            record.line,
            "at=2026-12-23T04:26:40.250Z up_s=61 outcome=opened tap_wait_ms=7.0 queue_ms=3.0 round_trip_ms=77.0 main_wait_ms=50.0 build_ms=11.0 draw_ms=30.0 total_ms=160.0 bytes=4321 changes=0 redraws=0 stale=0 missing=0")
        for metric in [
            Metric.sheetOpen, .sheetOpenTapWait, .sheetOpenQueue, .sheetOpenRoundTrip, .sheetOpenMainWait,
            .sheetOpenBuild, .sheetOpenDraw, .sheetOpenBytes,
        ] { XCTAssertEqual(count(metric), 1, metric.name) }
        XCTAssertEqual(count(.sheetOpens, .opened), 1)
    }

    /// What went on until the contents were built: from the answer taken up
    /// to then, and not before or after.
    func testWhatWentOnBeforeTheContentsWereBuiltIsCounted() throws {
        ask("a", at: 0)
        phases.changed(now: ms(1))
        phases.redrawn()
        phases.builtEmpty(knowsSheet: false)
        phases.received("a", now: ms(20), bytes: 1)
        phases.handled("a", now: ms(30))
        phases.changed(now: ms(31))
        phases.changed(now: ms(32))
        phases.redrawn()
        phases.builtEmpty(knowsSheet: false)
        phases.builtEmpty(knowsSheet: true)
        phases.changed(now: ms(7000))
        phases.redrawn()
        phases.built("a", now: ms(7002))
        phases.changed(now: ms(7003))
        phases.redrawn()
        phases.end("a", .opened, now: ms(7010))
        let record = try XCTUnwrap(phases.recent.first)
        XCTAssertEqual(record.wait, SheetPhases.Wait(changes: 3, redraws: 2, stale: 1, missing: 1, lastChangeMS: 2))
        XCTAssertTrue(record.line.hasSuffix("changes=3 redraws=2 stale=1 missing=1 last_change_ms=2.0"))
    }

    /// The socket says it took the frame after the answer was read.
    func testTheSentStampMayComeLateOrNotAtAll() throws {
        ask("a", at: 0)
        phases.received("a", now: ms(20), bytes: 1)
        phases.sent("a", now: ms(25))
        phases.handled("a", now: ms(30))
        phases.end("a", .opened, now: ms(40))
        let record = try XCTUnwrap(phases.recent.first)
        XCTAssertEqual(record.queueMS, 20)
        XCTAssertEqual(record.roundTripMS, 0)
        XCTAssertEqual(record.totalMS, 40)
        XCTAssertNil(record.tapWaitMS)
        XCTAssertEqual(count(.sheetOpenTapWait), 0)
    }

    func testASheetClosedBeforeItsAnswerIsCountedAndNotTimed() throws {
        ask("a", at: 0)
        phases.sent("a", now: ms(2))
        phases.end(nil, .closed, now: ms(50))
        // Its answer comes after all: nobody waits for it.
        phases.received("a", now: ms(60), bytes: 9)
        phases.handled("a", now: ms(61))
        phases.end("a", .opened, now: ms(70))
        XCTAssertEqual(phases.recent.count, 1)
        let record = try XCTUnwrap(phases.recent.first)
        XCTAssertEqual(record.outcome, .closed)
        XCTAssertEqual(record.queueMS, 2)
        XCTAssertNil(record.roundTripMS)
        XCTAssertNil(record.drawMS)
        XCTAssertEqual(count(.sheetOpens, .closed), 1)
        XCTAssertEqual(count(.sheetOpens, .opened), 0)
        XCTAssertEqual(count(.sheetOpen), 0)
        XCTAssertEqual(count(.sheetOpenBytes), 0)
    }

    /// Its answer was there and its contents never were: the line says so.
    func testASheetThatNeverShowedItsAnswerSaysHowFarItGot() throws {
        ask("a", at: 0)
        phases.received("a", now: ms(80), bytes: 9)
        phases.handled("a", now: ms(82))
        phases.end(nil, .closed, now: ms(20_000))
        let record = try XCTUnwrap(phases.recent.first)
        XCTAssertEqual(record.mainWaitMS, 2)
        XCTAssertNil(record.buildMS)
        XCTAssertNil(record.drawMS)
        XCTAssertEqual(record.totalMS, 20_000)
    }

    func testAnAnswerAfterItWasGivenUpOnSaysHowLateItWas() throws {
        ask("a", at: 0)
        phases.end("a", .noAnswer, now: ms(10_000))
        XCTAssertNil(phases.recent.first?.lateMS)
        phases.received("a", now: ms(14_500), bytes: 77)
        phases.received("a", now: ms(15_000), bytes: 78)
        let record = try XCTUnwrap(phases.recent.first)
        XCTAssertEqual(record.lateMS, 4500)
        XCTAssertEqual(record.bytes, 77)
        XCTAssertTrue(record.line.contains("outcome=no_answer total_ms=10000.0 answer_late_ms=4500.0"), record.line)
        XCTAssertEqual(count(.sheetOpens, .noAnswer), 1)
    }

    func testFailuresAndSilenceAreCountedApart() {
        ask("a", at: 0)
        phases.end("a", .failed, now: ms(10))
        ask("b", at: 20)
        phases.end("b", .noAnswer, now: ms(10_020))
        XCTAssertEqual(count(.sheetOpens, .failed), 1)
        XCTAssertEqual(count(.sheetOpens, .noAnswer), 1)
        XCTAssertEqual(phases.recent.map(\.outcome), [.failed, .noAnswer])
        XCTAssertEqual(phases.recent.last?.totalMS, 10_000)
    }

    func testAnotherSheetEndsTheOneBeforeAndOnlyTheLastTenAreKept() {
        for index in 0..<13 { ask("r\(index)", at: Double(index)) }
        XCTAssertEqual(phases.recent.count, SheetPhases.recentLimit)
        XCTAssertEqual(count(.sheetOpens, .closed), 12)
        phases.received("r3", now: ms(20), bytes: 1)
        phases.end("r12", .opened, now: ms(30))
        XCTAssertNil(phases.recent.last?.bytes, "an answer to an earlier one is not this one's")
        phases.clearRecent()
        XCTAssertTrue(phases.recent.isEmpty)
    }
}
