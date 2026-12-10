import XCTest
@testable import AegisCore

/// Bringing the device's own threads into the gateway's list on upgrade,
/// the per-identity cache, and the fallback for a gateway without
/// `threads.v1`.
final class ThreadAdoptTests: XCTestCase {
    private func gw(_ id: String, _ key: String, title: String? = nil) -> GatewayThread {
        GatewayThread(id: id, main: id == Threads.mainID, title: title ?? id, sessionKey: key)
    }

    func testPlanOffersEveryThreadWithASessionTheListLacks() {
        let local = [
            ThreadSummary(id: Threads.mainID, title: "Main", sessionKey: "s-mac-home"),
            ThreadSummary(id: "t-A1B2", title: "Release draft", sessionKey: "s-release"),
            ThreadSummary(id: "t-C3D4", title: "Thread 3", sessionKey: "s-three"),
            ThreadSummary(id: "t-E5F6", title: "Already synced", sessionKey: "s-known"),
            ThreadSummary(id: "t-G7H8", title: "Thread 4"),
            ThreadSummary(id: "t-local", title: "Refused before", localOnly: true),
        ]
        let board = [gw("main", "s-phone-home"), gw("t-known", "s-known")]
        let plan = ThreadAdopt.plan(local: local, board: board)
        XCTAssertEqual(plan.adopt.count, 1)
        let entries = plan.adopt[0]
        XCTAssertEqual(entries.map(\.id), [Threads.mainID, "t-A1B2", "t-C3D4"], "a session the list has needs nothing")
        // The local Main is offered under "main" without a title: the
        // gateway maps it to its Main or to "Main (<client name>)".
        XCTAssertNil(entries[0].title)
        XCTAssertEqual(entries[0].sessionKey, "s-mac-home")
        XCTAssertEqual(entries[1].title, "Release draft")
        XCTAssertNil(entries[1].titleAuto, "a real title is manual")
        XCTAssertEqual(entries[2].titleAuto, true, "a placeholder stays automatic")
        XCTAssertEqual(plan.create.map(\.id), ["t-G7H8"], "a thread that never got a session is made with its id")
    }

    func testPlanBatchesAdoptAndSkipsAMainWithoutSession() {
        var local = [ThreadSummary(id: Threads.mainID, title: "Main")]
        for index in 0..<30 { local.append(ThreadSummary(id: "t-\(index)", title: "T\(index)", sessionKey: "s-\(index)")) }
        let plan = ThreadAdopt.plan(local: local, board: [gw("main", "s-main")])
        XCTAssertEqual(plan.adopt.map(\.count), [24, 6])
        XCTAssertFalse(plan.adopt.flatMap { $0 }.contains { $0.id == Threads.mainID })
        XCTAssertTrue(ThreadAdopt.plan(local: [ThreadSummary(id: "main", title: "Main")], board: []).isEmpty)
    }

    func testClientIDs() {
        XCTAssertTrue(ThreadAdopt.validID("t-0A1B2C3D-4E5F-6789-ABCD-EF0123456789"))
        XCTAssertTrue(ThreadAdopt.validID("t-a_b-c"))
        XCTAssertFalse(ThreadAdopt.validID("t-"))
        XCTAssertFalse(ThreadAdopt.validID("main"))
        XCTAssertFalse(ThreadAdopt.validID("t-has space"))
        XCTAssertFalse(ThreadAdopt.validID("t-" + String(repeating: "a", count: 65)))
    }

    func testClaimsMatchBySessionFirstThenById() {
        // The gateway registered this device's old Main as a thread of its
        // own, and chose another device's home as Main.
        let gateway = [gw("main", "s-phone-home"), gw("t-home-1", "s-mac-home", title: "Main (aegis-macos)"), gw("t-a", "s-a")]
        let local = [
            ThreadSummary(id: Threads.mainID, title: "Main", sessionKey: "s-mac-home"),
            ThreadSummary(id: "t-a", title: "A", sessionKey: "s-a"),
            ThreadSummary(id: "t-b", title: "B", sessionKey: "s-b"),
        ]
        let claims = ThreadAdopt.claims(gateway: gateway, local: local, adoptSettled: false)
        XCTAssertEqual(claims.byGateway["t-home-1"], Threads.mainID, "the old Main's conversation follows its session")
        XCTAssertNil(claims.byGateway["main"], "the shared Main is another conversation")
        XCTAssertEqual(claims.byGateway["t-a"], "t-a")
        XCTAssertEqual(claims.unclaimed, ["t-b"])
    }

