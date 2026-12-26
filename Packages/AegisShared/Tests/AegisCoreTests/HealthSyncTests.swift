import XCTest
@testable import AegisCore

// Health sync: batches built from invented readings, anchors that move
// only after the server's acknowledgement, a locked phone, a changed
// store, and a category the server stopped taking. Every figure here is
// made up.

private let zone = TimeZone(secondsFromGMT: -8 * 3600)!

private var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    return calendar
}

/// A local wall-clock time on 2026-01-`day`.
private func local(_ day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 1, year: Int = 2026) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
}

private let noon = local(6, 14, 10)

private func FakeSource() -> HealthMemorySource { HealthMemorySource(calendar: calendar) }
private typealias FakeSourceType = HealthMemorySource

/// A gateway that keeps what was posted and answers as told.
private final class FakeUploader: HealthUploader, @unchecked Sendable {
    private let lock = NSLock()
    var bodies: [[String: Any]] = []
    var failures: [HealthUploadError] = []
    var ack = HealthAck(store: "store-a", categories: Dictionary(uniqueKeysWithValues: HealthCategory.allCases.map { ($0.rawValue, true) }))
    /// The answer to the nth upload from now, where it differs.
    var next: [HealthAck] = []

    func upload(_ body: Data) async throws -> HealthReceipt {
        try lock.withLock {
            if !failures.isEmpty { throw failures.removeFirst() }
            let object = try JSONSerialization.jsonObject(with: body) as? [String: Any] ?? [:]
            bodies.append(object)
            let answer = next.isEmpty ? ack : next.removeFirst()
            return HealthReceipt(ack: answer, connectSeconds: 0.5, uploadSeconds: 0.25)
        }
    }

    func records(_ list: String) -> [[String: Any]] {
        bodies.flatMap { $0[list] as? [[String: Any]] ?? [] }
    }
}

final class HealthSyncTests: XCTestCase {
    private func engine(
        _ source: FakeSourceType, _ uploader: FakeUploader, _ store: HealthStateMemory,
        categories: [HealthCategory] = HealthCategory.allCases, history: HealthHistory = .month,
        pauses: PauseLog = PauseLog()
    ) async -> HealthSyncEngine {
        let engine = HealthSyncEngine(
            source: source, uploader: uploader, store: store, calendar: calendar,
            now: { noon }, pause: { pauses.add($0) })
        await engine.setEnabled(true)
        for category in categories { await engine.setCategory(category, on: true) }
        await engine.setHistory(history)
        return engine
    }

