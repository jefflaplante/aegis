import XCTest
@testable import AegisCore

/// How a page joins the transcript: no line twice, lines typed here
/// confirmed only once the gateway took them, bounded.
final class TranscriptMergeTests: XCTestCase {
    private func stored(_ id: String, _ role: String = "assistant", _ text: String) -> TranscriptLine {
        TranscriptLine(key: "m:" + id, origin: .stored, messageID: id, role: role, text: text)
    }

    private func pending(_ key: String, _ role: String, _ text: String) -> TranscriptLine {
        TranscriptLine(key: key, origin: .pending, role: role, text: text)
    }

    private func fixed(_ key: String, _ role: String, _ text: String) -> TranscriptLine {
        TranscriptLine(key: key, origin: .other, role: role, text: text)
    }

    /// A line the gateway took and has not stored yet stays after the page;
    /// the confirmed ones take the stored lines' places.
    func testANewestPageReplacesAndKeepsWhatTheGatewayTook() {
        let local = [
            stored("m-1", "user", "old"),
            fixed("n", "notice", "Still working"),
            pending("u1", "user", "question"),
            pending("r1", "assistant", "the answer"),
            pending("u2", "user", "queued, not stored yet"),
        ]
        let page = [
            HistoryMessage(id: "m-7", role: "user", content: "question"),
            HistoryMessage(id: "m-8", role: "assistant", content: "the answer"),
        ]
        let result = TranscriptMerge.replace(local, with: page)
        XCTAssertEqual(result.lines.map(\.key), ["u1", "r1", "u2"], "no line twice; the notice went with the line it followed")
        XCTAssertEqual(result.lines.map(\.messageID), ["m-7", "m-8", nil])
        XCTAssertEqual(result.confirmed, ["u1": "m-7", "r1": "m-8"])
    }

    /// H1: a line the gateway never took (refused, failed, an approval
    /// answer it consumed) keeps its place, never sinks to the bottom and
    /// never takes a stored message with the same words.
    func testALineTheGatewayNeverTookKeepsItsPlace() {
        let local = [
            stored("m-1", "user", "deploy?"),
            stored("m-2", "assistant", "Approve the deploy?"),
            fixed("u-approve", "user", "yes"),
            stored("m-3", "assistant", "Deployed."),
            fixed("u-refused", "user", "ok"),
            fixed("f1", "fault", "Not connected to the gateway, so that was not sent."),
        ]
        let page = [
            HistoryMessage(id: "m-1", role: "user", content: "deploy?"),
            HistoryMessage(id: "m-2", role: "assistant", content: "Approve the deploy?"),
            HistoryMessage(id: "m-3", role: "assistant", content: "Deployed."),
            HistoryMessage(id: "m-4", role: "user", content: "ok"),
            HistoryMessage(id: "m-5", role: "assistant", content: "Fine."),
        ]
        let replaced = TranscriptMerge.replace(local, with: page)
        XCTAssertEqual(replaced.lines.map(\.key), ["m:m-1", "m:m-2", "u-approve", "m:m-3", "u-refused", "f1", "m:m-4", "m:m-5"])
        XCTAssertTrue(replaced.confirmed.isEmpty, "the stored \"ok\" from elsewhere is not the refused one")
        let appended = TranscriptMerge.append(local, with: Array(page.suffix(2)))
        XCTAssertEqual(appended.lines.map(\.key), ["m:m-1", "m:m-2", "u-approve", "m:m-3", "u-refused", "f1", "m:m-4", "m:m-5"])
        XCTAssertTrue(appended.confirmed.isEmpty)
    }

    /// M2: "ok" sent twice; each stored row is taken once, in order.
    func testTheSameWordsTwiceMatchInOrder() {
        let local = [
            stored("m-1", "assistant", "Ready?"),
            pending("u1", "user", "ok"),
            pending("r1", "assistant", "Step one done."),
            pending("u2", "user", "ok"),
        ]
        let firstPair = [
            HistoryMessage(id: "m-2", role: "user", content: "ok"),
            HistoryMessage(id: "m-3", role: "assistant", content: "Step one done."),
        ]
        let first = TranscriptMerge.append(local, with: firstPair)
        XCTAssertEqual(first.confirmed, ["u1": "m-2", "r1": "m-3"], "the second \"ok\" waits")
        XCTAssertNil(first.lines.last?.messageID)
        let second = TranscriptMerge.append(first.lines, with: firstPair + [HistoryMessage(id: "m-4", role: "user", content: "ok")])
        XCTAssertEqual(second.confirmed, ["u2": "m-4"])
    }

    /// M2: an older stored message with the same words is never taken.
    func testOnlyMessagesNewerThanTheShownOnesMatch() {
        let local = [
            stored("m-1", "user", "yes"),
            stored("m-2", "assistant", "Done."),
            pending("u1", "user", "yes"),
        ]
        let page = [
            HistoryMessage(id: "m-1", role: "user", content: "yes"),
            HistoryMessage(id: "m-2", role: "assistant", content: "Done."),
        ]
        XCTAssertTrue(TranscriptMerge.replace(local, with: page).confirmed.isEmpty)
        XCTAssertEqual(TranscriptMerge.replace(local, with: page).lines.map(\.key), ["m:m-1", "m:m-2", "u1"])
    }

