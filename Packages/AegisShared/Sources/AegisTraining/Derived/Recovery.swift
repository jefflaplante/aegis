import Foundation

/// How recovered each muscle group is, estimated from the log and never
/// measured or stored. It is an exact port of the estimate behind the
/// server's Recovery tile (`internal/store/recovery.go` in reps), so both
/// show the same hours. It reads only the log on this device.
///
/// Each work set leaves a load on its exercise's muscles: 1 on the main
/// one, a half on the others, more the harder it was. A load fades by half
/// every so many hours, slower in the lower body, and loads add up. A
/// muscle is ready once what is left is no more than one hard set.
public struct MuscleRecovery: Equatable, Sendable {
    // These numbers change only together with reps, where
    // docs/recovery.md gives the source of each and a log of every change.
    // A change raises `model` in both.
    public static let model = 1
    static let secondaryShare = 0.5
    static let upperHalfLife = 14.0, lowerHalfLife = 21.0
    static let readyLoad = 1.0
    /// A set at this RPE counts as one, and each point moves it by a step.
    static let effortRPE = 8.0, effortStep = 0.125
    /// This little left is nearly ready.
    static let nearlyHours = 12.0
    static let week: TimeInterval = 7 * 86400
    static let weeksBefore = 4.0

    public struct Source: Equatable, Sendable {
        public let exerciseID: String
        public let sets: Double
    }

    public struct Muscle: Equatable, Sendable {
        public let group: String
        /// Until it is ready; 0 when it is.
        public let hoursLeft: Double
        public let readyAt: Date?
        /// How much of the time from its last set to ready has passed.
        public let percent: Int
        public let last: Date
        /// The sets of the last 7 days, half a set where it only helps,
        /// and the weekly average of the up to four weeks before. Nil: the
        /// log is not that old.
        public let weekSets: Double
        public let usualSets: Double?
        /// Where the week's sets came from, most first.
        public let from: [Source]

        public var isReady: Bool { hoursLeft == 0 }
        public var isNearly: Bool { hoursLeft > 0 && hoursLeft <= MuscleRecovery.nearlyHours }
        /// Rounded up, so nothing is called ready early.
        public var hours: String { "\(Int(hoursLeft.rounded(.up))) h" }
    }

    /// Every group trained in the last five weeks, least recovered first.
    public let muscles: [Muscle]
    /// Exercises logged in that time whose muscles are not known, by id:
    /// their sets count for nothing here.
    public let unknown: [String]

    public func muscle(_ group: String) -> Muscle? { muscles.first { $0.group == group } }

    public init(_ snapshot: TrainingSnapshot, now: Date) {
        let weekStart = now.addingTimeInterval(-Self.week), from = now.addingTimeInterval(-Self.week * (Self.weeksBefore + 1))
        var started: [String: Date] = [:]
        // Reading a date is slow and a log is long: what is years old is
        // told by its text, two days to spare for any time zone.
        let oldest = TrainingTime.string(from.addingTimeInterval(-2 * 86400))
        for session in snapshot.sessions where !session.deleted && session.startedAt > oldest {
            let at = session.started
            if at >= from, at <= now { started[session.id] = at }
        }
        struct Tally {
            var left = 0.0, last = Date.distantPast, week = 0.0, before = 0.0
            var from: [String: Double] = [:]
        }
        var shares: [String: [(group: String, share: Double)]] = [:]
        var tallies: [String: Tally] = [:], unknown = Set<String>(), first: Date?
        for set in snapshot.sets where set.kind != .warmup && !set.deleted {
            guard let start = started[set.sessionID], (set.reps ?? 0) > 0 || (set.seconds ?? 0) > 0 else { continue }
            // A device whose clock runs ahead has not trained tomorrow.
            let at = min(set.done ?? start, now)
            first = min(first ?? at, at)
            let worked = shares[set.exerciseID] ?? snapshot.exercise(set.exerciseID).map { Self.shares(of: $0, in: snapshot) } ?? []
            shares[set.exerciseID] = worked
            if worked.isEmpty { unknown.insert(set.exerciseID) }
            for (group, share) in worked {
                var tally = tallies[group] ?? Tally()
                tally.left += share * Self.effort(set) * exp2(-now.timeIntervalSince(at) / 3600 / Self.halfLife(group))
                tally.last = max(tally.last, at)
                if at < weekStart {
                    tally.before += share
                } else {
                    tally.week += share
                    tally.from[set.exerciseID, default: 0] += share
                }
                tallies[group] = tally
            }
        }
        // A log that began inside the four weeks is averaged over the weeks
        // it has, one begun counting whole.
        let older = first.map { weekStart.timeIntervalSince($0) } ?? 0, weeks = max(1, (older / Self.week).rounded(.up))
        muscles = tallies.map { group, tally in
            let left = Self.halfLife(group) * log2(tally.left / Self.readyLoad), waits = left > 1e-6
            let passed = now.timeIntervalSince(tally.last) / 3600
            return Muscle(
                group: group, hoursLeft: waits ? max(0.1, (left * 10).rounded() / 10) : 0,
                readyAt: waits ? now.addingTimeInterval(left * 3600) : nil, percent: waits ? Int(100 * passed / (passed + left)) : 100,
                last: tally.last, weekSets: tally.week, usualSets: older > 0 ? (tally.before / weeks * 10).rounded() / 10 : nil,
                from: tally.from.map { Source(exerciseID: $0.key, sets: $0.value) }
                    .sorted { $0.sets != $1.sets ? $0.sets > $1.sets : $0.exerciseID < $1.exerciseID })
        }
        .sorted { a, b in
            if a.hoursLeft != b.hoursLeft { return a.hoursLeft > b.hoursLeft }
            let (ra, rb) = (Self.order.firstIndex(of: a.group) ?? .max, Self.order.firstIndex(of: b.group) ?? .max)
            return ra != rb ? ra < rb : a.group < b.group
        }
        self.unknown = unknown.sorted()
    }

