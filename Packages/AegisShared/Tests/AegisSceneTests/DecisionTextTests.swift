#if os(macOS)
@testable import AegisScene
import AppKit
import SwiftUI
import XCTest

/// What a question says before something is deleted is read whole.
@MainActor
final class DecisionTextTests: XCTestCase {
    private let long = String(repeating: "This deletes the copy on this iPhone for good. ", count: 14)

    private func height(whole: Bool, window: CGFloat = 1400) -> CGFloat {
        let decision = Decision(
            id: "t", title: "Remove?", message: long, wholeMessage: whole, confirmTitle: "Remove", destructive: true,
            confirm: { _ in }, cancel: {})
        let host = NSHostingController(rootView: DecisionCard(decision: decision))
        return host.sizeThatFits(in: CGSize(width: 354, height: window)).height
    }

    func testAWholeMessageIsNotCutAtTheLargestTextSize() {
        let before = Theme.textScale
        defer { Theme.textScale = before }
        Theme.textScale = 1.75
        let text = NSHostingController(rootView: Text(verbatim: long).font(Theme.body(13)))
            .sizeThatFits(in: CGSize(width: 314, height: 5000)).height
        XCTAssertGreaterThan(height(whole: true), text, "all of its lines are drawn")
        XCTAssertLessThan(height(whole: false), height(whole: true), "words of a page or an agent stay short")
    }

    func testAWholeMessageStaysInsideASmallWindow() {
        let before = Theme.textScale
        defer { Theme.textScale = before }
        Theme.textScale = 1.75
        XCTAssertLessThanOrEqual(height(whole: true, window: 480), 480)
    }
}
#endif
