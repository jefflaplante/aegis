import Foundation

/// The kinds of personal record kept per exercise.
public enum PRKind: String, Equatable, Sendable {
    /// The heaviest weight lifted for at least one rep.
    case weight
    /// The best estimated one-rep maximum (work sets of ten reps or fewer).
    case oneRM
    /// The most reps at one weight.
    case reps
    /// The largest volume in one session.
    case volume

    public var label: String {
        switch self {
        case .weight: return "Heaviest"
        case .oneRM: return "Est 1RM"
        case .reps: return "Most reps"
        case .volume: return "Session volume"
        }
    }
}

/// A record as it stands, or the moment one was beaten.
public struct PR: Equatable, Identifiable, Sendable {
    public var exerciseID: String
    public var sessionID: String
    public var kind: PRKind
    /// The figure, in `unit`: a weight, an estimated maximum, or a volume.
    /// For `.reps`, the weight the reps were done at.
    public var value: Double
    public var unit: WeightUnit
    /// The reps of the set (not for `.volume`).
    public var reps: Int?
    public var at: Date

    public var id: String { "\(exerciseID)/\(sessionID)/\(kind.rawValue)/\(value)" }

    /// "190 lb x 5", "est 221.7 lb", "8 reps at 185 lb", "4,250 lb".
    public var text: String {
        switch kind {
        case .weight: return "\(Fmt.weight(value, unit)) x \(reps ?? 1)"
        case .oneRM: return "est \(Fmt.weight((value * 10).rounded() / 10, unit))"
        case .reps: return "\(reps ?? 0) reps at \(Fmt.weight(value, unit))"
        case .volume: return Fmt.volume(value * unit.kilograms, in: unit)
        }
    }
}

/// One exercise's records.
public struct ExerciseRecords: Equatable, Sendable {
    public var heaviest: PR?
    public var best1RM: PR?
    /// The most reps at each weight, heaviest first.
    public var repsAtWeight: [PR] = []
    public var volume: PR?

    public var isEmpty: Bool { heaviest == nil && best1RM == nil && repsAtWeight.isEmpty && volume == nil }
}

/// A point of the estimated one-rep maximum over time: a session's best.
public struct OneRMPoint: Equatable, Identifiable, Sendable {
    public var sessionID: String
    public var at: Date
    public var value: Double
    public var unit: WeightUnit
    public var id: String { sessionID }
}

/// Records, worked out from the sets that count (done, not removed). A set
/// that is corrected or removed changes them the next time they are read:
/// nothing is stored.
public enum Records {
    /// Sets that can hold a weight record: not warm-ups, with a weight and
    /// at least one rep.
    private static func eligible(_ set: SetRecord) -> Bool {
        set.counts && set.kind != .warmup && (set.weight ?? 0) > 0 && (set.reps ?? 0) >= 1
    }

    /// Only work sets of ten reps or fewer say anything about a maximum.
    private static func eligibleFor1RM(_ set: SetRecord) -> Bool {
        eligible(set) && set.kind == .work && (set.reps ?? 0) <= 10
    }

    /// What one session holds of an exercise, as candidate records.
    struct SessionBest {
        var sessionID: String
        var at: Date
        var heaviest: SetRecord?
        var best1RM: SetRecord?
        var reps: [Int: SetRecord] = [:]
        var volumeKg: Double = 0
        var volumeUnit: WeightUnit = .lb
    }

    /// Grams, so that 100 kg and 220.46 lb are one weight and 185 lb is
    /// not 185.5 lb.
    private static func key(_ set: SetRecord) -> Int { Int((set.weightKg * 1000).rounded()) }

    private static func oneRMKg(_ set: SetRecord) -> Double {
        Weights.estimated1RM(weight: set.weightKg, reps: set.reps ?? 0)
    }

    private static func bests(exerciseID: String, in snapshot: TrainingSnapshot) -> [SessionBest] {
        snapshot.index.bests(exerciseID) { makeBests(exerciseID: exerciseID, in: snapshot) }
    }

    private static func makeBests(exerciseID: String, in snapshot: TrainingSnapshot) -> [SessionBest] {
        var bySession: [String: [SetRecord]] = [:]
        for set in snapshot.index.sets(ofExercise: exerciseID, snapshot) where eligible(set) {
            bySession[set.sessionID, default: []].append(set)
        }
        var result: [SessionBest] = []
        for (sessionID, sets) in bySession {
            guard let session = snapshot.session(sessionID) else { continue }
            var best = SessionBest(sessionID: sessionID, at: session.started)
            for set in TrainingSnapshot.ordered(sets) {
                if best.heaviest.map({ set.weightKg > $0.weightKg + 1e-9 }) ?? true { best.heaviest = set }
                if eligibleFor1RM(set), best.best1RM.map({ oneRMKg(set) > oneRMKg($0) + 1e-9 }) ?? true { best.best1RM = set }
                let k = key(set)
                if best.reps[k].map({ (set.reps ?? 0) > ($0.reps ?? 0) }) ?? true { best.reps[k] = set }
                best.volumeKg += set.weightKg * Double(set.reps ?? 0)
                best.volumeUnit = set.unit
            }
            result.append(best)
        }
        // Two sessions begun in the same second keep one order.
        return result.sorted { ($0.at, $0.sessionID) < ($1.at, $1.sessionID) }
    }

