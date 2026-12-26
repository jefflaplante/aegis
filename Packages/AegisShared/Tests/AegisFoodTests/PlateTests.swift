import XCTest
@testable import AegisFood

// The figures, per 100 g (all invented):
//   Acme lentils        120 kcal, 9 protein, 20 carbs, 0.5 fat, 3 iron
//   Acme brown rice     130 kcal, 3 protein, 28 carbs, 1 fat
//   Acme salmon fillet  200 kcal, 22 protein, 0 carbs, 12 fat, 10 vitamin D
//   Acme olive oil      900 kcal, 0 protein, 0 carbs, 100 fat
// The bowl is 300 g lentils, 200 g rice, 10 g oil and makes 2 servings,
// so one serving is 150 g lentils, 100 g rice, 5 g oil:
//   lentils 150 g: 180 kcal, 13.5 protein, 30 carbs, 0.75 fat, 4.5 iron
//   rice    100 g: 130 kcal,  3 protein,   28 carbs, 1 fat
//   oil       5 g:  45 kcal,  0 protein,    0 carbs, 5 fat
//   serving:       355 kcal, 16.5 protein, 58 carbs, 6.75 fat, 4.5 iron
private let bowlServing: Nutrients = ["kcal": 355, "protein": 16.5, "carbs": 58, "fat": 6.75, "iron": 4.5]

final class PlateTests: XCTestCase {
    func testAFoodByGrams() {
        // 150 g of salmon is 1.5 times the 100 g figures.
        let item = PlateItem(.food(Fixture.salmon, grams: 150))
        XCTAssertEqual(item.name, "Acme salmon fillet")
        assertNutrients(item.nutrients, ["kcal": 300, "protein": 33, "carbs": 0, "fat": 18, "vitamin_d": 15])
        XCTAssertFalse(item.isChanged(foods: Fixture.foods))
    }

    func testAMealByServingsWhereTheRecipeMakesTwo() {
        let one = Plate.plateItem(Fixture.bowl, servings: 1, foods: Fixture.foods)
        guard case .meal(_, let servings, let items) = one.what else { return XCTFail("not a meal") }
        XCTAssertEqual(servings, 1)
        XCTAssertEqual(items.map(\.name), ["Acme lentils", "Acme brown rice", "Acme olive oil"])
        XCTAssertEqual(items.map(\.grams), [150, 100, 5])
        assertNutrients(items[0].nutrients, ["kcal": 180, "protein": 13.5, "carbs": 30, "fat": 0.75, "iron": 4.5])
        assertNutrients(items[1].nutrients, ["kcal": 130, "protein": 3, "carbs": 28, "fat": 1])
        assertNutrients(items[2].nutrients, ["kcal": 45, "protein": 0, "carbs": 0, "fat": 5])
        assertNutrients(one.nutrients, bowlServing)
        assertNutrients(Plate.nutrients(of: Fixture.bowl, foods: Fixture.foods), bowlServing)

        // Two servings are the whole recipe: 360 + 260 + 90 kcal = 710,
        // 27 + 6 protein = 33, 60 + 56 carbs = 116, 1.5 + 2 + 10 fat = 13.5.
        let two = Plate.plateItem(Fixture.bowl, servings: 2, foods: Fixture.foods)
        assertNutrients(two.nutrients, ["kcal": 710, "protein": 33, "carbs": 116, "fat": 13.5, "iron": 9])

        // An ingredient whose food is not on the phone is left out.
        var foods = Fixture.foods
        foods[Fixture.oil.id] = nil
        // 180 + 130 = 310 kcal, 0.75 + 1 = 1.75 fat.
        assertNutrients(
            Plate.plateItem(Fixture.bowl, servings: 1, foods: foods).nutrients,
            ["kcal": 310, "protein": 16.5, "carbs": 58, "fat": 1.75, "iron": 4.5])
    }

