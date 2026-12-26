import XCTest
@testable import AegisFood

/// The model reads the clock it is given, but takes "today" in the
/// device's own zone and has no way to be handed one. So these tests fix
/// the clock and ask the model which day that is (`model.today`) instead
/// of naming a date: they hold in any zone.
@MainActor
final class ModelTests: XCTestCase {
    private func make(_ store: FoodStore, gateway: FoodGateway? = nil, now: Date = Fixture.at(4, 20)) -> FoodModel {
        FoodModel(store: store, gateway: gateway, now: { now })
    }

    /// Library only: a scanned product is saved as one of the owner's
    /// foods, queued for fuel, and nothing goes on the plate.
    func testSavingAScannedProductAddsAFoodAndLeavesThePlateEmpty() async throws {
        let store = try Fixture.store()
        let fuel = FakeFuel()
        let bar = Food(
            id: Fixture.id(1, 9), name: "Acme oat bar", brand: "Acme", source: "off", barcode: "0000000000031",
            serving: [Serving(label: "1 bar", grams: 40)], per100g: ["kcal": 400, "protein": 10, "carbs": 60, "fat": 12],
            confirmed: false)
        fuel.product = Hit(
            kind: "ref", id: bar.id, name: bar.name, food: bar, meal: nil, nutrients: bar.nutrients(grams: 40), grams: 40,
            servings: nil, uses: nil, conflicts: nil)
        let model = make(store, gateway: fuel)
        let before = model.snapshot.foods.count

        guard case .found(let hit) = await model.scan("0000000000031") else { return XCTFail("the product was not found") }
        XCTAssertFalse(model.inLibrary(hit))
        model.save(try XCTUnwrap(hit.food))

        XCTAssertEqual(model.plate, [])
        XCTAssertNil(model.problem)
        XCTAssertEqual(model.snapshot.foods.count, before + 1)
        XCTAssertEqual(model.snapshot.foods[bar.id]?.barcode, "0000000000031")
        XCTAssertEqual(model.todayEntries, [])
        XCTAssertEqual(try store.outbox().map(\.type), [.food])

        // The next scan of it is answered from the phone, as the owner's.
        fuel.offline = true
        guard case .found(let again) = await model.scan("0000000000031") else { return XCTFail("the saved food was not found") }
        XCTAssertEqual(again.kind, "food")
        XCTAssertTrue(model.inLibrary(again))
        XCTAssertEqual(model.plate, [])
    }

    func testLogPlateMakesEntriesAndClearsThePlate() throws {
        let store = try Fixture.store()
        let now = Fixture.at(4, 20)
        let model = make(store, now: now)
        XCTAssertEqual(model.todayEntries, [])
        // Nothing on the plate: nothing is logged.
        model.logPlate()
        XCTAssertEqual(model.snapshot.outboxCount, 0)

        model.add(PlateItem(.food(Fixture.salmon, grams: 150)))
        model.add(Plate.plateItem(try XCTUnwrap(model.snapshot.meals.first), servings: 1, foods: model.snapshot.foods))
        model.add(PlateItem(.quick(name: "Acme oat bar", nutrients: ["kcal": 210, "protein": 8, "carbs": 30, "fat": 6])))
        XCTAssertEqual(model.plate.count, 3)
        // Salmon 300 + bowl 355 + bar 210 = 865 kcal.
        XCTAssertEqual(Plate.total(model.plate).kcal, 865, accuracy: 0.005)

        model.logPlate()
        XCTAssertEqual(model.plate, [])
        XCTAssertNil(model.problem)
        let entries = model.todayEntries
        XCTAssertEqual(Set(entries.map(\.kind)), ["food", "meal", "quick"])
        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(Set(entries.map(\.day)), [model.today])
        XCTAssertEqual(entries.compactMap { FoodTime.date(stamp: $0.at) }, [now, now, now])
        XCTAssertEqual(Set(entries.map(\.source)), ["device"])
        XCTAssertEqual(model.todayTotals.entries, 3)
        XCTAssertEqual(model.todayTotals.totals.kcal, 865, accuracy: 0.005)
        XCTAssertEqual(entries.first { $0.kind == "meal" }?.mealRev, 1)
        XCTAssertEqual(entries.first { $0.kind == "meal" }?.items?.map(\.grams), [150, 100, 5])
        // In the store, and waiting for fuel.
        XCTAssertEqual(try store.snapshot().entries.count, 3)
        XCTAssertEqual(try store.outbox().map(\.type), [.entry, .entry, .entry])
        XCTAssertEqual(model.snapshot.outboxCount, 3)

        // Logged at a time of the owner's choosing.
        model.add(PlateItem(.quick(name: "Acme trail mix", nutrients: ["kcal": 180])))
        model.logPlate(at: now.addingTimeInterval(-3600))
        XCTAssertEqual(model.plate, [])
        XCTAssertEqual(
            try store.snapshot().entries.first { $0.name == "Acme trail mix" }.flatMap { FoodTime.date(stamp: $0.at) },
            now.addingTimeInterval(-3600))
    }

