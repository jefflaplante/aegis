import XCTest
@testable import AegisTraining

final class TrainingColumnsTests: XCTestCase {
    /// Beside the conversation on an 11-inch iPad on its side, and as the
    /// tab of one held upright, there is room for two columns; with
    /// Activity open too, or in half a split, there is not.
    func testTwoColumnsOnlyWithRoomForBoth() {
        XCTAssertTrue(TrainingColumns.fit(width: 762))
        XCTAssertTrue(TrainingColumns.fit(width: 806))
        XCTAssertFalse(TrainingColumns.fit(width: 420))
        XCTAssertFalse(TrainingColumns.fit(width: 592))
    }
}