    func testThePlateSumsAFoodAMealAndAQuickItem() {
        let plate = [
            PlateItem(.food(Fixture.salmon, grams: 150)),
            Plate.plateItem(Fixture.bowl, servings: 1, foods: Fixture.foods),
            PlateItem(.quick(name: "Acme oat bar", nutrients: ["kcal": 210, "protein": 8, "carbs": 30, "fat": 6])),
        ]
        // kcal 300 + 355 + 210 = 865; protein 33 + 16.5 + 8 = 57.5;
        // carbs 0 + 58 + 30 = 88; fat 18 + 6.75 + 6 = 30.75.
        assertNutrients(
            Plate.total(plate), ["kcal": 865, "protein": 57.5, "carbs": 88, "fat": 30.75, "iron": 4.5, "vitamin_d": 15])
        XCTAssertEqual(Plate.total([]), [:])
    }

    func testEntriesMadeFromThePlate() {
        let at = Fixture.at(3, 12, 45, zone: Fixture.la)
        var bowl = Fixture.bowl
        bowl.rev = 4
        let plate = [
            PlateItem(.food(Fixture.salmon, grams: 150)),
            Plate.plateItem(bowl, servings: 1, foods: Fixture.foods),
            PlateItem(.quick(name: "Acme oat bar", nutrients: ["kcal": 210])),
        ]
        let entries = Plate.entries(plate, at: at, zone: Fixture.la)
        XCTAssertEqual(entries.map(\.kind), ["food", "meal", "quick"])
        XCTAssertEqual(entries.map(\.day), ["2026-03-03", "2026-03-03", "2026-03-03"])
        XCTAssertEqual(Set(entries.map(\.at)), ["2026-03-03T12:45:00-08:00"])
        XCTAssertEqual(Set(entries.map(\.source)), ["device"])
        XCTAssertEqual(Set(entries.map(\.id)).count, 3)

        XCTAssertEqual(entries[0].foodID, Fixture.salmon.id)
        XCTAssertEqual(entries[0].grams, 150)
        XCTAssertNil(entries[0].items)
        assertNutrients(entries[0].nutrients, ["kcal": 300, "protein": 33, "carbs": 0, "fat": 18, "vitamin_d": 15])

        XCTAssertEqual(entries[1].mealID, bowl.id)
        XCTAssertEqual(entries[1].mealRev, 4)
        XCTAssertEqual(entries[1].servings, 1)
        XCTAssertEqual(entries[1].items?.map(\.grams), [150, 100, 5])
        XCTAssertEqual(entries[1].name, "Acme lentil bowl")
        assertNutrients(entries[1].nutrients, bowlServing)

        XCTAssertEqual(entries[2].name, "Acme oat bar")
        XCTAssertEqual(entries[2].nutrients, ["kcal": 210])
        XCTAssertNil(entries[2].foodID)

        // The same moment in UTC is the evening of the same day, 20:45.
        XCTAssertEqual(Plate.entries(plate, at: at, zone: Fixture.utc).first?.at, "2026-03-03T20:45:00+00:00")
    }

