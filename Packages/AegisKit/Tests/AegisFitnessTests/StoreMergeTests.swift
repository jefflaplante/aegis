import AegisCore
import AegisFood
import AegisTraining
import XCTest
@testable import AegisFitness
#if canImport(AegisPlugins)
import AegisPlugins

/// An end that can be told to fail: before a call reaches the store, after
/// it did its work (the answer is lost), or with a full bucket.
final class RoughEnd: MergeEnd, @unchecked Sendable {
    enum Trouble { case none, stopped, stoppedAfter, cut, lost, late, queued, garbled, busy, missing, noTools }
    let inner: MergeEnd
    private let lock = NSLock()
    private var troubles: [String: [Trouble]] = [:]
    private var log: [String] = []
    private var onTheWay: [(MergePlugin, String, Data)] = []

    private var running: [Task<Void, Never>] = []

    /// The next call goes through, those after it go wrong.
    func pass(_ call: String, then list: Trouble...) { lock.withLock { troubles[call] = [.none] + list } }
    func queuedDone() async { for task in lock.withLock({ running }) { await task.value } }

    /// The calls whose connection was cut while they were on their way
    /// reach the store now. What it said to each.
    func arrive() async -> [String] {
        let calls = lock.withLock { () -> [(MergePlugin, String, Data)] in
            defer { onTheWay = [] }
            return onTheWay
        }
        var said: [String] = []
        for (plugin, tool, args) in calls {
            do {
                _ = try await inner.call(plugin, tool, args)
                said.append("done")
            } catch { said.append("\(error)") }
        }
        return said
    }

    init(_ inner: MergeEnd) { self.inner = inner }

    /// The next calls of `plugin tool` go wrong like this, in order.
    func next(_ call: String, _ list: Trouble...) { lock.withLock { troubles[call] = list } }
    func count(_ call: String) -> Int { lock.withLock { log.filter { $0 == call }.count } }
    var tools: [String] { lock.withLock { log } }

    func call(_ plugin: MergePlugin, _ tool: String, _ args: Data) async throws -> Data {
        let name = "\(plugin.rawValue) \(tool)"
        let trouble: Trouble? = lock.withLock {
            log.append(name)
            guard var list = troubles[name], !list.isEmpty else { return nil }
            let first = list.removeFirst()
            troubles[name] = list
            return first
        }
        switch trouble {
        case .cut: throw MergeFailure.unreachable("cut")
        case .stopped: throw MergeFailure.timedOut(30)
        case .stoppedAfter:
            _ = try await inner.call(plugin, tool, args)
            throw MergeFailure.timedOut(30)
        case .busy: throw MergeFailure.busy(2)
        case .missing: throw MergeFailure.missing(nil)
        case .noTools: throw MergeFailure.missing("the plugin's entry does not list this tool in device_tools")
        case .lost:
            _ = try await inner.call(plugin, tool, args)
            throw MergeFailure.unreachable("lost")
        case .late:
            lock.withLock { onTheWay.append((plugin, tool, args)) }
            throw MergeFailure.unreachable("cut on its way")
        case .queued:
            // It has reached the store and waits there.
            let inner = self.inner
            let task = Task.detached { _ = try? await inner.call(plugin, tool, args) }
            lock.withLock { running.append(task) }
            try await Task.sleep(nanoseconds: 200_000_000)
            throw MergeFailure.unreachable("cut while it waited")
        case .garbled:
            _ = try await inner.call(plugin, tool, args)
            return Data(#"{"half":"#.utf8)
        case nil, .some(.none): return try await inner.call(plugin, tool, args)
        }
    }
}

/// The merge with the real plugins: two folders stand for this iPhone and
/// for Conduit.
@MainActor
final class StoreMergeTests: XCTestCase {
    /// One copy: its plugins and the phone's own stores that sync with it.
    final class Side {
        let copy: StandaloneCopy
        let food: FoodStore
        let training: TrainingStore

        init(_ base: URL, _ name: String) throws {
            let root = base.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            copy = StandaloneCopy(root: root)
            food = try FoodStore(url: root.appendingPathComponent("food.sqlite"))
            training = try TrainingStore(url: root.appendingPathComponent("training.sqlite"))
        }

        func sync() async throws {
            let outcome = try await FoodSync(store: food, gateway: LocalFoodGateway(plugins: copy)).run()
            XCTAssertEqual(outcome.refused, [], "fuel took everything")
            _ = await TrainingSync(store: training, transport: LocalTrainingTransport(plugins: copy), autoRetry: false).sync(byHand: true)
        }

        func eat(_ id: String, _ name: String, kcal: Double = 500) throws {
            try food.save([Entry(id: id, day: "2026-12-20", at: "2026-12-20T12:00:00Z", kind: "quick", name: name, nutrients: ["kcal": kcal])])
        }
    }

    private let soup = "00000001-0000-4000-8000-000000000001", apple = "00000002-0000-4000-8000-000000000002"
    private let porridge = "00000003-0000-4000-8000-000000000003", squat = "01EXERC1SE0000000000000001"

    private var base: URL!
    private var phone: Side!
    private var server: Side!
    private var phoneEnd: RoughEnd!
    private var serverEnd: RoughEnd!
    private var file: MergeNotesFile!
    private var refreshed = 0
    /// What the iPhone has switched off in Apple Health.
    private var off: [MergePlugin: [String]] = [:]

