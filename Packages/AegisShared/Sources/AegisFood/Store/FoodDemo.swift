import Foundation

/// Invented content for the demo and screenshots. Every food, meal and
/// figure here is made up, and fits a pescatarian diet.
public enum FoodDemo {
    static func id(_ kind: Int, _ n: Int) -> String { String(format: "d0000000-0000-4000-8000-%02d%010d", kind, n) }

    static let foods: [Food] = [
        Food(id: id(1, 0), name: "Acme rolled oats", serving: [Serving(label: "1/2 cup", grams: 40)],
             per100g: ["kcal": 380, "protein": 13, "carbs": 67, "fat": 7, "fiber": 10, "iron": 4.3, "magnesium": 138]),
        Food(id: id(1, 1), name: "Acme blueberries", serving: [Serving(label: "1 cup", grams: 150)],
             per100g: ["kcal": 57, "protein": 0.7, "carbs": 14, "fat": 0.3, "fiber": 2.4, "vitamin_c": 10]),
        Food(id: id(1, 2), name: "Acme Greek yogurt, plain", serving: [Serving(label: "1 tub", grams: 150)],
             per100g: ["kcal": 97, "protein": 9, "carbs": 4, "fat": 5, "calcium": 110, "vitamin_b12": 0.8]),
        Food(id: id(1, 3), name: "Acme walnuts", serving: [Serving(label: "1 handful", grams: 30)],
             per100g: ["kcal": 654, "protein": 15, "carbs": 14, "fat": 65, "fiber": 7, "magnesium": 158]),
        Food(id: id(1, 4), name: "Acme green lentils, cooked", serving: [Serving(label: "1 cup", grams: 200)],
             per100g: ["kcal": 116, "protein": 9, "carbs": 20, "fat": 0.4, "fiber": 8, "iron": 3.3, "folate": 181]),
        Food(id: id(1, 5), name: "Acme brown rice, cooked", serving: [Serving(label: "1 cup", grams: 195)],
             per100g: ["kcal": 123, "protein": 2.7, "carbs": 26, "fat": 1, "fiber": 1.6, "magnesium": 39]),
        Food(id: id(1, 6), name: "Acme salmon fillet, baked", serving: [Serving(label: "1 fillet", grams: 160)],
             per100g: ["kcal": 206, "protein": 22, "carbs": 0, "fat": 12, "vitamin_d": 13, "vitamin_b12": 2.8, "selenium": 41],
             flags: ["fish"]),
        Food(id: id(1, 7), name: "Acme broccoli, steamed", serving: [Serving(label: "1 cup", grams: 150)],
             per100g: ["kcal": 35, "protein": 2.4, "carbs": 7, "fat": 0.4, "fiber": 3.3, "vitamin_c": 65, "vitamin_k": 141]),
        Food(id: id(1, 8), name: "Acme eggs", serving: [Serving(label: "1 egg", grams: 50)],
             per100g: ["kcal": 143, "protein": 12.6, "carbs": 0.7, "fat": 9.5, "vitamin_b12": 0.9, "selenium": 31]),
        Food(id: id(1, 9), name: "Acme whole wheat bread", serving: [Serving(label: "1 slice", grams: 40)],
             per100g: ["kcal": 250, "protein": 12, "carbs": 43, "fat": 3.5, "fiber": 7, "sodium": 450]),
        Food(id: id(1, 10), name: "Acme firm tofu", serving: [Serving(label: "1/2 block", grams: 200)],
             per100g: ["kcal": 144, "protein": 17, "carbs": 3, "fat": 9, "calcium": 350, "iron": 2.7]),
        Food(id: id(1, 11), name: "Acme olive oil", serving: [Serving(label: "1 tbsp", grams: 14)],
             per100g: ["kcal": 884, "protein": 0, "carbs": 0, "fat": 100, "vitamin_e": 14]),
        Food(id: id(1, 12), name: "Acme banana", serving: [Serving(label: "1 medium", grams: 120)],
             per100g: ["kcal": 89, "protein": 1.1, "carbs": 23, "fat": 0.3, "potassium": 358, "vitamin_b6": 0.4]),
        Food(id: id(1, 13), name: "Acme whey protein", serving: [Serving(label: "1 scoop", grams: 35)],
             per100g: ["kcal": 400, "protein": 80, "carbs": 8, "fat": 6]),
        Food(id: id(1, 14), name: "Acme mixed vegetables", serving: [Serving(label: "1 cup", grams: 150)],
             per100g: ["kcal": 65, "protein": 2.6, "carbs": 13, "fat": 0.3, "fiber": 4]),
        Food(id: id(1, 15), name: "Acme cheddar", serving: [Serving(label: "1 slice", grams: 20)],
             per100g: ["kcal": 403, "protein": 25, "carbs": 1.3, "fat": 33, "calcium": 720]),
        Food(id: id(1, 16), name: "Acme coffee, brewed", serving: [Serving(label: "1 cup", grams: 240)],
             per100g: ["kcal": 1, "protein": 0.1, "carbs": 0, "fat": 0, "caffeine": 40]),
    ]

