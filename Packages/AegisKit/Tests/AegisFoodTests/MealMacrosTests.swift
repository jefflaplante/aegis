import XCTest
@testable import AegisFood

/// A meal's energy split, its share of the day's targets, and what is
/// suggested to meet it. Every food and figure is invented.
@MainActor
final class MealMacrosTests: XCTestCase {
    private static let tofu = Food(
        id: Fixture.id(1, 20), name: "Acme firm tofu", serving: [Serving(label: "1/2 block", grams: 200)],
        per100g: ["kcal": 144, "protein": 17, "carbs": 3, "fat": 9])
    private static let chicken = Food(
        id: Fixture.id(1, 21), name: "Acme chicken breast", serving: [Serving(label: "1 breast", grams: 150)],
        per100g: ["kcal": 165, "protein": 31, "carbs": 0, "fat": 3.6], flags: ["meat"])
    private static let ale = Food(
        id: Fixture.id(1, 22), name: "Acme pale ale", serving: [Serving(label: "1 can", grams: 355)],
        per100g: ["kcal": 43, "protein": 0.5, "carbs": 3.6, "fat": 0, "alcohol_g": 4.1], drink: DrinkServing(ml: 355, abv: 5.2))
    private static let archived = Food(
        id: Fixture.id(1, 23), name: "Acme old protein bar", per100g: ["kcal": 380, "protein": 40, "carbs": 30, "fat": 10], archived: true)

    private func logged(_ food: Food, grams: Double, day: Int, hour: Int = 12) -> Entry {
        Plate.entries([PlateItem(.food(food, grams: grams))], at: Fixture.at(day, hour), zone: Fixture.utc)[0]
    }

    /// The four fixture foods and the ones above, each logged lately.
    private func snapshot() -> FoodSnapshot {
        var s = FoodSnapshot()
        for food in [Fixture.lentils, Fixture.rice, Fixture.salmon, Fixture.oil, Self.tofu, Self.chicken, Self.ale, Self.archived] {
            s.foods[food.id] = food
        }
        s.meals = [Fixture.bowl]
        s.entries = [
            logged(Fixture.rice, grams: 200, day: 1), logged(Fixture.rice, grams: 200, day: 2), logged(Fixture.salmon, grams: 150, day: 1),
            logged(Fixture.salmon, grams: 150, day: 2), logged(Fixture.salmon, grams: 120, day: 3), logged(Self.tofu, grams: 200, day: 2),
            logged(Fixture.oil, grams: 10, day: 1), logged(Self.chicken, grams: 150, day: 1), logged(Self.ale, grams: 355, day: 1, hour: 19),
            logged(Self.archived, grams: 60, day: 1), logged(Fixture.lentils, grams: 200, day: 3),
        ]
        return s
    }

    // MARK: The split

    func testTheSplitIsOfTheEnergyTheGramsCarryAndAddsToOne() {
        let share = MacroShare.of(["kcal": 999, "protein": 30, "carbs": 40, "fat": 20])
        XCTAssertEqual(share.protein, 120.0 / 460, accuracy: 1e-9)
        XCTAssertEqual(share.carbs, 160.0 / 460, accuracy: 1e-9)
        XCTAssertEqual(share.fat, 180.0 / 460, accuracy: 1e-9)
        XCTAssertEqual(share.alcohol, 0)
        XCTAssertEqual(share.protein + share.carbs + share.fat + share.alcohol, 1, accuracy: 1e-9)
        XCTAssertEqual(MacroShare.percent(share.protein), 26)
    }

    func testAlcoholIsAFourthPartAndNoEnergyIsNoSplit() {
        let share = MacroShare.of(["kcal": 150, "carbs": 13, "alcohol_g": 14])
        XCTAssertEqual(share.alcohol, 98.0 / 150, accuracy: 1e-9)
        XCTAssertEqual(share.carbs, 52.0 / 150, accuracy: 1e-9)
        XCTAssertEqual(MacroShare.of(["kcal": 200]), MacroShare())
        XCTAssertTrue(MacroShare.of([:]).isEmpty)
    }

    // MARK: The meal's share of the day

    func testThePartsOfADay() {
        XCTAssertEqual(DayPart.of(hour: 7), .morning)
        XCTAssertEqual(DayPart.of(hour: 11), .midday)
        XCTAssertEqual(DayPart.of(hour: 15), .midday)
        XCTAssertEqual(DayPart.of(hour: 16), .evening)
        // Half past one at night, with the day ending at four, is still the evening before.
        XCTAssertEqual(DayPart.at(Fixture.at(3, 1, 30), dayEnd: 240, zone: Fixture.utc), .evening)
        XCTAssertEqual(DayPart.at(Fixture.at(3, 6), dayEnd: 240, zone: Fixture.utc), .morning)
    }

