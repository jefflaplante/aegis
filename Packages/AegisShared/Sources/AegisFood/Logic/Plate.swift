import Foundation

/// One line on the plate: something about to be logged.
public struct PlateItem: Equatable, Identifiable, Sendable {
    public enum What: Equatable, Sendable {
        case food(Food, grams: Double)
        /// A meal, by servings. `items` are its ingredients as they will
        /// be logged: the meal's own, or changed for this once.
        case meal(Meal, servings: Double, items: [EntryItem])
        case quick(name: String, nutrients: Nutrients)
    }

    public var id: String
    public var what: What
    /// The unit a food line is counted in on the plate (`FoodUnit.name`):
    /// nil is its first. The amount itself is always in grams.
    public var unit: String?

    public init(id: String = FoodID.new(), _ what: What, unit: String? = nil) {
        self.id = id
        self.what = what
        self.unit = unit
    }

    /// The food or meal this line is of: the same id as a search hit or
    /// a pick, so a second tap takes it off. Nil for a quick line.
    public var sourceID: String? {
        switch what {
        case .food(let food, _): return food.id
        case .meal(let meal, _, _): return meal.id
        case .quick: return nil
        }
    }

    public var name: String {
        switch what {
        case .food(let food, _): return food.name
        case .meal(let meal, _, _): return meal.name
        case .quick(let name, _): return name
        }
    }

    public var nutrients: Nutrients {
        switch what {
        case .food(let food, let grams): return food.nutrients(grams: grams)
        case .meal(_, _, let items): return Plate.sum(items.map(\.nutrients))
        case .quick(_, let nutrients): return nutrients
        }
    }

    /// Whether the ingredients differ from the meal's own.
    public func isChanged(foods: [String: Food]) -> Bool {
        guard case .meal(let meal, let servings, let items) = what else { return false }
        return items != Plate.items(of: meal, servings: servings, foods: foods)
    }
}

/// Sums, and the making of entries from what is on the plate.
public enum Plate {
    public static func sum(_ all: [Nutrients]) -> Nutrients {
        var out: Nutrients = [:]
        for n in all {
            for (key, value) in n { out[key, default: 0] += value }
        }
        return out.mapValues(FoodMath.round2)
    }

    public static func total(_ items: [PlateItem]) -> Nutrients { sum(items.map(\.nutrients)) }

    /// A meal's ingredients for a number of servings. An ingredient whose
    /// food is not known here is left out.
    public static func items(of meal: Meal, servings: Double, foods: [String: Food]) -> [EntryItem] {
        let per = meal.servings > 0 ? servings / meal.servings : servings
        return meal.items.compactMap { item in
            guard let food = foods[item.foodID] else { return nil }
            let grams = FoodMath.round2(item.grams * per)
            return EntryItem(foodID: food.id, name: food.name, grams: grams, nutrients: food.nutrients(grams: grams))
        }
    }

    /// One serving of a meal, for a list.
    public static func nutrients(of meal: Meal, foods: [String: Food]) -> Nutrients {
        sum(items(of: meal, servings: 1, foods: foods).map(\.nutrients))
    }

    public static func plateItem(_ meal: Meal, servings: Double = 1, foods: [String: Food]) -> PlateItem {
        PlateItem(.meal(meal, servings: servings, items: items(of: meal, servings: servings, foods: foods)))
    }

    /// Change one ingredient's amount for this once (grams 0 removes it).
    public static func override(_ item: PlateItem, foodID: String, grams: Double, foods: [String: Food]) -> PlateItem {
        guard case .meal(let meal, let servings, var items) = item.what else { return item }
        if let index = items.firstIndex(where: { $0.foodID == foodID }) {
            if grams <= 0 {
                items.remove(at: index)
            } else if let food = foods[foodID] {
                items[index] = EntryItem(foodID: foodID, name: food.name, grams: grams, nutrients: food.nutrients(grams: grams))
            } else {
                // The food is gone from this phone: scale what was logged.
                let old = items[index]
                let factor = old.grams > 0 ? grams / old.grams : 1
                items[index] = EntryItem(foodID: foodID, name: old.name, grams: grams, nutrients: old.nutrients.scaled(factor))
            }
        } else if grams > 0, let food = foods[foodID] {
            items.append(EntryItem(foodID: foodID, name: food.name, grams: grams, nutrients: food.nutrients(grams: grams)))
        }
        var out = item
        out.what = .meal(meal, servings: servings, items: items)
        return out
    }

