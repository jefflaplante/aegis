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
    /// Asked on the watch (a button, the Action button): the iPhone's
    /// session does it, as if tapped there.
    case command(WorkoutCommand)

    // iPhone to watch.
    /// The Training session on the iPhone is over: save the workout, or
    /// with `discard` throw it away.
    case end(at: Date, discard: Bool)
    /// Where the session stands, sent each time it changes.
    case status(WorkoutStatus)

    public static func encode(_ message: WorkoutMessage) -> Data? { try? JSONEncoder().encode(message) }
    public static func decode(_ data: Data) -> WorkoutMessage? { try? JSONDecoder().decode(WorkoutMessage.self, from: data) }
}

/// What the watch can ask of the session on the iPhone.
public enum WorkoutCommand: Codable, Equatable, Sendable {
    /// Log the set in hand as it stands and move on.
    case logSet
    case pause
    case resume
    /// Finish the session, as the header's Finish does.
    case finish
    /// The set in hand takes this weight and these reps (the Digital
    /// Crown, the reps picker).
    case setLoad(weight: Double, reps: Int)

    // The plain ones go as a word, as they always have, so a watch and an
    // iPhone a version apart still understand each other on those.
    private enum Word: String, Codable { case logSet, pause, resume, finish }
    private struct Load: Codable { var setLoad: LoadFigures }
    private struct LoadFigures: Codable { var weight: Double; var reps: Int }

    public init(from decoder: Decoder) throws {
        if let word = try? decoder.singleValueContainer().decode(Word.self) {
            switch word {
            case .logSet: self = .logSet
            case .pause: self = .pause
            case .resume: self = .resume
            case .finish: self = .finish
            }
            return
        }
        let load = try Load(from: decoder)
        self = .setLoad(weight: load.setLoad.weight, reps: load.setLoad.reps)
    }

    public func encode(to encoder: Encoder) throws {
        switch self {
        case .logSet: try Word.logSet.encode(to: encoder)
        case .pause: try Word.pause.encode(to: encoder)
        case .resume: try Word.resume.encode(to: encoder)
        case .finish: try Word.finish.encode(to: encoder)
        case .setLoad(let weight, let reps): try Load(setLoad: LoadFigures(weight: weight, reps: reps)).encode(to: encoder)
        }
    }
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

/// Where a Training session stands, for the watch to show: the exercise
/// and set in hand, the rest, and the session clock. Times are absolute,
/// so the watch counts them down itself.
public struct WorkoutStatus: Codable, Equatable, Sendable {
    public var routine: String
    /// The exercise in hand. Nil: every set is done.
    public var exercise: String?
    /// The set in hand, counted from 1, and how many the exercise has.
    public var set: Int
    public var sets: Int
    /// "100 kg × 8", or "× 8" with no weight.
    public var load: String?
    /// The exercise after this one.
    public var next: String?
    public var logged: Int
    public var planned: Int
    /// Where the session clock counts from (moved on by time paused).
    public var clockStart: Date
    /// The clock's reading while paused; nil while it runs.
    public var pausedElapsed: TimeInterval?
    /// When the rest ends. Nil: not resting.
    public var restEnds: Date?
    /// The set in hand in figures, for the Digital Crown: its weight,
    /// reps, unit ("lb", "kg") and what one step of weight is. Nil from
    /// an iPhone that does not send them.
    public var weight: Double?
    public var reps: Int?
    public var unit: String?
    public var step: Double?
    /// "set 3 of 3" or "warm-up".
    public var setLine: String?

    public init(
        routine: String, exercise: String?, set: Int, sets: Int, load: String?, next: String?, logged: Int, planned: Int,
        clockStart: Date, pausedElapsed: TimeInterval?, restEnds: Date?, weight: Double? = nil, reps: Int? = nil,
        unit: String? = nil, step: Double? = nil, setLine: String? = nil
    ) {
        self.weight = weight
        self.reps = reps
        self.unit = unit
        self.step = step
        self.setLine = setLine
        self.routine = routine
        self.exercise = exercise
        self.set = set
        self.sets = sets
        self.load = load
        self.next = next
        self.logged = logged
        self.planned = planned
        self.clockStart = clockStart
        self.pausedElapsed = pausedElapsed
        self.restEnds = restEnds
    }

    public var isPaused: Bool { pausedElapsed != nil }
}
