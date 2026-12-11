import AegisCore
import SwiftUI
import XCTest
@testable import AegisKit

final class AttentionPanelTests: XCTestCase {
    private func item(_ level: ClientTool.NotifyLevel) -> AttentionItem {
        AttentionItem(title: "t", body: "", level: level)
    }

    func testWorstLevelColorsThePanel() {
        XCTAssertEqual(AttentionPanel.worst([]), .info)
        XCTAssertEqual(AttentionPanel.worst([item(.info)]), .info)
        XCTAssertEqual(AttentionPanel.worst([item(.info), item(.important)]), .important)
        XCTAssertEqual(AttentionPanel.worst([item(.important), item(.critical), item(.info)]), .critical)
    }

    #if os(macOS)
    /// The panel is as tall as its rows, and never past its caps however
    /// large the window or long the list.
    @MainActor
    func testPanelSizeIsCappedAndFitsContent() {
        func size(_ count: Int, in window: CGSize) -> CGSize {
            let items = (0..<count).map { AttentionItem(id: "\($0)", title: "Title \($0)", body: "Body", level: .important) }
            let panel = AttentionPanel(items: items, assistantName: "Aegis", dismiss: { _ in }, dismissAll: {})
            let host = NSHostingController(rootView: panel)
            return host.sizeThatFits(in: window)
        }
        let wide = CGSize(width: 3440, height: 1440)
        let one = size(1, in: wide)
        XCTAssertLessThanOrEqual(one.width, AttentionPanel.maxWidth)
        XCTAssertLessThan(one.height, 200, "one notification should not fill the window")

        let many = size(20, in: wide)
        XCTAssertLessThanOrEqual(many.width, AttentionPanel.maxWidth)
        XCTAssertLessThanOrEqual(many.height, AttentionPanel.maxHeight)

        let small = size(20, in: CGSize(width: 393, height: 500))
        XCTAssertLessThanOrEqual(small.width, 393)
        XCTAssertLessThanOrEqual(small.height, 500)
    }
    #endif
}
