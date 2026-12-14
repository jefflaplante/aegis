#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import AegisKit

/// The conversation as a window shows it: what is added to a thread's rows
/// has to reach the column, not only the transcript.
@MainActor
final class ConversationColumnTests: XCTestCase {
    private func settle(_ seconds: TimeInterval = 0.4) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private func shown(_ model: AppModel) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 700), styleMask: [.borderless], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ChatView(model: model))
        window.orderBack(nil)
        window.layoutIfNeeded()
        settle()
        return window
    }

    /// A message typed and sent tells the model and the transcript at
    /// once. The column is compared before it is built again (for the
    /// model's sake), and once watched the transcript itself: the
    /// comparison found it the same and the new rows were dropped, until
    /// the thread was shown again.
    func testAMessageSentIsShownInAConversationThatHasRows() {
        let model = AppModel()
        model.items = AppModel.demoLoadHistory(messages: 12)
        let window = shown(model)
        defer { window.close() }
        XCTAssertEqual(model.activeTranscript.rowsShown, 12)

        // Not connected: the message and a line saying it was not sent.
        model.send("a message typed here")
        settle()
        XCTAssertEqual(model.items.count, 14)
        XCTAssertEqual(model.activeTranscript.rowsShown, 14)

        model.send("and another")
        settle()
        XCTAssertEqual(model.activeTranscript.rowsShown, model.items.count)
    }

    func testAMessageSentIsShownInAnEmptyConversation() {
        let model = AppModel()
        model.items = []
        let window = shown(model)
        defer { window.close() }
        model.send("the first message")
        settle()
        XCTAssertEqual(model.activeTranscript.rowsShown, model.items.count)
        model.send("the second")
        settle()
        XCTAssertEqual(model.activeTranscript.rowsShown, model.items.count)
    }

    /// Rows that arrive without anything typed here: history read, a
    /// message from another device, a tool row.
    func testRowsPutInWholeAreShown() {
        let model = AppModel()
        model.items = AppModel.demoLoadHistory(messages: 4)
        let window = shown(model)
        defer { window.close() }
        model.items = AppModel.demoLoadHistory(messages: 20)
        settle()
        XCTAssertEqual(model.activeTranscript.rowsShown, 20)
        model.append(ChatItem(role: .assistant, text: "from elsewhere"))
        settle()
        XCTAssertEqual(model.activeTranscript.rowsShown, 21)
    }
}
#endif