    override func setUp() async throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("merge-\(UUID().uuidString)")
        phone = try Side(base, "phone")
        server = try Side(base, "server")
        phoneEnd = RoughEnd(LocalMergeEnd(plugins: phone.copy))
        serverEnd = RoughEnd(LocalMergeEnd(plugins: server.copy))
        file = MergeNotesFile(url: base.appendingPathComponent("notes/state.json"))
        refreshed = 0
        off = [:]
    }

    override func tearDown() async throws {
        await LocalPluginHost.shared.close()
        try? FileManager.default.removeItem(at: base)
    }

    private func merge(_ mode: MergeSide = .conduit) -> StoreMerge {
        var hooks = MergeHooks()
        hooks.refresh = { self.refreshed += 1 }
        hooks.closed = { self.off[$0] ?? [] }
        let merge = StoreMerge(mode: mode, standalone: phoneEnd, conduit: serverEnd, file: file, hooks: hooks, pause: { _ in })
        merge.historyAnyway = true
        return merge
    }

    private func problems(_ m: StoreMerge) -> String { m.parts.compactMap(\.problem).joined(separator: "; ") }

    private func planned(_ from: MergeSide = .standalone, line: UInt = #line) async -> StoreMerge {
        let m = merge()
        await m.open()
        m.choose(from: from)
        m.prepare()
        await m.settled()
        XCTAssertEqual(m.stage, .planned, line: line)
        XCTAssertEqual(m.parts.map(\.state), [.planned, .planned, .planned], problems(m), line: line)
        return m
    }

    // MARK: The whole way

    func testAPlanWritesNothingAndAnApplyBringsTheRecordsOver() async throws {
        try phone.eat(soup, "Lentil soup")
        try await phone.sync()
        try server.eat(porridge, "Porridge")
        try await server.sync()

        let m = await planned()
        XCTAssertEqual(m.part(.fuel)?.report?.count(.add), 1)
        XCTAssertEqual(m.part(.fuel)?.items.first { $0.kind == "entry" }?.title.contains("Lentil soup"), true)
        XCTAssertFalse(serverEnd.tools.contains { $0.hasSuffix("merge_apply") })
        try await server.sync()
        XCTAssertNil(try server.food.entry(id: soup))
        XCTAssertNil(file.load().last, "a plan alone is nothing to find again")

        await m.apply()
        XCTAssertEqual(m.parts.map(\.state), [.applied, .applied, .applied], problems(m))
        XCTAssertEqual(refreshed, 1, "the destination is the mode the app is in")
        try await server.sync()
        XCTAssertEqual(try server.food.entry(id: soup)?.name, "Lentil soup")
        XCTAssertNotNil(try server.food.entry(id: porridge))
        try await phone.sync()
        XCTAssertNil(try phone.food.entry(id: porridge), "the source stays as it is")
    }

    func testBothWaysThenAThirdMergeHasNothingToDo() async throws {
        try phone.eat(soup, "Lentil soup")
        try phone.training.save(Exercise(id: squat, name: "Goblet squat"))
        try await phone.sync()
        try server.eat(porridge, "Porridge")
        try await server.sync()
        await planned(.standalone).apply()
        await planned(.conduit).apply()
        let third = await planned(.standalone)
        for part in third.parts { XCTAssertEqual(part.report?.isEmpty, true, "\(part.plugin)") }
    }

    /// What the phone holds follows: removed by an undo, and back again.
    func testARecordRemovedByAnUndoAndMergedAgainComesBackOnTheDevice() async throws {
        try phone.eat(soup, "Lentil soup")
        try phone.training.save(Exercise(id: squat, name: "Goblet squat"))
        try await phone.sync()
        try await server.sync()
        let m = await planned()
        await m.apply()
        try await server.sync()
        XCTAssertNotNil(try server.food.entry(id: soup))
        XCTAssertEqual(try server.training.exercise(id: squat)?.archived, false)

        await m.undo()
        XCTAssertEqual(m.parts.map(\.state), [.undone, .undone, .undone], problems(m))
        try await server.sync()
        let gone = try server.food.entry(id: soup)
        XCTAssertTrue(gone == nil || gone!.isDeleted)

        await planned().apply()
        try await server.sync()
        XCTAssertEqual(try server.food.entry(id: soup)?.isDeleted, false)
        XCTAssertEqual(try server.training.exercise(id: squat)?.archived, false)
    }

    // MARK: Decisions

    func testTimesReadAsTimesOnTheClockTheyWereWrittenWith() {
        XCTAssertTrue(MergeWords.moment("2026-11-24T15:47:00-08:00")?.contains("47") == true)
        XCTAssertNil(MergeWords.moment("Lentil soup, a long name for a meal"))
        XCTAssertNil(MergeWords.moment("2026-11-24"))
        let rows = MergeWords.differences(
            .object(["kg": .number(80), "rev": .number(1)]), .object(["kg": .number(81), "rev": .number(2)]))
        XCTAssertEqual(rows.map(\.field), ["weight, kg"], "bookkeeping is not shown")
    }

