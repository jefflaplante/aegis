import XCTest
@testable import AegisCore

final class DrawnImageSizeTests: XCTestCase {
    func testAPhotoInANarrowTileIsDecodedAtTheTilesPixels() {
        // 4000 x 3000 in a tile 400 points wide on a 2x display: 800
        // pixels across, rounded up to the step.
        let side = DrawnImageSize.decodeSide(naturalWidth: 4000, naturalHeight: 3000, boxWidth: 400, scale: 2, cap: 4096)
        XCTAssertEqual(side, 1024)
        // A tall one: its long side is its height.
        let tall = DrawnImageSize.decodeSide(naturalWidth: 1000, naturalHeight: 4000, boxWidth: 250, scale: 2, cap: 4096)
        XCTAssertEqual(tall, 2048, "500 pixels across is 2000 down")
    }

    func testNeverMoreThanThePictureHasOrTheCap() {
        XCTAssertEqual(DrawnImageSize.decodeSide(naturalWidth: 64, naturalHeight: 64, boxWidth: 800, scale: 2, cap: 4096), 64)
        XCTAssertEqual(DrawnImageSize.decodeSide(naturalWidth: 300, naturalHeight: 200, boxWidth: 800, scale: 3, cap: 4096), 300)
        XCTAssertEqual(DrawnImageSize.decodeSide(naturalWidth: 9000, naturalHeight: 6000, boxWidth: 5000, scale: 2, cap: 4096), 4096)
        XCTAssertEqual(DrawnImageSize.decodeSide(naturalWidth: 3000, naturalHeight: 2000, boxWidth: 100, boxHeight: 100, cover: true, scale: 2, cap: 256), 256)
    }

    func testWithoutAHeightAPictureIsNotDrawnLargerThanItsPixels() {
        // 600 pixels wide in 1000 points: drawn 600 points wide, which is
        // more pixels than it has on a 2x display.
        XCTAssertEqual(DrawnImageSize.decodeSide(naturalWidth: 600, naturalHeight: 400, boxWidth: 1000, scale: 2, cap: 4096), 600)
        // On a 1x display in 300 points it needs 300 of them.
        XCTAssertEqual(DrawnImageSize.decodeSide(naturalWidth: 600, naturalHeight: 400, boxWidth: 300, scale: 1, cap: 4096), 512)
    }

    func testFittingAndCoveringABox() {
        // 4000 x 2000 in a box 400 x 400 points at 2x.
        let fit = DrawnImageSize.decodeSide(
            naturalWidth: 4000, naturalHeight: 2000, boxWidth: 400, boxHeight: 400, cover: false, scale: 2, cap: 4096)
        XCTAssertEqual(fit, 1024, "800 pixels across")
        let cover = DrawnImageSize.decodeSide(
            naturalWidth: 4000, naturalHeight: 2000, boxWidth: 400, boxHeight: 400, cover: true, scale: 2, cap: 4096)
        XCTAssertEqual(cover, 1792, "800 pixels down is 1600 across")
    }

    func testWithNothingMeasuredThePicturesOwnSizeUnderTheCap() {
        XCTAssertEqual(DrawnImageSize.decodeSide(naturalWidth: 3000, naturalHeight: 2000, boxWidth: 0, scale: 2, cap: 1920), 1920)
        XCTAssertEqual(DrawnImageSize.decodeSide(naturalWidth: 800, naturalHeight: 600, boxWidth: 0, scale: 2, cap: 1920), 800)
        XCTAssertEqual(DrawnImageSize.decodeSide(naturalWidth: 0, naturalHeight: 0, boxWidth: 300, scale: 2, cap: 1920), 1920, "size unknown")
    }

    func testResizingALittleKeepsTheSameSize() {
        let sides = Set(stride(from: 400.0, through: 500.0, by: 10).map {
            DrawnImageSize.decodeSide(naturalWidth: 4000, naturalHeight: 3000, boxWidth: $0, scale: 2, cap: 4096)
        })
        XCTAssertEqual(sides, [1024])
    }
}
