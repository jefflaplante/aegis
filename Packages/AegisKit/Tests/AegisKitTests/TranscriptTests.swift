import Combine
import XCTest
@testable import AegisKit

@MainActor
final class TranscriptTests: XCTestCase {
    func testWritingRowsPublishesTheTranscriptAndTellsTheModel() {
        let transcript = Transcript()
        var published = 0
        var told = 0
        let watching = transcript.objectWillChange.sink { published += 1 }
        transcript.onRowsChange = { told += 1 }

        transcript.items = [ChatItem(id: "a", role: .user, text: "hello")]
        transcript.items[0].text = "hello there"

        XCTAssertEqual(transcript.items.map(\.text), ["hello there"])
        XCTAssertEqual(published, 2)
        XCTAssertEqual(told, 2)
        watching.cancel()
    }

    func testStreamedTextIsAddedToItsRowWithoutTellingTheModel() {
        let transcript = Transcript()
        transcript.items = [
            ChatItem(id: "q", role: .user, text: "question"),
            ChatItem(id: "req-1", role: .assistant, text: "", streaming: true),
        ]
        var published = 0
        var told = 0
        // Told to the row the text belongs to (`live`), not to whoever
        // watches the rows.
        var rows = 0
        let watchingRows = transcript.objectWillChange.sink { rows += 1 }
        let watching = transcript.live.objectWillChange.sink { published += 1 }
        transcript.onRowsChange = { told += 1 }

        let first = transcript.appendStreamed("Hel", to: "req-1")
        let second = transcript.appendStreamed("lo", to: "req-1")

        XCTAssertEqual(first?.text, "Hel")
        XCTAssertEqual(first?.started, true)
        XCTAssertEqual(second?.text, "Hello")
        XCTAssertEqual(second?.started, false)
        XCTAssertEqual(transcript.items.map(\.text), ["question", "Hello"])
        XCTAssertEqual(published, 2)
        XCTAssertEqual(rows, 0)
        XCTAssertEqual(told, 0)
        watching.cancel()
        watchingRows.cancel()
    }

    /// A row whose stream was taken for ended watches nothing: text that
    /// still arrives for it has to have the rows drawn again, or it is in
    /// the transcript and not on screen.
    func testStreamedTextForARowNoLongerStreamingPublishesTheRows() {
        let transcript = Transcript()
        transcript.items = [ChatItem(id: "req-1", role: .assistant, text: "So far", streaming: false)]
        var rows = 0
        var told = 0
        let watching = transcript.objectWillChange.sink { rows += 1 }
        transcript.onRowsChange = { told += 1 }

        XCTAssertEqual(transcript.appendStreamed(" and more", to: "req-1")?.text, "So far and more")
        XCTAssertEqual(transcript.items.map(\.text), ["So far and more"])
        XCTAssertEqual(rows, 1)
        XCTAssertEqual(told, 1)
        watching.cancel()
    }

    func testStreamedTextForARowThatIsNotThereIsDropped() {
        let transcript = Transcript()
        transcript.items = [ChatItem(id: "req-1", role: .assistant, text: "kept")]
        var published = 0
        let watching = transcript.objectWillChange.sink { published += 1 }

        XCTAssertNil(transcript.appendStreamed("lost", to: "req-2"))
        XCTAssertEqual(transcript.items.map(\.text), ["kept"])
        XCTAssertEqual(published, 0)
        watching.cancel()
    }

    func testStreamedTextFollowsItsRowWhenRowsMove() {
        let transcript = Transcript()
        transcript.items = [
            ChatItem(id: "old", role: .assistant, text: "earlier"),
            ChatItem(id: "req-1", role: .assistant, text: ""),
        ]
        XCTAssertEqual(transcript.appendStreamed("one", to: "req-1")?.text, "one")
        // A message folded in before the reply, then older rows trimmed.
        transcript.items.insert(ChatItem(id: "folded", role: .user, text: "also"), at: 1)
        XCTAssertEqual(transcript.appendStreamed(" two", to: "req-1")?.text, "one two")
        transcript.items.removeFirst(2)
        XCTAssertEqual(transcript.appendStreamed(" three", to: "req-1")?.text, "one two three")
        // Two replies streaming in turn.
        transcript.items.append(ChatItem(id: "req-2", role: .assistant, text: ""))
        XCTAssertEqual(transcript.appendStreamed("b", to: "req-2")?.text, "b")
        XCTAssertEqual(transcript.appendStreamed("!", to: "req-1")?.text, "one two three!")
        XCTAssertEqual(transcript.items.map(\.text), ["one two three!", "b"])
    }

    func testAThreadsRowsAreItsTranscripts() {
        let thread = Conversation(id: "t1", title: "One")
        var published = 0
        let watching = thread.transcript.objectWillChange.sink { published += 1 }

        // Writing the rows does not change the thread: a constant will do.
        thread.items.append(ChatItem(id: "a", role: .assistant, text: "hi"))

        XCTAssertEqual(thread.transcript.items.map(\.id), ["a"])
        XCTAssertEqual(published, 1)
        watching.cancel()
    }

    func testACopyOfAThreadSharesItsTranscript() {
        let thread = Conversation(id: "t1", title: "One")
        var renamed = thread
        renamed.id = "t2"
        renamed.items = [ChatItem(id: "a", role: .user, text: "kept")]

        XCTAssertTrue(renamed.transcript === thread.transcript)
        XCTAssertEqual(thread.items.map(\.text), ["kept"])
        // Another thread has its own.
        XCTAssertFalse(Conversation(id: "t3", title: "Three").transcript === thread.transcript)
    }
}
