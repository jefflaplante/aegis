import XCTest
@testable import AegisKit

/// Streamed text is told to the row it belongs to, not to the transcript:
/// a reply streaming in must not have the whole conversation gone over.
@MainActor
final class LiveTextTests: XCTestCase {
    private func transcript() -> Transcript {
        let transcript = Transcript()
        transcript.items = [
            ChatItem(id: "q", role: .user, text: "Question"),
            ChatItem(id: "r", role: .assistant, text: "", streaming: true),
        ]
        return transcript
    }

    func testStreamedTextPublishesTheLiveTextOnly() {
        let transcript = transcript()
        var rows = 0
        var live = 0
        let watchRows = transcript.objectWillChange.sink { rows += 1 }
        let watchLive = transcript.live.objectWillChange.sink { live += 1 }
        _ = transcript.appendStreamed("Hello", to: "r")
        _ = transcript.appendStreamed(" there", to: "r")
        XCTAssertEqual(rows, 0)
        XCTAssertEqual(live, 2)
        XCTAssertEqual(transcript.items[1].text, "Hello there")
        watchRows.cancel()
        watchLive.cancel()
    }

    func testTheStreamingRowShowsWhatHasStreamed() {
        let transcript = transcript()
        let before = transcript.items[1]
        _ = transcript.appendStreamed("Hello", to: "r")
        // A row built before the text came still shows it.
        XCTAssertEqual(transcript.live.shown(before).text, "Hello")
        XCTAssertEqual(transcript.live.shown(transcript.items[0]).text, "Question")
    }

    func testAReplyThatEndedShowsItsOwnText() {
        let transcript = transcript()
        _ = transcript.appendStreamed("Hel", to: "r")
        var done = transcript.items[1]
        done.text = "Hello."
        done.streaming = false
        XCTAssertEqual(transcript.live.shown(done).text, "Hello.")
    }

    func testRowsPutInWholeBringTheLiveTextUpToDate() {
        let transcript = transcript()
        _ = transcript.appendStreamed("Hel", to: "r")
        var rows = transcript.items
        rows[1].text = "Hello, merged"
        transcript.items = rows
        XCTAssertEqual(transcript.live.shown(rows[1]).text, "Hello, merged")
    }

    func testAnotherReplyIsAnotherRow() {
        let transcript = transcript()
        _ = transcript.appendStreamed("First", to: "r")
        var rows = transcript.items
        rows[1].streaming = false
        rows.append(ChatItem(id: "r2", role: .assistant, text: "", streaming: true))
        transcript.items = rows
        XCTAssertEqual(transcript.live.shown(rows[2]).text, "")
        _ = transcript.appendStreamed("Second", to: "r2")
        XCTAssertEqual(transcript.live.shown(rows[2]).text, "Second")
    }

    func testTheLoadDemoConversationIsLongAndTheSameEachTime() {
        let rows = AppModel.demoLoadHistory(messages: AppModel.demoLoadMessages)
        XCTAssertEqual(rows.count, 160)
        XCTAssertEqual(rows.map(\.text), AppModel.demoLoadHistory(messages: AppModel.demoLoadMessages).map(\.text))
    }
}
