import Foundation
import GRDB
import XCTest
@testable import AegisTraining

/// A stand-in for the server's `sync`, with its rules: records are stored
/// by id, a routine or the schedule names the revision it was changed on,
/// a set needs its session, and a removed session takes its sets with it.
/// Every figure that goes through it is invented.
final class FakeServer: SyncTransport, @unchecked Sendable {
    private let lock = NSLock()
    var storeID = "store-1"
    var exercises: [String: [String: Any]] = [:]
    var routines: [String: [String: Any]] = [:]
    var schedule: [String: Any] = ["rotation": [String](), "pins": [String: String](), "rev": 0]
    var sessions: [String: [String: Any]] = [:]
    var removedSessions: Set<String> = []
    var sets: [String: [String: Any]] = [:]
    var programmeRev = 0

    /// Every request body, as it arrived.
    var requests: [[String: Any]] = []
    /// Thrown in place of the next answers, before anything is stored.
    var failures: [SyncTransportError] = []
    /// The next request is stored and then no answer comes back.
    var loseNextAnswer = false
    /// Records refused whatever they hold, by id.
    var refuse: [String: String] = [:]
    /// Records stored but left out of `acked`.
    var silent: Set<String> = []
    /// Run after a request is stored and before it is answered.
    var beforeAnswer: (() -> Void)?
    /// The server's history as it changed, oldest change first: sessions
    /// and sets made elsewhere (an import, another device). What this
    /// device uploads is not sent back to it.
    var history: [[String: Any]] = []
    /// Records in one page of history.
    var historyPage = 50
    /// The cursors that arrived, in order.
    var cursors: [String] = []
    /// The catalog of standard movements, when the server has one: its
    /// revision, its entries and the start weights it suggests. Nil: an
    /// older server, which says nothing of a catalog.
    var catalogRev: Int?
    var catalog: [[String: Any]] = []
    var starts: [[String: Any]] = []
    /// The catalog revisions that arrived, in order.
    var catalogRevs: [Int] = []

    func post(_ body: Data) async throws -> Data {
        try handle(body)
    }

    private func handle(_ body: Data) throws -> Data {
        lock.lock()
        defer { lock.unlock() }
        let request = (try JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        requests.append(request)
        if !failures.isEmpty { throw failures.removeFirst() }
        let have = ((request["have"] as? [String: Any])?["programme_rev"] as? Int) ?? 0
        var acked: [String] = []
        var refused: [[String: String]] = []
        let order = ["exercise", "routine", "schedule", "session", "set"]
        let records = (request["records"] as? [[String: Any]] ?? [])
        for type in order {
            for record in records where record["type"] as? String == type {
                let id = record["id"] as? String ?? ""
                if let reason = refuse[id] {
                    refused.append(["id": id, "reason": reason])
                    continue
                }
                if let reason = store(type, id, record) {
                    refused.append(["id": id, "reason": reason])
                } else if !silent.contains(id) {
                    acked.append(id)
                }
            }
        }
        beforeAnswer?()
        if loseNextAnswer {
            loseNextAnswer = false
            throw SyncTransportError.unreachable("the answer was lost")
        }
        var answer: [String: Any] = [
            "store": storeID, "acked": acked, "refused": refused, "programme_rev": programmeRev,
            "server_time": "2026-03-02T18:00:00Z",
        ]
        if let cursor = (request["have"] as? [String: Any])?["history"] as? String {
            cursors.append(cursor)
            let from = min(Int(cursor) ?? 0, history.count)
            let to = min(from + historyPage, history.count)
            let page = history[from..<to]
            answer["history"] = [
                "sessions": page.filter { $0["type"] as? String == "session" }.map(Self.bare),
                "sets": page.filter { $0["type"] as? String == "set" }.map(Self.bare),
            ]
            answer["history_cursor"] = "\(to)"
            answer["history_more"] = to < history.count
        }
        if let held = (request["have"] as? [String: Any])?["catalog_rev"] as? Int {
            catalogRevs.append(held)
            if let catalogRev {
                answer["catalog_rev"] = catalogRev
                if held != catalogRev { answer["catalog"] = catalog }
                // As the server writes it: left out when there is none.
                if !starts.isEmpty { answer["starts"] = starts }
            }
        }
        if programmeRev > have {
            answer["programme"] = [
                "rev": programmeRev, "exercises": Array(exercises.values), "routines": Array(routines.values),
                "schedule": schedule,
            ] as [String: Any]
        }
        return try JSONSerialization.data(withJSONObject: answer)
    }

    private static func bare(_ record: [String: Any]) -> [String: Any] {
        var record = record
        record["type"] = nil
        return record
    }

    /// History made on the server: `sessions` invented sessions of three
    /// sets each, as an import leaves them (zeros and empty text for
    /// "none"), the first set of each a warm-up.
    func importHistory(sessions: Int, exercise: String = Fixture.squat.id) {
        for n in 0..<sessions {
            let day = String(format: "2025-%02d-%02dT18:00:00-08:00", 1 + (n / 28) % 12, 1 + n % 28)
            history.append([
                "type": "session", "id": "imp-\(n)", "routine_id": "", "routine_rev": 0, "started_at": day,
                "ended_at": day.replacingOccurrences(of: "T18:00", with: "T18:40"), "hk_workout_uuid": "", "note": "",
                "device": "import", "energy_kcal": NSNull(), "hr_avg": NSNull(), "hr_min": NSNull(), "hr_max": NSNull(),
                "deleted": false, "source_ref": "smartgym:\(n)",
            ])
            for ord in 1...3 {
                history.append([
                    "type": "set", "id": "imp-\(n)-\(ord)", "session_id": "imp-\(n)", "exercise_id": exercise, "ord": ord,
                    "kind": ord == 1 ? "warmup" : "work", "weight": Double(95 + 5 * ord), "unit": "lb", "reps": 5,
                    "seconds": NSNull(), "rpe": NSNull(), "done_at": day, "rest_before_s": NSNull(), "hr_avg": NSNull(),
                    "hr_peak": NSNull(), "device": "import", "note": "", "deleted": false,
                ])
            }
        }
    }

    /// Nil: stored. Else why not.
    private func store(_ type: String, _ id: String, _ record: [String: Any]) -> String? {
        var record = record
        record["type"] = nil
        switch type {
        case "exercise":
            if !same(exercises[id], record) { programmeRev += 1 }
            exercises[id] = record
        case "routine":
            guard let base = record["base_rev"] as? Int else { return "a routine record names base_rev (0 for a new routine)" }
            record["base_rev"] = nil
            let rev = routines[id]?["rev"] as? Int ?? 0
            if rev != base {
                if rev == base + 1, sameRoutine(routines[id], record) { return nil }
                return "stale: the routine is at rev \(rev), this change was made on rev \(base)"
            }
            if sameRoutine(routines[id], record) { return nil }
            record["rev"] = base + 1
            routines[id] = record
            programmeRev += 1
        case "schedule":
            let base = record["base_rev"] as? Int
            record["base_rev"] = nil
            record["id"] = nil
            let rev = schedule["rev"] as? Int ?? 0
            if let base, base != rev { return "stale: the schedule is at rev \(rev), this change was made on rev \(base)" }
            record["rev"] = rev + 1
            schedule = record
            programmeRev += 1
        case "session":
            if record["deleted"] as? Bool == true {
                sessions[id] = nil
                removedSessions.insert(id)
                for (setID, set) in sets where set["session_id"] as? String == id { sets[setID] = nil }
                return nil
            }
            if removedSessions.contains(id) { return "the session was removed" }
            sessions[id] = record
        default:
            let session = record["session_id"] as? String ?? ""
            if removedSessions.contains(session) { return "the set's session was removed" }
            if sessions[session] == nil { return "the set's session is not in the store: send the session too" }
            if exercises[record["exercise_id"] as? String ?? ""] == nil {
                return "the set's exercise is not in the store: send the exercise too"
            }
            sets[id] = record
        }
        return nil
    }

    private func same(_ a: [String: Any]?, _ b: [String: Any]) -> Bool {
        guard let a else { return false }
        return NSDictionary(dictionary: a).isEqual(to: b)
    }

    private func sameRoutine(_ a: [String: Any]?, _ b: [String: Any]) -> Bool {
        guard let a else { return false }
        func content(_ r: [String: Any]) -> NSDictionary {
            ["name": r["name"] ?? "", "items": r["items"] ?? [], "note": r["note"] ?? "", "archived": r["archived"] ?? false]
        }
        return content(a).isEqual(to: content(b) as? [AnyHashable: Any] ?? [:])
    }

    /// A change made on the server (the assistant, the command line).
    func edit(routine id: String, by: String = "agent", _ change: (inout [String: Any]) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        guard var routine = routines[id] else { return }
        change(&routine)
        routine["rev"] = (routine["rev"] as? Int ?? 0) + 1
        routine["updated_by"] = by
        routines[id] = routine
        programmeRev += 1
    }

    var recordsSent: Int { requests.reduce(0) { $0 + (($1["records"] as? [Any])?.count ?? 0) } }
}

final class SyncTests: XCTestCase {
    private func store(with exercises: [Exercise] = [Fixture.squat, Fixture.press]) throws -> TrainingStore {
        let store = try TrainingStore()
        for exercise in exercises { try store.save(exercise, now: Fixture.at(1)) }
        return store
    }