    func testAHitGoesOnThePlate() throws {
        let store = try Fixture.store()
        let model = make(store)
        let hits = LocalSearch.hits("acme", in: model.snapshot)
        model.add(try XCTUnwrap(hits.first { $0.kind == "meal" }))
        model.add(try XCTUnwrap(hits.first { $0.id == Fixture.lentils.id }))
        XCTAssertEqual(model.plate.map(\.name), ["Acme lentil bowl", "Acme lentils"])
        // One serving of the bowl, 355 kcal; one 200 g cup of lentils, 240.
        XCTAssertEqual(model.plate[0].nutrients.kcal, 355, accuracy: 0.005)
        XCTAssertEqual(model.plate[1].nutrients.kcal, 240, accuracy: 0.005)
        XCTAssertEqual(model.snapshot.outboxCount, 0)

        // A reference food becomes the owner's the first time it is used.
        let ref = Food(id: "usda:0000001", name: "Acme tofu", source: "usda", sourceRef: "usda:0000001", per100g: ["kcal": 140])
        model.add(Hit(kind: "ref", id: ref.id, name: ref.name, food: ref, meal: nil, nutrients: nil, grams: 50, servings: nil, uses: nil, conflicts: nil))
        XCTAssertEqual(model.plate.last?.nutrients, ["kcal": 70])
        XCTAssertEqual(model.snapshot.foods[ref.id]?.name, "Acme tofu")
        XCTAssertEqual(try store.outbox().map(\.type), [.food])
    }

    func testCopyReturnsHowManyWereCopied() throws {
        let store = try FoodStore()
        let now = Fixture.at(4, 20)
        let model = make(store, now: now)
        let yesterday = FoodTime.addDays(model.today, -1)
        let at = FoodTime.stamp(now.addingTimeInterval(-86400))
        var removed = Entry(id: "y3", day: yesterday, at: at, kind: "quick", name: "Acme trail mix", nutrients: ["kcal": 180])
        removed.deleted = true
        try store.save([
            Entry(id: "y1", day: yesterday, at: at, kind: "quick", name: "Acme oat bar", nutrients: ["kcal": 210]),
            Entry(id: "y2", day: yesterday, at: at, kind: "quick", name: "Acme lentil soup", nutrients: ["kcal": 240, "iron": 6]),
            removed,
        ], now: now)
        model.reload()

        XCTAssertEqual(model.copy(from: yesterday), 2)
        XCTAssertEqual(Set(model.todayEntries.compactMap(\.copiedFrom)), ["y1", "y2"])
        XCTAssertEqual(Set(model.todayEntries.map(\.source)), ["copy"])
        // 210 + 240 = 450 kcal today; yesterday is as it was.
        XCTAssertEqual(model.todayTotals.totals.kcal, 450)
        XCTAssertEqual(model.snapshot.totals(on: yesterday).totals.kcal, 450)
        // Again: nothing is copied twice.
        XCTAssertEqual(model.copy(from: yesterday), 0)
        XCTAssertEqual(model.todayEntries.count, 2)
        // A day with nothing on it.
        XCTAssertEqual(model.copy(from: FoodTime.addDays(model.today, -9)), 0)
        // Onto another day.
        let tomorrow = FoodTime.addDays(model.today, 1)
        XCTAssertEqual(model.copy(from: yesterday, to: tomorrow), 2)
        XCTAssertEqual(model.snapshot.entries(on: tomorrow).count, 2)
        XCTAssertEqual(model.todayEntries.count, 2)

        // One entry again, now.
        model.again(try XCTUnwrap(model.snapshot.entries(on: yesterday).first { $0.id == "y1" }))
        XCTAssertEqual(model.todayEntries.count, 3)
        XCTAssertEqual(model.todayTotals.totals.kcal, 660)
    }

