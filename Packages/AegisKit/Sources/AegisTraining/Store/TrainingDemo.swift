import Foundation

/// The demo (`--demo`): an invented programme and eight weeks of invented
/// history. The same every time for the same day, and nothing in it was
/// ever lifted by anyone.
public enum TrainingDemo {
    /// A small generator with a fixed seed, so the demo never changes.
    struct Generator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }

        /// 0 ..< bound.
        mutating func below(_ bound: Int) -> Int { Int(next() % UInt64(max(1, bound))) }

        mutating func id() -> String {
            let (a, b) = (next(), next())
            return String(
                format: "%08x-%04x-4%03x-a%03x-%012llx", UInt32(truncatingIfNeeded: a >> 32), UInt16(truncatingIfNeeded: a >> 16),
                UInt16(truncatingIfNeeded: a) & 0xFFF, UInt16(truncatingIfNeeded: b >> 48) & 0xFFF, b & 0xFFFF_FFFF_FFFF)
        }
    }

    /// How an exercise moves over the eight weeks.
    private struct Lift {
        var name: String
        var equipment: Equipment
        var muscles: [String]
        var kind: ExerciseKind = .weightReps
        var step: Double = 5
        var rest: Int = 120
        /// Working weight in week one (lb), and what a week adds.
        var start: Double
        var perWeek: Double
    }

    private static let lifts: [Lift] = [
        Lift(name: "Back Squat", equipment: .barbell, muscles: ["quads", "glutes"], rest: 180, start: 205, perWeek: 5),
        Lift(name: "Bench Press", equipment: .barbell, muscles: ["chest", "triceps"], rest: 150, start: 155, perWeek: 2.5),
        Lift(name: "Deadlift", equipment: .barbell, muscles: ["back", "hamstrings"], rest: 180, start: 255, perWeek: 5),
        Lift(name: "Overhead Press", equipment: .barbell, muscles: ["shoulders"], step: 2.5, rest: 150, start: 95, perWeek: 1.25),
        Lift(name: "Barbell Row", equipment: .barbell, muscles: ["back"], start: 135, perWeek: 2.5),
        Lift(name: "Romanian Deadlift", equipment: .barbell, muscles: ["hamstrings"], start: 165, perWeek: 2.5),
        Lift(name: "Pull-Up", equipment: .bodyweight, muscles: ["back", "biceps"], kind: .bodyweightLoad, step: 2.5, start: 0, perWeek: 1.25),
        Lift(name: "Incline Dumbbell Press", equipment: .dumbbell, muscles: ["chest"], rest: 90, start: 50, perWeek: 0.7),
        Lift(name: "Leg Press", equipment: .machine, muscles: ["quads"], step: 10, start: 270, perWeek: 10),
        Lift(name: "Lat Pulldown", equipment: .cable, muscles: ["back"], rest: 90, start: 120, perWeek: 1.25),
        Lift(name: "Dumbbell Curl", equipment: .dumbbell, muscles: ["biceps"], step: 2.5, rest: 60, start: 25, perWeek: 0.4),
        Lift(name: "Triceps Pushdown", equipment: .cable, muscles: ["triceps"], rest: 60, start: 50, perWeek: 0.7),
        Lift(name: "Plank", equipment: .bodyweight, muscles: ["core"], kind: .timed, rest: 60, start: 0, perWeek: 0),
    ]

    public struct Content: Sendable {
        public var exercises: [Exercise]
        public var routines: [Routine]
        public var schedule: Schedule
        public var sessions: [SessionRecord]
        public var sets: [SetRecord]
    }

    /// Fills an empty store. Nothing is queued: the demo's history is
    /// taken as already sent, so the count on the Training screen shows
    /// what is done while looking around.
    public static func load(into store: TrainingStore, now: Date = Date(), calendar: Calendar = .current) throws {
        let content = content(now: now, calendar: calendar)
        try store.load(
            exercises: content.exercises, routines: content.routines, schedule: content.schedule, sessions: content.sessions,
            sets: content.sets)
        try store.save(TrainingSettings(units: .lb, defaultRestS: 120))
    }

    public static func content(now: Date = Date(), calendar: Calendar = .current, weeks: Int = 8) -> Content {
        var rng = Generator(state: 0x5EED_2026)
        let stamp = TrainingTime.string(
            calendar.date(byAdding: .day, value: -7 * weeks - 3, to: calendar.startOfDay(for: now)) ?? now,
            zone: calendar.timeZone)

        let exercises = lifts.map { lift in
            Exercise(
                id: rng.id(), name: lift.name, equipment: lift.equipment, muscles: lift.muscles, kind: lift.kind,
                defaultRestS: lift.rest, step: lift.step, barWeight: lift.equipment == .barbell ? 45 : nil, updatedAt: stamp)
        }
        func ex(_ name: String) -> Exercise { exercises.first { $0.name == name }! }

        func item(_ name: String, warmups: Int = 0, sets: Int = 3, reps: Int? = nil, range: ClosedRange<Int>? = nil, group: String? = nil) -> RoutineItem {
            var targets = [SetTarget](repeating: SetTarget(kind: .warmup, reps: 5), count: warmups)
            targets += [SetTarget](
                repeating: SetTarget(kind: .work, reps: reps, repsMin: range?.lowerBound, repsMax: range?.upperBound),
                count: sets)
            let exercise = ex(name)
            return RoutineItem(exerciseID: exercise.id, sets: targets, restS: exercise.defaultRestS, group: group)
        }

        let routines = [
            Routine(id: rng.id(), name: "Upper A", items: [
                item("Bench Press", warmups: 1, reps: 5),
                item("Barbell Row", reps: 8),
                item("Incline Dumbbell Press", range: 8...12),
                item("Dumbbell Curl", range: 10...15, group: "A"),
                item("Triceps Pushdown", range: 10...15, group: "A"),
            ], updatedAt: stamp),
            Routine(id: rng.id(), name: "Lower A", items: [
                item("Back Squat", warmups: 1, reps: 5),
                item("Romanian Deadlift", reps: 8),
                item("Leg Press", range: 10...12),
                item("Plank", reps: 45),
            ], updatedAt: stamp),
            Routine(id: rng.id(), name: "Upper B", items: [
                item("Overhead Press", warmups: 1, reps: 5),
                item("Pull-Up", range: 6...10),
                item("Lat Pulldown", range: 10...12),
                item("Dumbbell Curl", range: 10...15, group: "A"),
                item("Triceps Pushdown", range: 10...15, group: "A"),
            ], updatedAt: stamp),
            Routine(id: rng.id(), name: "Lower B", items: [
                item("Deadlift", warmups: 1, sets: 2, reps: 5),
                item("Leg Press", range: 10...12),
                item("Romanian Deadlift", reps: 8),
                item("Plank", reps: 45),
            ], updatedAt: stamp),
        ]
        let schedule = Schedule(rotation: routines.map(\.id), pins: [:], rev: 1)

        // Four sessions a week (Monday, Tuesday, Thursday, Friday), the
        // newest no later than yesterday. Two were missed.
        let today = calendar.startOfDay(for: now)
        var days: [Date] = []
        var day = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        while days.count < weeks * 4 {
            let weekday = calendar.component(.weekday, from: day)
            if [2, 3, 5, 6].contains(weekday) { days.append(day) }
            day = calendar.date(byAdding: .day, value: -1, to: day) ?? day
        }
        days.reverse()
        let missed: Set<Int> = [9, 22]

        var sessions: [SessionRecord] = []
        var sets: [SetRecord] = []
        var turn = 0
        for (index, day) in days.enumerated() where !missed.contains(index) {
            let routine = routines[turn % routines.count]
            turn += 1
            let week = Double(index / 4)
            let sessionID = rng.id()
            var clock = (calendar.date(bySettingHour: 18, minute: 5, second: 0, of: day) ?? day)
                .addingTimeInterval(TimeInterval(rng.below(900)))
            let started = clock
            var previous: Date?
            for routineItem in routine.items {
                guard let lift = lifts.first(where: { ex($0.name).id == routineItem.exerciseID }) else { continue }
                let exercise = ex(lift.name)
                // What the bar can be loaded to, at this point in the block.
                let working = Weights.round(lift.start + lift.perWeek * week, to: lift.step)
                let fresh = week > 0 && Weights.round(lift.start + lift.perWeek * (week - 1), to: lift.step) < working
                for (offset, target) in routineItem.sets.enumerated() {
                    clock = clock.addingTimeInterval(TimeInterval(35 + rng.below(25)))
                    var set = SetRecord(
                        id: rng.id(), sessionID: sessionID, exerciseID: exercise.id, ord: offset + 1, kind: target.kind,
                        unit: .lb, doneAt: TrainingTime.string(clock, zone: calendar.timeZone),
                        restBeforeS: previous.map { Int(clock.timeIntervalSince($0)) })
                    if lift.kind == .timed {
                        set.seconds = (target.reps ?? 45) + Int(week) * 5 - offset * 5
                    } else if target.kind == .warmup {
                        set.weight = Weights.round(working * 0.6, to: lift.step)
                        set.reps = target.reps ?? 5
                    } else {
                        set.weight = working
                        let workIndex = routineItem.sets[..<offset].filter { $0.kind == .work }.count
                        if let reps = target.reps {
                            // The week the weight went up, the last set may fall short.
                            let short = fresh && workIndex == routineItem.sets.filter({ $0.kind == .work }).count - 1 && rng.below(3) == 0
                            set.reps = reps - (short ? 1 : 0)
                        } else if let low = target.repsMin, let high = target.repsMax {
                            let top = fresh ? low + 1 : high
                            set.reps = max(low, top - workIndex - rng.below(2))
                        }
                        // Effort on most work sets, harder toward the last.
                        if rng.below(4) != 0 { set.rpe = min(10, 7 + Double(workIndex) * 0.5 + Double(rng.below(2)) * 0.5) }
                    }
                    sets.append(set)
                    previous = clock
                    clock = clock.addingTimeInterval(TimeInterval((routineItem.restS ?? 120) + rng.below(30)))
                }
            }
            sessions.append(SessionRecord(
                id: sessionID, routineID: routine.id, routineRev: 1,
                startedAt: TrainingTime.string(started, zone: calendar.timeZone),
                endedAt: TrainingTime.string(clock.addingTimeInterval(-60), zone: calendar.timeZone), device: .phone))
        }
        return Content(exercises: exercises, routines: routines, schedule: schedule, sessions: sessions, sets: sets)
    }
}
