import Foundation

/// A whole plate typed as one line: "2 eggs, toast, half an avocado,
/// latte". Each part is read on this phone into an amount and one of the
/// owner's foods or meals; nothing is sent anywhere to read it.
public enum LineReader {
    public struct Part: Equatable, Identifiable, Sendable {
        public var id: Int
        /// The part as typed, trimmed.
        public var text: String
        /// What was asked for once the amount is taken off: "avocado".
        public var words: String
        /// What it goes on the plate as; nil when none of the owner's
        /// foods or meals is it.
        public var item: PlateItem?
        public var name: String?

        public var known: Bool { item != nil }
    }

    static let numbers: [String: Double] = [
        "a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
        "ten": 10, "half": 0.5, "quarter": 0.25, "couple": 2, "few": 3,
    ]
    static let fillers: Set<String> = ["of", "the", "some", "with", "my", "a", "an", "and", "x", "fresh", "usual"]

    /// Whether a line is a plate to read rather than a search: it has a
    /// comma, or it starts with an amount ("2 eggs", "half an avocado").
    public static func isLine(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !t.isEmpty else { return false }
        if t.contains(",") || t.contains(" + ") || t.contains(";") { return true }
        let words = t.split(separator: " ").map(String.init)
        guard words.count >= 2, let first = words.first else { return false }
        if FoodUnits.number(first) != nil { return true }
        // "a"/"an" alone starts too many names; with a unit or "half" it is an amount.
        if first == "a" || first == "an" { return words.count >= 3 && (words[1] == "half" || words[1] == "quarter" || isUnitWord(words[1])) }
        return ["one", "two", "three", "four", "five", "six", "half", "couple"].contains(first)
    }

    static func isUnitWord(_ word: String) -> Bool {
        let w = FoodUnits.unitName(word)
        return FoodUnits.measures[w] != nil || w == "g" || ["slice", "tub", "scoop", "serving", "piece", "bowl", "glass", "handful"].contains(w)
    }

    /// The parts of a line, each read against the snapshot's foods and
    /// meals.
    public static func read(_ line: String, in snapshot: FoodSnapshot, hour: Int) -> [Part] {
        read(line, in: snapshot, usage: FoodPicks.usage(snapshot, hour: hour))
    }

    static func read(_ line: String, in snapshot: FoodSnapshot, usage: [String: FoodPicks.Usage]) -> [Part] {
        split(line).enumerated().map { index, text in read(text, id: index, snapshot: snapshot, usage: usage) }
    }

