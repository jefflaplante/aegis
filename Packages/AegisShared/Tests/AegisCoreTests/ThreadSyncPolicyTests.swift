import XCTest
@testable import AegisCore

/// The decisions the app's thread-sync glue makes, as tables: when to wait
/// for the gateway's list and when to fall back, what happens to each
/// conversation when the list changes, where an adopt refusal lands, what a
/// send takes with it and when it waits, and the notices.
final class ThreadSyncGateTests: XCTestCase {
    func testWhatGatewayInfoDecides() {
        // Addendum A1: the gateway says.
        XCTAssertEqual(ThreadSyncGate.start(supports: ["threads.v1"], mode: .local), .awaitPromised)
        XCTAssertEqual(ThreadSyncGate.start(supports: ["shared.v1", "threads.v1"], mode: .synced), .awaitPromised)
        XCTAssertEqual(ThreadSyncGate.start(supports: [], mode: .synced), .local, "said and not there: no wait")
        XCTAssertEqual(ThreadSyncGate.start(supports: ["shared.v1"], mode: .local), .local)
        // An older gateway says nothing: the 5 s rule for an identity that
        // was synced, the old behaviour at once otherwise.
        XCTAssertEqual(ThreadSyncGate.start(supports: nil, mode: .synced), .awaitThenFallBack)
        XCTAssertEqual(ThreadSyncGate.start(supports: nil, mode: .local), .local)
    }

    func testRetryBackoff() {
        XCTAssertEqual(ThreadSyncGate.retryDelay(attempt: 0, suggestedMs: nil), 1)
        XCTAssertEqual(ThreadSyncGate.retryDelay(attempt: 0, suggestedMs: 2000), 2, "the gateway's wish")
        XCTAssertEqual(ThreadSyncGate.retryDelay(attempt: 3, suggestedMs: 2000), 8, "doubling wins when longer")
        XCTAssertEqual(ThreadSyncGate.retryDelay(attempt: 40, suggestedMs: nil), ThreadSyncGate.maxRetryDelay)
        XCTAssertEqual(ThreadSyncGate.retryDelay(attempt: 0, suggestedMs: 600_000), ThreadSyncGate.maxRetryDelay)
    }

