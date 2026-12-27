import XCTest
@testable import AegisFocus

final class FocusTimerTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()
    private let settings = FocusSettings()
    /// Noon.
    private let t0 = ISO8601DateFormatter().date(from: "2026-12-16T12:00:00Z")!

    private func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

    private func ready() -> FocusTimer {
        var timer = FocusTimer(settings: settings)
        timer.settle(at: t0, calendar: calendar)
        return timer
    }

    /// Runs the phase in hand from `minute` to its end; gives the end.
    private func complete(_ timer: inout FocusTimer, from minute: Double) -> Double {
        timer.start(at: at(minute), calendar: calendar)
        let end = minute + timer.length / 60
        timer.settle(at: at(end), calendar: calendar)
        XCTAssertTrue(timer.isDone)
        return end
    }

    func testAFreshTimerIsReadyAtTwentyFiveMinutes() {
        let timer = ready()
        XCTAssertEqual(timer.phase, .focus)
        XCTAssertEqual(timer.state, .ready)
        XCTAssertEqual(timer.remaining(at: t0), 1500)
        XCTAssertEqual(timer.session, 1)
        XCTAssertFalse(timer.isActive)
    }

    func testStartPauseAndResumeKeepWhatIsLeft() {
        var timer = ready()
        timer.start(at: t0, calendar: calendar)
        XCTAssertEqual(timer.endsAt, at(25))
        XCTAssertEqual(timer.remaining(at: at(7)), 18 * 60)
        timer.pause(at: at(7), calendar: calendar)
        XCTAssertEqual(timer.state, .paused(remaining: 18 * 60))
        // An hour later nothing has run out.
        XCTAssertEqual(timer.remaining(at: at(67)), 18 * 60)
        timer.start(at: at(67), calendar: calendar)
        XCTAssertEqual(timer.endsAt, at(85))
    }

    func testStartingTwiceOrPausingWhileReadyChangesNothing() {
        var timer = ready()
        timer.pause(at: t0, calendar: calendar)
        XCTAssertEqual(timer.state, .ready)
        timer.start(at: t0, calendar: calendar)
        timer.start(at: at(3), calendar: calendar)
        XCTAssertEqual(timer.endsAt, at(25))
    }

    func testTheEndIsDoneSinceTheEndAndNeverNegative() {
        var timer = ready()
        timer.start(at: t0, calendar: calendar)
        XCTAssertEqual(timer.remaining(at: at(90)), 0)
        timer.settle(at: at(90), calendar: calendar)
        XCTAssertEqual(timer.state, .done(at: at(25)))
        XCTAssertEqual(timer.remaining(at: at(90)), 0)
        XCTAssertEqual(timer.completed, 1)
        // Looked at again, it is not counted again.
        timer.settle(at: at(91), calendar: calendar)
        XCTAssertEqual(timer.completed, 1)
        XCTAssertEqual(timer.next, .shortBreak)
    }

    func testAPauseAfterTheEndIsDone() {
        var timer = ready()
        timer.start(at: t0, calendar: calendar)
        timer.pause(at: at(26), calendar: calendar)
        XCTAssertTrue(timer.isDone)
    }

    func testTheNextPhaseNeverStartsByItself() {
        var timer = ready()
        let end = complete(&timer, from: 0)
        timer.settle(at: at(end + 600), calendar: calendar)
        XCTAssertEqual(timer.phase, .focus)
        XCTAssertTrue(timer.isDone)
        timer.startNext(at: at(end + 601), settings: settings, calendar: calendar)
        XCTAssertEqual(timer.phase, .shortBreak)
        XCTAssertEqual(timer.endsAt, at(end + 606))
    }

    func testResetIsReadyAtFullLength() {
        var timer = ready()
        timer.start(at: t0, calendar: calendar)
        timer.extend(at: at(1), calendar: calendar)
        timer.reset(at: at(2), settings: settings, calendar: calendar)
        XCTAssertEqual(timer.state, .ready)
        XCTAssertEqual(timer.phase, .focus)
        XCTAssertEqual(timer.length, 1500)
        XCTAssertEqual(timer.completed, 0)
    }

    func testASkippedFocusIsNotCounted() {
        var timer = ready()
        timer.start(at: t0, calendar: calendar)
        timer.skip(at: at(20), settings: settings, calendar: calendar)
        XCTAssertEqual(timer.phase, .shortBreak)
        XCTAssertEqual(timer.state, .ready)
        XCTAssertEqual(timer.completed, 0)
        timer.skip(at: at(20), settings: settings, calendar: calendar)
        XCTAssertEqual(timer.phase, .focus)
    }

    func testALongBreakAfterFourAndTheCycleStartsAgain() {
        var timer = ready()
        var minute = 0.0
        for session in 1...8 {
            XCTAssertEqual(timer.phase, .focus)
            XCTAssertEqual(timer.session, (session - 1) % 4 + 1)
            XCTAssertEqual(timer.sessionsLit, (session - 1) % 4)
            minute = complete(&timer, from: minute)
            XCTAssertEqual(timer.completed, session)
            XCTAssertEqual(timer.sessionsLit, (session - 1) % 4 + 1)
            XCTAssertEqual(timer.next, session % 4 == 0 ? .longBreak : .shortBreak)
            timer.skip(at: at(minute), settings: settings, calendar: calendar)
            minute = complete(&timer, from: minute)
            XCTAssertEqual(timer.next, .focus)
            timer.skip(at: at(minute), settings: settings, calendar: calendar)
        }
    }

    /// Four are completed and the fifth is skipped: a short break.
    func testASkippedFocusAfterFourGivesAShortBreak() {
        var timer = ready()
        var minute = 0.0
        for _ in 1...4 {
            minute = complete(&timer, from: minute)
            timer.stop(at: at(minute), settings: settings, calendar: calendar)
        }
        XCTAssertEqual(timer.completed, 4)
        timer.start(at: at(minute), calendar: calendar)
        timer.skip(at: at(minute + 1), settings: settings, calendar: calendar)
        XCTAssertEqual(timer.phase, .shortBreak)
    }

    func testFiveMoreMinutesAfterTheEndCountOnce() {
        var timer = ready()
        let end = complete(&timer, from: 0)
        timer.extend(at: at(end + 1), calendar: calendar)
        XCTAssertEqual(timer.phase, .focus)
        XCTAssertEqual(timer.endsAt, at(end + 6))
        XCTAssertEqual(timer.fractionLeft(at: at(end + 1)), 1)
        XCTAssertEqual(timer.length, 1800)
        timer.settle(at: at(end + 6), calendar: calendar)
        XCTAssertTrue(timer.isDone)
        XCTAssertEqual(timer.completed, 1)
        XCTAssertEqual(timer.next, .shortBreak)
    }

    func testFiveMoreMinutesWhileRunningAndPaused() {
        var timer = ready()
        timer.extend(at: t0, calendar: calendar)
        XCTAssertEqual(timer.length, 1500, "nothing to add to while ready")
        timer.start(at: t0, calendar: calendar)
        timer.extend(at: at(10), calendar: calendar)
        XCTAssertEqual(timer.endsAt, at(30))
        XCTAssertEqual(timer.fractionLeft(at: at(15)), 0.5)
        timer.pause(at: at(20), calendar: calendar)
        timer.extend(at: at(20), calendar: calendar)
        XCTAssertEqual(timer.remaining(at: at(20)), 900)
    }

    func testStopIsAFocusReadyAndKeepsTheCount() {
        var timer = ready()
        let end = complete(&timer, from: 0)
        timer.startNext(at: at(end), settings: settings, calendar: calendar)
        timer.stop(at: at(end + 1), settings: settings, calendar: calendar)
        XCTAssertEqual(timer.phase, .focus)
        XCTAssertEqual(timer.state, .ready)
        XCTAssertEqual(timer.completed, 1)
        XCTAssertEqual(timer.session, 2)
    }

    func testTheCountStartsAgainOnANewDay() {
        var timer = ready()
        let end = complete(&timer, from: 0)
        timer.settle(at: at(end + 24 * 60), calendar: calendar)
        XCTAssertTrue(timer.isDone)
        XCTAssertEqual(timer.completed, 0)
        XCTAssertEqual(timer.session, 0)
        XCTAssertEqual(timer.next, .shortBreak)
    }

    /// A focus over midnight belongs to the day it ends on.
    func testAFocusOverMidnightCountsForTheNewDay() {
        var timer = ready()
        _ = complete(&timer, from: 0)
        timer.stop(at: at(30), settings: settings, calendar: calendar)
        timer.start(at: at(11 * 60 + 50), calendar: calendar)
        timer.settle(at: at(12 * 60 + 15), calendar: calendar)
        XCTAssertTrue(timer.isDone)
        XCTAssertEqual(timer.completed, 1)
    }

    func testAPresetIsPickedOnlyWhileReady() {
        var timer = ready()
        timer.select(.longBreak, settings: settings)
        XCTAssertEqual(timer.length, 900)
        timer.start(at: t0, calendar: calendar)
        timer.select(.focus, settings: settings)
        XCTAssertEqual(timer.phase, .longBreak)
    }

    func testNewLengthsWaitForTheNextPhase() {
        var longer = settings
        longer.focusMinutes = 50
        var timer = ready()
        timer.start(at: t0, calendar: calendar)
        timer.apply(longer)
        XCTAssertEqual(timer.endsAt, at(25))
        timer.reset(at: at(1), settings: longer, calendar: calendar)
        XCTAssertEqual(timer.length, 3000)
        timer.apply(settings)
        XCTAssertEqual(timer.length, 1500)
    }

    func testTheRingEmptiesAndStaysWithinItself() {
        var timer = ready()
        XCTAssertEqual(timer.fractionLeft(at: t0), 1)
        timer.start(at: t0, calendar: calendar)
        XCTAssertEqual(timer.fractionLeft(at: at(12.5)), 0.5, accuracy: 0.0001)
        XCTAssertEqual(timer.fractionLeft(at: at(40)), 0)
        // The clock set back: full, not more than full.
        XCTAssertEqual(timer.fractionLeft(at: at(-10)), 1)
    }

    /// What an alarm set at the start will say at the end.
    func testTheEndIsKnownBeforehand() {
        var timer = ready()
        var minute = 0.0
        for _ in 1...3 {
            minute = complete(&timer, from: minute)
            timer.stop(at: at(minute), settings: settings, calendar: calendar)
        }
        timer.start(at: at(minute), calendar: calendar)
        XCTAssertEqual(timer.next, .shortBreak)
        XCTAssertEqual(timer.finished(calendar: calendar).next, .longBreak)
        XCTAssertEqual(timer.finished(calendar: calendar).session, 4)
        XCTAssertTrue(timer.isRunning)
    }

    func testTheStepsOfALength() {
        XCTAssertEqual([1, 9, 10, 12, 25, 180].map { FocusSettings.stepped($0, up: true) }, [2, 10, 15, 15, 30, 180])
        XCTAssertEqual([1, 5, 10, 12, 25, 180].map { FocusSettings.stepped($0, up: false) }, [1, 4, 9, 10, 20, 175])
    }

    func testLengthsAreHeldToWhatIsOffered() throws {
        let odd = try JSONDecoder().decode(FocusSettings.self, from: Data(#"{"focusMinutes":0,"breakMinutes":9000}"#.utf8))
        XCTAssertEqual(odd.focusMinutes, 1)
        XCTAssertEqual(odd.breakMinutes, 180)
        XCTAssertEqual(odd.longBreakMinutes, 15)
        XCTAssertTrue(odd.sound)
    }
}
