import XCTest
@testable import AegisFood

// The converged log sheet's logic: units from servings, the stepper, the
// one-line reader, the tiles and the model's toggles, Undo and save-as-meal.
// Every food here is invented.

private enum Converged {
    /// USDA's portions for an egg, as fuel stores them.
    static let egg = Food(
        id: Fixture.id(5, 1), name: "Egg, whole",
        serving: [
            Serving(label: "1 large", grams: 50), Serving(label: "1 extra large", grams: 56), Serving(label: "1 jumbo", grams: 63),
            Serving(label: "1 cup (4.86 large eggs)", grams: 243), Serving(label: "1 medium", grams: 44), Serving(label: "100 g", grams: 100),
        ],
        per100g: ["kcal": 143, "protein": 12.6, "carbs": 0.7, "fat": 9.5])
    static let bread = Food(
        id: Fixture.id(5, 2), name: "Acme whole wheat bread", serving: [Serving(label: "1 slice", grams: 40)],
        per100g: ["kcal": 250, "protein": 12, "carbs": 43, "fat": 3.5])
    static let banana = Food(
        id: Fixture.id(5, 3), name: "Acme banana", serving: [Serving(label: "1 medium (7\" to 7-7/8\" long)", grams: 118)],
        per100g: ["kcal": 89, "protein": 1.1, "carbs": 23, "fat": 0.3])
    static let oats = Food(
        id: Fixture.id(5, 4), name: "Acme rolled oats", serving: [Serving(label: "1/2 cup", grams: 40)],
        per100g: ["kcal": 380, "protein": 13, "carbs": 67, "fat": 7])
    static let eggToast = Meal(
        id: Fixture.id(6, 1), name: "Egg and toast", items: [MealItem(foodID: egg.id, grams: 100), MealItem(foodID: bread.id, grams: 80)])

    static func snapshot(entries: [Entry] = []) -> FoodSnapshot {
        var s = FoodSnapshot()
        for food in [egg, bread, banana, oats, Fixture.lentils, Fixture.rice, Fixture.salmon] { s.foods[food.id] = food }
        s.meals = [eggToast, Fixture.bowl]
        s.entries = entries
        return s
    }

    /// A food entry at an hour of a day, as the plate logs it.
    static func ate(_ food: Food, grams: Double, day: Int, hour: Int) -> Entry {
        var e = Plate.entries([PlateItem(.food(food, grams: grams))], at: Fixture.at(day, hour, zone: .current), zone: .current)[0]
        e.id = FoodID.new()
        return e
    }
}

final class FoodUnitsTests: XCTestCase {
    func testAnEggCountsInEggsCupsAndGrams() {
        let units = FoodUnits.units(of: Converged.egg)
        // "large", "extra large", "jumbo" and "medium" are sizes of one
        // egg: the first of them names the unit; "100 g" is grams.
        XCTAssertEqual(units.map(\.name), ["egg", "cup", "g"])
        XCTAssertEqual(units.map(\.grams), [50, 243, 1])
        XCTAssertEqual(units.map(\.step), [1, 0.25, 10])
    }

    func testAHalfServingGivesTheWholeUnit() {
        let units = FoodUnits.units(of: Converged.oats)
        XCTAssertEqual(units.first, FoodUnit(name: "cup", grams: 80, step: 0.25))
        XCTAssertEqual(FoodUnits.units(of: Converged.banana).first?.name, "banana")
        XCTAssertEqual(FoodUnits.units(of: Converged.bread).first, FoodUnit(name: "slice", grams: 40, step: 1))
        // No serving at all: grams only.
        XCTAssertEqual(FoodUnits.units(of: Fixture.rice).map(\.name), ["g"])
    }

    func testTheStepperMovesInTheFoodsOwnUnitAndStopsAtOneStep() {
        let foods = Converged.snapshot().foods
        var item = PlateItem(.food(Converged.egg, grams: 100))
        XCTAssertEqual(FoodUnits.amount(of: item)?.quantity, 2)
        item = FoodUnits.step(item, by: 1, foods: foods)
        guard case .food(_, let grams) = item.what else { return XCTFail() }
        XCTAssertEqual(grams, 150)
        item = FoodUnits.set(item, quantity: 1, foods: foods)
        item = FoodUnits.step(item, by: -1, foods: foods)
        XCTAssertEqual(FoodUnits.amount(of: item)?.quantity, 1, "less than one step is the remove button's")

        // Off the grid, a press goes to the next step that way.
        var oats = PlateItem(.food(Converged.oats, grams: 24))  // 0.3 cup
        oats = FoodUnits.step(oats, by: 1, foods: foods)
        XCTAssertEqual(FoodUnits.amount(of: oats)?.quantity, 0.5)

        // A meal steps in servings.
        var meal = Plate.plateItem(Converged.eggToast, servings: 1, foods: foods)
        meal = FoodUnits.step(meal, by: 1, foods: foods)
        guard case .meal(_, let servings, let parts) = meal.what else { return XCTFail() }
        XCTAssertEqual(servings, 1.5)
        XCTAssertEqual(parts.map(\.grams), [150, 120])
    }

