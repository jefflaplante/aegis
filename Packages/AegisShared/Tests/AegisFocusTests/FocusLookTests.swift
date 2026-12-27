import XCTest
@testable import AegisFocus

final class FocusLookTests: XCTestCase {
    func testTheClockShowsZeroOnlyAtTheEnd() {
        XCTAssertEqual(FocusText.clock(1500), "25:00")
        XCTAssertEqual(FocusText.clock(1499.2), "25:00")
        XCTAssertEqual(FocusText.clock(1122), "18:42")
        XCTAssertEqual(FocusText.clock(0.4), "0:01")
        XCTAssertEqual(FocusText.clock(0), "0:00")
        XCTAssertEqual(FocusText.clock(-3), "0:00")
        XCTAssertEqual(FocusText.clock(6000), "100:00")
    }

    func testWhatVoiceOverSays() {
        let now = Date()
        var timer = FocusTimer()
        XCTAssertEqual(FocusText.spoken(timer, at: now), "Focus timer")
        timer.start(at: now)
        XCTAssertEqual(FocusText.spoken(timer, at: now.addingTimeInterval(378)), "Focus timer, 18 minutes left")
        XCTAssertEqual(FocusText.spoken(timer, at: now.addingTimeInterval(1_470)), "Focus timer, 1 minute left")
        timer.pause(at: now.addingTimeInterval(378))
        XCTAssertEqual(FocusText.spoken(timer, at: now), "Focus timer, paused, 18 minutes left")
    }

    func testTheLineWhenTimeIsUp() {
        let now = Date()
        var timer = FocusTimer()
        timer.start(at: now)
        timer.settle(at: now.addingTimeInterval(1500))
        XCTAssertEqual(FocusText.doneTitle(timer.phase), "Focus done")
        XCTAssertEqual(FocusText.doneLine(timer), "25 minutes. 1 of 4 today.")
        timer.startNext(at: now.addingTimeInterval(1500), settings: FocusSettings())
        timer.settle(at: now.addingTimeInterval(1800))
        XCTAssertEqual(FocusText.doneTitle(timer.phase), "Break over")
        XCTAssertEqual(FocusText.doneLine(timer), "5 minutes.")
    }

    // MARK: The tape

    func testWhatIsLeftIsUnderTheNeedle() {
        for zoom in [0, 0.3, 1] {
            let tape = FocusTape(minutes: 18.7, width: 404, zoom: zoom)
            XCTAssertEqual(tape.x(of: 18.7), 202, accuracy: 0.001)
            XCTAssertLessThan(tape.x(of: 0), 202)
        }
    }

    func testTheTwoScales() {
        let rest = FocusTape(minutes: 25, width: 404, zoom: 0)
        XCTAssertEqual(rest.x(of: 26) - rest.x(of: 25), 9, accuracy: 0.001)
        XCTAssertEqual(rest.marks.filter(\.whole).map(\.minutes), [5, 10, 15, 20, 25, 30, 35, 40, 45])
        let run = FocusTape(minutes: 25, width: 404, zoom: 1)
        XCTAssertEqual(run.x(of: 26) - run.x(of: 25), 36, accuracy: 0.001)
        XCTAssertEqual(run.marks.filter(\.whole).map(\.minutes), Array(20...30).map(Double.init))
        // A mark every ten seconds.
        XCTAssertEqual(run.marks[1].minutes - run.marks[0].minutes, 1.0 / 6, accuracy: 0.0001)
    }

    func testTheTapeEndsAtZeroAndStaysInItsWidth() {
        for zoom in [0.0, 1] {
            let marks = FocusTape(minutes: 1, width: 300, zoom: zoom).marks
            XCTAssertEqual(marks.first?.minutes, 0)
            XCTAssertTrue(marks.allSatisfy { $0.x >= 0 && $0.x <= 300 })
        }
        XCTAssertTrue(FocusTape(minutes: 5, width: 0, zoom: 1).marks.isEmpty)
    }

    /// A second moves the running tape 0.6 points to the right.
    func testTheTapeGlides() {
        let before = FocusTape(minutes: 20, width: 404, zoom: 1)
        let after = FocusTape(minutes: 20 - 1.0 / 60, width: 404, zoom: 1)
        XCTAssertEqual(after.x(of: 19) - before.x(of: 19), 0.6, accuracy: 0.0001)
    }

    func testTheScaleEasesAndArrives() {
        XCTAssertEqual(FocusTape.eased(from: 0, to: 1, seconds: 0), 0)
        let half = FocusTape.eased(from: 0, to: 1, seconds: 0.2)
        XCTAssertTrue(half > 0.5 && half < 1)
        XCTAssertEqual(FocusTape.eased(from: 0, to: 1, seconds: 2), 1)
    }

    // MARK: Ticks

    func testTicksFallOnTheTimersOwnSeconds() throws {
        let now = Date(), end = now.addingTimeInterval(61.4)
        XCTAssertEqual(try XCTUnwrap(FocusTick.delay(from: now, to: end, every: 1)), 0.4, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(FocusTick.delay(from: now, to: end, every: 5)), 1.4, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(FocusTick.delay(from: now.addingTimeInterval(61), to: end, every: 1)), 0.4, accuracy: 0.001)
        XCTAssertNil(FocusTick.delay(from: end, to: end, every: 1))
    }
}
