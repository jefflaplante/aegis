#if os(macOS)
@testable import AegisScene
import AppKit
import SwiftUI
import XCTest
@testable import AegisKit

/// What pulses is asked its size very often, so the answer must be free
/// (see `Breathing`): measured through Auto Layout on every ask, a thread
/// bar with a few threads at work took the whole main thread.
@MainActor
final class BreathingTests: XCTestCase {
    func testASizeGivenOrARoomFilledIsNeverMeasured() {
        let proposed = ProposedViewSize(width: 40, height: 30)
        let fixed = BreathingSizing.fixed(CGSize(width: 6, height: 6))
            .size(proposed: proposed, kept: nil) { XCTFail("measured"); return .zero }
        XCTAssertEqual(fixed.size, CGSize(width: 6, height: 6))
        XCTAssertFalse(fixed.measured)
        let fills = BreathingSizing.fills.size(proposed: proposed, kept: nil) { XCTFail("measured"); return .zero }
        XCTAssertEqual(fills.size, CGSize(width: 40, height: 30))
    }

    func testContentIsMeasuredOnceUntilItChanges() {
        var asks = 0
        let measure = { () -> CGSize in asks += 1; return CGSize(width: 80, height: 14) }
        let first = BreathingSizing.content.size(proposed: .unspecified, kept: nil, measure: measure)
        XCTAssertTrue(first.measured)
        for _ in 0..<50 {
            let again = BreathingSizing.content.size(proposed: .unspecified, kept: first.size, measure: measure)
            XCTAssertEqual(again.size, first.size)
            XCTAssertFalse(again.measured)
        }
        XCTAssertEqual(asks, 1)
    }

    private func hosted<V: View>(_ view: V, width: CGFloat) -> (NSWindow, NSHostingView<AnyView>) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: 200), styleMask: [.borderless], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: AnyView(view))
        window.contentView = host
        window.orderBack(nil)
        host.layoutSubtreeIfNeeded()
        return (window, host)
    }

    private func bar(busy: Int, tick: Int, width: CGFloat) -> some View {
        let threads = (0..<8).map { index in
            ThreadInfo(
                id: "t\(index)", title: "Thread number \(index) \(index == 0 ? tick : 0)", busy: index < busy,
                unread: false, isMain: index == 0, runningSubAgents: 0, needsAttention: index == 7)
        }
        return VStack(spacing: 10) {
            ThreadBar(
                threads: threads, active: "t0", canAdd: true, onSelect: { _ in }, onClose: { _ in }, onAdd: {},
                actions: nil)
                .layoutPriority(1)
            Color.clear
        }
        .padding(12)
        .frame(width: width, height: 200)
    }

    /// The thread bar with most threads at work, laid out again and again
    /// as it is while replies stream, with titles (wide), some titles and
    /// some numbers (the Mac, partway) and numbers (narrow): no dot is
    /// ever measured.
    func testTheThreadBarsDotsAreNeverMeasured() {
        for width in [1400.0, 900.0, 500.0] {
            let (window, host) = hosted(bar(busy: 6, tick: 0, width: width), width: width)
            defer { window.close() }
            BreathingMeasurements.count = 0
            for pass in 1...40 {
                host.rootView = AnyView(bar(busy: 6, tick: pass, width: width))
                host.layoutSubtreeIfNeeded()
            }
            XCTAssertEqual(BreathingMeasurements.count, 0, "width \(width)")
        }
    }

    /// Content with no size given takes the room its content takes, and
    /// is measured no more often than it changes.
    func testContentWithoutASizeTakesItsOwnSize() {
        func row(_ pass: Int, breathing: Bool) -> some View {
            HStack(spacing: 0) {
                if breathing {
                    Breathing(period: 1) { Text("Waiting for the lock").font(.system(size: 13)) }
                } else {
                    Text("Waiting for the lock").font(.system(size: 13))
                }
                Text("\(pass)").frame(width: 30)
            }
            .fixedSize()
        }
        let (plainWindow, plain) = hosted(row(0, breathing: false), width: 600)
        defer { plainWindow.close() }
        let (window, host) = hosted(row(0, breathing: true), width: 600)
        defer { window.close() }
        XCTAssertGreaterThan(plain.fittingSize.width, 60)
        XCTAssertEqual(host.fittingSize.width, plain.fittingSize.width, accuracy: 1)
        XCTAssertEqual(host.fittingSize.height, plain.fittingSize.height, accuracy: 1)

        BreathingMeasurements.count = 0
        for pass in 1...30 {
            host.rootView = AnyView(row(pass, breathing: true))
            host.layoutSubtreeIfNeeded()
        }
        XCTAssertLessThanOrEqual(BreathingMeasurements.count, 31)
    }
}
#endif