    /// M2: "yes" from another device just before this one's: the stored
    /// pair with this device's reply is taken, the other is shown as new.
    func testTheSameWordsFromAnotherDevice() {
        let local = [
            stored("m-1", "assistant", "Continue?"),
            pending("u1", "user", "yes"),
            pending("r1", "assistant", "Continuing with job B."),
        ]
        let page = [
            HistoryMessage(id: "m-2", role: "user", content: "yes"),
            HistoryMessage(id: "m-3", role: "assistant", content: "Continuing with job A."),
            HistoryMessage(id: "m-4", role: "user", content: "yes"),
            HistoryMessage(id: "m-5", role: "assistant", content: "Continuing with job B."),
        ]
        let result = TranscriptMerge.append(local, with: page)
        XCTAssertEqual(result.confirmed, ["u1": "m-4", "r1": "m-5"])
        XCTAssertEqual(result.lines.map(\.messageID), ["m-1", "m-2", "m-3", "m-4", "m-5"])
    }

    /// M2: a short reply still streaming is never matched, even when an
    /// older stored reply starts with it; a finished one needs equal text.
    func testAStreamingPrefixMatchesNothing() {
        var streaming = pending("req-2", "assistant", "Sure")
        streaming.streaming = true
        let local = [stored("m-1", "user", "again"), streaming]
        let page = [HistoryMessage(id: "m-2", role: "assistant", content: "Sure, here is the list: a, b, c.")]
        XCTAssertTrue(TranscriptMerge.append(local, with: page).confirmed.isEmpty)
        var finished = streaming
        finished.streaming = false
        XCTAssertTrue(TranscriptMerge.append([local[0], finished], with: page).confirmed.isEmpty, "not the start of another reply")
    }

    /// M2: pictures alone match only pictures alone, as many.
    func testAnImageOnlyLineMatchesOnlyTheSameImages() {
        var photos = pending("u1", "user", "")
        photos.imageCount = 2
        let one = HistoryMessage(id: "m-2", role: "user", content: "[Sent a photo]\n[Attached image: a.png]")
        let words = HistoryMessage(id: "m-3", role: "user", content: "")
        let two = HistoryMessage(id: "m-4", role: "user", content: "[Sent a photo]\n[Attached image: a.png]\n[Attached image: b.png]")
        XCTAssertTrue(TranscriptMerge.append([photos], with: [one, words]).confirmed.isEmpty)
        XCTAssertEqual(TranscriptMerge.append([photos], with: [one, words, two]).confirmed, ["u1": "m-4"])
        let media = HistoryMessage(id: "m-5", role: "user", content: "", media: ["x", "y"])
        XCTAssertEqual(TranscriptMerge.append([photos], with: [media]).confirmed, ["u1": "m-5"])
    }

    /// M2: a stored id named on a stream frame is matched by id only.
    func testAnExpectedIDMatchesByIDOnly() {
        var mine = pending("u1", "user", "yes")
        mine.expectedID = "m-4"
        var reply = pending("req-1", "assistant", "Done")
        reply.expectedID = "m-5"
        let page = [
            HistoryMessage(id: "m-2", role: "user", content: "yes"),
            HistoryMessage(id: "m-4", role: "user", content: "yes"),
            HistoryMessage(id: "m-5", role: "assistant", content: "Done, and more."),
        ]
        XCTAssertEqual(TranscriptMerge.append([mine, reply], with: page).confirmed, ["u1": "m-4", "req-1": "m-5"])
        XCTAssertTrue(TranscriptMerge.append([mine], with: Array(page.prefix(1))).confirmed.isEmpty, "never by text")
    }

    /// M1: at the cap, reading back keeps the page it just read and drops
    /// the newest lines instead (and says so, so the newest page is read
    /// again on the way back).
    func testReadingBackAtTheCapDropsTheNewestEnd() {
        let local = (100..<(100 + TranscriptMerge.maxScrolledLines)).map { stored("m-\($0)", "assistant", "\($0)") }
        let page = (50..<100).map { HistoryMessage(id: "m-\($0)", role: "assistant", content: "\($0)") }
        let result = TranscriptMerge.prepend(local, with: page)
        XCTAssertEqual(result.lines.count, TranscriptMerge.maxScrolledLines)
        XCTAssertEqual(result.lines.first?.messageID, "m-50", "the page read is kept")
        XCTAssertEqual(result.lines.last?.messageID, "m-\(100 + TranscriptMerge.maxScrolledLines - 51)")
        XCTAssertTrue(result.trimmedTail)
        XCTAssertFalse(result.trimmed)
    }