    private func engine(_ store: TrainingStore, _ server: FakeServer, batch: Int = 200) -> TrainingSync {
        TrainingSync(store: store, transport: server, device: "phone", batchSize: batch, autoRetry: false, now: { Fixture.at(2, 20) })
    }

    private func routine(_ id: String = "r-upper", _ name: String = "Upper", exercises: [Exercise] = [Fixture.press]) -> Routine {
        Routine(id: id, name: name, items: exercises.map { RoutineItem(exerciseID: $0.id, sets: [SetTarget(reps: 5), SetTarget(reps: 5)]) })
    }

    /// A session with three sets, logged and finished.
    @discardableResult
    private func logSession(_ store: TrainingStore, id: String = "s-1", day: Int = 2, sets: Int = 3) throws -> [SetRecord] {
        try store.save(Fixture.session(id, day: day), now: Fixture.at(day))
        return try (1...sets).map { ord in
            let set = Fixture.set("\(id)-set-\(ord)", session: id, day: day, ord: ord, weight: 185, reps: 5)
            try store.save(set, now: Fixture.at(day, 18, ord))
            return set
        }
    }

    // MARK: Time zone

    func testEveryRequestNamesTheDevicesTimeZone() async throws {
        let store = try store()
        try logSession(store)
        let server = FakeServer()
        let zone = try XCTUnwrap(TimeZone(identifier: "Pacific/Auckland"))
        let sync = TrainingSync(
            store: store, transport: server, device: "phone", batchSize: 4, autoRetry: false,
            now: { Fixture.at(2, 20) }, timeZone: { zone })

        _ = await sync.sync()
        // Nothing left to send: the request still says where the device is.
        _ = await sync.sync()

        XCTAssertEqual(server.requests.count, 3)
        XCTAssertEqual(server.requests.map { $0["tz"] as? String }, Array(repeating: "Pacific/Auckland", count: 3))
        XCTAssertEqual(server.requests.first?["device"] as? String, "phone")
        XCTAssertNotNil(server.requests.first?["have"] as? [String: Any])
    }

    func testTheRequestUsesTheCurrentZoneUnlessToldOtherwise() throws {
        let store = try store()
        let batch = try store.syncBatch(device: "phone", limit: 10)
        let request = try XCTUnwrap(JSONSerialization.jsonObject(with: batch.body) as? [String: Any])
        XCTAssertEqual(request["tz"] as? String, TimeZone.current.identifier)
    }

    // MARK: Draining

    func testTheOutboxDrainsInBatchesAndNothingIsSentTwice() async throws {
        let store = try store()
        try logSession(store)
        let server = FakeServer()
        XCTAssertEqual(try store.syncStatus().pending, 6)

        let run = await engine(store, server, batch: 4).sync()

        XCTAssertNil(run.failure)
        XCTAssertEqual(run.acked, 6)
        XCTAssertEqual(server.requests.count, 2, "six records, four at a time")
        XCTAssertEqual(server.recordsSent, 6)
        XCTAssertEqual(try store.outbox().count, 0)
        XCTAssertEqual(server.sets.count, 3)
        XCTAssertEqual(server.sessions.count, 1)
        let status = try store.syncStatus()
        XCTAssertEqual(status.pending, 0)
        XCTAssertEqual(status.lastSyncedAt, Fixture.at(2, 20))
        XCTAssertNil(status.problem)
    }

    func testASetNeverGoesBeforeItsSessionEvenAcrossRequests() async throws {
        let store = try store()
        // Queued in the wrong order: the sets first.
        let session = Fixture.session("s-1", day: 2)
        try store.load(sessions: [session])
        for ord in 1...3 {
            try store.save(Fixture.set("set-\(ord)", session: "s-1", day: 2, ord: ord, weight: 100, reps: 5), now: Fixture.at(2, 18, ord))
        }
        try store.save(session, now: Fixture.at(2, 19))
        let server = FakeServer()

        let run = await engine(store, server, batch: 2).sync()

        XCTAssertEqual(run.refused, 0)
        XCTAssertEqual(server.sets.count, 3)
        XCTAssertEqual(try store.outbox().count, 0)
    }

