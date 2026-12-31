@testable import AegisScene
import CoreGraphics
import XCTest

/// The one size rule of the sheets of details (DetailSheetSize).
final class DetailSheetSizeTests: XCTestCase {
    private let windows: [CGSize] = [
        CGSize(width: 760, height: 560), CGSize(width: 1320, height: 820), CGSize(width: 2560, height: 1410),
        CGSize(width: 3440, height: 1400), CGSize(width: 900, height: 1300),
        // iPads: 13-inch both ways, 11-inch both ways, mini.
        CGSize(width: 1376, height: 1032), CGSize(width: 1032, height: 1376),
        CGSize(width: 1210, height: 834), CGSize(width: 834, height: 1210), CGSize(width: 744, height: 1133),
    ]

    func testASheetHasTheShapeOfItsWindowAndStaysInsideTheLimits() {
        for window in windows {
            let sheet = DetailSheetSize.fitted(in: window)
            XCTAssertEqual(sheet.width / sheet.height, window.width / window.height, accuracy: 0.01, "\(window)")
            XCTAssertLessThanOrEqual(sheet.width, window.width * DetailSheetSize.share + 1)
            XCTAssertLessThanOrEqual(max(sheet.width, sheet.height), DetailSheetSize.longest)
            XCTAssertLessThanOrEqual(min(sheet.width, sheet.height), DetailSheetSize.shortest)
        }
    }

    func testASmallWindowGetsItsShareAndALargeOneTheLimit() {
        XCTAssertEqual(DetailSheetSize.fitted(in: CGSize(width: 1320, height: 820)), CGSize(width: 1188, height: 738))
        XCTAssertEqual(DetailSheetSize.fitted(in: CGSize(width: 2560, height: 1440)), CGSize(width: 1800, height: 1013))
    }

    func testTurningTheWindowTurnsTheSheet() {
        let across = DetailSheetSize.fitted(in: CGSize(width: 1376, height: 1032))
        let upright = DetailSheetSize.fitted(in: CGSize(width: 1032, height: 1376))
        XCTAssertEqual(across, CGSize(width: upright.height, height: upright.width))
    }

    func testAWindowNotYetMeasuredStillHasASize() {
        XCTAssertGreaterThan(DetailSheetSize.fitted(in: .zero).width, 600)
    }

    func testLittleContentDoesNotFillASheet() {
        XCTAssertFalse(DetailSheetSize.fills(200, of: 700))
        XCTAssertTrue(DetailSheetSize.fills(400, of: 700))
        XCTAssertTrue(DetailSheetSize.fills(nil, of: 700))
    }
}
