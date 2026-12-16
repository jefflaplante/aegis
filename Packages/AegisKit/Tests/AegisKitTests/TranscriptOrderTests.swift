import AegisCore
import XCTest
@testable import AegisKit
#if canImport(AppKit)
import AppKit
#endif

/// The order of a conversation's rows while frames and pages of history
/// arrive in the orders a gateway can send them: the rows on screen are in
/// the order the gateway stores them, and no message is shown twice.
@MainActor
final class TranscriptOrderTests: XCTestCase {
    private final class Outbox: @unchecked Sendable {
        private let lock = NSLock()
        private var frames: [[String: Any]] = []

        func take(_ data: Data) {
            guard let frame = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
            lock.withLock { frames.append(frame) }
        }

        func all(_ type: String) -> [[String: Any]] {
            lock.withLock { frames.filter { $0["type"] as? String == type } }
        }
    }

    private static let session = "sess-main"

    private var outbox = Outbox()
    private var model: AppModel!
    private var suite = ""

    override func setUp() async throws {
        #if canImport(AppKit)
        _ = NSApplication.shared
        #endif
        suite = "aegis.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        var settings = AppSettings()
        settings.voice.output = .off
        settings.replies.sound = false
        settings.replies.flash = false
        let store = SettingsStore(defaults: defaults)
        store.save(settings)
        outbox = Outbox()
        model = AppModel(store: store, token: nil)
        UserDefaults.standard.removeObject(forKey: model.scoped(AppModel.threadSyncFlagsKey))
        UserDefaults.standard.removeObject(forKey: model.scoped(AppModel.threadsDefaultsKey))
        model.loadIdentityState()
        let box = outbox
        model.gateway = GatewayConnection(outbox: { box.take($0) })
        model.connection = .online
        model.threadSyncCameOnline()
    }

