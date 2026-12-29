import Foundation

/// One hour or one day of a type, as the health store totals it. Values
/// are in the type's canonical unit.
public struct HealthBucket: Equatable, Sendable {
    public var start: Date
    public var sum: Double?
    public var min: Double?
    public var avg: Double?
    public var max: Double?
    /// When the newest reading in the bucket ended, where known.
    public var latest: Date?

    public init(start: Date, sum: Double? = nil, min: Double? = nil, avg: Double? = nil, max: Double? = nil, latest: Date? = nil) {
        self.start = start
        self.sum = sum
        self.min = min
        self.avg = avg
        self.max = max
        self.latest = latest
    }
}

/// One reading of a type that is sent reading by reading.
public struct HealthReading: Equatable, Sendable {
    public var uuid: String
    public var start: Date
    public var end: Date
    public var value: Double?
    /// Sleep only: in_bed, awake, core, deep, rem or asleep.
    public var stage: String?
    /// watch, phone or other. Never a device's name.
    public var source: String?

    public init(uuid: String, start: Date, end: Date, value: Double? = nil, stage: String? = nil, source: String? = nil) {
        self.uuid = uuid
        self.start = start
        self.end = end
        self.value = value
        self.stage = stage
        self.source = source
    }
}

public struct HealthWorkoutReading: Equatable, Sendable {
    public var uuid: String
    /// A lower-case name such as `outdoor_run`.
    public var activity: String
    public var start: Date
    public var end: Date
    public var duration: Double
    public var energyKcal: Double?
    public var distanceM: Double?
    public var avgHR: Double?
    public var maxHR: Double?

    public init(
        uuid: String, activity: String, start: Date, end: Date, duration: Double,
        energyKcal: Double? = nil, distanceM: Double? = nil, avgHR: Double? = nil, maxHR: Double? = nil
    ) {
        self.uuid = uuid
        self.activity = activity
        self.start = start
        self.end = end
        self.duration = duration
        self.energyKcal = energyKcal
        self.distanceM = distanceM
        self.avgHR = avgHR
        self.maxHR = maxHR
    }
}

/// What the health store says changed for one type since an anchor.
public struct HealthChanges: Equatable, Sendable {
    /// Where the next read starts. Kept only after the server has
    /// acknowledged what this read produced.
    public var anchor: Data?
    /// From the earliest start to the latest end of what was added. For a
    /// type sent as hourly and daily figures, this is the span to total
    /// again.
    public var span: ClosedRange<Date>?
    /// How many readings were added.
    public var added: Int
    /// The added readings, for a type sent reading by reading.
    public var readings: [HealthReading]
    public var workouts: [HealthWorkoutReading]
    /// The ids of readings that were deleted.
    public var deleted: [String]

    public init(
        anchor: Data? = nil, span: ClosedRange<Date>? = nil, added: Int = 0,
        readings: [HealthReading] = [], workouts: [HealthWorkoutReading] = [], deleted: [String] = []
    ) {
        self.anchor = anchor
        self.span = span
        self.added = added
        self.readings = readings
        self.workouts = workouts
        self.deleted = deleted
    }

    public var isEmpty: Bool { added == 0 && deleted.isEmpty }
}

public enum HealthSourceError: Error, Equatable {
    /// The phone is locked: the health store cannot be read until it is
    /// unlocked.
    case locked
    case failed(String)
}

/// The health store, as the sync reads it. The iPhone app answers from
/// HealthKit; tests answer from invented readings.
public protocol HealthSource: Sendable {
    /// What was added (starting at or after `start`) and deleted since
    /// `anchor`. With no anchor: everything starting at or after `start`.
    func changes(of type: HealthType, since anchor: Data?, from start: Date) async throws -> HealthChanges
    /// Totals for each hour (or each day) from `start` up to `end`. Hours
    /// and days with no readings are left out.
    func buckets(of type: HealthType, from start: Date, to end: Date, hourly: Bool) async throws -> [HealthBucket]
    /// The activity rings of each day from `start` up to `end`.
    func rings(from start: Date, to end: Date) async throws -> [HealthBatch.Rings]
    /// The oldest reading the app is allowed to see.
    func earliest() async -> Date?
}

/// What one upload came back with.
public struct HealthReceipt: Equatable, Sendable {
    public var ack: HealthAck
    /// Seconds spent bringing the connection (the tailnet node) up.
    public var connectSeconds: Double
    /// Seconds from sending the request to reading the answer.
    public var uploadSeconds: Double

    public init(ack: HealthAck, connectSeconds: Double = 0, uploadSeconds: Double = 0) {
        self.ack = ack
        self.connectSeconds = connectSeconds
        self.uploadSeconds = uploadSeconds
    }
}

public enum HealthUploadError: Error, Equatable {
    /// No gateway address or token on this device.
    case notConfigured
    /// The server will not take this batch, and sending it again cannot
    /// help (400, 413, 422).
    case refused(String)
    /// The token may not upload (403).
    case notAllowed
    /// The gateway has no plugin that takes health uploads (404).
    case noPlugin
    /// Too many uploads: wait this many seconds (429).
    case busy(retryAfter: Double)
    /// The gateway could not be reached, or could not answer just now.
    case unreachable(String)

    public var message: String {
        switch self {
        case .notConfigured: return HostApp.words("Set the gateway address and token in Config first.", local: "The health store is not open.")
        case .refused(let reason): return HostApp.words("The server refused the upload: \(reason)", local: "The readings could not be kept: \(reason)")
        case .notAllowed: return "The gateway does not take health data from this device. Whoever runs it can check the device's token role and the tool policy for plugin.vitals.ingest."
        case .noPlugin: return "This gateway takes no health uploads. It needs the vitals plugin with ingest set."
        case .busy: return "The gateway is taking uploads more slowly. The rest follows shortly."
        case .unreachable(let reason): return HostApp.words("The gateway could not be reached: \(reason)", local: "The health store did not answer: \(reason)")
        }
    }
}

/// Posts one encoded batch to the gateway.
public protocol HealthUploader: Sendable {
    func upload(_ body: Data) async throws -> HealthReceipt
}