    func testOverrideChangesOneIngredientForThisOnce() throws {
        let store = try Fixture.store()
        let meal = try XCTUnwrap(try store.meal(id: Fixture.bowl.id))
        let item = Plate.plateItem(meal, servings: 1, foods: Fixture.foods)
        XCTAssertFalse(item.isChanged(foods: Fixture.foods))

        // Half the rice this once: 50 g is 65 kcal, 1.5 protein, 14 carbs,
        // 0.5 fat. The plate item: 180 + 65 + 45 = 290 kcal; 13.5 + 1.5 =
        // 15 protein; 30 + 14 = 44 carbs; 0.75 + 0.5 + 5 = 6.25 fat.
        let changed = Plate.override(item, foodID: Fixture.rice.id, grams: 50, foods: Fixture.foods)
        let want: Nutrients = ["kcal": 290, "protein": 15, "carbs": 44, "fat": 6.25, "iron": 4.5]
        XCTAssertEqual(changed.id, item.id)
        XCTAssertTrue(changed.isChanged(foods: Fixture.foods))
        assertNutrients(changed.nutrients, want)

        let at = Fixture.at(3, 12, 45)
        let entry = try XCTUnwrap(Plate.entries([changed], at: at, zone: Fixture.utc).first)
        XCTAssertEqual(entry.items?.map(\.foodID), [Fixture.lentils.id, Fixture.rice.id, Fixture.oil.id])
        XCTAssertEqual(entry.items?.map(\.grams), [150, 50, 5])
        assertNutrients(try XCTUnwrap(entry.items?[1].nutrients), ["kcal": 65, "protein": 1.5, "carbs": 14, "fat": 0.5])
        assertNutrients(entry.nutrients, want)
        XCTAssertEqual(entry.mealID, meal.id)
        XCTAssertEqual(entry.mealRev, 1)
        XCTAssertEqual(entry.servings, 1)

        // The meal itself is as it was, and nothing was queued for it.
        try store.save([entry], now: at)
        XCTAssertEqual(try store.meal(id: meal.id), meal)
        XCTAssertEqual(try store.meal(id: meal.id)?.items, Fixture.bowl.items)
        XCTAssertEqual(try store.outbox().map(\.type), [.entry])
        // And the next plate item of it is the meal's own again.
        assertNutrients(Plate.plateItem(meal, servings: 1, foods: Fixture.foods).nutrients, bowlServing)

        // Putting the rice back to the meal's own amount is no change.
        let back = Plate.override(changed, foodID: Fixture.rice.id, grams: 100, foods: Fixture.foods)
        XCTAssertFalse(back.isChanged(foods: Fixture.foods))
    }

    func testOverrideWithNoGramsRemovesTheIngredient() {
        let item = Plate.plateItem(Fixture.bowl, servings: 1, foods: Fixture.foods)
        // Without the oil: 180 + 130 = 310 kcal, 0.75 + 1 = 1.75 fat.
        let without = Plate.override(item, foodID: Fixture.oil.id, grams: 0, foods: Fixture.foods)
        guard case .meal(_, _, let items) = without.what else { return XCTFail("not a meal") }
        XCTAssertEqual(items.map(\.foodID), [Fixture.lentils.id, Fixture.rice.id])
        assertNutrients(without.nutrients, ["kcal": 310, "protein": 16.5, "carbs": 58, "fat": 1.75, "iron": 4.5])
        XCTAssertTrue(without.isChanged(foods: Fixture.foods))
        XCTAssertEqual(Plate.entries([without], at: Fixture.at(3), zone: Fixture.utc).first?.items?.count, 2)

        // Removing what is not in it changes nothing.
        XCTAssertEqual(Plate.override(item, foodID: Fixture.salmon.id, grams: 0, foods: Fixture.foods), item)
    }

    func testOverrideCanAddAnIngredientAndLeavesOtherItemsAlone() {
        let item = Plate.plateItem(Fixture.bowl, servings: 1, foods: Fixture.foods)
        // 100 g of salmon on top: 355 + 200 = 555 kcal, 16.5 + 22 = 38.5
        // protein, 6.75 + 12 = 18.75 fat, and 10 vitamin D.
        let with = Plate.override(item, foodID: Fixture.salmon.id, grams: 100, foods: Fixture.foods)
        assertNutrients(with.nutrients, ["kcal": 555, "protein": 38.5, "carbs": 58, "fat": 18.75, "iron": 4.5, "vitamin_d": 10])
        XCTAssertTrue(with.isChanged(foods: Fixture.foods))

        // A food or a quick item is not a meal: nothing to override.
        let food = PlateItem(.food(Fixture.salmon, grams: 150))
        XCTAssertEqual(Plate.override(food, foodID: Fixture.salmon.id, grams: 50, foods: Fixture.foods), food)

        // An ingredient whose food has gone from the phone scales from
        // what it was: 100 g of rice at 130 kcal becomes 50 g at 65.
        var foods = Fixture.foods
        foods[Fixture.rice.id] = nil
        let scaled = Plate.override(item, foodID: Fixture.rice.id, grams: 50, foods: foods)
        guard case .meal(_, _, let items) = scaled.what else { return XCTFail("not a meal") }
        XCTAssertEqual(items[1].name, "Acme brown rice")
        assertNutrients(items[1].nutrients, ["kcal": 65, "protein": 1.5, "carbs": 14, "fat": 0.5])
    }
}

