import XCTest
@testable import AegisFood

final class StoreTests: XCTestCase {
    private let now = Fixture.at(2, 18)

    private func dose(_ id: String, _ supplement: Supplement = Fixture.d3, day: Int = 2, slot: String = "morning") -> Dose {
        Dose(id: id, supplementID: supplement.id, day: Fixture.day(day), slot: slot, at: FoodTime.stamp(Fixture.at(day, 8, 5), zone: Fixture.utc))
    }

    func testRecordsComeBackAsWritten() throws {
        let store = try FoodStore()
        try store.save(Fixture.lentils, now: now)
        let meal = try store.save(Fixture.bowl, now: now)
        try store.save(Fixture.d3, now: now)
        let entry = Fixture.entry("e1", day: 2)
        try store.save([entry], now: now)
        let dose = dose("d1")
        try store.save([dose], now: now)
        let mark = DayMark(day: Fixture.day(2), complete: true)
        try store.save(mark, now: now)

        let s = try store.snapshot()
        // The store stamps what it writes.
        XCTAssertEqual(s.foods[Fixture.lentils.id].flatMap { FoodTime.date(stamp: $0.updatedAt) }, now)
        var food = Fixture.lentils
        food.updatedAt = s.foods[food.id]?.updatedAt ?? ""
        XCTAssertEqual(s.foods, [food.id: food])
        XCTAssertEqual(try store.food(id: food.id), food)

        XCTAssertEqual(s.meals, [meal])
        XCTAssertEqual(meal.items, Fixture.bowl.items)
        XCTAssertEqual(meal.servings, 2)
        XCTAssertEqual(meal.updatedBy, "device")
        XCTAssertEqual(try store.meal(id: meal.id), meal)

        var supplement = Fixture.d3
        supplement.updatedAt = s.supplements.first?.updatedAt ?? ""
        XCTAssertEqual(s.supplements, [supplement])
        XCTAssertEqual(try store.supplement(id: supplement.id), supplement)

        var stored = entry
        stored.updatedAt = s.entries.first?.updatedAt ?? ""
        XCTAssertEqual(s.entries, [stored])
        XCTAssertEqual(FoodTime.date(stamp: stored.updatedAt), now)
        XCTAssertEqual(try store.entry(id: "e1"), stored)
        XCTAssertEqual(s.entries(on: Fixture.day(2)), [stored])

        XCTAssertEqual(s.doses, [dose])
        XCTAssertEqual(s.days, [Fixture.day(2): mark])
        XCTAssertNil(try store.food(id: "nothing"))
    }

    func testEverySaveQueuesOneRow() throws {
        let store = try FoodStore()
        try store.save(Fixture.lentils, now: now)
        XCTAssertEqual(try store.outbox().count, 1)
        try store.save(Fixture.bowl, now: now)
        XCTAssertEqual(try store.outbox().count, 2)
        try store.save(Fixture.d3, now: now)
        XCTAssertEqual(try store.outbox().count, 3)
        try store.save([Fixture.entry("e1", day: 2)], now: now)
        XCTAssertEqual(try store.outbox().count, 4)
        try store.save([dose("d1")], now: now)
        XCTAssertEqual(try store.outbox().count, 5)
        try store.save(DayMark(day: Fixture.day(2), complete: true), now: now)

        let outbox = try store.outbox()
        XCTAssertEqual(outbox.count, 6)
        XCTAssertEqual(
            Set(outbox.map { "\($0.type.rawValue):\($0.recordID)" }),
            [
                "food:\(Fixture.lentils.id)", "meal:\(Fixture.bowl.id)", "supplement:\(Fixture.d3.id)", "entry:e1", "dose:d1",
                "day:\(Fixture.day(2))",
            ])
        XCTAssertEqual(try store.snapshot().outboxCount, 6)
    }

