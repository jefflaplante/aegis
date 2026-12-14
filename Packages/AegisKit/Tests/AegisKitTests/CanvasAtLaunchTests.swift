import AegisCore
import XCTest
@testable import AegisKit

/// The canvas window after a snapshot: left as it was at launch, on a new
/// connection and on opening a thread, and each thread's canvas its own.
@MainActor
final class CanvasAtLaunchTests: XCTestCase {
    private static let mainSession = "session-main"

    private func canvas(_ title: String) -> SurfaceCanvas {
        SurfaceCanvas(title: title, root: .object(["type": .string("text"), "text": .string(title)]))
    }

    private func model() -> AppModel {
        #if canImport(AppKit)
        _ = NSApplication.shared
        #endif
        let model = AppModel()
        if let main = model.threads.firstIndex(where: { $0.id == Threads.mainID }) {
            model.threads[main].sessionKey = Self.mainSession
        }
        // A second thread that has no session yet.
        model.threads.append(Conversation(id: "t-second", title: "Second"))
        return model
    }

    func testASnapshotAtLaunchBringsTheCanvasBackClosed() {
        let model = model()
        XCTAssertFalse(model.canvasPresented)
        // The gateway's answer to the launch: what the session holds.
        model.route(.surfaceOp(SurfaceOp(sessionKey: Self.mainSession, op: "snapshot", rev: 41, canvas: canvas("Earlier"))))
        XCTAssertTrue(model.hasCanvas)
        XCTAssertFalse(model.canvasPresented)
        // The agent draws now: that opens it.
        model.route(.surfaceOp(SurfaceOp(sessionKey: Self.mainSession, op: "canvas.set", rev: 42, canvas: canvas("Now"))))
        XCTAssertTrue(model.canvasPresented)
    }

    func testASnapshotAfterADrawingThatWasLostOpensTheCanvas() {
        let model = model()
        model.route(.surfaceOp(SurfaceOp(sessionKey: Self.mainSession, op: "snapshot", rev: 10, canvas: nil)))
        // A drawing out of order: not taken, a snapshot is asked for.
        model.route(.surfaceOp(SurfaceOp(sessionKey: Self.mainSession, op: "canvas.set", rev: 15, canvas: canvas("Lost"))))
        XCTAssertFalse(model.canvasPresented)
        model.route(.surfaceOp(SurfaceOp(sessionKey: Self.mainSession, op: "snapshot", rev: 15, canvas: canvas("Lost"))))
        XCTAssertTrue(model.canvasPresented)
        // Closed by hand, the next snapshot (a new connection) leaves it.
        model.closeCanvas(of: Threads.mainID)
        model.route(.surfaceOp(SurfaceOp(sessionKey: Self.mainSession, op: "snapshot", rev: 15, canvas: canvas("Lost"))))
        XCTAssertFalse(model.canvasPresented)
    }

    func testMainsCanvasIsNotShownUnderAnotherThread() {
        let model = model()
        model.selectThread("t-second")
        XCTAssertEqual(model.activeThreadID, "t-second")
        // Main's session answers and its agent draws while the other
        // thread, which has no session yet, is on screen.
        model.route(.surfaceOp(SurfaceOp(sessionKey: Self.mainSession, op: "snapshot", rev: 41, canvas: canvas("Main's"))))
        model.route(.surfaceOp(SurfaceOp(sessionKey: Self.mainSession, op: "canvas.set", rev: 42, canvas: canvas("Main's new"))))
        XCTAssertFalse(model.hasCanvas, "the thread on screen has no canvas")
        XCTAssertFalse(model.canvasPresented)
        XCTAssertNil(model.surface.canvas)
        // Back on Main: the agent drew there meanwhile.
        model.selectThread(Threads.mainID)
        XCTAssertEqual(model.surface.canvas?.title, "Main's new")
        XCTAssertTrue(model.canvasPresented)
        // And the other thread still has none.
        model.selectThread("t-second")
        XCTAssertFalse(model.canvasPresented)
    }
}