    func testSwitchingUnitsKeepsTheAmount() {
        var item = PlateItem(.food(Converged.egg, grams: 100))
        item = FoodUnits.switchUnit(item, to: "g")
        XCTAssertEqual(FoodUnits.amount(of: item).map { FoodUnits.label($0.quantity, $0.unit) }, "100 g")
        item = FoodUnits.switchUnit(item, to: "cup")
        // 100 g is 0.41 cup: the nearest quarter.
        XCTAssertEqual(FoodUnits.amount(of: item).map { FoodUnits.label($0.quantity, $0.unit) }, "½ cup")
        item = FoodUnits.switchUnit(item, to: "egg")
        XCTAssertEqual(FoodUnits.amount(of: item).map { FoodUnits.label($0.quantity, $0.unit) }, "2 eggs")
    }

    func testAmountsRead() {
        XCTAssertEqual(FoodUnits.format(0.5), "½")
        XCTAssertEqual(FoodUnits.format(1.25), "1¼")
        XCTAssertEqual(FoodUnits.format(2), "2")
        XCTAssertEqual(FoodUnits.format(0.3), "0.3")
        XCTAssertEqual(FoodUnits.label(1.5, FoodUnit(name: "cup", grams: 1, step: 0.25)), "1½ cups")
        XCTAssertEqual(FoodUnits.label(2, FoodUnit(name: "tbsp", grams: 1, step: 0.5)), "2 tbsp")
        XCTAssertEqual(FoodUnits.label(1, FoodUnit(name: "slice", grams: 1, step: 1)), "1 slice")
        XCTAssertEqual(FoodUnits.label(3, FoodUnit(name: "peach", grams: 1, step: 1)), "3 peaches")
    }
}

final class LineReaderTests: XCTestCase {
    func testWhatReadsAsALine() {
        XCTAssertTrue(LineReader.isLine("2 eggs, toast"))
        XCTAssertTrue(LineReader.isLine("eggs, toast"))
        XCTAssertTrue(LineReader.isLine("2 eggs"))
        XCTAssertTrue(LineReader.isLine("half an avocado"))
        XCTAssertTrue(LineReader.isLine("a cup of lentils"))
        XCTAssertFalse(LineReader.isLine("yog"))
        XCTAssertFalse(LineReader.isLine("apple pie"))
        XCTAssertFalse(LineReader.isLine("a banana"), "an article alone is a name being typed")
        XCTAssertFalse(LineReader.isLine("burrito 750 35"), "figures after a name are a quick entry")
    }

    func testAWholePlateIsReadIntoTheOwnersFoods() {
        let parts = LineReader.read("2 eggs, 1 slice bread, half a banana, latte", in: Converged.snapshot(), hour: 8)
        XCTAssertEqual(parts.count, 4)
        // "eggs" is the egg, not the meal that has eggs in it.
        XCTAssertEqual(parts[0].name, "Egg, whole")
        XCTAssertEqual(parts[0].item.flatMap(FoodUnits.amount(of:)).map { FoodUnits.label($0.quantity, $0.unit) }, "2 eggs")
        XCTAssertEqual(parts[1].name, "Acme whole wheat bread")
        XCTAssertEqual(parts[1].item.flatMap(FoodUnits.amount(of:)).map { FoodUnits.label($0.quantity, $0.unit) }, "1 slice")
        XCTAssertEqual(parts[2].name, "Acme banana")
        XCTAssertEqual(parts[2].item.flatMap(FoodUnits.amount(of:))?.quantity, 0.5)
        XCTAssertFalse(parts[3].known)
        XCTAssertEqual(parts[3].words, "latte")
    }

    func testAPartOfAMealIsNotTheMeal() {
        // "toast" is one of Egg and toast's two words, not that meal; with
        // no food named toast it is left for the owner to find.
        var s = Converged.snapshot()
        s.foods[Converged.bread.id] = nil
        let parts = LineReader.read("1 toast, 2 eggs", in: s, hour: 8)
        XCTAssertFalse(parts[0].known)
        XCTAssertEqual(parts[1].name, "Egg, whole")
    }

    func testGramsAMeasureAndAMeal() {
        let s = Converged.snapshot()
        let parts = LineReader.read("150g brown rice; a cup of lentils and lentil bowl", in: s, hour: 12)
        XCTAssertEqual(parts.map(\.name), ["Acme brown rice", "Acme lentils", "Acme lentil bowl"])
        guard case .food(_, let rice) = parts[0].item?.what, case .food(_, let lentils) = parts[1].item?.what else { return XCTFail() }
        XCTAssertEqual(rice, 150)
        XCTAssertEqual(lentils, 200)
        guard case .meal(_, let servings, _) = parts[2].item?.what else { return XCTFail("not a meal") }
        XCTAssertEqual(servings, 1)
    }

