import Foundation

// Drinks, counted the way fuel counts them: as figures. The arithmetic
// here is fuel's own (its `internal/maths/alcohol.go`), kept on the phone
// so the drink builder works with no gateway; the tests hold it to fuel's
// test table.

public extension Dictionary where Key == String, Value == Double {
    /// Grams of alcohol.
    var alcohol: Double { self[Alcohol.key] ?? 0 }
    /// Whether these figures make a log line a drink: 2 g of alcohol or
    /// more. Less (a dessert, a sauce) stays in the totals and is
    /// otherwise treated as food.
    var isDrink: Bool { alcohol >= Alcohol.drinkMinG }
}

public enum Alcohol {
    /// The nutrient key of alcohol, in grams.
    public static let key = "alcohol_g"
    /// The weight of a millilitre of ethanol that alcohol grams are
    /// worked out with.
    public static let ethanolGPerMl = 0.789
    /// The energy counted for a gram of alcohol.
    public static let kcalPerG = 7.0
    /// The energy counted for a gram of carbohydrate.
    public static let kcalPerGCarbs = 4.0
    /// The least alcohol that makes a log line a drink (fuel's `DrinkMinG`).
    public static let drinkMinG = 2.0
    /// A standard drink unless the owner chose another: 14 g (US).
    public static let stdDrinkG = 14.0
    public static let stdDrinkRange = 5.0...30.0

    /// The spacing of `ethanolWaterDensity`, in % by volume.
    static let densityStep = 5.0

    /// The density of an ethanol-water mixture at 20 °C in g/ml, by
    /// alcoholic strength from 0 to 100 % by volume in steps of 5. The
    /// same table as fuel's `internal/maths/alcohol.go`, figure for figure.
    ///
    /// Source: the table "Properties of aqueous ethanol solutions" on Wikipedia's
    /// "Ethanol (data page)" (https://en.wikipedia.org/wiki/Ethanol_(data_page),
    /// read 2026-12-15), column "Density relative to 4 °C water, 20 °C", which
    /// is listed by mass fraction in steps of 1 %. The page gives Lange's
    /// Handbook of Chemistry, 10th ed. (1967) as the source of the table and
    /// marks these density columns as needing a citation. Strength by volume
    /// was worked out from each mass fraction w as w × density / 0.78934 (the
    /// table's own figure for pure ethanol), and the densities at whole steps
    /// of 5 % by volume taken by linear interpolation between the 1 % rows.
    ///
    /// The figures agree to within 0.0002 g/ml with the OIML R 22 International
    /// Alcoholometric Tables (1975) as remembered; that document could not be
    /// read here to check them line by line.
    static let ethanolWaterDensity: [Double] = [
        0.9982, // 0 %
        0.9911, // 5 %
        0.9848, // 10 %
        0.9790, // 15 %
        0.9736, // 20 %
        0.9681, // 25 %
        0.9622, // 30 %
        0.9556, // 35 %
        0.9480, // 40 %
        0.9396, // 45 %
        0.9302, // 50 %
        0.9200, // 55 %
        0.9092, // 60 %
        0.8977, // 65 %
        0.8856, // 70 %
        0.8728, // 75 %
        0.8593, // 80 %
        0.8449, // 85 %
        0.8292, // 90 %
        0.8114, // 95 %
        0.7893, // 100 %
    ]

    /// The weight in grams of a millilitre of a drink of a strength (%
    /// alcohol by volume) at 20 °C, from the table by linear
    /// interpolation. It treats the drink as ethanol and water: sugar
    /// makes a liqueur or a sweet wine a little heavier than this.
    public static func density(abv: Double) -> Double {
        if abv.isNaN || abv <= 0 { return ethanolWaterDensity[0] }
        let last = ethanolWaterDensity.count - 1
        if abv >= 100 { return ethanolWaterDensity[last] }
        let i = min(Int(abv / densityStep), last - 1)
        let lo = ethanolWaterDensity[i], hi = ethanolWaterDensity[i + 1]
        return lo + (hi - lo) * (abv - Double(i) * densityStep) / densityStep
    }