    /// The entries the plate makes, all at one moment. `dayEnd` is when
    /// a day of the log ends (minutes after midnight): a moment earlier
    /// than that on the clock counts toward the day before.
    public static func entries(_ items: [PlateItem], at: Date, dayEnd: Int = DayEnd.midnight, zone: TimeZone = .current) -> [Entry] {
        let day = FoodTime.logDay(at, dayEnd: dayEnd, zone: zone)
        let stamp = FoodTime.stamp(at, zone: zone)
        return items.map { item in
            switch item.what {
            case .food(let food, let grams):
                return Entry(
                    day: day, at: stamp, kind: "food", foodID: food.id, grams: grams, name: food.name,
                    nutrients: food.nutrients(grams: grams), updatedAt: stamp)
            case .meal(let meal, let servings, let parts):
                return Entry(
                    day: day, at: stamp, kind: "meal", mealID: meal.id, mealRev: meal.rev, servings: servings, items: parts,
                    name: meal.name, nutrients: sum(parts.map(\.nutrients)), updatedAt: stamp)
            case .quick(let name, let nutrients):
                return Entry(day: day, at: stamp, kind: "quick", name: name, nutrients: nutrients, updatedAt: stamp)
            }
        }
    }
}

/// Copying earlier entries. A copy carries the figures of the entry it
/// came from, never the meal's or food's as they are now.
public enum CopyDay {
    /// Copies of `source`'s live entries onto `toDay`, each at the clock
    /// time it had. `already` is what `toDay` holds: an entry copied once
    /// is not copied again. `hours` keeps only entries in that span of
    /// the clock (a meal window). Drinks are left out unless
    /// `includeDrinks` is set, for a whole day and a meal window alike.
    public static func copies(
        of source: [Entry], onto toDay: String, already: [Entry] = [], hours: ClosedRange<Int>? = nil, includeDrinks: Bool = false,
        now: Date = Date(), zone: TimeZone = .current
    ) -> [Entry] {
        let taken = Set(already.filter { !$0.isDeleted }.compactMap(\.copiedFrom))
        let calendar = FoodTime.calendar(zone)
        let stamp = FoodTime.stamp(now, zone: zone)
        return source.filter { !$0.isDeleted && !taken.contains($0.id) && (includeDrinks || !$0.isDrink) }.sorted { $0.at < $1.at }.compactMap { entry in
            guard let was = FoodTime.date(stamp: entry.at), var target = FoodTime.date(day: toDay, zone: zone) else { return nil }
            let clock = calendar.dateComponents([.hour, .minute], from: was)
            if let hours, !hours.contains(clock.hour ?? 0) { return nil }
            // An entry logged after midnight that counted toward the day
            // before lands after midnight again.
            if FoodTime.day(was, zone: zone) > entry.day { target = calendar.date(byAdding: .day, value: 1, to: target) ?? target }
            // The same clock time on the target day, also on a day the
            // clocks change.
            let at = calendar.date(bySettingHour: clock.hour ?? 0, minute: clock.minute ?? 0, second: 0, of: target) ?? target
            var copy = entry
            copy.id = FoodID.new()
            copy.day = toDay
            copy.at = FoodTime.stamp(at, zone: zone)
            copy.source = "copy"
            copy.copiedFrom = entry.id
            copy.estimate = nil
            copy.deleted = nil
            copy.updatedAt = stamp
            return copy
        }
    }

    /// One entry again, now.
    public static func again(_ entry: Entry, now: Date = Date(), dayEnd: Int = DayEnd.midnight, zone: TimeZone = .current) -> Entry {
        var copy = entry
        copy.id = FoodID.new()
        copy.day = FoodTime.logDay(now, dayEnd: dayEnd, zone: zone)
        copy.at = FoodTime.stamp(now, zone: zone)
        copy.source = "copy"
        copy.copiedFrom = entry.id
        copy.estimate = nil
        copy.deleted = nil
        copy.updatedAt = copy.at
        return copy
    }
}

/// One day's figures.
public struct DayTotals: Equatable, Sendable {
    public var day: String
    public var entries: Int
    public var totals: Nutrients
    /// Energy from food, and the part of it from entries that carry any
    /// vitamin or mineral figure.
    public var foodKcal: Double
    public var microKcal: Double

    /// The share of the day's energy that had vitamin and mineral figures.
    /// Totals of those are a floor, and this says how firm a floor.
    public var microShare: Double { foodKcal > 0 ? min(1, microKcal / foodKcal) : 0 }

    public static func of(day: String, entries: [Entry], doses: [Dose] = [], supplements: [String: Supplement] = [:]) -> DayTotals {
        let live = entries.filter { $0.day == day && !$0.isDeleted }
        var all = live.map(\.nutrients)
        for dose in doses where dose.day == day && !dose.isDeleted {
            if let supplement = supplements[dose.supplementID] { all.append(supplement.perDose(on: day).finely(dose.count)) }
        }
        let food = live.reduce(0) { $0 + $1.nutrients.kcal }
        let micro = live.filter { $0.nutrients.hasMicros }.reduce(0) { $0 + $1.nutrients.kcal }
        return DayTotals(day: day, entries: live.count, totals: Plate.sum(all), foodKcal: food, microKcal: micro)
    }
}