    private static func pr(_ kind: PRKind, _ set: SetRecord, _ best: SessionBest) -> PR {
        let value: Double
        switch kind {
        case .oneRM: value = Weights.estimated1RM(weight: set.weight ?? 0, reps: set.reps ?? 0)
        default: value = set.weight ?? 0
        }
        return PR(
            exerciseID: set.exerciseID, sessionID: best.sessionID, kind: kind, value: value, unit: set.unit,
            reps: set.reps, at: set.done ?? best.at)
    }

    private static func volumePR(_ exerciseID: String, _ best: SessionBest) -> PR {
        PR(
            exerciseID: exerciseID, sessionID: best.sessionID, kind: .volume,
            value: best.volumeKg / best.volumeUnit.kilograms, unit: best.volumeUnit, reps: nil, at: best.at)
    }

    /// The records as they stand.
    public static func records(exerciseID: String, in snapshot: TrainingSnapshot) -> ExerciseRecords {
        history(exerciseID: exerciseID, in: snapshot).records
    }

    /// Every time a record was beaten, oldest first. The first session of
    /// an exercise sets the marks and beats nothing.
    public static func events(exerciseID: String, in snapshot: TrainingSnapshot) -> [PR] {
        history(exerciseID: exerciseID, in: snapshot).events
    }

    typealias History = (records: ExerciseRecords, events: [PR])

    private static func history(exerciseID: String, in snapshot: TrainingSnapshot) -> History {
        snapshot.index.history(exerciseID) { makeHistory(exerciseID: exerciseID, in: snapshot) }
    }

    private static func makeHistory(exerciseID: String, in snapshot: TrainingSnapshot) -> History {
        var records = ExerciseRecords()
        var events: [PR] = []
        var heaviestKg = 0.0
        var oneRM = 0.0
        var reps: [Int: PR] = [:]
        var volumeKg = 0.0
        var first = true
        for best in bests(exerciseID: exerciseID, in: snapshot) {
            if let set = best.heaviest, set.weightKg > heaviestKg + 1e-9 {
                let pr = pr(.weight, set, best)
                if !first { events.append(pr) }
                records.heaviest = pr
                heaviestKg = set.weightKg
            }
            if let set = best.best1RM, oneRMKg(set) > oneRM + 1e-9 {
                let pr = pr(.oneRM, set, best)
                if !first { events.append(pr) }
                records.best1RM = pr
                oneRM = oneRMKg(set)
            }
            for (k, set) in best.reps.sorted(by: { $0.key > $1.key }) {
                let pr = pr(.reps, set, best)
                if let before = reps[k] {
                    guard (set.reps ?? 0) > (before.reps ?? 0) else { continue }
                    events.append(pr)
                }
                reps[k] = pr
            }
            if best.volumeKg > volumeKg + 1e-9 {
                let pr = volumePR(exerciseID, best)
                if !first { events.append(pr) }
                records.volume = pr
                volumeKg = best.volumeKg
            }
            first = false
        }
        records.repsAtWeight = reps.sorted { $0.key > $1.key }.map(\.value)
        return (records, events)
    }

    /// Records beaten in one session, by exercise in the order done.
    public static func events(sessionID: String, in snapshot: TrainingSnapshot) -> [PR] {
        snapshot.setsByExercise(in: sessionID).flatMap { group in
            events(exerciseID: group.exerciseID, in: snapshot).filter { $0.sessionID == sessionID }
        }
    }

    /// Records beaten since `since`, newest first: one line for an
    /// exercise in a session, the one that says most (a heavier weight,
    /// else a better estimated maximum, else more volume). Reps at a
    /// weight are left out: there are many and the others say more.
    public static func recent(in snapshot: TrainingSnapshot, since: Date, limit: Int = 6) -> [PR] {
        let order: [PRKind] = [.weight, .oneRM, .volume]
        var best: [String: PR] = [:]
        for exerciseID in Set(snapshot.sets.map(\.exerciseID)) {
            for pr in events(exerciseID: exerciseID, in: snapshot) where pr.at >= since {
                guard let rank = order.firstIndex(of: pr.kind) else { continue }
                let key = "\(pr.exerciseID)/\(pr.sessionID)"
                if let held = best[key], let heldRank = order.firstIndex(of: held.kind), heldRank <= rank { continue }
                best[key] = pr
            }
        }
        let sorted = best.values.sorted { ($0.at, $1.exerciseID) > ($1.at, $0.exerciseID) }
        return Array(sorted.prefix(limit))
    }

    /// Each session's best estimated maximum, oldest first, in `unit`.
    public static func oneRMSeries(exerciseID: String, in snapshot: TrainingSnapshot, unit: WeightUnit) -> [OneRMPoint] {
        bests(exerciseID: exerciseID, in: snapshot).compactMap { best in
            guard let set = best.best1RM else { return nil }
            return OneRMPoint(
                sessionID: best.sessionID, at: best.at, value: Weights.convert(oneRMKg(set), from: .kg, to: unit), unit: unit)
        }
    }

    /// A session's volume in kilograms: weight times reps over the sets
    /// that count, warm-ups left out.
    public static func volumeKg(sessionID: String, in snapshot: TrainingSnapshot) -> Double {
        snapshot.sets(in: sessionID).filter { $0.kind != .warmup }
            .reduce(0) { $0 + $1.weightKg * Double($1.reps ?? 0) }
    }
}