    func testASecondSaveOfTheSameRecordKeepsOneRow() throws {
        let store = try FoodStore()
        try store.save(Fixture.lentils, now: now)
        let first = try XCTUnwrap(try store.outbox().first)
        var changed = Fixture.lentils
        changed.name = "Acme lentils, cooked"
        try store.save(changed, now: now.addingTimeInterval(60))
        let outbox = try store.outbox()
        XCTAssertEqual(outbox.count, 1)
        XCTAssertEqual(outbox.first?.recordID, Fixture.lentils.id)
        // Queued again: a sync that read the first row must not clear it.
        XCTAssertNotEqual(outbox.first?.queuedAt, first.queuedAt)
        XCTAssertEqual(try store.snapshot().foods[Fixture.lentils.id]?.name, "Acme lentils, cooked")

        // The same for an entry, a dose and a day mark.
        try store.save([Fixture.entry("e1", day: 2)], now: now)
        try store.save([Fixture.entry("e1", day: 2)], now: now)
        try store.save([dose("d1")], now: now)
        try store.save([dose("d1")], now: now)
        try store.save(DayMark(day: Fixture.day(2), complete: true), now: now)
        try store.save(DayMark(day: Fixture.day(2), complete: false), now: now)
        XCTAssertEqual(try store.outbox().count, 4)
        XCTAssertEqual(try store.snapshot().days[Fixture.day(2)]?.complete, false)
    }

    func testARemovedEntryIsLeftAsDeletedAndStillQueued() throws {
        let store = try FoodStore()
        // 210 kcal and 300 kcal on the day: 510. Without the first, 300.
        try store.save([Fixture.entry("e1", day: 2), Fixture.entry("e2", day: 2, hour: 19, nutrients: ["kcal": 300])], now: now)
        try store.settle(sent: try store.outbox(), actions: [], seq: 1, at: now)
        XCTAssertEqual(try store.snapshot().totals(on: Fixture.day(2)).totals.kcal, 510)

        try store.removeEntry(id: "e1", now: now.addingTimeInterval(60))
        let s = try store.snapshot()
        XCTAssertEqual(s.entries(on: Fixture.day(2)).map(\.id), ["e2"])
        XCTAssertEqual(s.totals(on: Fixture.day(2)).entries, 1)
        XCTAssertEqual(s.totals(on: Fixture.day(2)).totals.kcal, 300)
        // The mark that it is gone stays, to reach fuel.
        XCTAssertEqual(s.entries.first { $0.id == "e1" }?.deleted, true)
        XCTAssertEqual(try store.outbox().map(\.recordID), ["e1"])
        XCTAssertEqual(try store.outbox().first?.type, .entry)
        XCTAssertEqual(try Fixture.object(try XCTUnwrap(try store.json(.entry, id: "e1")))["deleted"] as? Bool, true)

        // Removing what is not there does nothing.
        try store.removeEntry(id: "nothing", now: now)
        XCTAssertEqual(try store.outbox().count, 1)
    }

    func testMealRevisions() throws {
        let store = try FoodStore()
        // New: revision 1, made from 0.
        let first = try store.save(Fixture.bowl, now: now)
        XCTAssertEqual(first.rev, 1)
        XCTAssertEqual(try store.outbox().first?.baseRev, 0)
        // Edited again before any sync: still revision 1 from 0.
        var edit = first
        edit.name = "Acme lentil bowl, large"
        XCTAssertEqual(try store.save(edit, now: now.addingTimeInterval(10)).rev, 1)
        XCTAssertEqual(try store.outbox().map(\.baseRev), [0])

        try store.settle(sent: try store.outbox(), actions: [], seq: 1, at: now.addingTimeInterval(20))
        XCTAssertEqual(try store.outbox().count, 0)

        // An edit after fuel has revision 1: revision 2, made from 1.
        edit.items = [MealItem(foodID: Fixture.lentils.id, grams: 100)]
        let second = try store.save(edit, now: now.addingTimeInterval(30))
        XCTAssertEqual(second.rev, 2)
        XCTAssertEqual(try store.outbox().map(\.baseRev), [1])
        // Two edits before a sync are one revision.
        edit.items = [MealItem(foodID: Fixture.lentils.id, grams: 120)]
        let third = try store.save(edit, now: now.addingTimeInterval(40))
        XCTAssertEqual(third.rev, 2)
        XCTAssertEqual(try store.outbox().map(\.baseRev), [1])
        XCTAssertEqual(try store.outbox().count, 1)
        XCTAssertEqual(try store.meal(id: Fixture.bowl.id)?.rev, 2)
        XCTAssertEqual(try store.meal(id: Fixture.bowl.id)?.items, [MealItem(foodID: Fixture.lentils.id, grams: 120)])
        // The rev the caller passes is not what decides it.
        var stale = edit
        stale.rev = 9
        XCTAssertEqual(try store.save(stale, now: now.addingTimeInterval(50)).rev, 2)
    }

