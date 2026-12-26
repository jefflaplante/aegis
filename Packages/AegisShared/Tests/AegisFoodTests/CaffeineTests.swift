import AegisCore
import XCTest

@testable import AegisFood

/// Caffeine from the food log and what the widgets draw from. Every
/// figure here is invented.
@MainActor
final class CaffeineTests: XCTestCase {
    private static let coffee = Food(
        id: Fixture.id(1, 40), name: "Acme coffee", serving: [Serving(label: "1 cup", grams: 240)],
        per100g: ["kcal": 1, "caffeine": 40])
    private static let pill = Supplement(
        id: Fixture.id(3, 40), name: "Acme caffeine", doseLabel: "1 tablet", perDose: ["caffeine": 100], schedule: Schedule(slots: ["morning"]))

    private func dose(_ mg: Double, _ at: Date, day: String = Fixture.day(4)) -> CaffeineDose { CaffeineDose(at: at, day: day, mg: mg) }

    private func cup(at: Date, grams: Double = 240, dayEnd: Int = DayEnd.midnight) -> Entry {
        Plate.entries([PlateItem(.food(Self.coffee, grams: grams))], at: at, dayEnd: dayEnd, zone: Fixture.utc)[0]
    }

    // MARK: Decay

    func testHalfOfADoseIsGoneEveryFiveHours() {
        let taken = Fixture.at(4, 8)
        let doses = [dose(200, taken)]
        XCTAssertEqual(Caffeine.left(doses, at: taken), 200, accuracy: 0.001)
        XCTAssertEqual(Caffeine.left(doses, at: taken.addingTimeInterval(5 * 3600)), 100, accuracy: 0.001)
        XCTAssertEqual(Caffeine.left(doses, at: taken.addingTimeInterval(10 * 3600)), 50, accuracy: 0.001)
        XCTAssertEqual(Caffeine.left(doses, at: taken.addingTimeInterval(2.5 * 3600)), 200 * pow(0.5, 0.5), accuracy: 0.001)
    }

    func testADoseCountsOnlyOnceTakenAndForTwoDays() {
        let taken = Fixture.at(4, 8)
        let doses = [dose(200, taken)]
        XCTAssertEqual(Caffeine.left(doses, at: taken.addingTimeInterval(-60)), 0)
        XCTAssertGreaterThan(Caffeine.left(doses, at: taken.addingTimeInterval(48 * 3600)), 0)
        XCTAssertEqual(Caffeine.left(doses, at: taken.addingTimeInterval(48 * 3600 + 60)), 0)
    }

    func testDosesAddUp() {
        let doses = [dose(200, Fixture.at(4, 8)), dose(100, Fixture.at(4, 13))]
        XCTAssertEqual(Caffeine.left(doses, at: Fixture.at(4, 13)), 200, accuracy: 0.001)
        XCTAssertEqual(Caffeine.left(doses, at: Fixture.at(4, 18)), 100, accuracy: 0.001)
    }

    // MARK: When it clears

    func testItClearsWhenWhatIsLeftReachesFifty() throws {
        let taken = Fixture.at(4, 8)
        let doses = [dose(200, taken)]
        // 200 -> 50 is two half lives.
        let low = try XCTUnwrap(Caffeine.lowAt(doses, from: taken))
        XCTAssertEqual(low.timeIntervalSince(taken), 10 * 3600, accuracy: 1)
        // Asked later, the answer is the same moment.
        let later = try XCTUnwrap(Caffeine.lowAt(doses, from: taken.addingTimeInterval(3 * 3600)))
        XCTAssertEqual(later.timeIntervalSince(taken), 10 * 3600, accuracy: 1)
        XCTAssertEqual(Caffeine.left(doses, at: low), Caffeine.low, accuracy: 0.01)
    }

    func testNothingToWaitForWhenAlreadyUnderFifty() {
        XCTAssertNil(Caffeine.lowAt([], from: Fixture.at(4, 8)))
        XCTAssertNil(Caffeine.lowAt([dose(40, Fixture.at(4, 8))], from: Fixture.at(4, 9)))
        XCTAssertNil(Caffeine.lowAt([dose(200, Fixture.at(4, 8))], from: Fixture.at(4, 20)))
    }