    /// The alcohol in a pour: ml × abv/100 × 0.789.
    public static func alcoholG(ml: Double, abv: Double) -> Double { ml * abv / 100 * ethanolGPerMl }

    /// The volume of a pour weighed on a scale: grams / density.
    public static func ml(grams: Double, abv: Double) -> Double { grams / density(abv: abv) }

    /// The weight of a pour measured by volume.
    public static func grams(ml: Double, abv: Double) -> Double { ml * density(abv: abv) }

    /// The energy of a drink: 7 kcal a gram of alcohol and 4 a gram of
    /// carbohydrate.
    public static func kcal(alcoholG: Double, carbsG: Double) -> Double { kcalPerG * alcoholG + kcalPerGCarbs * carbsG }

    /// An amount of alcohol in standard drinks, to a hundredth.
    public static func drinks(alcoholG: Double, stdDrinkG: Double = Alcohol.stdDrinkG) -> Double {
        stdDrinkG > 0 ? FoodMath.round2(alcoholG / stdDrinkG) : 0
    }

    /// What Apple Health is given for an entry: its number of standard
    /// drinks, or nil when it is not a drink (under 2 g of alcohol) and
    /// nothing is written.
    public static func standardDrinks(of entry: Entry, stdDrinkG: Double = Alcohol.stdDrinkG) -> Double? {
        guard !entry.isDeleted, entry.isDrink, stdDrinkG > 0 else { return nil }
        return drinks(alcoholG: entry.nutrients.alcohol, stdDrinkG: stdDrinkG)
    }

    /// A drink food's figures per 100 g, worked out from its strength:
    /// the alcohol, the carbohydrate given, and energy from the two. With
    /// no carbohydrate figure it is taken as 0 and the food is partial.
    public static func per100g(abv: Double, carbsPer100g: Double?) -> (nutrients: Nutrients, partial: Bool) {
        let alcohol = alcoholG(ml: 100 / density(abv: abv), abv: abv)
        let carbs = carbsPer100g ?? 0
        let n: Nutrients = [key: alcohol, "carbs": carbs, "kcal": kcal(alcoholG: alcohol, carbsG: carbs)]
        return (n.mapValues(FoodMath.round2), carbsPer100g == nil)
    }
}

/// The arithmetic of one pour, nothing logged: what fuel's `query` op
/// `drink` answers, worked out here.
public struct Pour: Equatable, Sendable {
    /// % alcohol by volume.
    public var abv: Double
    public var ml: Double
    public var grams: Double
    public var alcoholG: Double
    /// Carbohydrate in the pour; 0 when no figure was given.
    public var carbsG: Double
    /// No carbohydrate figure was given.
    public var partial: Bool

    public var density: Double { Alcohol.density(abv: abv) }
    public var alcoholKcal: Double { Alcohol.kcalPerG * alcoholG }
    public var kcal: Double { Alcohol.kcal(alcoholG: alcoholG, carbsG: carbsG) }
    public func drinks(stdDrinkG: Double = Alcohol.stdDrinkG) -> Double { Alcohol.drinks(alcoholG: alcoholG, stdDrinkG: stdDrinkG) }

    /// What a food of this drink carries per 100 g.
    public var per100g: Nutrients {
        Alcohol.per100g(abv: abv, carbsPer100g: partial ? nil : (grams > 0 ? 100 * carbsG / grams : 0)).nutrients
    }

    /// A pour by volume. Nil when the strength or the amount is not one
    /// fuel takes (strength above 0 to 100, amount above 0 to 5000).
    public init?(abv: Double, ml: Double, carbs: Double? = nil) {
        guard Self.takes(abv: abv, amount: ml, carbs: carbs) else { return nil }
        self.init(abv: abv, ml: ml, grams: Alcohol.grams(ml: ml, abv: abv), carbs: carbs)
    }

