import Foundation

/// One tile of the log sheet: a food or meal at its usual amount, a tap
/// from the plate.
public struct FoodPick: Equatable, Identifiable, Sendable {
    /// The food's or meal's id, as on its plate line (`PlateItem.sourceID`).
    public var id: String
    public var name: String
    public var isMeal: Bool
    public var isDrink: Bool
    /// What a tap puts on the plate: the usual amount, in its unit.
    public var item: PlateItem
    /// How often it was eaten near this hour, and in all, in the log this
    /// phone holds.
    public var near: Int
    public var uses: Int

    public var nutrients: Nutrients { item.nutrients }

    /// "2 eggs", "1 serving".
    public var amount: String {
        guard let a = FoodUnits.amount(of: item) else { return "" }
        return FoodUnits.label(a.quantity, a.unit)
    }
}

/// The three sets of tiles: what is usually eaten at this hour, the meals,
/// and the ones starred on this phone.
public enum FoodPicks {
    /// Within an hour either side, as fuel's `hourNear`.
    static func near(_ h: Int, _ hour: Int) -> Bool {
        let d = (h - hour + 24) % 24
        return d <= 1 || d >= 23
    }

    struct Usage {
        var near = 0
        var uses = 0
        /// The last amount logged, near this hour if ever, else at all.
        var last: Entry?
        var lastNear: Entry?
        var at = ""
    }

    static func usage(_ snapshot: FoodSnapshot, hour: Int) -> [String: Usage] {
        var out: [String: Usage] = [:]
        let calendar = FoodTime.calendar()
        for entry in snapshot.entries.sorted(by: { $0.at < $1.at }) where !entry.isDeleted && (entry.kind == "food" || entry.kind == "meal") {
            guard let id = entry.mealID ?? entry.foodID else { continue }
            var u = out[id] ?? Usage()
            u.uses += 1
            u.last = entry
            u.at = entry.at
            if let date = FoodTime.date(stamp: entry.at), near(calendar.component(.hour, from: date), hour) {
                u.near += 1
                u.lastNear = entry
            }
            out[id] = u
        }
        return out
    }

    /// A food or meal at its usual amount: the last logged (near this
    /// hour first), else one serving.
    static func pick(food: Food, usage: Usage?) -> FoodPick {
        let entry = usage?.lastNear ?? usage?.last
        let grams = entry?.grams.flatMap { $0 > 0 ? $0 : nil } ?? food.serving.first?.grams ?? 100
        var item = PlateItem(.food(food, grams: grams))
        // Shown in the first unit it is a whole number (or a half) of, if
        // near one: half a banana last time is "½ banana", not "60 g".
        if let unit = FoodUnits.units(of: food).first(where: { u in
            let q = grams / u.grams
            let step = min(u.step, 0.5)
            return u.name != "g" && q >= step - 0.02 && abs((q / step).rounded() * step - q) < 0.02
        }) {
            item.unit = unit.name
        } else {
            item.unit = "g"
        }
        return FoodPick(
            id: food.id, name: food.name, isMeal: false, isDrink: food.drink != nil, item: item, near: usage?.near ?? 0,
            uses: usage?.uses ?? 0)
    }

    static func pick(meal: Meal, usage: Usage?, foods: [String: Food]) -> FoodPick {
        let entry = usage?.lastNear ?? usage?.last
        let servings = entry?.servings.flatMap { $0 > 0 ? $0 : nil } ?? 1
        return FoodPick(
            id: meal.id, name: meal.name, isMeal: true, isDrink: false, item: Plate.plateItem(meal, servings: servings, foods: foods),
            near: usage?.near ?? 0, uses: usage?.uses ?? 0)
    }

    /// One food or meal by id, at its usual amount at this hour.
    public static func pick(_ id: String, in snapshot: FoodSnapshot, hour: Int) -> FoodPick? {
        pick(id, in: snapshot, usage: usage(snapshot, hour: hour))
    }

    /// The same with the usage already counted. Counting reads the whole
    /// log, so what draws a list counts once (`FoodModel.usage`), never once
    /// a row.
    static func pick(_ id: String, in snapshot: FoodSnapshot, usage: [String: Usage]) -> FoodPick? {
        if let meal = snapshot.meals.first(where: { $0.id == id }) { return pick(meal: meal, usage: usage[id], foods: snapshot.foods) }
        if let food = snapshot.foods[id] { return pick(food: food, usage: usage[id]) }
        return nil
    }

    /// What is usually eaten around this hour, most often first, then the
    /// most used at any hour to fill the set. Drinks with alcohol are left
    /// out: they have their own place.
    public static func recent(in snapshot: FoodSnapshot, hour: Int, limit: Int = 8) -> [FoodPick] {
        recent(in: snapshot, usage: usage(snapshot, hour: hour), limit: limit)
    }

    static func recent(in snapshot: FoodSnapshot, usage: [String: Usage], limit: Int) -> [FoodPick] {
        let mealsByID = Dictionary(snapshot.meals.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let ranked = usage.filter { $0.value.uses > 0 }.sorted {
            ($0.value.near, $0.value.uses, $0.value.at) > ($1.value.near, $1.value.uses, $1.value.at)
        }
        var out: [FoodPick] = []
        for (id, u) in ranked where out.count < limit {
            if let meal = mealsByID[id], !(meal.archived ?? false) {
                out.append(pick(meal: meal, usage: u, foods: snapshot.foods))
            } else if let food = snapshot.foods[id], !(food.archived ?? false), food.drink == nil {
                out.append(pick(food: food, usage: u))
            }
        }
        return out
    }

    /// The meals, the most used first.
    public static func meals(in snapshot: FoodSnapshot, hour: Int) -> [FoodPick] {
        meals(in: snapshot, usage: usage(snapshot, hour: hour))
    }

    static func meals(in snapshot: FoodSnapshot, usage: [String: Usage]) -> [FoodPick] {
        snapshot.meals.filter { !($0.archived ?? false) }
            .map { pick(meal: $0, usage: usage[$0.id], foods: snapshot.foods) }
            .sorted { ($0.near, $0.uses, $1.name) > ($1.near, $1.uses, $0.name) }
    }

    /// The starred foods and meals, in the order they were starred.
    public static func starred(_ ids: [String], in snapshot: FoodSnapshot, hour: Int) -> [FoodPick] {
        starred(ids, in: snapshot, usage: usage(snapshot, hour: hour))
    }

    static func starred(_ ids: [String], in snapshot: FoodSnapshot, usage: [String: Usage]) -> [FoodPick] {
        ids.compactMap { id in
            if let meal = snapshot.meals.first(where: { $0.id == id }), !(meal.archived ?? false) {
                return pick(meal: meal, usage: usage[id], foods: snapshot.foods)
            }
            if let food = snapshot.foods[id], !(food.archived ?? false) { return pick(food: food, usage: usage[id]) }
            return nil
        }
    }
}