    func testOnlyAcknowledgedRecordsLeaveTheOutbox() async throws {
        let store = try store()
        try logSession(store)
        let server = FakeServer()
        server.silent = ["s-1-set-2"]

        await engine(store, server).sync()

        // Stored or not, it was not named: it stays and goes again.
        XCTAssertEqual(try store.outbox().map(\.recordID), ["s-1-set-2"])
        XCTAssertEqual(try store.syncStatus().pending, 1)
        server.silent = []
        await engine(store, server).sync()
        XCTAssertEqual(try store.outbox().count, 0)
        XCTAssertEqual(server.sets.count, 3)
    }

    func testARecordChangedWhileItWasOnItsWayStaysQueued() async throws {
        let store = try store()
        let sets = try logSession(store)
        let server = FakeServer()
        server.beforeAnswer = {
            var corrected = sets[0]
            corrected.reps = 6
            try? store.save(corrected, now: Fixture.at(2, 21))
        }

        await engine(store, server).sync()

        // The answer was about the copy with five reps.
        XCTAssertEqual(try store.outbox().map(\.recordID), [sets[0].id])
        server.beforeAnswer = nil
        await engine(store, server).sync()
        XCTAssertEqual(try store.outbox().count, 0)
        XCTAssertEqual(server.sets[sets[0].id]?["reps"] as? Int, 6)
    }

    // MARK: Refusals

    func testARefusedRecordIsKeptWithItsReasonAndNotSentAgainByItself() async throws {
        let store = try store()
        let sets = try logSession(store)
        let server = FakeServer()
        server.refuse = [sets[1].id: "reps must be 0-1000"]

        let run = await engine(store, server).sync()

        XCTAssertEqual(run.refused, 1)
        let status = try store.syncStatus()
        XCTAssertEqual(status.pending, 0)
        XCTAssertEqual(status.refused.map(\.reason), ["reps must be 0-1000"])
        XCTAssertEqual(status.refused.first?.label, "Back Squat, session of Mon 2 Mar")
        XCTAssertEqual(server.sets.count, 2)

        // Not by itself.
        let sent = server.recordsSent
        await engine(store, server).sync()
        XCTAssertEqual(server.recordsSent, sent)

        // By hand it goes again; so does a corrected copy.
        server.refuse = [:]
        await engine(store, server).sync(byHand: true)
        XCTAssertEqual(server.sets.count, 3)
        XCTAssertTrue(try store.syncStatus().refused.isEmpty)
    }

    func testChangingARefusedRecordSendsTheNewCopy() async throws {
        let store = try store()
        let sets = try logSession(store)
        let server = FakeServer()
        server.refuse = [sets[1].id: "reps must be 0-1000"]
        await engine(store, server).sync()

        var corrected = sets[1]
        corrected.reps = 4
        try store.save(corrected, now: Fixture.at(2, 21))
        XCTAssertTrue(try store.syncStatus().refused.isEmpty)
        server.refuse = [:]
        await engine(store, server).sync()

        XCTAssertEqual(server.sets[sets[1].id]?["reps"] as? Int, 4)
    }

    func testABodyTheGatewayRefusesIsNotSentAgain() async throws {
        let store = try store()
        try logSession(store)
        let server = FakeServer()
        // The gateway's 422: the same body would be refused again.
        server.failures = [.refused("device must be 1-64 characters")]

        let run = await engine(store, server).sync()

        XCTAssertEqual(run.refused, 6)
        XCTAssertEqual(server.requests.count, 2, "the refused body once, then an empty one")
        XCTAssertEqual(try store.syncStatus().refused.count, 6)
        XCTAssertEqual(try store.syncStatus().pending, 0)
        await engine(store, server).sync()
        XCTAssertEqual(server.recordsSent, 6, "nothing went a second time")
    }

    func testABodyTooLargeGoesInSmallerPieces() async throws {
        let store = try store()
        try logSession(store)
        let server = FakeServer()
        server.failures = [.tooLarge]

        let run = await engine(store, server).sync()

        XCTAssertNil(run.failure)
        XCTAssertEqual(try store.outbox().count, 0)
        XCTAssertEqual((server.requests[1]["records"] as? [Any])?.count, 3, "half of six")
    }

    // MARK: No answer

    func testAnUnreachableGatewayLosesNothingAndIsTriedAgain() async throws {
        let store = try store()
        try logSession(store)
        let server = FakeServer()
        // The gateway's 502 and a dead network look the same from here.
        server.failures = [.unreachable("status 502")]

        let run = await engine(store, server).sync()

        XCTAssertEqual(run.failure, .unreachable("status 502"))
        XCTAssertEqual(run.failure?.retries, true)
        XCTAssertEqual(try store.syncStatus().pending, 6)
        XCTAssertNotNil(try store.syncStatus().problem)
        XCTAssertNil(try store.syncStatus().lastSyncedAt)

        await engine(store, server).sync()
        XCTAssertEqual(try store.outbox().count, 0)
        XCTAssertNil(try store.syncStatus().problem)
    }

    func testARequestStoredButNeverAnsweredIsSentAgainAndStoredOnce() async throws {
        let store = try store()
        try store.save(routine(), now: Fixture.at(1))
        try logSession(store)
        let server = FakeServer()
        server.loseNextAnswer = true

        let first = await engine(store, server).sync()
        XCTAssertNotNil(first.failure)
        XCTAssertEqual(server.sets.count, 3, "the server stored it")
        XCTAssertEqual(try store.syncStatus().pending, 7, "and this device does not know")

        let second = await engine(store, server).sync()

        XCTAssertNil(second.failure)
        XCTAssertEqual(second.refused, 0, "the routine arriving twice is taken as done, not as stale")
        XCTAssertEqual(try store.outbox().count, 0)
        XCTAssertEqual(server.sets.count, 3)
        XCTAssertEqual(server.sessions.count, 1)
        XCTAssertEqual(server.routines["r-upper"]?["rev"] as? Int, 1)
        XCTAssertEqual(try store.serverRev(routineID: "r-upper"), 1)
    }