/// How far a figure is from its goal, said the same way either side.
public enum Against {
    public static func words(_ have: Double, _ goal: Double, unit: String) -> String {
        let d = goal - have
        let n = FoodFormat.whole(abs(d))
        return d >= 0 ? "\(n) \(unit) to go" : "\(n) \(unit) past"
    }
}

public enum FoodFormat {
    /// Made once: a list of foods asks for several figures a row.
    private static let grouped: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        f.locale = Locale(identifier: "en_US")
        return f
    }()

    public static func whole(_ v: Double) -> String {
        grouped.string(from: NSNumber(value: v.rounded())) ?? String(Int(v.rounded()))
    }

    /// At most one decimal, none when whole.
    public static func num(_ v: Double) -> String {
        let r = (v * 10).rounded() / 10
        return r == r.rounded() ? String(Int(r)) : String(r)
    }

    public static func weight(kg: Double, units: String) -> String {
        units == "metric" ? "\(num(kg)) kg" : "\(num(kg / FoodMath.kgPerLb)) lb"
    }
}

/// Which supplements are due, and reading one typed line.
public enum Due {
    public static func isTraining(_ day: String, settings: FoodSettings, zone: TimeZone = .current) -> Bool {
        let days = (settings.trainingDays ?? "").lowercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        return days.contains(FoodTime.weekday(day, zone: zone))
    }

    public static func isDue(_ supplement: Supplement, on day: String, settings: FoodSettings, zone: TimeZone = .current) -> Bool {
        if supplement.archived ?? false { return false }
        let days = supplement.schedule.days.lowercased()
        switch days {
        case "", "all": return true
        case "training": return isTraining(day, settings: settings, zone: zone)
        case "rest": return !isTraining(day, settings: settings, zone: zone)
        default:
            return days.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                .contains(FoodTime.weekday(day, zone: zone))
        }
    }

    public struct Line: Equatable, Identifiable, Sendable {
        public var supplement: Supplement
        public var slot: String
        /// The dose recorded for it, if any.
        public var dose: Dose?
        public var id: String { supplement.id + ":" + slot }
        public var taken: Bool { dose != nil }
    }

    /// Every supplement and slot due on a day, in slot order.
    public static func lines(
        on day: String, supplements: [Supplement], doses: [Dose], settings: FoodSettings, zone: TimeZone = .current
    ) -> [Line] {
        let live = doses.filter { $0.day == day && !$0.isDeleted }
        var out: [Line] = []
        for slot in Slot.all {
            for s in supplements.sorted(by: { $0.name < $1.name })
            where s.schedule.slots.contains(slot) && isDue(s, on: day, settings: settings, zone: zone) {
                out.append(Line(supplement: s, slot: slot, dose: live.first { $0.supplementID == s.id && $0.slot == slot }))
            }
        }
        return out
    }

    /// The slot the clock is in: what "due now" means. Earlier than the
    /// day's end it is still the day before, in its last slot.
    public static func slot(at date: Date, dayEnd: Int = DayEnd.midnight, zone: TimeZone = .current) -> String {
        let clock = FoodTime.calendar(zone).dateComponents([.hour, .minute], from: date)
        if (clock.hour ?? 0) * 60 + (clock.minute ?? 0) < dayEnd { return "bed" }
        switch clock.hour ?? 0 {
        case ..<11: return "morning"
        case 11..<16: return "midday"
        case 16..<20: return "evening"
        default: return "bed"
        }
    }
}

public enum QuickLine {
    public struct Refused: Error, Equatable, Sendable {
        public var reason: String
    }

    /// "name kcal [protein] [carbs] [fat]". The numbers are the last one
    /// to four words; "kcal" and "g" on them are allowed.
    public static func parse(_ line: String) -> Result<(name: String, nutrients: Nutrients), Refused> {
        var words = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        var numbers: [Double] = []
        while numbers.count < 4, let last = words.last, let n = number(last) {
            numbers.insert(n, at: 0)
            words.removeLast()
        }
        let name = words.joined(separator: " ")
        if name.isEmpty { return .failure(Refused(reason: "Start with a name, then the calories: \"Oat bar 210\".")) }
        if numbers.isEmpty { return .failure(Refused(reason: "Add the calories after the name: \"\(name) 210\".")) }
        if numbers[0] > 10000 || numbers.dropFirst().contains(where: { $0 > 1000 }) {
            return .failure(Refused(reason: "Those figures are larger than one entry can be."))
        }
        var n: Nutrients = ["kcal": numbers[0]]
        for (key, value) in zip(["protein", "carbs", "fat"], numbers.dropFirst()) { n[key] = value }
        return .success((name, n))
    }

    private static func number(_ word: String) -> Double? {
        var w = word.lowercased()
        for suffix in ["kcal", "cal", "g"] where w.hasSuffix(suffix) && w.count > suffix.count {
            w.removeLast(suffix.count)
            break
        }
        guard let v = Double(w), v >= 0, v.isFinite else { return nil }
        return v
    }
}
