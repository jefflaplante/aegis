import XCTest
@testable import AegisFood

/// Apple Health as the model sees it: what was written under each id,
/// and what was removed, in order.
private final class FakeHealth: FoodHealth, @unchecked Sendable {
    struct Write: Equatable {
        var id: String
        var at: Date
        var nutrients: Nutrients
        var drinks: Double?
    }

    private let lock = NSLock()
    private var written: [Write] = []
    private var gone: [String] = []

    var writes: [Write] { lock.withLock { written } }
    var removed: [String] { lock.withLock { gone } }

    func write(id: String, at: Date, nutrients: Nutrients, drinks: Double?) async {
        lock.withLock { written.append(Write(id: id, at: at, nutrients: nutrients, drinks: drinks)) }
    }

    func remove(id: String) async {
        lock.withLock { gone.append(id) }
    }
}

/// Drinks through the model: the day's end, the builder, the Drinks
/// section, the settings, Apple Health and the sync answer. The model
/// takes "today" in the device's own zone, so the clock here is given in
/// that zone: the tests hold wherever they run.
@MainActor
final class DrinkModelTests: XCTestCase {
    private func local(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        FoodTime.calendar().date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour, minute: minute))!
    }

    private func make(_ store: FoodStore, gateway: FoodGateway? = nil, health: FoodHealth? = nil, now: Date) -> FoodModel {
        FoodModel(store: store, gateway: gateway, health: health, now: { now })
    }

    /// Waits for work the model started and did not wait for.
    private func until(_ what: String, _ done: () -> Bool) async {
        for _ in 0..<200 where !done() { try? await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(done(), what)
    }

    private func rye() -> DrinkDraft {
        var draft = DrinkDraft(kind: .spirit)
        draft.name = "Acme rye"
        return draft
    }

    // MARK: The day's end

    func testBeforeTheDaysEndTodayIsStillTheDayBefore() throws {
        let store = try Fixture.store()
        try store.save(Fixture.magnesium, now: local(4, 8))
        // 01:30 on Thursday 5 March. The day ends at 04:00 unless fuel
        // says otherwise.
        let now = local(5, 1, 30)
        let model = make(store, now: now)
        XCTAssertEqual(model.dayEnd, 240)
        XCTAssertEqual(model.today, "2026-03-04")

        // Food, a supplement and the day's mark all go to Wednesday.
        model.add(PlateItem(.quick(name: "Acme oat bar", nutrients: ["kcal": 210])))
        model.logPlate()
        XCTAssertEqual(model.todayEntries.map(\.name), ["Acme oat bar"])
        XCTAssertEqual(model.todayEntries.map(\.day), ["2026-03-04"])
        XCTAssertEqual(model.todayEntries.compactMap { FoodTime.date(stamp: $0.at) }, [now])
        // Late at night what is due now is the bed slot, not the morning's.
        XCTAssertEqual(model.dueNow.map(\.slot), ["bed"])
        model.take(try XCTUnwrap(model.dueNow.first))
        XCTAssertEqual(model.snapshot.doses.map(\.day), ["2026-03-04"])
        XCTAssertEqual(model.snapshot.doses.compactMap { FoodTime.date(stamp: $0.at) }, [now])
        model.setComplete(true)
        XCTAssertEqual(model.snapshot.days.keys.sorted(), ["2026-03-04"])
        // A time chosen on the plate: 03:59 is Wednesday, 04:00 Thursday.
        model.add(PlateItem(.quick(name: "Acme trail mix", nutrients: ["kcal": 180])))
        model.logPlate(at: local(5, 3, 59))
        model.add(PlateItem(.quick(name: "Acme banana", nutrients: ["kcal": 105])))
        model.logPlate(at: local(5, 4, 0))
        XCTAssertEqual(model.snapshot.entries(on: "2026-03-04").map(\.name), ["Acme oat bar", "Acme trail mix"])
        XCTAssertEqual(model.snapshot.entries(on: "2026-03-05").map(\.name), ["Acme banana"])
        // "Again" is now: Wednesday.
        model.again(try XCTUnwrap(model.snapshot.entries(on: "2026-03-05").first))
        XCTAssertEqual(model.snapshot.entries(on: "2026-03-04").count, 3)

        // The owner moves the day's end to midnight: it is Thursday now,
        // and what was logged stays where it was.
        model.setDayEnd(minutes: 0)
        XCTAssertEqual(model.dayEnd, 0)
        XCTAssertEqual(model.today, "2026-03-05")
        XCTAssertEqual(model.snapshot.entries(on: "2026-03-04").count, 3)
        XCTAssertEqual(model.dueNow.map(\.slot), [])
        let action = try XCTUnwrap(try store.actions().last)
        XCTAssertEqual(action.tool, "settings_set")
        XCTAssertEqual(try Fixture.object(action.args) as? [String: String], ["day_end": "00:00"])
        // Out of range is brought in: a day ends between 00:00 and 12:00.
        model.setDayEnd(minutes: 900)
        XCTAssertEqual(model.snapshot.settings.dayEnd, "12:00")
        model.setDayEnd(minutes: -30)
        XCTAssertEqual(model.snapshot.settings.dayEnd, "00:00")
    }

    func testAfterTheDaysEndTodayIsTheDate() throws {
        let model = make(try Fixture.store(), now: local(5, 4, 0))
        XCTAssertEqual(model.today, "2026-03-05")
    }

    // MARK: The builder

    func testTheBuilderLogsADrinkAndItsFoodIsSavedTheFirstTime() throws {
        let store = try Fixture.store()
        let now = local(4, 21, 15)
        let model = make(store, now: now)
        XCTAssertEqual(model.snapshot.foods.count, 4)

        model.log(drink: rye())
        XCTAssertNil(model.problem)
        let food = try XCTUnwrap(model.snapshot.foods.values.first { $0.drink != nil })
        XCTAssertEqual(food.name, "Acme rye")
        let first = try XCTUnwrap(model.todayEntries.first)
        XCTAssertEqual(first.kind, "food")
        XCTAssertEqual(first.foodID, food.id)
        XCTAssertEqual(first.grams, 41.34)
        XCTAssertEqual(first.source, "device")
        assertNutrients(first.nutrients, ["alcohol_g": 15.62, "carbs": 0, "kcal": 109.35])
        XCTAssertTrue(first.isDrink)
        // Both wait for fuel, which takes foods before the entries that use them.
        XCTAssertEqual(try store.outbox().count, 2)
        XCTAssertEqual(Set(try store.outbox().map(\.type)), [.food, .entry])
        // As it goes to fuel: `drink`, `partial`, and kcal and alcohol_g
        // per 100 g, which fuel refuses a drink food without.
        let sent = try Fixture.object(try XCTUnwrap(try store.json(.food, id: food.id)))
        XCTAssertEqual(sent["drink"] as? [String: Double], ["ml": 44, "abv": 45])
        XCTAssertEqual(sent["partial"] as? Bool, true)
        XCTAssertEqual(sent["source"] as? String, "mine")
        let per = try XCTUnwrap(sent["per_100g"] as? [String: Double])
        XCTAssertEqual(per["alcohol_g"] ?? 0, 37.79, accuracy: 0.005)
        XCTAssertEqual(per["kcal"] ?? 0, 264.51, accuracy: 0.005)

        // The same drink again, and by weight: no second food.
        model.log(drink: rye())
        var weighed = rye()
        weighed.grams = 41
        model.log(drink: weighed)
        XCTAssertEqual(model.snapshot.foods.values.filter { $0.drink != nil }.count, 1)
        XCTAssertEqual(model.todayEntries.compactMap(\.grams).sorted(), [41, 41.34, 41.34])
        XCTAssertEqual(Set(model.todayEntries.map(\.foodID)), [food.id])
        // 41 g of it: 37.79 × 0.41 = 15.49 g of alcohol.
        XCTAssertEqual(model.todayEntries.first { $0.grams == 41 }?.nutrients.alcohol ?? 0, 15.49, accuracy: 0.005)

        // Today's alcohol: 15.62 + 15.62 + 15.49 = 46.73 g in three drinks.
        XCTAssertEqual(model.todayDrinks, Drinks.Day(alcoholG: 46.73, entries: 3))
        // It is in the day's energy like anything else: 109.35 × 2 +
        // 264.51 × 0.41 = 327.15.
        XCTAssertEqual(model.todayTotals.totals.kcal, 327.15, accuracy: 0.011)
    }

    func testADrinkPutOnThePlateIsSavedWhenThePlateIsLogged() throws {
        let store = try Fixture.store()
        let model = make(store, now: local(4, 21, 15))
        var ale = DrinkDraft(kind: .beer)
        ale.name = "Acme pale ale"
        ale.abv = 5.2
        ale.carbs = 12.8
        model.add(try XCTUnwrap(ale.plateItem(in: model.snapshot.foods)))
        // On the plate only: nothing is saved or queued yet.
        XCTAssertEqual(model.snapshot.foods.count, 4)
        XCTAssertEqual(try store.outbox(), [])

        model.logPlate()
        let food = try XCTUnwrap(model.snapshot.foods.values.first { $0.drink != nil })
        XCTAssertEqual(food.drink, DrinkServing(ml: 355, abv: 5.2))
        XCTAssertNil(food.partial)
        XCTAssertEqual(Set(try store.outbox().map(\.type)), [.food, .entry])
        // 351.75 g of it: 14.56 g of alcohol, 12.8 g of carbohydrate, 153 kcal.
        let entry = try XCTUnwrap(model.todayEntries.first)
        XCTAssertEqual(entry.foodID, food.id)
        XCTAssertEqual(entry.nutrients.alcohol, 14.56, accuracy: 0.01)
        XCTAssertEqual(entry.nutrients.carbs, 12.8, accuracy: 0.01)
        XCTAssertEqual(entry.nutrients.kcal, 153.15, accuracy: 0.05)
    }

    // MARK: The Drinks section

    func testOneMoreAndOneLess() throws {
        let store = try Fixture.store()
        let evening = local(3, 20)
        try store.save(
            [Entry(
                id: "wine", day: "2026-03-03", at: FoodTime.stamp(evening), kind: "quick", name: "Acme red wine",
                nutrients: ["kcal": 127, "carbs": 3.8, "alcohol_g": 15.98], estimate: true, source: "agent")],
            now: evening)
        let now = local(4, 21)
        let model = make(store, now: now)
        let wine = try XCTUnwrap(model.recentDrinks.first)
        XCTAssertEqual(model.recentDrinks.count, 1)
        XCTAssertEqual(wine.entry.id, "wine")
        XCTAssertEqual(wine.today, [])

        // Minus with none today does nothing.
        model.oneLess(wine)
        XCTAssertEqual(model.snapshot.entries.filter { !$0.isDeleted }.count, 1)

        // Plus logs one more now: the owner's own line, not an estimate.
        model.oneMore(wine)
        model.oneMore(wine)
        XCTAssertEqual(model.recentDrinks.count, 1)
        XCTAssertEqual(model.recentDrinks[0].today.count, 2)
        XCTAssertEqual(model.todayEntries.map(\.name), ["Acme red wine", "Acme red wine"])
        XCTAssertEqual(Set(model.todayEntries.map(\.source)), ["device"])
        XCTAssertEqual(model.todayEntries.map(\.isEstimate), [false, false])
        XCTAssertEqual(model.todayEntries.compactMap { FoodTime.date(stamp: $0.at) }, [now, now])
        XCTAssertEqual(model.todayDrinks.alcoholG, 31.96)

        // Minus removes the latest one logged today, and never an earlier day's.
        model.oneLess(wine)
        XCTAssertEqual(model.todayEntries.count, 1)
        model.oneLess(model.recentDrinks[0])
        XCTAssertEqual(model.todayEntries.count, 0)
        model.oneLess(model.recentDrinks[0])
        XCTAssertEqual(model.snapshot.entries(on: "2026-03-03").map(\.id), ["wine"])
        XCTAssertEqual(model.snapshot.entries.filter(\.isDeleted).count, 2)
    }

    func testCopyLeavesDrinksOutUnlessAsked() throws {
        let store = try Fixture.store()
        let yesterday = local(3, 19)
        try store.save(
            [
                Entry(id: "dinner", day: "2026-03-03", at: FoodTime.stamp(yesterday), kind: "quick", name: "Acme salmon plate", nutrients: ["kcal": 500]),
                Entry(
                    id: "ale", day: "2026-03-03", at: FoodTime.stamp(yesterday.addingTimeInterval(1800)), kind: "quick", name: "Acme pale ale",
                    nutrients: ["kcal": 153.15, "carbs": 12.8, "alcohol_g": 14.56]),
            ], now: yesterday)
        let model = make(store, now: local(4, 12))
        XCTAssertEqual(model.drinksLeftOut(from: "2026-03-03"), 1)
        XCTAssertEqual(model.drinksLeftOut(from: "2026-03-03", hours: 0...10), 0)
        // The switch is off: the dinner comes, the ale does not.
        XCTAssertEqual(model.copy(from: "2026-03-03"), 1)
        XCTAssertEqual(model.todayEntries.map(\.copiedFrom), ["dinner"])
        XCTAssertEqual(model.todayDrinks.alcoholG, 0)
        // On: the ale too, and the dinner is not copied twice.
        XCTAssertEqual(model.copy(from: "2026-03-03", includeDrinks: true), 1)
        XCTAssertEqual(model.todayEntries.map(\.copiedFrom), ["dinner", "ale"])
        XCTAssertEqual(model.drinksLeftOut(from: "2026-03-03"), 0)
    }

    // MARK: Settings

    func testDrinkSettingsGoToFuelAsSettingsSet() async throws {
        let store = try Fixture.store()
        let fake = FakeFuel()
        let model = make(store, gateway: fake, now: local(4, 12))
        XCTAssertEqual(model.snapshot.settings.standardDrinkG, 14)
        XCTAssertTrue(model.snapshot.settings.makesRoom)
        XCTAssertFalse(model.snapshot.settings.agentReadsDrinks)

        // Pressed down four times: one change goes, the last.
        for g in [13.0, 12, 11, 10] { model.setStdDrink(g) }
        XCTAssertEqual(model.snapshot.settings.standardDrinkG, 10)
        XCTAssertEqual(try store.actions().count, 1)
        model.setMakesRoom(false)
        model.setDayEnd(minutes: 330)
        model.setAgentReadDrinks(false)
        model.setAgentMentionDrinks(true)
        XCTAssertFalse(model.snapshot.settings.makesRoom)
        XCTAssertEqual(model.dayEnd, 330)
        XCTAssertEqual(model.snapshot.outboxCount, 5)
        // A diet change waiting beside them is not theirs to replace.
        model.setDiet("vegetarian")
        model.setMakesRoom(true)
        XCTAssertEqual(try store.actions().count, 6)

        await model.sync()
        XCTAssertNil(model.problem)
        XCTAssertEqual(Set(fake.actions.compactMap { $0["tool"] as? String }), ["settings_set"])
        var sent: [String: Any] = [:]
        for action in fake.actions { sent.merge((action["args"] as? [String: Any]) ?? [:]) { _, new in new } }
        XCTAssertEqual(sent["std_drink_g"] as? Double, 10)
        XCTAssertEqual(sent["alcohol_room"] as? String, "carbs_then_fat")
        XCTAssertEqual(sent["day_end"] as? String, "05:30")
        XCTAssertEqual(sent["agent_read_drinks"] as? Bool, false)
        XCTAssertEqual(sent["agent_mention_drinks"] as? Bool, true)
        XCTAssertEqual(sent["diet"] as? String, "vegetarian")
        XCTAssertEqual(try store.actions(), [])
        // What fuel answers is what the phone then holds.
        let settings = model.snapshot.settings
        XCTAssertEqual(settings.stdDrinkG, 10)
        XCTAssertEqual(settings.alcoholRoom, "carbs_then_fat")
        XCTAssertEqual(settings.dayEnd, "05:30")
        XCTAssertEqual(settings.agentReadDrinks, false)
        XCTAssertEqual(settings.agentMentionDrinks, true)

        // A standard drink is from 5 to 30 g.
        model.setStdDrink(2)
        XCTAssertEqual(model.snapshot.settings.stdDrinkG, 5)
        model.setStdDrink(44)
        XCTAssertEqual(model.snapshot.settings.stdDrinkG, 30)
    }

    // MARK: The sync answer

    func testTheAnswersSettingsAndRoomAreKept() async throws {
        let store = try Fixture.store()
        let fake = FakeFuel()
        fake.settings["std_drink_g"] = 10
        fake.settings["day_end"] = "03:00"
        fake.settings["agent_read_drinks"] = true
        let now = local(4, 21)
        let model = make(store, gateway: fake, now: now)
        // An ale tonight: 14.56 g, 101.92 kcal from alcohol.
        model.log([Entry(
            id: "ale", day: model.today, at: FoodTime.stamp(now), kind: "quick", name: "Acme pale ale",
            nutrients: ["kcal": 153.15, "carbs": 12.8, "alcohol_g": 14.56])])
        // Before any answer there is no room to show.
        XCTAssertNil(model.todayRoom)

        // fuel: the day it is on, and 101.92 / 4 = 25.48 g off carbs.
        fake.day = "2026-03-04"
        fake.room = ["alcohol_kcal": 101.92, "carbs_g": 247.52, "fat_g": 65, "from_carbs_g": 25.48, "from_fat_g": 0]
        await model.sync()
        XCTAssertNil(model.problem)
        XCTAssertEqual(model.snapshot.settings.standardDrinkG, 10)
        XCTAssertEqual(model.dayEnd, 180)
        XCTAssertTrue(model.snapshot.settings.agentReadsDrinks)
        XCTAssertEqual(
            model.todayRoom,
            DayRoom(day: "2026-03-04", alcoholKcal: 101.92, carbsG: 247.52, fatG: 65, fromCarbsG: 25.48, fromFatG: 0))
        // The stored target is not the room's: fuel never moves it.
        XCTAssertNil(model.snapshot.target)

        // Another one logged since: the answer is no longer for what the
        // phone holds, so it is not shown until fuel answers again.
        model.oneMore(try XCTUnwrap(model.recentDrinks.first))
        XCTAssertNil(model.todayRoom)
        fake.room = ["alcohol_kcal": 203.84, "carbs_g": 222.04, "fat_g": 65, "from_carbs_g": 50.96, "from_fat_g": 0]
        await model.sync()
        XCTAssertEqual(model.todayRoom?.fromCarbsG, 50.96)
        // Making room switched off on this phone: nothing to show, at once.
        model.setMakesRoom(false)
        XCTAssertNil(model.todayRoom)
        model.setMakesRoom(true)

        // An answer with no room (no alcohol that day, or room off) clears it.
        fake.room = nil
        await model.sync()
        XCTAssertNil(model.snapshot.room)
        // An answer for another day is not today's.
        try store.setState(
            settings: nil, target: nil, phase: nil, checkin: nil, expenditure: nil,
            room: DayRoom(day: "2026-03-03", alcoholKcal: 203.84, carbsG: 222.04, fatG: 65, fromCarbsG: 50.96, fromFatG: 0))
        model.reload()
        XCTAssertNotNil(model.snapshot.room)
        XCTAssertNil(model.todayRoom)
    }

    // MARK: Apple Health

    func testADrinkIsWrittenToHealthAsStandardDrinksAndRewrittenAndRemoved() async throws {
        let store = try Fixture.store()
        let health = FakeHealth()
        let now = local(4, 21, 15)
        let model = make(store, health: health, now: now)

        // 44 ml of rye: 15.62 g of alcohol, 15.62 / 14 = 1.12 standard drinks.
        model.log(drink: rye())
        await until("the drink is written") { health.writes.count == 1 }
        let entry = try XCTUnwrap(model.todayEntries.first)
        let first = health.writes[0]
        XCTAssertEqual(first.id, entry.id)
        XCTAssertEqual(first.at, now)
        XCTAssertEqual(first.drinks, 1.12)
        // Its energy and carbohydrate go with it, for the dietary samples.
        assertNutrients(first.nutrients, ["alcohol_g": 15.62, "carbs": 0, "kcal": 109.35])

        // Twice the amount: written again under the same id, 31.24 / 14 = 2.23.
        model.setAmount(entry, factor: 2)
        await until("the change is written") { health.writes.count == 2 }
        XCTAssertEqual(health.writes[1].id, entry.id)
        XCTAssertEqual(health.writes[1].drinks, 2.23)
        XCTAssertEqual(health.writes[1].nutrients.kcal, 218.7, accuracy: 0.011)

        // Food is written with no drinks, and so is food with a little
        // alcohol in it, and a supplement.
        model.add(PlateItem(.quick(name: "Acme tiramisu", nutrients: ["kcal": 300, "carbs": 30, "alcohol_g": 1.2])))
        model.add(PlateItem(.food(Fixture.salmon, grams: 150)))
        model.logPlate()
        await until("the food is written") { health.writes.count == 4 }
        XCTAssertEqual(health.writes[2...].map(\.drinks), [nil, nil])
        try store.save(Fixture.omega, now: now)
        model.reload()
        model.take(try XCTUnwrap(model.dueToday.first))
        await until("the dose is written") { health.writes.count == 5 }
        XCTAssertNil(health.writes[4].drinks)

        // A standard drink of 10 g: the next one is 15.62 / 10 = 1.56.
        model.setStdDrink(10)
        model.oneMore(try XCTUnwrap(model.recentDrinks.first { $0.entry.id == entry.id }))
        await until("one more is written") { health.writes.count == 6 }
        XCTAssertEqual(health.writes[5].drinks, 3.12, "one more of the doubled pour: 31.24 / 10")
        XCTAssertNotEqual(health.writes[5].id, entry.id)

        // Removed here: removed there, by the entry's id.
        model.remove(try XCTUnwrap(model.snapshot.entries.first { $0.id == entry.id }))
        await until("the removal reaches Health") { health.removed == [entry.id] }
        // Minus on the Drinks section removes the one it logged.
        model.oneLess(try XCTUnwrap(model.recentDrinks.first))
        await until("one less reaches Health") { health.removed.count == 2 }
        XCTAssertEqual(health.removed.last, health.writes[5].id)
    }

    // MARK: Reminders

    func testAReminderBeforeTheDaysEndBelongsToTheDayBefore() throws {
        let zone = Fixture.la
        let store = try FoodStore()
        try store.save(Fixture.magnesium, now: Fixture.at(2, 8, zone: zone))
        // The bed reminder was delivered at 00:30 on Tuesday 3 March:
        // "Taken" records Monday's dose.
        let delivered = Fixture.at(3, 0, 30, zone: zone)
        XCTAssertTrue(SupplementReminders.handle(
            action: ReminderPlan.takenAction, userInfo: ["food_slot": "bed"], delivered: delivered, store: store,
            now: Fixture.at(3, 7, 0, zone: zone), zone: zone))
        XCTAssertEqual(try store.snapshot().doses.map(\.day), ["2026-03-02"])
        // With a day that ends at midnight it is Tuesday's.
        var settings = FoodSettings()
        settings.dayEnd = "00:00"
        try store.setSettings(settings)
        XCTAssertTrue(SupplementReminders.handle(
            action: ReminderPlan.takenAction, userInfo: ["food_slot": "bed"], delivered: delivered, store: store,
            now: Fixture.at(3, 7, 0, zone: zone), zone: zone))
        XCTAssertEqual(try store.snapshot().doses.map(\.day).sorted(), ["2026-03-02", "2026-03-03"])

        // The plan: a bed reminder set for 00:30. At 22:00 on Monday,
        // with Monday's magnesium recorded, the one at 00:30 on Tuesday
        // is Monday's and must not fire: Tuesday's weekly reminder gives
        // way to the monthly ones that skip that day.
        var times = ReminderSettings()
        times.slots["bed"] = .init(hour: 0, minute: 30)
        var snapshot = FoodSnapshot()
        snapshot.supplements = [Fixture.magnesium]
        snapshot.doses = [Dose(id: "m", supplementID: Fixture.magnesium.id, day: "2026-03-02", slot: "bed", at: "2026-03-02T21:40:00-08:00")]
        let monday = Fixture.at(2, 22, 0, zone: zone)
        let plan = ReminderPlan.schedule(from: monday, snapshot: snapshot, settings: times, zone: zone).map(\.id)
        XCTAssertFalse(plan.contains("food.supplements.w3.bed"))
        XCTAssertTrue(plan.contains("food.supplements.w3o2.bed"))
        XCTAssertFalse(plan.contains("food.supplements.w3o1.bed"), "3 March is the first Tuesday")
        XCTAssertFalse(plan.contains(ReminderPlan.id(day: "2026-03-03", slot: "bed")), "nothing is open")
        XCTAssertTrue(plan.contains("food.supplements.w4.bed"))
        // With a day that ends at midnight, 00:30 on Tuesday is
        // Tuesday's, which has nothing recorded: the weekly one stays.
        snapshot.settings.dayEnd = "00:00"
        let calendar = ReminderPlan.schedule(from: monday, snapshot: snapshot, settings: times, zone: zone).map(\.id)
        XCTAssertTrue(calendar.contains("food.supplements.w3.bed"))
    }

    // MARK: The demo

    func testTheDemoHasSomeEveningsWithADrink() throws {
        let store = try FoodStore()
        // Wednesday 4 March 2026, 21:00 UTC.
        let now = Fixture.at(4, 21, 0)
        try FoodDemo.load(into: store, now: now, zone: Fixture.utc)
        let s = try store.snapshot()
        let drinks = s.foods.values.filter { $0.drink != nil }.sorted { $0.name < $1.name }
        XCTAssertEqual(drinks.map(\.name), ["Acme pale ale", "Acme red wine", "Acme rye"])
        XCTAssertEqual(drinks.map(\.partial), [nil, nil, true])
        XCTAssertTrue(drinks.allSatisfy { $0.per100g["kcal"] != nil && $0.per100g.alcohol > 0 })

        let withDrinks = s.loggedDays.filter { s.drinks(on: $0).entries > 0 }
        XCTAssertGreaterThanOrEqual(withDrinks.count, 6)
        XCTAssertLessThan(withDrinks.count, s.loggedDays.count - 6, "most days have none")
        XCTAssertTrue(s.entries.filter(\.isDrink).allSatisfy { $0.name.hasPrefix("Acme ") })
        // One was poured after midnight and counts toward the evening before.
        let late = try XCTUnwrap(s.entries.first { $0.isDrink && FoodTime.day(FoodTime.date(stamp: $0.at) ?? now, zone: Fixture.utc) > $0.day })
        XCTAssertEqual(late.day, "2026-02-25")
        XCTAssertEqual(late.at, "2026-02-26T00:40:00+00:00")
        // One was poured on a scale: 41 g.
        XCTAssertTrue(s.entries.contains { $0.isDrink && $0.grams == 41 })

        // This evening has an ale, and room made for it: 14.56 g is
        // 101.92 kcal, 25.48 g off a training day's 339 g of carbs.
        XCTAssertEqual(s.entries(on: "2026-03-04").filter(\.isDrink).map(\.name), ["Acme pale ale"])
        XCTAssertEqual(s.drinks(on: "2026-03-04").alcoholG, 14.56, accuracy: 0.011)
        let room = try XCTUnwrap(s.room)
        XCTAssertEqual(room.day, "2026-03-04")
        XCTAssertEqual(room.fromCarbsG, 25.48, accuracy: 0.02)
        XCTAssertEqual(room.carbsG, 339 - room.fromCarbsG, accuracy: 1e-9)
        XCTAssertEqual(room.fatG, 65)
        XCTAssertEqual(room.fromFatG, 0)
        XCTAssertEqual(s.settings.dayEnd, "04:00")
        XCTAssertEqual(s.settings.agentMentionDrinks, false)
        XCTAssertEqual(s.outboxCount, 0)

        // At lunch time the day has no drink yet, and no room.
        let noon = try FoodStore()
        try FoodDemo.load(into: noon, now: Fixture.at(4, 14, 0), zone: Fixture.utc)
        XCTAssertEqual(try noon.snapshot().drinks(on: "2026-03-04"), Drinks.Day(alcoholG: 0, entries: 0))
        XCTAssertNil(try noon.snapshot().room)
        // At 01:00 the demo's today is still the day before.
        let night = try FoodStore()
        try FoodDemo.load(into: night, now: Fixture.at(5, 1, 0), zone: Fixture.utc)
        XCTAssertEqual(try night.snapshot().loggedDays.first, "2026-03-04")
        XCTAssertEqual(try night.snapshot().room?.day, "2026-03-04")
    }
}
