import Foundation

// The records the training store keeps. The shapes are the server's
// (`reps`): the same names, the same units, so a record can be sent as it
// is stored. Ids are made here (UUID text). Times are RFC 3339 with the
// offset of the device at that moment (`TrainingTime`).

public enum WeightUnit: String, Codable, CaseIterable, Sendable {
    case lb, kg

    /// Kilograms in one of this unit.
    public var kilograms: Double { self == .kg ? 1 : 0.45359237 }

    /// What one press of a stepper adds when the exercise names no step.
    public var defaultStep: Double { self == .kg ? 2.5 : 5 }

    /// An empty barbell, when the exercise names no bar weight.
    public var defaultBar: Double { self == .kg ? 20 : 45 }
}

public enum Equipment: String, Codable, CaseIterable, Sendable {
    case barbell, dumbbell, machine, cable, bodyweight, other

    public var label: String { rawValue.capitalized }
}

public enum ExerciseKind: String, Codable, CaseIterable, Sendable {
    case weightReps = "weight_reps"
    case bodyweightLoad = "bodyweight_load"
    case timed

    public var label: String {
        switch self {
        case .weightReps: return "Weight and reps"
        case .bodyweightLoad: return "Bodyweight plus load"
        case .timed: return "Timed"
        }
    }
}

public enum SetKind: String, Codable, CaseIterable, Sendable {
    case warmup, work, drop, failure

    public var label: String { rawValue.capitalized }
}

public enum WeightRule: String, Codable, CaseIterable, Sendable {
    /// What was lifted last time.
    case last
    /// The weight the routine names.
    case fixed
    /// A share of the best estimated one-rep maximum.
    case pct1RM = "pct_1rm"
}

public enum RecordDevice: String, Codable, Sendable {
    case phone, watch
    case imported = "import"
}

public enum UpdatedBy: String, Codable, Sendable {
    case device, agent, cli
}

public struct Exercise: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var equipment: Equipment
    public var muscles: [String]
    public var kind: ExerciseKind
    /// Logged one side at a time (a single-arm row).
    public var perSide: Bool
    /// Rest after a set, in seconds. Nil: the store's default.
    public var defaultRestS: Int?
    /// What one press of a weight stepper adds, in `stepUnit`. Nil: the
    /// default of the unit the set is entered in.
    public var step: Double?
    /// The unit `step` is in. A set entered in the other unit moves by
    /// that unit's default.
    public var stepUnit: WeightUnit?
    /// The empty bar, for the plate line, in `barUnit`. Read like `step`.
    public var barWeight: Double?
    public var barUnit: WeightUnit?
    public var notes: String
    public var archived: Bool
    public var sourceRef: String?
    public var updatedAt: String

    public init(
        id: String = TrainingID.make(), name: String, equipment: Equipment = .other, muscles: [String] = [],
        kind: ExerciseKind = .weightReps, perSide: Bool = false, defaultRestS: Int? = nil, step: Double? = nil,
        stepUnit: WeightUnit? = nil, barWeight: Double? = nil, barUnit: WeightUnit? = nil, notes: String = "",
        archived: Bool = false, sourceRef: String? = nil, updatedAt: String = TrainingTime.string(Date())
    ) {
        self.id = id
        self.name = name
        self.equipment = equipment
        self.muscles = muscles
        self.kind = kind
        self.perSide = perSide
        self.defaultRestS = defaultRestS
        self.step = step
        self.stepUnit = stepUnit
        self.barWeight = barWeight
        self.barUnit = barUnit
        self.notes = notes
        self.archived = archived
        self.sourceRef = sourceRef
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case id, name, equipment, muscles, kind, step, notes, archived
        case perSide = "per_side"
        case defaultRestS = "default_rest_s"
        case barWeight = "bar_weight"
        case stepUnit = "step_unit"
        case barUnit = "bar_unit"
        case sourceRef = "source_ref"
        case updatedAt = "updated_at"
    }

    /// The step for a set entered in `unit`: the exercise's own when it is
    /// in that unit (or names none), else the unit's default. Never a
    /// converted figure: 5 lb is not offered as 2.27 kg.
    public func step(in unit: WeightUnit) -> Double {
        if let step, step > 0, stepUnit == nil || stepUnit == unit { return step }
        return unit.defaultStep
    }

    public func bar(in unit: WeightUnit) -> Double {
        if let barWeight, barWeight > 0, barUnit == nil || barUnit == unit { return barWeight }
        return unit.defaultBar
    }
}

