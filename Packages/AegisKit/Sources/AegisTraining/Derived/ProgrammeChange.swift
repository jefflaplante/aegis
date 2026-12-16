import Foundation

/// A routine that someone other than this device changed (the assistant,
/// the command line) and the owner has not yet looked at and kept.
public struct ProgrammeChange: Equatable, Identifiable, Sendable {
    public var routineID: String
    public var routineName: String
    /// The revision the routine is at now.
    public var rev: Int
    public var by: UpdatedBy
    /// When it was changed. Nil: the server did not say.
    public var at: Date?
    /// The earlier revision kept on this device, which Revert goes back
    /// to. Nil: none is kept, so there is nothing to go back to.
    public var fromRev: Int?
    /// What changed, a sentence each.
    public var lines: [String]

    public var id: String { "\(routineID)/\(rev)" }
    public var summary: String { lines.joined(separator: " ") }

    /// "the assistant", "the command line".
    public var who: String { Programme.who(by) }
}

extension Programme {
    // MARK: How long a routine takes

    /// Seconds allowed for doing one set that is not timed. An allowance,
    /// not a measurement: nothing records how long a set takes.
    static let setSeconds = 45

    /// How long a routine takes, in seconds. An estimate from its sets and
    /// rest targets: each set is taken as 45 seconds of work (a timed set
    /// as the seconds it asks for) followed by its rest (the item's, else
    /// the exercise's, else the default). In a superset only the last
    /// exercise of the group is followed by the rest. Nothing is counted
    /// after the last set of the session.
    public static func estimatedSeconds(_ routine: Routine, in snapshot: TrainingSnapshot) -> Int {
        var total = 0
        var lastRest = 0
        for (index, item) in routine.items.enumerated() where !item.sets.isEmpty {
            let exercise = snapshot.exercise(item.exerciseID)
            var rest = item.restS ?? exercise?.defaultRestS ?? snapshot.settings.defaultRestS
            if let group = item.group, !group.isEmpty, routine.items[(index + 1)...].contains(where: { $0.group == group }) {
                rest = 0
            }
            for set in item.sets {
                let work = exercise?.kind == .timed ? (set.reps ?? set.repsMax ?? set.repsMin ?? setSeconds) : setSeconds
                total += work + rest
            }
            lastRest = rest
        }
        return max(0, total - lastRest)
    }

    /// "about 55 min": to the nearest five minutes, never under five.
    public static func about(_ seconds: Int) -> String {
        let minutes = max(5, Int((Double(seconds) / 300).rounded()) * 5)
        return "about \(Fmt.duration(minutes * 60))"
    }

    /// When a routine was last done: the start of its newest finished
    /// session. Nil: never.
    public static func lastDone(routineID: String, in snapshot: TrainingSnapshot) -> Date? {
        snapshot.sessions.filter { $0.isFinished && $0.routineID == routineID }.map(\.started).max()
    }

    // MARK: Revisions

    static func who(_ by: UpdatedBy) -> String {
        switch by {
        case .device: return "you"
        case .agent: return "the assistant"
        case .cli: return "the command line"
        }
    }

    /// The version of a routine before the one it is at now, when this
    /// device kept it: the newest kept revision below the routine's own,
    /// else the one written last.
    public static func previous(of routine: Routine, in snapshot: TrainingSnapshot) -> RoutineRev? {
        let kept = snapshot.routineRevs.filter { $0.routineID == routine.id }
        if let below = kept.filter({ $0.rev < routine.rev }).max(by: { $0.rev < $1.rev }) { return below }
        return kept.max { $0.at < $1.at }
    }

    /// What differs between two versions of a routine's exercises, a
    /// sentence each: what was added, what was removed, and for an
    /// exercise in both, its sets or its rest. Empty when nothing does.
    public static func diff(from old: [RoutineItem], to new: [RoutineItem], in snapshot: TrainingSnapshot) -> [String] {
        guard old != new else { return [] }
        var lines: [String] = []
        var left = old
        for item in new {
            let name = snapshot.exerciseName(item.exerciseID)
            guard let index = left.firstIndex(where: { $0.exerciseID == item.exerciseID }) else {
                lines.append("Added \(name), \(item.summary).")
                continue
            }
            let before = left.remove(at: index)
            if before.summary != item.summary {
                lines.append("\(name) is now \(item.summary) (was \(before.summary)).")
            } else if before.sets != item.sets {
                lines.append("\(name): the weights it asks for changed.")
            }
            if before.restS != item.restS, let rest = item.restS {
                lines.append("\(name) rests \(Fmt.clock(rest))\(before.restS.map { " (was \(Fmt.clock($0)))" } ?? "").")
            }
            if (before.group ?? "") != (item.group ?? "") {
                lines.append(item.group?.isEmpty == false ? "\(name) joined superset \(item.group ?? "")." : "\(name) left its superset.")
            }
        }
        for item in left { lines.append("Removed \(snapshot.exerciseName(item.exerciseID)).") }
        if lines.isEmpty {
            lines.append(old.map(\.exerciseID) != new.map(\.exerciseID) ? "The order of the exercises changed." : "The notes on its exercises changed.")
        }
        return lines
    }