    func testADoseLoggedForLaterIsCountedFromWhenItIsTaken() throws {
        let doses = [dose(100, Fixture.at(4, 8)), dose(100, Fixture.at(4, 13))]
        // At 13:00 there are 50 + 100 mg: 150 -> 50 takes 5 * log2(3) hours.
        let low = try XCTUnwrap(Caffeine.lowAt(doses, from: Fixture.at(4, 9)))
        XCTAssertEqual(low.timeIntervalSince(Fixture.at(4, 13)), 5 * log2(3) * 3600, accuracy: 1)
    }

    // MARK: From the log

    func testDosesComeFromEntriesAndSupplementsThatCarryCaffeine() {
        let now = Fixture.at(4, 14)
        var snapshot = FoodSnapshot()
        var removed = cup(at: Fixture.at(4, 9))
        removed.deleted = true
        snapshot.entries = [
            cup(at: Fixture.at(4, 7)), cup(at: Fixture.at(4, 10), grams: 360), removed,
            // Older than two days.
            cup(at: Fixture.at(2, 9)),
            Plate.entries([PlateItem(.food(Fixture.rice, grams: 200))], at: Fixture.at(4, 12), zone: Fixture.utc)[0],
        ]
        snapshot.supplements = [Self.pill, Fixture.d3]
        snapshot.doses = [
            Dose(supplementID: Self.pill.id, day: Fixture.day(4), slot: "morning", at: FoodTime.stamp(Fixture.at(4, 8), zone: Fixture.utc), count: 2),
            Dose(supplementID: Fixture.d3.id, day: Fixture.day(4), slot: "morning", at: FoodTime.stamp(Fixture.at(4, 8), zone: Fixture.utc)),
        ]
        let doses = Caffeine.doses(in: snapshot, now: now)
        XCTAssertEqual(doses.map(\.mg), [96, 200, 144])
        XCTAssertEqual(doses.map(\.at), [Fixture.at(4, 7), Fixture.at(4, 8), Fixture.at(4, 10)])
        XCTAssertEqual(Caffeine.total(doses, on: Fixture.day(4)), 440)
        XCTAssertEqual(Caffeine.total(doses, on: Fixture.day(5)), 0)
    }

    func testALogWithNoCaffeineHasNoDoses() {
        var snapshot = FoodSnapshot()
        snapshot.entries = [Plate.entries([PlateItem(.food(Fixture.rice, grams: 200))], at: Fixture.at(4, 12), zone: Fixture.utc)[0]]
        XCTAssertEqual(Caffeine.doses(in: snapshot, now: Fixture.at(4, 14)), [])
    }

    // MARK: What the widgets read

    func testAnEmptyGlanceHasNothingToShow() {
        let glance = FoodGlance(dayEnd: DayEnd.standard)
        XCTAssertEqual(glance.caffeine(at: Fixture.at(4, 14), zone: Fixture.utc), CaffeineState(today: 0, left: 0, lowAt: nil))
        XCTAssertEqual(glance.macros(at: Fixture.at(4, 14), zone: Fixture.utc), MacroState(target: nil, logged: .zero))
        XCTAssertNil(glance.macros(at: Fixture.at(4, 14), zone: Fixture.utc).left)
    }

    func testTheDayOfTheLogEndsWhereTheFoodLogSaysItDoes() throws {
        // The day ends at 04:00: a cup at 01:30 on the 5th belongs to the 4th.
        let late = cup(at: Fixture.at(5, 1, 30), dayEnd: DayEnd.standard)
        XCTAssertEqual(late.day, Fixture.day(4))
        var snapshot = FoodSnapshot()
        snapshot.entries = [cup(at: Fixture.at(4, 9), dayEnd: DayEnd.standard), late]
        let glance = FoodGlance(dayEnd: DayEnd.standard, doses: Caffeine.doses(in: snapshot, now: Fixture.at(5, 2)))

        let before = glance.caffeine(at: Fixture.at(5, 3, 59), zone: Fixture.utc)
        XCTAssertEqual(before.today, 192)
        let after = glance.caffeine(at: Fixture.at(5, 4, 1), zone: Fixture.utc)
        XCTAssertEqual(after.today, 0, "a new day of the log")
        XCTAssertGreaterThan(after.left, 60, "but last night's cup is still there")
        XCTAssertNotNil(after.lowAt)
        XCTAssertEqual(glance.dayEnds(after: Fixture.at(5, 2), zone: Fixture.utc), Fixture.at(5, 4))
        XCTAssertEqual(glance.dayEnds(after: Fixture.at(5, 5), zone: Fixture.utc), Fixture.at(6, 4))
    }

