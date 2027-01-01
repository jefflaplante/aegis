import Foundation

/// What the screens look up and work out from a snapshot again and again:
/// records by id, sets by session and by exercise, the history of records.
/// Each is made once, when it is first asked for, and shared by every copy
/// of the snapshot; a snapshot whose records change starts a new one.
///
/// A screen is drawn again for every tap. Without this each drawing went
/// through every set once for each exercise, and read every date in them
/// from its text.
final class SnapshotIndex: @unchecked Sendable {
    /// Recursive: one figure is worked out from another.
    private let lock = NSRecursiveLock()

    private var exerciseAt: [String: Int]?
    private var routineAt: [String: Int]?
    private var sessionAt: [String: Int]?
    private var finished: [SessionRecord]?
    private var rotationOrder: [SessionRecord]?
    private var setsOfSession: [String: [Int]]?
    private var setsOfExercise: [String: [Int]]?
    private var sessionSets: [String: [SetRecord]] = [:]
    private var bests: [String: [Records.SessionBest]] = [:]
    private var histories: [String: Records.History] = [:]
    private var uses: [String: [Date]]?
    private var texts: [String]?
    private var offers: [ExerciseSearch.Offer]?

    private func once<T>(_ slot: ReferenceWritableKeyPath<SnapshotIndex, T?>, _ make: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        if let made = self[keyPath: slot] { return made }
        let made = make()
        self[keyPath: slot] = made
        return made
    }

    private func once<T>(_ slot: ReferenceWritableKeyPath<SnapshotIndex, [String: T]>, _ key: String, _ make: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        if let made = self[keyPath: slot][key] { return made }
        let made = make()
        self[keyPath: slot][key] = made
        return made
    }

    /// Where each id is; of two alike, the first.
    private static func places(_ ids: some Sequence<String>) -> [String: Int] {
        Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
    }

    func exercise(_ id: String, _ s: TrainingSnapshot) -> Exercise? {
        once(\.exerciseAt) { Self.places(s.exercises.lazy.map(\.id)) }[id].map { s.exercises[$0] }
    }

    func routine(_ id: String, _ s: TrainingSnapshot) -> Routine? {
        once(\.routineAt) { Self.places(s.routines.lazy.map(\.id)) }[id].map { s.routines[$0] }
    }

    func session(_ id: String, _ s: TrainingSnapshot) -> SessionRecord? {
        once(\.sessionAt) { Self.places(s.sessions.lazy.map(\.id)) }[id].map { s.sessions[$0] }
    }

    func finished(_ s: TrainingSnapshot) -> [SessionRecord] {
        once(\.finished) {
            s.sessions.filter(\.isFinished).map { (at: $0.started, session: $0) }.sorted { $0.at > $1.at }.map(\.session)
        }
    }

    /// The finished sessions done from a routine, the newest first.
    func rotationOrder(_ s: TrainingSnapshot) -> [SessionRecord] {
        once(\.rotationOrder) {
            s.sessions.filter { $0.isFinished && !($0.routineID ?? "").isEmpty }.map { (at: $0.started, session: $0) }
                .sorted { ($0.at, $1.session.id) > ($1.at, $0.session.id) }.map(\.session)
        }
    }

    /// The sets that count, by session or by exercise, each in the order
    /// the snapshot has them.
    private func group(_ s: TrainingSnapshot, by key: (SetRecord) -> String) -> [String: [Int]] {
        var out: [String: [Int]] = [:]
        for index in s.sets.indices where s.sets[index].counts { out[key(s.sets[index]), default: []].append(index) }
        return out
    }

    func sets(ofSession id: String, _ s: TrainingSnapshot) -> [SetRecord] {
        once(\.sessionSets, id) {
            let places = once(\.setsOfSession) { group(s) { $0.sessionID } }[id] ?? []
            return TrainingSnapshot.ordered(places.map { s.sets[$0] })
        }
    }

    func sets(ofExercise id: String, _ s: TrainingSnapshot) -> [SetRecord] {
        (once(\.setsOfExercise) { group(s) { $0.exerciseID } }[id] ?? []).map { s.sets[$0] }
    }

    func bests(_ exerciseID: String, _ make: () -> [Records.SessionBest]) -> [Records.SessionBest] {
        once(\.bests, exerciseID, make)
    }

    func history(_ exerciseID: String, _ make: () -> Records.History) -> Records.History {
        once(\.histories, exerciseID, make)
    }

    /// When each exercise was done: the start of every session it is in.
    func uses(_ s: TrainingSnapshot) -> [String: [Date]] {
        once(\.uses) {
            let started = Dictionary(s.sessions.map { ($0.id, $0.started) }, uniquingKeysWith: { a, _ in a })
            return once(\.setsOfExercise) { group(s) { $0.exerciseID } }.mapValues { places in
                Set(places.map { s.sets[$0].sessionID }).compactMap { started[$0] }
            }
        }
    }

    /// What a search of the owner's exercises reads, for each of them.
    func texts(_ s: TrainingSnapshot) -> [String] {
        once(\.texts) {
            s.exercises.map { ([$0.name, $0.equipment.rawValue] + $0.muscles).joined(separator: " ").lowercased() }
        }
    }

    func offers(_ make: () -> [ExerciseSearch.Offer]) -> [ExerciseSearch.Offer] { once(\.offers, make) }
}

/// Nothing of its own: what it holds follows from the records.
extension SnapshotIndex: Equatable {
    static func == (a: SnapshotIndex, b: SnapshotIndex) -> Bool { true }
}