    func testWhileAdoptingAThreadWithItsOwnSessionIsNotTakenOverById() {
        let gateway = [gw("main", "s-phone-home")]
        let local = [ThreadSummary(id: Threads.mainID, title: "Main", sessionKey: "s-mac-home")]
        XCTAssertEqual(ThreadAdopt.claims(gateway: gateway, local: local, adoptSettled: false).unclaimed, ["main"])
        // Once adoption is over, Main follows the gateway's Main (a topic
        // switch on another device).
        XCTAssertEqual(ThreadAdopt.claims(gateway: gateway, local: local, adoptSettled: true).byGateway["main"], "main")
        // A Main with no session yet is the gateway's Main at once.
        let fresh = [ThreadSummary(id: Threads.mainID, title: "Main")]
        XCTAssertEqual(ThreadAdopt.claims(gateway: gateway, local: fresh, adoptSettled: false).byGateway["main"], "main")
    }

    func testANewThreadIsClaimedByItsIdBeforeItHasASession() {
        let gateway = [gw("main", "s-main"), GatewayThread(id: "t-new", title: "Thread 2", titleAuto: true)]
        let local = [ThreadSummary(id: "main", title: "Main", sessionKey: "s-main"), ThreadSummary(id: "t-new", title: "Thread 2")]
        XCTAssertEqual(ThreadAdopt.claims(gateway: gateway, local: local, adoptSettled: true).byGateway["t-new"], "t-new")
    }

    func testWhatStaysWhenTheGatewayDoesNotListIt() {
        let keyed = ThreadSummary(id: "t-a", title: "A", sessionKey: "s-a")
        XCTAssertTrue(ThreadAdopt.keepsUnclaimed(keyed, adoptSettled: false), "may still be adopted")
        XCTAssertFalse(ThreadAdopt.keepsUnclaimed(keyed, adoptSettled: true), "archived or deleted on another device")
        let refused = ThreadSummary(id: "t-b", title: "B", sessionKey: "s-b", localOnly: true, note: "why")
        XCTAssertTrue(ThreadAdopt.keepsUnclaimed(refused, adoptSettled: true), "never dropped silently")
        XCTAssertFalse(ThreadAdopt.keepsUnclaimed(ThreadSummary(id: "t-c", title: "C"), adoptSettled: false))
    }

    func testAKeptLocalThreadGetsAnIdOfItsOwn() {
        XCTAssertEqual(ThreadAdopt.localID(for: "main", taken: ["main"]), ThreadAdopt.localMainID)
        XCTAssertEqual(ThreadAdopt.localID(for: "main", taken: ["main", ThreadAdopt.localMainID]), "t-local-main-2")
        XCTAssertEqual(ThreadAdopt.localID(for: "t-a", taken: ["t-a"]), "t-local-a")
        XCTAssertTrue(ThreadAdopt.validID(ThreadAdopt.localID(for: "main", taken: [])), "it can be offered again")
    }

    func testRefusals() {
        XCTAssertEqual(ThreadAdopt.refusal(code: "archived", message: nil), .archived)
        guard case .keepLocal(let note, let retry) = ThreadAdopt.refusal(code: "forbidden", message: "This connection cannot use that session")
        else { return XCTFail("kept") }
        XCTAssertFalse(retry)
        XCTAssertTrue(note.contains("This connection cannot use that session"))
        XCTAssertTrue(note.hasPrefix("Kept on this device only"))
        guard case .keepLocal(_, let again) = ThreadAdopt.refusal(code: "thread_limit", message: nil) else { return XCTFail("cap") }
        XCTAssertTrue(again, "the cap may go away: offered again next time")
    }

    // MARK: The fallback for a gateway without threads.v1

    func testModeAndFallback() {
        var flags = ThreadSyncFlags()
        XCTAssertEqual(ThreadSyncGate.launchMode(flags), .local, "a gateway never seen to keep threads: as before")
        XCTAssertTrue(ThreadSyncGate.reconnectsLocally(.local))
        ThreadSyncGate.snapshotArrived(&flags)
        flags.adopted = true
        XCTAssertEqual(ThreadSyncGate.launchMode(flags), .synced, "the saved list is shown until the snapshot")
        XCTAssertFalse(ThreadSyncGate.reconnectsLocally(.synced), "waits for the snapshot first")
        // The gateway was rolled back: no snapshot.
        ThreadSyncGate.noSnapshot(&flags)
        XCTAssertEqual(flags, ThreadSyncFlags(), "next time does not wait, and offers its threads again")
        XCTAssertEqual(ThreadSyncGate.snapshotWait, 5)
    }

