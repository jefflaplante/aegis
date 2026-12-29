import AegisCore
@testable import AegisScene
import XCTest
@testable import AegisKit
#if canImport(AppKit)
import AppKit
#endif

/// The model driven by the gateway's frames, as they are on the wire, with
/// a connection that opens no socket and keeps what the model sends.
///
/// The frames of a plain turn are the ones captured from a gateway with
/// thread sync, in their order: `thread.busy` with `busy` true when the
/// turn starts (the session's count before the question, and a new
/// `last_activity_at`: the start moves the session's time), then
/// `stream_start`, the deltas and `stream_end`, then `thread.busy` twice
/// with `busy` false, the count with both lines and the reply as the
/// newest message (after the stream, and when the runner lets go). An
/// empty thread's entry has a count of 0 and names no message, and its
/// newest page has no messages and an empty `after_cursor`.
@MainActor
final class OwnTurnFramesTests: XCTestCase {
    /// What the model handed to the socket.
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
    private var second = 0

    override func setUp() async throws {
        #if canImport(AppKit)
        // A reply asks whether the app's window is in view.
        _ = NSApplication.shared
        #endif
        suite = "aegis.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        // Nothing is played, spoken or opened for a reply.
        var settings = AppSettings()
        settings.voice.output = .off
        settings.replies.sound = false
        settings.replies.flash = false
        let store = SettingsStore(defaults: defaults)
        store.save(settings)
        outbox = Outbox()
        second = 0
        model = AppModel(store: store, token: nil)
        // An identity that has no thread sync yet, whatever an earlier run
        // of the tests left behind.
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

    /// The model's sends leave in tasks of their own.
    private func settle() async {
        for _ in 0..<20 { await Task.yield() }
        try? await Task.sleep(nanoseconds: 20_000_000)
        for _ in 0..<20 { await Task.yield() }
    }

    /// A later `last_activity_at` each time it is asked: the session's
    /// time moves with every state change of a turn.
    private func time() -> String {
        second += 1
        return String(format: "2026-01-01T10:%02d:%02dZ", second / 60, second % 60)
    }

    private func entry(count: Int, last: String?) -> String {
        let named = last.map { "\"last_message_id\":\"\($0)\"," } ?? ""
        return "{\"id\":\"main\",\"main\":true,\"title\":\"Main\",\"title_auto\":false,\"session_key\":\"\(Self.session)\","
            + "\"position\":0,\"busy\":false,\"keep\":false,\"stop_on_disconnect\":false,\"epoch\":0,"
            + "\"message_count\":\(count),\(named)\"created_at\":\"2026-01-01T09:00:00Z\","
            + "\"updated_at\":\"2026-01-01T09:00:00Z\",\"last_activity_at\":\"\(time())\"}"
    }

    private func busy(_ busy: Bool, count: Int, last: String?, at: String? = nil) throws {
        let named = last.map { "\"last_message_id\":\"\($0)\"," } ?? ""
        try feed(
            "{\"type\":\"thread_op\",\"op\":\"thread.busy\",\"id\":\"main\",\"busy\":\(busy),\"message_count\":\(count),"
                + "\(named)\"last_activity_at\":\"\(at ?? time())\"}")
    }

    /// The connection's first frames, and the newest page of Main: a
    /// transcript of `count` messages read to its end (0: an empty thread).
    private func open(count: Int, named: Bool = true) async throws {
        try feed(#"{"type":"gateway_info","assistant_name":"Aegis","version":"1","supports":["threads.v1"]}"#)
        try feed(
            "{\"type\":\"thread_op\",\"op\":\"snapshot\",\"rev\":1,\"max_open\":24,\"threads\":["
                + entry(count: count, last: named && count > 0 ? "m-\(count)" : nil) + "]}")
        await settle()
        XCTAssertEqual(pages, 1, "the thread on screen reads its newest page")
        let asked = try XCTUnwrap(outbox.all("thread_history").last?["request_id"] as? String)
        guard count > 0 else {
            try feed(
                "{\"type\":\"thread_history\",\"request_id\":\"\(asked)\",\"thread_id\":\"main\",\"session_key\":\"\(Self.session)\","
                    + "\"epoch\":0,\"has_more\":false,\"after_cursor\":\"\",\"messages\":[]}")
            await settle()
            return
        }
        try feed(
            "{\"type\":\"thread_history\",\"request_id\":\"\(asked)\",\"thread_id\":\"main\",\"session_key\":\"\(Self.session)\","
                + "\"epoch\":0,\"has_more\":false,\"after_cursor\":\"m-\(count)\",\"messages\":["
                + "{\"id\":\"m-\(count - 1)\",\"role\":\"user\",\"content\":\"earlier\",\"timestamp\":\"2026-01-01T09:00:00Z\"},"
                + "{\"id\":\"m-\(count)\",\"role\":\"assistant\",\"content\":\"earlier reply\",\"timestamp\":\"2026-01-01T09:00:01Z\"}]}")
        await settle()
    }

    /// What the list says after a turn's `stream_end`.
    private struct Listed {
        var count: Int
        var last: String?
    }

    /// One plain turn from `count` messages. `listed`: what the ops after
    /// the stream say; by default both lines and the reply as the newest.
    private func turn(
        _ number: Int, from count: Int, named: Bool = true, listed: Listed? = nil, deltas: Int = 600
    ) async throws {
        let request = "req-\(number)"
        let reply = "m-\(count + 2)"
        let stamp = number * 100_000
        XCTAssertTrue(model.sendInMain("question \(number)", requestID: request))
        // The turn starts: the count before the question.
        try busy(true, count: count, last: named && count > 0 ? "m-\(count)" : nil)
        try feed(
            "{\"type\":\"stream_start\",\"session_key\":\"\(Self.session)\",\"request_id\":\"\(request)\","
                + "\"user_message_id\":\"m-\(count + 1)\",\"t_ms\":\(stamp)}")
        for index in 0..<deltas {
            try feed(
                "{\"type\":\"stream_delta\",\"session_key\":\"\(Self.session)\",\"request_id\":\"\(request)\","
                    + "\"delta\":\"w\(index) \",\"t_ms\":\(stamp + index)}")
        }
        let text = (0..<deltas).map { "w\($0) " }.joined()
        try feed(
            "{\"type\":\"stream_end\",\"session_key\":\"\(Self.session)\",\"request_id\":\"\(request)\","
                + "\"content\":\"\(text)\",\"message_id\":\"\(reply)\",\"t_ms\":\(stamp + deltas)}")
        let after = listed ?? Listed(count: count + 2, last: named ? reply : nil)
        // After the stream, and when the runner lets go: the same entry
        // twice.
        let ended = time()
        try busy(false, count: after.count, last: after.last, at: ended)
        try busy(false, count: after.count, last: after.last, at: ended)
        await settle()
    }

    private var pages: Int { outbox.all("thread_history").count }

    private func ownTurnPages(_ label: MetricLabel) -> UInt64 {
        Perf.registry.snapshot().series(.historyOwnTurnPage, label)?.count ?? 0
    }

    // MARK: Settled by the list

    /// What a turn waits for is on its thread until the gateway says it is
    /// over, the reply goes on, or the turn or the connection ends; the
    /// watch hears of it by request.
    func testAWaitIsShownUntilItIsOver() async throws {
        try await open(count: 2)
        var watch: [String] = []
        model.onRequestWaiting = { watch.append("\($0):\($1)") }
        func wait(_ reason: String, ahead: Int = 0) throws {
            try feed("{\"type\":\"turn_wait\",\"session_key\":\"\(Self.session)\",\"request_id\":\"r1\",\"reason\":\"\(reason)\",\"ahead\":\(ahead)}")
        }
        func frame(_ type: String, _ rest: String) throws {
            try feed("{\"type\":\"\(type)\",\"session_key\":\"\(Self.session)\",\"request_id\":\"r1\"\(rest)}")
        }
        // Before the turn's own stream: another conversation runs first.
        XCTAssertTrue(model.sendInMain("hello", requestID: "r1"))
        try wait("own_chat")
        XCTAssertEqual(model.turnWait?.reason, "own_chat")
        try wait("")
        XCTAssertNil(model.turnWait)

        try frame("stream_start", "")
        try wait("model", ahead: 2)
        XCTAssertEqual(model.presenceStatus(listening: false, speaking: false), "Waiting for the model: 2 ahead of you")
        XCTAssertEqual(model.threadList.first?.waiting, "Waiting for the model: 2 ahead of you")
        try wait("model", ahead: 1)
        XCTAssertEqual(model.turnWait?.ahead, 1)
        try frame("stream_delta", ",\"delta\":\"Hi\"")
        XCTAssertNil(model.turnWait, "the reply goes on")
        XCTAssertEqual(watch.first, "r1:Waiting for your other conversation to finish")
        XCTAssertEqual(watch.last, "r1:")

        try wait("provider_busy")
        try frame("stream_end", ",\"content\":\"Hi\",\"message_id\":\"m-4\"")
        XCTAssertNil(model.turnWait, "the turn ended")
        try wait("model")
        try frame("error_response", ",\"code\":\"ai_error\",\"message\":\"x\"")
        XCTAssertNil(model.turnWait, "the turn failed")
    }

    func testTwoPlainTurnsAskForNoPage() async throws {
        try await open(count: 12)
        let skipped = ownTurnPages(.skipped)
        let read = ownTurnPages(.read) + ownTurnPages(.readAfterList)

        try await turn(1, from: 12)
        XCTAssertEqual(pages, 1, "the first turn is settled by the list's op")
        try await turn(2, from: 14)
        XCTAssertEqual(pages, 1, "and the second, from the entry the first left")

        XCTAssertEqual(ownTurnPages(.skipped), skipped + 2)
        XCTAssertEqual(ownTurnPages(.read) + ownTurnPages(.readAfterList), read)
        // The lines have their stored ids, and the next read starts after
        // the last reply.
        let main = try XCTUnwrap(model.threads.first { $0.id == Threads.mainID })
        XCTAssertEqual(main.items.compactMap(\.messageID), ["m-11", "m-12", "m-13", "m-14", "m-15", "m-16"])
        XCTAssertEqual(main.history.afterCursor, "m-16")
        XCTAssertNil(main.history.ownTurn)
        XCTAssertEqual(main.history.mark?.messageCount, 16)
        XCTAssertEqual(main.history.mark?.lastMessageID, "m-16")
        XCTAssertEqual(main.items.last?.text.hasPrefix("w0 w1 "), true)
    }

    func testThreeTurnsFromAnEmptyThreadAskForNoPage() async throws {
        // As captured: a new thread, count 0 and no newest message, an
        // empty newest page; then three plain turns.
        try await open(count: 0)
        let skipped = ownTurnPages(.skipped)
        let read = ownTurnPages(.read) + ownTurnPages(.readAfterList)

        try await turn(1, from: 0)
        XCTAssertEqual(pages, 1, "the first turn of an empty thread is settled by the list's op")
        var main = try XCTUnwrap(model.threads.first { $0.id == Threads.mainID })
        XCTAssertEqual(main.history.afterCursor, "m-2")
        XCTAssertEqual(main.history.oldestID, "m-1", "the anchor for reading back")
        XCTAssertFalse(main.history.hasOlder)
        try await turn(2, from: 2)
        try await turn(3, from: 4)
        XCTAssertEqual(pages, 1)

        XCTAssertEqual(ownTurnPages(.skipped), skipped + 3)
        XCTAssertEqual(ownTurnPages(.read) + ownTurnPages(.readAfterList), read)
        main = try XCTUnwrap(model.threads.first { $0.id == Threads.mainID })
        XCTAssertEqual(main.items.compactMap(\.messageID), ["m-1", "m-2", "m-3", "m-4", "m-5", "m-6"])
        XCTAssertEqual(main.history.afterCursor, "m-6")
        XCTAssertEqual(main.history.mark?.messageCount, 6)
        XCTAssertEqual(main.history.mark?.lastMessageID, "m-6")
    }

    func testAnEmptyThreadWhoseListNamesNoReplyReadsItsNewestPage() async throws {
        // A gateway without `last_message_id`: the count alone does not
        // settle the first turn of an empty thread.
        try await open(count: 0, named: false)
        try await turn(1, from: 0, named: false)
        XCTAssertEqual(pages, 2)
        XCTAssertNil(outbox.all("thread_history").last?["after"], "the newest page: nothing was read to start after")
    }

    func testAnEmptyThreadSomeoneElseWroteToReadsItsNewestPage() async throws {
        try await open(count: 0)
        try await turn(1, from: 0, listed: Listed(count: 3, last: "m-2"))
        XCTAssertEqual(pages, 2)
    }

    // MARK: Still read

    func testAnotherNewestMessageReadsThePage() async throws {
        try await open(count: 12)
        let disagreed = ownTurnPages(.readAfterList)
        // The right count, and someone else's message as the newest.
        try await turn(1, from: 12, listed: Listed(count: 14, last: "m-other"))
        XCTAssertEqual(pages, 2)
        XCTAssertEqual(outbox.all("thread_history").last?["after"] as? String, "m-12", "from the cursor before the turn")
        XCTAssertEqual(ownTurnPages(.readAfterList), disagreed + 1)
    }

    func testACountOffByOneReadsThePage() async throws {
        try await open(count: 12)
        // The reply is the newest, and something else was stored before it.
        try await turn(1, from: 12, listed: Listed(count: 15, last: "m-14"))
        XCTAssertEqual(pages, 2)
        XCTAssertEqual(outbox.all("thread_history").last?["after"] as? String, "m-12")
    }

    func testAListThatNamesNoNewestMessageReadsAsBefore() async throws {
        // A gateway without `last_message_id`: the time alone makes the
        // entry at the turn's end another one, and the page is read at the
        // turn's end, as it was before the list named any message.
        try await open(count: 12, named: false)
        let read = ownTurnPages(.read)
        let skipped = ownTurnPages(.skipped)
        try await turn(1, from: 12, named: false)
        XCTAssertGreaterThanOrEqual(pages, 2)
        XCTAssertEqual(outbox.all("thread_history")[1]["after"] as? String, "m-12")
        XCTAssertEqual(ownTurnPages(.read), read + 1)
        XCTAssertEqual(ownTurnPages(.skipped), skipped)
    }

    // MARK: What is measured on the way

    func testAHistoryPageIsTimedInItsThreeParts() async throws {
        func counts() -> [UInt64] {
            let snapshot = Perf.registry.snapshot()
            return [.historyPage, .historyPageQueue, .historyPageRoundTrip, .historyPageApply].map {
                snapshot.series($0)?.count ?? 0
            }
        }
        let before = counts()
        try await open(count: 12)
        XCTAssertEqual(counts(), before.map { $0 + 1 }, "the newest page: the whole and each part once")
        XCTAssertEqual(Perf.requests.count, 0, "nothing is kept once the page is applied")
    }

    func testAStreamedReplyIsCountedByItsFramesAndItsHitchesAreItsOwn() async throws {
        try await open(count: 12)
        try await turn(1, from: 12, deltas: 40)
        let record = try XCTUnwrap(model.diagnosticTurns.first)
        XCTAssertEqual(record.deltas, 40)
        // A hitch in a pass that began after the turn ended is not its.
        let streaming = Perf.registry.snapshot().series(.mainHitchStreaming)?.count ?? 0
        model.perfHitch(80, passFrom: Perf.registry.now())
        XCTAssertEqual(Perf.registry.snapshot().series(.mainHitchStreaming)?.count, streaming)
        XCTAssertEqual(model.diagnosticTurns.first?.hitches, record.hitches)
        // One in a pass that began before it ended is.
        model.perfHitch(80, passFrom: 0)
        XCTAssertEqual(Perf.registry.snapshot().series(.mainHitchStreaming)?.count, streaming + 1)
        XCTAssertEqual(model.diagnosticTurns.first?.hitches, record.hitches + 1)
    }

    func testAStoppedOrFailedReplyIsNotStreamingForLaterHitches() async throws {
        try await open(count: 12)
        func hitches() -> UInt64 { Perf.registry.snapshot().series(.mainHitchStreaming)?.count ?? 0 }
        func begin(_ request: String) throws {
            XCTAssertTrue(model.sendInMain("question", requestID: request))
            try feed(#"{"type":"stream_start","session_key":"sess-main","request_id":"\#(request)","user_message_id":"m-u"}"#)
            try feed(#"{"type":"stream_delta","session_key":"sess-main","request_id":"\#(request)","delta":"so far"}"#)
        }
        // Stopped: the gateway answers the stop and sends no stream_end.
        try begin("req-s")
        XCTAssertTrue(model.perf.timeline.streaming)
        try feed(#"{"type":"command_response","session_key":"sess-main","command":"/stop","response":"Stopped."}"#)
        XCTAssertFalse(model.perf.timeline.streaming)
        let before = hitches()
        model.perfHitch(80, passFrom: Perf.registry.now())
        XCTAssertEqual(hitches(), before, "a hitch after the stop is not the reply's")

        // Failed mid-stream.
        try begin("req-e")
        XCTAssertTrue(model.perf.timeline.streaming)
        try feed(#"{"type":"error_response","session_key":"sess-main","request_id":"req-e","code":"internal","message":"The model failed."}"#)
        XCTAssertFalse(model.perf.timeline.streaming)
        model.perfHitch(80, passFrom: Perf.registry.now())
        XCTAssertEqual(hitches(), before)
        XCTAssertFalse(model.diagnosticTurns.contains { $0.deltas == 1 }, "neither is among the last turns")
        await settle()
    }

    // MARK: A reply in several rounds

    /// A turn with a tool call streams the text of each round, joined by a
    /// blank line; `stream_end` carries the stored text, which replaces
    /// what streamed.
    func testTextAfterAToolCallJoinsTheReplyAndStreamEndReplacesIt() async throws {
        try await open(count: 12)
        XCTAssertTrue(model.sendInMain("look it up", requestID: "req-t"))
        try busy(true, count: 12, last: "m-12")
        try feed(#"{"type":"stream_start","session_key":"sess-main","request_id":"req-t","user_message_id":"m-13"}"#)
        try feed(#"{"type":"stream_delta","session_key":"sess-main","request_id":"req-t","delta":"A"}"#)
        try feed(#"{"type":"tool_event","session_key":"sess-main","request_id":"req-t","tool_name":"lookup","event_type":"start"}"#)
        // The tool event put the first round's text in its row.
        XCTAssertEqual(reply("req-t").map(\.text), ["A"])
        try feed(#"{"type":"tool_event","session_key":"sess-main","request_id":"req-t","tool_name":"lookup","event_type":"end"}"#)
        try feed(#"{"type":"stream_delta","session_key":"sess-main","request_id":"req-t","delta":"\n\nB"}"#)
        model.flushStreamedText()
        XCTAssertEqual(reply("req-t").map(\.text), ["A\n\nB"], "one row for the reply, both rounds in it")
        XCTAssertEqual(reply("req-t").first?.streaming, true)

        try feed(#"{"type":"stream_end","session_key":"sess-main","request_id":"req-t","content":"A, then B.","message_id":"m-14"}"#)
        XCTAssertEqual(reply("req-t").map(\.text), ["A, then B."], "the stored text takes the place of what streamed")
        XCTAssertEqual(reply("req-t").first?.streaming, false)
        XCTAssertEqual(reply("req-t").first?.messageID, "m-14")
        await settle()
    }

    private func reply(_ requestID: String) -> [ChatItem] {
        (model.threads.first { $0.id == Threads.mainID }?.items ?? []).filter { $0.id == requestID }
    }
}