    /// A setting only the source has is not taken unless it is ticked,
    /// and is named.
    func testASettingOnlyOneSideHasIsNamedInThePlan() async throws {
        try phone.food.queue(setting: "height_cm", value: 178)
        try await phone.sync()
        try await server.sync()
        let m = await planned()
        let item = try XCTUnwrap(m.part(.fuel)?.items.first { $0.kind == "setting" && $0.key == "height_cm" })
        XCTAssertTrue(item.isConflict)
        XCTAssertEqual(item.outcome, .keep)
        m.take(.fuel, setting: item, true)
        await m.settled()
        XCTAssertEqual(m.part(.fuel)?.report?.left?["setting"] ?? 0, 0)
    }

    func testOneAnswerForAllIsTakenBySuggestionToo() async throws {
        let weight = "00000006-0000-4000-8000-000000000006"
        for (side, kg) in [(phone!, 80.0), (server!, 81.0)] {
            try side.food.send(.weight, id: weight, WeightReading(id: weight, at: "2026-12-20T07:00:00Z", kg: kg))
            try await side.sync()
        }
        let m = await planned()
        let item = try XCTUnwrap(m.part(.fuel)?.items.first { $0.kind == "weight" })
        XCTAssertEqual(m.answered(try XCTUnwrap(m.part(.fuel)), item), .conduit, "the destination's, unless told otherwise")
        m.answerAll(.fuel, .standalone)
        await m.settled()
        XCTAssertEqual(m.part(.fuel)?.report?.count(.update), 1)
        m.answerAll(.fuel, nil)
        await m.settled()
        XCTAssertEqual(m.part(.fuel)?.report?.count(.update), 0)
    }

    func testAMealEditedOnBothSidesIsAskedAndTheAnswerChangesThePlan() async throws {
        let oats = Food(id: "00000004-0000-4000-8000-000000000004", name: "Oats", per100g: ["kcal": 380])
        let id = "00000005-0000-4000-8000-000000000005"
        try phone.food.save(oats)
        try phone.food.save(Meal(id: id, name: "Bowl", items: [MealItem(foodID: oats.id, grams: 50)]))
        try await phone.sync()
        await planned().apply()
        try await server.sync()

        var here = try XCTUnwrap(phone.food.meal(id: id))
        here.name = "Bowl, small"
        try phone.food.save(here)
        try await phone.sync()
        var there = try XCTUnwrap(server.food.meal(id: id))
        there.name = "Bowl, large"
        try server.food.save(there)
        try await server.sync()

        let m = await planned()
        let part = try XCTUnwrap(m.part(.fuel))
        let item = try XCTUnwrap(part.items.first { $0.kind == "meal" })
        XCTAssertTrue(part.asked.contains(item.id))
        XCTAssertNil(m.answered(part, item), "both are kept unless told otherwise")
        XCTAssertEqual(part.report?.unanswered ?? 0, 0)
        let before = part.report?.plan_token

        m.answer(.fuel, item, .standalone)
        XCTAssertFalse(m.canApply, "not with a plan from before the answer")
        await m.settled()
        XCTAssertTrue(m.canApply)
        XCTAssertNotEqual(m.part(.fuel)?.report?.plan_token, before)
        XCTAssertEqual(m.part(.fuel)?.asked, [item.id], "it stays a question")
        await m.apply()
        try await server.sync()
        XCTAssertEqual(try server.food.meal(id: id)?.name, "Bowl, small")
    }

    // MARK: Things going wrong

    func testABusyConduitAndACutWhileCopyingAreWaitedOut() async throws {
        try phone.eat(soup, "Lentil soup")
        try await phone.sync()
        serverEnd.next("fuel merge_stage", .busy, .cut, .lost)
        serverEnd.next("reps merge_state", .busy, .busy)
        let m = await planned()
        await m.apply()
        XCTAssertEqual(m.parts.map(\.state), [.applied, .applied, .applied], problems(m))
    }

    func testALostAnswerIsLookedUpAndNeverAppliedAgain() async throws {
        try phone.eat(soup, "Lentil soup")
        try await phone.sync()
        let m = await planned()
        serverEnd.next("fuel merge_apply", .lost)
        serverEnd.next("reps merge_apply", .cut)
        await m.apply()
        XCTAssertEqual(m.part(.fuel)?.state, .applied, "it was done: the receipt says so")
        XCTAssertEqual(serverEnd.count("fuel merge_apply"), 1)
        XCTAssertEqual(m.part(.reps)?.state, .failed, "it was not done")
        XCTAssertEqual(serverEnd.count("reps merge_apply"), 1)
        XCTAssertEqual(m.part(.vitals)?.state, .applied)
        XCTAssertTrue(m.isPartial)

        // The rest alone is planned again, and waits for a new yes.
        m.prepareRest()
        await m.settled()
        XCTAssertEqual(m.stage, .planned)
        XCTAssertEqual(m.parts.filter { $0.state == .planned }.map(\.plugin), [.reps])
        XCTAssertEqual(serverEnd.count("reps merge_apply"), 1)
        await m.apply()
        XCTAssertEqual(m.parts.map(\.state), [.applied, .applied, .applied], problems(m))
        XCTAssertEqual(serverEnd.count("fuel merge_apply"), 1)
    }

