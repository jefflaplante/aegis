import XCTest
@testable import AegisFood

/// The drink arithmetic, held to fuel's own test table
/// (`internal/maths/alcohol_test.go` and the `drink` query's tests), the
/// day's end, and copies with and without drinks. Every figure is invented.
final class AlcoholTests: XCTestCase {
    private let zone = Fixture.la

    // MARK: The arithmetic

    func testDensityIsFuelsTable() {
        let cases: [(abv: Double, want: Double)] = [
            // Rows of the table.
            (0, 0.9982), (5, 0.9911), (40, 0.9480), (45, 0.9396), (50, 0.9302), (95, 0.8114), (100, 0.7893),
            // Between rows, in a straight line: 0.9480 + (0.9396-0.9480)*2/5 = 0.94464
            (42, 0.94464),
            // 0.9911 + (0.9848-0.9911)*0.2/5 = 0.990848
            (5.2, 0.990848),
            // 0.9848 + (0.9790-0.9848)*3.5/5 = 0.98074
            (13.5, 0.98074),
            // 0.8114 + (0.7893-0.8114)*2.5/5 = 0.80035
            (97.5, 0.80035),
            // Outside the table the nearest end is used.
            (-3, 0.9982), (140, 0.7893), (.nan, 0.9982),
        ]
        for c in cases { XCTAssertEqual(Alcohol.density(abv: c.abv), c.want, accuracy: 1e-9, "\(c.abv)%") }
        XCTAssertEqual(Alcohol.ethanolWaterDensity.count, 21)
        // Stronger is lighter, all the way.
        for abv in stride(from: 0.5, through: 100, by: 0.5) {
            XCTAssertLessThan(Alcohol.density(abv: abv), Alcohol.density(abv: abv - 0.5), "at \(abv)%")
        }
    }

    func testAlcoholAndPours() {
        // A 1.5 oz pour (44 ml) of 45%: 44 * 0.45 * 0.789 = 15.6222 g.
        XCTAssertEqual(Alcohol.alcoholG(ml: 44, abv: 45), 15.6222, accuracy: 1e-9)
        // 355 ml of 5%: 355 * 0.05 * 0.789 = 14.00475 g, one US standard drink.
        XCTAssertEqual(Alcohol.alcoholG(ml: 355, abv: 5), 14.00475, accuracy: 1e-9)
        // By weight: 41 g of 45% is 41 / 0.9396 = 43.6356 ml, and
        // 43.6356 * 0.45 * 0.789 = 15.4928 g of alcohol.
        let ml = Alcohol.ml(grams: 41, abv: 45)
        XCTAssertEqual(ml, 43.6356, accuracy: 1e-4)
        XCTAssertEqual(ml, 44, accuracy: 0.5)
        XCTAssertEqual(Alcohol.alcoholG(ml: ml, abv: 45), 15.4928, accuracy: 1e-4)
        XCTAssertEqual(Alcohol.alcoholG(ml: ml, abv: 45), 15.5, accuracy: 0.05)
        // Volume and weight are each other's inverse.
        for abv in [0, 4.7, 13.5, 40, 62] {
            XCTAssertEqual(Alcohol.ml(grams: Alcohol.grams(ml: 150, abv: abv), abv: abv), 150, accuracy: 1e-9, "at \(abv)%")
        }
        // 7 * 14 + 4 * 12.5 = 148 kcal.
        XCTAssertEqual(Alcohol.kcal(alcoholG: 14, carbsG: 12.5), 148, accuracy: 1e-9)
        XCTAssertEqual(Alcohol.kcal(alcoholG: 15.5, carbsG: 0), 108.5, accuracy: 1e-9)
        // Standard drinks: 15.6222 / 14 = 1.1159, to a hundredth; 10 g
        // drinks make it 1.56; no size of drink, no count.
        XCTAssertEqual(Alcohol.drinks(alcoholG: 15.6222), 1.12)
        XCTAssertEqual(Alcohol.drinks(alcoholG: 15.6222, stdDrinkG: 10), 1.56)
        XCTAssertEqual(Alcohol.drinks(alcoholG: 15.6222, stdDrinkG: 0), 0)
    }