    // MARK: The per-identity cache

    func testASavedListFromBeforeThreadSyncStillReads() throws {
        let old = Data(#"[{"id":"main","title":"Main","sessionKey":"s-main"},{"id":"t-a","title":"A","stopOnDisconnect":true}]"#.utf8)
        let threads = try JSONDecoder().decode([ThreadSummary].self, from: old)
        XCTAssertEqual(threads.map(\.id), ["main", "t-a"])
        XCTAssertNil(threads[1].localOnly)
        let kept = ThreadSummary(id: "t-b", title: "B", sessionKey: "s-b", localOnly: true, note: "why")
        let again = try JSONDecoder().decode(ThreadSummary.self, from: JSONEncoder().encode(kept))
        XCTAssertEqual(again, kept)
    }

    func testTheCacheAndTheSnapshotLineUp() {
        // Launch: the cache is shown as the gateway's list.
        let cache = [
            ThreadSummary(id: "main", title: "Main", sessionKey: "s-main"),
            ThreadSummary(id: "t-a", title: "A", sessionKey: "s-a"),
            ThreadSummary(id: "t-gone", title: "Archived elsewhere", sessionKey: "s-gone"),
            ThreadSummary(id: "t-mine", title: "Refused", sessionKey: "s-mine", localOnly: true),
        ]
        var board = ThreadBoard()
        board.seed(cache)
        XCTAssertEqual(ThreadAdopt.claims(gateway: board.threads, local: cache, adoptSettled: true).unclaimed, ["t-mine"])
        // The snapshot: one thread was archived on another device meanwhile.
        board.apply(ThreadOpIn(op: "snapshot", rev: 5, threads: [gw("main", "s-main"), gw("t-a", "s-a")]))
        let claims = ThreadAdopt.claims(gateway: board.threads, local: cache, adoptSettled: true)
        XCTAssertEqual(claims.unclaimed, ["t-gone", "t-mine"])
        let kept = cache.filter { claims.unclaimed.contains($0.id) && ThreadAdopt.keepsUnclaimed($0, adoptSettled: true) }
        XCTAssertEqual(kept.map(\.id), ["t-mine"], "the archived one goes; the device-only one stays")
    }
}

final class ArchivedThreadListTests: XCTestCase {
    private func entry(_ id: String) -> GatewayThread {
        GatewayThread(id: id, title: id, sessionKey: "s-\(id)", archivedAt: "2026-01-01T10:00:00Z")
    }

    func testPagesAppendAndTheLastHasNoCursor() {
        var list = ArchivedThreadList()
        let first = list.start(query: "", requestID: "a1")
        XCTAssertNil(first.query)
        XCTAssertNil(first.cursor)
        XCTAssertEqual(first.limit, ArchivedThreadList.pageSize)
        XCTAssertTrue(list.owns("a1"))
        XCTAssertTrue(list.receive(ThreadArchivedIn(requestID: "a1", threads: [entry("t-1"), entry("t-2")], next: "c1")))
        XCTAssertTrue(list.canLoadMore)
        let more = list.more(requestID: "a2")
        XCTAssertEqual(more?.cursor, "c1")
        XCTAssertNil(list.more(requestID: "a3"), "one page at a time")
        list.receive(ThreadArchivedIn(requestID: "a2", threads: [entry("t-2"), entry("t-3")]))
        XCTAssertEqual(list.entries.map(\.id), ["t-1", "t-2", "t-3"], "pages append without repeating a thread")
        XCTAssertFalse(list.canLoadMore)
    }

    func testOnlyTheLastRequestsAnswerIsTaken() {
        var list = ArchivedThreadList()
        _ = list.start(query: "job", requestID: "s1")
        _ = list.start(query: "job a", requestID: "s2")
        XCTAssertFalse(list.receive(ThreadArchivedIn(requestID: "s1", query: "job", threads: [entry("t-old")])))
        XCTAssertTrue(list.entries.isEmpty)
        XCTAssertTrue(list.receive(ThreadArchivedIn(requestID: "s2", query: "job a", threads: [entry("t-hit")], next: "ignored")))
        XCTAssertEqual(list.entries.map(\.id), ["t-hit"])
        XCTAssertTrue(list.isSearch)
        XCTAssertNil(list.next, "a search is not paged")
    }

    func testSearchIsTrimmedAndBounded() {
        var list = ArchivedThreadList()
        let request = list.start(query: "  " + String(repeating: "x", count: 300) + " ", requestID: "s")
        XCTAssertEqual(request.query?.count, ArchivedThreadList.maxQuery)
        XCTAssertEqual(request.limit, ArchivedThreadList.pageSize)
    }

