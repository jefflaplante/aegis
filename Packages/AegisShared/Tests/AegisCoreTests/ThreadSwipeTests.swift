import XCTest
@testable import AegisCore

final class ThreadSwipeTests: XCTestCase {
    private let ids = ["main", "a", "b"]

    func testASidewaysDragIsASwipeAndAnUpwardOneIsNot() {
        XCTAssertTrue(ThreadSwipe.claims(dx: 20, dy: 4))
        XCTAssertTrue(ThreadSwipe.claims(dx: -20, dy: 10))
        XCTAssertFalse(ThreadSwipe.claims(dx: 10, dy: 10))
        XCTAssertFalse(ThreadSwipe.claims(dx: 2, dy: 30))
        XCTAssertFalse(ThreadSwipe.claims(dx: 0, dy: 0))
    }

    func testTheNeighbourFollowsTheOrderOfTheChips() {
        XCTAssertEqual(ThreadSwipe.neighbor(of: "main", in: ids, forward: true), "a")
        XCTAssertEqual(ThreadSwipe.neighbor(of: "a", in: ids, forward: true), "b")
        XCTAssertEqual(ThreadSwipe.neighbor(of: "b", in: ids, forward: false), "a")
        // The chips moved: the neighbour is whoever is beside it now.
        XCTAssertEqual(ThreadSwipe.neighbor(of: "main", in: ["main", "b", "a"], forward: true), "b")
    }

    func testThereIsNoWayRoundAtTheEnds() {
        XCTAssertNil(ThreadSwipe.neighbor(of: "b", in: ids, forward: true))
        XCTAssertNil(ThreadSwipe.neighbor(of: "main", in: ids, forward: false))
        XCTAssertNil(ThreadSwipe.neighbor(of: "gone", in: ids, forward: true))
    }

    func testOneThreadHasNoNeighbour() {
        XCTAssertNil(ThreadSwipe.neighbor(of: "main", in: ["main"], forward: true))
        XCTAssertNil(ThreadSwipe.neighbor(of: "main", in: ["main"], forward: false))
        XCTAssertNil(ThreadSwipe.target(active: "main", in: ["main"], travel: -300, velocity: -2000, width: 390))
    }

    func testADragToTheLeftLandsOnTheNextThread() {
        XCTAssertEqual(ThreadSwipe.target(active: "a", in: ids, travel: -200, velocity: 0, width: 390), "b")
        XCTAssertEqual(ThreadSwipe.target(active: "a", in: ids, travel: 200, velocity: 0, width: 390), "main")
    }

    func testAShortDragStays() {
        XCTAssertNil(ThreadSwipe.target(active: "a", in: ids, travel: -40, velocity: 0, width: 390))
        XCTAssertNil(ThreadSwipe.target(active: "a", in: ids, travel: 0, velocity: -3000, width: 390))
    }

    func testAFlickCountsForWhereItWasHeading() {
        XCTAssertEqual(ThreadSwipe.target(active: "a", in: ids, travel: -40, velocity: -900, width: 390), "b")
    }

    func testAFlickBackNeverTurnsTheOtherWay() {
        // Dragged left, then thrown hard to the right: it stays.
        XCTAssertNil(ThreadSwipe.target(active: "a", in: ids, travel: -30, velocity: 4000, width: 390))
        XCTAssertNil(ThreadSwipe.target(active: "a", in: ids, travel: -200, velocity: 4000, width: 390))
    }

    func testAFastSwipeMovesOneThread() {
        XCTAssertEqual(ThreadSwipe.target(active: "main", in: ids, travel: -380, velocity: -9000, width: 390), "a")
    }

    func testADragPastTheEndLandsNowhere() {
        XCTAssertNil(ThreadSwipe.target(active: "b", in: ids, travel: -300, velocity: 0, width: 390))
        XCTAssertNil(ThreadSwipe.target(active: "main", in: ids, travel: 300, velocity: 0, width: 390))
    }

    func testTheConversationFollowsTheDragTowardsAThread() {
        XCTAssertEqual(ThreadSwipe.shown(travel: -120, width: 390, hasPrevious: true, hasNext: true), -120)
        XCTAssertEqual(ThreadSwipe.shown(travel: 120, width: 390, hasPrevious: true, hasNext: true), 120)
        XCTAssertEqual(ThreadSwipe.shown(travel: -900, width: 390, hasPrevious: true, hasNext: true), -390)
    }

    func testAtAnEndItGivesALittleAndNoMore() {
        let small = ThreadSwipe.shown(travel: -60, width: 390, hasPrevious: true, hasNext: false)
        let large = ThreadSwipe.shown(travel: -2000, width: 390, hasPrevious: true, hasNext: false)
        XCTAssertLessThan(small, 0)
        XCTAssertGreaterThan(small, -28)
        XCTAssertLessThan(large, small)
        XCTAssertGreaterThan(large, -28)
        XCTAssertGreaterThan(ThreadSwipe.shown(travel: 60, width: 390, hasPrevious: false, hasNext: true), 0)
        XCTAssertEqual(ThreadSwipe.shown(travel: 0, width: 390, hasPrevious: false, hasNext: false), 0)
    }

    func testTheThresholdGrowsWithTheWidthBetweenLimits() {
        XCTAssertEqual(ThreadSwipe.threshold(width: 100), 60)
        XCTAssertEqual(ThreadSwipe.threshold(width: 390), 390 * 0.28, accuracy: 0.001)
        XCTAssertEqual(ThreadSwipe.threshold(width: 1200), 140)
    }
}