    private func history(days: Int, complete: Bool = true) -> (entries: [Entry], marks: [String: DayMark]) {
        var entries: [Entry] = []
        var marks: [String: DayMark] = [:]
        for day in 1...days {
            entries.append(Fixture.entry("m\(day)", day: day, hour: 8, nutrients: ["kcal": 400]))
            entries.append(Fixture.entry("n\(day)", day: day, hour: 13, nutrients: ["kcal": 600]))
            entries.append(Fixture.entry("e\(day)", day: day, hour: 19, nutrients: ["kcal": 1000]))
            marks[Fixture.day(day)] = DayMark(day: Fixture.day(day), complete: complete)
        }
        return (entries, marks)
    }

    func testSharesAreTheOwnersUsualSplitOfCompleteDays() {
        let (entries, marks) = history(days: 8)
        let shares = MealBudget.shares(entries: entries, days: marks, today: Fixture.day(9), zone: Fixture.utc)
        XCTAssertEqual(shares[.morning] ?? 0, 0.2, accuracy: 1e-9)
        XCTAssertEqual(shares[.midday] ?? 0, 0.3, accuracy: 1e-9)
        XCTAssertEqual(shares[.evening] ?? 0, 0.5, accuracy: 1e-9)
    }

    func testTooFewCompleteDaysMakeThePartsEqual() {
        let few = history(days: 6)
        XCTAssertEqual(MealBudget.shares(entries: few.entries, days: few.marks, today: Fixture.day(9), zone: Fixture.utc), MealBudget.equalShares)
        let open = history(days: 8, complete: false)
        XCTAssertEqual(MealBudget.shares(entries: open.entries, days: open.marks, today: Fixture.day(9), zone: Fixture.utc), MealBudget.equalShares)
        // Today itself never counts.
        let (entries, marks) = history(days: 7)
        XCTAssertEqual(MealBudget.shares(entries: entries, days: marks, today: Fixture.day(7), zone: Fixture.utc), MealBudget.equalShares)
    }

    func testAMealHoldsItsPartOfWhatIsLeft() {
        let shares: [DayPart: Double] = [.morning: 0.2, .midday: 0.3, .evening: 0.5]
        let target = MacroFigures(kcal: 2000, protein: 140, carbs: 220, fat: 60)
        let logged = MacroFigures(kcal: 400, protein: 20, carbs: 60, fat: 10)
        let midday = MealBudget.budget(target: target, logged: logged, part: .midday, shares: shares)
        XCTAssertEqual(midday.kcal, 600, accuracy: 1e-6)
        XCTAssertEqual(midday.protein, 45, accuracy: 1e-6)
        XCTAssertEqual(midday.carbs, 60, accuracy: 1e-6)
        XCTAssertEqual(midday.fat, 18.75, accuracy: 1e-6)
        // The evening gets all that is left; the morning its fifth of the whole day.
        XCTAssertEqual(MealBudget.budget(target: target, logged: logged, part: .evening, shares: shares), target - logged)
        XCTAssertEqual(MealBudget.budget(target: target, logged: .zero, part: .morning, shares: shares).kcal, 400, accuracy: 1e-6)
        // Past the target leaves nothing, never less.
        let over = MealBudget.budget(target: target, logged: MacroFigures(kcal: 2400, protein: 100, carbs: 300, fat: 80), part: .evening, shares: shares)
        XCTAssertEqual(over, MacroFigures(kcal: 0, protein: 40, carbs: 0, fat: 0))
    }

    func testTheGapIsTheBudgetLessThePlate() {
        let plan = MealPlan(
            target: MacroFigures(kcal: 2000, protein: 140, carbs: 220, fat: 60), logged: .zero,
            plate: MacroFigures(kcal: 700, protein: 20, carbs: 90, fat: 10), part: .midday,
            budget: MacroFigures(kcal: 600, protein: 45, carbs: 60, fat: 20), suggestions: [])
        XCTAssertEqual(plan.gap, MacroFigures(kcal: -100, protein: 25, carbs: -30, fat: 10))
        XCTAssertFalse(plan.fits)
        var close = plan
        close.plate = MacroFigures(kcal: 615, protein: 44, carbs: 10, fat: 40)
        XCTAssertTrue(close.fits)
    }

    // MARK: Suggestions

    /// With 200 g of rice on the plate, protein is what this is shortest of.
    private let budget = MacroFigures(kcal: 600, protein: 50, carbs: 60, fat: 15)