    /// L6: back to synced after the device kept its own transcript: lines
    /// without ids are not kept beside the stored ones.
    func testACleanReplaceKeepsOnlyStoredLines() {
        var live = pending("req-9", "assistant", "Wor")
        live.streaming = true
        let local = [pending("u1", "user", "hi there"), fixed("n", "notice", "x"), pending("u2", "user", "local only"), live]
        let page = [HistoryMessage(id: "m-1", role: "user", content: "hi there")]
        XCTAssertEqual(TranscriptMerge.replace(local, with: page, clean: true).lines.map(\.key), ["u1", "req-9"])
    }

    func testUserLinesWaitForTheGatewayToTakeThem() {
        XCTAssertEqual(UserLineState.lineID("req_1"), "u-req_1")
        XCTAssertTrue(UserLineState.takenBy(command: "queued"))
        XCTAssertTrue(UserLineState.takenBy(command: "steered"))
        XCTAssertFalse(UserLineState.takenBy(command: "/stop"))
        XCTAssertFalse(UserLineState.takenBy(command: "approval"))
    }

    /// A reply streamed here and the catch-up page that stores it.
    func testCatchUpConfirmsTheStreamedReplyInPlace() {
        let local = [
            stored("m-1", "user", "earlier"),
            pending("u1", "user", "now this"),
            TranscriptLine(key: "req-1", origin: .pending, role: "assistant", text: "Job A ran", interrupted: true),
        ]
        let page = [
            HistoryMessage(id: "m-2", role: "user", content: "now this"),
            HistoryMessage(id: "m-3", role: "assistant", content: "Job A ran twice"),
        ]
        let result = TranscriptMerge.append(local, with: page)
        XCTAssertEqual(result.lines.map(\.key), ["m:m-1", "u1", "req-1"])
        XCTAssertEqual(result.lines.map(\.messageID), ["m-1", "m-2", "m-3"])
        XCTAssertEqual(result.lines[2].text, "Job A ran twice", "the connection cut the stream: the stored reply completes it")
        XCTAssertEqual(result.confirmed, ["u1": "m-2", "req-1": "m-3"])
    }

    func testAnotherDevicesMessagesGoBeforeWhatIsPendingHere() {
        let local = [stored("m-1", "user", "a"), pending("u9", "user", "mine, not stored yet")]
        // A page is in the order the gateway stores messages.
        let page = [
            HistoryMessage(id: "m-1", role: "user", content: "a"),
            HistoryMessage(id: "m-2", role: "user", content: "from the phone"),
        ]
        let result = TranscriptMerge.append(local, with: page)
        XCTAssertEqual(result.lines.map(\.key), ["m:m-1", "m:m-2", "u9"], "shown once, pending last")
    }

    func testAMessageStoredBeforeOneShownGoesBeforeIt() {
        let local = [stored("m-1", "user", "a"), stored("m-3", "assistant", "c"), pending("u9", "user", "mine")]
        let page = [
            HistoryMessage(id: "m-1", role: "user", content: "a"),
            HistoryMessage(id: "m-2", role: "user", content: "from the phone"),
            HistoryMessage(id: "m-3", role: "assistant", content: "c"),
        ]
        let result = TranscriptMerge.append(local, with: page)
        XCTAssertEqual(result.lines.map(\.key), ["m:m-1", "m:m-2", "m:m-3", "u9"])
    }

    func testAPhotoMessageMatchesWhatWasTyped() {
        let local = [pending("u1", "user", "look at this")]
        let page = [HistoryMessage(id: "m-5", role: "user", content: "[Photo] look at this\n[Attached image: a.png]")]
        XCTAssertEqual(TranscriptMerge.append(local, with: page).confirmed, ["u1": "m-5"])
    }

    func testOlderPagesSkipWhatIsShown() {
        let local = [stored("m-5", "assistant", "five"), stored("m-6", "assistant", "six")]
        let page = [HistoryMessage(id: "m-4", role: "user", content: "four"), HistoryMessage(id: "m-5", role: "assistant", content: "five")]
        XCTAssertEqual(TranscriptMerge.prepend(local, with: page).lines.map(\.key), ["m:m-4", "m:m-5", "m:m-6"])
    }

    func testTheTranscriptStaysBounded() {
        let local = (0..<TranscriptMerge.maxLines).map { stored("m-\($0)", "assistant", "\($0)") }
        let result = TranscriptMerge.append(local, with: [HistoryMessage(id: "m-new", role: "assistant", content: "new")])
        XCTAssertEqual(result.lines.count, TranscriptMerge.maxLines)
        XCTAssertTrue(result.trimmed)
        XCTAssertEqual(result.lines.first?.messageID, "m-1", "the oldest went")
        XCTAssertEqual(result.lines.last?.messageID, "m-new")
        let scrolled = TranscriptMerge.prepend(local, with: (0..<100).map { HistoryMessage(id: "o-\($0)", role: "user", content: "o") })
        XCTAssertEqual(scrolled.lines.count, TranscriptMerge.maxLines + 100, "reading back may hold more")
    }
}
