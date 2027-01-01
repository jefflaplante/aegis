import AegisCore
import AegisTraining
import Foundation

/// The Training pane's model as the app makes it, without the gateway:
/// AegisKit attaches the sync (`GatewayTrainingTransport`) to what this
/// makes.
@MainActor
public enum FitnessTraining {
    /// The store in Application Support, or, in the demo, invented
    /// sessions in memory. On an iPhone outside the demo the live workout
    /// session (heart rate) comes with it.
    public static func model(demo: Bool, fixture: Bool, person: RecordsPerson = .original) -> TrainingModel {
        #if os(iOS)
        let workout: WorkoutSession? = demo ? nil : PhoneWorkout.shared
        #else
        let workout: WorkoutSession? = nil
        #endif
        return TrainingModel.standard(demo: demo, fixture: fixture, person: person, workout: workout)
    }

    /// The Home Screen widget follows the programme and sessions.
    public static func follow(_ model: TrainingModel) {
        #if os(iOS)
        GlanceWriter.shared.follow(training: model)
        #endif
    }
}

extension TrainingModel {
    /// Demo only (`--demo-training=<screen>`): one of the pane's screens,
    /// for screenshots. `session` starts the next routine, logs a few sets
    /// and leaves a rest running; `summary` shows the last finished session.
    public func openDemoScreen(_ screen: String) {
        let training = self
    switch screen {
    case "session":
        training.start(training.nextRoutine)
        for _ in 0..<3 { training.logSet() }
    case "card":
        // The first set in hand, nothing logged: the raised line shows.
        training.start(training.nextRoutine)
    case "keypad", "keypad-reps", "plates", "change", "change-typed", "change-search", "movement":
        training.start(training.nextRoutine)
        training.logSet()
        training.skipRest()
        training.dismissLastLogged()
        training.demoScreen = screen
    case "rest-full":
        training.start(training.nextRoutine)
        for _ in 0..<2 { training.logSet() }
        training.demoScreen = screen
    case "done-rest":
        // The last set of the first exercise logged: the rest leads to
        // the next exercise.
        training.start(training.nextRoutine)
        while let plan = training.plan, let current = plan.current, current.item == 0 { training.logSet() }
    case "finished":
        training.start(training.nextRoutine)
        for _ in 0..<6 { training.logSet() }
        if let plan = training.plan, plan.items.count > 3 { training.skip(plan.items[3].id) }
        training.finish()
    case "continue":
        // Finished and left: the pane offers to go on with it.
        training.start(training.nextRoutine)
        for _ in 0..<6 { training.logSet() }
        training.finish()
        training.commitFinish()
        training.home()
    case "summary":
        if let last = training.snapshot.finished.first {
            training.open(.summary(sessionID: last.id))
        }
    case "history":
        training.open(.history)
    case "exercise":
        training.open(.history)
        if let first = training.nextRoutine?.items.first { training.open(.exerciseDetail(exerciseID: first.exerciseID)) }
    case "detail":
        training.open(.history)
        if let last = training.snapshot.finished.first { training.open(.sessionDetail(sessionID: last.id)) }
    case "programme":
        training.open(.programme)
    case "routine":
        training.open(.programme)
        training.open(.routineEditor(routineID: training.nextRoutine?.id))
    case "recovery":
        training.open(.recovery)
    case "exercises":
        training.open(.programme)
        training.open(.exercises)
    default:
        break
    }
    }
}