    func testAPlateShortOfProteinIsOfferedTheProteinFoodFirst() throws {
        let s = snapshot()
        let plate = [PlateItem(.food(Fixture.rice, grams: 200))]
        let found = MealSuggest.suggestions(plate: plate, budget: budget, snapshot: s)
        XCTAssertFalse(found.isEmpty)
        XCTAssertLessThanOrEqual(found.count, MealSuggest.limit)
        let first = try XCTUnwrap(found.first)
        XCTAssertTrue([Fixture.salmon.name, Self.tofu.name].contains(first.name), first.name)
        XCTAssertTrue(first.reason.hasPrefix("+"), first.reason)
        XCTAssertTrue(first.reason.contains("g protein"), first.reason)
        guard case .add(let item) = first.action else { return XCTFail("not an addition") }
        XCTAssertGreaterThanOrEqual(MacroShare.of(item.nutrients).protein, MealSuggest.proteinShare)
        // It closes the distance and stays within the energy budget.
        let gap = budget - MacroFigures(Plate.total(plate))
        let after = gap - MacroFigures(item.nutrients)
        XCTAssertLessThan(MealSuggest.distance(after, budget: budget), MealSuggest.distance(gap, budget: budget) * 0.9)
        XCTAssertGreaterThanOrEqual(after.kcal, -0.05 * budget.kcal)
    }

    func testWhatIsOnThePlateArchivedADrinkOrAvoidedIsNeverOffered() {
        let s = snapshot()
        let found = MealSuggest.suggestions(plate: [PlateItem(.food(Fixture.rice, grams: 200))], budget: budget, snapshot: s)
        let names = Set(found.map(\.name))
        XCTAssertFalse(names.contains(Fixture.rice.name))
        XCTAssertFalse(names.contains(Self.chicken.name))
        XCTAssertFalse(names.contains(Self.ale.name))
        XCTAssertFalse(names.contains(Self.archived.name))
        // With nothing ruled out by the diet, the chicken may be offered.
        var open = s
        open.settings.diet = "none"
        let wide = MealSuggest.suggestions(
            plate: [PlateItem(.food(Fixture.rice, grams: 200))], budget: MacroFigures(kcal: 600, protein: 60, carbs: 60, fat: 8), snapshot: open)
        XCTAssertTrue(wide.map(\.name).contains(Self.chicken.name), "\(wide.map(\.name))")
    }

    func testAFoodNeverLoggedIsNotOffered() {
        var s = snapshot()
        s.entries.removeAll { $0.foodID == Self.tofu.id || $0.foodID == Fixture.salmon.id }
        let found = MealSuggest.suggestions(plate: [PlateItem(.food(Fixture.rice, grams: 200))], budget: budget, snapshot: s)
        XCTAssertFalse(found.map(\.name).contains(Self.tofu.name))
        XCTAssertFalse(found.map(\.name).contains(Fixture.salmon.name))
    }

    func testTheUsualAmountIsTheOneLoggedMostOften() {
        let uses = MealSuggest.uses(in: snapshot().entries)
        XCTAssertEqual(uses.foods[Fixture.salmon.id]?.count, 3)
        XCTAssertEqual(uses.foods[Fixture.salmon.id]?.usual, 150)
        XCTAssertNil(uses.foods[Self.ale.id], "a drink is not counted")
    }

    func testAPlatePastItsEnergyGetsOneHintToHalve() throws {
        let rice = PlateItem(.food(Fixture.rice, grams: 400))
        let oil = PlateItem(.food(Fixture.oil, grams: 10))
        let tight = MacroFigures(kcal: 300, protein: 30, carbs: 40, fat: 10)
        let found = MealSuggest.suggestions(plate: [oil, rice], budget: tight, snapshot: snapshot())
        XCTAssertEqual(found.count, 1)
        let hint = try XCTUnwrap(found.first)
        XCTAssertEqual(hint.action, .halve(rice.id))
        XCTAssertEqual(hint.reason, "Half the Acme brown rice saves 260 kcal.")
        XCTAssertTrue(hint.isTrim)
    }

    func testAPlateThatMeetsItsBudgetGetsNothing() {
        let found = MealSuggest.suggestions(
            plate: [PlateItem(.quick(name: "Acme bowl", nutrients: ["kcal": 600, "protein": 50, "carbs": 60, "fat": 15]))], budget: budget,
            snapshot: snapshot())
        XCTAssertEqual(found, [])
    }

    func testHalvingKeepsAChangedMealsChange() {
        let foods = Fixture.foods
        let whole = Plate.plateItem(Fixture.bowl, servings: 2, foods: foods)
        let half = Plate.scaled(whole, by: 0.5, foods: foods)
        XCTAssertEqual(half, { var i = Plate.plateItem(Fixture.bowl, servings: 1, foods: foods); i.id = whole.id; return i }())
        XCTAssertFalse(half.isChanged(foods: foods))

        let changed = Plate.override(whole, foodID: Fixture.oil.id, grams: 30, foods: foods)
        let halved = Plate.scaled(changed, by: 0.5, foods: foods)
        guard case .meal(_, let servings, let items) = halved.what else { return XCTFail("not a meal") }
        XCTAssertEqual(servings, 1)
        XCTAssertEqual(items.first { $0.foodID == Fixture.oil.id }?.grams, 15)
        XCTAssertTrue(halved.isChanged(foods: foods))

        let quick = Plate.scaled(PlateItem(.quick(name: "Acme bar", nutrients: ["kcal": 210, "protein": 8])), by: 0.5, foods: foods)
        XCTAssertEqual(quick.nutrients, ["kcal": 105, "protein": 4])
    }