    func testOverTheLimit() {
        XCTAssertFalse(CaffeineState(today: 400, left: 0, lowAt: nil).over)
        XCTAssertTrue(CaffeineState(today: 401, left: 0, lowAt: nil).over)
    }

    func testMacrosFollowTheDayAndKeepTheLastTargetPastTheDaysKept() throws {
        let goal = MacroFigures(kcal: 2400, protein: 140, carbs: 300, fat: 70)
        let rest = MacroFigures(kcal: 2200, protein: 140, carbs: 250, fat: 70)
        let glance = FoodGlance(
            dayEnd: DayEnd.midnight, targets: [Fixture.day(4): goal, Fixture.day(5): rest],
            logged: [Fixture.day(4): MacroFigures(kcal: 1000, protein: 60, carbs: 120, fat: 30)])

        let today = glance.macros(at: Fixture.at(4, 14), zone: Fixture.utc)
        XCTAssertEqual(today.target, goal)
        XCTAssertEqual(try XCTUnwrap(today.left).kcal, 1400)
        XCTAssertEqual(try XCTUnwrap(today.left).protein, 80)

        let tomorrow = glance.macros(at: Fixture.at(5, 0, 1), zone: Fixture.utc)
        XCTAssertEqual(tomorrow, MacroState(target: rest, logged: .zero))
        XCTAssertEqual(glance.macros(at: Fixture.at(9, 12), zone: Fixture.utc).target, rest)
    }

    func testPastATargetWhatIsLeftIsUnderZero() throws {
        let state = MacroState(
            target: MacroFigures(kcal: 2000, protein: 100, carbs: 200, fat: 60), logged: MacroFigures(kcal: 2080, protein: 90, carbs: 0, fat: 0))
        XCTAssertEqual(try XCTUnwrap(state.left).kcal, -80)
        XCTAssertEqual(MacrosGlanceView.energy(state).figure, "80")
        XCTAssertTrue(MacrosGlanceView.energy(state).over)
        XCTAssertEqual(MacrosGlanceView.energy(MacroState(target: nil, logged: state.logged)).label, "kcal logged")
    }

    // MARK: The model

    func testTheModelLeavesCaffeineTargetsAndTotalsForTheWidgets() throws {
        let now = Fixture.at(4, 20)
        let store = try Fixture.store()
        try store.save(Self.coffee, now: now)
        try store.setState(
            settings: FoodSettings(trainingDays: nil), target: Target(avgKcal: 2400, proteinG: 140, fatG: 70), phase: nil, checkin: nil,
            expenditure: nil)
        let model = FoodModel(store: store, now: { now })
        model.log(Plate.entries(
            [PlateItem(.food(Self.coffee, grams: 240)), PlateItem(.food(Fixture.salmon, grams: 150))], at: now.addingTimeInterval(-3600),
            dayEnd: model.dayEnd))

        let glance = model.glance()
        let today = FoodTime.logDay(now, dayEnd: model.dayEnd)
        XCTAssertEqual(glance.dayEnd, model.dayEnd)
        XCTAssertEqual(glance.doses.map(\.mg), [96])
        XCTAssertEqual(glance.targets.count, FoodGlance.days)
        XCTAssertEqual(glance.targets[today]?.kcal, 2400)
        XCTAssertEqual(glance.targets[today]?.protein, 140)
        XCTAssertEqual(glance.logged.keys.sorted(), [today])
        XCTAssertEqual(try XCTUnwrap(glance.logged[today]).protein, 33, accuracy: 0.5)

        let state = glance.caffeine(at: now)
        XCTAssertEqual(state.today, 96)
        XCTAssertEqual(state.left, 96 * pow(0.5, 0.2), accuracy: 0.01)
    }