    override func tearDown() async throws {
        model.connection = .idle
        model.threadSyncWentOffline()
        model.gateway = nil
        model = nil
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    // MARK: Frames

    private func feed(_ json: String) throws {
        model.route(try WireCodec.decode(Data(json.utf8)))
    }

    private func settle() async {
        for _ in 0..<20 { await Task.yield() }
        try? await Task.sleep(nanoseconds: 20_000_000)
        for _ in 0..<20 { await Task.yield() }
    }

    private func message(_ id: String, _ role: String, _ content: String) -> String {
        "{\"id\":\"\(id)\",\"role\":\"\(role)\",\"content\":\"\(content)\",\"timestamp\":\"2026-01-01T09:00:00Z\"}"
    }

    private func page(_ request: String, cursor: String, _ messages: [String]) throws {
        try feed(
            "{\"type\":\"thread_history\",\"request_id\":\"\(request)\",\"thread_id\":\"main\",\"session_key\":\"\(Self.session)\","
                + "\"epoch\":0,\"has_more\":false,\"after_cursor\":\"\(cursor)\",\"messages\":[" + messages.joined(separator: ",")
                + "]}")
    }

    private func lastHistoryRequest() throws -> [String: Any] {
        try XCTUnwrap(outbox.all("thread_history").last)
    }

    /// The connection's first frames and Main's newest page: one stored
    /// question and its reply, `m-1` and `m-2`.
    private func open(live: Bool = false) async throws {
        let supports = live ? "\"threads.v1\",\"threads.live.v1\"" : "\"threads.v1\""
        try feed("{\"type\":\"gateway_info\",\"assistant_name\":\"Aegis\",\"version\":\"1\",\"supports\":[\(supports)]}")
        try feed(
            "{\"type\":\"thread_op\",\"op\":\"snapshot\",\"rev\":1,\"max_open\":24,\"threads\":[{\"id\":\"main\",\"main\":true,"
                + "\"title\":\"Main\",\"title_auto\":false,\"session_key\":\"\(Self.session)\",\"position\":0,\"busy\":false,"
                + "\"keep\":false,\"stop_on_disconnect\":false,\"epoch\":0,\"message_count\":2,\"last_message_id\":\"m-2\","
                + "\"created_at\":\"2026-01-01T09:00:00Z\",\"updated_at\":\"2026-01-01T09:00:00Z\","
                + "\"last_activity_at\":\"2026-01-01T09:00:01Z\"}]}")
        await settle()
        let asked = try XCTUnwrap(lastHistoryRequest()["request_id"] as? String)
        try page(asked, cursor: "m-2", [message("m-1", "user", "earlier"), message("m-2", "assistant", "earlier reply")])
        await settle()
    }

    private func start(_ request: String, user: String?) throws {
        let named = user.map { "\"user_message_id\":\"\($0)\"," } ?? ""
        try feed(
            "{\"type\":\"stream_start\",\"session_key\":\"\(Self.session)\",\"request_id\":\"\(request)\",\(named)\"t_ms\":1}")
    }

    private func delta(_ request: String, _ text: String) throws {
        try feed(
            "{\"type\":\"stream_delta\",\"session_key\":\"\(Self.session)\",\"request_id\":\"\(request)\",\"delta\":\"\(text)\","
                + "\"t_ms\":2}")
    }

    private func end(_ request: String, content: String, reply: String?) throws {
        let named = reply.map { "\"message_id\":\"\($0)\"," } ?? ""
        try feed(
            "{\"type\":\"stream_end\",\"session_key\":\"\(Self.session)\",\"request_id\":\"\(request)\",\(named)"
                + "\"content\":\"\(content)\",\"t_ms\":3}")
    }

    private var rows: [ChatItem] { model.threads.first { $0.id == Threads.mainID }?.items ?? [] }

    /// The rows people wrote or the assistant answered, as "role: text".
    private var spoken: [String] {
        rows.filter { $0.role == .user || $0.role == .assistant }.map { ($0.role == .user ? "user: " : "assistant: ") + $0.text }
    }

    // MARK: A message folded into the running turn

    /// A message sent while a turn runs is folded into that turn: the
    /// gateway stores it before the reply, which goes on streaming into
    /// the row it started in. The line typed here used to stay under that
    /// row, so the answer to it grew above it, and the next read of the
    /// newest page turned the two around.
    func testAMessageFoldedIntoTheRunningTurnGoesBeforeItsReply() async throws {
        try await open()
        XCTAssertTrue(model.sendInMain("first question", requestID: "req-1"))
        try start("req-1", user: "m-3")
        try delta("req-1", "Working on it. ")
        XCTAssertTrue(model.sendInMain("and one more thing", requestID: "req-2"))
        try feed(
            "{\"type\":\"command_response\",\"session_key\":\"\(Self.session)\",\"request_id\":\"req-2\",\"command\":\"steered\","
                + "\"response\":\"\",\"message_id\":\"m-4\"}")
        try delta("req-1", "Both done.")
        model.flushStreamedText()
        XCTAssertEqual(
            spoken.suffix(3),
            ["user: first question", "user: and one more thing", "assistant: Working on it. Both done."],
            "while the reply streams")

        try end("req-1", content: "Working on it. Both done.", reply: "m-5")
        await settle()
        XCTAssertEqual(
            spoken,
            ["user: earlier", "assistant: earlier reply", "user: first question", "user: and one more thing",
             "assistant: Working on it. Both done."])
        XCTAssertEqual(Set(rows.map(\.id)).count, rows.count, "no row id twice")
    }

    /// A queued message runs as a turn of its own after the one it waited
    /// for: its line stays where it was typed.
    func testAQueuedMessageStaysAfterTheRunningReply() async throws {
        try await open()
        XCTAssertTrue(model.sendInMain("first question", requestID: "req-1"))
        try start("req-1", user: "m-3")
        try delta("req-1", "Working on it.")
        XCTAssertTrue(model.sendInMain("then this", requestID: "req-2"))
        try feed(
            "{\"type\":\"command_response\",\"session_key\":\"\(Self.session)\",\"request_id\":\"req-2\",\"command\":\"queued\","
                + "\"response\":\"Queued\"}")
        try end("req-1", content: "Working on it.", reply: "m-4")
        try start("req-2", user: "m-5")
        try delta("req-2", "Then that.")
        try end("req-2", content: "Then that.", reply: "m-6")
        await settle()
        XCTAssertEqual(
            spoken.suffix(4),
            ["user: first question", "assistant: Working on it.", "user: then this", "assistant: Then that."])
    }

    // MARK: A page that arrives before the stream names its lines

    /// The gateway stores a question before its turn starts. A page of
    /// "what was written since" read in that moment (the list said another
    /// device wrote, the thread was opened again) already holds it, while
    /// the line typed here has no stored id yet. The page's copy was shown
    /// as a second row, and `stream_start` naming the line left both.
    func testAPageHoldingTheQuestionBeforeItsStreamStartsShowsItOnce() async throws {
        try await open()
        XCTAssertTrue(model.sendInMain("the question", requestID: "req-1"))
        model.refreshHistory(Threads.mainID)
        await settle()
        let asked = try lastHistoryRequest()
        XCTAssertEqual(asked["after"] as? String, "m-2")
        try page(try XCTUnwrap(asked["request_id"] as? String), cursor: "m-3", [message("m-3", "user", "the question")])
        try start("req-1", user: "m-3")
        try delta("req-1", "The answer.")
        try end("req-1", content: "The answer.", reply: "m-4")
        await settle()
        XCTAssertEqual(spoken, ["user: earlier", "assistant: earlier reply", "user: the question", "assistant: The answer."])
        XCTAssertEqual(rows.compactMap(\.messageID), ["m-1", "m-2", "m-3", "m-4"])
        XCTAssertEqual(Set(rows.map(\.id)).count, rows.count, "no row id twice")
    }

    // MARK: A page read after the stream named its lines

    /// A turn's two lines have their stored ids from the stream's frames,
    /// ahead of the cursor history is read from. A page read from that
    /// cursor then holds messages stored between lines already shown (one
    /// another device folded into the turn, whose live frame did not come;
    /// a line the gateway wrote itself). They belong where the gateway has
    /// them, not under the reply.
    func testAMessageStoredInsideATurnIsPlacedWhereTheGatewayHasIt() async throws {
        try await open()
        XCTAssertTrue(model.sendInMain("the question", requestID: "req-1"))
        try start("req-1", user: "m-3")
        try delta("req-1", "The answer.")
        try end("req-1", content: "The answer.", reply: "m-5")
        await settle()
        model.refreshHistory(Threads.mainID)
        await settle()
        let asked = try lastHistoryRequest()
        try page(
            try XCTUnwrap(asked["request_id"] as? String), cursor: "m-5",
            [message("m-3", "user", "the question"), message("m-4", "user", "added from the phone"),
             message("m-5", "assistant", "The answer.")])
        await settle()
        XCTAssertEqual(
            spoken,
            ["user: earlier", "assistant: earlier reply", "user: the question", "user: added from the phone",
             "assistant: The answer."])
    }

    // MARK: An error for another request

    /// A message sent while a turn runs can be refused by itself. Its
    /// error ended every reply still streaming: the running reply stopped
    /// being drawn as it grew, and its new text showed only once the
    /// window was drawn again (a resize, another thread and back).
    func testAnErrorForAnotherRequestLeavesTheRunningReplyStreaming() async throws {
        try await open()
        XCTAssertTrue(model.sendInMain("first question", requestID: "req-1"))
        try start("req-1", user: "m-3")
        try delta("req-1", "Working on it.")
        XCTAssertTrue(model.sendInMain("something the gateway refuses", requestID: "req-2"))
        try feed(
            "{\"type\":\"error_response\",\"session_key\":\"\(Self.session)\",\"request_id\":\"req-2\","
                + "\"code\":\"invalid_request\",\"message\":\"That message was refused\"}")
        let reply = try XCTUnwrap(rows.first { $0.id == "req-1" })
        XCTAssertTrue(reply.streaming, "the running reply is still the row its text streams into")
        let main = try XCTUnwrap(model.threads.first { $0.id == Threads.mainID })
        XCTAssertTrue(main.busy)
        XCTAssertTrue(rows.contains { $0.role == .fault && $0.text == "That message was refused" })

        try delta("req-1", " Still going.")
        model.flushStreamedText()
        XCTAssertEqual(rows.first { $0.id == "req-1" }?.text, "Working on it. Still going.")
        try end("req-1", content: "Working on it. Still going. Done.", reply: "m-4")
        await settle()
        XCTAssertEqual(rows.first { $0.id == "req-1" }?.text, "Working on it. Still going. Done.")
        XCTAssertFalse(try XCTUnwrap(model.threads.first { $0.id == Threads.mainID }).busy)
    }

    /// The running turn's own error ends it, as before.
    func testATurnsOwnErrorEndsItsReply() async throws {
        try await open()
        XCTAssertTrue(model.sendInMain("first question", requestID: "req-1"))
        try start("req-1", user: "m-3")
        try delta("req-1", "Working on it.")
        try feed(
            "{\"type\":\"error_response\",\"session_key\":\"\(Self.session)\",\"request_id\":\"req-1\","
                + "\"code\":\"failed\",\"message\":\"The model failed\"}")
        XCTAssertEqual(rows.first { $0.id == "req-1" }?.streaming, false)
        XCTAssertFalse(try XCTUnwrap(model.threads.first { $0.id == Threads.mainID }).busy)
        try feed("{\"type\":\"error_response\",\"session_key\":\"\(Self.session)\",\"code\":\"failed\",\"message\":\"x\"}")
    }
}
