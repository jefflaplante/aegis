import Foundation

/// Another exercise for the same muscles, for when the one in hand is
/// busy: what it is and the weight it would start at.
public struct Alternative: Equatable, Identifiable, Sendable {
    /// The owner's exercise, or a standard movement they would take.
    public var exercise: Exercise
    /// True: a standard movement, not one of the owner's yet.
    public var fromCatalog: Bool
    /// The weight to start at, in `unit`. Nil: nothing to go on.
    public var weight: Double?
    public var unit: WeightUnit
    /// True: worked out from another exercise ("est."); false: the
    /// owner's own last weight for it.
    public var estimated: Bool

    public var id: String { exercise.id }

    /// "est. 70 lb", "last 70 lb", "bodyweight".
    public var weightLine: String {
        guard let weight, weight > 0 else { return exercise.equipment == .bodyweight ? "bodyweight" : "pick a weight" }
        return "\(estimated ? "est." : "last") \(Fmt.weight(weight, unit))"
    }
}

/// Changing today's plan from the [+] sheet: alternatives for an exercise
/// that is busy, and a typed line of exercises with numbers.
public enum PlanChange {
    /// How heavy one kind of equipment is against a barbell for the same
    /// movement: a dumbbell is per hand. Rough, and labelled so.
    public static func ratio(_ equipment: Equipment) -> Double? {
        switch equipment {
        case .barbell: return 1
        case .dumbbell: return 0.4
        case .machine: return 0.85
        case .cable: return 0.85
        case .bodyweight, .other: return nil
        }
    }

    /// `weight` on `from` equipment, as a start on `to` equipment, rounded
    /// to `step`. Nil when either has no ratio.
    public static func estimate(_ weight: Double, from: Equipment, to: Equipment, step: Double) -> Double? {
        guard weight > 0, let a = ratio(from), let b = ratio(to) else { return nil }
        let raw = weight * b / a
        let rounded = Weights.round(raw, to: step)
        return rounded > 0 ? rounded : step
    }

    /// The main muscle of an exercise: its first. Without one, a few names
    /// are read for it.
    public static func mainMuscle(_ exercise: Exercise) -> String? {
        if let first = exercise.muscles.first, !first.isEmpty { return first.lowercased() }
        let name = exercise.name.lowercased()
        let table: [(String, String)] = [
            ("bench", "chest"), ("fly", "chest"), ("push", "chest"), ("dip", "chest"),
            ("squat", "quads"), ("leg press", "quads"), ("lunge", "quads"), ("extension", "quads"),
            ("deadlift", "hamstrings"), ("curl", "biceps"), ("row", "back"), ("pull", "back"),
            ("press", "shoulders"), ("raise", "shoulders"), ("pushdown", "triceps"), ("triceps", "triceps"),
            ("plank", "core"), ("calf", "calves"),
        ]
        return table.first { name.contains($0.0) }?.1
    }

    /// Up to `limit` exercises for the same main muscle on other
    /// equipment: the owner's own first, then standard movements. Each
    /// with a start weight: the owner's last for it, else the weight of
    /// `exercise` last time scaled by the equipment.
    public static func alternatives(
        for exercise: Exercise, weight: Double, unit: WeightUnit, in snapshot: TrainingSnapshot,
        excluding: Set<String> = [], limit: Int = 3
    ) -> [Alternative] {
        guard let muscle = mainMuscle(exercise) else { return [] }
        let names = Set(snapshot.exercises.map { ExerciseSearch.nameKey($0.name) })
        func fits(_ other: Exercise) -> Bool {
            other.id != exercise.id && !excluding.contains(other.id) && !other.archived && other.kind != .timed
                && other.equipment != exercise.equipment && mainMuscle(other) == muscle
        }
        let mine = snapshot.exercises.filter(fits).map { ($0, false) }
        let catalog = snapshot.catalog.map(\.exercise)
            .filter { fits($0) && !names.contains(ExerciseSearch.nameKey($0.name)) && snapshot.exercise($0.id) == nil }
            .map { ($0, true) }
        // The same movement on other equipment first ("Bench Press" →
        // "Dumbbell Bench Press" before "Cable Fly"): the estimate means
        // most there. The sort is stable, so the owner's own stay first.
        let words = Set(exercise.name.lowercased().split(separator: " "))
        let shared = { (other: Exercise) in Set(other.name.lowercased().split(separator: " ")).intersection(words).count }
        let ranked = (mine + catalog).enumerated()
            .sorted { (shared($0.element.0), -$0.offset) > (shared($1.element.0), -$1.offset) }
            .map(\.element)
        var out: [Alternative] = []
        var kinds: Set<Equipment> = []
        // One of each kind of equipment first, so the choice is a real one.
        for pass in 0..<2 {
            for (other, fromCatalog) in ranked where out.count < limit && !out.contains(where: { $0.id == other.id }) {
                if pass == 0, kinds.contains(other.equipment) { continue }
                kinds.insert(other.equipment)
                // Another movement altogether (a fly for a press): no
                // estimate, as the figure would mean nothing.
                let base = shared(other) > 0 ? weight : 0
                out.append(alternative(other, fromCatalog: fromCatalog, base: exercise, weight: base, unit: unit, in: snapshot))
            }
        }
        return out
    }

