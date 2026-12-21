import XCTest
@testable import AegisFood

/// Every record goes over the wire in fuel's own shape. The JSON here is
/// written by hand as fuel writes it: snake_case keys, and a field fuel
/// leaves out when empty simply absent.
final class RecordsTests: XCTestCase {
    /// Decodes `full`, checks it encodes to exactly `keys` and comes back
    /// equal; decodes `minimal` (fuel's record with the empty fields left
    /// out and the sync's "type" key added) and checks it encodes to
    /// exactly `minimalKeys`.
    @discardableResult
    private func roundTrip<T: Codable & Equatable>(
        _ type: T.Type, full: String, keys: Set<String>, minimal: String, minimalKeys: Set<String>,
        file: StaticString = #filePath, line: UInt = #line
    ) throws -> (full: T, minimal: T) {
        let value: T = try Fixture.decode(full)
        XCTAssertEqual(Set(try Fixture.object(value).keys), keys, "keys of the full record", file: file, line: line)
        let again = try JSONDecoder().decode(T.self, from: try JSONEncoder().encode(value))
        XCTAssertEqual(again, value, file: file, line: line)
        let small: T = try Fixture.decode(minimal)
        XCTAssertEqual(Set(try Fixture.object(small).keys), minimalKeys, "keys of the minimal record", file: file, line: line)
        XCTAssertTrue(try Fixture.object(minimal).keys.contains("type"), "the minimal record carries the extra type key", file: file, line: line)
        return (value, small)
    }

    func testFood() throws {
        let (food, small) = try roundTrip(
            Food.self,
            full: """
                {"id":"f0000000-0000-4000-8000-010000000001","name":"Acme lentils","brand":"Acme","source":"usda",
                 "source_ref":"usda:0000001","barcode":"0000000000017","serving":[{"label":"1 cup","grams":200}],
                 "per_100g":{"kcal":120,"protein":9,"carbs":20,"fat":0.5,"iron":3},"flags":["unknown"],"confirmed":false,
                 "archived":true,"updated_at":"2026-03-02T18:00:00+00:00"}
                """,
            keys: ["id", "name", "brand", "source", "source_ref", "barcode", "serving", "per_100g", "flags", "confirmed", "archived", "updated_at"],
            minimal: """
                {"type":"food","id":"f0000000-0000-4000-8000-010000000002","name":"Acme brown rice","source":"mine","serving":[],
                 "per_100g":{"kcal":130},"flags":[],"confirmed":true,"updated_at":"2026-03-02T18:00:00+00:00"}
                """,
            minimalKeys: ["id", "name", "source", "serving", "per_100g", "flags", "confirmed", "updated_at"])
        XCTAssertEqual(food.sourceRef, "usda:0000001")
        XCTAssertEqual(food.per100g, ["kcal": 120, "protein": 9, "carbs": 20, "fat": 0.5, "iron": 3])
        XCTAssertEqual(food.serving, [Serving(label: "1 cup", grams: 200)])
        XCTAssertEqual(food.barcode, "0000000000017")
        XCTAssertEqual(food.archived, true)
        XCTAssertFalse(food.confirmed)
        XCTAssertEqual(food.updatedAt, "2026-03-02T18:00:00+00:00")
        XCTAssertNil(small.brand)
        XCTAssertNil(small.sourceRef)
        XCTAssertNil(small.barcode)
        XCTAssertNil(small.archived)
        // 130 kcal in 100 g, so 50 g is half: 65.
        assertNutrients(small.nutrients(grams: 50), ["kcal": 65])
    }

