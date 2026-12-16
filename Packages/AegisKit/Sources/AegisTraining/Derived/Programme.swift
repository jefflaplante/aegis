import Foundation

/// What comes next and what to put in a set before it is done.
public enum Programme {
    /// The rotation's routines that can still be started, in order.
    public static func rotation(in snapshot: TrainingSnapshot) -> [Routine] {
        snapshot.schedule.rotation.compactMap { snapshot.routine($0) }.filter { !$0.archived }
    }

    /// The routine that comes up next, and how it was chosen.
    public struct Next: Equatable, Sendable {
        public enum Why: Equatable, Sendable {
            /// Today's weekday is pinned to it.
            case pin
            /// It is the rotation's turn.
            case rotation
        }

        public var routine: Routine
        public var why: Why
        /// The routine of the session the rotation stands after. Nil for
        /// a pin, and when no session says where the rotation stands.
        public var after: String?
        /// For a pin: a finished session of the routine began today. The
        /// routine is still the one named, as the server names it.
        public var doneToday = false
    }

    /// How many of the newest finished sessions are looked at for where
    /// the rotation stands. The server's figure.
    static let rotationLookBack = 50

    /// The routine that comes up next, by the server's rule (`reps`,
    /// `NextRoutine`), so the phone and the server's tile name the same
    /// one: the routine pinned to today's weekday; else the one after the
    /// newest finished session whose routine is in the rotation; else the
    /// first of the rotation.
    ///
    /// A pin holds all day, also once its routine has been done: the
    /// server does not move on, so neither does this. A pin that names an
    /// archived routine, or one that is not here, is passed over and the
    /// rotation decides.
    public static func next(in snapshot: TrainingSnapshot, now: Date, calendar: Calendar = .current) -> Next? {
        let today = Schedule.weekday(of: now, calendar: calendar)
        if let id = snapshot.schedule.pins[today], !id.isEmpty, let routine = snapshot.routine(id), !routine.archived {
            let start = calendar.startOfDay(for: now)
            let done = snapshot.sessions.contains {
                $0.isFinished && $0.routineID == id && calendar.startOfDay(for: $0.started) == start
            }
            return Next(routine: routine, why: .pin, doneToday: done)
        }
        let rotation = rotation(in: snapshot)
        guard !rotation.isEmpty else { return nil }
        // A session from a routine outside the rotation (a pinned day's,
        // an open one's) says nothing about where the rotation stands.
        let newest = snapshot.sessions
            .filter { $0.isFinished && !($0.routineID ?? "").isEmpty }
            .sorted { ($0.started, $1.id) > ($1.started, $0.id) }
            .prefix(rotationLookBack)
        for session in newest {
            if let index = rotation.firstIndex(where: { $0.id == session.routineID }) {
                return Next(routine: rotation[(index + 1) % rotation.count], why: .rotation, after: session.routineID)
            }
        }
        return Next(routine: rotation[0], why: .rotation)
    }

    public static func nextRoutine(in snapshot: TrainingSnapshot, now: Date, calendar: Calendar = .current) -> Routine? {
        next(in: snapshot, now: now, calendar: calendar)?.routine
    }

    /// The sets of an exercise in the last session that had any, in
    /// order. `excluding` leaves out the session being logged.
    public static func lastSets(exerciseID: String, in snapshot: TrainingSnapshot, excluding sessionID: String? = nil) -> [SetRecord] {
        var newest: (session: SessionRecord, sets: [SetRecord])?
        var bySession: [String: [SetRecord]] = [:]
        for set in snapshot.sets where set.exerciseID == exerciseID && set.counts && set.sessionID != sessionID {
            bySession[set.sessionID, default: []].append(set)
        }
        for (id, sets) in bySession {
            guard let session = snapshot.session(id) else { continue }
            if newest.map({ session.started > $0.session.started }) ?? true { newest = (session, sets) }
        }
        return (newest?.sets ?? []).sorted { $0.ord < $1.ord }
    }

    /// "185 x 5, 185 x 5, 185 x 4" for the "last time" line; nil when the
    /// exercise has never been done.
    public static func lastLine(exerciseID: String, in snapshot: TrainingSnapshot, excluding sessionID: String? = nil) -> String? {
        let sets = lastSets(exerciseID: exerciseID, in: snapshot, excluding: sessionID).filter { $0.kind != .warmup }
        guard let first = sets.first else { return nil }
        return sets.map(Fmt.set).joined(separator: ", ") + " \(first.unit.rawValue)"
    }

    /// What a set starts out as.
    public struct Prefill: Equatable, Sendable {
        public var weight: Double
        public var unit: WeightUnit
        public var reps: Int
    }