    // MARK: The model

    private func model(target: Target?, now: Date = Fixture.at(4, 20)) throws -> FoodModel {
        let store = try Fixture.store()
        try store.save(Self.tofu, now: now)
        try store.setState(settings: FoodSettings(trainingDays: nil), target: target, phase: nil, checkin: nil, expenditure: nil)
        let model = FoodModel(store: store, now: { now })
        // Something the owner eats, logged yesterday.
        let earlier = now.addingTimeInterval(-24 * 3600)
        model.log(Plate.entries([PlateItem(.food(Self.tofu, grams: 200)), PlateItem(.food(Fixture.salmon, grams: 150))], at: earlier))
        return model
    }

    func testWithNoTargetThereIsNoPlan() throws {
        let model = try model(target: nil)
        model.add(PlateItem(.food(Fixture.rice, grams: 200)))
        XCTAssertNil(model.mealPlan())
    }

    func testThePlanFollowsThePlateAndASuggestionCanBeApplied() throws {
        let model = try model(target: Target(avgKcal: 2000, proteinG: 140, fatG: 60))
        model.add(PlateItem(.food(Fixture.rice, grams: 200)))
        let plan = try XCTUnwrap(model.mealPlan())
        XCTAssertEqual(plan.target, MacroFigures(kcal: 2000, protein: 140, carbs: 225, fat: 60))
        XCTAssertEqual(plan.logged, .zero)
        XCTAssertEqual(plan.plate, MacroFigures(kcal: 260, protein: 6, carbs: 56, fat: 2))
        // Nothing logged and too little history: the parts of the day count the same.
        XCTAssertEqual(plan.budget, MealBudget.budget(target: plan.target, logged: .zero, part: plan.part, shares: MealBudget.equalShares))
        let first = try XCTUnwrap(plan.suggestions.first)
        guard case .add(let item) = first.action else { return XCTFail("not an addition") }

        model.apply(first)
        XCTAssertEqual(model.plate.count, 2)
        XCTAssertEqual(model.plate.last?.name, first.name)
        XCTAssertNotEqual(model.plate.last?.id, item.id, "what goes on the plate has an id of its own")
        let after = try XCTUnwrap(model.mealPlan())
        XCTAssertEqual(after.plate, plan.plate + MacroFigures(item.nutrients))
        XCTAssertFalse(after.suggestions.contains { $0.name == first.name })
    }

    func testAHintToHalveHalvesThatItem() throws {
        let model = try model(target: Target(avgKcal: 400, proteinG: 30, fatG: 10))
        model.add(PlateItem(.food(Fixture.rice, grams: 400)))
        let hint = try XCTUnwrap(try XCTUnwrap(model.mealPlan()).suggestions.first)
        XCTAssertTrue(hint.isTrim)
        model.apply(hint)
        guard case .food(_, let grams) = try XCTUnwrap(model.plate.first).what else { return XCTFail("not a food") }
        XCTAssertEqual(grams, 200)
    }

    func testTheDemoPlateShowsBarsAndAtLeastTwoSuggestions() throws {
        let store = try FoodStore()
        // Early afternoon: the morning and lunch are logged, dinner is not.
        let now = try XCTUnwrap(FoodTime.calendar().date(bySettingHour: 14, minute: 0, second: 0, of: Fixture.at(12, 12, zone: .current)))
        try FoodDemo.load(into: store, now: now)
        let model = FoodModel(store: store, isDemo: true, now: { now })
        model.add(PlateItem(.food(try XCTUnwrap(model.snapshot.foods[FoodDemo.id(1, 5)]), grams: 195)))
        let plan = try XCTUnwrap(model.mealPlan())
        XCTAssertGreaterThan(plan.logged.kcal, 0)
        XCTAssertGreaterThan(plan.budget.kcal, 0)
        XCTAssertLessThan(plan.budget.kcal, plan.target.kcal - plan.logged.kcal, "midday leaves some of the day for the evening")
        XCTAssertGreaterThanOrEqual(plan.suggestions.count, 2, "\(plan.suggestions.map(\.name))")
        XCTAssertFalse(plan.suggestions.contains(where: \.isTrim))
    }
}