/// One set a routine asks for. Either `reps`, or a range
/// (`reps_min` to `reps_max`).
public struct SetTarget: Codable, Equatable, Sendable {
    public var kind: SetKind
    public var reps: Int?
    public var repsMin: Int?
    public var repsMax: Int?
    public var weightRule: WeightRule
    /// For `fixed`.
    public var weight: Double?
    public var unit: WeightUnit?
    /// For `pct_1rm`: percent of the best estimated one-rep maximum (80
    /// means 80 %).
    public var pct: Double?

    public init(
        kind: SetKind = .work, reps: Int? = nil, repsMin: Int? = nil, repsMax: Int? = nil,
        weightRule: WeightRule = .last, weight: Double? = nil, unit: WeightUnit? = nil, pct: Double? = nil
    ) {
        self.kind = kind
        self.reps = reps
        self.repsMin = repsMin
        self.repsMax = repsMax
        self.weightRule = weightRule
        self.weight = weight
        self.unit = unit
        self.pct = pct
    }

    enum CodingKeys: String, CodingKey {
        case kind, reps, weight, unit, pct
        case repsMin = "reps_min"
        case repsMax = "reps_max"
        case weightRule = "weight_rule"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decodeIfPresent(SetKind.self, forKey: .kind) ?? .work
        reps = try c.decodeIfPresent(Int.self, forKey: .reps)
        repsMin = try c.decodeIfPresent(Int.self, forKey: .repsMin)
        repsMax = try c.decodeIfPresent(Int.self, forKey: .repsMax)
        weightRule = try c.decodeIfPresent(WeightRule.self, forKey: .weightRule) ?? .last
        weight = try c.decodeIfPresent(Double.self, forKey: .weight)
        unit = try c.decodeIfPresent(WeightUnit.self, forKey: .unit)
        pct = try c.decodeIfPresent(Double.self, forKey: .pct)
    }

    /// "5" or "8-12".
    public var repsText: String {
        if let reps { return "\(reps)" }
        if let repsMin, let repsMax { return repsMin == repsMax ? "\(repsMin)" : "\(repsMin)-\(repsMax)" }
        if let only = repsMin ?? repsMax { return "\(only)" }
        return "-"
    }
}

/// One exercise in a routine.
public struct RoutineItem: Codable, Equatable, Sendable {
    public var exerciseID: String
    public var sets: [SetTarget]
    /// Rest after each set, in seconds. Nil: the exercise's, else the
    /// store's default.
    public var restS: Int?
    /// Items that share a group are done as a superset, a set of each in
    /// turn. Nil or empty: on its own.
    public var group: String?
    public var note: String?

    public init(exerciseID: String, sets: [SetTarget], restS: Int? = nil, group: String? = nil, note: String? = nil) {
        self.exerciseID = exerciseID
        self.sets = sets
        self.restS = restS
        self.group = group
        self.note = note
    }

    enum CodingKeys: String, CodingKey {
        case sets, group, note
        case exerciseID = "exercise_id"
        case restS = "rest_s"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        exerciseID = try c.decode(String.self, forKey: .exerciseID)
        sets = try c.decodeIfPresent([SetTarget].self, forKey: .sets) ?? []
        restS = try c.decodeIfPresent(Int.self, forKey: .restS)
        // Text here; a number from another writer is read as its text.
        if let text = try? c.decodeIfPresent(String.self, forKey: .group) {
            group = text.isEmpty ? nil : text
        } else if let number = try? c.decodeIfPresent(Int.self, forKey: .group) {
            group = "\(number)"
        } else {
            group = nil
        }
        note = try c.decodeIfPresent(String.self, forKey: .note)
    }

    /// "3 x 5" or "1 + 3 x 8-12" (warm-ups first).
    public var summary: String {
        let warmups = sets.filter { $0.kind == .warmup }.count
        let rest = sets.filter { $0.kind != .warmup }
        let reps = rest.first?.repsText ?? "-"
        let same = rest.allSatisfy { $0.repsText == reps }
        let main = same ? "\(rest.count) x \(reps)" : rest.map(\.repsText).joined(separator: ", ")
        return warmups > 0 ? "\(warmups) + \(main)" : main
    }
}

