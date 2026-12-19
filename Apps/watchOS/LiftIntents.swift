import AegisWatchKit
import AppIntents

// The Action button on Apple Watch Ultra. Set it in Settings > Action
// Button to Workout, App: Aegis. A Training session is started on the
// iPhone; once its workout runs here, each press logs the set in hand,
// and the Action and side buttons together pause and resume. These have
// to live in the watch app itself for watchOS to find them.

/// What the Action button's first press starts. Sessions start on the
/// iPhone, so this only opens Aegis; a running workout is left alone.
struct StartLiftIntent: StartWorkoutIntent {
    static var title: LocalizedStringResource = "Strength session"
    static var suggestedWorkouts: [StartLiftIntent] = [StartLiftIntent()]

    @Parameter(title: "Workout")
    var workoutStyle: LiftStyle

    init() { workoutStyle = .strength }

    var displayRepresentation: DisplayRepresentation {
        LiftStyle.caseDisplayRepresentations[workoutStyle] ?? DisplayRepresentation(title: "Strength")
    }

    func perform() async throws -> some IntentResult { .result() }
}

enum LiftStyle: String, AppEnum {
    case strength

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Workout"
    static var caseDisplayRepresentations: [LiftStyle: DisplayRepresentation] = [
        .strength: DisplayRepresentation(title: "Strength", subtitle: "Training session on the iPhone"),
    ]
}

/// Each press during the workout: log the set in hand and move on.
struct LogSetIntent: AppIntent {
    static var title: LocalizedStringResource = "Log set"

    func perform() async throws -> some IntentResult {
        await MainActor.run { _ = WatchWorkout.shared.command(.logSet) }
        return .result()
    }
}

struct PauseLiftIntent: PauseWorkoutIntent {
    static var title: LocalizedStringResource = "Pause session"

    func perform() async throws -> some IntentResult {
        await MainActor.run { _ = WatchWorkout.shared.command(.pause) }
        return .result()
    }
}

struct ResumeLiftIntent: ResumeWorkoutIntent {
    static var title: LocalizedStringResource = "Resume session"

    func perform() async throws -> some IntentResult {
        await MainActor.run { _ = WatchWorkout.shared.command(.resume) }
        return .result()
    }
}

enum LiftActionButton {
    /// Once the workout runs: the next Action button press logs a set.
    static func arm() {
        Task { try? await StartLiftIntent().donate(result: .result(actionButtonIntent: LogSetIntent())) }
    }
}
