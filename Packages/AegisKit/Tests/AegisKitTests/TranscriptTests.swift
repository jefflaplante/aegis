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
