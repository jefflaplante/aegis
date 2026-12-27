@testable import AegisFocus
import XCTest

/// The payloads Conduit sends to the Live Activity, from the same file its
/// own tests pin (internal/push/testdata/focus_activity.json), read as
/// ActivityKit reads them.
final class FocusLiveStateTests: XCTestCase {
    private let at = Date(timeIntervalSince1970: 1_767_711_600)

    private func pushed(_ name: String) throws -> FocusLiveState {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures/focus_activity", withExtension: "json"))
        let all = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: [String: Any]])
        let aps = try XCTUnwrap(all[name]?["aps"] as? [String: Any])
        return try JSONDecoder().decode(
            FocusLiveState.self, from: JSONSerialization.data(withJSONObject: XCTUnwrap(aps["content-state"])))
    }

    private func timer(_ phase: FocusPhase, _ state: FocusTimer.State, completed: Int, counted: Bool = false) -> FocusTimer {
        FocusTimer(phase: phase, state: state, length: 1_500, span: 1_500, completed: completed, day: at, counted: counted)
    }

    func testThePushedStatesAreTheAppsOwn() throws {
        let end = at.addingTimeInterval(1_500)
        XCTAssertEqual(try pushed("start_running"), FocusLiveState(timer(.focus, .running(endsAt: end), completed: 1)))
        XCTAssertEqual(try pushed("update_paused"), FocusLiveState(timer(.focus, .paused(remaining: 750), completed: 1)))
        XCTAssertEqual(try pushed("update_break"), FocusLiveState(timer(.longBreak, .running(endsAt: end), completed: 4)))
        XCTAssertEqual(
            try pushed("update_time_up"), FocusLiveState(timer(.focus, .done(at: at), completed: 2, counted: true)))
    }

    func testATimerIsReadBackFromWhatIsShown() throws {
        let local = FocusTimer(settings: FocusSettings())
        for timer in [
            timer(.focus, .running(endsAt: at.addingTimeInterval(600)), completed: 1),
            timer(.focus, .paused(remaining: 750), completed: 3),
            timer(.shortBreak, .running(endsAt: at.addingTimeInterval(60)), completed: 2),
            timer(.longBreak, .paused(remaining: 300), completed: 4),
        ] {
            let shown = try XCTUnwrap(FocusLiveState(timer))
            let read = shown.timer(over: local, at: at)
            XCTAssertEqual(read.phase, timer.phase)
            XCTAssertEqual(read.state, timer.state)
            XCTAssertEqual(read.completed, timer.completed)
            XCTAssertTrue(try XCTUnwrap(FocusLiveState(read)).matches(shown))
        }
    }

    func testADayAheadIsKeptAndAnOldOneIsNot() {
        var timer = FocusTimer(
            phase: .focus, state: .ready, length: 1_500, span: 1_500, completed: 3,
            day: Calendar.current.startOfDay(for: at.addingTimeInterval(86_400)), counted: false)
        timer.settle(at: at)
        XCTAssertEqual(timer.completed, 3)
        timer.settle(at: at.addingTimeInterval(3 * 86_400))
        XCTAssertEqual(timer.completed, 0)
    }
}
