import Foundation

/// A unit a food is counted in on the plate: an egg, a cup, a slice, or
/// grams. Every amount is kept in grams; a unit only says how it reads
/// and how far one press of the stepper moves it.
public struct FoodUnit: Equatable, Identifiable, Sendable {
    /// "egg", "cup", "slice", "serving" or "g".
    public var name: String
    /// Grams in one of it (a meal's serving: 1, as a meal counts servings).
    public var grams: Double
    /// How much one press moves the amount, in this unit.
    public var step: Double

    public var id: String { name }

    public init(name: String, grams: Double, step: Double) {
        self.name = name
        self.grams = grams
        self.step = step
    }

    public static let gram = FoodUnit(name: "g", grams: 1, step: 10)
    public static let serving = FoodUnit(name: "serving", grams: 1, step: 0.5)
}

/// The units a food's servings name, and amounts in them. A serving is
/// fuel's `{label, grams}`: "1 large" 50 g, "1/2 cup" 40 g, "1 slice" 40 g.
/// Its label gives the unit and how many of it the grams are.
public enum FoodUnits {
    /// Words that say how big one is, not what it is: "1 large" of an egg
    /// is one egg.
    static let sizes: Set<String> = ["large", "medium", "small", "extra", "jumbo", "whole", "regular", "big", "mini", "piece"]
    /// Measures of volume or weight, stepped in parts.
    static let measures: [String: Double] = [
        "cup": 0.25, "tbsp": 0.5, "tsp": 0.5, "oz": 0.5, "fl oz": 1, "ml": 10, "l": 0.25, "lb": 0.25, "kg": 0.1,
    ]
    /// Ways a unit is written, to its one name.
    static let spellings: [String: String] = [
        "cups": "cup", "tablespoon": "tbsp", "tablespoons": "tbsp", "tbs": "tbsp", "teaspoon": "tsp", "teaspoons": "tsp",
        "ounce": "oz", "ounces": "oz", "gram": "g", "grams": "g", "gr": "g", "millilitre": "ml", "milliliter": "ml",
        "millilitres": "ml", "milliliters": "ml", "pound": "lb", "pounds": "lb", "lbs": "lb", "litre": "l", "liter": "l",
    ]

    /// The units of a food, its own servings first, grams last. A drink
    /// counts in pours.
    public static func units(of food: Food) -> [FoodUnit] {
        var out: [FoodUnit] = []
        func add(_ unit: FoodUnit) {
            guard unit.grams > 0, unit.name != "g", !out.contains(where: { $0.name == unit.name }) else { return }
            out.append(unit)
        }
        if food.drink != nil, let first = food.serving.first {
            add(FoodUnit(name: "drink", grams: first.grams, step: 1))
        }
        for serving in food.serving {
            guard let read = read(serving.label), read.count > 0 else { continue }
            let name = read.word.flatMap { sizes.contains($0) ? noun(food.name) ?? $0 : $0 } ?? noun(food.name) ?? "serving"
            let step = measures[name] ?? (read.count < 1 ? 0.5 : 1)
            add(FoodUnit(name: name, grams: FoodMath.round2(serving.grams / read.count), step: step))
        }
        return out + [.gram]
    }

    /// "1 large", "1/2 cup", "1 cup, chopped", "2 slices", "1.5 oz",
    /// "100 g": how many and of what (nil for a bare number).
    static func read(_ label: String) -> (count: Double, word: String?)? {
        var text = label.lowercased()
        if let cut = text.firstIndex(where: { $0 == "(" || $0 == "," }) { text = String(text[..<cut]) }
        var words = text.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        guard !words.isEmpty else { return nil }
        var count: Double?
        while let first = words.first, let n = number(first) {
            count = (count ?? 0) + n
            words.removeFirst()
        }
        guard let count else { return nil }
        guard var word = words.first else { return (count, nil) }
        if word == "fl", words.count > 1, words[1].hasPrefix("oz") { word = "fl oz" }
        if word == "extra", words.count > 1 { word = words[1] }
        return (count, unitName(word))
    }

    /// A unit word in its one spelling, singular.
    static func unitName(_ word: String) -> String {
        let w = word.trimmingCharacters(in: .punctuationCharacters)
        if let s = spellings[w] { return s }
        return singular(w)
    }

    static func singular(_ word: String) -> String {
        if word.hasSuffix("ies"), word.count > 4 { return String(word.dropLast(3)) + "y" }
        if word.hasSuffix("oes"), word.count > 4 { return String(word.dropLast(2)) }
        if word.hasSuffix("ches") || word.hasSuffix("shes") { return String(word.dropLast(2)) }
        if word.hasSuffix("s"), !word.hasSuffix("ss"), word.count > 3 { return String(word.dropLast()) }
        return word
    }

    /// What one of a food is called: "Egg, whole" is an egg, "Acme banana"
    /// a banana. Nil when the name gives no single word.
    static func noun(_ name: String) -> String? {
        let head = name.split(separator: ",").first.map(String.init) ?? name
        guard let last = head.lowercased().split(separator: " ").last else { return nil }
        let word = singular(String(last).trimmingCharacters(in: .punctuationCharacters))
        return word.isEmpty || sizes.contains(word) ? nil : word
    }

