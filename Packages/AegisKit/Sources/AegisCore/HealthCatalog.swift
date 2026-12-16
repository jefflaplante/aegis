import Foundation

/// The six groups of health data the owner switches on and off, in the
/// order every screen lists them. The names are the ones the vitals
/// plugin stores under.
public enum HealthCategory: String, CaseIterable, Codable, Sendable {
    case activity, heart, sleep, workouts, body, vitals

    public var title: String {
        switch self {
        case .activity: return "Activity"
        case .heart: return "Heart"
        case .sleep: return "Sleep"
        case .workouts: return "Workouts"
        case .body: return "Body"
        case .vitals: return "Vitals"
        }
    }

    /// What the category covers, as the Health sync screen says it.
    public var summary: String {
        switch self {
        case .activity: return "Steps, distance, flights, energy, exercise, stand, rings"
        case .heart: return "Heart rate by hour, resting, walking, variability, VO2 max"
        case .sleep: return "Stages and times for each night"
        case .workouts: return "Type, time, energy, distance, heart rate. No routes"
        case .body: return "Weight and body fat"
        case .vitals: return "Blood oxygen, respiratory rate, wrist temperature, blood pressure"
        }
    }
}

/// How one type of health record is read and sent.
public enum HealthShape: Sendable, Equatable {
    /// A counting type: a sum for each hour and each day.
    case sum
    /// A measured type: lowest, average and highest for each hour and day.
    case stat
    /// A measured type sent as one average a day.
    case dailyAverage
    /// Sent reading by reading, with a value.
    case sample
    /// Sleep spans, reading by reading, with a stage.
    case sleep
    /// Workouts, one record each.
    case workout
}

/// One type of health record. `name` is the wire name.
public struct HealthType: Hashable, Sendable {
    public let name: String
    public let category: HealthCategory
    public let shape: HealthShape
    public let label: String
    /// Whether the phone asks to be woken at once for new data of this
    /// type, or at most hourly.
    public let immediate: Bool

    /// Whether hourly figures are sent for this type.
    public var hasHourly: Bool { shape == .sum || shape == .stat }
    /// Whether the type is sent as single readings.
    public var isSampled: Bool { shape == .sample || shape == .sleep || shape == .workout }

    public static func == (a: HealthType, b: HealthType) -> Bool { a.name == b.name }
    public func hash(into hasher: inout Hasher) { hasher.combine(name) }
}

public enum HealthCatalog {
    private static func type(_ name: String, _ category: HealthCategory, _ shape: HealthShape, _ label: String) -> HealthType {
        // Counting and heart types change all day: hourly is enough. A
        // night, a workout or a weighing is worth an immediate wake.
        let immediate = category == .sleep || category == .workouts || category == .body
        return HealthType(name: name, category: category, shape: shape, label: label, immediate: immediate)
    }

    /// Every type, in category order.
    public static let types: [HealthType] = [
        type("steps", .activity, .sum, "Steps"),
        type("distance_walk_run", .activity, .sum, "Distance"),
        type("flights", .activity, .sum, "Flights"),
        type("active_energy", .activity, .sum, "Active energy"),
        type("exercise_min", .activity, .sum, "Exercise"),
        type("stand_hours", .activity, .sum, "Stand hours"),

        type("heart_rate", .heart, .stat, "Heart rate"),
        type("resting_hr", .heart, .dailyAverage, "Resting heart rate"),
        type("walking_hr", .heart, .dailyAverage, "Walking heart rate"),
        type("hrv_sdnn", .heart, .dailyAverage, "Variability"),
        type("vo2max", .heart, .dailyAverage, "VO2 max"),

        type("sleep", .sleep, .sleep, "Sleep"),

        type("workouts", .workouts, .workout, "Workouts"),

        type("weight", .body, .sample, "Weight"),
        type("body_fat", .body, .sample, "Body fat"),

        type("spo2", .vitals, .dailyAverage, "Blood oxygen"),
        type("resp_rate", .vitals, .dailyAverage, "Respiratory rate"),
        type("wrist_temp", .vitals, .dailyAverage, "Wrist temperature"),
        type("bp_systolic", .vitals, .sample, "Blood pressure (systolic)"),
        type("bp_diastolic", .vitals, .sample, "Blood pressure (diastolic)"),
    ]

    private static let byName = Dictionary(uniqueKeysWithValues: types.map { ($0.name, $0) })

    public static func type(named name: String) -> HealthType? { byName[name] }

    public static func types(in category: HealthCategory) -> [HealthType] {
        types.filter { $0.category == category }
    }

    /// Hourly figures are kept for this many days; older history is sent
    /// as daily figures only.
    public static let hourlyDays = 400
}

/// How far back the first upload goes.
public enum HealthHistory: String, CaseIterable, Codable, Sendable {
    case month, year, everything

    public var title: String {
        switch self {
        case .month: return "30 days"
        case .year: return "1 year"
        case .everything: return "Everything"
        }
    }

    /// The oldest moment the first upload reaches, or nil for no limit.
    public func start(from now: Date) -> Date? {
        switch self {
        case .month: return now.addingTimeInterval(-30 * 86_400)
        case .year: return now.addingTimeInterval(-365 * 86_400)
        case .everything: return nil
        }
    }
}