    /// The same two pours fuel's `drink` query is tested with.
    func testAPourIsWhatFuelsDrinkQueryAnswers() throws {
        // 41 g of 45% is 43.64 ml, 15.49 g of alcohol, 1.11 standard
        // drinks of 14 g, 108.45 kcal.
        let byWeight = try XCTUnwrap(Pour(abv: 45, grams: 41))
        XCTAssertEqual(byWeight.ml, 43.64, accuracy: 0.01)
        XCTAssertEqual(byWeight.grams, 41)
        XCTAssertEqual(byWeight.alcoholG, 15.49, accuracy: 0.01)
        XCTAssertEqual(byWeight.drinks(), 1.11, accuracy: 0.006)
        XCTAssertEqual(byWeight.kcal, 108.45, accuracy: 0.02)
        XCTAssertEqual(byWeight.alcoholKcal, byWeight.kcal, accuracy: 1e-9)
        XCTAssertEqual(byWeight.density, 0.9396, accuracy: 1e-9)
        XCTAssertTrue(byWeight.partial)
        XCTAssertEqual(byWeight.carbsG, 0)

        // By volume with carbohydrate: 355 ml of 5.2% is 14.56 g; 7×14.56
        // + 4×12.8 = 153.1 kcal; it weighs 355 × 0.990848 = 351.75 g.
        let byVolume = try XCTUnwrap(Pour(abv: 5.2, ml: 355, carbs: 12.8))
        XCTAssertEqual(byVolume.alcoholG, 14.56, accuracy: 0.01)
        XCTAssertEqual(byVolume.kcal, 153.15, accuracy: 0.05)
        XCTAssertEqual(byVolume.grams, 351.75, accuracy: 0.01)
        XCTAssertFalse(byVolume.partial)
        // Per 100 g: alcohol 5.2 × 0.789 / 0.990848 = 4.14; carbs 12.8 /
        // 351.75 × 100 = 3.64; energy 7 × 4.1407 + 4 × 3.6389 = 43.54.
        assertNutrients(byVolume.per100g, ["alcohol_g": 4.14, "carbs": 3.64, "kcal": 43.54])

        // What fuel refuses is nil here.
        XCTAssertNil(Pour(abv: 0, ml: 44))
        XCTAssertNil(Pour(abv: 140, ml: 44))
        XCTAssertNil(Pour(abv: 45, ml: 0))
        XCTAssertNil(Pour(abv: 45, ml: 5001))
        XCTAssertNil(Pour(abv: 45, grams: -1))
        XCTAssertNil(Pour(abv: 45, ml: 44, carbs: 1001))
    }

    func testADrinkIsTwoGramsOfAlcoholOrMore() {
        XCTAssertFalse(["kcal": 210.0].isDrink)
        XCTAssertFalse(["kcal": 300, "alcohol_g": 1.99].isDrink)
        XCTAssertTrue(["kcal": 14, "alcohol_g": 2].isDrink)
        XCTAssertEqual(Alcohol.drinkMinG, 2)
        XCTAssertEqual(["kcal": 14, "alcohol_g": 2].alcohol, 2)
        XCTAssertEqual(["kcal": 14.0].alcohol, 0)
    }

    // MARK: The builder

    func testTheBuildersDefaults() {
        // The default spirit pour is 1.5 oz (44 ml) at 45%.
        let spirit = DrinkDraft(kind: .spirit)
        XCTAssertEqual(spirit.ml, 44)
        XCTAssertEqual(spirit.abv, 45)
        XCTAssertEqual(DrinkKind.allCases.map(\.label), ["Beer", "Wine", "Spirit", "Cider"])
        for kind in DrinkKind.allCases {
            XCTAssertEqual(kind.glasses.count, 4, kind.rawValue)
            XCTAssertEqual(DrinkDraft(kind: kind).ml, kind.glasses[0].ml)
            XCTAssertNotNil(DrinkDraft(kind: kind).pour, kind.rawValue)
            XCTAssertNil(DrinkDraft(kind: kind).carbs)
        }
        // Another kind brings its own defaults and keeps a typed name.
        var draft = DrinkDraft()
        XCTAssertEqual(draft.kind, .beer)
        draft.name = "Acme house pour"
        draft.grams = 300
        draft.carbs = 10
        draft.choose(.wine)
        XCTAssertEqual(draft.ml, 150)
        XCTAssertEqual(draft.abv, 13)
        XCTAssertNil(draft.grams)
        XCTAssertNil(draft.carbs)
        XCTAssertEqual(draft.title, "Acme house pour")
        draft.name = "  "
        XCTAssertEqual(draft.title, "Wine 13%")
    }