    func testNoNetworkAfterApplyIsSaidToBeUnknownAndFoundOutLater() async throws {
        try phone.eat(soup, "Lentil soup")
        try await phone.sync()
        let m = await planned()
        serverEnd.next("fuel merge_apply", .lost)
        serverEnd.next("fuel merge_cancel", .cut, .cut, .cut)
        await m.apply()
        XCTAssertEqual(m.part(.fuel)?.state, .unknown)
        XCTAssertFalse(m.part(.fuel)?.problem?.contains("nothing was changed") == true)
        // Nothing else until it is cleared up.
        m.reset()
        XCTAssertFalse(m.parts.isEmpty)
        await m.undo()
        XCTAssertEqual(serverEnd.count("reps merge_undo"), 0)

        // The app is closed; another start of it finds the merge again.
        let later = merge()
        await later.open()
        XCTAssertTrue(later.interrupted)
        XCTAssertEqual(later.part(.fuel)?.state, .applied)
        XCTAssertEqual(serverEnd.count("fuel merge_apply"), 1)
        await later.undo()
        XCTAssertEqual(later.parts.map(\.state), [.undone, .undone, .undone], problems(later))
    }

    /// The notes keep that a part was merged, its receipt what it did.
    func testAMergeFoundAgainSaysWhatEveryPartDid() async throws {
        try phone.eat(soup, "Lentil soup")
        try await phone.sync()
        let m = await planned()
        serverEnd.next("reps merge_apply", .cut)
        await m.apply()
        XCTAssertEqual(m.part(.fuel)?.state, .applied)
        XCTAssertEqual(m.part(.reps)?.state, .failed)

        let later = merge()
        await later.open()
        XCTAssertTrue(later.interrupted)
        XCTAssertEqual(later.part(.fuel)?.state, .applied)
        XCTAssertEqual(later.part(.fuel)?.report?.count(.add), m.part(.fuel)?.report?.count(.add))
        XCTAssertGreaterThan(later.part(.fuel)?.report?.count(.add) ?? 0, 0)
        XCTAssertNotNil(later.part(.vitals)?.report)

        // Going on, it is a merge like any other.
        later.prepareRest()
        XCTAssertFalse(later.interrupted)
        await later.settled()
        XCTAssertEqual(later.part(.reps)?.state, .planned, problems(later))
        await later.apply()
        XCTAssertEqual(later.parts.map(\.state), [.applied, .applied, .applied], problems(later))
    }

    /// Said not to be done, it must never be done afterwards.
    func testAMergeThatArrivesAfterItWasCalledOffDoesNothing() async throws {
        try phone.eat(soup, "Lentil soup")
        try await phone.sync()
        let m = await planned()
        serverEnd.next("fuel merge_apply", .late)
        await m.apply()
        XCTAssertEqual(m.part(.fuel)?.state, .failed)
        XCTAssertTrue(m.part(.fuel)?.problem?.contains("called off") == true)
        let said = await serverEnd.arrive()
        XCTAssertEqual(said.count, 1)
        XCTAssertTrue(said[0].contains("cancelled"), said[0])
        try await server.sync()
        XCTAssertNil(try server.food.entry(id: soup))

        // A new try is not held back by it.
        m.prepareRest()
        await m.settled()
        await m.apply()
        XCTAssertEqual(m.parts.map(\.state), [.applied, .applied, .applied], problems(m))
    }

    func testAnUndoThatArrivesAfterItWasCalledOffDoesNothing() async throws {
        try phone.eat(soup, "Lentil soup")
        try await phone.sync()
        let m = await planned()
        await m.apply()
        serverEnd.next("fuel merge_undo", .late)
        serverEnd.next("reps merge_undo", .lost)
        await m.undo()
        XCTAssertEqual(m.part(.fuel)?.state, .applied)
        XCTAssertTrue(m.part(.fuel)?.problem?.contains("still stands") == true)
        XCTAssertEqual(m.part(.reps)?.state, .undone, "that one was done")
        let said = await serverEnd.arrive()
        XCTAssertTrue(said.first?.contains("cancelled") == true, "\(said)")
        try await server.sync()
        XCTAssertEqual(try server.food.entry(id: soup)?.isDeleted, false)

        await m.undo()
        XCTAssertEqual(m.part(.fuel)?.state, .undone)
    }

    /// While the end of an undo is not known it is neither merged nor not.
    func testAnUndoWithoutNetworkAfterwardsIsNotKnown() async throws {
        try phone.eat(soup, "Lentil soup")
        try await phone.sync()
        let m = await planned()
        await m.apply()
        serverEnd.next("fuel merge_undo", .lost)
        // The first is the question before the undo is sent.
        serverEnd.pass("fuel merge_cancel", then: .cut, .cut, .cut)
        await m.undo()
        XCTAssertEqual(m.part(.fuel)?.state, .unknown)
        let later = merge()
        await later.open()
        XCTAssertEqual(later.part(.fuel)?.state, .undone)
    }

    func testAnAnswerThatCannotBeReadIsLookedUp() async throws {
        try phone.eat(soup, "Lentil soup")
        try await phone.sync()
        let m = await planned()
        serverEnd.next("fuel merge_apply", .garbled)
        await m.apply()
        XCTAssertEqual(m.part(.fuel)?.state, .applied)
        serverEnd.next("fuel merge_undo", .garbled)
        await m.undo()
        XCTAssertEqual(m.part(.fuel)?.state, .undone)
    }