    func testMeal() throws {
        let (meal, small) = try roundTrip(
            Meal.self,
            full: """
                {"id":"f0000000-0000-4000-8000-020000000001","name":"Acme lentil bowl","rev":3,
                 "items":[{"food_id":"f0000000-0000-4000-8000-010000000001","grams":300},
                          {"food_id":"f0000000-0000-4000-8000-010000000002","grams":200}],
                 "servings":2,"note":"Invented","archived":true,"updated_at":"2026-03-02T18:00:00+00:00","updated_by":"agent"}
                """,
            keys: ["id", "name", "rev", "items", "servings", "note", "archived", "updated_at", "updated_by"],
            minimal: """
                {"type":"meal","id":"f0000000-0000-4000-8000-020000000002","name":"Acme lentil soup","rev":1,
                 "items":[{"food_id":"f0000000-0000-4000-8000-010000000001","grams":200}],"servings":1,
                 "updated_at":"2026-03-02T18:00:00+00:00"}
                """,
            minimalKeys: ["id", "name", "rev", "items", "servings", "updated_at"])
        XCTAssertEqual(meal.rev, 3)
        XCTAssertEqual(meal.items.map(\.foodID), ["f0000000-0000-4000-8000-010000000001", "f0000000-0000-4000-8000-010000000002"])
        XCTAssertEqual(meal.items.map(\.grams), [300, 200])
        XCTAssertEqual(meal.updatedBy, "agent")
        XCTAssertEqual(Set(try Fixture.object(meal.items[0]).keys), ["food_id", "grams"])
        XCTAssertNil(small.note)
        XCTAssertNil(small.archived)
        XCTAssertNil(small.updatedBy)
    }

    func testEntry() throws {
        let (entry, small) = try roundTrip(
            Entry.self,
            full: """
                {"id":"f0000000-0000-4000-8000-060000000001","day":"2026-03-03","at":"2026-03-03T12:45:00-08:00","kind":"meal",
                 "food_id":"f0000000-0000-4000-8000-010000000001","meal_id":"f0000000-0000-4000-8000-020000000001","meal_rev":3,
                 "grams":255,"servings":1,
                 "items":[{"food_id":"f0000000-0000-4000-8000-010000000001","name":"Acme lentils","grams":150,
                           "nutrients":{"kcal":180,"protein":13.5}}],
                 "name":"Acme lentil bowl","nutrients":{"kcal":180,"protein":13.5},"estimate":true,"source":"copy",
                 "copied_from":"f0000000-0000-4000-8000-060000000000","deleted":true,"updated_at":"2026-03-03T12:45:10-08:00"}
                """,
            keys: [
                "id", "day", "at", "kind", "food_id", "meal_id", "meal_rev", "grams", "servings", "items", "name", "nutrients",
                "estimate", "source", "copied_from", "deleted", "updated_at",
            ],
            minimal: """
                {"type":"entry","id":"f0000000-0000-4000-8000-060000000002","day":"2026-03-03","at":"2026-03-03T15:00:00-08:00",
                 "kind":"quick","name":"Acme oat bar","nutrients":{"kcal":210},"source":"agent","updated_at":"2026-03-03T15:00:00-08:00"}
                """,
            minimalKeys: ["id", "day", "at", "kind", "name", "nutrients", "source", "updated_at"])
        XCTAssertEqual(entry.mealRev, 3)
        XCTAssertEqual(entry.mealID, "f0000000-0000-4000-8000-020000000001")
        XCTAssertEqual(entry.foodID, "f0000000-0000-4000-8000-010000000001")
        XCTAssertEqual(entry.copiedFrom, "f0000000-0000-4000-8000-060000000000")
        XCTAssertEqual(entry.items?.first?.nutrients, ["kcal": 180, "protein": 13.5])
        XCTAssertEqual(Set(try Fixture.object(try XCTUnwrap(entry.items?.first)).keys), ["food_id", "name", "grams", "nutrients"])
        XCTAssertTrue(entry.isDeleted)
        XCTAssertTrue(entry.isEstimate)
        XCTAssertNil(small.mealRev)
        XCTAssertNil(small.items)
        XCTAssertNil(small.copiedFrom)
        XCTAssertFalse(small.isDeleted)
        XCTAssertFalse(small.isEstimate)
    }