    func testNoAmountIsTheUsualOne() {
        let hour = FoodTime.calendar().component(.hour, from: Fixture.at(2, 8, zone: .current))
        let s = Converged.snapshot(entries: [Converged.ate(Converged.oats, grams: 60, day: 2, hour: 8)])
        let part = LineReader.read("oats, x", in: s, hour: hour)[0]
        guard case .food(_, let grams) = part.item?.what else { return XCTFail() }
        XCTAssertEqual(grams, 60, "the last amount logged")
    }
}

final class FoodPicksTests: XCTestCase {
    func testHalfOfACountedFoodIsShownAsAHalf() {
        let pick = FoodPicks.pick(food: Converged.banana, usage: nil)
        XCTAssertEqual(pick.amount, "1 banana")
        var half = FoodPicks.Usage()
        half.last = Converged.ate(Converged.banana, grams: 59, day: 1, hour: 8)
        XCTAssertEqual(FoodPicks.pick(food: Converged.banana, usage: half).amount, "½ banana")
    }

    func testRecentIsWhatIsUsuallyEatenAtThisHour() {
        var entries: [Entry] = []
        for day in 2...4 { entries.append(Converged.ate(Converged.egg, grams: 100, day: day, hour: 8)) }
        for day in 2...6 { entries.append(Converged.ate(Fixture.salmon, grams: 150, day: day, hour: 19)) }
        entries.append(Converged.ate(Converged.egg, grams: 150, day: 5, hour: 8))
        let s = Converged.snapshot(entries: entries)
        let morning = FoodPicks.recent(in: s, hour: 8)
        XCTAssertEqual(morning.map(\.name), ["Egg, whole", "Acme salmon fillet"])
        XCTAssertEqual(morning[0].amount, "3 eggs", "the last amount logged near this hour")
        XCTAssertEqual(FoodPicks.recent(in: s, hour: 19).first?.name, "Acme salmon fillet")
    }

    func testStarredKeepTheirOrderAndSkipWhatIsGone() {
        let s = Converged.snapshot()
        let picks = FoodPicks.starred([Converged.bread.id, "gone", Converged.eggToast.id], in: s, hour: 8)
        XCTAssertEqual(picks.map(\.name), ["Acme whole wheat bread", "Egg and toast"])
        XCTAssertEqual(picks.map(\.amount), ["1 slice", "1 serving"])
    }
}

@MainActor
final class ConvergedModelTests: XCTestCase {
    func testATileTogglesOnAndOffThePlate() throws {
        let model = FoodModel(store: try Fixture.store(), now: { Fixture.at(4, 8) })
        let pick = try XCTUnwrap(FoodPicks.pick(Fixture.salmon.id, in: model.snapshot, hour: 8))
        model.toggle(pick)
        XCTAssertTrue(model.onPlate(Fixture.salmon.id))
        XCTAssertEqual(model.plate.count, 1)
        model.toggle(pick)
        XCTAssertEqual(model.plate, [])
    }

    func testUndoTakesTheLastLogBackOut() throws {
        let store = try Fixture.store()
        let model = FoodModel(store: store, now: { Fixture.at(4, 8) })
        model.add(PlateItem(.food(Fixture.salmon, grams: 150)))
        model.add(Plate.plateItem(Fixture.bowl, servings: 1, foods: model.snapshot.foods))
        model.logPlate()
        XCTAssertEqual(model.lastLogged.count, 2)
        XCTAssertEqual(model.todayEntries.count, 2)
        XCTAssertEqual(model.plate.count, 0)
        model.undoLog()
        XCTAssertEqual(model.todayEntries, [])
        XCTAssertEqual(model.lastLogged, [])
        XCTAssertEqual(model.plate.count, 2, "the plate comes back to fix")
    }

    func testThePlateSavesAsAMeal() throws {
        let model = FoodModel(store: try Fixture.store(), now: { Fixture.at(4, 8) })
        model.add(PlateItem(.food(Fixture.salmon, grams: 150)))
        model.add(Plate.plateItem(Fixture.bowl, servings: 1, foods: model.snapshot.foods))
        model.add(PlateItem(.quick(name: "Acme bar", nutrients: ["kcal": 200])))
        let meal = try XCTUnwrap(model.savePlateAsMeal(named: " Salmon and bowl "))
        XCTAssertEqual(meal.name, "Salmon and bowl")
        // The bowl goes in as its ingredients; the quick line is left out.
        XCTAssertEqual(meal.items.map(\.grams), [150, 150, 100, 5])
        XCTAssertNotNil(model.snapshot.meals.first { $0.id == meal.id })
        XCTAssertNil(model.savePlateAsMeal(named: "   "))
    }

    func testStarsLastOnThePhone() throws {
        let store = try Fixture.store()
        let model = FoodModel(store: store, now: { Fixture.at(4, 8) })
        model.toggleStar(Fixture.salmon.id)
        model.toggleStar(Fixture.bowl.id)
        model.toggleStar(Fixture.salmon.id)
        XCTAssertEqual(FoodModel(store: store, now: { Fixture.at(4, 8) }).starred, [Fixture.bowl.id])
    }
}