    func testRemoveAndMarkTheDayComplete() throws {
        let store = try FoodStore()
        let model = make(store)
        model.log([
            Entry(id: "e1", day: model.today, at: FoodTime.stamp(Fixture.at(4, 19)), kind: "quick", name: "Acme oat bar", nutrients: ["kcal": 210]),
            Entry(id: "e2", day: model.today, at: FoodTime.stamp(Fixture.at(4, 20)), kind: "quick", name: "Acme lentil soup", nutrients: ["kcal": 240]),
        ])
        XCTAssertEqual(model.todayTotals.totals.kcal, 450)
        model.remove(model.todayEntries[0])
        XCTAssertEqual(model.todayEntries.map(\.id), ["e2"])
        XCTAssertEqual(model.todayTotals.totals.kcal, 240)
        XCTAssertEqual(model.snapshot.entries.count, 2)

        XCTAssertFalse(model.isComplete(model.today))
        model.setComplete(true)
        XCTAssertTrue(model.isComplete(model.today))
        XCTAssertEqual(model.snapshot.days[model.today]?.completedBy, "user")
        model.setComplete(false)
        XCTAssertFalse(model.isComplete(model.today))
    }

    func testTakeTakeAllAndUndo() throws {
        let store = try FoodStore()
        let now = Fixture.at(4, 20)
        for supplement in [Fixture.d3, Fixture.omega, Fixture.magnesium] { try store.save(supplement, now: now) }
        try store.settle(sent: try store.outbox(), actions: [], seq: nil, at: now)
        let model = make(store, now: now)
        XCTAssertEqual(
            model.dueToday.map { "\($0.slot) \($0.supplement.name)" },
            ["morning Acme algae omega-3", "morning Acme vitamin D3", "bed Acme magnesium"])
        XCTAssertEqual(model.dueToday.map(\.taken), [false, false, false])

        model.take(model.dueToday[1])
        XCTAssertEqual(model.dueToday.map(\.taken), [false, true, false])
        let dose = try XCTUnwrap(model.dueToday[1].dose)
        XCTAssertEqual(dose.supplementID, Fixture.d3.id)
        XCTAssertEqual(dose.day, model.today)
        XCTAssertEqual(dose.slot, "morning")
        XCTAssertEqual(dose.count, 1)
        XCTAssertEqual(FoodTime.date(stamp: dose.at), now)
        XCTAssertEqual(try store.outbox().map(\.type), [.dose])
        // 50 of vitamin D from the one softgel.
        XCTAssertEqual(model.todayTotals.totals, ["vitamin_d": 50])
        // A line already taken is not taken twice.
        model.take(model.dueToday[1])
        XCTAssertEqual(model.snapshot.doses.count, 1)

        // The rest of the morning: one more dose, not two.
        model.takeAll(slot: "morning")
        XCTAssertEqual(model.dueToday.map(\.taken), [true, true, false])
        XCTAssertEqual(model.snapshot.doses.count, 2)
        XCTAssertEqual(model.dueToday[1].dose, dose)
        // D3 50 vitamin D; omega-3 10 kcal and 1 g fat.
        XCTAssertEqual(model.todayTotals.totals, ["vitamin_d": 50, "kcal": 10, "fat": 1])
        // Nothing left in the slot: nothing more.
        model.takeAll(slot: "morning")
        XCTAssertEqual(model.snapshot.doses.count, 2)
        // A slot with nothing due.
        model.takeAll(slot: "midday")
        XCTAssertEqual(model.snapshot.doses.count, 2)

        model.undo(model.dueToday[1])
        XCTAssertEqual(model.dueToday.map(\.taken), [true, false, false])
        // The dose stays as a mark that it is gone, and counts for nothing.
        XCTAssertEqual(model.snapshot.doses.first { $0.id == dose.id }?.deleted, true)
        XCTAssertEqual(model.snapshot.doses.count, 2)
        XCTAssertEqual(model.todayTotals.totals, ["kcal": 10, "fat": 1])
        XCTAssertEqual(Set(try store.outbox().map(\.recordID)), Set(model.snapshot.doses.map(\.id)))
        // Undoing an open line does nothing.
        model.undo(model.dueToday[2])
        XCTAssertEqual(model.snapshot.doses.count, 2)
        // It can be taken again.
        model.take(model.dueToday[1])
        XCTAssertEqual(model.dueToday.map(\.taken), [true, true, false])
        XCTAssertNil(model.problem)
    }