    func testDayMark() throws {
        let (mark, small) = try roundTrip(
            DayMark.self,
            full: #"{"day":"2026-03-03","complete":true,"completed_by":"auto","note":"Invented"}"#,
            keys: ["day", "complete", "completed_by", "note"],
            minimal: #"{"type":"day","day":"2026-03-04","complete":false}"#,
            minimalKeys: ["day", "complete"])
        XCTAssertEqual(mark, DayMark(day: "2026-03-03", complete: true, completedBy: "auto", note: "Invented"))
        XCTAssertNil(small.completedBy)
    }

    func testSupplement() throws {
        let (supplement, small) = try roundTrip(
            Supplement.self,
            full: """
                {"id":"f0000000-0000-4000-8000-030000000001","name":"Acme vitamin D3","brand":"Acme","dose_label":"1 softgel",
                 "per_dose":{"vitamin_d":50},"schedule":{"slots":["morning","bed"],"days":"mon,wed,fri"},
                 "barcode":"0000000000024","confirmed":true,"archived":true,"updated_at":"2026-03-02T18:00:00+00:00"}
                """,
            keys: [
                "id", "name", "brand", "dose_label", "serving_units", "dose_units", "per_serving", "per_dose", "schedule", "barcode", "confirmed",
                "archived", "updated_at",
            ],
            minimal: """
                {"type":"supplement","id":"f0000000-0000-4000-8000-030000000003","name":"Acme creatine","dose_label":"",
                 "per_dose":{},"schedule":{"slots":["midday"],"days":"training"},"confirmed":false,
                 "updated_at":"2026-03-02T18:00:00+00:00"}
                """,
            minimalKeys: [
                "id", "name", "dose_label", "serving_units", "dose_units", "per_serving", "per_dose", "schedule", "confirmed", "updated_at",
            ])
        XCTAssertEqual(supplement.doseLabel, "1 softgel")
        XCTAssertEqual(supplement.perDose, ["vitamin_d": 50])
        XCTAssertEqual(supplement.schedule, Schedule(slots: ["morning", "bed"], days: "mon,wed,fri"))
        XCTAssertNil(small.brand)
        XCTAssertNil(small.barcode)
        XCTAssertNil(small.archived)
        XCTAssertEqual(small.perDose, [:])
    }

    func testDose() throws {
        let (dose, small) = try roundTrip(
            Dose.self,
            full: """
                {"id":"f0000000-0000-4000-8000-070000000001","supplement_id":"f0000000-0000-4000-8000-030000000001",
                 "day":"2026-03-03","slot":"morning","at":"2026-03-03T08:05:00-08:00","count":2,"source":"tap","deleted":true}
                """,
            keys: ["id", "supplement_id", "day", "slot", "at", "count", "source", "deleted"],
            minimal: """
                {"type":"dose","id":"f0000000-0000-4000-8000-070000000002","supplement_id":"f0000000-0000-4000-8000-030000000001",
                 "day":"2026-03-03","slot":"bed","at":"2026-03-03T21:35:00-08:00","count":1,"source":"device"}
                """,
            minimalKeys: ["id", "supplement_id", "day", "slot", "at", "count", "source"])
        XCTAssertEqual(dose.supplementID, "f0000000-0000-4000-8000-030000000001")
        XCTAssertEqual(dose.count, 2)
        XCTAssertTrue(dose.isDeleted)
        XCTAssertFalse(small.isDeleted)
    }