final class CopyTests: XCTestCase {
    private let zone = Fixture.la

    /// Tuesday 3 March in Los Angeles: breakfast 07:30, lunch 12:45,
    /// dinner 19:10.
    private func tuesday() -> [Entry] {
        [
            Fixture.entry("breakfast", day: 3, hour: 7, minute: 30, name: "Acme oat bar", zone: zone),
            Fixture.entry("lunch", day: 3, hour: 12, minute: 45, name: "Acme lentil soup", nutrients: ["kcal": 240, "iron": 6], zone: zone),
            Fixture.entry("dinner", day: 3, hour: 19, minute: 10, name: "Acme salmon plate", nutrients: ["kcal": 500], zone: zone),
        ]
    }

    func testCopiesKeepTheClockTimeAndSayWhereTheyCameFrom() {
        var source = tuesday()
        source[1].estimate = true
        let now = Fixture.at(4, 9, 0, zone: zone)
        // Given out of order: the copies come in the order of the day.
        let copies = CopyDay.copies(of: source.reversed(), onto: "2026-03-04", now: now, zone: zone)
        XCTAssertEqual(copies.map(\.copiedFrom), ["breakfast", "lunch", "dinner"])
        XCTAssertEqual(copies.map(\.at), ["2026-03-04T07:30:00-08:00", "2026-03-04T12:45:00-08:00", "2026-03-04T19:10:00-08:00"])
        XCTAssertEqual(Set(copies.map(\.day)), ["2026-03-04"])
        XCTAssertEqual(Set(copies.map(\.source)), ["copy"])
        XCTAssertEqual(Set(copies.map(\.updatedAt)), ["2026-03-04T09:00:00-08:00"])
        // New ids, the same figures, and a copy is not an estimate.
        XCTAssertEqual(Set(copies.map(\.id)).count, 3)
        XCTAssertTrue(Set(copies.map(\.id)).isDisjoint(with: ["breakfast", "lunch", "dinner"]))
        XCTAssertEqual(copies.map(\.nutrients), source.map(\.nutrients))
        XCTAssertEqual(copies.map(\.name), source.map(\.name))
        XCTAssertNil(copies[1].estimate)
        XCTAssertNil(copies[1].deleted)
        // The source is untouched.
        XCTAssertEqual(source[1].day, "2026-03-03")
    }

