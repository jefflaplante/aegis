import Foundation

/// A received programme against what its new owner has already: which of
/// their exercises it means, which it brings, and the routines as they
/// would be added.
public struct ProgrammeArrival: Equatable, Sendable {
    public enum Origin: Equatable, Sendable {
        /// One of the owner's exercises.
        case yours
        /// A standard movement they have not used yet.
        case standard
        /// Made for this programme.
        case new
    }

    public struct Movement: Equatable, Sendable {
        /// The exercise as the store would hold it.
        public var exercise: Exercise
        public var origin: Origin
    }

    /// What takes the place of the owner's rotation, or does not.
    public enum Placement: Hashable, Sendable {
        /// At the end of the rotation.
        case after
        /// As the rotation, with the programme's fixed days. The routines
        /// that were in it are kept, out of the rotation.
        case instead
        /// Kept out of the rotation.
        case aside
    }

    /// By the sender's exercise id.
    public var movements: [String: Movement]
    /// The sender's routines that are here already, exercise for exercise.
    public var alreadyHere: Set<String>

    public init(_ programme: SharedProgramme, in snapshot: TrainingSnapshot) {
        var found: [String: Movement] = [:]
        for exercise in programme.exercises { found[exercise.id] = Self.find(exercise, in: snapshot) }
        movements = found
        alreadyHere = Set(programme.routines.filter { routine in
            let items = Self.items(of: routine, found)
            return snapshot.routines.contains {
                !$0.archived && Self.key($0.name) == Self.key(routine.name) && $0.items == items
            }
        }.map(\.id))
    }

    /// The owner's own exercise comes first, by its id (the same movement
    /// of the catalog, the same household) or its name; then the standard
    /// movement; else a new one. An exercise that is counted another way
    /// (timed, not in reps) is another exercise, whatever it is called.
    private static func find(_ exercise: Exercise, in snapshot: TrainingSnapshot) -> Movement {
        let name = key(exercise.name)
        let mine = snapshot.exercises.filter { $0.kind == exercise.kind }
        if let own = mine.first(where: { $0.id == exercise.id && key($0.name) == name })
            ?? mine.first(where: { !$0.archived && key($0.name) == name })
            ?? mine.first(where: { key($0.name) == name }) {
            return Movement(exercise: own, origin: .yours)
        }
        let standard = snapshot.catalog.filter { $0.exercise.kind == exercise.kind }
        if let entry = standard.first(where: { key($0.name) == name }) ?? standard.first(where: { $0.id == exercise.id }) {
            guard let own = snapshot.exercise(entry.id) else { return Movement(exercise: entry.adopted, origin: .standard) }
            // Under another name, or turned into one counted another way.
            if own.kind == exercise.kind { return Movement(exercise: own, origin: .yours) }
        }
        var new = exercise
        new.id = TrainingID.make()
        new.sourceRef = nil
        new.archived = false
        return Movement(exercise: new, origin: .new)
    }

    /// A name for comparing: letters and figures, of any script.
    private static func key(_ name: String) -> String {
        let key = ExerciseSearch.nameKey(name)
        return key.isEmpty ? name : key
    }

    private static func items(of routine: Routine, _ movements: [String: Movement]) -> [RoutineItem] {
        routine.items.compactMap { item in
            guard let movement = movements[item.exerciseID] else { return nil }
            var item = item
            item.exerciseID = movement.exercise.id
            return item
        }
    }

    /// The records to write for the chosen routines: exercises that are
    /// not the owner's yet (or are, and archived), the routines under new
    /// ids, and the schedule when it changes.
    public struct Records: Equatable, Sendable {
        public var exercises: [Exercise]
        public var routines: [Routine]
        public var schedule: Schedule?
    }

    /// The server holds no longer a rotation than this.
    public static let longestRotation = 30

    public static func fits(_ count: Int, _ placement: Placement, in snapshot: TrainingSnapshot) -> Bool {
        placement != .after || snapshot.schedule.rotation.count + count <= longestRotation
    }

    public func records(
        _ programme: SharedProgramme, routineIDs chosen: Set<String>, placement: Placement, in snapshot: TrainingSnapshot
    ) -> Records {
        var names = Set(snapshot.routines.filter { !$0.archived }.map { Self.key($0.name) })
        var new: [String: String] = [:]
        let routines = programme.routines.filter { chosen.contains($0.id) }.map { routine in
            let made = Routine(name: Self.free(routine.name, &names), items: Self.items(of: routine, movements), note: routine.note)
            new[routine.id] = made.id
            return made
        }
        let used = Set(routines.flatMap(\.items).map(\.exerciseID))
        let exercises = programme.exercises.compactMap { movements[$0.id] }.reduce(into: [Exercise]()) { out, movement in
            var exercise = movement.exercise
            guard used.contains(exercise.id), movement.origin != .yours || exercise.archived,
                  !out.contains(where: { $0.id == exercise.id }) else { return }
            exercise.archived = false
            out.append(exercise)
        }
        var schedule: Schedule?
        if !routines.isEmpty, placement != .aside {
            var changed = snapshot.schedule
            if placement == .instead {
                changed.rotation = []
                changed.pins = programme.days.compactMapValues { new[$0] }
            }
            changed.rotation += routines.map(\.id)
            schedule = changed
        }
        return Records(exercises: exercises, routines: routines, schedule: schedule)
    }

    /// "Upper A", or "Upper A (2)" when there is one.
    private static func free(_ name: String, _ taken: inout Set<String>) -> String {
        var out = name
        var number = 2
        while !taken.insert(key(out)).inserted {
            // The server takes 120 bytes.
            var base = name
            while base.utf8.count > 110 { base.removeLast() }
            out = "\(base) (\(number))"
            number += 1
        }
        return out
    }
}
