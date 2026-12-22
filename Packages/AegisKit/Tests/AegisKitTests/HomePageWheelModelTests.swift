import AegisCore
import XCTest
@testable import AegisKit

/// The page wheel under a finger: hold and turn, or tap and pick.
@MainActor
final class HomePageWheelModelTests: XCTestCase {
    private var ticks = 0

    private func makeWheel() -> HomePageWheelModel {
        let wheel = HomePageWheelModel()
        // No waiting in a test: `held()` is called by hand, and the wheel
        // folds away as soon as it settles.
        wheel.holdSeconds = 60
        wheel.settleSeconds = 0
        ticks = 0
        wheel.tick = { [weak self] in self?.ticks += 1 }
        return wheel
    }

    func testHoldingThePillOpensTheWheelOnThePageInView() {
        let wheel = makeWheel()
        wheel.touchDown(current: 3, count: 9)
        XCTAssertTrue(wheel.pressed)
        XCTAssertEqual(wheel.mode, .closed, "not before the hold")
        wheel.held()
        XCTAssertEqual(wheel.mode, .turning)
        XCTAssertEqual(wheel.selected, 3)
        XCTAssertEqual(ticks, 0)
    }

    func testDraggingTurnsContinuouslyAndTicksOncePerPage() {
        let wheel = makeWheel()
        wheel.touchDown(current: 3, count: 9)
        wheel.held()
        wheel.dragged(-11)
        XCTAssertEqual(wheel.rotation, 3.25, accuracy: 1e-9)
        XCTAssertEqual(wheel.selected, 3)
        XCTAssertEqual(ticks, 0)
        wheel.dragged(-30)
        XCTAssertEqual(wheel.selected, 4)
        XCTAssertEqual(ticks, 1)
        wheel.dragged(-40)
        XCTAssertEqual(ticks, 1, "the same page: no second tick")
        // Down again: earlier pages.
        wheel.dragged(88)
        XCTAssertEqual(wheel.selected, 1)
        XCTAssertEqual(ticks, 2)
    }

    func testLettingGoOpensThePageInTheSlotAndFoldsTheWheelAway() {
        let wheel = makeWheel()
        wheel.touchDown(current: 3, count: 9)
        wheel.held()
        wheel.dragged(-100)
        XCTAssertEqual(wheel.touchUp(), .picked(5))
        XCTAssertFalse(wheel.pressed)
        XCTAssertEqual(wheel.mode, .closed)
        XCTAssertEqual(wheel.rotation, 5, "settled on the page")
    }

    func testLettingGoWithoutTurningPicksThePageInView() {
        let wheel = makeWheel()
        wheel.touchDown(current: 3, count: 9)
        wheel.held()
        XCTAssertEqual(wheel.touchUp(), .picked(3))
        XCTAssertEqual(wheel.mode, .closed)
    }

    /// A finger already moving when the wheel comes out is not lost.
    func testMovementBeforeTheHoldCounts() {
        let wheel = makeWheel()
        wheel.touchDown(current: 3, count: 9)
        wheel.dragged(-44)
        XCTAssertEqual(wheel.mode, .closed)
        wheel.held()
        XCTAssertEqual(wheel.selected, 4)
    }

    func testTheEndsGiveALittleAndPickTheEndPage() {
        let wheel = makeWheel()
        wheel.touchDown(current: 7, count: 9)
        wheel.held()
        wheel.dragged(-500)
        XCTAssertEqual(wheel.rotation, 8.35, accuracy: 1e-9)
        XCTAssertEqual(wheel.touchUp(), .picked(8))
    }

    func testSixteenPages() {
        let wheel = makeWheel()
        wheel.touchDown(current: 0, count: 16)
        wheel.held()
        // As a finger does it: a few points at a time.
        for points in stride(from: 0.0, through: 44 * 15, by: 4) { wheel.dragged(-points) }
        XCTAssertEqual(wheel.touchUp(), .picked(15))
        XCTAssertEqual(ticks, 15)
    }

