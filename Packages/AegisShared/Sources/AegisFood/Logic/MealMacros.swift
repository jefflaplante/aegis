import Foundation

// What a meal is made of and what it does to the day: its energy split,
// the part of the day's targets it can hold, how far the plate is from
// that, and what to add (or halve) to get closer. All of it is worked on
// this phone from what it already holds.

/// How a set of figures' energy divides between protein, carbohydrate,
/// fat and alcohol, as fractions that add to 1. All zero when there is
/// no energy. Worked from the grams (4, 4, 9 and 7 kcal a gram), so the
/// parts always add up, whatever the label's own energy figure says.
public struct MacroShare: Equatable, Sendable {
    public var protein = 0.0
    public var carbs = 0.0
    public var fat = 0.0
    public var alcohol = 0.0

    public static let kcalPerGProtein = 4.0
    public static let kcalPerGCarbs = 4.0
    public static let kcalPerGFat = 9.0

    public var isEmpty: Bool { protein + carbs + fat + alcohol <= 0 }

    public static func of(_ n: Nutrients) -> MacroShare {
        let p = max(0, n.protein) * kcalPerGProtein
        let c = max(0, n.carbs) * kcalPerGCarbs
        let f = max(0, n.fat) * kcalPerGFat
        let a = max(0, n.alcohol) * Alcohol.kcalPerG
        let total = p + c + f + a
        guard total > 0 else { return MacroShare() }
        return MacroShare(protein: p / total, carbs: c / total, fat: f / total, alcohol: a / total)
    }

    /// A fraction as a whole percent.
    public static func percent(_ fraction: Double) -> Int { Int((fraction * 100).rounded()) }
}

/// Energy and the three macros, as one figure to add and subtract.
public struct MacroFigures: Codable, Equatable, Sendable {
    public var kcal: Double
    public var protein: Double
    public var carbs: Double
    public var fat: Double

    public static let zero = MacroFigures(kcal: 0, protein: 0, carbs: 0, fat: 0)

    public init(kcal: Double, protein: Double, carbs: Double, fat: Double) {
        self.kcal = kcal
        self.protein = protein
        self.carbs = carbs
        self.fat = fat
    }

    public init(_ n: Nutrients) {
        self.init(kcal: n.kcal, protein: n.protein, carbs: n.carbs, fat: n.fat)
    }

    public static func + (a: MacroFigures, b: MacroFigures) -> MacroFigures {
        MacroFigures(kcal: a.kcal + b.kcal, protein: a.protein + b.protein, carbs: a.carbs + b.carbs, fat: a.fat + b.fat)
    }

    public static func - (a: MacroFigures, b: MacroFigures) -> MacroFigures {
        MacroFigures(kcal: a.kcal - b.kcal, protein: a.protein - b.protein, carbs: a.carbs - b.carbs, fat: a.fat - b.fat)
    }

    public func scaled(_ factor: Double) -> MacroFigures {
        MacroFigures(kcal: kcal * factor, protein: protein * factor, carbs: carbs * factor, fat: fat * factor)
    }

    /// No figure under zero.
    public var floored: MacroFigures {
        MacroFigures(kcal: max(0, kcal), protein: max(0, protein), carbs: max(0, carbs), fat: max(0, fat))
    }
}

/// The three parts of a day a meal can fall in: before 11, 11 to 16, and
/// after (the same hours a copy of a meal window uses).
public enum DayPart: Int, CaseIterable, Sendable {
    case morning, midday, evening

    public static func of(hour: Int) -> DayPart {
        switch hour {
        case ..<11: return .morning
        case 11..<16: return .midday
        default: return .evening
        }
    }

    /// The part a moment is in. Earlier than the day's end it is still
    /// the evening of the day before.
    public static func at(_ date: Date, dayEnd: Int = DayEnd.midnight, zone: TimeZone = .current) -> DayPart {
        let clock = FoodTime.calendar(zone).dateComponents([.hour, .minute], from: date)
        if (clock.hour ?? 0) * 60 + (clock.minute ?? 0) < dayEnd { return .evening }
        return of(hour: clock.hour ?? 0)
    }

    /// The part an entry was eaten in. One logged after midnight that
    /// counts toward the day before was that day's evening.
    public static func of(_ entry: Entry, zone: TimeZone = .current) -> DayPart {
        guard let date = FoodTime.date(stamp: entry.at) else { return .midday }
        if FoodTime.day(date, zone: zone) > entry.day { return .evening }
        return of(hour: FoodTime.calendar(zone).component(.hour, from: date))
    }
}