    func testAFailedRunIsTriedAgainByItself() async throws {
        let store = try store()
        try logSession(store)
        let server = CancellableServer()
        server.failures = [.unreachable("status 502")]
        let sync = TrainingSync(
            store: store, transport: server, autoRetry: true, now: { Fixture.at(2, 20) }, retryDelays: [0.05])

        await sync.sync()
        XCTAssertEqual(try store.syncStatus().pending, 6)
        // The retry runs to its end: it is not cut short by its own start.
        for _ in 0..<100 where try store.outbox().count > 0 {
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        XCTAssertEqual(try store.outbox().count, 0)
        XCTAssertNil(try store.syncStatus().problem)
    }

    func testWhatIsWorthTryingAgain() {
        XCTAssertTrue(SyncTransportError.unreachable("x").retries)
        XCTAssertTrue(SyncTransportError.busy(retryAfter: 2).retries)
        for error in [SyncTransportError.refused("x"), .tooLarge, .notAllowed, .noPlugin, .notConfigured] {
            XCTAssertFalse(error.retries, "\(error)")
        }
        XCTAssertEqual([1, 2, 3, 4, 9].map(TrainingSync.retryDelay), [5, 15, 60, 300, 300])
    }

    func testWithNoGatewayNothingIsLostAndNothingIsCalledAProblem() async throws {
        let store = try store()
        try logSession(store)
        let server = FakeServer()
        server.failures = [.notConfigured]

        let run = await engine(store, server).sync()

        XCTAssertEqual(run.failure, .notConfigured)
        XCTAssertNil(try store.syncStatus().problem)
        XCTAssertEqual(try store.syncStatus().pending, 6)
        XCTAssertEqual(try store.snapshot().sets.count, 3)
    }

    func testSyncSwitchedOffSendsNothing() async throws {
        let store = try store()
        try logSession(store)
        try store.save(TrainingSettings(syncEnabled: false))
        let server = FakeServer()

        let run = await engine(store, server).sync()

        XCTAssertTrue(run.skipped)
        XCTAssertTrue(server.requests.isEmpty)
        XCTAssertFalse(try store.syncStatus().enabled)
    }

    // MARK: The programme

    func testARoutineIsSentOnTheServersRevisionAndComesBackNumberedByIt() async throws {
        let store = try store()
        try store.save(routine(), now: Fixture.at(1))
        let server = FakeServer()
        await engine(store, server).sync()
        XCTAssertEqual(try store.serverRev(routineID: "r-upper"), 1)

        var changed = try XCTUnwrap(store.routine(id: "r-upper"))
        changed.items.append(RoutineItem(exerciseID: Fixture.squat.id, sets: [SetTarget(reps: 8)]))
        try store.save(changed, now: Fixture.at(2))
        await engine(store, server).sync()

        let sent = try XCTUnwrap((server.requests.last?["records"] as? [[String: Any]])?.first)
        XCTAssertEqual(sent["type"] as? String, "routine")
        XCTAssertEqual(sent["base_rev"] as? Int, 1)
        XCTAssertEqual(server.routines["r-upper"]?["rev"] as? Int, 2)
        XCTAssertEqual(try store.routine(id: "r-upper")?.rev, 2)
        XCTAssertEqual(try store.serverRev(routineID: "r-upper"), 2)
        XCTAssertEqual(try store.outbox().count, 0)
    }

    func testSavingARoutineWithNothingChangedIsNotANewRevision() throws {
        let store = try store()
        let saved = try store.save(routine(), now: Fixture.at(1))
        try XCTAssertEqual(store.save(saved, now: Fixture.at(2)).rev, 1)
    }

    func testAChangeMadeOnTheServerArrivesHere() async throws {
        let store = try store()
        try store.save(routine(), now: Fixture.at(1))
        let server = FakeServer()
        await engine(store, server).sync()

        server.edit(routine: "r-upper", by: "cli") { $0["name"] = "Upper A" }
        let run = await engine(store, server).sync()

        XCTAssertTrue(run.programmeApplied)
        let routine = try XCTUnwrap(store.routine(id: "r-upper"))
        XCTAssertEqual(routine.name, "Upper A")
        XCTAssertEqual(routine.rev, 2)
        XCTAssertEqual(routine.updatedBy, .cli)
        XCTAssertEqual(try store.outbox().count, 0, "what the server sent is not sent back")
        // Nothing newer: the programme is not sent again.
        let again = await engine(store, server).sync()
        XCTAssertFalse(again.programmeApplied)
    }

    @MainActor
    func testANewerProgrammeLeavesARunningSessionAsItStarted() async throws {
        let store = try store()
        try store.save(routine(), now: Fixture.at(1))
        let server = FakeServer()
        let model = TrainingModel(store: store, now: { Fixture.at(2, 18) })
        model.attachSync(server)
        await model.syncNow()

        model.start(try XCTUnwrap(store.routine(id: "r-upper")))
        model.logSet()
        let plan = try XCTUnwrap(model.plan)
        let session = try XCTUnwrap(store.session(id: plan.sessionID))
        XCTAssertEqual(session.routineRev, 1)

        // The assistant rewrites the routine while the session runs.
        server.edit(routine: "r-upper") { routine in
            routine["items"] = [["exercise_id": Fixture.squat.id, "sets": [["kind": "work", "reps": 3, "weight_rule": "last"]], "rest_s": 0, "group": "", "note": ""]]
        }
        await model.syncNow()

        XCTAssertEqual(try store.routine(id: "r-upper")?.items.map(\.exerciseID), [Fixture.squat.id], "the routine is the server's now")
        XCTAssertEqual(try store.routine(id: "r-upper")?.rev, 2)
        XCTAssertEqual(model.plan?.items.map(\.exerciseID), plan.items.map(\.exerciseID), "the session keeps the plan it started with")
        XCTAssertEqual(try store.activePlan()?.items.map(\.exerciseID), [Fixture.press.id])
        XCTAssertEqual(try store.session(id: plan.sessionID)?.routineRev, 1)
        XCTAssertEqual(try store.routineRevs(id: "r-upper").map(\.rev), [1], "what it replaced is kept")
    }

    func testTheServersNothingValuesAreReadAsNone() throws {
        let data = Data("""
            {"store":"s","acked":[],"refused":[],"programme_rev":3,"server_time":"2026-03-02T18:00:00Z",
             "programme":{"rev":3,
              "exercises":[{"id":"e1","name":"Row","equipment":"lever","muscles":["back"],"kind":"weight_reps","per_side":false,
                "default_rest_s":0,"step":0,"step_unit":"","bar_weight":null,"bar_unit":"","notes":"","archived":false,"updated_at":"2026-03-01T10:00:00Z"},
               {"id":"e2","name":"Press","equipment":"barbell","muscles":[],"kind":"weight_reps","per_side":false,
                "default_rest_s":150,"step":2.5,"step_unit":"kg","bar_weight":20,"bar_unit":"kg","notes":"","archived":false,"updated_at":"2026-03-01T10:00:00Z"}],
              "routines":[{"id":"r1","name":"Pull","rev":4,"items":[{"exercise_id":"e1","sets":[{"kind":"work","reps_min":8,"reps_max":12,"weight_rule":"last"}],"rest_s":0,"group":"","note":""}],
                "note":"","archived":false,"updated_at":"2026-03-01T10:00:00Z","updated_by":"agent"}],
              "schedule":{"rotation":["r1"],"pins":{"mon":"r1"},"rev":2}}}
            """.utf8)
        let programme = try XCTUnwrap(SyncAnswer.decode(data)?.programme)
        let row = programme.exercises[0]
        XCTAssertEqual(row.equipment, .other, "a kind of equipment this version does not know")
        XCTAssertNil(row.defaultRestS)
        XCTAssertNil(row.step)
        XCTAssertNil(row.stepUnit)
        XCTAssertNil(row.barWeight)
        let press = programme.exercises[1]
        XCTAssertEqual(press.step, 2.5)
        XCTAssertEqual(press.stepUnit, .kg)
        XCTAssertEqual(press.barUnit, .kg)
        XCTAssertEqual(press.defaultRestS, 150)
        let item = programme.routines[0].items[0]
        XCTAssertNil(item.restS)
        XCTAssertNil(item.group)
        XCTAssertNil(item.note)
        XCTAssertEqual(programme.routines[0].updatedBy, .agent)
        XCTAssertEqual(programme.schedule.pins, ["mon": "r1"])
        XCTAssertNil(SyncAnswer.decode(Data("{\"error\":\"no\"}".utf8)))
    }

    // MARK: A crossed change

    /// A routine in step with the server, then changed in both places.
    private func crossed() async throws -> (TrainingStore, FakeServer) {
        let store = try store()
        try store.save(routine(), now: Fixture.at(1))
        let server = FakeServer()
        await engine(store, server).sync()
        server.edit(routine: "r-upper") { $0["name"] = "Upper (assistant)" }
        var mine = try XCTUnwrap(store.routine(id: "r-upper"))
        mine.name = "Upper (mine)"
        try store.save(mine, now: Fixture.at(2))
        await engine(store, server).sync()
        return (store, server)
    }

    func testAStaleRoutineChangeBecomesAChoiceAndNeitherCopyIsLost() async throws {
        let (store, server) = try await crossed()

        let status = try store.syncStatus()
        XCTAssertEqual(status.conflicts.count, 1)
        XCTAssertEqual(status.conflicts.first?.name, "Upper (mine)")
        XCTAssertEqual(status.conflicts.first?.serverRev, 2)
        XCTAssertEqual(status.conflicts.first?.serverBy, .agent)
        XCTAssertTrue(status.refused.isEmpty, "shown as a choice, not as a refusal")
        XCTAssertEqual(try store.routine(id: "r-upper")?.name, "Upper (mine)")
        XCTAssertEqual(server.routines["r-upper"]?["name"] as? String, "Upper (assistant)")
        // It is not sent again until the choice is made.
        let sent = server.recordsSent
        await engine(store, server).sync()
        XCTAssertEqual(server.recordsSent, sent)
    }

    func testKeepMineSendsItAgainOnTheServersRevision() async throws {
        let (store, server) = try await crossed()

        try store.resolveConflict(type: .routine, recordID: "r-upper", keepMine: true, now: Fixture.at(3))
        await engine(store, server).sync()

        let sent = try XCTUnwrap((server.requests.last?["records"] as? [[String: Any]])?.first)
        XCTAssertEqual(sent["base_rev"] as? Int, 2)
        XCTAssertEqual(server.routines["r-upper"]?["name"] as? String, "Upper (mine)")
        XCTAssertEqual(server.routines["r-upper"]?["rev"] as? Int, 3)
        XCTAssertEqual(try store.routine(id: "r-upper")?.rev, 3)
        XCTAssertTrue(try store.syncStatus().conflicts.isEmpty)
        XCTAssertEqual(try store.outbox().count, 0)
    }

    func testTakeTheServersReplacesMineAndSendsNothing() async throws {
        let (store, server) = try await crossed()
        let sent = server.recordsSent

        try store.resolveConflict(type: .routine, recordID: "r-upper", keepMine: false, now: Fixture.at(3))
        await engine(store, server).sync()

        XCTAssertEqual(try store.routine(id: "r-upper")?.name, "Upper (assistant)")
        XCTAssertEqual(try store.routine(id: "r-upper")?.rev, 2)
        XCTAssertEqual(try store.serverRev(routineID: "r-upper"), 2)
        XCTAssertEqual(server.recordsSent, sent)
        XCTAssertTrue(try store.syncStatus().conflicts.isEmpty)
        XCTAssertEqual(try store.outbox().count, 0)
    }

    // MARK: Removed sessions

    func testASessionTheServerHasIsRemovedThereToo() async throws {
        let store = try store()
        try logSession(store)
        let server = FakeServer()
        await engine(store, server).sync()
        XCTAssertEqual(server.sets.count, 3)

        try store.removeSession(id: "s-1", now: Fixture.at(3))

        XCTAssertTrue(try store.snapshot().sessions.isEmpty, "gone from every screen at once")
        XCTAssertTrue(try store.snapshot().sets.isEmpty)
        XCTAssertEqual(try store.outbox().map(\.type), [.session], "one tombstone, not one per set")
        await engine(store, server).sync()

        let sent = try XCTUnwrap((server.requests.last?["records"] as? [[String: Any]])?.first)
        XCTAssertEqual(sent["deleted"] as? Bool, true)
        XCTAssertEqual(sent["started_at"] as? String, Fixture.stamp(Fixture.at(2)))
        XCTAssertTrue(server.sessions.isEmpty)
        XCTAssertTrue(server.sets.isEmpty)
        XCTAssertNil(try store.session(id: "s-1"), "the tombstone has done its work")
        XCTAssertTrue(try store.allSets().isEmpty)
        XCTAssertEqual(try store.outbox().count, 0)
    }

    func testASessionThatNeverLeftThisDeviceIsSimplyDeleted() async throws {
        let store = try store()
        try logSession(store)
        let server = FakeServer()

        try store.removeSession(id: "s-1", now: Fixture.at(3))
        await engine(store, server).sync()

        XCTAssertNil(try store.session(id: "s-1"))
        XCTAssertTrue(server.sessions.isEmpty)
        XCTAssertTrue(server.removedSessions.isEmpty)
        XCTAssertEqual(server.recordsSent, 2, "the two exercises and nothing of the session")
    }

    func testASessionSentButNeverAnsweredIsStillRemovedOnTheServer() async throws {
        let store = try store()
        try logSession(store)
        let server = FakeServer()
        server.loseNextAnswer = true
        await engine(store, server).sync()
        XCTAssertEqual(server.sessions.count, 1)

        try store.removeSession(id: "s-1", now: Fixture.at(3))
        await engine(store, server).sync()

        XCTAssertTrue(server.sessions.isEmpty)
        XCTAssertTrue(server.sets.isEmpty)
        XCTAssertEqual(try store.outbox().count, 0)
    }

    func testAnEmptySessionAlreadySyncedIsTakenBackOnTheServer() async throws {
        let store = try store()
        try store.save(Fixture.session("s-empty", day: 2, finished: false), now: Fixture.at(2))
        let server = FakeServer()
        await engine(store, server).sync()
        XCTAssertEqual(server.sessions.count, 1)

        XCTAssertTrue(try store.discardEmptySession(id: "s-empty", now: Fixture.at(2, 19)))
        await engine(store, server).sync()

        XCTAssertTrue(server.sessions.isEmpty)
        XCTAssertEqual(server.removedSessions, ["s-empty"])
    }

    func testARecordTheServerHoldsRemovedIsDroppedHereToo() async throws {
        let store = try store()
        let sets = try logSession(store)
        let server = FakeServer()
        server.refuse = [
            "s-1": "removed: the session was removed, and a removed record stays removed",
        ]
        for set in sets { server.refuse[set.id] = "removed: the set's session was removed" }

        let run = await engine(store, server).sync()

        XCTAssertEqual(run.refused, 0, "not something to show: it is gone in both places")
        XCTAssertNil(try store.session(id: "s-1"))
        XCTAssertTrue(try store.snapshot().sets.isEmpty)
        XCTAssertTrue(try store.syncStatus().refused.isEmpty)
        XCTAssertEqual(try store.outbox().count, 0)
    }

    // MARK: History from the server

    func testAFreshPhoneTakesAllOfTheServersHistoryOnceAcrossPages() async throws {
        let store = try store()
        let server = FakeServer()
        server.importHistory(sessions: 300)
        server.historyPage = 170

        let run = await engine(store, server).sync()

        XCTAssertNil(run.failure)
        XCTAssertEqual(run.historySessions, 300)
        let snapshot = try store.snapshot()
        XCTAssertEqual(snapshot.sessions.count, 300)
        XCTAssertEqual(snapshot.sets.count, 900)
        XCTAssertEqual(server.cursors, ["", "170", "340", "510", "680", "850", "1020", "1190"], "each page asked for once")
        XCTAssertEqual(try store.outbox().count, 0, "what came from the server is not sent back")
        XCTAssertNil(try store.syncStatus().fetchingHistory)
        // As the import left them: imported, a warm-up still a warm-up, no effort.
        let first = try XCTUnwrap(snapshot.sets.first { $0.id == "imp-0-1" })
        XCTAssertEqual(first.kind, .warmup)
        XCTAssertEqual(first.device, .imported)
        XCTAssertNil(first.rpe)
        XCTAssertEqual(first.weight, 100)
        let session = try XCTUnwrap(store.session(id: "imp-0"))
        XCTAssertEqual(session.device, .imported)
        XCTAssertNil(session.routineID)
        XCTAssertNotNil(session.endedAt)
        // Nothing new: one request, the same cursor, nothing written.
        let again = await engine(store, server).sync()
        XCTAssertEqual(again.requests, 1)
        XCTAssertEqual(again.historySessions, 0)
        XCTAssertEqual(server.cursors.last, "1200")
        XCTAssertEqual(try store.snapshot().sets.count, 900)
    }

    func testAFetchCutShortGoesOnFromWhereItStopped() async throws {
        let store = try store()
        let server = FakeServer()
        server.importHistory(sessions: 40)
        server.historyPage = 40
        // The second page is asked for and the gateway is gone.
        let sync = engine(store, server)
        server.beforeAnswer = { [unowned server] in
            server.beforeAnswer = nil
            server.failures = [.unreachable("no network")]
        }

        let first = await sync.sync()
        XCTAssertNotNil(first.failure)
        XCTAssertEqual(try store.syncStatus().fetchingHistory, 10, "ten sessions so far, more to come")
        XCTAssertEqual(try store.snapshot().sessions.count, 10)

        let second = await sync.sync()

        XCTAssertNil(second.failure)
        XCTAssertEqual(server.cursors, ["", "40", "80", "120"], "from the cursor it had reached, not from the start")
        XCTAssertEqual(try store.snapshot().sessions.count, 40)
        XCTAssertEqual(try store.snapshot().sets.count, 120)
        XCTAssertNil(try store.syncStatus().fetchingHistory)
    }

    func testASessionRemovedOnTheServerAfterTheFetchGoesFromThePhone() async throws {
        let store = try store()
        let server = FakeServer()
        server.importHistory(sessions: 3)
        await engine(store, server).sync()
        XCTAssertEqual(try store.snapshot().sets.count, 9)

        // Removed on the server: the session and each of its sets come again, removed.
        for var record in server.history where record["id"] as? String == "imp-1" || record["session_id"] as? String == "imp-1" {
            record["deleted"] = true
            server.history.append(record)
        }
        // And one set of another session alone.
        var set = try XCTUnwrap(server.history.first { $0["id"] as? String == "imp-2-3" })
        set["deleted"] = true
        server.history.append(set)
        await engine(store, server).sync()

        XCTAssertNil(try store.session(id: "imp-1"))
        XCTAssertEqual(try store.snapshot().sessions.map(\.id).sorted(), ["imp-0", "imp-2"])
        XCTAssertEqual(try store.snapshot().sets.count, 5)
        XCTAssertEqual(try store.outbox().count, 0, "no tombstone goes back for it")
    }

    func testARecordWaitingToGoIsNotOverwrittenByTheServersCopy() async throws {
        let store = try store()
        let server = FakeServer()
        server.importHistory(sessions: 2)
        await engine(store, server).sync()

        // Corrected here; meanwhile the server's copy changed too.
        var mine = try XCTUnwrap(store.snapshot().sets.first { $0.id == "imp-0-2" })
        mine.reps = 7
        try store.save(mine, now: Fixture.at(3))
        var theirs = try XCTUnwrap(server.history.first { $0["id"] as? String == "imp-0-2" })
        theirs["reps"] = 3
        server.history.append(theirs)
        var note = try XCTUnwrap(server.history.first { $0["id"] as? String == "imp-1" })
        note["note"] = "from the server"
        server.history.append(note)
        server.failures = [.unreachable("no network")]
        await engine(store, server).sync()
        // The page arrives in the same answer that takes this device's copy.
        server.sessions["imp-0"] = [:]
        await engine(store, server).sync()

        XCTAssertEqual(try store.snapshot().sets.first { $0.id == "imp-0-2" }?.reps, 7, "this device's copy stands")
        XCTAssertEqual(server.sets["imp-0-2"]?["reps"] as? Int, 7, "and it is what the server now has")
        XCTAssertEqual(try store.session(id: "imp-1")?.note, "from the server", "what was not waiting is taken")
        XCTAssertEqual(try store.outbox().count, 0)
    }

    @MainActor
    func testTheRunningSessionIsLeftAloneByAFetch() async throws {
        let store = try store()
        try store.save(routine(), now: Fixture.at(1))
        let server = FakeServer()
        let model = TrainingModel(store: store, now: { Fixture.at(2, 18) })
        model.attachSync(server)
        await model.syncNow()
        model.start(try XCTUnwrap(store.routine(id: "r-upper")))
        model.logSet()
        let plan = try XCTUnwrap(model.plan)
        let logged = try XCTUnwrap(store.snapshot().sets.first)
        await model.syncNow()

        // Another device's word about the same session and set, and its removal.
        server.history = [
            ["type": "session", "id": plan.sessionID, "started_at": "2026-03-02T18:00:00-08:00", "note": "elsewhere", "deleted": true],
            ["type": "set", "id": logged.id, "session_id": plan.sessionID, "exercise_id": logged.exerciseID, "ord": 1, "reps": 1],
        ]
        await model.syncNow()

        XCTAssertEqual(model.plan?.sessionID, plan.sessionID)
        XCTAssertEqual(try store.session(id: plan.sessionID)?.note, "")
        XCTAssertEqual(try store.snapshot().sets.first?.reps, logged.reps)
    }

    func testTheLineSaysHowFarAFetchHasGot() {
        let status = SyncStatus(lastSyncedAt: Fixture.at(2, 20), fetchingHistory: 120)
        let now = Fixture.at(2, 20, 0)
        XCTAssertEqual(
            SyncLine(status: status, isDemo: false, canSync: true, isSyncing: true, waiting: 0, now: now).text,
            "Fetching history, 120 sessions. Last synced just now.")
        // Not while nothing is running: a fetch cut short says so when it goes on.
        XCTAssertEqual(
            SyncLine(status: status, isDemo: false, canSync: true, isSyncing: false, waiting: 0, now: now).text,
            "Last synced just now.")
    }

    func testFiguresFollowTheFetchedHistory() async throws {
        let store = try store()
        let server = FakeServer()
        server.importHistory(sessions: 5)

        await engine(store, server).sync()

        // What Start fills a set in with: the last time this was lifted.
        let last = Programme.lastSets(exerciseID: Fixture.squat.id, in: try store.snapshot())
        XCTAssertEqual(last.filter { $0.kind == .work }.map(\.weight), [105, 110])
    }

    func testAnInstallSyncsUnderANameOfItsOwn() async throws {
        let store = try store()
        let server = FakeServer()
        await TrainingSync(store: store, transport: server, autoRetry: false).sync()
        await TrainingSync(store: store, transport: server, autoRetry: false).sync()
        let names = server.requests.compactMap { $0["device"] as? String }
        XCTAssertEqual(Set(names).count, 1, "the same name every time")
        XCTAssertTrue(names[0].hasPrefix("phone-"))
        XCTAssertEqual(names[0].count, 14)
        // Another install is another name.
        let other = try TrainingStore()
        XCTAssertNotEqual(try other.syncDeviceName(), names[0])
    }

    // MARK: Another store

    func testADifferentStoreAtTheSameAddressIsSentEverything() async throws {
        let store = try store()
        try store.save(routine(), now: Fixture.at(1))
        try logSession(store)
        let server = FakeServer()
        await engine(store, server).sync()

        let fresh = FakeServer()
        fresh.storeID = "store-2"
        let run = await engine(store, fresh).sync()

        XCTAssertNil(run.failure)
        XCTAssertEqual(fresh.sets.count, 3)
        XCTAssertEqual(fresh.sessions.count, 1)
        XCTAssertEqual(fresh.routines.count, 1)
        XCTAssertEqual(fresh.exercises.count, 2)
        XCTAssertEqual(try store.outbox().count, 0)
        XCTAssertEqual(try store.serverRev(routineID: "r-upper"), 1)
    }

    // MARK: What is sent

    func testRecordsGoInTheServersShape() async throws {
        let store = try store(with: [Fixture.squat])
        try store.save(routine(exercises: [Fixture.squat]), now: Fixture.at(1))
        try store.save(Schedule(rotation: ["r-upper"], pins: ["mon": "r-upper"]), now: Fixture.at(1))
        try logSession(store, sets: 1)
        let server = FakeServer()
        await engine(store, server).sync()

        let request = try XCTUnwrap(server.requests.first)
        XCTAssertEqual(request["device"] as? String, "phone")
        XCTAssertEqual((request["have"] as? [String: Any])?["programme_rev"] as? Int, 0)
        let records = try XCTUnwrap(request["records"] as? [[String: Any]])
        XCTAssertEqual(records.compactMap { $0["type"] as? String }, ["exercise", "routine", "schedule", "session", "set"])
        let exercise = records[0]
        XCTAssertEqual(exercise["step"] as? Double, 5)
        XCTAssertEqual(exercise["step_unit"] as? String, "lb")
        XCTAssertEqual(exercise["bar_unit"] as? String, "lb")
        let schedule = records[2]
        XCTAssertEqual(schedule["id"] as? String, "schedule")
        XCTAssertEqual(schedule["base_rev"] as? Int, 0)
        XCTAssertEqual(schedule["pins"] as? [String: String], ["mon": "r-upper"])
        XCTAssertEqual(records[3]["deleted"] as? Bool, false)
        XCTAssertEqual(records[4]["session_id"] as? String, "s-1")
        // The second request names the programme this device now holds.
        await engine(store, server).sync()
        XCTAssertEqual((server.requests.last?["have"] as? [String: Any])?["programme_rev"] as? Int, server.programmeRev)
    }

    // MARK: The pane

    @MainActor
    func testThePaneSaysOnlyWhatIsSo() async throws {
        let store = try store()
        try logSession(store)
        let server = FakeServer()
        let model = TrainingModel(store: store, now: { Fixture.at(2, 20) })
        let now = Fixture.at(2, 20, 30)

        XCTAssertEqual(SyncLine(model: model, now: now).text, "On this device only. 6 records not sent.")
        model.attachSync(server)
        XCTAssertEqual(SyncLine(model: model, now: now).text, "6 records waiting. Not synced yet.")

        server.failures = [.unreachable("no network")]
        await model.syncNow()
        XCTAssertEqual(
            SyncLine(model: model, now: now).text, "6 records waiting. The gateway could not be reached: no network.")

        server.refuse = ["s-1-set-3": "reps must be 0-1000"]
        await model.syncNow()
        XCTAssertEqual(SyncLine(model: model, now: now).text, "1 record refused. Last synced 30 min ago.")

        server.refuse = [:]
        await model.syncNow(byHand: true)
        XCTAssertEqual(SyncLine(model: model, now: now).text, "Last synced 30 min ago.")

        var settings = model.settings
        settings.syncEnabled = false
        model.save(settings)
        XCTAssertEqual(SyncLine(model: model, now: now).text, "Sync is off in Config.")
    }

    @MainActor
    func testRemovingASessionInThePaneTakesItFromHistory() async throws {
        let store = try store()
        try logSession(store)
        let server = FakeServer()
        let model = TrainingModel(store: store, now: { Fixture.at(3) })
        model.attachSync(server)
        await model.syncNow()
        model.open(.history)
        model.open(.sessionDetail(sessionID: "s-1"))

        model.removeSession("s-1")
        await model.syncNow()

        XCTAssertEqual(model.path, [.history])
        XCTAssertTrue(model.snapshot.finished.isEmpty)
        XCTAssertTrue(server.sessions.isEmpty)
    }
}

/// The store's third migration: units for a step and a bar, weekday pins
/// by name.
final class SyncMigrationTests: XCTestCase {
    func testAnOlderStoreGainsUnitsAndNamedPins() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("training-\(UUID().uuidString).sqlite")
        defer { for suffix in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path + suffix) } }
        do {
            let old = try DatabaseQueue(path: url.path)
            try TrainingStore.migrator.migrate(old, upTo: "2 active session")
            try old.write { db in
                try db.execute(sql: """
                    INSERT INTO exercises (id, name, step, bar_weight, updated_at) VALUES ('e-kg', 'Deadlift', 2.5, 20, '2026-03-01T10:00:00+00:00');
                    INSERT INTO exercises (id, name, step, updated_at) VALUES ('e-new', 'Curl', 2.5, '2026-03-01T10:00:00+00:00');
                    INSERT INTO exercises (id, name, updated_at) VALUES ('e-none', 'Plank', '2026-03-01T10:00:00+00:00');
                    INSERT INTO sessions (id, started_at) VALUES ('s1', '2026-03-02T18:00:00+00:00');
                    INSERT INTO sets (id, session_id, exercise_id, ord, weight, unit, reps, done_at)
                        VALUES ('a', 's1', 'e-kg', 1, 100, 'lb', 5, '2026-03-01T18:00:00+00:00'),
                               ('b', 's1', 'e-kg', 2, 60, 'kg', 5, '2026-03-02T18:05:00+00:00');
                    INSERT INTO schedule (id, rotation, pins, rev) VALUES (1, '["r1","r2"]', '{"1":"r1","4":"r2","9":"r2"}', 3);
                    INSERT INTO outbox (type, record_id, queued_at) VALUES ('set', 'a', '2026-03-02T18:00:00+00:00');
                    """)
            }
        }

