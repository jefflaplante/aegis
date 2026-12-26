import AegisCore
import XCTest

final class ChipCollapseTests: XCTestCase {
    private let full: [Double] = [80, 60, 100, 70]
    private let compact: [Double] = [20, 20, 20, 20]

    private func named(_ width: Double) -> Int? {
        ChipCollapse.named(full: full, compact: compact, spacing: 6, width: width)
    }

    func testEveryChipKeepsItsNameWhenAllFit() {
        // 310 of chips and 18 of gaps.
        XCTAssertEqual(named(328), 4)
        XCTAssertEqual(named(1000), 4)
    }

    func testNamesGoFromTheRightAsRoomRunsOut() {
        XCTAssertEqual(named(327), 3)
        // 80 + 60 + 100 + 20 + 18.
        XCTAssertEqual(named(278), 3)
        XCTAssertEqual(named(277), 2)
        // 80 + 60 + 20 + 20 + 18.
        XCTAssertEqual(named(198), 2)
        XCTAssertEqual(named(197), 1)
        // 80 + 20 + 20 + 20 + 18.
        XCTAssertEqual(named(158), 1)
        XCTAssertEqual(named(157), 0)
    }

    func testNumbersOnlyWhileTheyFitThenNothing() {
        XCTAssertEqual(named(98), 0)
        XCTAssertNil(named(97))
    }

    func testANameThatDoesNotFitStopsTheOnesAfterIt() {
        // The second name is too long even where the third would fit: the
        // names stay a run from the left.
        let named = ChipCollapse.named(full: [40, 300, 40], compact: [20, 20, 20], spacing: 0, width: 120)
        XCTAssertEqual(named, 1)
    }

    func testNoChips() {
        XCTAssertEqual(ChipCollapse.named(full: [], compact: [], spacing: 6, width: 0), 0)
    }
}