    func testReadings() throws {
        let (weight, _) = try roundTrip(
            WeightReading.self,
            full: #"{"id":"w-1","at":"2026-03-03T07:00:00-08:00","kg":81.8,"source":"health","deleted":true}"#,
            keys: ["id", "at", "kg", "source", "deleted"],
            minimal: #"{"type":"weight","id":"w-2","at":"2026-03-04T07:00:00-08:00","kg":81.6,"source":"manual"}"#,
            minimalKeys: ["id", "at", "kg", "source"])
        XCTAssertEqual(weight.kg, 81.8)
        let (waist, _) = try roundTrip(
            WaistReading.self,
            full: #"{"id":"t-1","at":"2026-03-03T07:00:00-08:00","cm":88.5,"deleted":true}"#,
            keys: ["id", "at", "cm", "deleted"],
            minimal: #"{"type":"waist","id":"t-2","at":"2026-03-04T07:00:00-08:00","cm":88}"#,
            minimalKeys: ["id", "at", "cm"])
        XCTAssertEqual(waist.cm, 88.5)
        let (ext, _) = try roundTrip(
            IntakeExt.self,
            full: #"{"id":"x-1","day":"2026-03-03","nutrient":"vitamin_c","amount":90,"unit":"mg","source_name":"Acme Tracker","deleted":true}"#,
            keys: ["id", "day", "nutrient", "amount", "unit", "source_name", "deleted"],
            minimal: #"{"type":"intake_ext","id":"x-2","day":"2026-03-03","nutrient":"iron","amount":8,"unit":"mg","source_name":"Acme Tracker"}"#,
            minimalKeys: ["id", "day", "nutrient", "amount", "unit", "source_name"])
        XCTAssertEqual(ext.sourceName, "Acme Tracker")
    }