        let store = try TrainingStore(url: url)

        XCTAssertEqual(try store.appliedMigrations(), ["1 records", "2 active session", "3 sync", "4 trainers"])
        let deadlift = try XCTUnwrap(store.exercise(id: "e-kg"))
        XCTAssertEqual(deadlift.stepUnit, .kg, "the unit it was last logged in")
        XCTAssertEqual(deadlift.barUnit, .kg)
        let curl = try XCTUnwrap(store.exercise(id: "e-new"))
        XCTAssertEqual(curl.stepUnit, .lb, "never logged: the unit new exercises start in")
        XCTAssertNil(curl.barUnit)
        XCTAssertNil(try store.exercise(id: "e-none")?.stepUnit)
        let schedule = try store.snapshot().schedule
        XCTAssertEqual(schedule.pins, ["mon": "r1", "thu": "r2"])
        XCTAssertEqual(schedule.rotation, ["r1", "r2"])
        XCTAssertEqual(schedule.rev, 3)
        // What was waiting still waits, and nothing is refused.
        XCTAssertEqual(try store.outbox().map(\.recordID), ["a"])
        XCTAssertNil(try store.outbox().first?.refused)
        XCTAssertEqual(try store.snapshot().sessions.count, 1)
    }

    func testAStepIsReadInItsOwnUnit() throws {
        let store = try TrainingStore()
        try store.save(Exercise(id: "e", name: "Row", step: 2.5, stepUnit: .kg, barWeight: 20, barUnit: .kg))
        let row = try XCTUnwrap(store.exercise(id: "e"))
        XCTAssertEqual(row.step(in: .kg), 2.5)
        XCTAssertEqual(row.step(in: .lb), 5, "not 2.5 kg written as pounds, and not 5.51")
        XCTAssertEqual(row.bar(in: .kg), 20)
        XCTAssertEqual(row.bar(in: .lb), 45)
    }

    func testAStepSavedWithNoUnitTakesTheUnitNewExercisesStartIn() throws {
        let store = try TrainingStore()
        try store.save(TrainingSettings(units: .kg))
        try store.save(Exercise(id: "e", name: "Row", step: 1.25))
        XCTAssertEqual(try store.exercise(id: "e")?.stepUnit, .kg)
        // Cleared with the step.
        var row = try XCTUnwrap(store.exercise(id: "e"))
        row.step = nil
        try store.save(row)
        XCTAssertNil(try store.exercise(id: "e")?.stepUnit)
    }

    func testPinsAreKeyedByWeekdayName() throws {
        let store = try TrainingStore()
        try store.save(Schedule(rotation: [], pins: ["2": "r1", "sun": "r2", "x": "r3"]))
        XCTAssertEqual(try store.snapshot().schedule.pins, ["tue": "r1", "sun": "r2"])
    }
}

/// A server whose requests fail when the task they run in is cancelled,
/// as a URLSession request does.
final class CancellableServer: SyncTransport, @unchecked Sendable {
    private let inner = FakeServer()
    var failures: [SyncTransportError] {
        get { inner.failures }
        set { inner.failures = newValue }
    }

    func post(_ body: Data) async throws -> Data {
        try await Task.sleep(nanoseconds: 1_000_000)
        if Task.isCancelled { throw SyncTransportError.unreachable("cancelled") }
        return try await inner.post(body)
    }
}