    /// The merge and the question both wait behind another write.
    func testAMergeQueuedBehindASlowWrite() async throws {
        try phone.eat(soup, "Lentil soup")
        try await phone.sync()
        let m = await planned()
        let lockFile = base.appendingPathComponent("server/Plugins/fuel/fuel.lock").path
        let handle = open(lockFile, O_RDWR)
        XCTAssertGreaterThanOrEqual(handle, 0)
        defer { close(handle) }
        XCTAssertEqual(flock(handle, LOCK_EX), 0)
        Task.detached {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            flock(handle, LOCK_UN)
        }
        serverEnd.next("fuel merge_apply", .queued)
        await m.apply()
        let state = m.part(.fuel)?.state
        await serverEnd.queuedDone()
        try await server.sync()
        let there = try server.food.entry(id: soup) != nil
        XCTAssertTrue(state == .applied || state == .failed, "\(String(describing: state))")
        XCTAssertEqual(state == .applied, there, "what was said is how it stayed")
    }

    func testAnAppKilledWhileMergingFindsWhatWasDone() async throws {
        try phone.eat(soup, "Lentil soup")
        try await phone.sync()
        await planned().apply()
        // As the file is when the app dies during reps' part.
        var notes = file.load()
        notes.last?.parts["reps"]?.state = .applying
        notes.last?.parts["reps"]?.attempt = "attempt-of-the-dead"
        notes.last?.parts["vitals"]?.state = .planned
        try file.save(notes)
        let later = merge()
        await later.open()
        XCTAssertEqual(later.part(.fuel)?.state, .applied)
        XCTAssertEqual(later.part(.reps)?.state, .applied)
        XCTAssertEqual(later.part(.vitals)?.state, .waiting, "not sent, so still to do")
    }

    /// Conduit stops a plugin that takes too long: that is said, with what
    /// to change, and nothing is tried again by itself.
    func testAPlanStoppedByTheTimeLimitSaysWhatToChange() async throws {
        serverEnd.next("fuel merge_plan", .stopped)
        let m = merge()
        m.prepare()
        await m.settled()
        XCTAssertEqual(serverEnd.count("fuel merge_plan"), 1)
        XCTAssertEqual(m.part(.fuel)?.state, .failed)
        XCTAssertTrue(m.part(.fuel)?.problem?.contains("after 30 seconds") == true, problems(m))
        XCTAssertEqual(m.part(.fuel)?.configLines, "\"timeout_seconds\": 55")
        XCTAssertNil(StoreMerge.words(MergeFailure.timedOut(55), .fuel, conduit: true).lines, "no more to give")
    }

    func testAMergeStoppedByTheTimeLimit() async throws {
        try phone.eat(soup, "Lentil soup")
        try await phone.sync()
        let m = await planned()
        serverEnd.next("fuel merge_apply", .stopped)
        serverEnd.next("reps merge_apply", .stoppedAfter)
        await m.apply()
        XCTAssertEqual(m.part(.fuel)?.state, .failed)
        XCTAssertTrue(m.part(.fuel)?.problem?.hasPrefix("Nothing was changed. Conduit stopped fuel after 30 seconds") == true, problems(m))
        XCTAssertEqual(m.part(.fuel)?.configLines, "\"timeout_seconds\": 55")
        XCTAssertEqual(m.part(.reps)?.state, .applied, "stopped, but it was done")
        XCTAssertNil(m.part(.reps)?.problem)
        try await server.sync()
        XCTAssertNil(try server.food.entry(id: soup))

        m.prepareRest()
        await m.settled()
        await m.apply()
        serverEnd.next("fuel merge_undo", .stopped)
        await m.undo()
        XCTAssertEqual(m.part(.fuel)?.state, .applied)
        XCTAssertTrue(m.part(.fuel)?.problem?.contains("still stands. Conduit stopped fuel") == true, problems(m))
    }

    /// What was merged before the app died is still known afterwards: what
    /// only the iPhone holds, and that nothing was added since.
    func testAKilledAppStillKnowsWhatRemovalWouldLose() async throws {
        let weight = "00000006-0000-4000-8000-000000000006"
        for (side, kg) in [(phone!, 80.0), (server!, 81.0)] {
            try side.food.send(.weight, id: weight, WeightReading(id: weight, at: "2026-12-20T07:00:00Z", kg: kg))
            try await side.sync()
        }
        let m = await planned()
        await m.apply()
        let whole = try XCTUnwrap(file.load().last)
        var notes = file.load()
        let attempt = "attempt-of-the-dead"
        // Died while reps was merged; its report never came.
        var reps = MergeRecord.Part()
        reps.state = .applying
        reps.attempt = attempt
        reps.choices = whole.part(.reps).choices
        reps.peer = whole.part(.reps).peer
        reps.peerState = whole.part(.reps).peerState
        reps.digest = whole.part(.reps).digest
        notes.last?.parts["reps"] = reps
        try file.save(notes)

        let later = merge()
        await later.open()
        XCTAssertEqual(later.parts.map(\.state), [.applied, .applied, .applied], problems(later))
        XCTAssertEqual(later.onlyHere, ["1 weight"])
        for plugin in MergePlugin.allCases {
            XCTAssertEqual(file.load().last?.part(plugin).digest, whole.part(plugin).digest, plugin.rawValue)
            XCTAssertEqual(file.load().last?.part(plugin).peer, whole.part(plugin).peer, plugin.rawValue)
        }
        let why = await later.removalProblem()
        XCTAssertNil(why)
    }