    func testWithNoTargetTheModelLeavesOnlyTheTotals() throws {
        let now = Fixture.at(4, 20)
        let model = FoodModel(store: try Fixture.store(), now: { now })
        model.log(Plate.entries([PlateItem(.food(Fixture.rice, grams: 200))], at: now, dayEnd: model.dayEnd))
        let glance = model.glance()
        XCTAssertEqual(glance.targets, [:])
        XCTAssertEqual(glance.doses, [])
        XCTAssertEqual(glance.macros(at: now).logged.kcal, 260)
    }

    func testTheDemoHasCoffeeToShow() throws {
        let store = try FoodStore()
        let now = try XCTUnwrap(FoodTime.calendar().date(bySettingHour: 14, minute: 0, second: 0, of: Fixture.at(12, 12, zone: .current)))
        try FoodDemo.load(into: store, now: now)
        let model = FoodModel(store: store, isDemo: true, now: { now })
        let state = model.glance().caffeine(at: now)
        XCTAssertEqual(state.today, 236, "a cup at 07:10 and a larger one at 10:20")
        XCTAssertGreaterThan(state.left, 100)
        XCTAssertNotNil(state.lowAt)
        XCTAssertNotNil(model.glance().macros(at: now).target)
    }

    // MARK: The file

    // MARK: Coffee orders

    func testTheCoffeeOrdersCarryTheirCaffeine() {
        XCTAssertEqual(Coffee.orders.map(\.name), ["Latte, 12 oz, double shot, 2% milk", "Espresso, double", "Pour over, 12 oz"])
        XCTAssertEqual(Coffee.standard, Coffee.latte)
        XCTAssertEqual(Set(Coffee.orders.map(\.id)).count, 3)
        // Two shots either way; the pour over is the strongest.
        XCTAssertEqual(Coffee.latte.caffeine, 127, accuracy: 0.5)
        XCTAssertEqual(Coffee.espresso.caffeine, 127, accuracy: 0.5)
        XCTAssertEqual(Coffee.pourOver.caffeine, 142, accuracy: 0.5)
        XCTAssertEqual(Coffee.latte.nutrients.kcal, 140, accuracy: 1)
        XCTAssertEqual(Coffee.latte.nutrients.protein, 9, accuracy: 0.1)
        XCTAssertLessThan(Coffee.espresso.nutrients.kcal, 10)
    }

    func testLoggingACoffeeSavesItsFoodOnceAndCountsItsCaffeine() throws {
        let now = Fixture.at(4, 20)
        let model = FoodModel(store: try Fixture.store(), now: { now })
        model.log(coffee: Coffee.standard)
        model.log(coffee: Coffee.standard)
        XCTAssertEqual(model.snapshot.foods[Coffee.latte.id]?.name, Coffee.latte.name)
        XCTAssertEqual(model.snapshot.entries.map(\.foodID), [Coffee.latte.id, Coffee.latte.id])
        XCTAssertEqual(model.glance().caffeine(at: now).today, 254, accuracy: 1)

        // Once it is in the library, the library's copy is what is logged.
        var mine = try XCTUnwrap(model.snapshot.foods[Coffee.latte.id])
        mine.per100g["caffeine"] = 20
        try model.store.save(mine, now: now)
        model.reload()
        model.log(coffee: Coffee.standard)
        XCTAssertEqual(model.snapshot.entries.compactMap { $0.nutrients["caffeine"] }.min() ?? 0, 66, accuracy: 0.5)
    }

    // MARK: Coffees tapped on the widget

    func testATapCountsInTheWidgetsUntilTheAppLogsIt() {
        let now = Fixture.at(4, 9)
        var taps = CoffeeTaps()
        taps.add(Coffee.standard, at: now, id: Fixture.id(9, 1))
        var glance = FoodGlance(dayEnd: DayEnd.midnight)
        glance.logged[Fixture.day(4)] = MacroFigures(kcal: 300, protein: 20, carbs: 30, fat: 10)

        let counted = glance.adding(taps.taps, zone: Fixture.utc)
        XCTAssertEqual(counted.caffeine(at: now, zone: Fixture.utc).today, 127, accuracy: 0.5)
        XCTAssertEqual(counted.macros(at: now, zone: Fixture.utc).logged.kcal, 440, accuracy: 1)
        XCTAssertEqual(glance.adding([], zone: Fixture.utc), glance)
    }