    func testSetAmountScalesTheFigures() throws {
        let store = try Fixture.store()
        let model = make(store)
        model.add(PlateItem(.food(Fixture.salmon, grams: 150)))
        model.add(Plate.plateItem(try XCTUnwrap(model.snapshot.meals.first), servings: 1, foods: model.snapshot.foods))
        model.logPlate()
        let salmon = try XCTUnwrap(model.todayEntries.first { $0.kind == "food" })
        let bowl = try XCTUnwrap(model.todayEntries.first { $0.kind == "meal" })

        // Half the salmon: 75 g, half of 300 kcal, 33 protein, 18 fat and
        // 15 vitamin D.
        model.setAmount(salmon, factor: 0.5)
        let half = try XCTUnwrap(model.todayEntries.first { $0.id == salmon.id })
        XCTAssertEqual(half.grams, 75)
        assertNutrients(half.nutrients, ["kcal": 150, "protein": 16.5, "carbs": 0, "fat": 9, "vitamin_d": 7.5])
        XCTAssertEqual(model.todayEntries.count, 2)

        // Twice the bowl: two servings, the whole recipe, 710 kcal.
        model.setAmount(bowl, factor: 2)
        let twice = try XCTUnwrap(model.todayEntries.first { $0.id == bowl.id })
        XCTAssertEqual(twice.servings, 2)
        XCTAssertEqual(twice.items?.map(\.grams), [300, 200, 10])
        assertNutrients(try XCTUnwrap(twice.items?.first?.nutrients), ["kcal": 360, "protein": 27, "carbs": 60, "fat": 1.5, "iron": 9])
        assertNutrients(twice.nutrients, ["kcal": 710, "protein": 33, "carbs": 116, "fat": 13.5, "iron": 9])
        XCTAssertEqual(twice.mealRev, 1)
        // 150 + 710 = 860 kcal on the day.
        XCTAssertEqual(model.todayTotals.totals.kcal, 860, accuracy: 0.005)
        // The meal itself is unchanged.
        XCTAssertEqual(try store.meal(id: Fixture.bowl.id)?.items, Fixture.bowl.items)

        // No amount is not an amount.
        model.setAmount(half, factor: 0)
        XCTAssertEqual(model.todayEntries.first { $0.id == salmon.id }?.grams, 75)
    }