    func testAQuickTapOpensTheWheelForATapAndAnotherClosesIt() {
        let wheel = makeWheel()
        wheel.touchDown(current: 2, count: 9)
        XCTAssertEqual(wheel.touchUp(), .tapped)
        XCTAssertEqual(wheel.mode, .tapping)
        XCTAssertEqual(wheel.selected, 2)
        wheel.touchDown(current: 2, count: 9)
        XCTAssertEqual(wheel.touchUp(), .tapped)
        XCTAssertEqual(wheel.mode, .closed)
    }

    func testAPageTappedOnTheOpenWheelIsTurnedToAndTheWheelCloses() {
        let wheel = makeWheel()
        wheel.open(current: 2, count: 9)
        XCTAssertEqual(wheel.mode, .tapping)
        wheel.pick(6)
        XCTAssertEqual(wheel.rotation, 6)
        XCTAssertEqual(wheel.mode, .closed)
        // Closed: a late tap does nothing.
        wheel.pick(1)
        XCTAssertEqual(wheel.rotation, 6)
    }

    func testADragAcrossTheOpenWheelTurnsItWithoutOpeningAPage() {
        let wheel = makeWheel()
        wheel.open(current: 2, count: 16)
        wheel.scrubBegan()
        wheel.scrubbed(-44 * 6 - 10)
        XCTAssertEqual(wheel.selected, 8)
        wheel.scrubEnded()
        XCTAssertEqual(wheel.rotation, 8)
        XCTAssertEqual(wheel.mode, .tapping)
        // And again from where it rests.
        wheel.scrubBegan()
        wheel.scrubbed(44)
        XCTAssertEqual(wheel.selected, 7)
    }

    func testHoldingThePillOfAnOpenWheelTurnsItFromWhereItIs() {
        let wheel = makeWheel()
        wheel.open(current: 2, count: 9)
        wheel.touchDown(current: 2, count: 9)
        wheel.held()
        XCTAssertEqual(wheel.mode, .turning)
        wheel.dragged(-44)
        XCTAssertEqual(wheel.touchUp(), .picked(3))
    }

    func testATouchTakenAwayOpensNothing() {
        let wheel = makeWheel()
        wheel.touchDown(current: 3, count: 9)
        wheel.held()
        wheel.dragged(-100)
        wheel.touchCancelled()
        XCTAssertEqual(wheel.mode, .closed)
        XCTAssertFalse(wheel.pressed)
        // After an ordinary lift it finds nothing to do.
        wheel.touchDown(current: 3, count: 9)
        XCTAssertEqual(wheel.touchUp(), .tapped)
        wheel.touchCancelled()
        XCTAssertEqual(wheel.mode, .tapping)
    }

    func testOnePageHasNoWheel() {
        let wheel = makeWheel()
        wheel.touchDown(current: 0, count: 1)
        XCTAssertFalse(wheel.pressed)
        wheel.open(current: 0, count: 1)
        XCTAssertEqual(wheel.mode, .closed)
    }

    func testTheHoldFiresByItself() async throws {
        let wheel = makeWheel()
        wheel.holdSeconds = 0.05
        wheel.touchDown(current: 1, count: 4)
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertEqual(wheel.mode, .turning)
        wheel.touchUp()
    }

    func testAQuickTapIsNotTakenForAHold() async throws {
        let wheel = makeWheel()
        wheel.holdSeconds = 0.05
        wheel.touchDown(current: 1, count: 4)
        XCTAssertEqual(wheel.touchUp(), .tapped)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(wheel.mode, .tapping)
    }

    func testThePictureOfAWheelMidTurn() {
        let wheel = makeWheel()
        wheel.preview(current: 4, count: 9, turnedBy: 1.4)
        XCTAssertEqual(wheel.mode, .turning)
        XCTAssertEqual(wheel.rotation, 5.4, accuracy: 1e-9)
        XCTAssertEqual(wheel.selected, 5)
    }