/// What one meal can hold of the day's targets.
public enum MealBudget {
    /// How far back the owner's own days are read.
    public static let window = 60
    /// Fewer complete days than this and every part counts the same.
    public static let minDays = 7

    public static let equalShares: [DayPart: Double] = [.morning: 1.0 / 3, .midday: 1.0 / 3, .evening: 1.0 / 3]

    /// The owner's usual share of a day's energy in each part, from the
    /// complete days of the last 60 before `today`. Drinks are left out.
    /// With fewer than seven such days the parts are equal.
    public static func shares(
        entries: [Entry], days: [String: DayMark], today: String, zone: TimeZone = .current
    ) -> [DayPart: Double] {
        let first = FoodTime.addDays(today, -window, zone: zone)
        var byPart: [DayPart: Double] = [:]
        var counted: Set<String> = []
        for entry in entries where !entry.isDeleted && !entry.isDrink && entry.day >= first && entry.day < today {
            guard days[entry.day]?.complete ?? false, entry.nutrients.kcal > 0 else { continue }
            byPart[DayPart.of(entry, zone: zone), default: 0] += entry.nutrients.kcal
            counted.insert(entry.day)
        }
        let total = byPart.values.reduce(0, +)
        guard counted.count >= minDays, total > 0 else { return equalShares }
        var out: [DayPart: Double] = [:]
        for part in DayPart.allCases { out[part] = (byPart[part] ?? 0) / total }
        return out
    }

    /// The part of what is left of the day that a meal in `part` can
    /// hold: this part's usual share over the shares of this part and the
    /// ones still to come. The evening gets all that is left. Never under
    /// zero.
    public static func budget(target: MacroFigures, logged: MacroFigures, part: DayPart, shares: [DayPart: Double]) -> MacroFigures {
        let left = (target - logged).floored
        let mine = shares[part] ?? 0
        let ahead = DayPart.allCases.filter { $0.rawValue >= part.rawValue }.reduce(0) { $0 + (shares[$1] ?? 0) }
        return left.scaled(ahead > 0 ? mine / ahead : 1)
    }
}

/// One thing to do to the plate to bring it closer to the meal's budget.
public struct MealSuggestion: Equatable, Identifiable, Sendable {
    public enum Action: Equatable, Sendable {
        /// Put this on the plate.
        case add(PlateItem)
        /// Halve the plate item with this id.
        case halve(String)
    }

    public var id: String
    public var name: String
    /// "150 g", "1.5 servings"; empty for a hint to halve.
    public var amount: String
    /// "+28 g protein, 190 kcal" or "Half the rice saves 120 kcal".
    public var reason: String
    public var action: Action

    public var isTrim: Bool {
        if case .halve = action { return true }
        return false
    }
}

/// The plate against its budget.
public struct MealPlan: Equatable, Sendable {
    /// The day's targets (carbohydrate and fat with room made for
    /// alcohol where fuel gave that).
    public var target: MacroFigures
    /// What is logged on the day already.
    public var logged: MacroFigures
    public var plate: MacroFigures
    public var part: DayPart
    /// What this meal can hold.
    public var budget: MacroFigures
    public var suggestions: [MealSuggestion]

    /// The budget less the plate; under zero is past it.
    public var gap: MacroFigures { budget - plate }

    /// Whether the plate is within 5% of its budget on energy and protein.
    public var fits: Bool {
        MealSuggest.within(plate.kcal, of: budget.kcal) && MealSuggest.within(plate.protein, of: budget.protein)
    }
}

/// What to add to a plate, or halve on it, to meet the meal's budget.
public enum MealSuggest {
    public static let limit = 3
    /// Amounts tried, as multiples of the usual one.
    static let multiples = [0.5, 1, 1.5, 2]
    /// How far past the energy budget an addition may take the plate.
    static let slack = 0.05
    /// How much of the distance an addition has to close to be offered.
    static let minGain = 0.10
    /// A candidate counts as a protein food from this share of its energy.
    static let proteinShare = 0.30

    static func within(_ have: Double, of budget: Double) -> Bool {
        budget > 0 && abs(have - budget) <= slack * budget
    }

