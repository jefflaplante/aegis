import AegisDesign
import XCTest

final class CapitalsTests: XCTestCase {
    /// The capital of a micro sign looks like an M: µg must not read "MG".
    func testMicroSignKeepsItsCase() {
        XCTAssertEqual("25 \u{B5}g of vitamin D".capitals, "25 \u{B5}g OF VITAMIN D")
        XCTAssertEqual("5 \u{3BC}g".capitals, "5 \u{3BC}g")
        XCTAssertEqual("two  words".capitals, "TWO  WORDS")
        XCTAssertEqual("".capitals, "")
    }
}