    func testConfirmClearsTheEstimate() throws {
        let store = try FoodStore()
        let model = make(store)
        let guess = Entry(
            id: "e-agent", day: model.today, at: FoodTime.stamp(Fixture.at(4, 19)), kind: "quick", name: "Acme trail mix",
            nutrients: ["kcal": 180, "protein": 5], estimate: true, source: "agent")
        try store.save([guess], now: Fixture.at(4, 19))
        try store.settle(sent: try store.outbox(), actions: [], seq: 1, at: Fixture.at(4, 19))
        model.reload()
        XCTAssertEqual(model.todayEntries.map(\.isEstimate), [true])

        model.confirm(model.todayEntries[0])
        XCTAssertEqual(model.todayEntries.map(\.isEstimate), [false])
        XCTAssertNil(model.todayEntries[0].estimate)
        XCTAssertEqual(model.todayEntries[0].nutrients, ["kcal": 180, "protein": 5])
        XCTAssertEqual(model.todayEntries[0].source, "agent")
        XCTAssertEqual(try store.outbox().map(\.recordID), ["e-agent"])
        XCTAssertNil(try Fixture.object(try XCTUnwrap(try store.json(.entry, id: "e-agent")))["estimate"])

        // Changing the amount of an estimate confirms it too.
        var other = guess
        other.id = "e-agent-2"
        try store.save([other], now: Fixture.at(4, 19))
        model.reload()
        model.setAmount(try XCTUnwrap(model.todayEntries.first { $0.id == "e-agent-2" }), factor: 2)
        XCTAssertEqual(model.todayEntries.first { $0.id == "e-agent-2" }?.isEstimate, false)
        XCTAssertEqual(model.todayEntries.first { $0.id == "e-agent-2" }?.nutrients, ["kcal": 360, "protein": 10])
    }

    func testTodaysTargetOnATrainingAndARestDay() throws {
        let store = try FoodStore()
        let model = make(store)
        XCTAssertNil(model.todayTarget)

        let weekday = FoodTime.weekday(model.today)
        let another = weekday == "mon" ? "tue" : "mon"
        var target = Target(avgKcal: 2350, proteinG: 140, fatG: 65)
        target.trainingKcal = 2500
        target.restKcal = 2238
        target.carbsTrainingG = 339
        target.carbsRestG = 273

        // Today trains: the training figures.
        try store.setState(settings: FoodSettings(trainingDays: "\(another),\(weekday)"), target: target, phase: nil, checkin: nil, expenditure: nil)
        model.reload()
        XCTAssertEqual(model.todayTarget, DayTarget(kcal: 2500, proteinG: 140, fatG: 65, carbsG: 339, training: true))

        // Today rests: the rest figures.
        try store.setState(settings: FoodSettings(trainingDays: another), target: target, phase: nil, checkin: nil, expenditure: nil)
        model.reload()
        XCTAssertEqual(model.todayTarget, DayTarget(kcal: 2238, proteinG: 140, fatG: 65, carbsG: 273, training: false))

        // A target with no split is the average either day. Carbohydrate
        // is what is left: 2350 - 4 x 140 - 9 x 65 = 1205 kcal, / 4 =
        // 301.25 g, shown as 301.
        let flat = Target(avgKcal: 2350, proteinG: 140, fatG: 65)
        try store.setState(settings: FoodSettings(trainingDays: another), target: flat, phase: nil, checkin: nil, expenditure: nil)
        model.reload()
        XCTAssertEqual(model.todayTarget, DayTarget(kcal: 2350, proteinG: 140, fatG: 65, carbsG: 301, training: false))
        try store.setState(settings: FoodSettings(trainingDays: weekday), target: flat, phase: nil, checkin: nil, expenditure: nil)
        model.reload()
        XCTAssertEqual(model.todayTarget, DayTarget(kcal: 2350, proteinG: 140, fatG: 65, carbsG: 301, training: true))

        // Protein and fat that leave no room: carbohydrate is 0, not less.
        // 4 x 300 + 9 x 150 = 2550 kcal, more than 2350.
        try store.setState(settings: nil, target: Target(avgKcal: 2350, proteinG: 300, fatG: 150), phase: nil, checkin: nil, expenditure: nil)
        model.reload()
        XCTAssertEqual(model.todayTarget?.carbsG, 0)
    }