    /// How far a plate is from its budget: each figure's shortfall as a
    /// part of its budget, weighted (protein 2, energy 1.5, carbohydrate
    /// and fat 1). Going past counts double.
    static func distance(_ gap: MacroFigures, budget: MacroFigures) -> Double {
        func part(_ gap: Double, _ budget: Double, floor: Double, weight: Double) -> Double {
            let scale = max(budget, floor)
            return weight * (gap >= 0 ? gap / scale : 2 * -gap / scale)
        }
        return part(gap.kcal, budget.kcal, floor: 50, weight: 1.5) + part(gap.protein, budget.protein, floor: 5, weight: 2)
            + part(gap.carbs, budget.carbs, floor: 5, weight: 1) + part(gap.fat, budget.fat, floor: 5, weight: 1)
    }

    /// How often a food or meal was logged, and in what amount.
    struct Use {
        var count = 0
        var amounts: [Double: Int] = [:]

        /// The amount logged most often; the smaller of two as common.
        var usual: Double? { amounts.max { ($0.value, -$0.key) < ($1.value, -$1.key) }?.key }
    }

    static func uses(in entries: [Entry]) -> (foods: [String: Use], meals: [String: Use]) {
        var foods: [String: Use] = [:]
        var meals: [String: Use] = [:]
        for entry in entries where !entry.isDeleted && !entry.isDrink {
            if entry.kind == "food", let id = entry.foodID {
                foods[id, default: Use()].count += 1
                if let grams = entry.grams, grams > 0 { foods[id, default: Use()].amounts[grams, default: 0] += 1 }
            } else if entry.kind == "meal", let id = entry.mealID {
                meals[id, default: Use()].count += 1
                if let servings = entry.servings, servings > 0 { meals[id, default: Use()].amounts[servings, default: 0] += 1 }
                // An ingredient of a meal that was eaten is a food the
                // owner eats, in no amount of its own.
                for item in entry.items ?? [] { foods[item.foodID, default: Use()].count += 1 }
            }
        }
        return (foods, meals)
    }

    private struct Candidate {
        var item: PlateItem
        var name: String
        var amount: String
        var figures: MacroFigures
        var share: MacroShare
        var uses: Int
        var distance: Double
    }

    /// Up to three additions that bring the plate closer to `budget`, the
    /// closest first; or, when the plate is past its energy budget, one
    /// hint to halve something. Candidates are the owner's foods and
    /// meals logged in what the phone holds (60 days), never an archived
    /// one, a drink, one the diet setting avoids, or one already on the
    /// plate.
    public static func suggestions(plate: [PlateItem], budget: MacroFigures, snapshot: FoodSnapshot) -> [MealSuggestion] {
        let have = MacroFigures(Plate.total(plate))
        let gap = budget - have
        if !plate.isEmpty, gap.kcal < -slack * max(budget.kcal, 1) {
            return trim(plate: plate, gap: gap).map { [$0] } ?? []
        }
        let now = distance(gap, budget: budget)
        guard now > 0 else { return [] }

        let used = uses(in: snapshot.entries)
        var onPlate: Set<String> = []
        for item in plate {
            switch item.what {
            case .food(let food, _): onPlate.insert(food.id)
            case .meal(let meal, _, _): onPlate.insert(meal.id)
            case .quick: break
            }
        }
        func avoided(_ food: Food) -> Bool {
            (food.archived ?? false) || food.drink != nil || food.per100g.isDrink || !snapshot.settings.conflicts(food.flags).isEmpty
        }

        var candidates: [Candidate] = []
        func consider(_ items: [(PlateItem, String)], name: String, uses: Int) {
            var best: Candidate?
            for (item, amount) in items {
                let figures = MacroFigures(item.nutrients)
                guard figures.kcal > 0, gap.kcal - figures.kcal >= -slack * budget.kcal else { continue }
                let after = distance(gap - figures, budget: budget)
                if after < (best?.distance ?? .infinity) {
                    best = Candidate(
                        item: item, name: name, amount: amount, figures: figures, share: MacroShare.of(item.nutrients), uses: uses,
                        distance: after)
                }
            }
            if let best, best.distance <= now * (1 - minGain) { candidates.append(best) }
        }
        for (id, use) in used.foods {
            guard let food = snapshot.foods[id], !onPlate.contains(id), !avoided(food) else { continue }
            let usual = use.usual ?? food.serving.first?.grams ?? 100
            consider(
                multiples.map { m in
                    let grams = FoodMath.round2(usual * m)
                    return (PlateItem(id: "suggest:\(id):\(m)", .food(food, grams: grams)), "\(FoodFormat.num(grams)) g")
                }, name: food.name, uses: use.count)
        }
        for (id, use) in used.meals {
            guard let meal = snapshot.meals.first(where: { $0.id == id }), !(meal.archived ?? false), !onPlate.contains(id) else { continue }
            let parts = meal.items.compactMap { snapshot.foods[$0.foodID] }
            guard !parts.isEmpty, !parts.contains(where: { $0.drink != nil || !snapshot.settings.conflicts($0.flags).isEmpty }) else { continue }
            let usual = use.usual ?? 1
            consider(
                multiples.map { m in
                    let servings = FoodMath.round2(usual * m)
                    var item = Plate.plateItem(meal, servings: servings, foods: snapshot.foods)
                    item.id = "suggest:\(id):\(m)"
                    return (item, "\(FoodFormat.num(servings)) \(servings == 1 ? "serving" : "servings")")
                }, name: meal.name, uses: use.count)
        }

        // What the plate is shortest of, as a part of its budget.
        let short: [(key: String, gap: Double, part: Double)] = [
            ("protein", gap.protein, gap.protein / max(budget.protein, 5)), ("carbs", gap.carbs, gap.carbs / max(budget.carbs, 5)),
            ("fat", gap.fat, gap.fat / max(budget.fat, 5)),
        ]
        let most = short.max { $0.part < $1.part }
        let proteinFirst = most?.key == "protein" && gap.protein > 0 && gap.protein / max(budget.protein, 5) >= gap.kcal / max(budget.kcal, 50)

        candidates.sort { a, b in
            if proteinFirst {
                let (pa, pb) = (a.share.protein >= proteinShare, b.share.protein >= proteinShare)
                if pa != pb { return pa }
            }
            if a.distance != b.distance { return a.distance < b.distance }
            if a.uses != b.uses { return a.uses > b.uses }
            return a.name < b.name
        }
        return candidates.prefix(limit).map { c in
            MealSuggestion(id: c.item.id, name: c.name, amount: c.amount, reason: reason(c.figures, lead: most?.key ?? "protein"), action: .add(c.item))
        }
    }

