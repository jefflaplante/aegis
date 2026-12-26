#if os(macOS)
@testable import AegisScene
import AppKit
import Combine
import SwiftUI
import XCTest
@testable import AegisCore
@testable import AegisKit

/// The Mac froze twice (0.31.0, 565) seconds after an approval was answered
/// in chat over the Health page. A resolved card lingers 20 s, and a tick
/// once a second prunes the cards: that write told every view watching the
/// model it had changed, so the whole window was drawn again each second
/// for nothing.
@MainActor
final class ApprovalLingerTests: XCTestCase {
    private func pump(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    func testACardThatLingersDoesNotRedrawTheWindowEachSecond() throws {
        let model = AppModel()
        model.loadDemo()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1800, height: 1100), styleMask: [.borderless], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = NSHostingView(rootView: RootView(model: model))
        window.orderBack(nil)
        if let health = HomePages.normalized(model.home.pages).first(where: { $0.name == "Health" }) {
            model.homePageID = health.id
        }
        pump(1.5)

        let key = try XCTUnwrap(model.threads.first { $0.id == model.activeThreadID }?.sessionKey)
        model.approvals.prompt(code: "AB12", sessionKey: key, text: "Restart the worker in prod?", by: "laptop")
        pump(0.5)
        model.approvals.resolved(code: "AB12", decision: "approved", by: "Jeff")
        _ = model.approvals.result(code: "AB12", text: "Approved (AB12) and done: worker restarted")
        model.liveTicker()
        pump(0.5)

        var published = 0
        let watch = model.objectWillChange.sink { published += 1 }
        defer { watch.cancel() }
        HangTrail.shared.clear()
        pump(4.2)

        // The demo's own clocks (entities, board, music) still publish; the
        // tick does not add one a second of its own.
        let drawn = HangTrail.shared.drawnLines()
        print("approval linger: \(published) publishes in 4.2 s\n" + drawn.joined(separator: "\n"))
        XCTAssertTrue(model.approvals.lingering, "the card is still there")
        XCTAssertNotNil(model.liveState.ticker, "the tick is running")

        // Pruning that removes nothing is no change.
        var before = 0
        let count = model.objectWillChange.sink { before += 1 }
        model.approvals.prune()
        model.approvals.prune()
        count.cancel()
        XCTAssertEqual(before, 0)

        // A card that leaves is a change.
        var after = 0
        let leave = model.objectWillChange.sink { after += 1 }
        _ = model.approvals.prune(now: Date().addingTimeInterval(ApprovalCards.doneLinger + 1))
        leave.cancel()
        XCTAssertEqual(after, 1)
        XCTAssertFalse(model.approvals.lingering)
    }

    func testTheReportCountsTheViewsDrawn() {
        let trail = HangTrail()
        let now = Date(timeIntervalSinceReferenceDate: 5000.5)
        for _ in 0..<3 { trail.drawn("HomeView", now: now.addingTimeInterval(-2)) }
        for _ in 0..<900 { trail.drawn("TranscriptRow", now: now) }
        trail.drawn("HomeView", now: now)
        let lines = trail.drawnLines(now: now)
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines[0].hasSuffix("TranscriptRow"), lines[0])
        XCTAssertTrue(lines[0].contains("   900"), lines[0])
        XCTAssertTrue(lines[1].hasSuffix("HomeView"), lines[1])
    }
}
#endif