    /// Invented drinks, made the way the drink builder makes them. The
    /// rye has no carbohydrate figure, so it is partial.
    static let drinks: [Food] = {
        func drink(_ n: Int, _ name: String, _ kind: DrinkKind, ml: Double, abv: Double, carbs: Double?) -> Food? {
            var draft = DrinkDraft(kind: kind)
            draft.name = name
            draft.ml = ml
            draft.abv = abv
            draft.carbs = carbs
            var food = draft.food()
            food?.id = id(1, 100 + n)
            return food
        }
        return [
            drink(0, "Acme pale ale", .beer, ml: 355, abv: 5.2, carbs: 12.8),
            drink(1, "Acme red wine", .wine, ml: 150, abv: 13.5, carbs: 3.8),
            drink(2, "Acme rye", .spirit, ml: 44, abv: 45, carbs: nil),
        ].compactMap { $0 }
    }()

    static func meal(_ n: Int, _ name: String, _ items: [(Int, Double)]) -> Meal {
        Meal(id: id(2, n), name: name, rev: 1, items: items.map { MealItem(foodID: id(1, $0.0), grams: $0.1) })
    }

    static let meals: [Meal] = [
        meal(0, "Oats and berries", [(0, 80), (1, 100), (2, 150), (3, 15)]),
        meal(1, "Egg and toast", [(8, 150), (9, 80), (15, 20)]),
        meal(2, "Lentil bowl", [(4, 300), (5, 200), (7, 150), (11, 10)]),
        meal(3, "Shake and banana", [(13, 35), (12, 120)]),
        meal(4, "Salmon rice plate", [(6, 160), (5, 220), (14, 150), (11, 8)]),
        meal(5, "Tofu stir fry", [(10, 200), (5, 220), (14, 200), (11, 10)]),
    ]

    static let supplements: [Supplement] = [
        Supplement(id: id(3, 0), name: "Acme vitamin D3", doseLabel: "1 softgel", perDose: ["vitamin_d": 50],
                   schedule: Schedule(slots: ["morning"])),
        Supplement(id: id(3, 1), name: "Acme algae omega-3", doseLabel: "2 capsules", perDose: ["kcal": 10, "fat": 1],
                   schedule: Schedule(slots: ["morning"])),
        Supplement(id: id(3, 2), name: "Acme creatine", doseLabel: "1 scoop (5 g)", schedule: Schedule(slots: ["midday"], days: "training")),
        Supplement(id: id(3, 3), name: "Acme magnesium glycinate", doseLabel: "2 capsules", perDose: ["magnesium": 200],
                   schedule: Schedule(slots: ["bed"]), servingLabel: "2 capsules", servingUnits: 2, doseUnits: 2,
                   perServing: ["magnesium": 200], forms: ["magnesium": "magnesium glycinate"], source: "dsld"),
    ]

    /// What the assistant would change: a new bottle with more in it.
    static func proposal(_ now: Date, zone: TimeZone) -> SupplementProposal {
        var next = supplements[3]
        next.servingLabel = "3 capsules"
        next.doseLabel = "3 capsules"
        next.servingUnits = 3
        next.doseUnits = 3
        next.perServing = ["magnesium": 300]
        next.settle()
        return SupplementProposal(by: "agent", at: FoodTime.stamp(now, zone: zone), now: next)
    }

