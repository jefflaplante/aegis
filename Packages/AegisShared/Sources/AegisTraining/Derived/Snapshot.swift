import Foundation

/// Everything in the store at one moment. The screens draw from this, and
/// the derived figures (records, last numbers, what comes next) are worked
/// out from it and never stored.
public struct TrainingSnapshot: Equatable, Sendable {
    public var exercises: [Exercise] { didSet { index = SnapshotIndex() } }
    public var routines: [Routine] { didSet { index = SnapshotIndex() } }
    public var schedule: Schedule
    public var sessions: [SessionRecord] { didSet { index = SnapshotIndex() } }
    /// Removed sets are not here.
    public var sets: [SetRecord] { didSet { index = SnapshotIndex() } }
    public var settings: TrainingSettings
    /// Records waiting to be sent.
    public var outboxCount: Int
    /// The server's standard movements, in the order it offers them.
    /// Empty until a sync has brought them.
    public var catalog: [CatalogEntry] { didSet { index = SnapshotIndex() } }
    /// First weights the server suggests for catalog movements never logged.
    public var starts: [StartWeight]
    /// The earlier versions of every routine that are kept on this device.
    public var routineRevs: [RoutineRev]
    /// The revision of a routine the owner has looked at and kept, by
    /// routine id: a change up to it is no longer news.
    public var seenRevs: [String: Int]
    /// Made from the records above as it is asked for.
    private(set) var index = SnapshotIndex()

    public init(
        exercises: [Exercise] = [], routines: [Routine] = [], schedule: Schedule = Schedule(),
        sessions: [SessionRecord] = [], sets: [SetRecord] = [], settings: TrainingSettings = TrainingSettings(),
        outboxCount: Int = 0, catalog: [CatalogEntry] = [], starts: [StartWeight] = [], routineRevs: [RoutineRev] = [],
        seenRevs: [String: Int] = [:]
    ) {
        self.catalog = catalog
        self.starts = starts
        self.routineRevs = routineRevs
        self.seenRevs = seenRevs
        self.exercises = exercises
        self.routines = routines
        self.schedule = schedule
        self.sessions = sessions
        self.sets = sets.filter { !$0.deleted }
        self.settings = settings
        self.outboxCount = outboxCount
    }

    public func exercise(_ id: String) -> Exercise? { index.exercise(id, self) }
    public func routine(_ id: String?) -> Routine? { id.flatMap { index.routine($0, self) } }
    public func session(_ id: String) -> SessionRecord? { index.session(id, self) }

    public func exerciseName(_ id: String) -> String { exercise(id)?.name ?? "Unknown exercise" }

    /// Finished sessions, newest first.
    public var finished: [SessionRecord] { index.finished(self) }

    /// A session's sets that count, in the order they were done.
    public func sets(in sessionID: String) -> [SetRecord] { index.sets(ofSession: sessionID, self) }

    /// A session's sets by exercise, exercises in the order first done.
    public func setsByExercise(in sessionID: String) -> [(exerciseID: String, sets: [SetRecord])] {
        var order: [String] = []
        var groups: [String: [SetRecord]] = [:]
        for set in sets(in: sessionID) {
            if groups[set.exerciseID] == nil { order.append(set.exerciseID) }
            groups[set.exerciseID, default: []].append(set)
        }
        return order.map { id in (id, (groups[id] ?? []).sorted { $0.ord < $1.ord }) }
    }

    /// Sets in the order they were done. Each date is read once.
    static func ordered(_ sets: [SetRecord]) -> [SetRecord] {
        let dated: [(at: Date, set: SetRecord)] = sets.map { ($0.done ?? .distantPast, $0) }
        return dated.sorted { a, b in a.at == b.at ? a.set.ord < b.set.ord : a.at < b.at }.map(\.set)
    }
}

/// Weights are compared in kilograms and shown as entered.
public enum Weights {
    public static func convert(_ weight: Double, from: WeightUnit, to: WeightUnit) -> Double {
        from == to ? weight : weight * from.kilograms / to.kilograms
    }

    /// Epley: `w * (1 + reps / 30)`.
    public static func estimated1RM(weight: Double, reps: Int) -> Double {
        weight * (1 + Double(reps) / 30)
    }

    /// Rounds to the nearest multiple of `step`.
    public static func round(_ weight: Double, to step: Double) -> Double {
        guard step > 0 else { return weight }
        return (weight / step).rounded() * step
    }
}

/// How figures are written everywhere in the pane.
public enum Fmt {
    /// "185", "187.5", "42.25".
    public static func number(_ value: Double) -> String {
        let rounded = (value * 100).rounded() / 100
        if rounded == rounded.rounded() { return String(format: "%.0f", rounded) }
        if (rounded * 10).rounded() == rounded * 10 { return String(format: "%.1f", rounded) }
        return String(format: "%.2f", rounded)
    }

    public static func weight(_ value: Double?, _ unit: WeightUnit) -> String {
        guard let value else { return "-" }
        return "\(number(value)) \(unit.rawValue)"
    }

    /// "12,450 lb".
    public static func volume(_ kilograms: Double, in unit: WeightUnit) -> String {
        let value = Weights.convert(kilograms, from: .kg, to: unit)
        return "\(Formatters.volume().string(from: NSNumber(value: value)) ?? number(value)) \(unit.rawValue)"
    }

    /// "52:10", "1:02:10".
    public static func clock(_ seconds: Int) -> String {
        let s = max(0, seconds)
        if s >= 3600 { return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60) }
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    /// "52 min", "1 h 05 min".
    public static func duration(_ seconds: Int) -> String {
        let minutes = max(0, seconds) / 60
        if minutes >= 60 { return String(format: "%d h %02d min", minutes / 60, minutes % 60) }
        return "\(minutes) min"
    }

    /// "185 x 5", "bodyweight x 12", "0:45".
    public static func set(_ set: SetRecord) -> String {
        if let seconds = set.seconds, set.reps == nil { return clock(seconds) }
        let reps = set.reps.map { "\($0)" } ?? "-"
        guard let weight = set.weight, weight > 0 else { return "x \(reps)" }
        return "\(number(weight)) x \(reps)"
    }

    public static func rpe(_ value: Double?) -> String? {
        value.map { "RPE \(number($0))" }
    }

    /// "18:05", on the 24-hour clock.
    public static func time(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    /// "Mon 2 Mar".
    public static func day(_ date: Date, calendar: Calendar = .current) -> String {
        Formatters.day(calendar).string(from: date)
    }
}

/// A formatter takes longer to make than to use, and a list uses one for
/// each row. They are only read from once made, which is allowed from any
/// thread.
private enum Formatters {
    private struct Day: Hashable {
        let calendar: Calendar.Identifier
        let zone: TimeZone
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var days: [Day: DateFormatter] = [:]
    nonisolated(unsafe) private static var volumes: [String: NumberFormatter] = [:]

    static func day(_ calendar: Calendar) -> DateFormatter {
        lock.lock()
        defer { lock.unlock() }
        let key = Day(calendar: calendar.identifier, zone: calendar.timeZone)
        if let made = days[key] { return made }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_GB")
        formatter.dateFormat = "EEE d MMM"
        days[key] = formatter
        return formatter
    }

    /// By locale: its digits follow the phone's.
    static func volume() -> NumberFormatter {
        lock.lock()
        defer { lock.unlock() }
        let key = Locale.current.identifier
        if let made = volumes[key] { return made }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        formatter.groupingSeparator = ","
        formatter.usesGroupingSeparator = true
        volumes[key] = formatter
        return formatter
    }
}
