import Foundation

// What later steps plug into. Nothing here does anything yet; the shapes
// are fixed so the session code does not change when they arrive.

/// What a workout session measured, to be written on the session record
/// and its sets.
public struct WorkoutMeasurements: Equatable, Sendable {
    public var hkWorkoutUUID: String?
    public var energyKcal: Double?
    public var hrAvg: Double?
    public var hrMin: Double?
    public var hrMax: Double?
    /// Heart rate over each set, by set id.
    public var sets: [String: SetHeartRate] = [:]

    public struct SetHeartRate: Equatable, Sendable {
        public var avg: Double
        public var peak: Double
    }

    public init() {}
}

/// The health side of a session: heart rate while it runs and a workout
/// saved at the end. The Watch's HKWorkoutSession will be one of these;
/// until then `NoWorkoutSession` stands in and every heart figure is empty.
@MainActor
public protocol WorkoutSession: AnyObject {
    /// Beats per minute now. Nil: not known.
    var heartRate: Double? { get }
    func begin(sessionID: String, at: Date)
    /// A set was logged at `at`, having started after the set before it.
    func setLogged(id: String, at: Date)
    /// Ends the workout. Nil: nothing was measured.
    func end(at: Date) async -> WorkoutMeasurements?
    /// The session was thrown away.
    func discard()
}

@MainActor
public final class NoWorkoutSession: WorkoutSession {
    public init() {}
    public var heartRate: Double? { nil }
    public func begin(sessionID: String, at: Date) {}
    public func setLogged(id: String, at: Date) {}
    public func end(at: Date) async -> WorkoutMeasurements? { nil }
    public func discard() {}
}

/// One queued record with its body, ready to send.
public struct SyncRecord: Equatable, Sendable {
    public var type: RecordType
    public var id: String
    /// The record as JSON, in the store's own names.
    public var body: Data
}

public struct SyncAnswer: Equatable, Sendable {
    public var acked: [String] = []
    public var refused: [String: String] = [:]
    public init() {}
}

/// Sends the outbox to the server (`reps` `sync`). Nothing implements it
/// yet: the outbox fills and stays.
public protocol SyncClient: Sendable {
    func send(_ records: [SyncRecord], device: String) async throws -> SyncAnswer
}

/// Where a rest timer shows outside the app: the Live Activity and the
/// notification at zero. All of them are told the end time, never a count.
@MainActor
public protocol RestSurface: AnyObject {
    func restStarted(_ timer: RestTimer, exercise: String, next: String?)
    /// Skipped, replaced or run out with the app in front.
    func restEnded()
}