public struct Routine: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    /// Goes up by one on every write; the previous items are kept in
    /// `routine_revs`.
    public var rev: Int
    public var items: [RoutineItem]
    public var note: String
    public var archived: Bool
    public var updatedAt: String
    public var updatedBy: UpdatedBy

    public init(
        id: String = TrainingID.make(), name: String, rev: Int = 1, items: [RoutineItem] = [], note: String = "",
        archived: Bool = false, updatedAt: String = TrainingTime.string(Date()), updatedBy: UpdatedBy = .device
    ) {
        self.id = id
        self.name = name
        self.rev = rev
        self.items = items
        self.note = note
        self.archived = archived
        self.updatedAt = updatedAt
        self.updatedBy = updatedBy
    }

    enum CodingKeys: String, CodingKey {
        case id, name, rev, items, note, archived
        case updatedAt = "updated_at"
        case updatedBy = "updated_by"
    }
}

/// An earlier version of a routine.
public struct RoutineRev: Equatable, Sendable {
    public var routineID: String
    public var rev: Int
    public var items: [RoutineItem]
    public var at: String
    public var by: UpdatedBy

    public init(routineID: String, rev: Int, items: [RoutineItem], at: String, by: UpdatedBy = .device) {
        self.routineID = routineID
        self.rev = rev
        self.items = items
        self.at = at
        self.by = by
    }
}

/// Where a session's records are, as far as this device knows.
public struct SessionSaved: Equatable, Sendable {
    /// Records of the session (itself and its sets) still waiting to go.
    public var waiting: Int
    /// Some of them were refused by the server.
    public var refused: Bool
    /// The server has been sent the session at least once.
    public var sent: Bool
    /// A workout was written to Health for it.
    public var inHealth: Bool

    public init(waiting: Int = 0, refused: Bool = false, sent: Bool = false, inHealth: Bool = false) {
        self.waiting = waiting
        self.refused = refused
        self.sent = sent
        self.inHealth = inHealth
    }

    /// Everything of it has been sent and acknowledged.
    public var onServer: Bool { sent && waiting == 0 }
}

/// The one schedule: the order routines come round in.
public struct Schedule: Codable, Equatable, Sendable {
    /// The record id a schedule is queued under.
    public static let recordID = "schedule"

    public var rotation: [String]
    /// Routine ids pinned to weekdays, keyed "mon" to "sun" as the server
    /// keys them. A day with no pin has no key: the server refuses a
    /// schedule whose pin names no routine, an empty id included.
    public var pins: [String: String]
    public var rev: Int

    public init(rotation: [String] = [], pins: [String: String] = [:], rev: Int = 0) {
        self.rotation = rotation
        self.pins = pins
        self.rev = rev
    }

    public static let weekdays = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]

    /// The key of the weekday `date` falls on. Sunday is 1 for the
    /// calendar; the schedule's week starts on Monday.
    public static func weekday(of date: Date, calendar: Calendar = .current) -> String {
        weekdays[(calendar.component(.weekday, from: date) + 5) % 7]
    }

    /// "Monday" for "mon".
    public static func dayName(_ weekday: String) -> String {
        let names = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
        return weekdays.firstIndex(of: weekday).map { names[$0] } ?? weekday
    }

    /// Pins as an older store kept them ("1" for Monday to "7"), keyed by
    /// weekday name. A key that is neither is dropped.
    public static func namedPins(_ pins: [String: String]) -> [String: String] {
        var out: [String: String] = [:]
        for (key, routine) in pins {
            if weekdays.contains(key) {
                out[key] = routine
            } else if let number = Int(key), (1...7).contains(number) {
                out[weekdays[number - 1]] = routine
            }
        }
        return out
    }
}

