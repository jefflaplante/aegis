import Foundation

/// What to put on each end of a barbell.
public struct PlateLoad: Equatable, Sendable {
    public var bar: Double
    public var unit: WeightUnit
    /// Each side, heaviest first.
    public var perSide: [Double]
    /// What the plates cannot make up, in total (both sides).
    public var remainder: Double

    /// The plates on one side, added up.
    public var side: Double { perSide.reduce(0, +) }

    /// What the bar weighs as loaded: the asked total less what the
    /// plates could not make.
    public var loaded: Double { bar + 2 * side }

    /// The plates made the total exactly.
    public var isExact: Bool { remainder < 0.001 }

    /// "45 bar + 45, 25, 2.5 per side".
    public var line: String {
        var text = "\(Fmt.number(bar)) bar"
        if perSide.isEmpty {
            text += " only"
        } else {
            text += " + " + Self.grouped(perSide) + " per side"
        }
        if remainder > 0.001 { text += " (\(Fmt.number(remainder)) \(unit.rawValue) short)" }
        return text
    }

    /// "45 · 10 · 10 · 2.5 a side", or "the bar alone".
    public var sideLine: String {
        perSide.isEmpty ? "the bar alone" : perSide.map(Fmt.number).joined(separator: " · ") + " a side"
    }

    /// Each plate with how many go on a side, heaviest first.
    public var counts: [(plate: Double, count: Int)] {
        var out: [(plate: Double, count: Int)] = []
        for plate in perSide {
            if let last = out.last, last.plate == plate {
                out[out.count - 1].count += 1
            } else {
                out.append((plate, 1))
            }
        }
        return out
    }

    /// "185 = 45 bar + 2 × 70".
    public var maths: String {
        guard !perSide.isEmpty else { return "\(Fmt.number(loaded)) = the \(Fmt.number(bar)) bar alone" }
        return "\(Fmt.number(loaded)) = \(Fmt.number(bar)) bar + 2 × \(Fmt.number(side))"
    }

    /// Said when the plates cannot make the weight asked for.
    public func inexact(asked: Double) -> String? {
        guard !isExact else { return nil }
        return "The plates can't make \(Fmt.number(asked)) \(unit.rawValue) exactly: this loads \(Fmt.number(loaded))."
    }

    /// What changes from the plates of the set before: "add 2.5 lb a side
    /// vs the last set (180)", "same plates as the last set".
    public func change(from before: PlateLoad, total: Double) -> String {
        let delta = side - before.side
        if abs(delta) < 0.001, bar == before.bar { return "same plates as the last set" }
        let amount = "\(Fmt.number(abs(delta))) \(unit.rawValue) a side"
        let verb = delta > 0 ? "add" : "take off"
        if abs(delta) < 0.001 { return "same plates, other bar, as the last set (\(Fmt.number(total)))" }
        return "\(verb) \(amount) vs the last set (\(Fmt.number(total)))"
    }

    /// "45 x 2, 10" for 45, 45, 10.
    static func grouped(_ plates: [Double]) -> String {
        var parts: [String] = []
        var index = 0
        while index < plates.count {
            var count = 1
            while index + count < plates.count, plates[index + count] == plates[index] { count += 1 }
            parts.append(count > 1 ? "\(Fmt.number(plates[index])) x \(count)" : Fmt.number(plates[index]))
            index += count
        }
        return parts.joined(separator: ", ")
    }
}

public enum Plates {
    /// The plates a gym has, heaviest first.
    public static func available(_ unit: WeightUnit) -> [Double] {
        switch unit {
        case .lb: return [45, 35, 25, 10, 5, 2.5]
        case .kg: return [20, 15, 10, 5, 2.5, 1.25]
        }
    }

    /// The bars to choose from, in `unit`: Olympic, women's, technique.
    public static func bars(_ unit: WeightUnit) -> [(name: String, weight: Double)] {
        switch unit {
        case .lb: return [("Olympic", 45), ("Women's", 35), ("Technique", 15)]
        case .kg: return [("Olympic", 20), ("Women's", 15), ("Technique", 7)]
        }
    }

    /// The plates for `total` on a bar of `bar`, largest first, each as
    /// many times as fits (greedy). Nil when the total is less than the
    /// bar. What cannot be made is `remainder`.
    public static func load(total: Double, bar: Double, unit: WeightUnit) -> PlateLoad? {
        guard total >= bar - 0.001, bar >= 0 else { return nil }
        var side = (total - bar) / 2
        var plates: [Double] = []
        for plate in available(unit) {
            while side >= plate - 0.0001 {
                plates.append(plate)
                side -= plate
            }
        }
        return PlateLoad(bar: bar, unit: unit, perSide: plates, remainder: max(0, side * 2))
    }
}