    func testAnArchivedMealOrSupplementLeavesTheSnapshot() throws {
        let store = try FoodStore()
        var meal = Fixture.bowl
        meal.archived = true
        try store.save(meal, now: now)
        var supplement = Fixture.d3
        supplement.archived = true
        try store.save(supplement, now: now)
        let s = try store.snapshot()
        XCTAssertEqual(s.meals, [])
        XCTAssertEqual(s.supplements, [])
        XCTAssertEqual(try store.meal(id: meal.id)?.archived, true)
    }

    func testSettleClearsOnlyRowsNotChangedSinceTheyWereRead() throws {
        let store = try FoodStore()
        try store.save(Fixture.lentils, now: now)
        try store.save(Fixture.rice, now: now)
        try store.queue(action: "settings_set", args: ["diet": "pescatarian"], now: now)
        try store.queue(action: "settings_set", args: ["diet": "vegetarian"], now: now)
        let read = try store.outbox()
        let actions = try store.actions()
        XCTAssertEqual(read.count, 2)
        XCTAssertEqual(actions.count, 2)
        XCTAssertEqual(try store.snapshot().outboxCount, 4)

        // While the sync is under way the lentils change again, at the
        // very same second.
        var changed = Fixture.lentils
        changed.name = "Acme lentils, cooked"
        try store.save(changed, now: now)

        try store.settle(sent: read, actions: [actions[0].id], seq: 12, at: now.addingTimeInterval(5))
        XCTAssertEqual(try store.outbox().map(\.recordID), [Fixture.lentils.id])
        XCTAssertEqual(try store.actions(), [actions[1]])
        XCTAssertEqual(try store.seq(), 12)
        let s = try store.snapshot()
        XCTAssertEqual(s.outboxCount, 2)
        XCTAssertEqual(s.lastSync.flatMap { FoodTime.date(stamp: $0) }, now.addingTimeInterval(5))
        // What was settled is still in the store.
        XCTAssertNotNil(s.foods[Fixture.rice.id])

        // A nil seq keeps the one stored.
        try store.settle(sent: [], actions: [], seq: nil, at: now)
        XCTAssertEqual(try store.seq(), 12)
    }

