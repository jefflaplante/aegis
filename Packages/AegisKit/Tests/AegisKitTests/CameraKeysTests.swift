#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import AegisKit

final class CameraKeysTests: XCTestCase {
    /// The keys of a camera and of its clip, as a Mac sends them.
    @MainActor
    func testTheKeysOfACamera() throws {
        var heard: [CameraKeys.Key] = [], takes = true
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 50, height: 50), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: CameraKeys { key, _ in
            heard.append(key)
            return takes
        })
        window.orderBack(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        defer { window.close() }
        func press(_ code: UInt16, _ text: String, _ flags: NSEvent.ModifierFlags = []) throws {
            NSApplication.shared.sendEvent(try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)))
        }
        try press(53, "\u{1b}")
        try press(49, " ")
        try press(123, "")
        try press(124, "")
        try press(34, "i")
        try press(31, "o")
        try press(36, "\r")
        XCTAssertEqual(heard, [.close, .play, .earlier, .later, .markIn, .markOut, .save])
        // Not with Command, and not another letter.
        takes = false
        try press(34, "i", .command)
        try press(40, "k")
        XCTAssertEqual(heard.count, 7)
    }
}
#endif
