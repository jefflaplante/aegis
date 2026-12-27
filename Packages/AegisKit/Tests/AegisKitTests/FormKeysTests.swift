#if os(macOS)
@testable import AegisCore
@testable import AegisScene
import AppKit
import SwiftUI
import XCTest

/// The keys of the sheet a message is written in, pressed in a real window:
/// Command-Return sends a complete one once, Return alone never does, and
/// Escape throws the draft away.
@MainActor
final class FormKeysTests: XCTestCase {
    private final class Sent { var values: [[String: String]] = [] }

    private struct Host: View {
        let ask: ActionFormAsk
        @State var shown = true
        let gone: () -> Void

        var body: some View {
            Color.clear.frame(width: 700, height: 760)
                .sheet(isPresented: $shown, onDismiss: gone) { ActionFormSheet(ask: ask) }
        }
    }

    private let form = ActionForm(title: "New message", fields: [
        .init(name: "to", label: "To", kind: .text, email: true),
        .init(name: "subject", label: "Subject", kind: .text),
        .init(name: "text", label: "Message", kind: .text, long: true),
    ], submit: "Send")
    private let complete = ["to": "sam@acme.example", "subject": "Thursday", "text": "Hi Sam,\n\nAt 2."]
    private var window: NSWindow?

    override func tearDown() async throws {
        await MainActor.run {
            if let window, let sheet = window.attachedSheet { window.endSheet(sheet) }
            window?.orderOut(nil)
            window = nil
        }
    }

    /// The sheet over an unseen window, with what was typed in it.
    private func open(_ typed: [String: String], key: String, sent: Sent, gone: @escaping () -> Void = {}) throws -> NSWindow {
        FormDrafts.shared.keep(typed, for: key)
        let ask = ActionFormAsk(id: key, form: form, title: "New message", button: "Send", draftKey: key) { sent.values.append($0) }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 700, height: 760), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.contentView = NSHostingView(rootView: Host(ask: ask, gone: gone))
        window.orderFront(nil)
        self.window = window
        wait { window.attachedSheet != nil }
        let sheet = try XCTUnwrap(window.attachedSheet, "the sheet did not open")
        sheet.alphaValue = 0
        settle(0.3)
        return sheet
    }

    private func settle(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    private func wait(_ done: () -> Bool) {
        let end = Date().addingTimeInterval(5)
        while !done(), Date() < end { settle(0.02) }
    }

    /// As the app passes a key on: first as a shortcut, then to the field.
    private func press(_ characters: String, code: UInt16, _ flags: NSEvent.ModifierFlags = [], in window: NSWindow) throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: characters,
            charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
        if !window.performKeyEquivalent(with: event) { window.sendEvent(event) }
        settle(0.3)
    }

    private func fields(_ view: NSView?) -> [NSTextField] {
        guard let view else { return [] }
        return ((view as? NSTextField).map { $0.isEditable ? [$0] : [] } ?? []) + view.subviews.flatMap { fields($0) }
    }

    func testCommandReturnSendsACompleteMessageOnce() throws {
        let sent = Sent()
        let sheet = try open(complete, key: "keys-complete", sent: sent)
        try press("\r", code: 36, .command, in: sheet)
        try press("\r", code: 36, .command, in: sheet)
        XCTAssertEqual(sent.values, [complete])
        XCTAssertEqual(FormDrafts.shared.draft("keys-complete"), .init(values: complete, unanswered: true))
        FormDrafts.shared.drop("keys-complete")
    }

    func testCommandReturnDoesNotSendAnIncompleteMessage() throws {
        let sent = Sent()
        var typed = complete
        typed["subject"] = ""
        let sheet = try open(typed, key: "keys-incomplete", sent: sent)
        try press("\r", code: 36, .command, in: sheet)
        XCTAssertEqual(sent.values, [])
        XCTAssertNotNil(window?.attachedSheet)
        XCTAssertEqual(FormDrafts.shared.draft("keys-incomplete")?.values, typed)
        FormDrafts.shared.drop("keys-incomplete")
    }

    func testReturnInTheAddressDoesNotSend() throws {
        let sent = Sent()
        let sheet = try open(complete, key: "keys-return", sent: sent)
        let to = try XCTUnwrap(fields(sheet.contentView).first { $0.stringValue == complete["to"] }, "no To field")
        XCTAssertTrue(sheet.makeFirstResponder(to))
        XCTAssertNotNil(to.currentEditor())
        try press("\r", code: 36, in: sheet)
        XCTAssertEqual(sent.values, [])
        XCTAssertNotNil(window?.attachedSheet)
        FormDrafts.shared.drop("keys-return")
    }

    func testEscapeCancelsAndDropsTheDraft() throws {
        let sent = Sent()
        var gone = 0
        let sheet = try open(complete, key: "keys-escape", sent: sent) { gone += 1 }
        XCTAssertNotNil(FormDrafts.shared.draft("keys-escape"))
        try press("\u{1b}", code: 53, in: sheet)
        wait { gone > 0 }
        XCTAssertEqual(gone, 1)
        XCTAssertEqual(sent.values, [])
        XCTAssertNil(FormDrafts.shared.draft("keys-escape"))
    }
}
#endif