public struct SessionRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var routineID: String?
    public var routineRev: Int?
    public var startedAt: String
    /// Nil while it is running.
    public var endedAt: String?
    public var hkWorkoutUUID: String?
    public var note: String
    public var device: RecordDevice
    public var energyKcal: Double?
    public var hrAvg: Double?
    public var hrMin: Double?
    public var hrMax: Double?
    public var sourceRef: String?
    /// A removed session is kept as a tombstone until the server has
    /// heard of it. Its sets go with it.
    public var deleted: Bool

    public init(
        id: String = TrainingID.make(), routineID: String? = nil, routineRev: Int? = nil, startedAt: String,
        endedAt: String? = nil, hkWorkoutUUID: String? = nil, note: String = "", device: RecordDevice = .phone,
        energyKcal: Double? = nil, hrAvg: Double? = nil, hrMin: Double? = nil, hrMax: Double? = nil,
        sourceRef: String? = nil, deleted: Bool = false
    ) {
        self.id = id
        self.routineID = routineID
        self.routineRev = routineRev
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.hkWorkoutUUID = hkWorkoutUUID
        self.note = note
        self.device = device
        self.energyKcal = energyKcal
        self.hrAvg = hrAvg
        self.hrMin = hrMin
        self.hrMax = hrMax
        self.sourceRef = sourceRef
        self.deleted = deleted
    }

    enum CodingKeys: String, CodingKey {
        case id, note, device, deleted
        case routineID = "routine_id"
        case routineRev = "routine_rev"
        case startedAt = "started_at"
        case endedAt = "ended_at"
        case hkWorkoutUUID = "hk_workout_uuid"
        case energyKcal = "energy_kcal"
        case hrAvg = "hr_avg"
        case hrMin = "hr_min"
        case hrMax = "hr_max"
        case sourceRef = "source_ref"
    }

    public var started: Date { TrainingTime.date(startedAt) ?? .distantPast }
    public var ended: Date? { endedAt.flatMap(TrainingTime.date) }
    public var isFinished: Bool { endedAt != nil }
}

public struct SetRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var sessionID: String
    public var exerciseID: String
    /// Place among this exercise's sets in the session, from 1 (warm-ups
    /// included).
    public var ord: Int
    public var kind: SetKind
    /// As entered, in `unit`. Never converted when stored.
    public var weight: Double?
    public var unit: WeightUnit
    public var reps: Int?
    /// For a timed exercise.
    public var seconds: Int?
    /// 6 to 10 in half steps. Nil: not given.
    public var rpe: Double?
    public var doneAt: String?
    /// Seconds between the set before it in the session and this one.
    public var restBeforeS: Int?
    /// Heart rate over the set. Nil until a workout session supplies it.
    public var hrAvg: Double?
    public var hrPeak: Double?
    public var device: RecordDevice
    public var note: String
    /// A removed set is kept as a tombstone.
    public var deleted: Bool
    public var sourceRef: String?

    public init(
        id: String = TrainingID.make(), sessionID: String, exerciseID: String, ord: Int, kind: SetKind = .work,
        weight: Double? = nil, unit: WeightUnit = .lb, reps: Int? = nil, seconds: Int? = nil, rpe: Double? = nil,
        doneAt: String? = nil, restBeforeS: Int? = nil, hrAvg: Double? = nil, hrPeak: Double? = nil,
        device: RecordDevice = .phone, note: String = "", deleted: Bool = false, sourceRef: String? = nil
    ) {
        self.id = id
        self.sessionID = sessionID
        self.exerciseID = exerciseID
        self.ord = ord
        self.kind = kind
        self.weight = weight
        self.unit = unit
        self.reps = reps
        self.seconds = seconds
        self.rpe = rpe
        self.doneAt = doneAt
        self.restBeforeS = restBeforeS
        self.hrAvg = hrAvg
        self.hrPeak = hrPeak
        self.device = device
        self.note = note
        self.deleted = deleted
        self.sourceRef = sourceRef
    }

    enum CodingKeys: String, CodingKey {
        case id, ord, kind, weight, unit, reps, seconds, rpe, device, note, deleted
        case sessionID = "session_id"
        case exerciseID = "exercise_id"
        case doneAt = "done_at"
        case restBeforeS = "rest_before_s"
        case hrAvg = "hr_avg"
        case hrPeak = "hr_peak"
        case sourceRef = "source_ref"
    }

    public var done: Date? { doneAt.flatMap(TrainingTime.date) }
    /// Counts toward history and records: done and not removed.
    public var counts: Bool { !deleted && doneAt != nil }
    public var weightKg: Double { (weight ?? 0) * unit.kilograms }
}

/// What a queued record is, as the server's `sync` names it.
public enum RecordType: String, Codable, CaseIterable, Sendable {
    case exercise, routine, schedule, session, set
}

