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

    /// Standard movements for the demo's picker, a line each in the
    /// server's layout: name, equipment, kind (w, b or t), muscles, step
    /// and bar in lb, rest in seconds, `s` for one side at a time, and
    /// other names. Some are exercises the demo already has, which the
    /// picker leaves out.
    private static let catalogTable = """
        Bench Press|barbell|w|chest,triceps,shoulders|5|45|150||flat bench,barbell bench
        Incline Bench Press|barbell|w|chest,shoulders,triceps|5|45|150||incline barbell
        Close-Grip Bench Press|barbell|w|triceps,chest|5|45|120||cgbp
        Dumbbell Bench Press|dumbbell|w|chest,triceps,shoulders|5|0|120||db bench
        Cable Fly|cable|w|chest|5|0|75||cable crossover
        Push-Up|bodyweight|b|chest,triceps,core|0|0|60||press up,pushup
        Dip|bodyweight|b|chest,triceps,shoulders|5|0|90||parallel bar dip
        Overhead Press|barbell|w|shoulders,triceps|5|45|120||ohp,military press,shoulder press
        Seated Dumbbell Press|dumbbell|w|shoulders,triceps|5|0|90||db shoulder press
        Lateral Raise|dumbbell|w|shoulders|2.5|0|60||side raise,lat raise
        Face Pull|cable|w|shoulders,back|5|0|60||
        Shrug|barbell|w|traps|5|45|75||barbell shrug
        Deadlift|barbell|w|back,hamstrings,glutes|5|45|180||conventional deadlift
        Trap Bar Deadlift|barbell|w|quads,glutes,back|5|55|180||hex bar deadlift
        Romanian Deadlift|barbell|w|hamstrings,glutes|5|45|120||rdl
        Dumbbell Romanian Deadlift|dumbbell|w|hamstrings,glutes|5|0|90||db rdl
        Barbell Row|barbell|w|back,biceps|5|45|120||bent-over row
        Dumbbell Row|dumbbell|w|back,biceps|5|0|90|s|one-arm row,single arm row
        Seated Cable Row|cable|w|back,biceps|5|0|90||low row
        Pull-Up|bodyweight|b|back,biceps|5|0|120||pullup
        Chin-Up|bodyweight|b|back,biceps|5|0|120||chinup
        Lat Pulldown|cable|w|back,biceps|5|0|90||pulldown
        Barbell Curl|barbell|w|biceps|5|45|75||
        Dumbbell Curl|dumbbell|w|biceps|2.5|0|60||biceps curl
        Hammer Curl|dumbbell|w|biceps,forearms|2.5|0|60||
        Triceps Pushdown|cable|w|triceps|5|0|60||pressdown,rope pushdown
        Skull Crusher|barbell|w|triceps|5|25|75||lying triceps extension
        Back Squat|barbell|w|quads,glutes,hamstrings|5|45|180||squat,barbell squat
        Front Squat|barbell|w|quads,glutes,core|5|45|180||
        Goblet Squat|dumbbell|w|quads,glutes|5|0|90||
        Leg Press|machine|w|quads,glutes|10|0|120||
        Leg Extension|machine|w|quads|5|0|75||
        Bulgarian Split Squat|dumbbell|w|quads,glutes|5|0|90|s|rear-foot-elevated split squat
        Hip Thrust|barbell|w|glutes,hamstrings|5|45|120||barbell hip thrust
        Lying Leg Curl|machine|w|hamstrings|5|0|75||hamstring curl,prone leg curl
        Standing Calf Raise|machine|w|calves|5|0|60||
        Plank|bodyweight|t|core|0|0|60||front plank
        Side Plank|bodyweight|t|core|0|0|45|s|
        Hanging Leg Raise|bodyweight|b|core|0|0|60||
        Farmer's Carry|dumbbell|t|forearms,traps,core|5|0|90||farmer walk
        """

    /// The demo's catalog. The ids are the demo's own, not the server's.
    static func catalog() -> [CatalogEntry] {
        let kinds: [String: ExerciseKind] = ["w": .weightReps, "b": .bodyweightLoad, "t": .timed]
        return catalogTable.split(separator: "\n").compactMap { line in
            let f = line.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard f.count == 9 else { return nil }
            let key = ExerciseSearch.nameKey(f[0])
            let step = Double(f[4]) ?? 0
            let bar = Double(f[5]) ?? 0
            return CatalogEntry(
                exercise: Exercise(
                    id: "demo-catalog-\(key)", name: f[0], equipment: Equipment(rawValue: f[1]) ?? .other,
                    muscles: f[3].split(separator: ",").map(String.init), kind: kinds[f[2]] ?? .weightReps,
                    perSide: f[7].contains("s"), defaultRestS: Int(f[6]), step: step > 0 ? step : nil,
                    stepUnit: step > 0 ? .lb : nil, barWeight: bar > 0 ? bar : nil, barUnit: bar > 0 ? .lb : nil,
                    sourceRef: "catalog:\(key)", updatedAt: ""),
                aliases: f[8].isEmpty ? [] : f[8].split(separator: ",").map(String.init))
        }
    }

    /// Start weights the way the server works them out: four fifths of
    /// the heaviest work set of the last session of a like exercise,
    /// rounded down to the movement's step.
    private static func starts(
        _ catalog: [CatalogEntry], exercises: [Exercise], sessions: [SessionRecord], sets: [SetRecord]
    ) -> [StartWeight] {
        let pairs = [("Incline Bench Press", "Bench Press"), ("Front Squat", "Back Squat"), ("Hammer Curl", "Dumbbell Curl")]
        let snapshot = TrainingSnapshot(exercises: exercises, sessions: sessions, sets: sets)
        return pairs.compactMap { movement, like in
            guard let entry = catalog.first(where: { $0.name == movement }), let from = exercises.first(where: { $0.name == like }),
                  let top = Programme.lastSets(exerciseID: from.id, in: snapshot).filter({ $0.kind != .warmup }).compactMap(\.weight).max()
            else { return nil }
            let step = entry.exercise.step ?? 5
            let weight = (top * 0.8 / step).rounded(.down) * step
            guard weight > 0 else { return nil }
            return StartWeight(
                catalogID: entry.id, weight: weight, unit: .lb, fromExerciseID: from.id, fromName: from.name, fromWeight: top)
        }
    }

    public struct Content: Sendable {
        /// Standard movements and the first weights suggested for some.
        public var catalog: [CatalogEntry] = []
        public var starts: [StartWeight] = []
        public var exercises: [Exercise]
        public var routines: [Routine]
        public var schedule: Schedule
        public var sessions: [SessionRecord]
        public var sets: [SetRecord]
        /// Earlier versions of routines, for the programme change.
        public var revs: [RoutineRev] = []
    }

    /// Fills an empty store. Nothing is queued: the demo's history is
    /// taken as already sent, so the count on the Training screen shows
    /// what is done while looking around.
    public static func load(into store: TrainingStore, now: Date = Date(), calendar: Calendar = .current) throws {
        let content = content(now: now, calendar: calendar)
        try store.load(
            exercises: content.exercises, routines: content.routines, schedule: content.schedule, sessions: content.sessions,
            sets: content.sets, revs: content.revs)
        try store.saveCatalog(content.catalog, rev: 1, starts: content.starts)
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

        var routines = [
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
        // The four days of the week the invented owner trains, so History
        // can say which were missed.
        let schedule = Schedule(
            rotation: routines.map(\.id),
            pins: Dictionary(uniqueKeysWithValues: zip(["mon", "tue", "thu", "fri"], routines.map(\.id))), rev: 1)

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
            // Invented heart rates: higher on later work sets.
            var hearts: [(avg: Double, peak: Double)] = []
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
                    let work = routineItem.sets[..<offset].filter { $0.kind != .warmup }.count
                    let avg = Double((target.kind == .warmup ? 92 : 104 + work * 7) + rng.below(9))
                    set.hrAvg = avg
                    set.hrPeak = avg + Double(9 + rng.below(8))
                    hearts.append((avg, set.hrPeak ?? avg))
                    sets.append(set)
                    previous = clock
                    clock = clock.addingTimeInterval(TimeInterval((routineItem.restS ?? 120) + rng.below(30)))
                }
            }
            sessions.append(SessionRecord(
                id: sessionID, routineID: routine.id, routineRev: 1,
                startedAt: TrainingTime.string(started, zone: calendar.timeZone),
                endedAt: TrainingTime.string(clock.addingTimeInterval(-60), zone: calendar.timeZone), device: .phone,
                hrAvg: hearts.isEmpty ? nil : (hearts.reduce(0) { $0 + $1.avg } / Double(hearts.count)).rounded(),
                hrMin: hearts.map(\.avg).min().map { $0 - 14 }, hrMax: hearts.map(\.peak).max()))
        }

        // A programme change to look at: two days ago the invented
        // assistant added an exercise to the routine that comes next and
        // gave another a fourth set. The version before it is kept, so the
        // demo can show Revert.
        var revs: [RoutineRev] = []
        if let index = routines.firstIndex(where: { $0.name == "Upper B" }) {
            let before = routines[index]
            revs.append(RoutineRev(routineID: before.id, rev: before.rev, items: before.items, at: before.updatedAt, by: .device))
            var items = before.items
            if let pulldown = items.firstIndex(where: { $0.exerciseID == ex("Lat Pulldown").id }) {
                items[pulldown] = item("Lat Pulldown", sets: 4, range: 10...12)
                items.insert(item("Incline Dumbbell Press", range: 8...12), at: pulldown)
            }
            let changed = (calendar.date(byAdding: .day, value: -2, to: today) ?? today).addingTimeInterval(7 * 3600)
            routines[index] = Routine(
                id: before.id, name: before.name, rev: before.rev + 1, items: items,
                updatedAt: TrainingTime.string(changed, zone: calendar.timeZone), updatedBy: .agent)
        }
        let catalog = catalog()
        return Content(
            catalog: catalog, starts: starts(catalog, exercises: exercises, sessions: sessions, sets: sets),
            exercises: exercises, routines: routines, schedule: schedule, sessions: sessions, sets: sets, revs: revs)
    }
}