    static func split(_ line: String) -> [String] {
        var text = line
        for separator in [" and ", " & ", " + ", ";"] { text = text.replacingOccurrences(of: separator, with: ",") }
        return text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    static func read(_ text: String, id: Int, snapshot: FoodSnapshot, usage: [String: FoodPicks.Usage]) -> Part {
        var words = text.lowercased().split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        // The amount: numbers ("1 1/2", "2", "½"), number words, "half a".
        var quantity: Double?
        while let first = words.first {
            if let n = FoodUnits.number(first) {
                quantity = (quantity ?? 0) + n
            } else if first == "a" || first == "an", quantity == nil || quantity == 0.5 || quantity == 0.25 {
                quantity = quantity ?? 1
            } else if let n = numbers[first] {
                // "half" after "a" is a half, not one and a half.
                quantity = n < 1 ? (quantity == 1 ? n : (quantity ?? 0) + n) : (quantity ?? 0) + n
            } else if first == "of", quantity != nil {
            } else {
                break
            }
            words.removeFirst()
        }
        // "2x eggs", "3 eggs": a number glued to x.
        if quantity == nil, let first = words.first, first.hasSuffix("x"), let n = FoodUnits.number(String(first.dropLast())) {
            quantity = n
            words.removeFirst()
        }
        // A unit word next: "cup of", "slices", "g".
        var unitWord: String?
        if let first = words.first {
            var word = first
            var number: Double?
            // "150g": the figure and the unit in one word.
            if let digits = first.firstIndex(where: { $0.isLetter }), digits != first.startIndex,
                let n = FoodUnits.number(String(first[..<digits]))
            {
                number = n
                word = String(first[digits...])
            }
            if isUnitWord(word) || number != nil {
                unitWord = FoodUnits.unitName(word)
                if let number { quantity = number }
                words.removeFirst()
                if words.first == "of" { words.removeFirst() }
            }
        }
        let asked = words.filter { !fillers.contains($0) }
        let phrase = words.joined(separator: " ")
        guard !asked.isEmpty, let match = best(asked, snapshot: snapshot, usage: usage) else {
            return Part(id: id, text: text, words: phrase, item: nil, name: nil)
        }
        var pick: FoodPick
        switch match {
        case .food(let food): pick = FoodPicks.pick(food: food, usage: usage[food.id])
        case .meal(let meal): pick = FoodPicks.pick(meal: meal, usage: usage[meal.id], foods: snapshot.foods)
        }
        var item = pick.item
        if let quantity, quantity > 0 {
            if case .food(let food, _) = item.what {
                let units = FoodUnits.units(of: food)
                // The unit typed, if the food has it; else the noun it was
                // asked by ("2 eggs" is two eggs); else its first unit.
                let unit = unitWord.flatMap { w in units.first { $0.name == w } }
                    ?? units.first { u in asked.contains { FoodUnits.singular($0) == u.name } }
                    ?? units.first { $0.name != "g" } ?? .gram
                item.unit = unit.name
                item.what = .food(food, grams: FoodMath.round2(quantity * unit.grams))
            } else {
                item = FoodUnits.set(item, quantity: quantity, foods: snapshot.foods)
            }
        }
        return Part(id: id, text: text, words: phrase, item: item, name: pick.name)
    }

    enum Match {
        case food(Food)
        case meal(Meal)
    }

    /// The food or meal whose name has every word asked (as a word or the
    /// start of one, singular or not); the most used wins a tie. A meal
    /// must be named by more than half its words: "banana" is a part of
    /// Shake and banana, not that meal.
    static func best(_ asked: [String], snapshot: FoodSnapshot, usage: [String: FoodPicks.Usage]) -> Match? {
        func nameWords(_ name: String) -> [String] {
            name.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map { FoodUnits.singular(String($0)) }
        }
        func fits(_ name: String) -> Bool {
            let have = nameWords(name)
            return asked.allSatisfy { word in
                let w = FoodUnits.singular(word)
                return have.contains { $0 == w || ($0.hasPrefix(w) && w.count >= 3) }
            }
        }
        // The one named by what was asked ("eggs": Acme eggs, not Egg and
        // toast), then the one most of whose name was asked, then the most used.
        let singulars = Set(asked.map(FoodUnits.singular))
        func rank(_ name: String, uses: Int) -> (Int, Double, Int) {
            let named = FoodUnits.noun(name).map { singulars.contains($0) } ?? false
            let words = nameWords(name).filter { !fillers.contains($0) }
            return (named ? 1 : 0, Double(asked.count) / Double(max(1, words.count)), uses)
        }
        var found: [(match: Match, rank: (Int, Double, Int), name: String)] = []
        func namesMeal(_ name: String) -> Bool {
            let words = nameWords(name).filter { !fillers.contains($0) }
            return Double(asked.count) / Double(max(1, words.count)) > 0.5
        }
        for meal in snapshot.meals where !(meal.archived ?? false) && fits(meal.name) && namesMeal(meal.name) {
            found.append((.meal(meal), rank(meal.name, uses: usage[meal.id]?.uses ?? 0), meal.name))
        }
        for food in snapshot.foods.values where !(food.archived ?? false) && fits(food.name) {
            found.append((.food(food), rank(food.name, uses: usage[food.id]?.uses ?? 0), food.name))
        }
        return found.sorted { ($0.rank.0, $0.rank.1, $0.rank.2, $1.name) > ($1.rank.0, $1.rank.1, $1.rank.2, $0.name) }.first?.match
    }
}