    func testFailuresAndConnectionLoss() {
        var list = ArchivedThreadList()
        _ = list.start(query: "", requestID: "a1")
        XCTAssertFalse(list.failed(requestID: "other", message: "x"))
        XCTAssertTrue(list.failed(requestID: "a1", message: "The thread list is unavailable"))
        XCTAssertEqual(list.error, "The thread list is unavailable")
        XCTAssertNil(list.loading)
        _ = list.start(query: "", requestID: "a2")
        XCTAssertNil(list.error, "a new request clears the error")
        list.connectionLost()
        XCTAssertNil(list.loading)
        XCTAssertFalse(list.receive(ThreadArchivedIn(requestID: "a2", threads: [])), "never answered now")
    }

    func testLocalChangesUntilTheListIsReadAgain() {
        var list = ArchivedThreadList()
        _ = list.start(query: "", requestID: "a1")
        var expiring = entry("t-1")
        expiring.expiresAt = "2026-04-01T10:00:00Z"
        expiring.retentionState = "scheduled"
        list.receive(ThreadArchivedIn(requestID: "a1", threads: [expiring, entry("t-2")]))
        list.setKeep("t-1", true)
        XCTAssertEqual(ArchivedThreadText.retention(list.entries[0]), .kept)
        XCTAssertNil(list.entries[0].expiresAt)
        list.remove("t-2")
        XCTAssertEqual(list.entries.map(\.id), ["t-1"])
    }

    func testRetentionStates() throws {
        var thread = entry("t")
        thread.retentionState = "scheduled"
        thread.expiresAt = "2026-04-01T10:00:00Z"
        let expires = try XCTUnwrap(ThreadDates.parse("2026-04-01T10:00:00Z"))
        XCTAssertEqual(ArchivedThreadText.retention(thread), .expires(expires))
        XCTAssertTrue(ArchivedThreadText.retentionLine(thread).hasPrefix("Expires "))
        thread.retentionState = "waiting_for_summary"
        XCTAssertEqual(ArchivedThreadText.retention(thread), .waitingForSummary)
        XCTAssertEqual(ArchivedThreadText.retentionLine(thread), "Waiting for summary")
        thread.retentionState = "forever"
        XCTAssertEqual(ArchivedThreadText.retention(thread), .forever)
        thread.keep = true
        XCTAssertEqual(ArchivedThreadText.retention(thread), .kept)
        XCTAssertNotNil(ThreadDates.parse("2026-01-01T10:00:00.123Z"))
        XCTAssertNil(ThreadDates.parse("yesterday"))
        thread.messageCount = 1
        XCTAssertTrue(ArchivedThreadText.detail(thread).hasSuffix("1 message"))
    }
}

final class ThreadRetentionTests: XCTestCase {
    func testLabelsAndBounds() {
        XCTAssertEqual(ThreadRetention.choices, [7, 30, 90, 180, 365, 0])
        XCTAssertEqual(ThreadRetention.label(0), "Forever")
        XCTAssertEqual(ThreadRetention.label(30), "30 days")
        XCTAssertTrue(ThreadRetention.allowed(0, maxDays: nil))
        XCTAssertFalse(ThreadRetention.allowed(0, maxDays: 90), "forever is above every bound")
        XCTAssertFalse(ThreadRetention.allowed(180, maxDays: 90))
        XCTAssertTrue(ThreadRetention.allowed(90, maxDays: 90))
    }

    func testOfferedAndSummary() {
        let member = ThreadSettingsIn(retentionDays: 30, chosen: true, defaultDays: 90, maxDays: 90, pruning: "waiting_for_summary")
        XCTAssertEqual(ThreadRetention.offered(member), [7, 30, 90])
        let summary = ThreadRetention.summary(member)
        XCTAssertTrue(summary.contains("30 days"))
        XCTAssertTrue(summary.contains("at most 90 days"))
        XCTAssertTrue(summary.contains("Nothing is deleted yet"))
        let owner = ThreadSettingsIn(retentionDays: 90, chosen: false, pruning: "")
        XCTAssertEqual(ThreadRetention.offered(owner), ThreadRetention.choices)
        XCTAssertTrue(ThreadRetention.summary(owner).contains("default"))
        XCTAssertTrue(ThreadRetention.summary(ThreadSettingsIn(retentionDays: 0, chosen: true)).contains("forever"))
    }
}
