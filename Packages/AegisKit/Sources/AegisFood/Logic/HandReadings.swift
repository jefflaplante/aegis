import Foundation

/// A weight or a waist the owner typed in on this phone. Readings from
/// Apple Health go straight to fuel and are not kept here; these are, so
/// that one typed wrong can be changed or taken back.
public struct HandReading: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case weight, waist
    }

    public var id: String
    public var kind: Kind
    public var at: String
    /// Kilograms for a weight, centimetres for a waist.
    public var value: Double

    public init(id: String = FoodID.new(), kind: Kind, at: String, value: Double) {
        self.id = id
        self.kind = kind
        self.at = at
        self.value = value
    }

    /// What fuel takes: 20 to 400 kg, 30 to 300 cm.
    public static func allowed(_ kind: Kind) -> ClosedRange<Double> { kind == .weight ? 20...400 : 30...300 }

    /// How many the phone remembers, newest first.
    public static let kept = 120

    static let storeKey = "hand_readings"

    /// The reading as fuel takes it.
    var weight: WeightReading { WeightReading(id: id, at: at, kg: value, source: "manual") }
    var waist: WaistReading { WaistReading(id: id, at: at, cm: value) }

    static func load(_ store: FoodStore) -> [HandReading] {
        guard let text = (try? store.text(storeKey)).flatMap({ $0 }),
            let all = try? JSONDecoder().decode([HandReading].self, from: Data(text.utf8))
        else { return [] }
        return all
    }

    static func save(_ all: [HandReading], _ store: FoodStore) throws {
        let kept = Array(all.sorted { $0.at > $1.at }.prefix(Self.kept))
        try store.setText(storeKey, String(decoding: try JSONEncoder().encode(kept), as: UTF8.self))
    }
}

/// The Goal screen's figures, worked out on the phone from the phase, the
/// target and the trend fuel last gave.
public enum GoalMath {
    public struct Outlook: Equatable, Sendable {
        /// Trend change since the phase began, kg (negative is a loss).
        public var changedKg: Double?
        /// What is still to go to the goal, kg, as a positive figure.
        public var toGoKg: Double?
        /// Target energy against expenditure, kcal a day (negative is a deficit).
        public var balanceKcal: Double?
        /// When the goal is reached at the phase's rate. Nil with no goal,
        /// no rate or a goal behind the trend.
        public var goalDay: String?
        public var weeksToGo: Double?
    }

    public static func outlook(phase: Phase?, target: Target?, expenditure: ExpenditureNow?, today: String) -> Outlook {
        var out = Outlook()
        let trend = expenditure?.trendKg
        if let start = phase?.startTrendKg, let trend { out.changedKg = trend - start }
        if let goal = phase?.goalKg, let trend { out.toGoKg = abs(trend - goal) }
        if let avg = target?.avgKcal, let spend = expenditure?.kcal ?? target?.expenditure, spend > 0 { out.balanceKcal = avg - spend }
        if let phase, let goal = phase.goalKg, let trend, phase.ratePctWeek > 0, phase.kind == "cut" || phase.kind == "bulk" {
            let towards = phase.kind == "cut" ? trend - goal : goal - trend
            let weekly = phase.ratePctWeek / 100 * trend
            if towards > 0, weekly > 0 {
                let weeks = towards / weekly
                out.weeksToGo = weeks
                out.goalDay = FoodTime.addDays(today, Int((weeks * 7).rounded(.up)))
            }
        }
        return out
    }

    /// What a new phase would ask for a day, before fuel has worked its
    /// own figure out: energy from the expenditure and the rate, protein
    /// from the goal weight. Nil without an expenditure or a weight.
    public static func preview(
        kind: String, ratePctWeek: Double, trendKg: Double?, expenditure: Double?, proteinG: Double?
    ) -> (kcal: Double, proteinG: Double?)? {
        guard let expenditure, expenditure > 0, let trendKg, trendKg > 0 else { return nil }
        let daily = ratePctWeek / 100 * trendKg * FoodMath.kcalPerKg / 7
        switch kind {
        case "cut": return ((expenditure - daily).rounded(), proteinG)
        case "bulk": return ((expenditure + daily).rounded(), proteinG)
        default: return (expenditure.rounded(), proteinG)
        }
    }
}