    func testDataAddedAfterThePlanIsNotMergedUnseen() async throws {
        try phone.eat(soup, "Lentil soup")
        try await phone.sync()
        let m = await planned()
        try phone.eat(apple, "Apple")
        try await phone.sync()
        await m.apply()
        XCTAssertEqual(m.part(.fuel)?.state, .failed)
        XCTAssertEqual(serverEnd.count("fuel merge_apply"), 0)
    }

    func testAnOlderConduitIsNamedWithTheLinesToAdd() async throws {
        serverEnd.next("fuel merge_state", .missing)
        serverEnd.next("reps merge_state", .noTools)
        let m = merge()
        m.prepare()
        await m.settled()
        XCTAssertEqual(m.part(.fuel)?.state, .failed)
        XCTAssertTrue(m.part(.fuel)?.problem?.contains("Update Conduit") == true)
        XCTAssertTrue(m.part(.reps)?.problem?.contains("reps entry") == true)
        XCTAssertTrue(m.part(.reps)?.configLines?.contains("\"merge_apply\"") == true)
        XCTAssertEqual(m.part(.vitals)?.state, .planned, "the others are not held up")
    }

    func testARunningWorkoutHoldsItBack() async {
        let m = merge()
        m.hooks.blocked = { "A workout is running. Finish it first." }
        m.prepare()
        XCTAssertEqual(m.stage, .idle)
        XCTAssertNotNil(m.problem)
        XCTAssertTrue(serverEnd.tools.isEmpty)
    }

    func testCancelBeforeTheYesLeavesNothingToFind() async {
        let m = await planned()
        m.cancel()
        XCTAssertEqual(m.stage, .idle)
        XCTAssertNil(file.load().last)
        XCTAssertFalse(serverEnd.tools.contains { $0.hasSuffix("merge_apply") })
    }

    // MARK: The other mode, history, removal

    func testAMergeIntoTheOtherModeIsTakenInWhenThatModeStarts() async throws {
        await planned(.conduit).apply()
        XCTAssertEqual(refreshed, 0)
        XCTAssertFalse(file.takeReread(.conduit))
        XCTAssertTrue(file.takeReread(.standalone))
        XCTAssertFalse(file.takeReread(.standalone), "once")
    }

    func testEarlierMergesAreListedAndOneCanBeUndone() async throws {
        try phone.eat(soup, "Lentil soup")
        try await phone.sync()
        await planned().apply()
        let m = merge()
        await m.loadHistory()
        XCTAssertEqual(m.history.count, 1)
        XCTAssertEqual(m.history.first?.from, .standalone)
        XCTAssertEqual(m.history.first?.standing.count, 3)
        await m.undo(try XCTUnwrap(m.history.first))
        XCTAssertEqual(m.history.first?.standing, [])
    }

    func testRemovalIsOfferedOnlyAfterACompleteMergeThatStillStands() async throws {
        try phone.eat(soup, "Lentil soup")
        try await phone.sync()
        var why = await merge().removalProblem()
        XCTAssertNotNil(why, "nothing was merged")
        await planned().apply()
        why = await merge().removalProblem()
        XCTAssertNil(why)
        why = await merge(.standalone).removalProblem()
        XCTAssertNotNil(why, "not from the mode that uses it")
        XCTAssertEqual(merge().onlyHere, [], "Conduit has all of it")

        try phone.eat(apple, "Apple")
        try await phone.sync()
        why = await merge().removalProblem()
        XCTAssertNotNil(why, "something new is in it")
        await planned().apply()
        let last = merge()
        why = await last.removalProblem()
        XCTAssertNil(why)
        await last.loadHistory()
        await last.undo(try XCTUnwrap(last.history.first))
        why = await last.removalProblem()
        XCTAssertNotNil(why, "undone")
    }

    /// Conduit's version won: the iPhone's is on the iPhone alone, and is
    /// named, also after a later merge that had no question about it.
    func testWhatOnlyTheiPhoneHoldsIsNamedBeforeRemoval() async throws {
        let weight = "00000006-0000-4000-8000-000000000006"
        for (side, kg) in [(phone!, 80.0), (server!, 81.0)] {
            try side.food.send(.weight, id: weight, WeightReading(id: weight, at: "2026-12-20T07:00:00Z", kg: kg))
            try await side.sync()
        }
        for _ in 0..<2 {
            await planned().apply()
            XCTAssertEqual(merge().onlyHere, ["1 weight"])
        }
        let why = await merge().removalProblem()
        XCTAssertNil(why)
    }

    // MARK: What the phone does not pull