    func testAnEntryIsNeverCopiedTwiceAndTheTargetKeepsWhatItHolds() throws {
        let store = try FoodStore()
        let now = Fixture.at(4, 9, 0, zone: zone)
        let own = Fixture.entry("own", day: 4, hour: 8, name: "Acme trail mix", nutrients: ["kcal": 180], zone: zone)
        try store.save(tuesday() + [own], now: now)

        var s = try store.snapshot()
        let first = CopyDay.copies(of: s.entries(on: "2026-03-03"), onto: "2026-03-04", already: s.entries(on: "2026-03-04"), now: now, zone: zone)
        XCTAssertEqual(first.count, 3)
        try store.save(first, now: now)

        s = try store.snapshot()
        // What the day held is still there, beside the three copies:
        // 180 + 210 + 240 + 500 = 1130 kcal.
        XCTAssertEqual(s.entries(on: "2026-03-04").map(\.name), ["Acme oat bar", "Acme trail mix", "Acme lentil soup", "Acme salmon plate"])
        XCTAssertEqual(s.entries(on: "2026-03-04").first { $0.id == "own" }.map { $0.nutrients }, ["kcal": 180])
        XCTAssertEqual(s.totals(on: "2026-03-04").totals.kcal, 1130)
        // The day copied from is as it was: 210 + 240 + 500 = 950.
        XCTAssertEqual(s.entries(on: "2026-03-03").map(\.id), ["breakfast", "lunch", "dinner"])
        XCTAssertEqual(s.totals(on: "2026-03-03").totals.kcal, 950)

        // Again: nothing more.
        let second = CopyDay.copies(of: s.entries(on: "2026-03-03"), onto: "2026-03-04", already: s.entries(on: "2026-03-04"), now: now, zone: zone)
        XCTAssertEqual(second, [])

        // A copy the owner removed may be copied once more.
        let lunch = try XCTUnwrap(first.first { $0.copiedFrom == "lunch" })
        try store.removeEntry(id: lunch.id, now: now)
        s = try store.snapshot()
        let third = CopyDay.copies(of: s.entries(on: "2026-03-03"), onto: "2026-03-04", already: s.entries, now: now, zone: zone)
        XCTAssertEqual(third.map(\.copiedFrom), ["lunch"])
    }

    func testOnlyPartOfTheDayWithAnHourWindow() {
        let now = Fixture.at(4, 9, 0, zone: zone)
        let lunch = CopyDay.copies(of: tuesday(), onto: "2026-03-04", hours: 11...14, now: now, zone: zone)
        XCTAssertEqual(lunch.map(\.copiedFrom), ["lunch"])
        // The window's ends are in it: 07:30 is in hour 7, 19:10 in hour 19.
        XCTAssertEqual(CopyDay.copies(of: tuesday(), onto: "2026-03-04", hours: 7...12, now: now, zone: zone).map(\.copiedFrom), ["breakfast", "lunch"])
        XCTAssertEqual(CopyDay.copies(of: tuesday(), onto: "2026-03-04", hours: 13...19, now: now, zone: zone).map(\.copiedFrom), ["dinner"])
        XCTAssertEqual(CopyDay.copies(of: tuesday(), onto: "2026-03-04", hours: 20...23, now: now, zone: zone), [])
    }

    func testADeletedEntryIsNotCopied() {
        var source = tuesday()
        source[0].deleted = true
        let copies = CopyDay.copies(of: source, onto: "2026-03-04", now: Fixture.at(4, 9, 0, zone: zone), zone: zone)
        XCTAssertEqual(copies.map(\.copiedFrom), ["lunch", "dinner"])
    }

    func testTheClockTimeIsKeptOntoADayTheClocksChange() throws {
        // Los Angeles goes to summer time at 02:00 on Sunday 8 March 2026.
        // Breakfast at 07:30 on Saturday, copied onto Sunday, is still
        // breakfast at 07:30, now at UTC-7.
        let saturday = [Fixture.entry("breakfast", day: 7, hour: 7, minute: 30, zone: zone)]
        XCTAssertEqual(saturday[0].at, "2026-03-07T07:30:00-08:00")
        let copies = CopyDay.copies(of: saturday, onto: "2026-03-08", now: Fixture.at(8, 9, 0, zone: zone), zone: zone)
        XCTAssertEqual(copies.map(\.day), ["2026-03-08"])
        XCTAssertEqual(copies.map(\.at), ["2026-03-08T07:30:00-07:00"])
    }

