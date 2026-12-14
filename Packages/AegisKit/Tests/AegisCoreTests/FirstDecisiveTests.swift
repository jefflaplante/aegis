import XCTest
@testable import AegisCore

final class FirstDecisiveTests: XCTestCase {
    /// A stand-in for the connection's states.
    private enum Link: Equatable, Sendable {
        case connecting, retrying, online, failed
    }

    /// True when online, false when it will not retry, nil while it may
    /// still come up: what a caller waiting for the gateway asks.
    @Sendable private static func reached(_ link: Link) -> Bool? {
        switch link {
        case .online: return true
        case .failed: return false
        case .connecting, .retrying: return nil
        }
    }

    private func states() -> (AsyncStream<Link>, AsyncStream<Link>.Continuation) {
        var continuation: AsyncStream<Link>.Continuation!
        let stream = AsyncStream<Link>(bufferingPolicy: .bufferingNewest(1)) { continuation = $0 }
        return (stream, continuation)
    }

    func testAlreadyOnlineAnswersAtOnce() async {
        let (stream, continuation) = states()
        continuation.yield(.online)
        let started = Date()
        let outcome = await FirstDecisive.outcome(in: stream, timeout: 5, decide: Self.reached)
        XCTAssertEqual(outcome, true)
        XCTAssertLessThan(Date().timeIntervalSince(started), 2, "no wait for the timeout")
    }

    func testBecomesOnlineAfterStatesThatSettleNothing() async {
        let (stream, continuation) = states()
        continuation.yield(.connecting)
        Task {
            try? await Task.sleep(nanoseconds: 30_000_000)
            continuation.yield(.retrying)
            try? await Task.sleep(nanoseconds: 30_000_000)
            continuation.yield(.online)
        }
        let outcome = await FirstDecisive.outcome(in: stream, timeout: 5, decide: Self.reached)
        XCTAssertEqual(outcome, true)
    }

    func testAFailureAnswersWithoutWaitingForTheTimeout() async {
        let (stream, continuation) = states()
        continuation.yield(.connecting)
        Task {
            try? await Task.sleep(nanoseconds: 30_000_000)
            continuation.yield(.failed)
        }
        let started = Date()
        let outcome = await FirstDecisive.outcome(in: stream, timeout: 5, decide: Self.reached)
        XCTAssertEqual(outcome, false)
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
    }

    func testTimesOutWhenNothingSettlesIt() async {
        let (stream, continuation) = states()
        continuation.yield(.connecting)
        let started = Date()
        let outcome = await FirstDecisive.outcome(in: stream, timeout: 0.1, decide: Self.reached)
        XCTAssertNil(outcome)
        let waited = Date().timeIntervalSince(started)
        XCTAssertGreaterThanOrEqual(waited, 0.09)
        XCTAssertLessThan(waited, 2)
        // A value after the timeout goes nowhere.
        continuation.yield(.online)
    }

    func testCancellingTheCallerEndsTheWait() async {
        let (stream, continuation) = states()
        continuation.yield(.connecting)
        let waiting = Task { await FirstDecisive.outcome(in: stream, timeout: 30, decide: Self.reached) }
        try? await Task.sleep(nanoseconds: 50_000_000)
        let started = Date()
        waiting.cancel()
        let outcome = await waiting.value
        XCTAssertNil(outcome)
        XCTAssertLessThan(Date().timeIntervalSince(started), 2, "not the thirty seconds of the timeout")
    }

    func testASequenceThatEndsAnswersNil() async {
        let (stream, continuation) = states()
        continuation.yield(.connecting)
        continuation.finish()
        let outcome = await FirstDecisive.outcome(in: stream, timeout: 5, decide: Self.reached)
        XCTAssertNil(outcome)
    }

    func testASequenceThatFailsAnswersNil() async {
        struct Dropped: Error {}
        let stream = AsyncThrowingStream<Link, Error> { continuation in
            continuation.yield(.connecting)
            continuation.finish(throwing: Dropped())
        }
        let outcome = await FirstDecisive.outcome(in: stream, timeout: 5, decide: Self.reached)
        XCTAssertNil(outcome)
    }
}
