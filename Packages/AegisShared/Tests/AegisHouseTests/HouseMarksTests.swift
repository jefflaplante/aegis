import XCTest
@testable import AegisHouse

final class HouseMarksTests: XCTestCase {
    func testOverviewIsPointsWhateverTheRoom() {
        for room in stride(from: Float(0), to: 2000, by: 50) { XCTAssertEqual(HouseMarks.growth(room: room, view: 400, zoom: 1), 0) }
    }

    func testGrowsWithTheZoomAndNeverJumps() {
        var last: Float = 0
        for zoom in stride(from: Float(1), to: 5, by: 0.005) {
            let g = HouseMarks.growth(room: 60 * zoom, view: 400, zoom: zoom)
            XCTAssertGreaterThanOrEqual(g, last)
            XCTAssertLessThan(g - last, 0.06, "\(zoom)")
            last = g
        }
        XCTAssertEqual(last, 1)
        XCTAssertEqual(HouseMarks.growth(room: .nan, view: 0, zoom: 3), 0)
    }

    func testAnIconIsLargeEnoughForItsPicture() {
        XCTAssertEqual(HouseMarks.size(0, dot: 10), 10)
        XCTAssertEqual(HouseMarks.size(1, dot: 10), 34)
        XCTAssertFalse(HouseMarks.isIcon(0.5))
    }
}