/// One record waiting to be sent. A record written twice is queued once:
/// what is sent is the record as it stands then.
public struct OutboxEntry: Equatable, Sendable {
    public var recordID: String
    public var type: RecordType
    public var attempts: Int
    public var queuedAt: String
    /// Why the server would not take it. Nil: not refused. A refused
    /// record waits until it is changed or a sync is asked for by hand.
    public var refused: String?
    /// Goes up each time the record is written while it waits, so an
    /// answer about an older copy does not clear the newer one.
    public var gen: Int

    public init(recordID: String, type: RecordType, attempts: Int = 0, queuedAt: String, refused: String? = nil, gen: Int = 0) {
        self.recordID = recordID
        self.type = type
        self.attempts = attempts
        self.queuedAt = queuedAt
        self.refused = refused
        self.gen = gen
    }
}

public enum TrainingID {
    public static func make() -> String { UUID().uuidString.lowercased() }
}

/// RFC 3339 with an offset, as the device sees the time ("2026-03-02T18:05:00-08:00").
public enum TrainingTime {
    public static func string(_ date: Date, zone: TimeZone = .current) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = zone
        let text = formatter.string(from: date)
        // The formatter writes UTC as "Z"; an offset is asked for.
        return text.hasSuffix("Z") ? String(text.dropLast()) + "+00:00" : text
    }

    public static func date(_ text: String) -> Date? {
        if let date = written(text) { return date }
        if let date = plain.date(from: text) { return date }
        return fractional.date(from: text)
    }

    /// The form `string` and the server write, "2026-03-02T18:05:00-08:00"
    /// or with a Z, read digit by digit: every date in the log passes here,
    /// and the formatter takes far longer. Nil for anything else, which is
    /// the formatter's to read or to refuse.
    private static func written(_ text: String) -> Date? {
        var text = text
        return text.withUTF8 { b -> Date? in
            guard b.count == 20 || b.count == 25 else { return nil }
            func number(_ at: Int, _ digits: Int) -> Int? {
                var value = 0
                for i in at..<at + digits {
                    guard b[i] >= 48, b[i] <= 57 else { return nil }
                    value = value * 10 + Int(b[i] - 48)
                }
                return value
            }
            guard b[4] == 45, b[7] == 45, b[10] == 84, b[13] == 58, b[16] == 58,
                  let year = number(0, 4), let month = number(5, 2), let day = number(8, 2),
                  let hour = number(11, 2), let minute = number(14, 2), let second = number(17, 2),
                  year >= 1900, (1...12).contains(month), hour < 24, minute < 60, second < 60 else { return nil }
            let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
            let length = month == 2 ? (leap ? 29 : 28) : [4, 6, 9, 11].contains(month) ? 30 : 31
            guard day >= 1, day <= length else { return nil }
            var offset = 0
            if b.count == 20 {
                guard b[19] == 90 else { return nil }
            } else {
                guard b[19] == 43 || b[19] == 45, b[22] == 58, let hours = number(20, 2), let minutes = number(23, 2),
                      hours < 15, minutes < 60 else { return nil }
                offset = (hours * 60 + minutes) * (b[19] == 45 ? -60 : 60)
            }
            // Days since 1970, counting years from March so that a leap
            // day is a year's last.
            let y = month > 2 ? year : year - 1, m = month > 2 ? month - 3 : month + 9
            let days = y * 365 + y / 4 - y / 100 + y / 400 + (153 * m + 2) / 5 + day - 1 - 719_468
            return Date(timeIntervalSince1970: TimeInterval(days * 86400 + hour * 3600 + minute * 60 + second - offset))
        }
    }

    // Reading only, which the formatter allows from any thread.
    private static let plain: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    private static let fractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
}

public enum SettingKey {
    public static let units = "units"
    public static let defaultRest = "default_rest_s"
    public static let sync = "sync"
    /// The routine revisions the owner has looked at and kept, as JSON
    /// (`{"<routine id>": 3}`). This device's own: never sent.
    public static let programmeSeen = "programme_seen"
}

/// What Config > Training holds.
public struct TrainingSettings: Equatable, Sendable {
    public var units: WeightUnit
    public var defaultRestS: Int
    /// Send sessions to the gateway's reps plugin and take the programme
    /// from it. Off: everything stays on this device.
    public var syncEnabled: Bool

    public init(units: WeightUnit = .lb, defaultRestS: Int = 120, syncEnabled: Bool = true) {
        self.units = units
        self.defaultRestS = defaultRestS
        self.syncEnabled = syncEnabled
    }
}
