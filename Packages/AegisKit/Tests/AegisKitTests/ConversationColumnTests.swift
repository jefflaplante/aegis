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

    /// A long conversation builds its newest rows and no more, whatever
    /// comes in: laid out lazily it froze the Mac (docs/performance.md).
    func testALongConversationBuildsOnlyItsNewestRows() {
        let model = AppModel()
        model.items = AppModel.demoLoadHistory(messages: 160)
        let window = shown(model)
        defer { window.close() }
        XCTAssertEqual(model.activeTranscript.rowsShown, TranscriptWindow.rows)
        for number in 0..<30 {
            model.append(ChatItem(role: .assistant, text: "reply \(number)"))
            settle(0.03)
            XCTAssertLessThanOrEqual(
                model.activeTranscript.rowsShown, TranscriptWindow.rows + TranscriptWindow.spareRows)
        }
        settle()
        XCTAssertGreaterThanOrEqual(model.activeTranscript.rowsShown, TranscriptWindow.rows)
    }

    private func conversation(in window: NSWindow) throws -> NSScrollView {
        var found: [NSScrollView] = []
        func walk(_ view: NSView) {
            if let scroll = view as? NSScrollView { found.append(scroll) }
            view.subviews.forEach(walk)
        }
        walk(try XCTUnwrap(window.contentView))
        return try XCTUnwrap(found.max { height($0) < height($1) })
    }

    private func height(_ scroll: NSScrollView) -> CGFloat { scroll.documentView?.bounds.height ?? 0 }

    /// How far the end of the conversation is below what is in view: the
    /// few points under the last row when it is at its end.
    private func below(_ scroll: NSScrollView) -> CGFloat { height(scroll) - scroll.documentVisibleRect.maxY }

    /// A reply growing keeps its end in view, with tool calls beside it.
    func testAReplyStreamingInIsFollowed() throws {
        let model = AppModel()
        model.loadDemo()
        model.items = AppModel.demoLoadHistory(messages: 60)
        let window = shown(model)
        defer { window.close() }
        let scroll = try conversation(in: window)
        XCTAssertLessThan(abs(below(scroll)), 8, "opens at the end")
        let key = model.sessionKey ?? ""
        model.feedDemo(#"{"type":"stream_start","session_key":"\#(key)","request_id":"follow"}"#)
        let before = height(scroll)
        for step in 0..<30 {
            model.feedDemo(#"{"type":"stream_delta","session_key":"\#(key)","request_id":"follow","delta":"some more words of the reply.\\n\\n"}"#)
            if step % 7 == 3 {
                model.feedDemo(#"{"type":"tool_event","session_key":"\#(key)","request_id":"follow","tool_name":"Read","event_type":"start","seq":\#(step)}"#)
            }
            settle(0.08)
            XCTAssertLessThan(abs(below(scroll)), 8, "piece \(step)")
        }
        XCTAssertGreaterThan(height(scroll), before + 300)
        // The row of tool chips goes and comes back with nothing said.
        model.activity.removeAll()
        settle()
        XCTAssertLessThan(abs(below(scroll)), 8, "chips gone")
        model.feedDemo(#"{"type":"tool_event","session_key":"\#(key)","request_id":"follow","tool_name":"Read","event_type":"start","seq":99}"#)
        settle()
        XCTAssertLessThan(abs(below(scroll)), 8, "chips back")
    }

    /// The line that says why a turn waits takes from the conversation's
    /// height, twice when it grows to a second line: the end stays in view
    /// while it comes, grows and goes.
    func testTheWaitingLineLeavesTheEndInView() throws {
        let model = AppModel()
        model.loadDemo()
        model.items = AppModel.demoLoadHistory(messages: 60)
        let window = shown(model)
        defer { window.close() }
        let scroll = try conversation(in: window)
        let key = model.sessionKey ?? ""
        let tall = scroll.bounds.height
        func wait(_ rest: String) {
            model.feedDemo(#"{"type":"turn_wait","session_key":"\#(key)","request_id":"w"\#(rest)}"#)
            settle()
        }
        wait(#","reason":"model","ahead":2"#)
        XCTAssertNotNil(model.turnWait)
        XCTAssertLessThan(scroll.bounds.height, tall - 10, "the line is shown")
        XCTAssertLessThan(abs(below(scroll)), 8, "line shown")
        wait(#","reason":"model","ahead":1,"long":true"#)
        XCTAssertLessThan(abs(below(scroll)), 8, "line longer")
        wait("")
        XCTAssertNil(model.turnWait)
        XCTAssertLessThan(abs(below(scroll)), 8, "line gone")
    }

    /// "Earlier messages" shows a page more of what is here, and the reader
    /// stays at the row they were at.
    func testEarlierMessagesAreShownAboveWhereTheReaderIs() throws {
        let model = AppModel()
        model.items = AppModel.demoLoadHistory(messages: 160)
        let window = shown(model)
        defer { window.close() }
        let scroll = try conversation(in: window)
        scroll.contentView.scroll(to: .zero)
        scroll.reflectScrolledClipView(scroll.contentView)
        settle()
        let fromEnd = height(scroll)
        try click(scroll, down: 18, in: window)
        settle()
        XCTAssertEqual(model.activeTranscript.rowsShown, TranscriptWindow.rows + TranscriptWindow.pageRows)
        // The chip above the first row was in view as well.
        XCTAssertEqual(height(scroll) - scroll.documentVisibleRect.minY, fromEnd, accuracy: 60)

        // A new message: at the end again, with the usual rows.
        model.append(ChatItem(role: .user, text: "and now?"))
        settle()
        XCTAssertLessThanOrEqual(model.activeTranscript.rowsShown, TranscriptWindow.rows + TranscriptWindow.spareRows)
        XCTAssertLessThan(abs(below(scroll)), 8)
    }

    /// A click in the middle of the conversation's width, `down` points
    /// under its top edge.
    private func click(_ scroll: NSScrollView, down: CGFloat, in window: NSWindow) throws {
        let top = scroll.convert(scroll.bounds, to: nil)
        let point = NSPoint(x: top.midX, y: top.maxY - down)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            window.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
            settle(0.05)
        }
    }
}
#endif