    func testACopyCarriesTheFiguresOfTheDayItCameFromNotTheMealAsItIsNow() throws {
        let store = try Fixture.store()
        let foods = try store.snapshot().foods
        let meal = try XCTUnwrap(try store.meal(id: Fixture.bowl.id))
        XCTAssertEqual(meal.rev, 1)

        // Tuesday lunch: one serving of the bowl as it is then, 355 kcal.
        let lunch = Fixture.at(3, 12, 45, zone: zone)
        let logged = try XCTUnwrap(Plate.entries([Plate.plateItem(meal, servings: 1, foods: foods)], at: lunch, zone: zone).first)
        try store.save([logged], now: lunch)
        try store.settle(sent: try store.outbox(), actions: [], seq: 1, at: lunch)

        // That evening the meal is changed: 100 g lentils and 100 g rice,
        // still two servings. One serving is now 50 g of each:
        //   lentils 50 g: 60 kcal, 4.5 protein, 10 carbs, 0.25 fat, 1.5 iron
        //   rice    50 g: 65 kcal, 1.5 protein, 14 carbs, 0.5 fat
        //   serving:     125 kcal, 6 protein,   24 carbs, 0.75 fat, 1.5 iron
        var edit = meal
        edit.items = [MealItem(foodID: Fixture.lentils.id, grams: 100), MealItem(foodID: Fixture.rice.id, grams: 100)]
        let edited = try store.save(edit, now: Fixture.at(3, 20, 0, zone: zone))
        XCTAssertEqual(edited.rev, 2)

        // The day already logged did not move.
        var s = try store.snapshot()
        assertNutrients(s.totals(on: "2026-03-03").totals, bowlServing)

        // Wednesday: copy Tuesday.
        let now = Fixture.at(4, 9, 0, zone: zone)
        let copies = CopyDay.copies(of: s.entries(on: "2026-03-03"), onto: "2026-03-04", already: s.entries(on: "2026-03-04"), now: now, zone: zone)
        try store.save(copies, now: now)
        s = try store.snapshot()
        let copy = try XCTUnwrap(s.entries(on: "2026-03-04").first)
        XCTAssertEqual(s.entries(on: "2026-03-04").count, 1)
        XCTAssertEqual(copy.copiedFrom, logged.id)
        XCTAssertEqual(copy.source, "copy")
        XCTAssertEqual(copy.mealID, meal.id)
        XCTAssertEqual(copy.mealRev, 1)
        XCTAssertEqual(copy.items?.map(\.foodID), [Fixture.lentils.id, Fixture.rice.id, Fixture.oil.id])
        XCTAssertEqual(copy.items?.map(\.grams), [150, 100, 5])
        XCTAssertEqual(copy.items, logged.items)
        assertNutrients(copy.nutrients, bowlServing)
        assertNutrients(s.totals(on: "2026-03-04").totals, bowlServing)

        // The same meal put on the plate afresh has the new figures.
        let fresh = Plate.plateItem(try XCTUnwrap(s.meals.first), servings: 1, foods: s.foods)
        let freshWant: Nutrients = ["kcal": 125, "protein": 6, "carbs": 24, "fat": 0.75, "iron": 1.5]
        assertNutrients(fresh.nutrients, freshWant)
        let freshEntry = try XCTUnwrap(Plate.entries([fresh], at: now, zone: zone).first)
        XCTAssertEqual(freshEntry.mealRev, 2)
        XCTAssertEqual(freshEntry.items?.map(\.grams), [50, 50])
        assertNutrients(freshEntry.nutrients, freshWant)
    }

    func testOneEntryAgainNow() {
        var entry = tuesday()[1]
        entry.estimate = true
        let now = Fixture.at(5, 13, 15, zone: zone)
        let again = CopyDay.again(entry, now: now, zone: zone)
        XCTAssertNotEqual(again.id, entry.id)
        XCTAssertEqual(again.day, "2026-03-05")
        XCTAssertEqual(again.at, "2026-03-05T13:15:00-08:00")
        XCTAssertEqual(again.updatedAt, "2026-03-05T13:15:00-08:00")
        XCTAssertEqual(again.source, "copy")
        XCTAssertEqual(again.copiedFrom, "lunch")
        XCTAssertNil(again.estimate)
        XCTAssertEqual(again.name, "Acme lentil soup")
        XCTAssertEqual(again.nutrients, ["kcal": 240, "iron": 6])
        // 13:15 in Los Angeles is 21:15 UTC the same day.
        XCTAssertEqual(CopyDay.again(entry, now: now, zone: Fixture.utc).at, "2026-03-05T21:15:00+00:00")
    }
}

