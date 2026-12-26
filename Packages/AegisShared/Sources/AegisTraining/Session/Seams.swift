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
    /// The session changed (see the extension).
    func sessionChanged(_ state: LiveSessionState?)
}

/// The set in hand, for the Lock Screen and the Dynamic Island: what to
/// lift, and the rest when one runs. The Live Activity is drawn from this
/// alone.
public struct LiveSessionState: Codable, Hashable, Sendable {
    public var routine: String
    /// Nil: every set is done.
    public var exercise: String?
    /// "set 3 of 3", "warm-up".
    public var setLine: String
    public var weight: Double
    public var unit: WeightUnit
    /// Reps, or seconds for a timed exercise.
    public var reps: Int
    public var timed: Bool
    /// What −5 takes off, in `unit`.
    public var step: Double
    public var restStart: Date?
    public var restEnd: Date?
    /// "Barbell Row · 140 × 8", the exercise after this one.
    public var next: String?
    public var logged: Int
    public var planned: Int
    public var paused: Bool

    public init(
        routine: String, exercise: String?, setLine: String, weight: Double, unit: WeightUnit, reps: Int, timed: Bool,
        step: Double, restStart: Date?, restEnd: Date?, next: String?, logged: Int, planned: Int, paused: Bool
    ) {
        self.routine = routine
        self.exercise = exercise
        self.setLine = setLine
        self.weight = weight
        self.unit = unit
        self.reps = reps
        self.timed = timed
        self.step = step
        self.restStart = restStart
        self.restEnd = restEnd
        self.next = next
        self.logged = logged
        self.planned = planned
        self.paused = paused
    }

    /// "180 lb × 5", "× 12", "0:45".
    public var load: String {
        if timed { return Fmt.clock(reps) }
        return weight > 0 ? "\(Fmt.weight(weight, unit)) × \(reps)" : "× \(reps)"
    }

    /// "Bench Press · set 3 of 3".
    public var title: String { exercise.map { "\($0) · \(setLine)" } ?? "All sets done" }
}

extension RestSurface {
    /// The session changed: the set in hand, a rest begun or over. Nil:
    /// no session any more. Only the Live Activity draws it.
    public func sessionChanged(_ state: LiveSessionState?) {}
}

/// What the Lock Screen's buttons ask of the running session. The app
/// sets `handler` as it starts; the intents call it in the app's process.
@MainActor
public enum TrainingLiveControl {
    public enum Action: String, Sendable {
        case logSet, weightDown, repsDown
    }

    public static var handler: ((Action) -> Void)?

    public static func perform(_ action: Action) {
        handler?(action)
    }
}