    func testTheBuildersFiguresAndTheFoodItMakes() throws {
        // 44 ml of 45%: 15.6222 g of alcohol, 15.6222 / 14 = 1.12
        // standard drinks, 7 × 15.6222 = 109.36 kcal, 44 × 0.9396 = 41.34 g.
        var draft = DrinkDraft(kind: .spirit)
        draft.name = "Acme rye"
        let pour = try XCTUnwrap(draft.pour)
        XCTAssertEqual(pour.alcoholG, 15.6222, accuracy: 1e-9)
        XCTAssertEqual(pour.drinks(), 1.12)
        XCTAssertEqual(pour.kcal, 109.3554, accuracy: 1e-9)
        XCTAssertEqual(pour.grams, 41.3424, accuracy: 1e-9)
        XCTAssertTrue(pour.partial)

        // The food: one of the owner's, a serving of one glass by weight,
        // and per 100 g alcohol 45 × 0.789 / 0.9396 = 37.79 g, energy 7 ×
        // 37.7874 = 264.51 kcal, carbohydrate counted as 0.
        let food = try XCTUnwrap(draft.food())
        XCTAssertEqual(food.name, "Acme rye")
        XCTAssertEqual(food.source, "mine")
        XCTAssertEqual(food.drink, DrinkServing(ml: 44, abv: 45))
        XCTAssertEqual(food.partial, true)
        XCTAssertEqual(food.serving, [Serving(label: "44 ml", grams: 41.34)])
        assertNutrients(food.per100g, ["alcohol_g": 37.79, "carbs": 0, "kcal": 264.51])
        XCTAssertTrue(food.confirmed)
        // What fuel asks of a drink food: kcal, and alcohol above 0.
        XCTAssertNotNil(food.per100g["kcal"])
        XCTAssertGreaterThan(food.per100g.alcohol, 0)

        // On the plate it is the food by the grams poured, and the entry
        // it makes is a drink: 37.79 × 0.4134 = 15.62 g of alcohol.
        let item = try XCTUnwrap(draft.plateItem())
        guard case .food(let plated, let grams) = item.what else { return XCTFail("not a food") }
        XCTAssertEqual(plated.name, "Acme rye")
        XCTAssertEqual(grams, 41.34)
        assertNutrients(item.nutrients, ["alcohol_g": 15.62, "carbs": 0, "kcal": 109.35])
        XCTAssertTrue(item.nutrients.isDrink)

        // By weight: 41 g on the scale is 43.64 ml and 15.49 g of alcohol.
        // The food is the same one; only the amount logged differs.
        draft.grams = 41
        let weighed = try XCTUnwrap(draft.pour)
        XCTAssertEqual(weighed.ml, 43.6356, accuracy: 1e-4)
        XCTAssertEqual(weighed.alcoholG, 15.4928, accuracy: 1e-4)
        XCTAssertEqual(weighed.kcal, 108.45, accuracy: 0.01)
        guard case .food(let again, let poured)? = draft.plateItem(in: [food.id: food])?.what else { return XCTFail("not a food") }
        XCTAssertEqual(again.id, food.id, "the drink already on the phone is used again")
        XCTAssertEqual(poured, 41)
        draft.grams = 0
        XCTAssertNil(draft.pour)
        XCTAssertNil(draft.plateItem())

        // A label's carbohydrate: 355 ml of 5.2% with 12.8 g. Half the
        // glass by weight carries half of it.
        var ale = DrinkDraft(kind: .beer)
        ale.abv = 5.2
        ale.carbs = 12.8
        let aleFood = try XCTUnwrap(ale.food())
        XCTAssertEqual(aleFood.name, "Beer 5.2%")
        XCTAssertNil(aleFood.partial)
        XCTAssertEqual(aleFood.serving, [Serving(label: "355 ml", grams: 351.75)])
        assertNutrients(aleFood.per100g, ["alcohol_g": 4.14, "carbs": 3.64, "kcal": 43.54])
        ale.grams = 351.75104 / 2
        XCTAssertEqual(try XCTUnwrap(ale.pour).carbsG, 6.4, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(ale.pour).alcoholG, 14.56494 / 2, accuracy: 1e-4)
        // A different strength is a different food.
        var stronger = ale
        stronger.grams = nil
        stronger.abv = 6
        XCTAssertNotEqual(stronger.food(in: [aleFood.id: aleFood])?.id, aleFood.id)

        // A drink food goes over the wire with fuel's keys.
        let object = try Fixture.object(food)
        XCTAssertEqual(object["partial"] as? Bool, true)
        XCTAssertEqual((object["drink"] as? [String: Any])?["ml"] as? Double, 44)
        XCTAssertEqual((object["drink"] as? [String: Any])?["abv"] as? Double, 45)
        XCTAssertNil(try Fixture.object(Fixture.lentils)["drink"])
        XCTAssertNil(try Fixture.object(Fixture.lentils)["partial"])
        XCTAssertNil(try Fixture.object(aleFood)["partial"])
    }