    /// Weights, waists and other apps' amounts are not in the phone's
    /// store: fuel holds them, and its tiles show them.
    func testWeightsWaistsAndOtherAppsAmountsArrive() async throws {
        try phone.food.send(.weight, id: "00000006-0000-4000-8000-000000000006", WeightReading(id: "00000006-0000-4000-8000-000000000006", at: "2026-12-20T07:00:00Z", kg: 80.5))
        try phone.food.send(.waist, id: "00000007-0000-4000-8000-000000000007", WaistReading(id: "00000007-0000-4000-8000-000000000007", at: "2026-12-20T07:00:00Z", cm: 88))
        try phone.food.send(.intakeExt, id: "00000008-0000-4000-8000-000000000008", IntakeExt(id: "00000008-0000-4000-8000-000000000008", day: "2026-12-20", nutrient: "caffeine", amount: 95, unit: "mg", sourceName: "Coffee app"))
        try await phone.sync()
        try await server.sync()
        let m = await planned()
        let counts = try XCTUnwrap(m.part(.fuel)?.report?.counts)
        for kind in ["weight", "waist", "intake_ext"] { XCTAssertEqual(counts[kind]?["add"], 1, kind) }
        await m.apply()
        try await server.sync()
        let again = await planned()
        for kind in ["weight", "waist", "intake_ext"] { XCTAssertEqual(again.part(.fuel)?.report?.counts?[kind]?["same"], 1, kind) }
    }

    // MARK: Apple Health

    /// Readings merged in stay when Health on this iPhone gives nothing.
    func testAnEmptyHealthAnswerAfterAMergeDeletesNothing() async throws {
        let day = Date(timeIntervalSince1970: 1_766_200_000)
        let full = HealthMemorySource()
        for h in 0..<3 {
            full.add("restingHeartRate", day.addingTimeInterval(Double(h) * 86_400), value: 52, source: "watch")
            full.add("resting_heart_rate", day.addingTimeInterval(Double(h) * 86_400), value: 52, source: "watch")
        }
        full.addWorkout("outdoor_run", day, minutes: 30, energy: 300)
        try await upload(full, to: phone, HealthStateMemory(), now: day.addingTimeInterval(3 * 86_400))
        let serverState = HealthStateMemory()
        let empty = HealthMemorySource()
        try await upload(empty, to: server, serverState, now: day.addingTimeInterval(3 * 86_400))

        let m = await planned()
        XCTAssertGreaterThan(m.part(.vitals)?.report?.rowChanges ?? 0, 0)
        await m.apply()
        // Vitals now says its categories changed; Health has nothing to say.
        for hours in 1...2 { try await upload(empty, to: server, serverState, now: day.addingTimeInterval(3 * 86_400 + Double(hours) * 3600)) }
        let again = await planned()
        XCTAssertEqual(again.part(.vitals)?.report?.isEmpty, true, "nothing went missing at the destination")
    }

    func testStandalonesSwitchesByThePluginsNames() {
        var state = HealthSyncState()
        let all = HealthCategory.allCases.map(\.rawValue)
        XCTAssertEqual(StandaloneSwitches.closed(.vitals, state: state, food: false), all, "Apple Health was never switched on")
        state.categories = ["sleep", "body"]
        XCTAssertEqual(StandaloneSwitches.closed(.vitals, state: state, food: true), all, "the main switch is off")
        XCTAssertEqual(StandaloneSwitches.closed(.fuel, state: state, food: false), ["body", "other_apps"])
        state.enabled = true
        XCTAssertEqual(StandaloneSwitches.closed(.vitals, state: state, food: false), ["activity", "heart", "workouts", "vitals"])
        XCTAssertEqual(StandaloneSwitches.closed(.fuel, state: state, food: false), ["other_apps"])
        state.categories = ["sleep"]
        XCTAssertEqual(StandaloneSwitches.closed(.fuel, state: state, food: false), ["body", "other_apps"])
        XCTAssertEqual(StandaloneSwitches.closed(.fuel, state: state, food: true), [], "that switch reads weights too")
        XCTAssertEqual(StandaloneSwitches.closed(.reps, state: state, food: false), [])
    }

    func testWhatIsNotCopiedSaysWhereToSwitchItOn() {
        let sleep = MergeWords.omitted(8, "sleep", to: .standalone)
        XCTAssertTrue(sleep.hasPrefix("8 not copied: Sleep is switched off on this iPhone. Switch it on in standalone mode under Settings > Apple Health."), sleep)
        XCTAssertTrue(MergeWords.omitted(2, "other_apps", to: .standalone).contains("\"Write what I eat to Apple Health\""))
        XCTAssertEqual(MergeWords.omitted(8, "sleep", to: .conduit), "8 not copied: Sleep is switched off on Conduit.")
        XCTAssertEqual(MergeWords.omitted(1, "labs", to: .standalone), "1 not copied: Lab results is switched off on this iPhone.")
    }

