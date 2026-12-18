#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import AegisKit

/// The thread bar is laid out again for every tool call and every change
/// of a thread's state while replies stream. A freeze on the Mac (0.29.0)
/// had the main thread inside the bar's layout, measuring its chips along
/// many paths in one pass. Each pass must ask a chip its size a few times,
/// not dozens.
@MainActor
final class ThreadBarLayoutTests: XCTestCase {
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

    private func bar(count: Int, tick: Int, width: CGFloat) -> some View {
        let threads = (0..<count).map { index in
            ThreadInfo(
                id: "t\(index)", title: "Thread number \(index) \(index == 0 ? tick : 0)", busy: (index + tick) % 3 != 0,
                unread: false, isMain: index == 0, runningSubAgents: 0, needsAttention: index == count - 1)
        }
        // As the window holds it: stacks around it ask again for their
        // own passes.
        return GeometryReader { _ in
            VStack(spacing: 10) {
                HStack(alignment: .top) {
                    VStack(spacing: 0) {
                        ThreadBar(
                            threads: threads, active: "t\(count / 2)", canAdd: true, onSelect: { _ in },
                            onClose: { _ in }, onAdd: {}, actions: nil)
                            .layoutPriority(1)
                        Color.clear
                    }
                }
                .padding(12)
            }
        }
        .frame(width: width, height: 200)
    }

    /// Titles (wide), some titles (partway), numbers (narrow) and a row
    /// that scrolls (narrower than the numbers): the chips are asked their
    /// size no more than a few times each per pass.
    func testEachPassAsksTheChipsTheirSizeAFewTimes() {
        let count = 12
        for width in [2400.0, 1100.0, 700.0, 300.0] {
            let (window, host) = hosted(bar(count: count, tick: 0, width: width), width: width)
            defer { window.close() }
            ChipMeasurements.count = 0
            let passes = 20
            for pass in 1...passes {
                host.rootView = AnyView(bar(count: count, tick: pass, width: width))
                host.layoutSubtreeIfNeeded()
            }
            let perChipPerPass = Double(ChipMeasurements.count) / Double(passes * count)
            print("thread bar width \(width): \(ChipMeasurements.count) asks, \(perChipPerPass) per chip per pass")
            XCTAssertLessThanOrEqual(perChipPerPass, 8, "width \(width)")
        }
    }
}
#endif