    func testTheDemoFlag() {
        XCTAssertNil(HomePageWheelDemo.parse(["Aegis", "--demo"]))
        XCTAssertEqual(HomePageWheelDemo.parse(["Aegis", "--demo", "--demo-wheel"]), .turned(1.4))
        XCTAssertEqual(HomePageWheelDemo.parse(["--demo-wheel=-2.5"]), .turned(-2.5))
        XCTAssertEqual(HomePageWheelDemo.parse(["--demo-wheel=tap"]), .tapped)
    }

    // MARK: The Mac's trackpad, mouse wheel and keys

    func testTwoFingersOverThePillTurnTheWheelAndLiftingOpensThePage() {
        let wheel = makeWheel()
        XCTAssertTrue(wheel.scrollBegan(current: 3, count: 9))
        XCTAssertEqual(wheel.mode, .turning)
        XCTAssertTrue(wheel.pressed)
        wheel.scrolled(-11)
        XCTAssertEqual(wheel.rotation, 3.25, accuracy: 1e-9)
        wheel.scrolled(-100)
        XCTAssertEqual(wheel.selected, 5)
        XCTAssertEqual(ticks, 1)
        XCTAssertEqual(wheel.scrollEnded(), .picked(5))
        XCTAssertFalse(wheel.pressed)
        XCTAssertEqual(wheel.mode, .closed)
    }

    func testLiftingAfterScrollingAWheelOpenForAClickOpensThePage() {
        let wheel = makeWheel()
        wheel.open(current: 2, count: 9)
        XCTAssertTrue(wheel.scrollBegan(current: 2, count: 9))
        XCTAssertEqual(wheel.mode, .tapping)
        wheel.scrolled(-90)
        XCTAssertEqual(wheel.selected, 4)
        XCTAssertEqual(wheel.scrollEnded(), .picked(4), "no click needed")
        XCTAssertEqual(wheel.rotation, 4, "comes to rest on a page")
        XCTAssertEqual(wheel.mode, .closed)
    }

    func testATakenScrollLeavesAWheelOpenForAClickOnAPage() {
        let wheel = makeWheel()
        wheel.open(current: 2, count: 9)
        wheel.scrollBegan(current: 2, count: 9)
        wheel.scrolled(-90)
        wheel.scrollCancelled()
        XCTAssertEqual(wheel.mode, .tapping)
        XCTAssertEqual(wheel.rotation, 4)
    }

    func testAScrollDoesNotTakeAWheelHeldByAClick() {
        let wheel = makeWheel()
        wheel.touchDown(current: 3, count: 9)
        wheel.held()
        XCTAssertFalse(wheel.scrollBegan(current: 0, count: 9))
        XCTAssertEqual(wheel.selected, 3)
    }

    func testATakenScrollOpensNothing() {
        let wheel = makeWheel()
        wheel.scrollBegan(current: 3, count: 9)
        wheel.scrolled(-100)
        wheel.touchCancelled()
        XCTAssertEqual(wheel.mode, .closed)
        XCTAssertFalse(wheel.pressed)
    }

    func testOnePageHasNoWheelToScroll() {
        let wheel = makeWheel()
        XCTAssertFalse(wheel.scrollBegan(current: 0, count: 1))
        wheel.step(1, current: 0, count: 1)
        XCTAssertEqual(wheel.mode, .closed)
    }

    func testAStepOpensTheWheelForAClickAndStopsAtTheEnds() {
        let wheel = makeWheel()
        wheel.step(1, current: 7, count: 9)
        XCTAssertEqual(wheel.mode, .tapping)
        XCTAssertEqual(wheel.selected, 8)
        XCTAssertEqual(ticks, 1)
        wheel.step(1, current: 7, count: 9)
        XCTAssertEqual(wheel.selected, 8, "no further than the last page")
        XCTAssertEqual(ticks, 1)
        wheel.step(-1, current: 7, count: 9)
        XCTAssertEqual(wheel.selected, 7)
        XCTAssertEqual(wheel.pickSelected(), 7)
        XCTAssertNil(wheel.pickSelected(), "closed: Return opens nothing")
    }
}
