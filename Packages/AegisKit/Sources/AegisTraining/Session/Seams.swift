import AegisCore
import Foundation

// What the app plugs in: the workout that measures a session (on an
// iPhone, a watch workout mirrored to it, or the iPhone's own record in
// Health). The module itself knows nothing of HealthKit.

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

    /// Heart rate over the session and over each set, from the beats
    /// measured while it ran. A set's window runs from the set before it
    /// (or the start) to the moment it was logged. Nil figures where no
    /// beat fell.
    public static func heart(
        _ beats: [(at: Date, bpm: Double)], start: Date, end: Date, sets: [(id: String, at: Date)]
    ) -> WorkoutMeasurements {
        var result = WorkoutMeasurements()
        let inSession = beats.filter { $0.at >= start && $0.at <= end }.map(\.bpm)
        if !inSession.isEmpty {
            result.hrAvg = (inSession.reduce(0, +) / Double(inSession.count)).rounded()
            result.hrMin = inSession.min()
            result.hrMax = inSession.max()
        }
        var from = start
        for set in sets.sorted(by: { $0.at < $1.at }) {
            let window = beats.filter { $0.at > from && $0.at <= set.at }.map(\.bpm)
            if let peak = window.max() {
                result.sets[set.id] = SetHeartRate(avg: (window.reduce(0, +) / Double(window.count)).rounded(), peak: peak)
            }
            from = set.at
        }
        return result
    }
}

/// The health side of a session: heart rate while it runs and a workout
/// saved at the end. Where nothing measures, `NoWorkoutSession` stands in
/// and every heart figure is empty.
@MainActor
public protocol WorkoutSession: AnyObject {
    /// Beats per minute now. Nil: not known.
    var heartRate: Double? { get }
    /// Called when `heartRate` changes, so the screen can follow.
    var changed: (() -> Void)? { get set }
    /// Called with what the watch asks the session to do.
    var commanded: ((WorkoutCommand) -> Void)? { get set }
    func begin(sessionID: String, at: Date)
    func pause(at: Date)
    func resume(at: Date)
    /// A set was logged at `at`, having started after the set before it.
    func setLogged(id: String, at: Date)
    /// Ends the workout. Nil: nothing was measured.
    func end(at: Date) async -> WorkoutMeasurements?
    /// The session was thrown away.
    func discard()
    /// Where the session stands now, for a watch to show.
    func show(_ status: WorkoutStatus)
    /// A finished session was removed: so is the workout it saved.
    func removeSaved(workoutUUID: String)
}

@MainActor
public final class NoWorkoutSession: WorkoutSession {
    public init() {}
    public var heartRate: Double? { nil }
    public var changed: (() -> Void)?
    public var commanded: ((WorkoutCommand) -> Void)?
    public func begin(sessionID: String, at: Date) {}
    public func pause(at: Date) {}
    public func resume(at: Date) {}
    public func setLogged(id: String, at: Date) {}
    public func end(at: Date) async -> WorkoutMeasurements? { nil }
    public func discard() {}
    public func show(_ status: WorkoutStatus) {}
    public func removeSaved(workoutUUID: String) {}
}

/// Where a rest timer shows outside the app: the Live Activity and the
/// notification at zero. All of them are told the end time, never a count.
@MainActor
public protocol RestSurface: AnyObject {
    func restStarted(_ timer: RestTimer, exercise: String, next: String?)
    /// Skipped, replaced or run out with the app in front.
    func restEnded()
}