    // MARK: The day's end

    func testDayEndParseAndFormat() {
        for (text, want) in ["04:00": 240, "00:00": 0, "05:30": 330, "12:00": 720, " 03:15 ": 195] {
            XCTAssertEqual(DayEnd.parse(text), want, text)
            XCTAssertEqual(DayEnd.format(want), text.trimmingCharacters(in: .whitespaces))
        }
        for text in ["", "4:00", "04", "12:01", "23:00", "04:60", "aa:bb", "-1:00", "04:00:00"] {
            XCTAssertNil(DayEnd.parse(text), text)
        }
        // The settings: 04:00 until fuel says otherwise, or says nonsense.
        var settings = FoodSettings()
        XCTAssertEqual(settings.dayEndMinutes, 240)
        settings.dayEnd = "05:30"
        XCTAssertEqual(settings.dayEndMinutes, 330)
        settings.dayEnd = "00:00"
        XCTAssertEqual(settings.dayEndMinutes, 0)
        settings.dayEnd = "25:00"
        XCTAssertEqual(settings.dayEndMinutes, 240)
    }

    /// fuel's own table for `LogDay`, on the phone's side of it.
    func testLogDay() throws {
        let plusTwo = try XCTUnwrap(TimeZone(secondsFromGMT: 7200))
        func local(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int) throws -> Date {
            try XCTUnwrap(FoodTime.calendar(zone).date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute)))
        }
        let cases: [(name: String, at: Date?, end: Int, zone: TimeZone, want: String)] = [
            ("an afternoon", FoodTime.date(stamp: "2026-06-10T14:10:00-07:00"), 240, zone, "2026-06-10"),
            ("late evening", FoodTime.date(stamp: "2026-06-10T23:59:00-07:00"), 240, zone, "2026-06-10"),
            ("after midnight", FoodTime.date(stamp: "2026-06-11T00:20:00-07:00"), 240, zone, "2026-06-10"),
            ("a minute before the end", FoodTime.date(stamp: "2026-06-11T03:59:59-07:00"), 240, zone, "2026-06-10"),
            ("at the end", FoodTime.date(stamp: "2026-06-11T04:00:00-07:00"), 240, zone, "2026-06-11"),
            ("a day that ends at midnight", FoodTime.date(stamp: "2026-06-11T00:20:00-07:00"), 0, zone, "2026-06-11"),
            ("a later end", FoodTime.date(stamp: "2026-06-11T05:10:00-07:00"), 330, zone, "2026-06-10"),
            ("across a month", FoodTime.date(stamp: "2026-03-01T01:00:00-08:00"), 240, zone, "2026-02-28"),
            ("across a year", FoodTime.date(stamp: "2027-01-01T02:30:00-08:00"), 240, zone, "2026-12-31"),
            // The owner's clock decides: 03:00 at UTC+2.
            ("another offset", FoodTime.date(stamp: "2026-06-11T03:00:00+02:00"), 240, plusTwo, "2026-06-10"),

            // Clocks go forward on 2026-03-08 in Los Angeles: 02:00 PST
            // becomes 03:00 PDT, and the day is 23 hours long.
            ("spring, before the change", FoodTime.date(stamp: "2026-03-08T01:59:00-08:00"), 240, zone, "2026-03-07"),
            ("spring, 03:30 PDT is 1.5 h after midnight", FoodTime.date(stamp: "2026-03-08T03:30:00-07:00"), 240, zone, "2026-03-07"),
            ("spring, 04:00 PDT", FoodTime.date(stamp: "2026-03-08T04:00:00-07:00"), 240, zone, "2026-03-08"),
            ("spring, in the owner's zone", try local(3, 8, 3, 59), 240, zone, "2026-03-07"),

            // Clocks go back on 2026-11-01: 02:00 PDT becomes 01:00 PST,
            // and 01:30 comes twice.
            ("autumn, the first 01:30", FoodTime.date(stamp: "2026-11-01T01:30:00-07:00"), 240, zone, "2026-10-31"),
            ("autumn, the second 01:30", FoodTime.date(stamp: "2026-11-01T01:30:00-08:00"), 240, zone, "2026-10-31"),
            // 03:30 PST is 4.5 hours after midnight but the clock reads 03:30.
            ("autumn, 03:30 PST", FoodTime.date(stamp: "2026-11-01T03:30:00-08:00"), 240, zone, "2026-10-31"),
            ("autumn, 04:00 PST", FoodTime.date(stamp: "2026-11-01T04:00:00-08:00"), 240, zone, "2026-11-01"),
            ("autumn, in the owner's zone", try local(11, 1, 3, 59), 240, zone, "2026-10-31"),
        ]
        for c in cases {
            XCTAssertEqual(FoodTime.logDay(try XCTUnwrap(c.at, c.name), dayEnd: c.end, zone: c.zone), c.want, c.name)
        }
        // The calendar date is untouched by any of it: weights use that.
        XCTAssertEqual(FoodTime.day(try XCTUnwrap(FoodTime.date(stamp: "2026-06-11T00:20:00-07:00")), zone: zone), "2026-06-11")
    }

    func testEntriesFromThePlateTakeTheDayOfTheLog() throws {
        let item = PlateItem(.quick(name: "Acme oat bar", nutrients: ["kcal": 210]))
        func entry(_ stamp: String, dayEnd: Int) throws -> Entry {
            try XCTUnwrap(Plate.entries([item], at: try XCTUnwrap(FoodTime.date(stamp: stamp)), dayEnd: dayEnd, zone: zone).first)
        }
        // 00:40 on Thursday counts toward Wednesday; the stamp is kept.
        let late = try entry("2026-03-05T00:40:00-08:00", dayEnd: 240)
        XCTAssertEqual(late.day, "2026-03-04")
        XCTAssertEqual(late.at, "2026-03-05T00:40:00-08:00")
        XCTAssertEqual(try entry("2026-03-05T04:00:00-08:00", dayEnd: 240).day, "2026-03-05")
        XCTAssertEqual(try entry("2026-03-05T00:40:00-08:00", dayEnd: 0).day, "2026-03-05")
        // The night the clocks go forward, and the night they go back.
        XCTAssertEqual(try entry("2026-03-08T03:30:00-07:00", dayEnd: 240).day, "2026-03-07")
        XCTAssertEqual(try entry("2026-11-01T01:30:00-08:00", dayEnd: 240).day, "2026-10-31")
        XCTAssertEqual(try entry("2026-11-01T04:00:00-08:00", dayEnd: 240).day, "2026-11-01")

        // "Again" and "one more" are logged now, on the day of the log.
        let now = try XCTUnwrap(FoodTime.date(stamp: "2026-03-06T01:15:00-08:00"))
        let again = CopyDay.again(late, now: now, dayEnd: 240, zone: zone)
        XCTAssertEqual(again.day, "2026-03-05")
        XCTAssertEqual(again.at, "2026-03-06T01:15:00-08:00")
        XCTAssertEqual(CopyDay.again(late, now: now, dayEnd: 0, zone: zone).day, "2026-03-06")

        // "Due now": earlier than the day's end it is still last night.
        XCTAssertEqual(Due.slot(at: now, dayEnd: 240, zone: zone), "bed")
        XCTAssertEqual(Due.slot(at: now, dayEnd: 0, zone: zone), "morning")
        XCTAssertEqual(Due.slot(at: try XCTUnwrap(FoodTime.date(stamp: "2026-03-06T04:00:00-08:00")), dayEnd: 240, zone: zone), "morning")
        XCTAssertEqual(Due.slot(at: try XCTUnwrap(FoodTime.date(stamp: "2026-03-06T21:00:00-08:00")), dayEnd: 240, zone: zone), "bed")
    }

    // MARK: Copying

    private static let ale: Nutrients = ["kcal": 153.15, "carbs": 12.8, "alcohol_g": 14.56]

    /// Tuesday 3 March: breakfast, dinner, an ale with it, a dessert with
    /// a little alcohol in it (1.2 g: not a drink), and a rye after
    /// midnight that counted toward Tuesday.
    private func tuesday() -> [Entry] {
        var rye = Fixture.entry("rye", day: 4, hour: 0, minute: 40, name: "Acme rye", nutrients: ["kcal": 109.35, "alcohol_g": 15.62], zone: zone)
        rye.day = "2026-03-03"
        return [
            Fixture.entry("breakfast", day: 3, hour: 7, minute: 30, zone: zone),
            Fixture.entry("dinner", day: 3, hour: 19, minute: 10, name: "Acme salmon plate", nutrients: ["kcal": 500], zone: zone),
            Fixture.entry("ale", day: 3, hour: 19, minute: 40, name: "Acme pale ale", nutrients: Self.ale, zone: zone),
            Fixture.entry("dessert", day: 3, hour: 20, minute: 5, name: "Acme tiramisu", nutrients: ["kcal": 300, "alcohol_g": 1.2], zone: zone),
            rye,
        ]
    }

    func testACopyLeavesDrinksOutUnlessItIsToldToIncludeThem() {
        let now = Fixture.at(5, 9, 0, zone: zone)
        // Off by default: the ale and the rye stay behind; the dessert is food.
        let food = CopyDay.copies(of: tuesday(), onto: "2026-03-05", now: now, zone: zone)
        XCTAssertEqual(food.map(\.copiedFrom), ["breakfast", "dinner", "dessert"])
        XCTAssertFalse(food.contains(where: \.isDrink))
        // The dessert's alcohol figure goes with it.
        XCTAssertEqual(food.last?.nutrients, ["kcal": 300, "alcohol_g": 1.2])

        let all = CopyDay.copies(of: tuesday(), onto: "2026-03-05", includeDrinks: true, now: now, zone: zone)
        XCTAssertEqual(all.map(\.copiedFrom), ["breakfast", "dinner", "ale", "dessert", "rye"])
        XCTAssertEqual(all.first { $0.copiedFrom == "ale" }?.nutrients, Self.ale)

        // A meal window follows the same rule.
        XCTAssertEqual(CopyDay.copies(of: tuesday(), onto: "2026-03-05", hours: 16...23, now: now, zone: zone).map(\.copiedFrom), ["dinner", "dessert"])
        XCTAssertEqual(
            CopyDay.copies(of: tuesday(), onto: "2026-03-05", hours: 16...23, includeDrinks: true, now: now, zone: zone).map(\.copiedFrom),
            ["dinner", "ale", "dessert"])
        // A day of only drinks copies as nothing.
        XCTAssertEqual(CopyDay.copies(of: tuesday().filter(\.isDrink), onto: "2026-03-05", now: now, zone: zone), [])
        // One entry on its own is copied whatever it is.
        XCTAssertTrue(CopyDay.again(tuesday()[2], now: now, dayEnd: 240, zone: zone).isDrink)
    }

    func testAnEntryLoggedAfterMidnightLandsAfterMidnightAgain() {
        let now = Fixture.at(5, 9, 0, zone: zone)
        let copies = CopyDay.copies(of: tuesday(), onto: "2026-03-05", includeDrinks: true, now: now, zone: zone)
        let rye = copies.first { $0.copiedFrom == "rye" }
        // It counted toward Tuesday at 00:40 on Wednesday; the copy counts
        // toward Thursday at 00:40 on Friday.
        XCTAssertEqual(rye?.day, "2026-03-05")
        XCTAssertEqual(rye?.at, "2026-03-06T00:40:00-08:00")
        XCTAssertEqual(copies.first?.at, "2026-03-05T07:30:00-08:00")
        // Onto the Saturday before the clocks go forward: 00:40 on Sunday
        // is still winter time, and breakfast on Sunday is summer time.
        let saturday = CopyDay.copies(of: tuesday(), onto: "2026-03-07", includeDrinks: true, now: now, zone: zone)
        XCTAssertEqual(saturday.first { $0.copiedFrom == "rye" }?.at, "2026-03-08T00:40:00-08:00")
        let sunday = CopyDay.copies(of: tuesday(), onto: "2026-03-08", includeDrinks: true, now: now, zone: zone)
        XCTAssertEqual(sunday.first?.at, "2026-03-08T07:30:00-07:00")
        XCTAssertEqual(sunday.first { $0.copiedFrom == "rye" }?.at, "2026-03-09T00:40:00-07:00")
        XCTAssertEqual(Set(sunday.map(\.day)), ["2026-03-08"])
    }

    // MARK: The Drinks section

    func testRecentDrinksOneLineForEachWithTodaysCount() {
        func ale(_ id: String, day: Int, hour: Int) -> Entry {
            var e = Fixture.entry(id, day: day, hour: hour, name: "Acme pale ale", nutrients: Self.ale, zone: zone)
            e.kind = "food"
            e.foodID = Fixture.id(1, 9)
            e.grams = 351.75
            return e
        }
        var gone = ale("gone", day: 4, hour: 22)
        gone.deleted = true
        let entries = [
            ale("a1", day: 2, hour: 19), ale("a2", day: 4, hour: 18), ale("a3", day: 4, hour: 20), gone,
            Fixture.entry("w1", day: 3, hour: 20, name: "Acme red wine", nutrients: ["kcal": 127, "carbs": 3.8, "alcohol_g": 15.98], zone: zone),
            Fixture.entry("bar", day: 4, hour: 12, zone: zone),
            Fixture.entry("dessert", day: 4, hour: 21, name: "Acme tiramisu", nutrients: ["kcal": 300, "alcohol_g": 1.2], zone: zone),
        ]
        let recent = Drinks.recent(in: entries, today: "2026-03-04")
        // Newest first; food and removed lines are not drinks.
        XCTAssertEqual(recent.map(\.entry.id), ["a3", "w1"])
        XCTAssertEqual(recent[0].today.map(\.id), ["a2", "a3"])
        XCTAssertEqual(recent[1].today, [])
        XCTAssertEqual(Drinks.recent(in: entries, today: "2026-03-04", limit: 1).count, 1)

        // One more: a new line of the owner's own, now, with the figures.
        let now = Fixture.at(5, 1, 10, zone: zone)
        var source = entries[1]
        source.estimate = true
        source.source = "agent"
        let next = Drinks.another(source, now: now, dayEnd: 240, zone: zone)
        XCTAssertNotEqual(next.id, "a2")
        XCTAssertEqual(next.day, "2026-03-04")
        XCTAssertEqual(next.at, "2026-03-05T01:10:00-08:00")
        XCTAssertEqual(next.source, "device")
        XCTAssertNil(next.copiedFrom)
        XCTAssertNil(next.estimate)
        XCTAssertEqual(next.nutrients, Self.ale)
        XCTAssertEqual(next.foodID, Fixture.id(1, 9))
        XCTAssertEqual(next.grams, 351.75)

        // The day's alcohol: 14.56 + 14.56 + 1.2 = 30.32 g in two drinks
        // and a dessert; 7 × 30.32 = 212.24 kcal; 30.32 / 14 = 2.17.
        let day = Drinks.day("2026-03-04", entries: entries)
        XCTAssertEqual(day.alcoholG, 30.32)
        XCTAssertEqual(day.entries, 2)
        XCTAssertEqual(day.alcoholKcal, 212.24, accuracy: 1e-9)
        XCTAssertEqual(day.drinks(stdDrinkG: 14), 2.17)
        XCTAssertEqual(Drinks.day("2026-03-05", entries: entries), Drinks.Day(alcoholG: 0, entries: 0))
    }

    // MARK: Apple Health

    func testTheNumberOfStandardDrinksHealthIsGiven() {
        let ale = Fixture.entry("ale", day: 3, hour: 19, name: "Acme pale ale", nutrients: Self.ale)
        // 14.56 / 14 = 1.04; with 10 g drinks 1.46.
        XCTAssertEqual(Alcohol.standardDrinks(of: ale), 1.04)
        XCTAssertEqual(Alcohol.standardDrinks(of: ale, stdDrinkG: 10), 1.46)
        // Food, and food with a little alcohol in it, is not written as a drink.
        XCTAssertNil(Alcohol.standardDrinks(of: Fixture.entry("bar", day: 3)))
        XCTAssertNil(Alcohol.standardDrinks(of: Fixture.entry("dessert", day: 3, nutrients: ["kcal": 300, "alcohol_g": 1.99])))
        XCTAssertEqual(Alcohol.standardDrinks(of: Fixture.entry("edge", day: 3, nutrients: ["kcal": 14, "alcohol_g": 2])), 0.14)
        var removed = ale
        removed.deleted = true
        XCTAssertNil(Alcohol.standardDrinks(of: removed))
        XCTAssertNil(Alcohol.standardDrinks(of: ale, stdDrinkG: 0))
    }

    // MARK: Words

    /// fuel's own list of words that read as a judgement of drinking.
    private static let judgement = try? NSRegularExpression(
        pattern: #"\b(limits?|risky?|risks|warn\w*|binge\w*|sober\w*|hangover|hungover|moderat\w*|excess\w*|too many|because of|due to|caused?|unsafe|safer?|should|guidelines?|recommend\w*|harm\w*|heavy|heavily|problem\w*|unhealthy|healthy|careful|watch out|cut back|cut down|streaks?)\b"#,
        options: [.caseInsensitive])

    private func judgements(in text: String) -> [String] {
        let range = NSRange(text.startIndex..., in: text)
        return (Self.judgement?.matches(in: text, range: range) ?? []).compactMap { Range($0.range, in: text).map { String(text[$0]) } }
    }

    func testNothingSaidAboutDrinksReadsAsAJudgement() throws {
        XCTAssertEqual(judgements(in: "It is risky and you should cut back."), ["risky", "should", "cut back"])
        // The words the screens make.
        let day = Drinks.Day(alcoholG: 30.32, entries: 2)
        let room = DayRoom(day: "2026-03-04", alcoholKcal: 212.24, carbsG: 0, fatG: 50, fromCarbsG: 40, fromFatG: 5.8)
        let made = [
            FoodUI.alcohol(day, stdDrinkG: 14), FoodUI.took(room) ?? "", FoodUI.standardDrinks(1), FoodUI.standardDrinks(2.17),
            FoodUI.line(Fixture.entry("ale", day: 3, name: "Acme pale ale", nutrients: Self.ale)),
        ]
        XCTAssertEqual(made[0], "30.3 g, 2.2 standard drinks, 212 kcal")
        XCTAssertEqual(made[1], "It took 40 g from the carbs target and 5.8 g from fat.")
        XCTAssertEqual(made[2], "1 standard drink")
        XCTAssertEqual(made[4], "153 kcal  alcohol 14.6 g  C 13")
        XCTAssertEqual(FoodUI.took(DayRoom(day: "", alcoholKcal: 108, carbsG: 193, fatG: 70, fromCarbsG: 27, fromFatG: 0)), "It took 27 g from the carbs target.")
        XCTAssertNil(FoodUI.took(nil))
        for text in made { XCTAssertEqual(judgements(in: text), [], text) }

        // Every piece of text in the drink screens, and no colour of the
        // palette that says good or bad.
        let ui = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/AegisFood/UI/FoodDrinkViews.swift")
        let source = try String(contentsOf: ui, encoding: .utf8)
        let literals = source.split(separator: "\"", omittingEmptySubsequences: false).enumerated().filter { $0.offset % 2 == 1 }.map { String($0.element) }
        XCTAssertGreaterThan(literals.count, 40)
        XCTAssertTrue(literals.contains("Build a drink"))
        for text in literals { XCTAssertEqual(judgements(in: text), [], text) }
        for colour in ["Palette.ok", "Palette.warn", "Palette.crit", ".red", ".orange", ".yellow", ".green"] {
            XCTAssertFalse(source.contains(colour), "\(colour) in the drink screens")
        }
    }
}
