import XCTest
@testable import AegisDesign

/// The avatar's own time: frames move it on, time not drawn does not.
final class CoreClockTests: XCTestCase {
    private let frame = 1.0 / 60

    /// An avatar that is always in view runs on the wall clock.
    func testFollowsTheDatesOfSteadyFrames() {
        var clock = CoreClock()
        let start = 800_000_000.0
        XCTAssertEqual(clock.advance(to: start), 0)
        XCTAssertEqual(clock.time, start)
        for index in 1...600 {
            let step = clock.advance(to: start + Double(index) * frame)
            XCTAssertEqual(step, frame, accuracy: 1e-6)
        }
        XCTAssertEqual(clock.time, start + 10, accuracy: 1e-4)
    }

    /// Ten minutes out of view move the motion on by one step at most, and
    /// it goes on at its usual pace from there.
    func testTimePausedIsNotSeenAsElapsed() {
        var clock = CoreClock()
        let start = 800_000_000.0
        _ = clock.advance(to: start)
        _ = clock.advance(to: start + frame)
        let before = clock.time

        let resumed = start + frame + 600
        let step = clock.advance(to: resumed)
        XCTAssertLessThanOrEqual(step, CoreClock.longestStep)
        XCTAssertEqual(clock.time, before + step, accuracy: 1e-9)

        let next = clock.advance(to: resumed + frame)
        XCTAssertEqual(next, frame, accuracy: 1e-6)
        XCTAssertEqual(clock.time, before + step + frame, accuracy: 1e-6)
    }

    /// Several pauses add up to nothing more than their resuming steps.
    func testRepeatedPausesNeverJump() {
        var clock = CoreClock()
        var date = 1_000.0
        _ = clock.advance(to: date)
        var drawn = 0.0
        for _ in 0..<5 {
            for _ in 0..<30 {
                date += frame
                drawn += clock.advance(to: date)
            }
            date += 3_600
            let step = clock.advance(to: date)
            XCTAssertLessThanOrEqual(step, CoreClock.longestStep)
            drawn += step
        }
        XCTAssertEqual(clock.time, 1_000 + drawn, accuracy: 1e-6)
        XCTAssertLessThan(clock.time - 1_000, 5 * (30 * frame + CoreClock.longestStep) + 1e-6)
    }

    /// The same frame drawn twice (a resize) moves nothing, and neither
    /// does a wall clock that was set back.
    func testNeverRunsBackward() {
        var clock = CoreClock()
        _ = clock.advance(to: 500)
        _ = clock.advance(to: 500.05)
        let time = clock.time
        XCTAssertEqual(clock.advance(to: 500.05), 0)
        XCTAssertEqual(clock.advance(to: 100), 0)
        XCTAssertEqual(clock.time, time)
        XCTAssertEqual(clock.advance(to: 100.02), 0.02, accuracy: 1e-9)
        XCTAssertEqual(clock.time, time + 0.02, accuracy: 1e-9)
    }
}