    func testACheckinDecidedHereGoesAtOnceAndReachesFuelAsAnAction() async throws {
        let target = #"{"id":"g-1","from_day":"2026-02-23","avg_kcal":2350,"protein_g":140,"fat_g":65,"source":"checkin"}"#
        let offered = """
            {"id":"c-1","week_start":"2026-03-02","proposed":{"was":\(target),"now":\(target),"expenditure":2723,"provisional":false,
             "trend_kg":81.8,"phase_kind":"cut","predicted_delta_kg":-0.33,"predicted_keep_kg":-0.34},"state":"offered"}
            """
        let store = try FoodStore()
        let fake = FakeFuel()
        fake.checkin = try Fixture.object(offered)
        let model = make(store, gateway: fake)
        await model.sync()
        XCTAssertEqual(model.snapshot.checkin?.id, "c-1")
        XCTAssertEqual(fake.requests.count, 1)

        model.decideCheckin(accept: true)
        // Gone from the screen before fuel has heard.
        XCTAssertNil(model.snapshot.checkin)
        XCTAssertNil(try store.snapshot().checkin)
        XCTAssertEqual(try store.actions().map(\.tool), ["checkin_decide"])
        XCTAssertEqual(try store.actions().first?.args, #"{"decision":"accept","id":"c-1"}"#)
        XCTAssertEqual(model.snapshot.outboxCount, 1)
        XCTAssertEqual(fake.actions.count, 0)

        await model.sync()
        XCTAssertEqual(fake.actions.count, 1)
        XCTAssertEqual(fake.actions.first?["tool"] as? String, "checkin_decide")
        XCTAssertEqual(fake.actions.first?["args"] as? [String: String], ["id": "c-1", "decision": "accept"])
        XCTAssertNil(model.snapshot.checkin)
        XCTAssertEqual(try store.actions(), [])
        XCTAssertEqual(model.snapshot.outboxCount, 0)
        XCTAssertNil(model.problem)
        XCTAssertFalse(model.syncing)

        // Deciding again with none on offer does nothing.
        model.decideCheckin(accept: false)
        XCTAssertEqual(try store.actions(), [])
    }

    func testKeepingTheCurrentTargetIsQueuedAsKeep() throws {
        let target = Target(avgKcal: 2350, proteinG: 140, fatG: 65)
        let checkin = Checkin(
            id: "c-2", weekStart: "2026-03-02",
            proposed: Proposed(
                was: target, now: target, expenditure: 2723, provisional: false, held: nil, trendKg: 81.8, phaseKind: "cut",
                predictedDeltaKg: -0.33, predictedKeepKg: -0.34),
            state: "offered")
        let store = try FoodStore()
        try store.setState(settings: nil, target: target, phase: nil, checkin: checkin, expenditure: nil)
        let model = make(store)
        XCTAssertEqual(model.snapshot.checkin, checkin)
        model.decideCheckin(accept: false)
        XCTAssertNil(model.snapshot.checkin)
        XCTAssertEqual(try store.actions().map(\.args), [#"{"decision":"keep","id":"c-2"}"#])
        // The target itself is fuel's to change.
        XCTAssertEqual(model.snapshot.target, target)
    }

    func testOfflineIsNotAProblemAndTheQueueWaits() async throws {
        let store = try FoodStore()
        let fake = FakeFuel()
        fake.offline = true
        let model = make(store, gateway: fake)
        model.log([Entry(id: "e1", day: model.today, at: FoodTime.stamp(Fixture.at(4, 19)), kind: "quick", name: "Acme oat bar", nutrients: ["kcal": 210])])
        await model.sync()
        XCTAssertNil(model.problem)
        XCTAssertEqual(model.snapshot.outboxCount, 1)
        XCTAssertEqual(model.todayEntries.count, 1)

        fake.offline = false
        await model.sync()
        XCTAssertEqual(model.snapshot.outboxCount, 0)
        XCTAssertEqual(fake.record("entry", "e1")?["name"] as? String, "Acme oat bar")
        XCTAssertNotNil(model.snapshot.lastSync)
    }

    func testTheDemoStore() throws {
        let store = try FoodStore()
        // Wednesday 4 March 2026, 14:00 UTC.
        let now = Fixture.at(4, 14, 0)
        try FoodDemo.load(into: store, now: now, zone: Fixture.utc)
        let s = try store.snapshot()

        // Seventeen foods, coffee among them, and three drinks.
        XCTAssertEqual(s.foods.count, 20)
        XCTAssertEqual(s.foods.values.filter { $0.drink != nil }.count, 3)
        XCTAssertEqual(s.meals.count, 6)
        // Three weeks of log, today among them.
        XCTAssertGreaterThanOrEqual(s.loggedDays.count, 14)
        XCTAssertEqual(s.loggedDays.count, 21)
        XCTAssertEqual(s.loggedDays.first, "2026-03-04")
        XCTAssertEqual(s.loggedDays.last, "2026-02-12")
        XCTAssertTrue(s.loggedDays.allSatisfy { s.totals(on: $0).totals.kcal > 0 })
        // Today stops after lunch: breakfast, the assistant's guess, lunch,
        // and the morning's two coffees.
        XCTAssertEqual(s.entries(on: "2026-03-04").map(\.kind), ["food", "meal", "quick", "food", "meal"])
        XCTAssertEqual(s.entries(on: "2026-03-04").map(\.isEstimate), [false, false, true, false, false])
        XCTAssertTrue(s.entries(on: "2026-03-04").allSatisfy { (FoodTime.date(stamp: $0.at) ?? .distantFuture) <= now })
        // Yesterday: four meals, three coffees and a glass of wine in the
        // evening.
        XCTAssertEqual(s.entries(on: "2026-03-03").count, 8)
        XCTAssertEqual(s.entries(on: "2026-03-03").filter(\.isDrink).map(\.name), ["Acme red wine"])

        // Supplements due today, some taken and some still open.
        let lines = Due.lines(on: "2026-03-04", supplements: s.supplements, doses: s.doses, settings: s.settings, zone: Fixture.utc)
        XCTAssertEqual(
            lines.map { "\($0.slot) \($0.supplement.name)" },
            ["morning Acme algae omega-3", "morning Acme vitamin D3", "midday Acme creatine", "bed Acme magnesium glycinate"])
        XCTAssertEqual(lines.map(\.taken), [true, true, false, false])

        // A check-in on offer, with a target, a phase and an expenditure.
        XCTAssertEqual(s.checkin?.state, "offered")
        XCTAssertEqual(s.checkin?.proposed.was, s.target)
        XCTAssertEqual(s.target?.avgKcal, 2350)
        XCTAssertEqual(s.phase?.kind, "cut")
        XCTAssertEqual(s.expenditure?.known, true)

        // Nothing waits to be sent: the demo has no gateway.
        XCTAssertEqual(s.outboxCount, 0)
        XCTAssertEqual(try store.outbox(), [])
        XCTAssertEqual(try store.actions(), [])

        // Invented and pescatarian, every one.
        XCTAssertEqual(s.settings.diet, "pescatarian")
        XCTAssertTrue(s.foods.values.allSatisfy { $0.name.hasPrefix("Acme ") })
        XCTAssertTrue(s.foods.values.allSatisfy { s.settings.conflicts($0.flags).isEmpty })
        // Every ingredient of every meal is a food the store has.
        XCTAssertTrue(s.meals.allSatisfy { meal in meal.items.allSatisfy { s.foods[$0.foodID] != nil } })
    }
}
