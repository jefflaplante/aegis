import Foundation

/// What a trainer looks at first: how a client does in the program they
/// train by. Worked out from the client's own store and nothing else, so
/// it is as new as their last file.
struct ClientFigures: Equatable {
    struct Lift: Equatable, Identifiable {
        var id: String
        var name: String
        /// Estimated maximum: the latest, in `unit`.
        var best: Double
        var unit: WeightUnit
        /// Against the first one of the program: 0.08 is 8% more.
        var change: Double
        var series: [OneRMPoint]
    }

    struct Week: Equatable, Identifiable {
        var id: Date
        var done: Int
    }

    /// The program's finished sessions, and how many there should be by now.
    var sessions = 0
    var expected: Int?
    /// The week of the program they are in, from their first session.
    var week: Int?
    var weeks: Int?
    var change: Double?
    /// Average effort of the work sets of the last two weeks trained.
    var effort: Double?
    var lifts: [Lift] = []
    /// The last twelve weeks, oldest first.
    var recent: [Week] = []
    /// Plain observations, no advice.
    var notes: [String] = []
    var lastSession: Date?

    init(
        _ snapshot: TrainingSnapshot, program: TrainerProgram?, lastFile: Date?, now: Date, calendar: Calendar = .current
    ) {
        var monday = calendar
        monday.firstWeekday = 2
        func weekStart(_ date: Date) -> Date { monday.dateInterval(of: .weekOfYear, for: date)?.start ?? date }

        let finished = snapshot.finished
        lastSession = finished.first?.started
        let this = weekStart(now)
        recent = (0..<12).reversed().compactMap { back in
            monday.date(byAdding: .weekOfYear, value: -back, to: this).map { start in
                Week(id: start, done: finished.filter { weekStart($0.started) == start }.count)
            }
        }
        guard let program else { return }
        weeks = program.weeks
        let mine = finished.filter { $0.routineID.map(program.days.contains) ?? false }
        sessions = mine.count
        guard let first = mine.last?.started, let last = mine.first?.started else { return }
        let weeksIn = (monday.dateComponents([.day], from: weekStart(first), to: this).day ?? 0) / 7 + 1
        let week = program.weeks.map { min(weeksIn, $0) } ?? weeksIn
        self.week = max(week, 1)
        expected = program.perWeek.map { $0 * max(week, 1) }

        let ids = Set(mine.map(\.id)), sets = snapshot.sets.filter { ids.contains($0.sessionID) && $0.kind != .warmup }
        var found: [Lift] = []
        for id in Set(sets.map(\.exerciseID)) {
            let series = Records.oneRMSeries(exerciseID: id, in: snapshot, unit: snapshot.settings.units).filter { ids.contains($0.sessionID) }
            guard series.count > 1, let from = series.first, let to = series.last, from.value > 0 else { continue }
            found.append(Lift(
                id: id, name: snapshot.exerciseName(id), best: to.value, unit: to.unit, change: to.value / from.value - 1, series: series))
        }
        // The program's main lifts: the heaviest of those done most.
        lifts = Array(found.sorted { ($0.best, $1.id) > ($1.best, $0.id) }.prefix(4))
        if !lifts.isEmpty { change = lifts.map(\.change).reduce(0, +) / Double(lifts.count) }

        let since = last.addingTimeInterval(-14 * 86_400), lately = Set(mine.filter { $0.started > since }.map(\.id))
        let rpe = sets.filter { lately.contains($0.sessionID) }.compactMap(\.rpe)
        if !rpe.isEmpty { effort = rpe.reduce(0, +) / Double(rpe.count) }

        // Told up to the day of the last file: after it nothing is known.
        let known = lastFile ?? last
        if let days = calendar.dateComponents([.day], from: known, to: now).day, days > 9 { notes.append("No new file for \(days) days.") }
        if let days = calendar.dateComponents([.day], from: last, to: known).day, days > 7 { notes.append("No session in the \(days) days before the last file.") }
        if let perWeek = program.perWeek, let before = monday.date(byAdding: .weekOfYear, value: -1, to: weekStart(known)),
           before >= weekStart(first), week < (program.weeks ?? .max) {
            let done = mine.filter { weekStart($0.started) == before }.count
            if done < perWeek { notes.append("\(done) of \(perWeek) sessions in the last full week.") }
        }
        for lift in lifts {
            let ends = lift.series.suffix(3).map(\.value)
            if ends.count == 3, ends[1] < ends[0], ends[2] < ends[1] { notes.append("\(lift.name): the estimate fell two sessions running.") }
            let times = lift.series.suffix(2).map(\.sessionID)
            let hard = times.map { time in sets.filter { $0.sessionID == time && $0.exerciseID == lift.id }.compactMap(\.rpe).max() ?? 0 }
            if hard.count == 2, hard.allSatisfy({ $0 >= 9.5 }) { notes.append("\(lift.name): RPE 9.5 or more, the last two times.") }
        }
    }

    /// "+8%".
    static func percent(_ change: Double) -> String {
        let whole = Int((change * 100).rounded())
        return whole > 0 ? "+\(whole)%" : "\(whole)%"
    }
}