    /// A set's weight and reps before anyone touches them: from the
    /// routine's target and from the same set of the last session.
    ///
    /// - `index`: the set's place among the item's sets of the same kind
    ///   (the second work set is 1, whatever warm-ups come first).
    public static func prefill(
        target: SetTarget, index: Int, exercise: Exercise, last: [SetRecord], best1RMKg: Double?, settings: TrainingSettings
    ) -> Prefill {
        let sameKind = last.filter { $0.kind == target.kind }
        // The same set last time; with fewer sets then, the last of them.
        let match = sameKind.indices.contains(index) ? sameKind[index] : sameKind.last
        let unit = match?.unit ?? last.last?.unit ?? target.unit ?? settings.units

        let reps: Int
        if let fixed = target.reps {
            reps = fixed
        } else if let low = target.repsMin, let high = target.repsMax {
            // In a range, aim for what was done, kept inside the range.
            reps = match?.reps.map { min(max($0, low), high) } ?? low
        } else {
            reps = target.repsMin ?? target.repsMax ?? match?.reps ?? 0
        }

        let weight: Double
        switch target.weightRule {
        case .fixed:
            weight = Weights.convert(target.weight ?? 0, from: target.unit ?? unit, to: unit)
        case .pct1RM:
            if let best1RMKg, let pct = target.pct {
                let raw = Weights.convert(best1RMKg, from: .kg, to: unit) * pct / 100
                weight = Weights.round(raw, to: exercise.step(in: unit))
            } else {
                weight = match?.weight ?? 0
            }
        case .last:
            if let match {
                weight = match.weight ?? 0
            } else if target.kind == .warmup, let work = last.first(where: { $0.kind == .work })?.weight {
                // A warm-up never done before: half the working weight.
                weight = Weights.round(work / 2, to: exercise.step(in: unit))
            } else {
                weight = target.weight ?? 0
            }
        }
        return Prefill(weight: max(0, weight), unit: unit, reps: max(0, reps))
    }
}

/// A day of the week strip or of the calendar.
public struct TrainingDay: Equatable, Identifiable, Sendable {
    public var date: Date
    public var sessionIDs: [String]
    public var volumeKg: Double
    public var isToday: Bool
    public var isFuture: Bool
    public var id: Date { date }
}

public enum TrainingCalendar {
    /// The `weeks` whole weeks that end with the week of `now`, oldest
    /// day first. One week for the strip, five for History.
    public static func days(
        weeks: Int, now: Date, in snapshot: TrainingSnapshot, calendar: Calendar = .current
    ) -> [TrainingDay] {
        let today = calendar.startOfDay(for: now)
        guard let week = calendar.dateInterval(of: .weekOfYear, for: today),
              let first = calendar.date(byAdding: .day, value: -7 * (weeks - 1), to: week.start)
        else { return [] }
        var byDay: [Date: [SessionRecord]] = [:]
        for session in snapshot.sessions where session.isFinished {
            byDay[calendar.startOfDay(for: session.started), default: []].append(session)
        }
        return (0..<(7 * weeks)).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: first) else { return nil }
            let sessions = (byDay[date] ?? []).sorted { $0.started < $1.started }
            return TrainingDay(
                date: date, sessionIDs: sessions.map(\.id),
                volumeKg: sessions.reduce(0) { $0 + Records.volumeKg(sessionID: $1.id, in: snapshot) },
                isToday: date == today, isFuture: date > today)
        }
    }
}

/// A finished session's times and routine, changed after the fact.
public enum SessionEdit {
    /// What one press of a time stepper moves by.
    public static let stepMinutes = 5

    /// Why the times cannot be saved, in words; nil when they can.
    ///
    /// The server takes any two times that are written properly: it does
    /// not compare them with each other or with its clock. These two
    /// rules are the phone's own, kept because a session that ends before
    /// it starts, or has not happened yet, reads as nonsense everywhere
    /// (the server shows such a session with no duration at all).
    public static func problem(started: Date, ended: Date, now: Date) -> String? {
        if ended <= started { return "The end is not after the start." }
        // A minute's grace for a clock that is a little behind.
        if ended > now.addingTimeInterval(60) { return "The end is in the future." }
        return nil
    }

    /// `date` moved `steps` presses of a time stepper: to the next (or
    /// the one before) whole five minutes, so a time such as 18:07 lands
    /// on 18:10 or 18:05 and then moves evenly.
    public static func step(_ date: Date, by steps: Int) -> Date {
        let unit = TimeInterval(stepMinutes * 60)
        let at = date.timeIntervalSinceReferenceDate
        let whole = (at / unit).rounded(steps > 0 ? .down : .up) * unit
        return Date(timeIntervalSinceReferenceDate: whole + TimeInterval(steps) * unit)
    }
}
