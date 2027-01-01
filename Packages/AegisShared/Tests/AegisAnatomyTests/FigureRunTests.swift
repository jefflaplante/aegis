#if os(macOS)
import AppKit
import XCTest
@testable import AegisAnatomy

/// The figure costs nothing when nobody sees it move.
@MainActor
final class FigureRunTests: XCTestCase {
    private var window: NSWindow!
    private var scroll: NSScrollView!
    private var view: FigureLayerView!
    private var now = 1000.0

    /// A figure at the top of a page much longer than its window.
    private func show() async throws {
        try XCTSkipIf(MTLCreateSystemDefaultDevice() == nil, "no Metal here")
        let size = NSSize(width: 200, height: 200)
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        scroll = NSScrollView(frame: NSRect(origin: .zero, size: size))
        let page = Page(frame: NSRect(x: 0, y: 0, width: 200, height: 2000))
        view = FigureLayerView()
        view.frame = NSRect(origin: .zero, size: size)
        page.addSubview(view)
        scroll.documentView = page
        window.contentView = scroll
        window.orderFrontRegardless()
        view.show(try XCTUnwrap(ExerciseGuide.shared?.moves.first))
        for _ in 0..<500 where view.scene == nil { try await Task.sleep(nanoseconds: 10_000_000) }
        let far = try await moved()
        XCTAssertGreaterThan(far, 0)
    }

    /// How far the repetition goes in ten turns of the link.
    private func moved() async throws -> Double {
        let before = time
        for _ in 0..<10 {
            now += 1 / 60
            view.tick(at: now)
            // The frame is drawn meanwhile.
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        return abs(time - before)
    }

    private final class Page: NSView { override var isFlipped: Bool { true } }

    override func tearDown() async throws {
        view?.end()
        window?.close()
    }

    private var time: Double { view.scene?.time ?? 0 }

    func testItStopsWhenItIsStoppedOrCovered() async throws {
        try await show()
        view.play.playing = false
        let still = try await moved()
        XCTAssertEqual(still, 0)
        XCTAssertEqual(view.link?.isPaused, true)
        view.play.playing = true
        view.wake()
        let again = try await moved()
        XCTAssertGreaterThan(again, 0)
    }

    func testItStopsInTheBackground() async throws {
        try await show()
        view.awake = false
        let still = try await moved()
        XCTAssertEqual(still, 0)
        XCTAssertEqual(view.link?.isPaused, true)
    }

    func testItOnlyLooksWhileItIsOutOfSight() async throws {
        try await show()
        scroll.documentView?.scroll(NSPoint(x: 0, y: 1500))
        let still = try await moved()
        XCTAssertEqual(still, 0)
        XCTAssertEqual(view.link?.preferredFrameRateRange.maximum, FigureLayerView.looking)
        scroll.documentView?.scroll(.zero)
        let again = try await moved()
        XCTAssertGreaterThan(again, 0)
        XCTAssertGreaterThanOrEqual(view.link?.preferredFrameRateRange.maximum ?? 0, 30)
    }

    func testItEndsWithItsView() async throws {
        try await show()
        view.end()
        XCTAssertNil(view.link)
    }
}
#endif
