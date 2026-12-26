import XCTest
@testable import AegisCore

/// Thread sync wire frames and the list reducer (`threads.v1`). Frames are
/// the ones in Conduit's docs/rich-client.md, "Threads", with synthetic ids.
final class ThreadSyncWireTests: XCTestCase {
    private func decode(_ json: String) throws -> Inbound {
        try WireCodec.decode(Data(json.utf8))
    }

    private func object(_ value: some Encodable) throws -> [String: Any] {
        let data = try JSONEncoder().encode(value)
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testDeclaresThreadsV1ForOwnerAndMember() {
        XCTAssertTrue(Capability.declared.contains("threads.v1"))
        let member = MemberAccess(principal: PrincipalInfo(id: "m_rex", kind: "member"), features: GatewayFeatures())
        XCTAssertTrue(member.capabilities().contains(Capability.threadsV1), "members sync threads the same way")
    }

    func testDecodesTheSnapshot() throws {
        guard case .threadOp(let op) = try decode(#"""
        {"type":"thread_op","id":"th_1","timestamp":"2026-01-01T10:00:00Z","op":"snapshot","rev":42,"max_open":24,"threads":[
          {"id":"main","main":true,"title":"Main","title_auto":false,"session_key":"tui_aegis-ios_aegis-ios_1a2b3c4d",
           "position":0,"busy":false,"keep":false,"stop_on_disconnect":false,"epoch":3,"message_count":40,
           "created_at":"2026-01-01T09:00:00Z","updated_at":"2026-01-01T10:00:00Z","last_activity_at":"2026-01-01T09:58:00Z"},
          {"id":"t-alpha","title":"Thread alpha","title_auto":true,"session_key":"tui_aegis-ios_1767261600000000000_aegis-ios_9f8e7d6c",
           "position":1,"busy":true,"keep":false,"stop_on_disconnect":true,"grace_seconds":60,"epoch":0,"message_count":4,
           "created_at":"2026-01-01T10:00:00Z","updated_at":"2026-01-01T10:01:00Z","some_new_field":{"x":1}}]}
        """#) else { return XCTFail("not a thread op") }
        XCTAssertEqual(op.op, "snapshot")
        XCTAssertEqual(op.rev, 42)
        XCTAssertEqual(op.maxOpen, 24)
        let threads = try XCTUnwrap(op.threads)
        XCTAssertEqual(threads.map(\.id), ["main", "t-alpha"])
        XCTAssertTrue(threads[0].main)
        XCTAssertEqual(threads[0].epoch, 3)
        XCTAssertEqual(threads[0].lastActivityAt, "2026-01-01T09:58:00Z")
        XCTAssertTrue(threads[1].titleAuto)
        XCTAssertTrue(threads[1].busy)
        XCTAssertEqual(threads[1].graceSeconds, 60)
        XCTAssertNil(threads[1].lastActivityAt)
        XCTAssertNil(Inbound.threadOp(op).sessionKey, "a thread frame belongs to no transcript")
    }

    func testDecodesTheNewestMessageOfAnEntryAndOfTheBusyOp() throws {
        guard case .threadOp(let op) = try decode(#"""
        {"type":"thread_op","op":"snapshot","rev":42,"max_open":24,"threads":[
          {"id":"main","main":true,"title":"Main","session_key":"s-main","epoch":3,"message_count":40,
           "last_message_id":"m-40"},
          {"id":"t-old","title":"From a gateway that names none","session_key":"s-old","message_count":4},
          {"id":"t-empty","title":"No message yet","session_key":"s-empty","message_count":0,"last_message_id":""},
          {"id":"t-odd","title":"Not a string","session_key":"s-odd","message_count":2,"last_message_id":7}]}
        """#) else { return XCTFail("not a thread op") }
        let threads = try XCTUnwrap(op.threads)
        XCTAssertEqual(threads.map(\.id), ["main", "t-old", "t-empty", "t-odd"], "no entry is lost to the field")
        XCTAssertEqual(threads.map(\.lastMessageID), ["m-40", nil, nil, nil])
        XCTAssertEqual(HistoryMark(threads[0]).lastMessageID, "m-40")
        XCTAssertNil(threads[0].messageID, "the search hit of an archived thread is another field")

        guard case .threadOp(let put) = try decode(#"""
        {"type":"thread_op","op":"thread.put","rev":43,"thread":{"id":"t-a","title":"A","session_key":"s-a",
         "message_count":2,"last_message_id":"m-2"}}
        """#) else { return XCTFail("put") }
        XCTAssertEqual(put.thread?.lastMessageID, "m-2")

        guard case .threadOp(let busy) = try decode(#"""
        {"type":"thread_op","op":"thread.busy","id":"t-a","busy":false,"message_count":4,
         "last_activity_at":"2026-01-01T10:02:00Z","last_message_id":"m-4"}
        """#) else { return XCTFail("busy") }
        XCTAssertEqual(busy.messageCount, 4)
        XCTAssertEqual(busy.lastMessageID, "m-4")
        XCTAssertNil(busy.thread)

        guard case .threadOp(let silent) = try decode(#"""
        {"type":"thread_op","op":"thread.busy","id":"t-a","busy":true,"message_count":4,"last_message_id":""}
        """#) else { return XCTFail("busy without one") }
        XCTAssertNil(silent.lastMessageID)
        guard case .threadOp(let older) = try decode(#"{"type":"thread_op","op":"thread.busy","id":"t-a","busy":true,"message_count":4}"#)
        else { return XCTFail("busy from a gateway that names none") }
        XCTAssertNil(older.lastMessageID)
    }

    func testAnUnreadableThreadIsLeftOutNotTheFrame() throws {
        guard case .threadOp(let op) = try decode(#"""
        {"type":"thread_op","op":"snapshot","rev":1,"max_open":24,"threads":[{"title":"no id"},{"id":"main","main":true,"title":"Main","session_key":"s"}]}
        """#) else { return XCTFail("not a thread op") }
        XCTAssertEqual(op.threads?.map(\.id), ["main"])
    }

    func testDecodesOpsAckArchivedAndSettings() throws {
        guard case .threadOp(let busy) = try decode(#"""
        {"type":"thread_op","op":"thread.busy","id":"t-alpha","busy":true,"message_count":5,"last_activity_at":"2026-01-01T10:02:00Z"}
        """#) else { return XCTFail("busy") }
        XCTAssertNil(busy.rev)
        XCTAssertEqual(busy.busy, true)
        XCTAssertEqual(busy.messageCount, 5)

        guard case .threadOp(let remove) = try decode(#"{"type":"thread_op","op":"thread.remove","rev":45,"id":"t-alpha","reason":"archived"}"#)
        else { return XCTFail("remove") }
        XCTAssertEqual(remove.reason, "archived")

        guard case .threadAck(let ack) = try decode(#"""
        {"type":"thread_ack","request_id":"r10","action":"adopt","rev":47,"changed":true,
         "adopted":[{"local_id":"main","id":"main"},{"local_id":"t-old","id":"t-old"}],
         "refused":[{"local_id":"t-gone","code":"forbidden","message":"This connection cannot use that session"}]}
        """#) else { return XCTFail("ack") }
        XCTAssertEqual(ack.requestID, "r10")
        XCTAssertEqual(ack.rev, 47)
        XCTAssertEqual(ack.adopted, [
            ThreadAckIn.Adopted(localID: "main", id: "main"), ThreadAckIn.Adopted(localID: "t-old", id: "t-old"),
        ])
        XCTAssertEqual(ack.refused.first?.code, "forbidden")

        guard case .threadArchived(let page) = try decode(#"""
        {"type":"thread_archived","request_id":"a1","next":"2026-01-01 10:00:00.000000000|t-alpha","threads":[
          {"id":"t-alpha","title":"Thread alpha","title_auto":false,"session_key":"s-a","position":0,"busy":false,"keep":false,
           "stop_on_disconnect":false,"epoch":0,"message_count":4,"archived_at":"2026-01-01T10:00:00Z",
           "expires_at":"2026-04-01T10:00:00Z","retention_state":"scheduled"}]}
        """#) else { return XCTFail("archived") }
        XCTAssertEqual(page.next, "2026-01-01 10:00:00.000000000|t-alpha")
        XCTAssertEqual(page.threads.first?.retentionState, "scheduled")

        guard case .threadArchived(let search) = try decode(#"""
        {"type":"thread_archived","request_id":"a3","query":"job a","threads":[
          {"id":"t-alpha","title":"Thread alpha","session_key":"s-a","snippet":"Job A ran twice","message_id":"m-1",
           "archived_at":"2026-01-01T10:00:00Z","retention_state":"waiting_for_summary"}],"next":""}
        """#) else { return XCTFail("search") }
        XCTAssertEqual(search.query, "job a")
        XCTAssertNil(search.next, "an empty cursor is no cursor")
        XCTAssertEqual(search.threads.first?.snippet, "Job A ran twice")

        guard case .threadSettings(let settings) = try decode(#"""
        {"type":"thread_settings","request_id":"s2","retention_days":30,"chosen":true,"default_days":90,
         "retention_choices":[7,30,90,180,365,0],"pruning":"waiting_for_summary","max_open":24,"max_kept":200}
        """#) else { return XCTFail("settings") }
        XCTAssertEqual(settings.requestID, "s2")
        XCTAssertEqual(settings.retentionDays, 30)
        XCTAssertTrue(settings.chosen)
        XCTAssertNil(settings.maxDays)
        guard case .threadSettings(let pushed) = try decode(#"{"type":"thread_settings","retention_days":0,"max_days":90}"#)
        else { return XCTFail("push") }
        XCTAssertNil(pushed.requestID, "a change made on another device carries no request id")
        XCTAssertEqual(pushed.retentionChoices, ThreadRetention.choices)
        XCTAssertEqual(pushed.maxDays, 90)
    }

    func testEncodesRequests() throws {
        let create = try object(ThreadEdit(requestID: "r1", kind: .create(id: "t-beta", title: "Thread 3")).frame)
        XCTAssertEqual(create["type"] as? String, "thread_update")
        XCTAssertEqual(create["request_id"] as? String, "r1")
        XCTAssertEqual(create["action"] as? String, "create")
        let thread = try XCTUnwrap(create["thread"] as? [String: Any])
        XCTAssertEqual(thread["id"] as? String, "t-beta")
        XCTAssertEqual(thread["title_auto"] as? Bool, true)

        let manual = try object(ThreadEdit(requestID: "r2", kind: .rename(id: "t-beta", title: "Rollout notes", auto: false)).frame)
        XCTAssertNil((manual["thread"] as? [String: Any])?["title_auto"], "a manual rename sends no title_auto")
        let auto = try object(ThreadEdit(requestID: "r3", kind: .rename(id: "t-beta", title: "Named", auto: true)).frame)
        XCTAssertEqual((auto["thread"] as? [String: Any])?["title_auto"] as? Bool, true)

        let unkeep = try object(ThreadEdit(requestID: "r7", kind: .keep(id: "t-alpha", on: false)).frame)
        XCTAssertEqual(unkeep["action"] as? String, "unkeep")
        let reorder = try object(ThreadEdit(requestID: "r8", kind: .reorder(["t-beta", "t-alpha"])).frame)
        XCTAssertEqual(reorder["order"] as? [String], ["t-beta", "t-alpha"])
        XCTAssertNil(reorder["thread"])
        let policy = try object(ThreadEdit(requestID: "r9", kind: .policy(id: "t-beta", on: true, graceSeconds: 60)).frame)
        XCTAssertEqual((policy["thread"] as? [String: Any])?["grace_seconds"] as? Int, 60)
        let off = try object(ThreadEdit(requestID: "r9", kind: .policy(id: "t-beta", on: false, graceSeconds: 60)).frame)
        XCTAssertNil((off["thread"] as? [String: Any])?["grace_seconds"])

        let adopt = try object(ThreadEdit(requestID: "r10", kind: .adopt([
            ThreadSpecOut(id: "main", sessionKey: "s-main"),
            ThreadSpecOut(id: "t-old", title: "Release draft", sessionKey: "s-old"),
        ])).frame)
        let entries = try XCTUnwrap(adopt["threads"] as? [[String: Any]])
        XCTAssertEqual(entries.count, 2)
        XCTAssertNil(entries[0]["title"], "the local Main is offered without a title")
        XCTAssertEqual(entries[1]["session_key"] as? String, "s-old")

        XCTAssertEqual(try object(ThreadSyncOut(rev: 41))["rev"] as? Int, 41)
        let archived = try object(ThreadArchivedOut(requestID: "a2", cursor: "c", limit: 20))
        XCTAssertEqual(archived["type"] as? String, "thread_archived")
        XCTAssertNil(archived["query"])
        let get = try object(ThreadSettingsOut(requestID: "s1"))
        XCTAssertNil(get["retention_days"], "a read sends no value")
        XCTAssertEqual(try object(ThreadSettingsOut(requestID: "s2", retentionDays: 0))["retention_days"] as? Int, 0)
    }

    func testRefusalTextSaysWhatDidNotHappen() {
        let create = ThreadEdit(requestID: "r", kind: .create(id: "t-a", title: "T"))
        XCTAssertEqual(
            create.refusalText(code: "thread_limit", message: "At most 24 threads can be open; archive one first"),
            "The new thread was not made: At most 24 threads can be open; archive one first.")
        XCTAssertEqual(ThreadEdit(requestID: "r", kind: .archive(id: "t-a")).refusalText(code: "not_found", message: ""),
                       "The thread was not archived (not_found).")
    }

    func testTitlesAreCleanedLikeTheGatewayDoes() {
        XCTAssertEqual(Threads.cleanTitle("  Rollout\n\tnotes  "), "Rollout notes")
        XCTAssertNil(Threads.cleanTitle(" \n "))
        XCTAssertEqual(Threads.cleanTitle(String(repeating: "a", count: 100))?.count, Threads.maxTitle)
    }
}

final class ThreadBoardTests: XCTestCase {
    static func thread(_ id: String, _ key: String = "", title: String? = nil, auto: Bool = false) -> GatewayThread {
        GatewayThread(
            id: id, main: id == Threads.mainID, title: title ?? (id == Threads.mainID ? "Main" : id),
            titleAuto: auto, sessionKey: key.isEmpty ? "s-\(id)" : key)
    }

    private func snapshot(rev: Int64, _ ids: [String]) -> ThreadOpIn {
        ThreadOpIn(op: "snapshot", rev: rev, maxOpen: 24, threads: ids.map { Self.thread($0) })
    }

    private func put(_ rev: Int64, _ thread: GatewayThread) -> ThreadOpIn {
        ThreadOpIn(op: "thread.put", rev: rev, thread: thread)
    }

    func testSnapshotReplacesTheListAndSetsTheRevision() {
        var board = ThreadBoard()
        XCTAssertEqual(board.apply(snapshot(rev: 42, ["main", "t-a"])), .applied)
        XCTAssertTrue(board.synced)
        XCTAssertEqual(board.rev, 42)
        XCTAssertEqual(board.apply(snapshot(rev: 50, ["main"])), .applied)
        XCTAssertEqual(board.threads.map(\.id), ["main"])
    }

    func testOpsApplyInOrderAndAGapAsksForASnapshot() {
        var board = ThreadBoard()
        board.apply(snapshot(rev: 42, ["main", "t-a"]))
        XCTAssertEqual(board.apply(put(43, Self.thread("t-b"))), .applied)
        XCTAssertEqual(board.threads.map(\.id), ["main", "t-a", "t-b"])
        XCTAssertEqual(board.threads.map(\.position), [0, 1, 2])
        // Old and repeated revisions are ignored.
        XCTAssertEqual(board.apply(put(43, Self.thread("t-c"))), .ignored)
        XCTAssertEqual(board.apply(put(40, Self.thread("t-c"))), .ignored)
        // A skipped revision: nothing is applied; the snapshot repairs it.
        XCTAssertEqual(board.apply(put(45, Self.thread("t-c"))), .needsSync)
        XCTAssertEqual(board.rev, 43)
        XCTAssertNil(board.thread("t-c"))
        board.apply(snapshot(rev: 45, ["main", "t-a", "t-b", "t-c"]))
        XCTAssertEqual(board.apply(ThreadOpIn(op: "thread.remove", rev: 46, id: "t-a", reason: "archived")), .applied)
        XCTAssertEqual(board.threads.map(\.id), ["main", "t-b", "t-c"])
        XCTAssertEqual(board.threads.map(\.position), [0, 1, 2], "positions renumber on archive")
    }

    func testRemoveOfAnUnknownThreadMovesTheRevisionOnly() {
        var board = ThreadBoard()
        board.apply(snapshot(rev: 1, ["main"]))
        // keep/unkeep of an archived thread: the open list is unchanged.
        XCTAssertEqual(board.apply(ThreadOpIn(op: "thread.remove", rev: 2, id: "t-archived", reason: "archived")), .applied)
        XCTAssertEqual(board.rev, 2)
        XCTAssertEqual(board.threads.map(\.id), ["main"])
    }

    func testOrderPutsMainFirstAndKeepsTheRest() {
        var board = ThreadBoard()
        board.apply(snapshot(rev: 1, ["main", "t-a", "t-b", "t-c"]))
        XCTAssertEqual(board.apply(ThreadOpIn(op: "thread.order", rev: 2, order: ["t-c", "main", "t-a", "t-zz"])), .applied)
        XCTAssertEqual(board.threads.map(\.id), ["main", "t-c", "t-a", "t-b"])
    }

    func testMainCanMoveToAnotherSession() {
        var board = ThreadBoard()
        board.apply(snapshot(rev: 1, ["main", "t-a"]))
        board.apply(put(2, Self.thread("main", "s-topic")))
        XCTAssertEqual(board.thread("main")?.sessionKey, "s-topic")
        XCTAssertEqual(board.threads.first?.id, "main")
    }

    func testTheBusyOpsNewestMessageGoesWithItsCount() {
        var board = ThreadBoard()
        board.apply(snapshot(rev: 7, ["main", "t-a"]))
        XCTAssertNil(board.thread("t-a")?.lastMessageID)
        board.apply(ThreadOpIn(op: "thread.busy", id: "t-a", busy: false, messageCount: 2, lastMessageID: "m-2"))
        XCTAssertEqual(board.thread("t-a")?.lastMessageID, "m-2")
        XCTAssertEqual(board.thread("t-a").map(HistoryMark.init)?.lastMessageID, "m-2")
        // Busy alone says nothing of the messages.
        board.apply(ThreadOpIn(op: "thread.busy", id: "t-a", busy: true))
        XCTAssertEqual(board.thread("t-a")?.messageCount, 2)
        XCTAssertEqual(board.thread("t-a")?.lastMessageID, "m-2")
        // A count without an id does not keep the id of another count.
        board.apply(ThreadOpIn(op: "thread.busy", id: "t-a", busy: false, messageCount: 4))
        XCTAssertEqual(board.thread("t-a")?.messageCount, 4)
        XCTAssertNil(board.thread("t-a")?.lastMessageID)
        // An id without a count is not taken: it came with no count to
        // belong to.
        board.apply(ThreadOpIn(op: "thread.busy", id: "t-a", lastMessageID: "m-4"))
        XCTAssertEqual(board.thread("t-a")?.messageCount, 4)
        XCTAssertNil(board.thread("t-a")?.lastMessageID)
        XCTAssertNil(board.thread("main")?.lastMessageID)
    }

    func testBusyHasNoRevisionAndIgnoresUnknownThreads() {
        var board = ThreadBoard()
        board.apply(snapshot(rev: 7, ["main", "t-a"]))
        XCTAssertEqual(board.apply(ThreadOpIn(op: "thread.busy", id: "t-a", busy: true, messageCount: 9)), .applied)
        XCTAssertEqual(board.thread("t-a")?.busy, true)
        XCTAssertEqual(board.thread("t-a")?.messageCount, 9)
        XCTAssertEqual(board.rev, 7)
        XCTAssertEqual(board.apply(ThreadOpIn(op: "thread.busy", id: "t-gone", busy: true)), .ignored)
    }

    func testNothingAppliesBeforeTheConnectionsSnapshot() {
        var board = ThreadBoard()
        board.apply(snapshot(rev: 3, ["main", "t-a"]))
        board.connectionLost()
        XCTAssertFalse(board.synced)
        XCTAssertEqual(board.threads.count, 2, "the list stays shown while offline")
        XCTAssertEqual(board.apply(put(4, Self.thread("t-b"))), .ignored)
        XCTAssertEqual(board.apply(ThreadOpIn(op: "thread.busy", id: "t-a", busy: true)), .ignored)
    }

    func testAnUnknownOpAsksForASnapshot() {
        var board = ThreadBoard()
        board.apply(snapshot(rev: 3, ["main"]))
        XCTAssertEqual(board.apply(ThreadOpIn(op: "thread.future", rev: 4)), .needsSync)
        XCTAssertEqual(board.apply(ThreadOpIn(op: "thread.put", rev: 4)), .needsSync, "a put without its thread")
    }

    func testTheSavedListIsShownUntilTheSnapshot() {
        var board = ThreadBoard()
        board.seed([
            ThreadSummary(id: "t-a", title: "Thread 2", sessionKey: "s-a", stopOnDisconnect: true),
            ThreadSummary(id: Threads.mainID, title: "Main", sessionKey: "s-main"),
            ThreadSummary(id: "t-local", title: "Mine", sessionKey: "s-l", localOnly: true),
        ])
        XCTAssertFalse(board.synced)
        XCTAssertEqual(board.threads.map(\.id), ["main", "t-a"], "Main first; a device-only thread is not the gateway's")
        XCTAssertTrue(board.thread("t-a")?.titleAuto == true)
        XCTAssertTrue(board.thread("t-a")?.stopOnDisconnect == true)
        XCTAssertEqual(board.apply(snapshot(rev: 9, ["main"])), .applied, "any snapshot replaces the saved list")
        XCTAssertEqual(board.threads.map(\.id), ["main"])
    }
}

final class ThreadUpdatesTests: XCTestCase {
    private func board(_ threads: [GatewayThread], rev: Int64 = 1) -> ThreadBoard {
        var board = ThreadBoard()
        board.apply(ThreadOpIn(op: "snapshot", rev: rev, threads: threads))
        return board
    }

    private func t(_ id: String, _ key: String = "", _ title: String? = nil, _ auto: Bool = false) -> GatewayThread {
        ThreadBoardTests.thread(id, key, title: title, auto: auto)
    }

    func testRequestsGoOneAtATime() {
        var updates = ThreadUpdates()
        updates.enqueue(ThreadEdit(requestID: "r1", kind: .archive(id: "t-a")))
        updates.enqueue(ThreadEdit(requestID: "r2", kind: .archive(id: "t-b")))
        XCTAssertEqual(updates.next()?.requestID, "r1")
        XCTAssertNil(updates.next(), "the second waits for the first's answer")
        XCTAssertTrue(updates.owns("r2"))
        XCTAssertEqual(updates.answered("r1")?.requestID, "r1")
        XCTAssertEqual(updates.next()?.requestID, "r2")
        XCTAssertNil(updates.answered("r-unknown"))
    }

    func testAConnectionLossFreesTheRequestInFlight() {
        var updates = ThreadUpdates()
        updates.enqueue(ThreadEdit(requestID: "r1", kind: .archive(id: "t-a")))
        _ = updates.next()
        updates.connectionLost()
        XCTAssertEqual(updates.next()?.requestID, "r1", "sent again on the next connection")
    }

    func testChangesShowAtOnceAndARefusalUndoesThem() {
        let held = board([t("main", ""), t("t-a", "", "Alpha", false), t("t-b", "", "Thread 3", true)])
        var updates = ThreadUpdates()
        updates.enqueue(ThreadEdit(requestID: "c", kind: .create(id: "t-new", title: "Thread 4")))
        updates.enqueue(ThreadEdit(requestID: "m", kind: .rename(id: "t-a", title: "Manual", auto: false)))
        updates.enqueue(ThreadEdit(requestID: "x", kind: .rename(id: "t-a", title: "Auto", auto: true)))
        updates.enqueue(ThreadEdit(requestID: "y", kind: .rename(id: "t-b", title: "Named from first message", auto: true)))
        updates.enqueue(ThreadEdit(requestID: "k", kind: .keep(id: "t-b", on: true)))
        var view = updates.view(of: held)
        XCTAssertEqual(view.map(\.id), ["main", "t-a", "t-b", "t-new"])
        XCTAssertEqual(view.first { $0.id == "t-a" }?.title, "Manual", "an automatic name never replaces a manual one")
        XCTAssertEqual(view.first { $0.id == "t-b" }?.title, "Named from first message")
        XCTAssertEqual(view.first { $0.id == "t-b" }?.keep, true)
        XCTAssertEqual(view.first { $0.id == "t-new" }?.sessionKey, "", "no session until the gateway makes one")

        updates.enqueue(ThreadEdit(requestID: "a", kind: .archive(id: "t-a")))
        updates.enqueue(ThreadEdit(requestID: "o", kind: .reorder(["t-new", "t-b"])))
        view = updates.view(of: held)
        XCTAssertEqual(view.map(\.id), ["main", "t-new", "t-b"])
        XCTAssertEqual(view.map(\.position), [0, 1, 2])

        // The gateway refused the archive: the thread is back.
        updates.answered("a")
        XCTAssertTrue(updates.view(of: held).contains { $0.id == "t-a" })
    }

    func testUnarchiveShowsTheThreadAtTheEnd() {
        let held = board([t("main", ""), t("t-a", "")])
        var archived = t("t-old", "s-old")
        archived.archivedAt = "2026-01-01T10:00:00Z"
        archived.retentionState = "scheduled"
        var updates = ThreadUpdates()
        updates.enqueue(ThreadEdit(requestID: "u", kind: .unarchive(archived)))
        let view = updates.view(of: held)
        XCTAssertEqual(view.map(\.id), ["main", "t-a", "t-old"])
        XCTAssertNil(view.last?.archivedAt)
        XCTAssertEqual(view.last?.sessionKey, "s-old")
    }

    func testMainIsNeverArchivedOrRenamedLocally() {
        let held = board([t("main", ""), t("t-a", "")])
        var updates = ThreadUpdates()
        updates.enqueue(ThreadEdit(requestID: "a", kind: .archive(id: "main")))
        updates.enqueue(ThreadEdit(requestID: "r", kind: .rename(id: "main", title: "X", auto: false)))
        let view = updates.view(of: held)
        XCTAssertEqual(view.first?.id, "main")
        XCTAssertEqual(view.first?.title, "Main")
    }

    func testAfterReconnectOnlyWhatTheSnapshotLacksIsSentAgain() {
        var updates = ThreadUpdates()
        updates.enqueue(ThreadEdit(requestID: "c1", kind: .create(id: "t-made", title: "Thread 2")))
        updates.enqueue(ThreadEdit(requestID: "c2", kind: .create(id: "t-lost", title: "Thread 3")))
        updates.enqueue(ThreadEdit(requestID: "r1", kind: .rename(id: "t-lost", title: "Named", auto: false)))
        updates.enqueue(ThreadEdit(requestID: "r2", kind: .rename(id: "t-a", title: "Done", auto: false)))
        updates.enqueue(ThreadEdit(requestID: "r3", kind: .rename(id: "t-b", title: "Auto", auto: true)))
        updates.enqueue(ThreadEdit(requestID: "a1", kind: .archive(id: "t-gone")))
        updates.enqueue(ThreadEdit(requestID: "a2", kind: .archive(id: "t-a")))
        updates.enqueue(ThreadEdit(requestID: "k1", kind: .keep(id: "t-a", on: true)))
        updates.enqueue(ThreadEdit(requestID: "k2", kind: .keep(id: "t-archived", on: true)))
        updates.enqueue(ThreadEdit(requestID: "p1", kind: .policy(id: "t-a", on: false, graceSeconds: 60)))
        updates.enqueue(ThreadEdit(requestID: "o1", kind: .reorder(["t-a"])))
        _ = updates.next()
        updates.connectionLost()
        let snapshot = board([
            t("main", ""), t("t-made", ""), t("t-a", "", "Done", false), t("t-b", "", "Manual", false),
        ])
        updates.reconcile(with: snapshot)
        XCTAssertEqual(
            updates.queue.map(\.requestID), ["c2", "r1", "a2", "k1", "k2", "o1"],
            "made, already renamed, auto over manual, already gone and already off are not sent again")
        XCTAssertNil(updates.inFlight)
    }

    func testClearDropsEverything() {
        var updates = ThreadUpdates()
        updates.enqueue(ThreadEdit(requestID: "r1", kind: .archive(id: "t-a")))
        _ = updates.next()
        updates.clear()
        XCTAssertTrue(updates.isEmpty)
        XCTAssertNil(updates.next())
    }
}