    func testATapCanBeTakenBackForTwoMinutes() {
        let now = Fixture.at(4, 9)
        var taps = CoffeeTaps()
        taps.add(Coffee.standard, at: now.addingTimeInterval(-3600), id: Fixture.id(9, 1))
        // An hour on, the offer is over.
        XCTAssertNil(taps.undoable(at: now))
        XCTAssertNil(taps.undoEnds(after: now))
        XCTAssertFalse(taps.undo(at: now))

        taps.add(Coffee.standard, at: now, id: Fixture.id(9, 2))
        XCTAssertEqual(taps.undoable(at: now.addingTimeInterval(119))?.id, Fixture.id(9, 2))
        XCTAssertNil(taps.undoable(at: now.addingTimeInterval(120)))
        XCTAssertEqual(taps.undoEnds(after: now), now.addingTimeInterval(120))
        // Only the latest goes.
        XCTAssertTrue(taps.undo(at: now.addingTimeInterval(60)))
        XCTAssertEqual(taps.taps.map(\.id), [Fixture.id(9, 1)])
    }

    func testTheAppLogsEachTapOnceAtTheTimeOfTheTap() throws {
        let now = Fixture.at(4, 20)
        let model = FoodModel(store: try Fixture.store(), now: { now })
        var taps = CoffeeTaps()
        taps.add(Coffee.standard, at: now.addingTimeInterval(-2 * 3600), id: Fixture.id(9, 1))
        taps.taps.append(CoffeeTap(Coffee.Order(food: Self.coffee, grams: 240), at: now, id: Fixture.id(9, 2)))

        model.take(taps.taps)
        model.take(taps.taps)
        // The order that is not one of the coffee orders is left out.
        XCTAssertEqual(model.snapshot.entries.map(\.id), [Fixture.id(9, 1)])
        let entry = try XCTUnwrap(model.snapshot.entries.first)
        XCTAssertEqual(FoodTime.date(stamp: entry.at), now.addingTimeInterval(-2 * 3600))
        XCTAssertEqual(entry.foodID, Coffee.latte.id)
        XCTAssertEqual(model.glance().caffeine(at: now).left, 127 * pow(0.5, 0.4), accuracy: 0.5)
    }

    func testTheGlanceIsWrittenOnceAndReadBack() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("glance-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let glance = FoodGlance(
            dayEnd: DayEnd.standard, doses: [dose(96, Fixture.at(4, 7))],
            targets: [Fixture.day(4): MacroFigures(kcal: 2400, protein: 140, carbs: 300, fat: 70)],
            logged: [Fixture.day(4): MacroFigures(kcal: 500, protein: 30, carbs: 60, fat: 15)])
        XCTAssertNil(GlanceStore.read(FoodGlance.self, name: FoodGlance.file, in: directory))
        XCTAssertTrue(GlanceStore.write(glance, name: FoodGlance.file, in: directory))
        XCTAssertFalse(GlanceStore.write(glance, name: FoodGlance.file, in: directory), "nothing changed, so the widgets are not told")
        XCTAssertEqual(GlanceStore.read(FoodGlance.self, name: FoodGlance.file, in: directory), glance)
        var changed = glance
        changed.doses.append(dose(96, Fixture.at(4, 10)))
        XCTAssertTrue(GlanceStore.write(changed, name: FoodGlance.file, in: directory))
        // With no shared container there is nowhere to write.
        XCTAssertFalse(GlanceStore.write(glance, name: FoodGlance.file, in: nil))
        XCTAssertNil(GlanceStore.read(FoodGlance.self, name: FoodGlance.file, in: nil))
    }

    func testAWidgetsLinkNamesWhatToOpen() throws {
        XCTAssertEqual(GlanceStore.name(in: try XCTUnwrap(GlanceStore.url("caffeine"))), "caffeine")
        XCTAssertEqual(GlanceStore.name(in: try XCTUnwrap(URL(string: "aegis://widget/training"))), "training")
        XCTAssertNil(GlanceStore.name(in: try XCTUnwrap(URL(string: "https://example.com/widget/training"))))
        XCTAssertNil(GlanceStore.name(in: try XCTUnwrap(URL(string: "aegis://other/training"))))
    }
}