    /// How long a change stays news when nobody answers it.
    public static let changeWindow: TimeInterval = 14 * 24 * 3600

    /// The routines the assistant or the command line changed in the last
    /// two weeks that the owner has not kept or changed since, newest
    /// first. Only routines: the rotation carries no author, no date and
    /// no earlier copy, so a change to it cannot be told from here.
    public static func changes(in snapshot: TrainingSnapshot, now: Date) -> [ProgrammeChange] {
        snapshot.routines.compactMap { routine -> ProgrammeChange? in
            guard !routine.archived, routine.updatedBy != .device, routine.rev > (snapshot.seenRevs[routine.id] ?? 0) else { return nil }
            let at = TrainingTime.date(routine.updatedAt)
            guard let at, at <= now.addingTimeInterval(3600), now.timeIntervalSince(at) <= changeWindow else { return nil }
            let before = previous(of: routine, in: snapshot)
            let lines: [String]
            if let before {
                lines = diff(from: before.items, to: routine.items, in: snapshot)
                // The same exercises as before: a rename or a note, which
                // is no change to what is trained.
                if lines.isEmpty { return nil }
            } else if routine.rev <= 1 {
                lines = ["A new routine with \(routine.items.count) \(routine.items.count == 1 ? "exercise" : "exercises")."]
            } else {
                lines = ["Changed to revision \(routine.rev). No earlier version is kept on this iPhone, so what changed cannot be shown."]
            }
            return ProgrammeChange(
                routineID: routine.id, routineName: routine.name, rev: routine.rev, by: routine.updatedBy, at: at,
                fromRev: before?.rev, lines: lines)
        }
        .sorted { ($0.at ?? .distantPast, $1.routineName) > ($1.at ?? .distantPast, $0.routineName) }
    }
}

/// The three figures at the top of History.
public struct HistoryFigures: Equatable, Sendable {
    public var sessions: Int
    /// Sessions a week, over the days shown that have passed since the
    /// first session on record (a week at least).
    public var perWeek: Double
    /// Days a routine was pinned to that passed with no session. Nil:
    /// no weekday is pinned, so no day can be called missed.
    public var missed: Int?
}

extension TrainingCalendar {
    /// The figures for the days shown. A day is missed when the schedule
    /// pins a routine to its weekday, it is over (today is not), it is not
    /// before the first session on record, and no session was done on it.
    /// The rotation alone names no days, so with nothing pinned there is
    /// no count.
    public static func figures(
        _ days: [TrainingDay], in snapshot: TrainingSnapshot, calendar: Calendar = .current
    ) -> HistoryFigures {
        let sessions = days.reduce(0) { $0 + $1.sessionIDs.count }
        let first = snapshot.sessions.filter(\.isFinished).map(\.started).min().map { calendar.startOfDay(for: $0) }
        let counted = days.filter { day in !day.isFuture && (first.map { day.date >= $0 } ?? false) }
        let weeks = max(1, Double(counted.count) / 7)
        let pinned = Set(snapshot.schedule.pins.filter { !$0.value.isEmpty }.keys)
        var missed: Int?
        if !pinned.isEmpty {
            // Sunday is 1 for the calendar; the schedule's week starts on Monday.
            missed = counted.filter { day in
                let key = Schedule.weekdays[(calendar.component(.weekday, from: day.date) + 5) % 7]
                return !day.isToday && day.sessionIDs.isEmpty && pinned.contains(key)
            }.count
        }
        return HistoryFigures(sessions: sessions, perWeek: Double(sessions) / weeks, missed: missed)
    }
}

extension Records {
    /// The best estimated one-rep maximum of every exercise that has one,
    /// the strongest first (compared in kilograms, shown as lifted).
    public static func bestOneRMs(in snapshot: TrainingSnapshot) -> [PR] {
        Set(snapshot.sets.map(\.exerciseID))
            .compactMap { records(exerciseID: $0, in: snapshot).best1RM }
            .sorted { ($0.value * $0.unit.kilograms, $1.exerciseID) > ($1.value * $1.unit.kilograms, $0.exerciseID) }
    }
}