    func testActionsAreQueuedInOrderWithTheirArguments() throws {
        let store = try FoodStore()
        XCTAssertEqual(try store.seq(), 0)
        try store.queue(action: "checkin_decide", args: ["id": "c-1", "decision": "accept"], now: now)
        try store.queue(action: "phase_set", args: ["kind": "maintain", "shift_training": false], now: now.addingTimeInterval(1))
        let actions = try store.actions()
        XCTAssertEqual(actions.map(\.tool), ["checkin_decide", "phase_set"])
        XCTAssertEqual(actions[0].args, #"{"decision":"accept","id":"c-1"}"#)
        XCTAssertNotEqual(actions[0].id, actions[1].id)
        XCTAssertEqual(try store.outbox().count, 0)
    }

    func testAPulledRecordDoesNotOverwriteOneWaitingToBeSent() throws {
        let store = try FoodStore()
        var mine = Fixture.lentils
        mine.name = "Acme lentils, mine"
        try store.save(mine, now: now)
        let theirs = """
            {"type":"food","id":"\(Fixture.lentils.id)","name":"Acme lentils, theirs","source":"mine","serving":[],
             "per_100g":{"kcal":118},"flags":[],"confirmed":true,"updated_at":"2026-03-02T17:00:00+00:00"}
            """
        let rice = """
            {"type":"food","id":"\(Fixture.rice.id)","name":"Acme brown rice","source":"mine","serving":[],
             "per_100g":{"kcal":130},"flags":[],"confirmed":true,"updated_at":"2026-03-02T17:00:00+00:00"}
            """
        let entry = """
            {"type":"entry","id":"e9","day":"2026-03-02","at":"2026-03-02T12:00:00+00:00","kind":"quick","name":"Acme oat bar",
             "nutrients":{"kcal":210},"source":"agent","updated_at":"2026-03-02T12:00:00+00:00"}
            """
        try store.apply(pulled: [
            (.food, Fixture.lentils.id, "", theirs), (.food, Fixture.rice.id, "", rice), (.entry, "e9", "2026-03-02", entry),
        ])
        let s = try store.snapshot()
        XCTAssertEqual(s.foods[Fixture.lentils.id]?.name, "Acme lentils, mine")
        XCTAssertEqual(s.foods[Fixture.rice.id]?.name, "Acme brown rice")
        XCTAssertEqual(s.entries(on: "2026-03-02").map(\.id), ["e9"])
        // Taking what fuel sent queues nothing.
        XCTAssertEqual(try store.outbox().map(\.recordID), [Fixture.lentils.id])

        // Once the phone's change has gone, fuel's copy is taken.
        try store.settle(sent: try store.outbox(), actions: [], seq: 3, at: now)
        try store.apply(pulled: [(.food, Fixture.lentils.id, "", theirs)])
        XCTAssertEqual(try store.snapshot().foods[Fixture.lentils.id]?.name, "Acme lentils, theirs")
        XCTAssertEqual(try store.outbox().count, 0)
    }

    func testPruneDropsOldDaysButNotWhatIsStillQueued() throws {
        let store = try FoodStore()
        // Today is 4 March 2026. Sixty days back: 4 days to 28 February,
        // 28 more to 31 January, 28 more to 3 January. Days before
        // 3 January go; 3 January itself stays.
        let old = Fixture.entry("old", day: 2, month: 1)
        let edge = Fixture.entry("edge", day: 3, month: 1)
        let recent = Fixture.entry("recent", day: 3)
        try store.save([old, edge, recent], now: now)
        try store.save([
            Dose(id: "d-old", supplementID: Fixture.d3.id, day: "2026-01-02", slot: "morning", at: "2026-01-02T08:00:00+00:00"),
            Dose(id: "d-edge", supplementID: Fixture.d3.id, day: "2026-01-03", slot: "morning", at: "2026-01-03T08:00:00+00:00"),
        ], now: now)
        try store.save(DayMark(day: "2026-01-02", complete: true), now: now)
        try store.save(DayMark(day: "2026-01-03", complete: true), now: now)
        try store.save(Fixture.lentils, now: now)
        try store.settle(sent: try store.outbox(), actions: [], seq: 1, at: now)
        // Older still, and not yet sent.
        try store.save([Fixture.entry("old-queued", day: 1, month: 1)], now: now)
        try store.save([Dose(id: "d-old-queued", supplementID: Fixture.d3.id, day: "2026-01-01", slot: "morning", at: "2026-01-01T08:00:00+00:00")], now: now)
        try store.save(DayMark(day: "2026-01-01", complete: true), now: now)

        try store.prune(today: "2026-03-04")
        let s = try store.snapshot()
        XCTAssertEqual(Set(s.entries.map(\.id)), ["edge", "recent", "old-queued"])
        XCTAssertEqual(Set(s.doses.map(\.id)), ["d-edge", "d-old-queued"])
        XCTAssertEqual(Set(s.days.keys), ["2026-01-03", "2026-01-01"])
        XCTAssertNotNil(s.foods[Fixture.lentils.id])
        XCTAssertEqual(try store.outbox().count, 3)

        // Once sent, the old queued ones go too.
        try store.settle(sent: try store.outbox(), actions: [], seq: 2, at: now)
        try store.prune(today: "2026-03-04")
        XCTAssertEqual(Set(try store.snapshot().entries.map(\.id)), ["edge", "recent"])
        XCTAssertEqual(Set(try store.snapshot().days.keys), ["2026-01-03"])
    }

    func testAStoreReopenedFromDiskHasTheSameContent() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("aegis-food-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("food.sqlite")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        var before = FoodSnapshot()
        var outbox: [OutboxEntry] = []
        var actions: [FoodAction] = []
        do {
            let store = try FoodStore(url: url)
            try store.save(Fixture.lentils, now: now)
            try store.save(Fixture.bowl, now: now)
            try store.save(Fixture.d3, now: now)
            try store.settle(sent: try store.outbox(), actions: [], seq: 41, at: now)
            try store.save([Fixture.entry("e1", day: 2)], now: now)
            try store.save([dose("d1")], now: now)
            try store.save(DayMark(day: Fixture.day(2), complete: true), now: now)
            try store.queue(action: "settings_set", args: ["diet": "pescatarian"], now: now)
            var settings = FoodSettings(units: "metric", diet: "pescatarian", trainingDays: "tue,thu")
            settings.proteinGPerKg = 1.8
            try store.setState(settings: settings, target: Target(avgKcal: 2350, proteinG: 140, fatG: 65), phase: nil, checkin: nil, expenditure: nil)
            try store.setText("reminders", "{}")
            before = try store.snapshot()
            outbox = try store.outbox()
            actions = try store.actions()
        }
        let again = try FoodStore(url: url)
        XCTAssertEqual(try again.snapshot(), before)
        XCTAssertEqual(try again.outbox(), outbox)
        XCTAssertEqual(try again.actions(), actions)
        XCTAssertEqual(try again.seq(), 41)
        XCTAssertEqual(try again.text("reminders"), "{}")
        XCTAssertEqual(before.foods.count, 1)
        XCTAssertEqual(before.meals.count, 1)
        XCTAssertEqual(before.entries.count, 1)
        XCTAssertEqual(before.doses.count, 1)
        XCTAssertEqual(before.outboxCount, 4)
        XCTAssertEqual(before.settings.units, "metric")
        XCTAssertEqual(before.target?.avgKcal, 2350)
    }

    func testReadingsAreDroppedOnceFuelHasThem() throws {
        let store = try FoodStore()
        try store.send(.weight, id: "w-1", WeightReading(id: "w-1", at: "2026-03-02T07:00:00+00:00", kg: 81.8), now: now)
        try store.send(.waist, id: "t-1", WaistReading(id: "t-1", at: "2026-03-02T07:00:00+00:00", cm: 88.5), now: now)
        try store.send(
            .intakeExt, id: "x-1",
            IntakeExt(id: "x-1", day: "2026-03-02", nutrient: "vitamin_c", amount: 90, unit: "mg", sourceName: "Acme Tracker"), now: now)
        try store.save(Fixture.lentils, now: now)
        XCTAssertEqual(Set(try store.outbox().map(\.type)), [.weight, .waist, .intakeExt, .food])
        XCTAssertEqual(try store.outbox().count, 4)
        XCTAssertEqual(try Fixture.object(try XCTUnwrap(try store.json(.weight, id: "w-1")))["kg"] as? Double, 81.8)
        XCTAssertEqual(try Fixture.object(try XCTUnwrap(try store.json(.intakeExt, id: "x-1")))["source_name"] as? String, "Acme Tracker")

        try store.settle(sent: try store.outbox(), actions: [], seq: 4, at: now)
        XCTAssertNil(try store.json(.weight, id: "w-1"))
        XCTAssertNil(try store.json(.waist, id: "t-1"))
        XCTAssertNil(try store.json(.intakeExt, id: "x-1"))
        // A record the phone keeps is still there.
        XCTAssertNotNil(try store.json(.food, id: Fixture.lentils.id))
        XCTAssertEqual(try store.outbox().count, 0)
    }

    func testStateFromFuelIsKeptAndANilClearsIt() throws {
        let store = try FoodStore()
        XCTAssertEqual(try store.snapshot().settings, FoodSettings())
        XCTAssertNil(try store.snapshot().target)
        let settings = FoodSettings(units: "metric", diet: "vegetarian", trainingDays: "tue")
        let expenditure = ExpenditureNow(day: "2026-03-02", kcal: 2700, known: true, provisional: false, held: nil, trendKg: 81.8)
        try store.setState(
            settings: settings, target: Target(avgKcal: 2350, proteinG: 140, fatG: 65), phase: nil, checkin: nil, expenditure: expenditure)
        var s = try store.snapshot()
        XCTAssertEqual(s.settings, settings)
        XCTAssertEqual(s.target, Target(avgKcal: 2350, proteinG: 140, fatG: 65))
        XCTAssertEqual(s.expenditure, expenditure)
        // No settings in an answer keeps the ones held; the rest clear.
        try store.setState(settings: nil, target: nil, phase: nil, checkin: nil, expenditure: nil)
        s = try store.snapshot()
        XCTAssertEqual(s.settings, settings)
        XCTAssertNil(s.target)
        XCTAssertNil(s.expenditure)
        XCTAssertEqual(s.outboxCount, 0)
    }
}