    /// A pour by weight, from a scale.
    public init?(abv: Double, grams: Double, carbs: Double? = nil) {
        guard Self.takes(abv: abv, amount: grams, carbs: carbs) else { return nil }
        self.init(abv: abv, ml: Alcohol.ml(grams: grams, abv: abv), grams: grams, carbs: carbs)
    }

    private init(abv: Double, ml: Double, grams: Double, carbs: Double?) {
        self.abv = abv
        self.ml = ml
        self.grams = grams
        alcoholG = Alcohol.alcoholG(ml: ml, abv: abv)
        carbsG = carbs ?? 0
        partial = carbs == nil
    }

    private static func takes(abv: Double, amount: Double, carbs: Double?) -> Bool {
        abv > 0 && abv <= 100 && amount > 0 && amount <= 5000 && (carbs ?? 0) >= 0 && (carbs ?? 0) <= 1000
    }
}

/// The kinds of drink the builder offers, each with invented defaults: a
/// usual strength and the glasses it comes in. They are starting points
/// to change, not reference data.
public enum DrinkKind: String, CaseIterable, Sendable {
    case beer, wine, spirit, cider

    public var label: String { rawValue.capitalized }

    public struct Glass: Equatable, Sendable {
        public var label: String
        public var ml: Double
    }

    /// The first is the default.
    public var glasses: [Glass] {
        switch self {
        case .beer: return [Glass(label: "12 oz", ml: 355), Glass(label: "Pint", ml: 473), Glass(label: "Half pint", ml: 237), Glass(label: "22 oz", ml: 650)]
        case .wine: return [Glass(label: "5 oz", ml: 150), Glass(label: "6 oz", ml: 180), Glass(label: "9 oz", ml: 266), Glass(label: "3 oz", ml: 89)]
        // The default spirit pour is 1.5 oz.
        case .spirit: return [Glass(label: "1.5 oz", ml: 44), Glass(label: "1 oz", ml: 30), Glass(label: "2 oz", ml: 59), Glass(label: "3 oz", ml: 89)]
        case .cider: return [Glass(label: "12 oz", ml: 355), Glass(label: "Pint", ml: 473), Glass(label: "Half pint", ml: 237), Glass(label: "500 ml", ml: 500)]
        }
    }

    /// % alcohol by volume to start from.
    public var abv: Double {
        switch self {
        case .beer: return 5
        case .wine: return 13
        case .spirit: return 45
        case .cider: return 5
        }
    }

    /// How far one press of the strength buttons moves it.
    public var abvStep: Double { self == .spirit ? 1 : 0.5 }
}

/// What the drink builder holds, and the food and plate line it makes.
public struct DrinkDraft: Equatable, Sendable {
    public var kind: DrinkKind
    /// Empty: the name is made from the kind and strength.
    public var name = ""
    /// The glass: one serving of the food.
    public var ml: Double
    public var abv: Double
    /// A scale reading. When set, the pour is this, not the glass.
    public var grams: Double?
    /// Carbohydrate in one glass, from a label. Nil: not known.
    public var carbs: Double?

    public init(kind: DrinkKind = .beer) {
        self.kind = kind
        ml = kind.glasses[0].ml
        abv = kind.abv
    }

    /// The defaults of another kind; a name typed is kept.
    public mutating func choose(_ kind: DrinkKind) {
        guard kind != self.kind else { return }
        self.kind = kind
        ml = kind.glasses[0].ml
        abv = kind.abv
        grams = nil
        carbs = nil
    }

    /// One glass of it.
    public var glass: Pour? { Pour(abv: abv, ml: ml, carbs: carbs) }

    /// What is poured: the scale reading when there is one, else the
    /// glass. A pour by weight carries the glass's carbohydrate in
    /// proportion.
    public var pour: Pour? {
        guard let grams else { return glass }
        guard let glass, grams > 0 else { return nil }
        return Pour(abv: abv, grams: grams, carbs: carbs.map { $0 * grams / glass.grams })
    }