final class DayTotalsTests: XCTestCase {
    private let day = "2026-03-03"

    /// The bowl (iron), an oat bar (no vitamin or mineral figure) and
    /// salmon (vitamin D).
    private func entries() -> [Entry] {
        [
            Fixture.entry("bowl", day: 3, hour: 12, name: "Acme lentil bowl", nutrients: bowlServing),
            Fixture.entry("bar", day: 3, hour: 15),
            Fixture.entry("salmon", day: 3, hour: 19, name: "Acme salmon fillet", nutrients: ["kcal": 300, "protein": 33, "carbs": 0, "fat": 18, "vitamin_d": 15]),
        ]
    }

    private let supplements = [Fixture.d3.id: Fixture.d3, Fixture.omega.id: Fixture.omega, Fixture.magnesium.id: Fixture.magnesium]

    func testADayWithNoEntries() {
        let totals = DayTotals.of(day: "2026-03-04", entries: entries())
        XCTAssertEqual(totals.entries, 0)
        XCTAssertEqual(totals.totals, [:])
        XCTAssertEqual(totals.foodKcal, 0)
        XCTAssertEqual(totals.microShare, 0)

        var snapshot = FoodSnapshot()
        var gone = Fixture.entry("gone", day: 5)
        gone.deleted = true
        snapshot.entries = entries() + [gone, Fixture.entry("monday", day: 2)]
        // The 5th holds only a removed entry and the 4th nothing.
        XCTAssertEqual(snapshot.loggedDays, ["2026-03-03", "2026-03-02"])
        XCTAssertEqual(snapshot.totals(on: "2026-03-05").entries, 0)
        XCTAssertEqual(snapshot.totals(on: "2026-03-05").totals, [:])
        XCTAssertEqual(snapshot.entries(on: "2026-03-05"), [])
    }

    func testFoodSumsAndTheShareThatCarriesVitaminsAndMinerals() {
        let totals = DayTotals.of(day: day, entries: entries())
        XCTAssertEqual(totals.entries, 3)
        // kcal 355 + 210 + 300 = 865; protein 16.5 + 8 + 33 = 57.5;
        // carbs 58 + 30 + 0 = 88; fat 6.75 + 6 + 18 = 30.75.
        assertNutrients(totals.totals, ["kcal": 865, "protein": 57.5, "carbs": 88, "fat": 30.75, "iron": 4.5, "vitamin_d": 15])
        XCTAssertEqual(totals.foodKcal, 865, accuracy: 0.001)
        // The bowl and the salmon carry such figures, the bar none:
        // 355 + 300 = 655 of 865 kcal, 0.7572.
        XCTAssertEqual(totals.microKcal, 655, accuracy: 0.001)
        XCTAssertEqual(totals.microShare, 655.0 / 865.0, accuracy: 0.0001)
        XCTAssertEqual(totals.microShare, 0.7572, accuracy: 0.0001)

        // All of it, or none of it.
        XCTAssertEqual(DayTotals.of(day: day, entries: [entries()[0], entries()[2]]).microShare, 1)
        XCTAssertEqual(DayTotals.of(day: day, entries: [entries()[1]]).microShare, 0)
        // Sodium is a mineral; fiber is not.
        XCTAssertTrue((["kcal": 100, "sodium": 5] as Nutrients).hasMicros)
        XCTAssertFalse((["kcal": 100, "fiber": 5] as Nutrients).hasMicros)
    }

