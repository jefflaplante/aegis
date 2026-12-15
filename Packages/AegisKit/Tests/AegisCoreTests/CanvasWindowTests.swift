import AegisCore
import XCTest

final class CanvasWindowTests: XCTestCase {
    func testDrawingOpensAndClearingCloses() {
        XCTAssertEqual(CanvasWindow.after("canvas.set", hasCanvas: true, drawPending: false), .open)
        XCTAssertEqual(CanvasWindow.after("canvas.clear", hasCanvas: false, drawPending: true), .close)
        XCTAssertEqual(CanvasWindow.after("canvas.patch", hasCanvas: true, drawPending: false), .asIs)
        XCTAssertEqual(CanvasWindow.after("widget.put", hasCanvas: true, drawPending: true), .asIs)
    }

    func testASnapshotLeavesTheWindowAsItIs() {
        // Launch, a new connection, a thread opened: the canvas is back,
        // the window is not opened for it.
        XCTAssertEqual(CanvasWindow.after("snapshot", hasCanvas: true, drawPending: false), .asIs)
        XCTAssertEqual(CanvasWindow.after("snapshot", hasCanvas: false, drawPending: false), .close)
    }

    func testASnapshotThatStandsInForADrawingOpens() {
        XCTAssertEqual(CanvasWindow.after("snapshot", hasCanvas: true, drawPending: true), .open)
        XCTAssertEqual(CanvasWindow.after("snapshot", hasCanvas: false, drawPending: true), .close)
        XCTAssertTrue(CanvasWindow.settlesDraw("snapshot"))
        XCTAssertFalse(CanvasWindow.settlesDraw("canvas.patch"))
    }
}