    static func alternative(
        _ other: Exercise, fromCatalog: Bool, base: Exercise, weight: Double, unit: WeightUnit, in snapshot: TrainingSnapshot
    ) -> Alternative {
        let own = Programme.lastSets(exerciseID: other.id, in: snapshot).filter { $0.kind != .warmup }
        if let top = own.compactMap(\.weight).max(), top > 0 {
            return Alternative(exercise: other, fromCatalog: fromCatalog, weight: top, unit: own.first?.unit ?? unit, estimated: false)
        }
        let start = estimate(weight, from: base.equipment, to: other.equipment, step: other.step(in: unit))
        return Alternative(exercise: other, fromCatalog: fromCatalog, weight: start, unit: unit, estimated: true)
    }

    // MARK: A typed line

    /// One exercise of a typed line: "dips 3x10", "curl 3x12 30".
    public struct Row: Equatable, Sendable {
        public var name: String
        public var sets: Int
        public var reps: Int
        public var weight: Double?

        public init(name: String, sets: Int, reps: Int, weight: Double? = nil) {
            self.name = name
            self.sets = sets
            self.reps = reps
            self.weight = weight
        }

        /// "3×10 · 30".
        public var figures: String {
            "\(sets)×\(reps)" + (weight.map { " · \(Fmt.number($0))" } ?? "")
        }
    }

    /// The rows of a line of exercises with numbers, comma or semicolon
    /// separated: a name, then sets × reps ("3x10", "3×10", "3 x 10"),
    /// then a weight if one is given. Empty when any part has no numbers:
    /// the line is then a search, not a plan.
    public static func parse(_ line: String) -> [Row] {
        let parts = line.split { $0 == "," || $0 == ";" || $0 == "\n" }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !parts.isEmpty else { return [] }
        var rows: [Row] = []
        for part in parts {
            guard let row = parseOne(part) else { return [] }
            rows.append(row)
        }
        return rows
    }

    private static func parseOne(_ text: String) -> Row? {
        // "3 x 10" and "3×10" alike: the sign between two numbers.
        let normal = text.replacingOccurrences(of: "×", with: "x").replacingOccurrences(of: "*", with: "x")
        let pattern = #"^(.*?[A-Za-z].*?)\s+(\d+)\s*[xX]\s*(\d+)(?:\s*(?:@\s*)?(\d+(?:\.\d+)?)\s*(?:lb|lbs|kg)?)?\s*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: normal, range: NSRange(normal.startIndex..., in: normal)),
              let nameRange = Range(match.range(at: 1), in: normal),
              let setsRange = Range(match.range(at: 2), in: normal),
              let repsRange = Range(match.range(at: 3), in: normal),
              let sets = Int(normal[setsRange]), let reps = Int(normal[repsRange]),
              (1...20).contains(sets), (1...100).contains(reps)
        else { return nil }
        var weight: Double?
        if let range = Range(match.range(at: 4), in: normal) { weight = Double(normal[range]) }
        let name = normal[nameRange].trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }
        return Row(name: name, sets: sets, reps: reps, weight: weight)
    }

    /// The exercise a typed name means: the owner's own first (by the
    /// same search the picker uses), then a standard movement. Nil: none.
    public static func resolve(_ name: String, in snapshot: TrainingSnapshot, now: Date) -> (exercise: Exercise, fromCatalog: Bool)? {
        let key = ExerciseSearch.nameKey(name)
        // "dips" is "Dip": a plural is the same exercise.
        let keys = key.hasSuffix("s") ? [key, String(key.dropLast())] : [key]
        if let exact = snapshot.exercises.first(where: { !$0.archived && keys.contains(ExerciseSearch.nameKey($0.name)) }) {
            return (exact, false)
        }
        if let entry = snapshot.catalog.first(where: { keys.contains(ExerciseSearch.nameKey($0.name)) }) {
            return (snapshot.exercise(entry.id) ?? entry.adopted, snapshot.exercise(entry.id) == nil)
        }
        for query in [name, keys.last ?? name] {
            if let mine = ExerciseSearch.owned(query, in: snapshot, archived: false, now: now).first { return (mine, false) }
            if let entry = ExerciseSearch.standard(query, in: snapshot).first { return (entry.adopted, true) }
        }
        return nil
    }
}
