import Foundation

/// A prefill raised over last time's because every rep was got: a step of
/// weight, or for a dumbbell exercise with a rep range, one more rep.
public struct Raise: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case weight, reps
    }

    public var kind: Kind
    /// Weight in `unit`, or reps.
    public var amount: Double
    public var unit: WeightUnit
    /// The working weight last time, in `unit`.
    public var from: Double
    /// The reps last time (the fewest of the work sets).
    public var fromReps: Int

    public init(kind: Kind, amount: Double, unit: WeightUnit, from: Double, fromReps: Int) {
        self.kind = kind
        self.amount = amount
        self.unit = unit
        self.from = from
        self.fromReps = fromReps
    }

    /// "+5 lb", "+1 rep".
    public var badge: String {
        switch kind {
        case .weight: return "+\(Fmt.number(amount)) \(unit.rawValue)"
        case .reps: return amount == 1 ? "+1 rep" : "+\(Int(amount)) reps"
        }
    }

    /// The line on the exercise card until its first set is logged.
    public var line: String {
        switch kind {
        case .weight: return "Raised \(badge) from \(Fmt.number(from)): you got every rep last time."
        case .reps: return "\(badge) at \(Fmt.number(from)): you got \(fromReps) on every set last time."
        }
    }
}

/// Raising the weights: worked out on the phone from what was logged last
/// time, the same way every time, and never by asking anyone. It changes
/// only what a set starts out as; the routine itself is left alone.
public enum Progression {
    /// The line under today's routine when anything was raised.
    public static let explainer = "Weights raised where you got every rep last time."

    /// What to add to an exercise's work sets, from its last session.
    ///
    /// Every work set of that session must have got its target:
    /// - a fixed target ("5"): at least that many reps, then one step of
    ///   weight;
    /// - a range ("8-12") on a dumbbell exercise: every set as many reps
    ///   as the first, then one rep more, up to the top of the range; at
    ///   the top, one step of weight, back to the bottom of the range;
    /// - a range on anything else: the top of the range on every set,
    ///   then one step of weight.
    ///
    /// Nil when anything is unsure: a timed or unloaded exercise, a
    /// routine that names its own weight (fixed, or a share of the
    /// maximum), no work sets last time, or mixed units.
    public static func raise(targets: [SetTarget], exercise: Exercise, last: [SetRecord]) -> Raise? {
        guard exercise.kind != .timed else { return nil }
        let work = targets.filter { $0.kind == .work }
        guard let target = work.first, work.allSatisfy({ $0.weightRule == .last }) else { return nil }
        let done = last.filter { $0.kind == .work }
        guard let first = done.first, let weight = first.weight, weight > 0,
              done.allSatisfy({ $0.unit == first.unit && ($0.weight ?? 0) > 0 }) else { return nil }
        let reps = done.map { $0.reps ?? 0 }
        guard let fewest = reps.min() else { return nil }
        let unit = first.unit
        let step = exercise.step(in: unit)
        let top = done.compactMap(\.weight).max() ?? weight

        if let fixed = target.reps {
            guard fewest >= fixed else { return nil }
            return Raise(kind: .weight, amount: step, unit: unit, from: top, fromReps: fewest)
        }
        guard let low = target.repsMin, let high = target.repsMax, low <= high else { return nil }
        if exercise.equipment == .dumbbell {
            // Every set as many reps as the first was aimed at.
            let aim = reps[0]
            guard aim >= low, fewest >= aim else { return nil }
            if fewest >= high { return Raise(kind: .weight, amount: step, unit: unit, from: top, fromReps: fewest) }
            return Raise(kind: .reps, amount: 1, unit: unit, from: top, fromReps: fewest)
        }
        guard fewest >= high else { return nil }
        return Raise(kind: .weight, amount: step, unit: unit, from: top, fromReps: fewest)
    }

    /// The raise put on an item's prefilled sets: its work sets only.
    static func apply(_ raise: Raise, to sets: inout [PlanSet], targets: [SetTarget]) {
        let low = targets.first { $0.kind == .work }?.repsMin
        let high = targets.first { $0.kind == .work }?.repsMax
        for index in sets.indices where sets[index].kind == .work {
            switch raise.kind {
            case .weight:
                sets[index].weight = Weights.convert(raise.from, from: raise.unit, to: sets[index].unit) + raise.amount
                if let low, high != nil { sets[index].reps = low }
            case .reps:
                sets[index].weight = Weights.convert(raise.from, from: raise.unit, to: sets[index].unit)
                sets[index].reps = min(raise.fromReps + Int(raise.amount), high ?? Int.max)
            }
        }
    }
}