    /// Into the iPhone, what is off in its Apple Health settings is left
    /// out and counted, and what is there stays. Into Conduit the iPhone's
    /// switches say nothing.
    func testStandalonesSwitchesHoldBackOnlyWhatGoesToTheiPhone() async throws {
        let day = Date(timeIntervalSince1970: 1_766_200_000), now = day.addingTimeInterval(3 * 86_400)
        func readings(_ minutes: Double, _ at: Date, skip: Int = 0) -> HealthMemorySource {
            let source = HealthMemorySource()
            // Never read, for ids of their own.
            for _ in 0..<skip { source.add("unused", at) }
            source.addWorkout("outdoor_run", at, minutes: minutes, energy: 300)
            source.add("weight", at, value: 80, source: "other")
            return source
        }
        try await upload(readings(30, day), to: phone, HealthStateMemory(), now: now)
        try await upload(readings(45, day.addingTimeInterval(86_400), skip: 2), to: server, HealthStateMemory(), now: now)
        let read = "00000006-0000-4000-8000-000000000006", typed = "00000007-0000-4000-8000-000000000007"
        let coffee = "00000008-0000-4000-8000-000000000008"
        try server.food.send(.weight, id: read, WeightReading(id: read, at: "2026-12-20T07:00:00Z", kg: 80.5, source: "health"))
        try server.food.send(.weight, id: typed, WeightReading(id: typed, at: "2026-12-21T07:00:00Z", kg: 80.1, source: "manual"))
        try server.food.send(.intakeExt, id: coffee, IntakeExt(id: coffee, day: "2026-12-20", nutrient: "caffeine", amount: 95, unit: "mg", sourceName: "Coffee app"))
        try await server.sync()

        off = [.vitals: ["workouts", "body"], .fuel: ["body", "other_apps"]]
        let m = await planned(.conduit)
        for (plugin, name) in [(MergePlugin.vitals, "workouts"), (.vitals, "body"), (.fuel, "body"), (.fuel, "other_apps")] {
            let row = m.part(plugin)?.report?.rows?[name]
            XCTAssertEqual(row?.omitted, 1, "\(plugin) \(name)")
            XCTAssertEqual(row?.changes, 0, "\(plugin) \(name)")
        }
        XCTAssertEqual(m.part(.fuel)?.report?.counts?["weight"]?["add"], 1, "the typed one")
        XCTAssertEqual(m.part(.fuel)?.report?.changes, 1)
        let counted = m.part(.fuel)?.items.first { $0.key == "ext_off.Coffee app" }
        XCTAssertEqual(counted.map(MergeWords.setting), "Count what Coffee app adds in Apple Health")

        // Switched on while the plan is on screen: not what was looked at.
        off[.vitals] = ["body"]
        await m.apply()
        XCTAssertEqual(m.part(.fuel)?.state, .applied, problems(m))
        XCTAssertEqual(m.part(.vitals)?.state, .failed)
        m.prepareRest()
        await m.settled()
        XCTAssertEqual(m.part(.vitals)?.report?.rows?["workouts"]?.added, 1)
        await m.apply()
        XCTAssertEqual(m.part(.vitals)?.state, .applied, problems(m))

        // The other way nothing is held back, the iPhone's own weight too.
        off[.vitals] = HealthCategory.allCases.map(\.rawValue)
        let back = await planned()
        XCTAssertEqual(back.part(.vitals)?.report?.rows?["body"]?.added, 1, "the reading that was here is still here")
        XCTAssertEqual((back.part(.vitals)?.report?.rows ?? [:]).values.reduce(0) { $0 + ($1.omitted ?? 0) }, 0)
        await back.apply()
        XCTAssertEqual(back.parts.map(\.state), [.applied, .applied, .applied], problems(back))
        XCTAssertEqual(merge().onlyHere, [])

        // All on: the rest comes, and then there is nothing left to do.
        off = [:]
        let rest = await planned(.conduit)
        XCTAssertEqual(rest.part(.vitals)?.report?.rows?["body"]?.added, 1)
        XCTAssertEqual(rest.part(.fuel)?.report?.changes, 2)
        await rest.apply()
        let last = await planned(.conduit)
        XCTAssertTrue(last.parts.allSatisfy { $0.report?.isEmpty == true })
    }

    /// The question before the removal says which categories Conduit does
    /// not have.
    func testRemovalNamesTheCategoriesConduitDidNotTake() async throws {
        let day = Date(timeIntervalSince1970: 1_766_200_000)
        let source = HealthMemorySource()
        source.addWorkout("outdoor_run", day, minutes: 30, energy: 300)
        try await upload(source, to: phone, HealthStateMemory(), now: day.addingTimeInterval(86_400))
        let said = try await server.copy.call(
            "vitals", "category_set", context: Data(#"{"origin":"tap","principal":"owner"}"#.utf8), args: Data(#"{"category":"workouts","on":false}"#.utf8))
        XCTAssertTrue(String(decoding: said, as: UTF8.self).contains(#""ok":true"#))
        await planned().apply()
        XCTAssertEqual(merge().onlyHere.last, "1 record of categories that are switched off on Conduit (Workouts)")
    }

    private func upload(_ source: HealthMemorySource, to side: Side, _ state: HealthStateMemory, now: Date) async throws {
        let engine = HealthSyncEngine(source: source, uploader: LocalHealthUploader(plugins: side.copy), store: state, now: { now }, pause: { _ in })
        await engine.setEnabled(true)
        for category in HealthCategory.allCases { await engine.setCategory(category, on: true) }
        await engine.setHistory(.month)
        await engine.sync(HealthSyncOptions(backfill: true, manual: true))
    }
}
#endif
