import Foundation

/// What the iPhone and the watch say to each other about a Training
/// session's workout, over the mirrored HealthKit workout session. The
/// watch runs the workout (heart rate, energy, the workout saved in
/// Health); the iPhone runs the session and tells the watch when it ends.
public enum WorkoutMessage: Codable, Equatable, Sendable {
    // Watch to iPhone.
    /// A heart rate the watch measured.
    case heart(bpm: Double, at: Date)
    /// The workout is over and saved in Health (`uuid` nil: not saved).
    case ended(WorkoutResult)
    /// The watch could not run the workout, in words.
    case failed(String)

    // iPhone to watch.
    /// The Training session on the iPhone is over: save the workout, or
    /// with `discard` throw it away.
    case end(at: Date, discard: Bool)

    public static func encode(_ message: WorkoutMessage) -> Data? { try? JSONEncoder().encode(message) }
    public static func decode(_ data: Data) -> WorkoutMessage? { try? JSONDecoder().decode(WorkoutMessage.self, from: data) }
}

/// What the watch's workout came to.
public struct WorkoutResult: Codable, Equatable, Sendable {
    /// The HKWorkout's id in Health.
    public var uuid: String?
    public var energyKcal: Double?

    public init(uuid: String?, energyKcal: Double?) {
        self.uuid = uuid
        self.energyKcal = energyKcal
    }
}
