import XCTest

@testable import AegisDesign

final class SwipeBackTests: XCTestCase {
    func testOnlyADragPlainlyToTheRightIsTaken() {
        XCTAssertTrue(SwipeBackRule.claims(200, 20))
        XCTAssertTrue(SwipeBackRule.claims(200, -100))
        XCTAssertFalse(SwipeBackRule.claims(-200, 0), "to the left is a row's, or nothing")
        XCTAssertFalse(SwipeBackRule.claims(100, 90), "a slanted one is a scroll")
        XCTAssertFalse(SwipeBackRule.claims(0, 0))
        XCTAssertFalse(SwipeBackRule.claims(10, 300))
    }

    func testItGoesBackWhenFarOrFastEnough() {
        XCTAssertTrue(SwipeBackRule.goes(travel: 180, velocity: 0, width: 400))
        XCTAssertFalse(SwipeBackRule.goes(travel: 100, velocity: 0, width: 400))
        XCTAssertTrue(SwipeBackRule.goes(travel: 60, velocity: 900, width: 400), "a flick")
        XCTAssertFalse(SwipeBackRule.goes(travel: 10, velocity: 900, width: 400), "a twitch")
        XCTAssertFalse(SwipeBackRule.goes(travel: 300, velocity: -400, width: 400), "on its way back")
        XCTAssertTrue(SwipeBackRule.goes(travel: 230, velocity: 0, width: 1_300), "an iPad asks no more than a hand's width")
    }
}