    func testDecodesTheAddendumFields() throws {
        guard case .gatewayInfo(let info) = try WireCodec.decode(Data(
            #"{"type":"gateway_info","assistant_name":"Rex","supports":["threads.v1"]}"#.utf8))
        else { return XCTFail("info") }
        XCTAssertEqual(info.supports, ["threads.v1"])
        guard case .gatewayInfo(let old) = try WireCodec.decode(Data(#"{"type":"gateway_info","assistant_name":"Rex"}"#.utf8))
        else { return XCTFail("old info") }
        XCTAssertNil(old.supports)
        guard case .threadOp(let unavailable) = try WireCodec.decode(Data(
            #"{"type":"thread_op","op":"unavailable","retry_after_ms":2000}"#.utf8))
        else { return XCTFail("unavailable") }
        XCTAssertEqual(unavailable.retryAfterMs, 2000)
        XCTAssertNil(unavailable.rev)
        guard case .threadOp(let put) = try WireCodec.decode(Data(
            #"{"type":"thread_op","op":"thread.put","rev":3,"request_id":"r1","by":"aegis-ios","thread":{"id":"main","main":true,"title":"Main","session_key":"s-t"}}"#.utf8))
        else { return XCTFail("put") }
        XCTAssertEqual(put.requestID, "r1")
        XCTAssertEqual(put.by, "aegis-ios")
        guard case .error(let refused) = try WireCodec.decode(Data(
            #"{"type":"error_response","code":"archived","message":"This thread is archived","request_id":"req_1","thread_id":"t-a","session_key":"s-a"}"#.utf8))
        else { return XCTFail("error") }
        XCTAssertEqual(refused.threadID, "t-a")
        // The contract's shape: each adopted entry carries its thread.
        guard case .threadAck(let ack) = try WireCodec.decode(Data(#"""
        {"type":"thread_ack","request_id":"r","action":"adopt","rev":4,"changed":true,
         "adopted":[{"local_id":"main","id":"main","mapped_to":"main","thread":{"id":"main","main":true,"title":"Main","session_key":"s-t"}},
                    {"local_id":"t-old","id":"t-old","thread":{"id":"t-old","title":"Release draft","session_key":"s-old"}}],
         "refused":[{"local_id":"main","code":"archived","reason":"registered_archived","registered_as":"t-home-0123456789abcdef"}]}
        """#.utf8)) else { return XCTFail("ack") }
        XCTAssertEqual(ack.adopted.first?.mappedTo, "main")
        XCTAssertEqual(ack.adopted.first?.thread?.sessionKey, "s-t")
        XCTAssertNil(ack.adopted.last?.mappedTo, "made by the adopt")
        XCTAssertEqual(ack.refused.first?.registeredAs, "t-home-0123456789abcdef")
        XCTAssertEqual(ack.refused.first?.reason, "registered_archived")
        XCTAssertEqual(ack.threads.map(\.id), ["main", "t-old"])
        // An unarchive carries `thread`; a top-level list is tolerated.
        guard case .threadAck(let unarchived) = try WireCodec.decode(Data(
            #"{"type":"thread_ack","request_id":"u","action":"unarchive","rev":5,"changed":true,"id":"t-a","thread":{"id":"t-a","title":"A","session_key":"s-a"}}"#.utf8))
        else { return XCTFail("unarchive ack") }
        XCTAssertEqual(unarchived.threads.map(\.id), ["t-a"])
        guard case .threadAck(let tolerated) = try WireCodec.decode(Data(
            #"{"type":"thread_ack","request_id":"x","action":"adopt","rev":5,"threads":[{"id":"t-b","title":"B","session_key":"s-b"}]}"#.utf8))
        else { return XCTFail("tolerated ack") }
        XCTAssertEqual(tolerated.threads.map(\.id), ["t-b"])
    }
}

final class ThreadListPlanTests: XCTestCase {
    private func gw(_ id: String, _ key: String) -> GatewayThread {
        GatewayThread(id: id, main: id == Threads.mainID, title: id, sessionKey: key)
    }

    private func plan(
        _ view: [GatewayThread], _ local: [LocalThreadRef], settled: Bool = true, released: Set<String> = [],
        archiving: Set<String> = [], creating: Set<String> = [], attempted: Set<String> = []
    ) -> ThreadListPlan {
        ThreadListPlan.make(
            view: view, local: local, adoptSettled: settled, released: released, archiving: archiving,
            creating: creating, attempted: attempted)
    }

    func testAThreadWithASessionIsNeverDroppedUnlessReleased() {
        let local = [
            LocalThreadRef(id: "main", sessionKey: "s-main"),
            LocalThreadRef(id: "t-a", sessionKey: "s-a"),
            LocalThreadRef(id: "t-gone", sessionKey: "s-gone"),
            LocalThreadRef(id: "t-mine", sessionKey: "s-mine"),
        ]
        let result = plan([gw("main", "s-main"), gw("t-a", "s-a")], local, released: ["s-gone"], archiving: ["t-mine"])
        XCTAssertEqual(result.fates["main"], .synced("main"))
        XCTAssertEqual(result.fates["t-a"], .synced("t-a"))
        XCTAssertEqual(result.fates["t-gone"], .dropped, "the gateway said it left the list")
        XCTAssertEqual(result.fates["t-mine"], .dropped, "the user archived it")
        // The same threads, nothing said about them: kept and offered.
        let kept = plan([gw("main", "s-main")], local)
        XCTAssertEqual(kept.fates["t-gone"], .keptLocal)
        XCTAssertEqual(kept.fates["t-mine"], .keptLocal)
        XCTAssertEqual(Set(kept.offer), ["t-a", "t-gone", "t-mine"])
        // While adopting, they simply wait.
        let adopting = plan([gw("main", "s-main")], local, settled: false)
        XCTAssertEqual(adopting.fates["t-a"], .kept)
        XCTAssertTrue(adopting.offer.isEmpty)
    }

    func testOfferedOncePerConnection() {
        let local = [LocalThreadRef(id: "main", sessionKey: "s-main"), LocalThreadRef(id: "t-a", sessionKey: "s-a")]
        let first = plan([gw("main", "s-main")], local)
        XCTAssertEqual(first.offer, ["t-a"])
        XCTAssertTrue(plan([gw("main", "s-main")], local, attempted: ["t-a"]).offer.isEmpty, "not again on this connection")
    }

    func testLocalThreadsRetryOnlyWhenTheRefusalMayGoAway() {
        let local = [
            LocalThreadRef(id: "main", sessionKey: "s-main"),
            LocalThreadRef(id: "t-cap", sessionKey: "s-cap", localOnly: true, retry: true),
            LocalThreadRef(id: "t-no", sessionKey: "s-no", localOnly: true, retry: false),
            LocalThreadRef(id: "t-new", localOnly: true, retry: true),
        ]
        let result = plan([gw("main", "s-main")], local)
        XCTAssertEqual(result.fates["t-cap"], .kept)
        XCTAssertEqual(result.fates["t-no"], .kept, "never dropped")
        XCTAssertEqual(result.offer, ["t-cap"])
        XCTAssertEqual(result.create, ["t-new"], "a refused create is made again at the next connection")
    }

    func testThreadsWithoutASessionAreMadeOnceAndKept() {
        let local = [LocalThreadRef(id: "main", sessionKey: "s-main"), LocalThreadRef(id: "t-offline")]
        XCTAssertEqual(plan([gw("main", "s-main")], local).create, ["t-offline"])
        XCTAssertEqual(plan([gw("main", "s-main")], local).fates["t-offline"], .kept)
        XCTAssertTrue(plan([gw("main", "s-main")], local, creating: ["t-offline"]).create.isEmpty)
        XCTAssertTrue(plan([gw("main", "s-main")], local, attempted: ["t-offline"]).create.isEmpty)
    }

    func testMainIsKeptWhenTheListLacksIt() {
        let local = [LocalThreadRef(id: "main", sessionKey: "s-main"), LocalThreadRef(id: "t-a", sessionKey: "s-a")]
        let result = plan([gw("t-a", "s-a")], local, released: ["s-main"])
        XCTAssertTrue(result.mainMissing)
        XCTAssertEqual(result.fates["main"], .kept, "even a released session: Main stays")
        XCTAssertFalse(plan([gw("main", "s-main")], local).mainMissing)
    }

    /// H1: synced, the gateway stops sending its list (fall back), a thread
    /// is made on this device the old way, the gateway keeps threads again.
    func testAThreadMadeDuringAFallBackIsOfferedWhenSyncReturns() {
        var flags = ThreadSyncFlags(gatewayThreads: true, adopted: true)
        var round = AdoptionRound()
        round.offered(requestID: "r", entries: [ThreadSpecOut(id: "t-synced", sessionKey: "s-synced")])
        round.answered("r", retryNeeded: false)
        XCTAssertFalse(round.shouldStart(flags), "synced and adopted: nothing to offer")
        // Fall back: the round starts over and the identity adopts again,
        // so the next snapshot offers what was made meanwhile.
        ThreadSyncGate.noSnapshot(&flags)
        XCTAssertFalse(round.shouldStart(flags), "without the reset the round still counts as under way")
        round.reset()
        XCTAssertTrue(round.shouldStart(flags))
        // Made in local mode: a session of its own.
        let local = [
            ThreadSummary(id: "main", title: "Main", sessionKey: "s-main"),
            ThreadSummary(id: "t-synced", title: "Synced", sessionKey: "s-synced"),
            ThreadSummary(id: "t-during", title: "During", sessionKey: "s-during"),
        ]
        let board = [gw("main", "s-main"), gw("t-synced", "s-synced")]
        let adopt = ThreadAdopt.plan(local: local, board: board)
        XCTAssertEqual(adopt.adopt.flatMap { $0 }.map(\.id), ["t-during"])
        // Until it is answered, it stays on screen.
        let refs = local.map { LocalThreadRef(id: $0.id, sessionKey: $0.sessionKey) }
        let settled = flags.adopted || round.done
        XCTAssertEqual(ThreadListPlan.make(
            view: board, local: refs, adoptSettled: settled, released: [], archiving: [], creating: [], attempted: [])
            .fates["t-during"], .kept)
    }

    /// The gateway is rolled back (no list): nothing the user did is lost.
    func testARollBackLosesNothing() {
        var updates = ThreadUpdates()
        updates.enqueue(ThreadEdit(requestID: "c", kind: .create(id: "t-new", title: "Thread 2")))
        updates.enqueue(ThreadEdit(requestID: "r", kind: .rename(id: "t-a", title: "Named", auto: false)))
        updates.enqueue(ThreadEdit(requestID: "a", kind: .archive(id: "t-b")))
        updates.enqueue(ThreadEdit(requestID: "u", kind: .unarchive(gw("t-old", "s-old"))))
        updates.enqueue(ThreadEdit(requestID: "d", kind: .adopt([ThreadSpecOut(id: "t-x", sessionKey: "s-x")])))
        _ = updates.next()
        let paused = updates.pauseForFallback()
        XCTAssertEqual(paused.map(\.requestID), ["c", "u", "d"], "said to the user; the threads stay on the device")
        XCTAssertEqual(updates.queue.map(\.requestID), ["r", "a"], "sent when sync returns")
        XCTAssertNil(updates.inFlight)
        XCTAssertEqual(updates.archiving, ["t-b"])
    }

    func testUnansweredAdoptsAreDroppedForANewRound() {
        var updates = ThreadUpdates()
        updates.enqueue(ThreadEdit(requestID: "d1", kind: .adopt([ThreadSpecOut(id: "t-x", sessionKey: "s-x")])))
        updates.enqueue(ThreadEdit(requestID: "c", kind: .create(id: "t-new", title: "Thread 2")))
        updates.removeAdopts()
        XCTAssertEqual(updates.queue.map(\.requestID), ["c"])
        XCTAssertEqual(updates.creating, ["t-new"])
    }
}

final class AdoptionRoundTests: XCTestCase {
    func testARoundIsDoneWhenEveryRequestIsAnswered() {
        var round = AdoptionRound()
        round.offered(requestID: "r1", entries: [ThreadSpecOut(id: "main", sessionKey: "s-mac")])
        round.offered(requestID: "r2", entries: [ThreadSpecOut(id: "t-a", title: "A", sessionKey: "s-a")])
        XCTAssertTrue(round.owns("r1"))
        XCTAssertFalse(round.done)
        round.answered("r1", retryNeeded: false)
        round.answered("r2", retryNeeded: true)
        XCTAssertTrue(round.done)
        XCTAssertFalse(round.complete, "a refusal that may go away: offered again next time")
        var failed = AdoptionRound()
        failed.offered(requestID: "r", entries: [ThreadSpecOut(id: "t-a", sessionKey: "s-a")])
        failed.requestFailed("r")
        XCTAssertFalse(failed.done, "a failed request keeps everything waiting")
    }

    /// H4: a refusal of this device's Main entry lands on this device's own
    /// copy, never on the gateway's Main.
    func testARefusalForTheLocalMainFindsTheLocalCopy() {
        var round = AdoptionRound()
        round.offered(requestID: "r", entries: [ThreadSpecOut(id: "main", sessionKey: "s-mac-home")])
        // The local Main was shown under another id while the gateway's
        // Main (another session) took the id "main".
        let shown = [
            LocalThreadRef(id: "main", sessionKey: "s-shared"),
            LocalThreadRef(id: ThreadAdopt.localMainID, sessionKey: "s-mac-home", origin: "main"),
        ]
        XCTAssertEqual(round.conversation(for: "main", in: shown), ThreadAdopt.localMainID)
        // Still under its own id, with its own session: that one.
        XCTAssertEqual(round.conversation(for: "main", in: [LocalThreadRef(id: "main", sessionKey: "s-mac-home")]), "main")
        // Its session is gone from every conversation: the gateway's Main
        // is not the answer.
        XCTAssertNil(round.conversation(for: "main", in: [LocalThreadRef(id: "main", sessionKey: "s-shared")]))
        // By origin when the session changed.
        XCTAssertEqual(round.conversation(for: "main", in: [
            LocalThreadRef(id: "main", sessionKey: "s-shared"), LocalThreadRef(id: "t-local-main", origin: "main"),
        ]), "t-local-main")
        // An id never offered in this round: by id, never Main.
        XCTAssertEqual(AdoptionRound().conversation(for: "t-a", in: [LocalThreadRef(id: "t-a", sessionKey: "s-a")]), "t-a")
        XCTAssertNil(AdoptionRound().conversation(for: "main", in: [LocalThreadRef(id: "main", sessionKey: "s")]))
    }

    func testRefusalsOfTheMainEntryAlwaysKeepIt() {
        for code in ["archived", "forbidden", "thread_limit", "unavailable", "invalid_request"] {
            guard case .keepLocal(let note, let retry) = ThreadAdopt.refusal(code: code, message: "why", mainEntry: true)
            else { return XCTFail("\(code): this device's Main is never removed") }
            XCTAssertTrue(note.contains("kept on this device only"), code)
            XCTAssertEqual(retry, code == "thread_limit" || code == "unavailable", code)
        }
        XCTAssertEqual(ThreadAdopt.refusal(code: "archived", message: nil), .archived, "another thread: it is in the archive")
    }

    func testAnEntryMappedIntoAnotherSessionIsTheGateways() {
        let main = GatewayThread(id: "main", main: true, title: "Main", sessionKey: "s-topic")
        XCTAssertTrue(AdoptionRound.releasesOffer(offeredKey: "s-mac-home", mapped: main))
        XCTAssertFalse(AdoptionRound.releasesOffer(offeredKey: "s-topic", mapped: main))
        XCTAssertFalse(AdoptionRound.releasesOffer(offeredKey: "s-a", mapped: nil))
    }
}

final class ThreadSendPolicyTests: XCTestCase {
    /// H3: the watch sends text only and leaves the phone's state alone.
    func testWhatEachSourceTakes() {
        XCTAssertTrue(SendSource.composer.takesAttachments(isCommand: false))
        XCTAssertFalse(SendSource.composer.takesAttachments(isCommand: true))
        XCTAssertFalse(SendSource.voice.takesAttachments(isCommand: false))
        XCTAssertFalse(SendSource.watch.takesAttachments(isCommand: false))
        XCTAssertTrue(SendSource.composer.touchesDeviceUI)
        XCTAssertTrue(SendSource.voice.touchesDeviceUI)
        XCTAssertFalse(SendSource.watch.touchesDeviceUI)
        XCTAssertTrue(SendSource.voice.spoken)
        XCTAssertFalse(SendSource.watch.spoken)
    }

    func testSendsWaitForTheConnectionsList() {
        XCTAssertEqual(SendHold.decide(synced: true, snapshotThisConnection: false, localOnly: false), .hold)
        // Main cannot be archived, and /stop must go at once.
        XCTAssertEqual(SendHold.decide(synced: true, snapshotThisConnection: false, localOnly: false, isMain: true), .send)
        XCTAssertEqual(SendHold.decide(synced: true, snapshotThisConnection: false, localOnly: false, isCommand: true), .send)
        XCTAssertEqual(SendHold.decide(synced: true, snapshotThisConnection: true, localOnly: false), .send)
        XCTAssertEqual(SendHold.decide(synced: true, snapshotThisConnection: false, localOnly: true), .send)
        XCTAssertEqual(SendHold.decide(synced: false, snapshotThisConnection: false, localOnly: false), .send, "older gateways: as before")
    }

    /// H2: a refused message is found by its request id (A2), else by its
    /// session or thread.
    func testRefusedSendsAreFound() {
        var log = SentLog()
        log.record(SentRecord(requestID: "r1", threadID: "t-a", sessionKey: "s-a", text: "one", title: "A"))
        log.record(SentRecord(requestID: "r2", threadID: "t-a", sessionKey: "s-a", text: "two", title: "A"))
        log.record(SentRecord(requestID: "r3", threadID: "t-b", sessionKey: "s-b", text: "three", title: "B"))
        XCTAssertEqual(log.take(refusedBy: ErrorResponse(code: "archived", message: "", requestID: "r1"))?.text, "one")
        XCTAssertEqual(log.take(refusedBy: ErrorResponse(sessionKey: "s-a", code: "archived", message: ""))?.text, "two")
        XCTAssertEqual(log.take(refusedBy: ErrorResponse(code: "archived", message: "", threadID: "t-b"))?.text, "three")
        XCTAssertNil(log.take(refusedBy: ErrorResponse(sessionKey: "s-a", code: "archived", message: "")))
        // An error naming a request matches that request only: a later
        // error for the session does not put back a message the gateway
        // already took (steered, queued).
        log.record(SentRecord(requestID: "r5", threadID: "t-a", sessionKey: "s-a", text: "five", title: "A"))
        XCTAssertNil(log.take(refusedBy: ErrorResponse(sessionKey: "s-a", code: "archived", message: "", requestID: "r-other")))
        // Without a request id, only an archived refusal is matched.
        XCTAssertNil(log.take(refusedBy: ErrorResponse(sessionKey: "s-a", code: "rate_limited", message: "")))
        XCTAssertEqual(log.take(refusedBy: ErrorResponse(sessionKey: "s-a", code: "archived", message: ""))?.text, "five")
        log.record(SentRecord(requestID: "r4", threadID: "t-a", sessionKey: "s-a", text: "four", title: "A"))
        log.accepted("r4")
        XCTAssertNil(log.take(refusedBy: ErrorResponse(code: "archived", message: "", requestID: "r4")), "taken by the gateway")
        for index in 0..<(SentLog.capacity + 5) {
            log.record(SentRecord(requestID: "q\(index)", threadID: "t", sessionKey: "s", text: "", title: ""))
        }
        XCTAssertEqual(log.records.count, SentLog.capacity)
    }

    func testRefusalNotices() {
        let archived = ErrorResponse(code: "archived", message: "This thread is archived")
        XCTAssertEqual(
            SendRefusal.notice(archived, title: "Rollout notes"),
            "Not sent: \u{201C}Rollout notes\u{201D} is archived. Your message is back in the message box.")
        XCTAssertTrue(SendRefusal.notice(ErrorResponse(code: "forbidden", message: "No"), title: nil).hasPrefix("Not sent to the thread: No."))
    }

    func testNoticesQueueUp() {
        var queue = NoticeQueue<String>()
        queue.push("one")
        queue.push("two", actionTitle: "Undo", action: "undo-two")
        queue.push("two", actionTitle: "Undo", action: "undo-two")
        XCTAssertEqual(queue.items.map(\.text), ["one", "two"], "the same notice twice in a row is said once")
        XCTAssertEqual(queue.current?.text, "one")
        let first = queue.current?.id ?? 0
        XCTAssertEqual(queue.pop(first)?.text, "one")
        XCTAssertEqual(queue.current?.action, "undo-two")
        var evicted: [NoticeQueue<String>.Notice] = []
        queue.push("undo", actionTitle: "Undo", action: "undo-a")
        for index in 0..<10 { evicted += queue.push("n\(index)") }
        XCTAssertEqual(queue.items.count, NoticeQueue<String>.capacity)
        XCTAssertTrue(evicted.contains { $0.action == "undo-a" }, "an evicted action is handed back to be settled")
        XCTAssertEqual(queue.current?.text, "two", "the notice on screen stays")
        XCTAssertNil(queue.pop(9999))
    }

    func testMemoStatesInTheArchive() {
        var thread = GatewayThread(id: "t", title: "T", sessionKey: "s")
        thread.retentionState = "waiting_for_summary"
        thread.memo = ThreadMemoStatus(memoState: "waiting", memoReason: "budget")
        XCTAssertEqual(ArchivedThreadText.retention(thread), .waitingForSummary("today's budget for summaries is used up"))
        XCTAssertEqual(ArchivedThreadText.retentionLine(thread), "Waiting for summary: today's budget for summaries is used up")
        thread.retentionState = "scheduled"
        thread.memo = ThreadMemoStatus(memoID: "memo-1", memoState: "ready", memoCoverage: "full")
        XCTAssertEqual(ArchivedThreadText.retentionLine(thread), "Memo ready")
        thread.memo = ThreadMemoStatus(deleteAfter: "2026-05-01T10:00:00Z", deletion: "on")
        XCTAssertTrue(ArchivedThreadText.retentionLine(thread).hasPrefix("May be deleted after "))
        // Deletion off: one statement, no date that contradicts it.
        thread.memo = ThreadMemoStatus(deleteAfter: "2026-05-01T10:00:00Z", deletion: "off")
        XCTAssertEqual(ArchivedThreadText.retentionLine(thread), "Not deleted (deletion is off)")
        XCTAssertEqual(MemoText.archivedLine(thread.memo), "", "nothing more to say on the memo line")
        thread.retentionState = "archived_automatically"
        XCTAssertEqual(ArchivedThreadText.retentionLine(thread), "Kept (archived automatically)")
        let memoFirst = ThreadSettingsIn(retentionDays: 90, pruning: "memo_first")
        XCTAssertTrue(ThreadRetention.summary(memoFirst).contains("summarised first"))
    }
}

final class ThreadSyncRoundTwoTests: XCTestCase {
    func testWatchdogForAPromisedList() {
        XCTAssertEqual(ThreadSyncGate.watchdogDelay(attempt: 0), 10)
        XCTAssertEqual(ThreadSyncGate.watchdogDelay(attempt: 1), 2)
        XCTAssertEqual(ThreadSyncGate.watchdogDelay(attempt: 20), ThreadSyncGate.maxRetryDelay, "keeps trying at the cap")
        XCTAssertEqual(ThreadSyncGate.watchdogWarnAfter, 3)
    }

    func testASecondGatewayInfoIsRechecked() {
        XCTAssertEqual(ThreadSyncGate.recheck(supports: [], mode: .synced, snapshotThisConnection: true), .fallBack)
        XCTAssertEqual(ThreadSyncGate.recheck(supports: ["threads.v1"], mode: .local, snapshotThisConnection: false), .reconnect)
        XCTAssertEqual(ThreadSyncGate.recheck(supports: ["threads.v1"], mode: .synced, snapshotThisConnection: true), .nothing)
        XCTAssertEqual(ThreadSyncGate.recheck(supports: nil, mode: .synced, snapshotThisConnection: true), .nothing)
        XCTAssertEqual(ThreadSyncGate.recheck(supports: [], mode: .local, snapshotThisConnection: false), .nothing)
    }

    func testMainMoveNotices() {
        XCTAssertFalse(ThreadSyncGate.saysMainMove(by: "aegis-ios", ownClient: "aegis-ios", ownMoveRecent: false))
        XCTAssertTrue(ThreadSyncGate.saysMainMove(by: "aegis-macos", ownClient: "aegis-ios", ownMoveRecent: true))
        XCTAssertFalse(ThreadSyncGate.saysMainMove(by: nil, ownClient: "aegis-ios", ownMoveRecent: true), "this device's /topic")
        XCTAssertTrue(ThreadSyncGate.saysMainMove(by: nil, ownClient: "aegis-ios", ownMoveRecent: false))
    }

    /// N1: archiving keeps what was waiting to be sent, images too.
    func testArchivingKeepsHeldMessages() {
        var salvage = ArchiveSalvage<String>()
        XCTAssertFalse(salvage.archived("t-empty", draft: "  ", held: []))
        XCTAssertTrue(salvage.archived("t-a", draft: "still typing", held: [
            (text: "held one", attachments: ["img-1"]), (text: "", attachments: ["img-2"]),
        ]))
        let undone = salvage.take("t-a")
        XCTAssertEqual(undone?.text, "held one\n\nstill typing")
        XCTAssertEqual(undone?.attachments, ["img-1", "img-2"])
        XCTAssertNil(salvage.take("t-a"), "given back once")
        salvage.archived("t-b", draft: "", held: [(text: "only held", attachments: [])])
        salvage.removeAll()
        XCTAssertNil(salvage.take("t-b"))
    }

    func testImagesFitTheMessageBox() {
        XCTAssertEqual(AttachmentRoom.fit(existing: 0, adding: 3, max: 6).taken, 3)
        let full = AttachmentRoom.fit(existing: 5, adding: 3, max: 6)
        XCTAssertEqual(full.taken, 1)
        XCTAssertEqual(full.overflow, 2)
        XCTAssertEqual(AttachmentRoom.fit(existing: 8, adding: 1, max: 6).overflow, 1)
    }

    /// N8: a change to a thread still waiting for its adopt answer.
    func testChangesWaitForAdoption() {
        XCTAssertEqual(ThreadEditTarget.decide(synced: true, inList: true, localOnly: false), .gateway)
        XCTAssertEqual(ThreadEditTarget.decide(synced: true, inList: false, localOnly: false), .deferred)
        XCTAssertEqual(ThreadEditTarget.decide(synced: true, inList: false, localOnly: true), .local)
        XCTAssertEqual(ThreadEditTarget.decide(synced: false, inList: false, localOnly: false), .local)
        var edits = DeferredThreadEdits()
        edits.add(.rename("First"), to: "t-local")
        edits.add(.rename("Second"), to: "t-local")
        edits.add(.archive, to: "t-local")
        XCTAssertEqual(
            edits.resolve("t-local", as: "t-gw"),
            [.rename(id: "t-gw", title: "Second", auto: false), .archive(id: "t-gw")],
            "applied to the id the gateway gave it; the last rename wins")
        XCTAssertTrue(edits.isEmpty)
        edits.add(.keep(true), to: "t-x")
        XCTAssertEqual(edits.refused("t-x"), [.keep(true)])
        XCTAssertTrue(edits.resolve("t-x", as: "t-y").isEmpty)
    }
}
