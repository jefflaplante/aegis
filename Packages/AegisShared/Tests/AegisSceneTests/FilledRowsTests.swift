@testable import AegisScene
import XCTest

/// How a question's choices are spread over its card: full rows, and no
/// row with a gap beside it.
final class FilledRowsTests: XCTestCase {
    private func rows(_ count: Int, width: CGFloat) -> [Int] {
        FilledRows.rows(count: count, width: width, minimum: 124, spacing: 8)
    }

    func testFewerChoicesThanColumnsShareOneRow() {
        // Three columns fit; two choices take the row between them.
        XCTAssertEqual(rows(2, width: 400), [2])
        XCTAssertEqual(rows(1, width: 400), [1])
        XCTAssertEqual(rows(0, width: 400), [])
    }

    func testAShortLastRowIsARowOfItsOwn() {
        // A phone's card: two columns.
        XCTAssertEqual(rows(2, width: 300), [2])
        XCTAssertEqual(rows(3, width: 300), [2, 1])
        XCTAssertEqual(rows(9, width: 300), [2, 2, 2, 2, 1])
        XCTAssertEqual(rows(7, width: 400), [3, 3, 1])
    }

    func testANarrowCardStacksThem() {
        XCTAssertEqual(rows(3, width: 200), [1, 1, 1])
        XCTAssertEqual(rows(2, width: 60), [1, 1])
    }
}
