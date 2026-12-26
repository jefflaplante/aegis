import Foundation

/// Times on the wire carry the phone's own offset, so the server keeps the
/// day the owner lived, whatever zone they were in.
public enum HealthStamp {
    /// `date` as RFC 3339 with the offset given, e.g.
    /// `2026-01-06T09:00:00-08:00`.
    public static func string(_ date: Date, offsetSeconds: Int) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: offsetSeconds) ?? TimeZone(secondsFromGMT: 0)!
        let p = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let sign = offsetSeconds < 0 ? "-" : "+"
        let minutes = abs(offsetSeconds) / 60
        return String(
            format: "%04d-%02d-%02dT%02d:%02d:%02d%@%02d:%02d",
            p.year ?? 0, p.month ?? 0, p.day ?? 0, p.hour ?? 0, p.minute ?? 0, p.second ?? 0,
            sign, minutes / 60, minutes % 60)
    }

    /// The calendar day of `date` at the offset given, as `YYYY-MM-DD`.
    public static func day(_ date: Date, offsetSeconds: Int) -> String {
        String(string(date, offsetSeconds: offsetSeconds).prefix(10))
    }
}

/// One upload to the vitals plugin (version 1 of its batch format). Values
/// are in canonical units: metres, kilograms, kcal, minutes, bpm, ms,
/// percent as 0 to 100, degrees Celsius.
public struct HealthBatch: Encodable, Equatable, Sendable {
    public struct Hourly: Encodable, Equatable, Sendable {
        public var type: String
        public var start: String
        public var offsetMin: Int
        public var sum: Double?
        public var min: Double?
        public var avg: Double?
        public var max: Double?
        public var n: Int?
        public var at: String?
        public var clear: Bool?

        enum CodingKeys: String, CodingKey {
            case type, start, sum, min, avg, max, n, at, clear
            case offsetMin = "offset_min"
        }
    }

    public struct Daily: Encodable, Equatable, Sendable {
        public var type: String
        public var day: String
        public var sum: Double?
        public var min: Double?
        public var avg: Double?
        public var max: Double?
        public var n: Int?
        public var at: String?
        public var clear: Bool?
    }

    public struct Rings: Encodable, Equatable, Sendable {
        public var day: String
        public var move: Double
        public var moveGoal: Double
        public var exercise: Double
        public var exerciseGoal: Double
        public var stand: Double
        public var standGoal: Double

        public init(day: String, move: Double, moveGoal: Double, exercise: Double, exerciseGoal: Double, stand: Double, standGoal: Double) {
            self.day = day
            self.move = move
            self.moveGoal = moveGoal
            self.exercise = exercise
            self.exerciseGoal = exerciseGoal
            self.stand = stand
            self.standGoal = standGoal
        }

        enum CodingKeys: String, CodingKey {
            case day, move, exercise, stand
            case moveGoal = "move_goal"
            case exerciseGoal = "exercise_goal"
            case standGoal = "stand_goal"
        }
    }

    public struct Sample: Encodable, Equatable, Sendable {
        public var uuid: String
        public var type: String
        public var start: String
        public var end: String
        public var value: Double?
        public var stage: String?
        public var source: String?
    }

    public struct Workout: Encodable, Equatable, Sendable {
        public var uuid: String
        public var activity: String
        public var start: String
        public var end: String
        public var durationS: Double
        public var energyKcal: Double?
        public var distanceM: Double?
        public var avgHR: Double?
        public var maxHR: Double?

        enum CodingKeys: String, CodingKey {
            case uuid, activity, start, end
            case durationS = "duration_s"
            case energyKcal = "energy_kcal"
            case distanceM = "distance_m"
            case avgHR = "avg_hr"
            case maxHR = "max_hr"
        }
    }

    public var v = 1
    public var batchID: String
    public var device = "iPhone"
    public var localeUnits: String
    public var hourly: [Hourly] = []
    public var daily: [Daily] = []
    public var rings: [Rings] = []
    public var samples: [Sample] = []
    public var workouts: [Workout] = []
    public var deleted: [String] = []