    /// "2", "0.5", "1/2", "½", "¼", "¾".
    static func number(_ word: String) -> Double? {
        switch word {
        case "½": return 0.5
        case "¼": return 0.25
        case "¾": return 0.75
        case "⅓": return 1.0 / 3
        case "⅔": return 2.0 / 3
        default: break
        }
        if let slash = word.firstIndex(of: "/") {
            guard let a = Double(word[..<slash]), let b = Double(word[word.index(after: slash)...]), b > 0 else { return nil }
            return a / b
        }
        guard let v = Double(word), v.isFinite, v >= 0 else { return nil }
        return v
    }

    // MARK: Amounts on the plate

    /// A plate line's amount: how many of which unit, and the units it
    /// can switch between. Nil for a quick line, which has no amount.
    public struct Amount: Equatable, Sendable {
        public var quantity: Double
        public var unit: FoodUnit
        public var units: [FoodUnit]
    }

    public static func amount(of item: PlateItem) -> Amount? {
        switch item.what {
        case .food(let food, let grams):
            let units = units(of: food)
            let unit = units.first { $0.name == item.unit } ?? units[0]
            return Amount(quantity: FoodMath.round2(grams / unit.grams), unit: unit, units: units)
        case .meal(_, let servings, _):
            return Amount(quantity: servings, unit: .serving, units: [.serving])
        case .quick:
            return nil
        }
    }

    /// One press of the stepper: up (`by` 1) or down (-1). It stops at
    /// one step; less than that is the remove button's.
    public static func step(_ item: PlateItem, by presses: Int, foods: [String: Food]) -> PlateItem {
        guard let amount = amount(of: item) else { return item }
        let step = amount.unit.step
        // To the nearest step first, so 0.3 cup goes to ¼ or ½.
        let snapped = (amount.quantity / step).rounded() * step
        var to = abs(snapped - amount.quantity) > 1e-9 && presses != 0
            ? (presses > 0 ? (amount.quantity / step).rounded(.up) : (amount.quantity / step).rounded(.down)) * step
            : snapped + Double(presses) * step
        to = max(step, FoodMath.round2(to))
        return set(item, quantity: to, foods: foods)
    }

    /// The same amount in another unit, to the nearest step of it.
    public static func switchUnit(_ item: PlateItem, to name: String) -> PlateItem {
        guard case .food(let food, let grams) = item.what, let unit = units(of: food).first(where: { $0.name == name }) else { return item }
        var out = item
        out.unit = unit.name
        let quantity = max(unit.step, ((grams / unit.grams) / unit.step).rounded() * unit.step)
        out.what = .food(food, grams: FoodMath.round2(quantity * unit.grams))
        return out
    }

    /// A plate line set to `quantity` of the unit it shows.
    public static func set(_ item: PlateItem, quantity: Double, foods: [String: Food]) -> PlateItem {
        guard quantity > 0, let amount = amount(of: item) else { return item }
        switch item.what {
        case .food(let food, _):
            var out = item
            out.unit = amount.unit.name
            out.what = .food(food, grams: FoodMath.round2(quantity * amount.unit.grams))
            return out
        case .meal(_, let servings, _):
            return servings > 0 ? Plate.scaled(item, by: quantity / servings, foods: foods) : item
        case .quick:
            return item
        }
    }

    /// An amount as it reads: "2", "½", "1¼", "0.3", "150".
    public static func format(_ quantity: Double) -> String {
        let whole = quantity.rounded(.down)
        let part = quantity - whole
        let glyphs: [(Double, String)] = [(0.25, "¼"), (0.5, "½"), (0.75, "¾")]
        if part < 1e-6 { return String(Int(whole)) }
        if let glyph = glyphs.first(where: { abs($0.0 - part) < 1e-6 }) {
            return whole == 0 ? glyph.1 : "\(Int(whole))\(glyph.1)"
        }
        return FoodFormat.num(quantity)
    }

    /// "2 eggs", "1½ cups", "150 g": a count over one takes an "s",
    /// an abbreviation never does.
    public static func label(_ quantity: Double, _ unit: FoodUnit) -> String {
        "\(format(quantity)) \(name(unit, quantity))"
    }

    static let abbreviations: Set<String> = ["g", "ml", "tbsp", "tsp", "oz", "fl oz", "lb", "kg", "l"]

    /// A unit's name for an amount of it: "egg", "eggs", "g".
    public static func name(_ unit: FoodUnit, _ quantity: Double) -> String {
        guard quantity > 1, !abbreviations.contains(unit.name) else { return unit.name }
        if unit.name.hasSuffix("s") || unit.name.hasSuffix("ch") || unit.name.hasSuffix("sh") { return unit.name + "es" }
        if unit.name.hasSuffix("y"), !"aeiou".contains(unit.name.dropLast().last ?? "a") { return unit.name.dropLast() + "ies" }
        return unit.name + "s"
    }
}