    /// "+28 g protein, 190 kcal": the figure the plate is shortest of,
    /// then the energy it comes with.
    static func reason(_ figures: MacroFigures, lead: String) -> String {
        let (grams, label): (Double, String) = {
            switch lead {
            case "carbs": return (figures.carbs, "carbs")
            case "fat": return (figures.fat, "fat")
            default: return (figures.protein, "protein")
            }
        }()
        return "+\(FoodFormat.whole(grams)) g \(label), \(FoodFormat.whole(figures.kcal)) kcal"
    }

    /// The plate item whose halving brings energy closest to the budget.
    static func trim(plate: [PlateItem], gap: MacroFigures) -> MealSuggestion? {
        let best = plate.filter { $0.nutrients.kcal > 0 }.min { a, b in
            abs(gap.kcal + a.nutrients.kcal / 2) < abs(gap.kcal + b.nutrients.kcal / 2)
        }
        guard let best else { return nil }
        return MealSuggestion(
            id: "halve:\(best.id)", name: best.name, amount: "",
            reason: "Half the \(best.name) saves \(FoodFormat.whole(best.nutrients.kcal / 2)) kcal.", action: .halve(best.id))
    }
}

public extension Plate {
    /// A plate item in another amount: a food's grams, a meal's servings
    /// or a quick line's figures, all times `factor`. A meal whose
    /// ingredients were changed for this once keeps the change.
    static func scaled(_ item: PlateItem, by factor: Double, foods: [String: Food]) -> PlateItem {
        guard factor > 0 else { return item }
        var out = item
        switch item.what {
        case .food(let food, let grams):
            out.what = .food(food, grams: FoodMath.round2(grams * factor))
        case .meal(let meal, let servings, let items):
            let to = FoodMath.round2(servings * factor)
            if item.isChanged(foods: foods) {
                out.what = .meal(
                    meal, servings: to,
                    items: items.map {
                        EntryItem(
                            foodID: $0.foodID, name: $0.name, grams: FoodMath.round2($0.grams * factor), nutrients: $0.nutrients.scaled(factor))
                    })
            } else {
                out.what = .meal(meal, servings: to, items: Plate.items(of: meal, servings: to, foods: foods))
            }
        case .quick(let name, let nutrients):
            out.what = .quick(name: name, nutrients: nutrients.scaled(factor))
        }
        return out
    }
}