    public var title: String {
        let typed = name.trimmingCharacters(in: .whitespaces)
        return typed.isEmpty ? "\(kind.label) \(FoodFormat.num(abv))%" : typed
    }

    /// The food this drink is: one of the owner's own, with `drink`, a
    /// serving of one glass by weight, and its figures per 100 g. `foods`
    /// is what the phone has: a drink already there under the same name,
    /// glass, strength and figures is used again, not made twice.
    public func food(in foods: [String: Food] = [:]) -> Food? {
        guard let glass else { return nil }
        let made = Food(
            name: title, serving: [Serving(label: "\(FoodFormat.num(ml)) ml", grams: FoodMath.round2(glass.grams))],
            per100g: glass.per100g, drink: DrinkServing(ml: ml, abv: abv), partial: glass.partial ? true : nil)
        let same = foods.values.filter {
            !($0.archived ?? false) && $0.name == made.name && $0.drink == made.drink && $0.per100g == made.per100g
        }
        return same.min { $0.id < $1.id } ?? made
    }

    /// The line for the plate: the food, by the grams poured.
    public func plateItem(in foods: [String: Food] = [:]) -> PlateItem? {
        guard let food = food(in: foods), let pour else { return nil }
        return PlateItem(.food(food, grams: FoodMath.round2(pour.grams)))
    }
}

/// The drinks logged lately, for the Drinks section: one line for each
/// different drink, newest first.
public enum Drinks {
    public struct Recent: Equatable, Identifiable, Sendable {
        /// The newest entry of it, which "one more" repeats.
        public var entry: Entry
        /// The entries of it on the day asked about, oldest first.
        public var today: [Entry]
        public var id: String { Drinks.key(entry) }
    }

    /// What makes two entries the same drink: the food and the amount,
    /// or the name for a line with no food.
    static func key(_ entry: Entry) -> String {
        if let id = entry.foodID { return "food:\(id):\(FoodFormat.num(entry.grams ?? 0))" }
        return "name:\(entry.name.lowercased()):\(FoodFormat.num(entry.nutrients.alcohol))"
    }

    public static func recent(in entries: [Entry], today: String, limit: Int = 6) -> [Recent] {
        var out: [Recent] = []
        var at: [String: Int] = [:]
        for entry in entries.filter({ !$0.isDeleted && $0.isDrink }).sorted(by: { ($0.at, $0.id) > ($1.at, $1.id) }) {
            let key = key(entry)
            if let index = at[key] {
                if entry.day == today { out[index].today.insert(entry, at: 0) }
            } else {
                at[key] = out.count
                out.append(Recent(entry: entry, today: entry.day == today ? [entry] : []))
            }
        }
        return Array(out.prefix(limit))
    }

    /// One more of a drink, now: a new line of the owner's own with the
    /// figures the earlier one was logged with.
    public static func another(_ entry: Entry, now: Date = Date(), dayEnd: Int, zone: TimeZone = .current) -> Entry {
        var next = entry
        next.id = FoodID.new()
        next.day = FoodTime.logDay(now, dayEnd: dayEnd, zone: zone)
        next.at = FoodTime.stamp(now, zone: zone)
        next.source = "device"
        next.copiedFrom = nil
        next.estimate = nil
        next.deleted = nil
        next.updatedAt = next.at
        return next
    }

    /// A day's alcohol: grams, energy from it, and how many of the
    /// day's lines are drinks.
    public struct Day: Equatable, Sendable {
        public var alcoholG: Double
        public var entries: Int
        public var alcoholKcal: Double { Alcohol.kcalPerG * alcoholG }
        public func drinks(stdDrinkG: Double) -> Double { Alcohol.drinks(alcoholG: alcoholG, stdDrinkG: stdDrinkG) }
    }

    public static func day(_ day: String, entries: [Entry]) -> Day {
        let live = entries.filter { $0.day == day && !$0.isDeleted }
        return Day(alcoholG: FoodMath.round2(live.reduce(0) { $0 + $1.nutrients.alcohol }), entries: live.filter(\.isDrink).count)
    }
}
