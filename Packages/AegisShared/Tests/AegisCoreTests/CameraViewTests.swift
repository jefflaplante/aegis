import XCTest
@testable import AegisCore

final class CameraViewTests: XCTestCase {
    private let zoom = CameraZoom(video: CGSize(width: 1920, height: 1080), room: CGSize(width: 800, height: 600), density: 2)

    func testFitAndNative() {
        XCTAssertEqual(zoom.fitted, CGSize(width: 800, height: 450))
        XCTAssertEqual(zoom.scale(.fit), 1)
        XCTAssertEqual(zoom.native, 1.2, accuracy: 0.0001)
        XCTAssertEqual(zoom.size(zoom.native).width, 960, accuracy: 0.001)
        XCTAssertEqual(zoom.percent(1), 83)
        XCTAssertEqual(zoom.percent(zoom.native), 100)
        XCTAssertEqual(zoom.percent(2.4), 200)
        // A small video in a large room: 100% is smaller than whole.
        let small = CameraZoom(video: CGSize(width: 640, height: 360), room: CGSize(width: 1600, height: 900), density: 2)
        XCTAssertEqual(small.native, 0.2, accuracy: 0.0001)
        XCTAssertEqual(small.scale(.free(0.01)), 0.2, accuracy: 0.0001)
        XCTAssertEqual(small.scale(.free(50)), 4)
        XCTAssertGreaterThan(CameraZoom(video: .zero, room: .zero, density: 0).fitted.width, 0)
    }

    func testPanStopsAtTheEdges() {
        // At twice whole: 1600 x 900 in 800 x 600.
        XCTAssertEqual(zoom.clamped(CGSize(width: 900, height: -900), scale: 2), CGSize(width: 400, height: -150))
        XCTAssertEqual(zoom.clamped(CGSize(width: 50, height: 50), scale: 1), .zero)
    }

    func testZoomKeepsThePlaceUnderTheFinger() {
        let anchor = CGPoint(x: 200, y: 50)
        let (scale, offset) = zoom.zoomed(by: 2, at: anchor, scale: 1, offset: .zero)
        XCTAssertEqual(scale, 2)
        XCTAssertEqual(offset, CGSize(width: -200, height: -50))
        let back = zoom.zoomed(by: 0.5, at: anchor, scale: scale, offset: offset)
        XCTAssertEqual(back.scale, 1)
        XCTAssertEqual(back.offset, .zero)
    }

    func testHighStreamIsForLargePictures() {
        // 1600 pixels are drawn.
        XCTAssertTrue(zoom.needsHigh(1, standard: 1280))
        XCTAssertFalse(zoom.needsHigh(1, standard: 1600))
        XCTAssertTrue(zoom.needsHigh(1.2, standard: 1600))
        XCTAssertFalse(zoom.needsHigh(4, standard: 0), "not known yet")
    }

    func testOnlyTheHighStreamIsNamedInThePath() {
        XCTAssertNil(CameraQuality.standard.path)
        XCTAssertEqual(CameraQuality.high.path, "high")
    }

    func testLayouts() {
        XCTAssertEqual(CameraViewLayout(CGSize(width: 1440, height: 900)), .wide)
        XCTAssertEqual(CameraViewLayout(CGSize(width: 834, height: 1194)), .stacked)
        XCTAssertEqual(CameraViewLayout(CGSize(width: 1194, height: 834)), .wide)
        XCTAssertEqual(CameraViewLayout(CGSize(width: 402, height: 874)), .stacked)
        XCTAssertEqual(CameraViewLayout(CGSize(width: 874, height: 402)), .bare)
        XCTAssertEqual(CameraViewLayout(CGSize(width: 667, height: 375)), .bare)
    }

    func testStepsThroughDetectionsAndBackToLive() {
        func event(_ id: Int64) -> CameraEvent {
            CameraEvent(id: id, camera: "a", kinds: [.person], start: Date(timeIntervalSince1970: Double(id) * 100), end: nil)
        }
        let events = [event(3), event(2), event(1)]
        XCTAssertNil(CameraStage.live.next(in: events, later: true))
        XCTAssertEqual(CameraStage.live.next(in: events, later: false), .detection(event(3)))
        XCTAssertNil(CameraStage.live.next(in: [], later: false))
        XCTAssertEqual(CameraStage.detection(event(3)).next(in: events, later: true), .live)
        XCTAssertEqual(CameraStage.detection(event(3)).next(in: events, later: false), .detection(event(2)))
        XCTAssertNil(CameraStage.detection(event(1)).next(in: events, later: false))
        // Event 2 was filtered out while it was shown.
        let some = [event(3), event(1)]
        XCTAssertEqual(CameraStage.detection(event(2)).next(in: some, later: true), .detection(event(3)))
        XCTAssertEqual(CameraStage.detection(event(2)).next(in: some, later: false), .detection(event(1)))
        XCTAssertEqual(CameraStage.detection(event(9)).next(in: some, later: true), .live)
    }
}