    /// The groups a routine is for that are not ready, least recovered
    /// first: the main one of each of its exercises. Nil when the log says
    /// nothing of any of them.
    public func heldUp(_ routine: Routine, in snapshot: TrainingSnapshot) -> [Muscle]? {
        let main = Set(routine.items.compactMap { item in
            snapshot.exercise(item.exerciseID).flatMap { Self.shares(of: $0, in: snapshot).first?.group }
        })
        let known = muscles.filter { main.contains($0.group) }
        return known.isEmpty ? nil : known.filter { !$0.isReady }
    }

    // MARK: The parts

    static func effort(_ set: SetRecord) -> Double {
        1 + ((set.rpe ?? (set.kind == .failure ? 10 : effortRPE)) - effortRPE) * effortStep
    }

    static func halfLife(_ group: String) -> Double { lowerBody.contains(group) ? lowerHalfLife : upperHalfLife }

    /// The groups an exercise works, the main one first. One that names
    /// none, as an imported one does, takes those of the standard movement
    /// its name means.
    static func shares(of exercise: Exercise, in snapshot: TrainingSnapshot) -> [(group: String, share: Double)] {
        func folded(_ names: [String]) -> [(group: String, share: Double)] {
            var out: [(group: String, share: Double)] = []
            for group in names.map(group) where !group.isEmpty && !out.contains(where: { $0.group == group }) {
                out.append((group, out.isEmpty ? 1 : secondaryShare))
            }
            return out
        }
        let own = folded(exercise.muscles)
        return own.isEmpty ? folded(standard(exercise.name, in: snapshot.catalog)?.exercise.muscles ?? []) : own
    }

    /// The entry of the same name, else the one whose name or alias has all
    /// its words in this one, the longest such first: "Bench Press
    /// (Barbell)" is Bench Press.
    static func standard(_ name: String, in catalog: [CatalogEntry]) -> CatalogEntry? {
        func words(_ text: String) -> [Substring] { text.lowercased().split { !$0.isLetter && !$0.isNumber } }
        let key = words(name).joined(), have = Set(words(name))
        if let same = catalog.first(where: { words($0.name).joined() == key }) { return same }
        var best: CatalogEntry?, most = 0
        for entry in catalog {
            for label in [entry.name] + entry.aliases {
                let label = words(label)
                if label.count > most, have.isSuperset(of: label) { (best, most) = (entry, label.count) }
            }
        }
        return best
    }

    /// A muscle's name, or one of the figure's areas, folded into its group.
    static func group(_ name: String) -> String {
        let name = name.lowercased().replacingOccurrences(of: "_", with: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return alias[name] ?? name
    }

    private static let order = [
        "neck", "traps", "shoulders", "chest", "back", "biceps", "triceps", "forearms", "core", "glutes", "quads", "hamstrings",
        "adductors", "calves",
    ]
    private static let lowerBody: Set = ["glutes", "quads", "hamstrings", "adductors", "calves", "legs", "hips"]
    private static let alias: [String: String] = {
        var out: [String: String] = [:]
        for (group, names) in [
            "chest": ["pecs", "pectorals", "upper chest", "lower chest"],
            "back": ["lats", "upper back", "lower back", "mid back", "middle back", "rhomboids", "erectors", "spinal erectors"],
            "shoulders": ["delts", "deltoids", "front delts", "side delts", "rear delts", "rotator cuff"],
            "traps": ["trapezius", "upper traps"], "biceps": ["bicep", "brachialis"], "triceps": ["tricep"],
            "forearms": ["forearm", "grip"], "core": ["abs", "abdominals", "obliques"], "quads": ["quadriceps", "quad"],
            "hamstrings": ["hams", "hamstring"], "glutes": ["glute", "gluteus", "abductors"], "adductors": ["adductor"],
            "calves": ["calf"], "legs": ["leg"],
        ] {
            for name in names { out[name] = group }
        }
        return out
    }()
}
