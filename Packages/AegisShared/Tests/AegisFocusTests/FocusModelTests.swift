import XCTest
@testable import AegisFocus

@MainActor
final class FocusModelTests: XCTestCase {
    private final class Surface: FocusSurface {
        var seen: [FocusTimer] = []
        func focusChanged(_ timer: FocusTimer, settings: FocusSettings, rings: Bool) { seen.append(timer) }
        func settled() async {}
    }

    private var suite = ""
    private var defaults: UserDefaults!
    private var now = Date(timeIntervalSinceReferenceDate: 820_000_000)

    override func setUp() {
        suite = "focus-tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    private func launch() -> FocusModel {
        FocusModel(store: FocusStore(defaults: defaults), clock: { [unowned self] in now })
    }

    func testARunSurvivesARelaunch() {
        launch().toggle()
        now += 600
        let again = launch()
        XCTAssertTrue(again.timer.isRunning)
        XCTAssertEqual(again.timer.remaining(at: now), 900, accuracy: 0.001)
    }

    func testARelaunchPastTheEndIsDoneAndCountsOnce() {
        launch().toggle()
        now += 1_600
        XCTAssertTrue(launch().timer.isDone)
        let again = launch()
        XCTAssertTrue(again.timer.isDone)
        XCTAssertEqual(again.timer.completed, 1)
        XCTAssertEqual(again.timer.remaining(at: now), 0)
    }

    func testSettingsAreKeptAndAppliedWhileReady() {
        let model = launch()
        var settings = model.settings
        settings.focusMinutes = 40
        settings.sound = false
        model.update(settings)
        XCTAssertEqual(model.timer.length, 2_400)
        let again = launch()
        XCTAssertEqual(again.settings, settings)
        XCTAssertEqual(again.timer.length, 2_400)
    }

    func testWhatIsUnreadableIsAFreshTimer() {
        defaults.set(Data("{".utf8), forKey: FocusStore.timerKey)
        defaults.set(Data("[]".utf8), forKey: FocusStore.settingsKey)
        XCTAssertEqual(launch().timer.state, .ready)
        XCTAssertEqual(launch().settings, FocusSettings())
    }

    func testTheEndIsToldOnce() {
        let model = launch()
        var told = 0
        model.onDone = { _ in told += 1 }
        model.toggle()
        now += 1_500
        model.refresh()
        model.refresh()
        XCTAssertEqual(told, 1)
    }

    func testASurfaceIsShownWhereTheTimerIsAndEachChange() {
        let model = launch(), surface = Surface()
        model.attach(surface)
        XCTAssertEqual(surface.seen.count, 1)
        model.toggle()
        model.refresh()
        XCTAssertEqual(surface.seen.count, 2)
        model.stop()
        XCTAssertEqual(surface.seen.last?.state, .ready)
    }

    /// Buttons outside the app can be pressed late or twice.
    func testButtonsOutsideTheApp() async {
        let model = launch()
        model.toggle()
        await FocusLiveControl.perform(.next, on: model)
        XCTAssertEqual(model.timer.phase, .focus, "not over yet")
        now += 1_500
        await FocusLiveControl.perform(.toggle, on: model)
        XCTAssertTrue(model.timer.isDone, "a pause pressed too late does not start the break")
        await FocusLiveControl.perform(.next, on: model)
        await FocusLiveControl.perform(.next, on: model)
        XCTAssertEqual(model.timer.phase, .shortBreak)
        XCTAssertTrue(model.timer.isRunning)
        await FocusLiveControl.perform(.toggle, on: model)
        XCTAssertTrue(model.timer.isPaused)
        await FocusLiveControl.perform(.stop, on: model)
        XCTAssertEqual(model.timer.state, .ready)
    }

    /// The end is reached by itself, on the real clock.
    func testTheEndComesByItself() async throws {
        let start = Date()
        // The model's clock runs 1,499.8 seconds ahead once started.
        var ahead: TimeInterval = 0
        let model = FocusModel(store: FocusStore(defaults: nil), clock: { Date().addingTimeInterval(ahead) })
        model.toggle()
        ahead = 1_499.8
        model.extend() // Another wait, from the new clock: 300.2 s left.
        XCTAssertTrue(model.timer.isRunning)
        ahead += 300
        model.toggle()
        model.toggle()
        let done = expectation(description: "done")
        model.onDone = { _ in done.fulfill() }
        await fulfillment(of: [done], timeout: 5)
        XCTAssertTrue(model.timer.isDone)
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }
}