    func testTargetAndDayTarget() throws {
        let (target, small) = try roundTrip(
            Target.self,
            full: """
                {"id":"g-1","from_day":"2026-03-02","avg_kcal":2350,"training_kcal":2500,"rest_kcal":2238,"protein_g":140,"fat_g":65,
                 "carbs_training_g":339,"carbs_rest_g":273,"expenditure":2710,"source":"checkin"}
                """,
            keys: [
                "id", "from_day", "avg_kcal", "training_kcal", "rest_kcal", "protein_g", "fat_g", "carbs_training_g", "carbs_rest_g",
                "expenditure", "source",
            ],
            minimal: #"{"type":"target","id":"g-2","from_day":"2026-03-02","avg_kcal":2350,"protein_g":140,"fat_g":65,"source":"manual"}"#,
            minimalKeys: ["id", "from_day", "avg_kcal", "protein_g", "fat_g", "source"])
        XCTAssertEqual(target.avgKcal, 2350)
        XCTAssertEqual(target.trainingKcal, 2500)
        XCTAssertEqual(target.carbsRestG, 273)
        XCTAssertNil(small.trainingKcal)
        XCTAssertNil(small.expenditure)

        let day: DayTarget = try Fixture.decode(#"{"kcal":2500,"protein_g":140,"fat_g":65,"carbs_g":339,"training":true}"#)
        XCTAssertEqual(day, DayTarget(kcal: 2500, proteinG: 140, fatG: 65, carbsG: 339, training: true))
        XCTAssertEqual(Set(try Fixture.object(day).keys), ["kcal", "protein_g", "fat_g", "carbs_g", "training"])
    }

    func testSettings() throws {
        // fuel's settings carry keys the phone does not use; they are ignored.
        let (settings, small) = try roundTrip(
            FoodSettings.self,
            full: """
                {"units":"metric","diet":"vegetarian","tz":"America/Los_Angeles","agent_read":true,"agent_log":true,"unattended":false,
                 "ext_off":[],"sex":"male","height_cm":180,"birth_year":1990,"activity":1.4,"training_days":"tue,thu",
                 "checkin_weekday":"sun","protein_g_per_kg":1.8,"std_drink_g":10,"alcohol_room":"off","day_end":"05:30",
                 "agent_read_drinks":false,"agent_mention_drinks":true}
                """,
            keys: [
                "units", "diet", "tz", "sex", "height_cm", "birth_year", "activity", "training_days", "checkin_weekday",
                "protein_g_per_kg", "std_drink_g", "alcohol_room", "day_end", "agent_read_drinks", "agent_mention_drinks",
                "agent_read", "agent_log", "unattended",
            ],
            minimal: #"{"type":"settings","units":"us","diet":"pescatarian"}"#,
            minimalKeys: ["units", "diet"])
        XCTAssertEqual(settings.trainingDays, "tue,thu")
        XCTAssertEqual(settings.checkinWeekday, "sun")
        XCTAssertEqual(settings.proteinGPerKg, 1.8)
        XCTAssertEqual(settings.heightCm, 180)
        XCTAssertEqual(settings.birthYear, 1990)
        XCTAssertEqual(settings.agentRead, true)
        XCTAssertEqual(settings.agentLog, true)
        XCTAssertEqual(settings.unattended, false)
        XCTAssertEqual(settings.avoided, ["meat", "shellfish", "fish", "gelatin"])
        XCTAssertNil(small.trainingDays)
        XCTAssertEqual(small.avoided, ["meat", "shellfish", "gelatin"])
        XCTAssertEqual(small.conflicts(["fish"]), [])
        XCTAssertEqual(small.conflicts(["fish", "gelatin"]), ["gelatin"])
    }

    func testPhaseCheckinAndExpenditure() throws {
        let (phase, small) = try roundTrip(
            Phase.self,
            full: """
                {"id":"p-1","kind":"cut","start_day":"2026-01-26","end_day":"2026-04-20","start_trend_kg":83.6,"goal_kg":78,
                 "rate_pct_week":0.4,"style":"coached","shift_training":true,"protein_g":140,"fat_floor_g":47}
                """,
            keys: [
                "id", "kind", "start_day", "end_day", "start_trend_kg", "goal_kg", "rate_pct_week", "style", "shift_training", "protein_g",
                "fat_floor_g",
            ],
            minimal: """
                {"type":"phase","id":"p-2","kind":"maintain","start_day":"2026-03-02","rate_pct_week":0,"style":"manual",
                 "shift_training":false,"protein_g":140,"fat_floor_g":47}
                """,
            minimalKeys: ["id", "kind", "start_day", "rate_pct_week", "style", "shift_training", "protein_g", "fat_floor_g"])
        XCTAssertEqual(phase.ratePctWeek, 0.4)
        XCTAssertEqual(phase.startTrendKg, 83.6)
        XCTAssertNil(small.endDay)
        XCTAssertNil(small.goalKg)

        let target = #"{"id":"g-1","from_day":"2026-03-02","avg_kcal":2350,"protein_g":140,"fat_g":65,"source":"checkin"}"#
        let now = #"{"id":"","from_day":"2026-03-09","avg_kcal":2360,"protein_g":140,"fat_g":65,"source":"checkin"}"#
        let (checkin, kept) = try roundTrip(
            Checkin.self,
            full: """
                {"id":"c-1","week_start":"2026-03-02","proposed":{"was":\(target),"now":\(now),"expenditure":2723,"provisional":false,
                 "held":"too few weigh-ins","trend_kg":81.8,"phase_kind":"cut","predicted_delta_kg":-0.33,"predicted_keep_kg":-0.34},
                 "state":"offered"}
                """,
            keys: ["id", "week_start", "proposed", "state"],
            minimal: """
                {"type":"checkin","id":"c-2","week_start":"2026-03-02","proposed":{"was":\(target),"now":\(now),"expenditure":2723,
                 "provisional":true,"trend_kg":81.8,"phase_kind":"cut","predicted_delta_kg":-0.33,"predicted_keep_kg":-0.34},
                 "state":"kept","decided_at":"2026-03-02T09:00:00-08:00"}
                """,
            minimalKeys: ["id", "week_start", "proposed", "state"])
        XCTAssertEqual(checkin.weekStart, "2026-03-02")
        XCTAssertEqual(checkin.proposed.now.avgKcal, 2360)
        XCTAssertEqual(checkin.proposed.predictedDeltaKg, -0.33)
        XCTAssertEqual(checkin.proposed.held, "too few weigh-ins")
        XCTAssertEqual(
            Set(try XCTUnwrap(try Fixture.object(checkin)["proposed"] as? [String: Any]).keys),
            ["was", "now", "expenditure", "provisional", "held", "trend_kg", "phase_kind", "predicted_delta_kg", "predicted_keep_kg"])
        XCTAssertNil(kept.proposed.held)

        let (expenditure, unknown) = try roundTrip(
            ExpenditureNow.self,
            full: #"{"day":"2026-03-04","kcal":2723,"known":true,"provisional":false,"held":"travel","trend_kg":81.8}"#,
            keys: ["day", "kcal", "known", "provisional", "held", "trend_kg"],
            minimal: #"{"type":"expenditure","day":"2026-03-04","known":false,"provisional":true}"#,
            minimalKeys: ["day", "known", "provisional"])
        XCTAssertEqual(expenditure.trendKg, 81.8)
        XCTAssertNil(unknown.kcal)
        XCTAssertNil(unknown.trendKg)
    }

    func testAHitFromFuelsSearch() throws {
        let hit: Hit = try Fixture.decode("""
            {"kind":"ref","id":"usda:0000001","name":"Acme lentils","nutrients":{"kcal":240},"grams":200,"conflicts":[],
             "food":{"id":"usda:0000001","name":"Acme lentils","source":"usda","source_ref":"usda:0000001","serving":[],
                     "per_100g":{"kcal":120},"flags":[],"confirmed":true,"updated_at":""}}
            """)
        XCTAssertEqual(hit.kind, "ref")
        XCTAssertEqual(hit.food?.sourceRef, "usda:0000001")
        XCTAssertNil(hit.meal)
        XCTAssertNil(hit.uses)
    }

    func testDaysAndStampsInAFixedZone() {
        // 06:30 UTC on 3 March is 22:30 on 2 March in Los Angeles (UTC-8).
        let date = Fixture.at(3, 6, 30)
        XCTAssertEqual(FoodTime.day(date, zone: Fixture.utc), "2026-03-03")
        XCTAssertEqual(FoodTime.day(date, zone: Fixture.la), "2026-03-02")
        XCTAssertEqual(FoodTime.stamp(date, zone: Fixture.utc), "2026-03-03T06:30:00+00:00")
        XCTAssertEqual(FoodTime.stamp(date, zone: Fixture.la), "2026-03-02T22:30:00-08:00")
        XCTAssertEqual(FoodTime.date(stamp: "2026-03-02T22:30:00-08:00"), date)
        XCTAssertEqual(FoodTime.date(stamp: "2026-03-03T06:30:00.500Z"), date.addingTimeInterval(0.5))
        XCTAssertEqual(FoodTime.weekday("2026-03-02", zone: Fixture.utc), "mon")
        XCTAssertEqual(FoodTime.weekday("2026-03-08", zone: Fixture.la), "sun")
        XCTAssertEqual(FoodTime.addDays("2026-03-01", -1, zone: Fixture.utc), "2026-02-28")
        XCTAssertEqual(FoodTime.addDays("2026-03-07", 2, zone: Fixture.la), "2026-03-09")
    }

    func testATargetsCarbsAreWhatTheEnergyLeavesOnTheAverageDay() {
        var target = Target(avgKcal: 2400, proteinG: 150, fatG: 70)
        // 2400 - 600 - 630 = 1170 kcal, 292.5 g.
        XCTAssertEqual(target.carbsAverageG, 293)
        XCTAssertEqual(target.carbs(atKcal: 2550), 330)
        XCTAssertEqual(target.carbs(atKcal: 1000), 0, "never below nothing")
        XCTAssertFalse(target.splitsDays)
        target.trainingKcal = 2400
        target.restKcal = 2400
        XCTAssertFalse(target.splitsDays, "the same energy every day is not a split")
        target.trainingKcal = 2550
        target.restKcal = 2288
        XCTAssertTrue(target.splitsDays)
        target.restKcal = nil
        XCTAssertFalse(target.splitsDays)
    }
}