    final class PauseLog: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var waits: [Double] = []
        func add(_ seconds: Double) { lock.withLock { waits.append(seconds) } }
    }

    // MARK: The wire format

    func testStampsCarryThePhonesOffset() {
        let date = Date(timeIntervalSince1970: 1_767_718_800) // 2026-01-06T17:00:00Z
        XCTAssertEqual(HealthStamp.string(date, offsetSeconds: -8 * 3600), "2026-01-06T09:00:00-08:00")
        XCTAssertEqual(HealthStamp.string(date, offsetSeconds: 5 * 3600 + 1800), "2026-01-06T22:30:00+05:30")
        XCTAssertEqual(HealthStamp.string(date, offsetSeconds: 0), "2026-01-06T17:00:00+00:00")
        XCTAssertEqual(HealthStamp.day(date, offsetSeconds: 9 * 3600), "2026-01-07")
    }

    func testEveryCatalogTypeHasItsOwnNameAndACategory() {
        XCTAssertEqual(Set(HealthCatalog.types.map(\.name)).count, HealthCatalog.types.count)
        for category in HealthCategory.allCases {
            XCTAssertFalse(HealthCatalog.types(in: category).isEmpty, category.rawValue)
        }
        XCTAssertEqual(HealthCatalog.type(named: "sleep")?.immediate, true)
        XCTAssertEqual(HealthCatalog.type(named: "steps")?.immediate, false)
    }

    func testAnEmptyBatchLeavesItsListsOut() throws {
        let batch = HealthBatch(batchID: "b-1", localeUnits: "metric")
        let object = try JSONSerialization.jsonObject(with: batch.encoded()) as? [String: Any]
        XCTAssertEqual(object?.keys.sorted(), ["batch_id", "device", "locale_units", "v"])
        XCTAssertEqual(object?["v"] as? Int, 1)
    }

    func testABatchIsCutToFit() throws {
        var batch = HealthBatch(localeUnits: "us")
        for hour in 0..<600 {
            batch.hourly.append(HealthBatch.Hourly(
                type: "steps", start: HealthStamp.string(local(1, 0).addingTimeInterval(Double(hour) * 3600), offsetSeconds: -28_800),
                offsetMin: -480, sum: Double(hour)))
        }
        let pieces = try batch.split(maxBytes: 8_000)
        XCTAssertGreaterThan(pieces.count, 1)
        for piece in pieces { XCTAssertLessThanOrEqual(try piece.encoded().count, 8_000) }
        XCTAssertEqual(pieces.map(\.hourly.count).reduce(0, +), 600)
        XCTAssertEqual(Set(pieces.map(\.batchID)).count, pieces.count)
        // In order: the first piece holds the first records.
        XCTAssertEqual(pieces.first?.hourly.first?.sum, 0)
    }

    func testTheAckIsReadEvenWithFieldsMissing() throws {
        let ack = try JSONDecoder().decode(HealthAck.self, from: Data(#"{"store":"s1","accepted":3}"#.utf8))
        XCTAssertEqual(ack, HealthAck(store: "s1", accepted: 3))
    }

    // MARK: Building a batch from readings

    func testReadingsBecomeHourlyAndDailyFiguresAndSamples() async throws {
        let source = FakeSource(), uploader = FakeUploader(), store = HealthStateMemory()
        source.add("steps", local(6, 9, 5), local(6, 9, 20), value: 500)
        source.add("steps", local(6, 9, 40), local(6, 9, 50), value: 312)
        source.add("steps", local(6, 10, 15), local(6, 10, 30), value: 940)
        source.add("heart_rate", local(6, 9, 10), value: 61)
        source.add("heart_rate", local(6, 9, 30), value: 71)
        source.add("heart_rate", local(6, 9, 50), value: 121)
        source.add("resting_hr", local(6, 6, 40), value: 55)
        source.add("weight", local(6, 7, 5), value: 70.4, source: "other")
        source.add("sleep", local(5, 23, 10), local(6, 1, 0), stage: "core", source: "watch")
        source.addWorkout("outdoor_run", local(5, 17, 0), minutes: 30, energy: 300)
        source.ringDays = [HealthBatch.Rings(day: "2026-01-06", move: 210, moveGoal: 500, exercise: 12, exerciseGoal: 30, stand: 5, standGoal: 12)]

        let engine = await engine(source, uploader, store)
        let status = await engine.sync(HealthSyncOptions(backfill: true))

        XCTAssertNil(status.state.lastError)
        let first = try XCTUnwrap(uploader.bodies.first)
        XCTAssertEqual(first["v"] as? Int, 1)
        XCTAssertEqual(first["locale_units"] as? String, "us")
        XCTAssertEqual(first["device"] as? String, "iPhone")

        let hourly = uploader.records("hourly")
        let nine = try XCTUnwrap(hourly.first { $0["type"] as? String == "steps" && $0["start"] as? String == "2026-01-06T09:00:00-08:00" })
        XCTAssertEqual(nine["sum"] as? Double, 812)
        XCTAssertEqual(nine["offset_min"] as? Int, -480)
        let pulse = try XCTUnwrap(hourly.first { $0["type"] as? String == "heart_rate" })
        XCTAssertEqual(pulse["min"] as? Double, 61)
        XCTAssertEqual(pulse["max"] as? Double, 121)
        XCTAssertEqual(pulse["avg"] as? Double, 84.333)
        XCTAssertNil(pulse["sum"])
        // A type kept as one average a day has no hourly figures.
        XCTAssertFalse(hourly.contains { $0["type"] as? String == "resting_hr" })

        let daily = uploader.records("daily")
        let steps = try XCTUnwrap(daily.first { $0["type"] as? String == "steps" && $0["day"] as? String == "2026-01-06" })
        XCTAssertEqual(steps["sum"] as? Double, 1752)
        XCTAssertEqual(steps["at"] as? String, "2026-01-06T10:30:00-08:00")
        let resting = try XCTUnwrap(daily.first { $0["type"] as? String == "resting_hr" })
        XCTAssertEqual(resting["avg"] as? Double, 55)
        XCTAssertNil(resting["min"])

        let samples = uploader.records("samples")
        let weight = try XCTUnwrap(samples.first { $0["type"] as? String == "weight" })
        XCTAssertEqual(weight["value"] as? Double, 70.4)
        XCTAssertEqual(weight["source"] as? String, "other")
        XCTAssertEqual(weight["start"] as? String, "2026-01-06T07:05:00-08:00")
        let sleep = try XCTUnwrap(samples.first { $0["type"] as? String == "sleep" })
        XCTAssertEqual(sleep["stage"] as? String, "core")
        XCTAssertEqual(sleep["end"] as? String, "2026-01-06T01:00:00-08:00")
        XCTAssertNil(sleep["value"])

        let workout = try XCTUnwrap(uploader.records("workouts").first)
        XCTAssertEqual(workout["activity"] as? String, "outdoor_run")
        XCTAssertEqual(workout["duration_s"] as? Double, 1800)
        XCTAssertEqual(workout["energy_kcal"] as? Double, 300)
        XCTAssertEqual(uploader.records("rings").first?["move_goal"] as? Double, 500)

        // What the screen shows: when, how many, how long. No reading.
        XCTAssertEqual(status.state.lastSeen["steps"], local(6, 10, 30))
        XCTAssertEqual(status.state.lastSeen["sleep"], local(6, 1, 0))
        XCTAssertNil(status.state.lastSeen["hrv_sdnn"])
        XCTAssertEqual(status.state.lastUpload?.connectSeconds, 0.5 * Double(uploader.bodies.count))
        XCTAssertGreaterThan(status.state.lastUpload?.records ?? 0, 0)
        XCTAssertEqual(status.state.storeID, "store-a")
    }

    // MARK: Anchors

    func testAnAnchorMovesOnlyAfterTheServerAcknowledged() async throws {
        let source = FakeSource(), uploader = FakeUploader(), store = HealthStateMemory()
        source.add("steps", local(6, 9), value: 400)
        let engine = await engine(source, uploader, store, categories: [.activity])

        uploader.failures = [.unreachable("timed out")]
        var status = await engine.sync()
        XCTAssertTrue(status.state.anchors.isEmpty)
        XCTAssertTrue(store.load().anchors.isEmpty)
        XCTAssertEqual(status.state.lastError, HealthUploadError.unreachable("timed out").message)
        XCTAssertNil(status.state.lastUpload)
        XCTAssertEqual(status.waiting, 6)

        // The same readings go again, and now the anchor is kept.
        status = await engine.sync(HealthSyncOptions(backfill: true))
        XCTAssertNil(status.state.lastError)
        XCTAssertEqual(uploader.records("daily").first { $0["type"] as? String == "steps" }?["sum"] as? Double, 400)
        XCTAssertNotNil(store.load().anchors["steps"])
        XCTAssertEqual(status.waiting, 0)

        // Nothing new: nothing is posted.
        let posted = uploader.bodies.count
        status = await engine.sync(HealthSyncOptions(backfill: true))
        XCTAssertEqual(uploader.bodies.count, posted)

        // A new reading: only its day is totalled again.
        source.add("steps", local(6, 11), value: 100)
        status = await engine.sync()
        XCTAssertEqual(uploader.bodies.count, posted + 1)
        let last = try XCTUnwrap(uploader.bodies.last)
        let days = (last["daily"] as? [[String: Any]] ?? []).filter { $0["type"] as? String == "steps" }
        XCTAssertEqual(days.count, 1)
        XCTAssertEqual(days.first?["sum"] as? Double, 500)
    }

    func testARefusedBatchIsNotAcknowledged() async {
        let source = FakeSource(), uploader = FakeUploader(), store = HealthStateMemory()
        source.add("steps", local(6, 9), value: 400)
        let engine = await engine(source, uploader, store, categories: [.activity])
        uploader.failures = [.refused("daily[0]: steps needs a sum of zero or more")]
        let status = await engine.sync()
        XCTAssertTrue(status.state.anchors.isEmpty)
        XCTAssertTrue(status.state.lastError?.contains("refused") ?? false)
    }

    func testABusyGatewayIsWaitedForOnce() async {
        let source = FakeSource(), uploader = FakeUploader(), store = HealthStateMemory()
        source.add("steps", local(6, 9), value: 400)
        let pauses = PauseLog()
        let engine = await engine(source, uploader, store, categories: [.activity], pauses: pauses)
        uploader.failures = [.busy(retryAfter: 2)]
        let status = await engine.sync()
        XCTAssertEqual(pauses.waits, [2])
        XCTAssertNil(status.state.lastError)
        XCTAssertNotNil(status.state.anchors["steps"])
    }

    func testADeletedReadingClearsItsHour() async throws {
        let source = FakeSource(), uploader = FakeUploader(), store = HealthStateMemory()
        let gone = source.add("steps", local(6, 9), value: 400)
        source.add("steps", local(6, 10), value: 100)
        let engine = await engine(source, uploader, store, categories: [.activity])
        await engine.sync()

        source.delete(gone)
        await engine.sync()
        let last = try XCTUnwrap(uploader.bodies.last)
        let hours = last["hourly"] as? [[String: Any]] ?? []
        let nine = try XCTUnwrap(hours.first { $0["start"] as? String == "2026-01-06T09:00:00-08:00" })
        XCTAssertEqual(nine["clear"] as? Bool, true)
        XCTAssertNil(nine["sum"])
        let ten = try XCTUnwrap(hours.first { $0["start"] as? String == "2026-01-06T10:00:00-08:00" })
        XCTAssertEqual(ten["sum"] as? Double, 100)
        // The day's total is sent again, and an empty day is cleared.
        let days = last["daily"] as? [[String: Any]] ?? []
        XCTAssertEqual(days.first { $0["day"] as? String == "2026-01-06" }?["sum"] as? Double, 100)
        XCTAssertEqual(days.first { $0["day"] as? String == "2026-01-03" }?["clear"] as? Bool, true)
    }

    func testADeletedSampleIsSentAsDeleted() async throws {
        let source = FakeSource(), uploader = FakeUploader(), store = HealthStateMemory()
        let id = source.add("weight", local(6, 7), value: 70.4)
        let engine = await engine(source, uploader, store, categories: [.body])
        await engine.sync(HealthSyncOptions(backfill: true))
        source.delete(id)
        await engine.sync()
        XCTAssertEqual(uploader.bodies.last?["deleted"] as? [String], [id])
    }

    // MARK: A locked phone

    func testALockedTypeWaitsAndIsReadAfterUnlock() async {
        let source = FakeSource(), uploader = FakeUploader(), store = HealthStateMemory()
        source.add("steps", local(6, 9), value: 400)
        source.add("heart_rate", local(6, 9), value: 64)
        source.locked = ["heart_rate", "resting_hr"]
        let engine = await engine(source, uploader, store, categories: [.activity, .heart])

        var status = await engine.sync(HealthSyncOptions(background: true))
        XCTAssertEqual(status.state.pending, ["heart_rate", "resting_hr"])
        XCTAssertNil(status.state.anchors["heart_rate"])
        XCTAssertNotNil(status.state.anchors["steps"])
        XCTAssertFalse(uploader.records("daily").contains { $0["type"] as? String == "heart_rate" })
        XCTAssertEqual(status.state.lastUpload?.background, true)

        source.locked = []
        source.asked = []
        status = await engine.retryPending()
        XCTAssertEqual(Set(source.asked), ["heart_rate", "resting_hr"])
        XCTAssertTrue(status.state.pending.isEmpty)
        XCTAssertNotNil(status.state.anchors["heart_rate"])
        XCTAssertTrue(uploader.records("daily").contains { $0["type"] as? String == "heart_rate" })
    }

    // MARK: What the server says about itself

    func testAChangedStoreDropsTheAnchorsAndSendsEverythingAgain() async {
        let source = FakeSource(), uploader = FakeUploader(), store = HealthStateMemory()
        source.add("steps", local(6, 9), value: 400)
        source.add("weight", local(6, 7), value: 70.4)
        let engine = await engine(source, uploader, store, categories: [.activity, .body])
        await engine.sync(HealthSyncOptions(backfill: true))
        XCTAssertEqual(store.load().storeID, "store-a")
        let before = uploader.bodies.count

        // The store was deleted and made again: its next answer has
        // another id, and the weight sent before is not in it.
        uploader.ack.store = "store-b"
        source.add("steps", local(6, 11), value: 100)
        let status = await engine.sync(HealthSyncOptions(backfill: true))
        XCTAssertEqual(status.state.storeID, "store-b")
        let after = Array(uploader.bodies[before...])
        XCTAssertGreaterThanOrEqual(after.count, 2)
        let weights = after.flatMap { $0["samples"] as? [[String: Any]] ?? [] }.filter { $0["type"] as? String == "weight" }
        XCTAssertEqual(weights.count, 1)
        XCTAssertNotNil(status.state.anchors["weight"])
        XCTAssertNil(status.state.lastError)
    }

    /// The iPhone's totals carry no "newest reading" time: today's figure
    /// is stamped with the newest reading the run saw, on the first sync
    /// and on a later one.
    func testTodaysFigureIsStampedWithTheNewestReadingSeen() async {
        let source = FakeSource(), uploader = FakeUploader(), store = HealthStateMemory()
        source.reportsLatest = false
        source.add("steps", local(6, 9), value: 400)
        let engine = await engine(source, uploader, store, categories: [.activity])
        _ = await engine.sync(HealthSyncOptions(backfill: true))
        func stamp() -> String? {
            uploader.bodies.last.flatMap { ($0["daily"] as? [[String: Any]])?.last { $0["type"] as? String == "steps" } }?["at"] as? String
        }
        let first = stamp()
        XCTAssertNotNil(first)
        XCTAssertTrue(first?.contains("T09:") ?? false, first ?? "nil")

        source.add("steps", local(6, 11), value: 100)
        _ = await engine.sync(HealthSyncOptions(backfill: true))
        XCTAssertTrue(stamp()?.contains("T11:") ?? false, stamp() ?? "nil")
    }

    /// iOS answers a type it was not allowed to read with "nothing", so an
    /// empty first read keeps no anchor: one would hide the history once
    /// reading is allowed.
    func testAnEmptyFirstReadKeepsNoAnchor() async {
        let source = FakeSource(), uploader = FakeUploader(), store = HealthStateMemory()
        source.add("steps", local(6, 9), value: 400)
        let engine = await engine(source, uploader, store, categories: [.activity, .body])
        var status = await engine.sync(HealthSyncOptions(backfill: true))
        XCTAssertNil(status.state.anchors["weight"])
        XCTAssertNotNil(status.state.anchors["steps"])

        source.add("weight", local(6, 7), value: 70.4)
        let before = uploader.bodies.count
        status = await engine.sync(HealthSyncOptions(backfill: true))
        XCTAssertNotNil(status.state.anchors["weight"])
        XCTAssertNotNil(status.state.lastSeen["weight"])
        func weights(_ bodies: ArraySlice<[String: Any]>) -> Int {
            bodies.flatMap { $0["samples"] as? [[String: Any]] ?? [] }.filter { $0["type"] as? String == "weight" }.count
        }
        XCTAssertEqual(weights(uploader.bodies[before...]), 1)

        // Once seen, the anchor is used: nothing is sent twice.
        let after = uploader.bodies.count
        _ = await engine.sync(HealthSyncOptions(backfill: true))
        XCTAssertEqual(weights(uploader.bodies[after...]), 0)
    }

    func testAWipedCategoryIsSentAgain() async {
        let source = FakeSource(), uploader = FakeUploader(), store = HealthStateMemory()
        source.add("weight", local(6, 7), value: 70.4)
        source.add("steps", local(6, 9), value: 400)
        uploader.ack.epochs = ["body": 1, "activity": 1]
        let engine = await engine(source, uploader, store, categories: [.activity, .body])
        await engine.sync(HealthSyncOptions(backfill: true))
        let before = uploader.bodies.count

        uploader.ack.epochs = ["body": 2, "activity": 1]
        await engine.sync(HealthSyncOptions(backfill: true, manual: true))
        let after = Array(uploader.bodies[before...])
        let samples = after.flatMap { $0["samples"] as? [[String: Any]] ?? [] }
        XCTAssertEqual(samples.filter { $0["type"] as? String == "weight" }.count, 1)
        // Activity was not wiped: its figures are not sent again.
        XCTAssertTrue(after.flatMap { $0["daily"] as? [[String: Any]] ?? [] }.isEmpty)
        XCTAssertEqual(store.load().epochs["body"], 2)
    }

    func testACategoryTheServerStoppedTakingIsNoLongerRead() async {
        let source = FakeSource(), uploader = FakeUploader(), store = HealthStateMemory()
        source.add("steps", local(6, 9), value: 400)
        source.add("sleep", local(5, 23), local(6, 1), stage: "core", source: "watch")
        uploader.ack.categories["sleep"] = false
        let engine = await engine(source, uploader, store, categories: [.activity, .sleep])

        var status = await engine.sync(HealthSyncOptions(backfill: true))
        XCTAssertEqual(status.state.serverOff, ["sleep"])
        XCTAssertEqual(status.state.activeCategories, [.activity])

        source.asked = []
        source.add("sleep", local(6, 13), local(6, 13, 30), stage: "core", source: "watch")
        source.add("steps", local(6, 12), value: 50)
        let before = uploader.bodies.count
        status = await engine.sync(HealthSyncOptions(background: true))
        XCTAssertFalse(source.asked.contains("sleep"))
        XCTAssertTrue(Array(uploader.bodies[before...]).flatMap { $0["samples"] as? [[String: Any]] ?? [] }.isEmpty)

        // Taken again: the nights are read from the start.
        uploader.ack.categories["sleep"] = true
        status = await engine.sync(HealthSyncOptions(backfill: true))
        XCTAssertTrue(status.state.serverOff.isEmpty)
        let nights = Array(uploader.bodies[before...]).flatMap { $0["samples"] as? [[String: Any]] ?? [] }
        XCTAssertEqual(nights.filter { $0["type"] as? String == "sleep" }.count, 2)
    }

    // MARK: History

    func testHistoryGoesNewestFirstAndOnlyWhenAllowed() async throws {
        let source = FakeSource(), uploader = FakeUploader(), store = HealthStateMemory()
        source.add("steps", local(6, 9), value: 400)
        source.add("steps", local(20, 9, month: 12, year: 2025), value: 300)
        source.add("steps", local(2, 9, month: 3, year: 2025), value: 200)
        let engine = await engine(source, uploader, store, categories: [.activity], history: .year)

        // Woken in the background, not charging: today only.
        var status = await engine.sync(HealthSyncOptions(background: true))
        XCTAssertEqual(uploader.records("daily").compactMap { $0["day"] as? String }, ["2026-01-06"])
        XCTAssertEqual(status.state.backfill["steps"], local(5, 0))
        XCTAssertEqual(status.waiting, 6)

        // In front: the rest, the nearer stretch before the farther one.
        status = await engine.sync(HealthSyncOptions(backfill: true))
        XCTAssertEqual(uploader.records("daily").compactMap { $0["day"] as? String }, ["2026-01-06", "2025-12-20", "2025-03-02"])
        XCTAssertEqual(status.state.backfill["steps"], local(6, 0, year: 2025))
        XCTAssertEqual(status.waiting, 0)
        // Hours are sent for the last 400 days: both older days have one.
        XCTAssertEqual(uploader.records("hourly").count, 3)

        let posted = uploader.bodies.count
        await engine.sync(HealthSyncOptions(backfill: true))
        XCTAssertEqual(uploader.bodies.count, posted)
    }

    func testHistoryStopsAtTheDeadlineAndResumes() async {
        let source = FakeSource(), uploader = FakeUploader(), store = HealthStateMemory()
        source.add("steps", local(6, 9), value: 400)
        source.add("steps", local(2, 9, month: 3, year: 2025), value: 200)
        let engine = await engine(source, uploader, store, categories: [.activity], history: .year)

        var status = await engine.sync(HealthSyncOptions(backfill: true, deadline: noon))
        XCTAssertEqual(status.state.backfill["steps"], local(5, 0))
        status = await engine.sync(HealthSyncOptions(backfill: true))
        XCTAssertEqual(status.state.backfill["steps"], local(6, 0, year: 2025))
        XCTAssertTrue(uploader.records("daily").contains { $0["day"] as? String == "2025-03-02" })
    }

    func testNothingIsReadWhileSwitchedOff() async {
        let source = FakeSource(), uploader = FakeUploader(), store = HealthStateMemory()
        source.add("steps", local(6, 9), value: 400)
        let engine = await engine(source, uploader, store, categories: [.activity])
        await engine.setEnabled(false)
        await engine.sync(HealthSyncOptions(backfill: true, manual: true))
        XCTAssertTrue(source.asked.isEmpty)
        XCTAssertTrue(uploader.bodies.isEmpty)
    }

    func testUploadNowAsksTheServerEvenWithNothingNew() async {
        let source = FakeSource(), uploader = FakeUploader(), store = HealthStateMemory()
        let engine = await engine(source, uploader, store, categories: [.body])
        let status = await engine.sync(HealthSyncOptions(backfill: true, manual: true))
        XCTAssertEqual(uploader.bodies.count, 1)
        XCTAssertEqual(status.state.lastUpload?.records, 0)
        XCTAssertEqual(status.state.storeID, "store-a")
    }

    func testTheStateFileRoundTrips() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("health-state-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let file = HealthStateFile(url: url)
        XCTAssertEqual(file.load(), HealthSyncState())
        var state = HealthSyncState()
        state.enabled = true
        state.categories = ["sleep"]
        state.anchors["sleep"] = Data([1, 2, 3])
        state.lastSeen["sleep"] = local(6, 1)
        try file.save(state)
        XCTAssertEqual(file.load(), state)
    }
}