    enum CodingKeys: String, CodingKey {
        case v, device, hourly, daily, rings, samples, workouts, deleted
        case batchID = "batch_id"
        case localeUnits = "locale_units"
    }

    public init(batchID: String = UUID().uuidString, localeUnits: String = "us") {
        self.batchID = batchID
        self.localeUnits = localeUnits
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(v, forKey: .v)
        try c.encode(batchID, forKey: .batchID)
        try c.encode(device, forKey: .device)
        try c.encode(localeUnits, forKey: .localeUnits)
        if !hourly.isEmpty { try c.encode(hourly, forKey: .hourly) }
        if !daily.isEmpty { try c.encode(daily, forKey: .daily) }
        if !rings.isEmpty { try c.encode(rings, forKey: .rings) }
        if !samples.isEmpty { try c.encode(samples, forKey: .samples) }
        if !workouts.isEmpty { try c.encode(workouts, forKey: .workouts) }
        if !deleted.isEmpty { try c.encode(deleted, forKey: .deleted) }
    }

    /// How many records the batch carries.
    public var count: Int {
        hourly.count + daily.count + rings.count + samples.count + workouts.count + deleted.count
    }

    public var isEmpty: Bool { count == 0 }

    /// The batch as the bytes that are posted.
    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    /// The batch as one or more batches, each no larger than `maxBytes`
    /// when encoded. A batch that is too large is cut in half, list by
    /// list, until every piece fits. A piece of one record that still does
    /// not fit is returned as it is: the server refuses it.
    public func split(maxBytes: Int) throws -> [HealthBatch] {
        if try encoded().count <= maxBytes || count <= 1 { return [self] }
        var first = HealthBatch(localeUnits: localeUnits)
        var second = HealthBatch(localeUnits: localeUnits)
        func halve<T>(_ list: [T]) -> ([T], [T]) {
            let middle = (list.count + 1) / 2
            return (Array(list[..<middle]), Array(list[middle...]))
        }
        (first.hourly, second.hourly) = halve(hourly)
        (first.daily, second.daily) = halve(daily)
        (first.rings, second.rings) = halve(rings)
        (first.samples, second.samples) = halve(samples)
        (first.workouts, second.workouts) = halve(workouts)
        (first.deleted, second.deleted) = halve(deleted)
        return try [first, second].filter { !$0.isEmpty }.flatMap { try $0.split(maxBytes: maxBytes) }
    }
}

/// What the vitals plugin answers to a batch.
public struct HealthAck: Decodable, Equatable, Sendable {
    /// The store's own id. A different id means a different (or wiped and
    /// recreated) store: everything is sent again.
    public var store: String
    public var accepted: Int
    public var dropped: Int
    /// Which categories the server takes. One that is off here is no
    /// longer read on the phone.
    public var categories: [String: Bool]
    /// A counter per category that goes up when the owner wipes it on the
    /// server: its history is then sent again.
    public var epochs: [String: Int]

    public init(store: String, accepted: Int = 0, dropped: Int = 0, categories: [String: Bool] = [:], epochs: [String: Int] = [:]) {
        self.store = store
        self.accepted = accepted
        self.dropped = dropped
        self.categories = categories
        self.epochs = epochs
    }

    enum CodingKeys: String, CodingKey { case store, accepted, dropped, categories, epochs }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        store = try c.decodeIfPresent(String.self, forKey: .store) ?? ""
        accepted = try c.decodeIfPresent(Int.self, forKey: .accepted) ?? 0
        dropped = try c.decodeIfPresent(Int.self, forKey: .dropped) ?? 0
        categories = try c.decodeIfPresent([String: Bool].self, forKey: .categories) ?? [:]
        epochs = try c.decodeIfPresent([String: Int].self, forKey: .epochs) ?? [:]
    }
}