    func testARemovedEntryDoesNotCount() {
        var all = entries()
        all[2].deleted = true
        let totals = DayTotals.of(day: day, entries: all)
        XCTAssertEqual(totals.entries, 2)
        // 355 + 210 = 565 kcal; 355 of it with figures.
        assertNutrients(totals.totals, ["kcal": 565, "protein": 24.5, "carbs": 88, "fat": 12.75, "iron": 4.5])
        XCTAssertEqual(totals.microShare, 355.0 / 565.0, accuracy: 0.0001)
    }

    func testDosesAddVitaminsAndMinerals() {
        let doses = [
            Dose(id: "d1", supplementID: Fixture.d3.id, day: day, slot: "morning", at: "2026-03-03T08:00:00+00:00"),
            Dose(id: "d2", supplementID: Fixture.magnesium.id, day: day, slot: "bed", at: "2026-03-03T21:30:00+00:00", count: 2),
            Dose(id: "d3", supplementID: Fixture.omega.id, day: day, slot: "morning", at: "2026-03-03T08:00:00+00:00"),
            // Another day, and a supplement the phone does not know.
            Dose(id: "d4", supplementID: Fixture.d3.id, day: "2026-03-04", slot: "morning", at: "2026-03-04T08:00:00+00:00"),
            Dose(id: "d5", supplementID: "unknown", day: day, slot: "morning", at: "2026-03-03T08:00:00+00:00"),
        ]
        let totals = DayTotals.of(day: day, entries: entries(), doses: doses, supplements: supplements)
        // Vitamin D: 15 from the salmon + 50 from one softgel = 65.
        // Magnesium: two capsules of 200 = 400. The omega-3 adds 10 kcal
        // and 1 g fat to the day's totals: 875 kcal, 31.75 fat.
        assertNutrients(
            totals.totals,
            ["kcal": 875, "protein": 57.5, "carbs": 88, "fat": 31.75, "iron": 4.5, "vitamin_d": 65, "magnesium": 400])
        // Doses are not entries and not food energy: the share is as before.
        XCTAssertEqual(totals.entries, 3)
        XCTAssertEqual(totals.foodKcal, 865, accuracy: 0.001)
        XCTAssertEqual(totals.microShare, 655.0 / 865.0, accuracy: 0.0001)

        // Doses on a day with no food still count.
        let only = DayTotals.of(day: "2026-03-04", entries: entries(), doses: doses, supplements: supplements)
        XCTAssertEqual(only.entries, 0)
        XCTAssertEqual(only.totals, ["vitamin_d": 50])
    }

    func testADeletedDoseDoesNotCount() {
        var doses = [
            Dose(id: "d1", supplementID: Fixture.d3.id, day: day, slot: "morning", at: "2026-03-03T08:00:00+00:00"),
            Dose(id: "d2", supplementID: Fixture.magnesium.id, day: day, slot: "bed", at: "2026-03-03T21:30:00+00:00"),
        ]
        doses[0].deleted = true
        let totals = DayTotals.of(day: day, entries: entries(), doses: doses, supplements: supplements)
        // Vitamin D is the salmon's 15 alone; one magnesium capsule is 200.
        XCTAssertEqual(totals.totals["vitamin_d"], 15)
        XCTAssertEqual(totals.totals["magnesium"], 200)

        var snapshot = FoodSnapshot()
        snapshot.entries = entries()
        snapshot.doses = doses
        snapshot.supplements = [Fixture.d3, Fixture.magnesium]
        XCTAssertEqual(snapshot.totals(on: day), totals)
    }

    func testWordsAgainstAGoal() {
        XCTAssertEqual(Against.words(865, 2350, unit: "kcal"), "1,485 kcal to go")
        XCTAssertEqual(Against.words(2400, 2350, unit: "kcal"), "50 kcal past")
        XCTAssertEqual(FoodFormat.num(81.84), "81.8")
        XCTAssertEqual(FoodFormat.num(82), "82")
        XCTAssertEqual(FoodFormat.weight(kg: 81.8, units: "metric"), "81.8 kg")
    }
}