    /// Fills an empty store: foods, meals, supplements, three weeks of
    /// log ending at `now` (today stops after lunch), some evenings with
    /// a drink, a target, a phase and a check-in on offer. Nothing is
    /// left waiting to sync, unless `queued`: Aegis Health's sample data,
    /// which then goes to fuel in the app at the first sync.
    public static func load(into store: FoodStore, now: Date = Date(), zone: TimeZone = .current, queued: Bool = false) throws {
        let calendar = FoodTime.calendar(zone)
        let dayEnd = DayEnd.standard
        let today = FoodTime.logDay(now, dayEnd: dayEnd, zone: zone)
        let foodsByID = Dictionary(foods.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for food in foods + drinks { try store.save(food, now: now) }
        for meal in meals { try store.save(meal, now: now) }
        for (i, supplement) in supplements.enumerated() {
            var s = supplement
            if i == 3 { s.proposed = proposal(now, zone: zone) }
            try store.save(s, now: now, today: today)
        }
        var settings = FoodSettings()
        settings.checkinWeekday = FoodTime.weekday(today, zone: zone)
        settings.proteinGPerKg = 1.8
        settings.stdDrinkG = Alcohol.stdDrinkG
        settings.alcoholRoom = "carbs_then_fat"
        settings.dayEnd = DayEnd.format(dayEnd)
        settings.agentReadDrinks = true
        settings.agentMentionDrinks = false
        var entries: [Entry] = []
        var doses: [Dose] = []
        var waters: [Water] = []
        for back in stride(from: 20, through: 0, by: -1) {
            let day = FoodTime.addDays(today, -back, zone: zone)
            guard let midnight = FoodTime.date(day: day, zone: zone) else { continue }
            let index = 20 - back
            let plan: [(meal: Int, hour: Int, minute: Int, servings: Double)] = [
                (index % 2, 7, 30 + index % 9, 1), (2, 12, 30 + index % 7, index % 4 == 0 ? 1.25 : 1),
                (3, 15, 30, 1), (4 + (index / 2) % 2, 19, index % 11, 1),
            ]
            for (n, p) in plan.enumerated() {
                guard let at = calendar.date(bySettingHour: p.hour, minute: p.minute, second: 0, of: midnight), at <= now else { continue }
                let item = Plate.plateItem(meals[p.meal], servings: p.servings, foods: foodsByID)
                var entry = Plate.entries([item], at: at, zone: zone)[0]
                entry.id = id(6, index * 10 + n)
                entries.append(entry)
            }
            // Some evenings have a drink: an ale, a glass of wine, a rye
            // poured on a scale (41 g), and once a rye after midnight,
            // which counts toward the evening it followed. Today has an
            // ale once it is evening.
            var pours: [(drink: Int, grams: Double?, hour: Int, minute: Int, late: Bool)] = []
            if index % 4 == 1 { pours.append((0, nil, 19, 40, false)) }
            if index % 7 == 5 { pours.append((1, nil, 20, 10, false)) }
            if index % 9 == 3 { pours.append((2, 41, 21, 15, false)) }
            if index == 13 { pours.append((2, nil, 0, 40, true)) }
            if back == 0 { pours.append((0, nil, 18, 20, false)) }
            for (n, p) in pours.enumerated() where p.drink < drinks.count {
                let food = drinks[p.drink]
                guard let base = p.late ? calendar.date(byAdding: .day, value: 1, to: midnight) : midnight,
                    let at = calendar.date(bySettingHour: p.hour, minute: p.minute, second: 0, of: base), at <= now
                else { continue }
                let item = PlateItem(.food(food, grams: p.grams ?? food.serving.first?.grams ?? 100))
                var entry = Plate.entries([item], at: at, dayEnd: dayEnd, zone: zone)[0]
                entry.id = id(6, index * 10 + 5 + n)
                entries.append(entry)
            }
            // The last three days have coffee: a cup with breakfast, a
            // larger one mid-morning and, on days other than today, one
            // after lunch.
            if back < 3, let coffee = foodsByID[id(1, 16)] {
                let cups: [(grams: Double, hour: Int, minute: Int)] = [(240, 7, 10), (350, 10, 20), (240, 13, 40)]
                for (n, cup) in cups.enumerated() where n < 2 || back > 0 {
                    guard let at = calendar.date(bySettingHour: cup.hour, minute: cup.minute, second: 0, of: midnight), at <= now
                    else { continue }
                    var entry = Plate.entries([PlateItem(.food(coffee, grams: cup.grams))], at: at, dayEnd: dayEnd, zone: zone)[0]
                    entry.id = id(10, index * 10 + n)
                    entries.append(entry)
                }
            }
            for (n, s) in supplements.enumerated() where Due.isDue(s, on: day, settings: settings, zone: zone) {
                for slot in s.schedule.slots where back > 0 ? index % 10 != n : slot == "morning" {
                    let hour = ["morning": 8, "midday": 12, "evening": 18, "bed": 21][slot] ?? 9
                    let at = calendar.date(bySettingHour: hour, minute: 5, second: 0, of: midnight) ?? midnight
                    doses.append(Dose(id: id(7, index * 10 + n), supplementID: s.id, day: day, slot: slot, at: FoodTime.stamp(at, zone: zone)))
                }
            }
            // Water: a glass or a bottle every couple of hours, fewer on
            // some days.
            let glasses: [(ml: Double, hour: Int, minute: Int)] = [
                (473, 7, 45), (355, 10, 0), (473, 12, 50), (500, 15, 10), (473, 17, 30), (355, 20, 15),
            ]
            for (n, g) in glasses.enumerated() where n < 4 + index % 3 {
                guard let at = calendar.date(bySettingHour: g.hour, minute: g.minute, second: 0, of: midnight), at <= now else { continue }
                waters.append(Water(id: id(11, index * 10 + n), day: day, at: FoodTime.stamp(at, zone: zone), ml: g.ml))
            }
            if back > 0 { try store.save(DayMark(day: day, complete: true, completedBy: "auto"), now: now) }
        }
        // One thing the assistant logged, waiting to be confirmed.
        if let midnight = FoodTime.date(day: today, zone: zone), let at = calendar.date(bySettingHour: 10, minute: 5, second: 0, of: midnight), at <= now {
            entries.append(Entry(
                id: id(6, 999), day: today, at: FoodTime.stamp(at, zone: zone), kind: "quick", name: "Acme trail mix, a handful",
                nutrients: ["kcal": 180, "protein": 5, "carbs": 16, "fat": 11], estimate: true, source: "agent"))
        }
        try store.save(entries, now: now)
        try store.save(doses, now: now)
        try store.save(waters, now: now)

        var was = Target(avgKcal: 2350, proteinG: 140, fatG: 65)
        was.trainingKcal = 2500
        was.restKcal = 2238
        was.carbsTrainingG = 339
        was.carbsRestG = 273
        was.expenditure = 2710
        was.source = "checkin"
        var proposed = was
        proposed.avgKcal = 2360
        proposed.trainingKcal = 2510
        proposed.restKcal = 2248
        proposed.carbsTrainingG = 341
        proposed.carbsRestG = 276
        proposed.expenditure = 2723
        let phase = Phase(
            id: id(8, 0), kind: "cut", startDay: FoodTime.addDays(today, -35, zone: zone), endDay: nil, startTrendKg: 83.6, goalKg: 78,
            ratePctWeek: 0.4, style: "coached", shiftTraining: true, proteinG: 140, fatFloorG: 47)
        let checkin = Checkin(
            id: id(9, 0), weekStart: today,
            proposed: Proposed(
                was: was, now: proposed, expenditure: 2723, provisional: false, held: nil, trendKg: 81.8, phaseKind: "cut",
                predictedDeltaKg: -0.33, predictedKeepKg: -0.34),
            state: "offered")
        // Room for today's alcohol, as fuel would answer: off the
        // carbohydrate target at 4 kcal a gram.
        var room: DayRoom?
        let alcohol = Drinks.day(today, entries: entries)
        if alcohol.alcoholG > 0 {
            let carbs = Due.isTraining(today, settings: settings, zone: zone) ? 339.0 : 273.0
            let from = FoodMath.round2(min(carbs, alcohol.alcoholKcal / Alcohol.kcalPerGCarbs))
            room = DayRoom(
                day: today, alcoholKcal: FoodMath.round2(alcohol.alcoholKcal), carbsG: carbs - from, fatG: was.fatG, fromCarbsG: from,
                fromFatG: 0)
        }
        try store.setState(
            settings: settings, target: was, phase: phase, checkin: checkin,
            expenditure: ExpenditureNow(day: today, kcal: 2723, known: true, provisional: false, held: nil, trendKg: 81.8), room: room)
        // The demo has no gateway: nothing waits to be sent. Aegis Health's
        // sample has fuel in the app instead: the settings, the phase and
        // the target go to it as the owner's own changes, so fuel works
        // the targets out from them as it does from the goal screen.
        if queued {
            try store.queue(action: "settings_set", args: [
                "protein_g_per_kg": settings.proteinGPerKg ?? 1.8, "checkin_weekday": settings.checkinWeekday ?? "mon",
                "std_drink_g": settings.stdDrinkG ?? Alcohol.stdDrinkG, "alcohol_room": settings.alcoholRoom ?? "carbs_then_fat",
                "day_end": settings.dayEnd ?? DayEnd.format(dayEnd),
            ], now: now)
            try store.queue(action: "phase_set", args: [
                "kind": phase.kind, "goal_kg": phase.goalKg ?? 78, "rate_pct_week": phase.ratePctWeek, "style": phase.style,
                "shift_training": phase.shiftTraining, "protein_g": phase.proteinG, "fat_floor_g": phase.fatFloorG,
            ], now: now)
            var target: [String: Any] = ["avg_kcal": was.avgKcal, "protein_g": was.proteinG, "fat_g": was.fatG]
            if let kcal = was.trainingKcal { target["training_kcal"] = kcal }
            if let kcal = was.restKcal { target["rest_kcal"] = kcal }
            try store.queue(action: "target_set", args: target, now: now)
            return
        }
        try store.settle(sent: try store.outbox(), actions: [], seq: nil, at: now)
    }
}
