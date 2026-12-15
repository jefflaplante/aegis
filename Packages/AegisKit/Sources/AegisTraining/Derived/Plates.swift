import Foundation

/// What to put on each end of a barbell.
public struct PlateLoad: Equatable, Sendable {
    public var bar: Double
    public var unit: WeightUnit
    /// Each side, heaviest first.
    public var perSide: [Double]
    /// What the plates cannot make up, in total (both sides).
    public var remainder: Double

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
        case .kg: return [25, 20, 15, 10, 5, 2.5, 1.25]
        }
    }

    /// The plates for `total` on a bar of `bar`, largest first. Nil when
    /// the total is less than the bar.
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
