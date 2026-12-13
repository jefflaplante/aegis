import XCTest
@testable import AegisKit

final class TranscriptTextTests: XCTestCase {
    func testMessagesInOrderUnderWhoSaidThem() {
        let items = [
            ChatItem(role: .user, text: "Is the porch light on?"),
            ChatItem(role: .assistant, text: "Yes.\n\nIt has been on since 18:00."),
            ChatItem(role: .user, text: "Turn it off."),
        ]
        XCTAssertEqual(
            TranscriptText.plain(items, assistant: "Rex"),
            "You:\nIs the porch light on?\n\nRex:\nYes.\n\nIt has been on since 18:00.\n\nYou:\nTurn it off.")
    }

    func testTheAppsOwnLinesAndEmptyMessagesAreLeftOut() {
        let items = [
            ChatItem(role: .notice, text: "Reconnected."),
            ChatItem(role: .user, text: "  Hello  "),
            ChatItem(role: .fault, text: "The gateway refused the message."),
            ChatItem(role: .assistant, text: "", streaming: true),
        ]
        XCTAssertEqual(TranscriptText.plain(items, assistant: "Rex"), "You:\nHello")
        XCTAssertEqual(TranscriptText.plain([], assistant: "Rex"), "")
    }
}
