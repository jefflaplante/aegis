import AegisTraining
import Foundation

// The Training pane (the gym logger, AegisTraining). It has a store of its
// own on this device and nothing in the pane waits for the gateway. On an
// iPhone the store syncs with the gateway's reps plugin beside it, through
// a session of its own, not the conversation's connection.

extension AppModel {
    /// The pane's model: the store in Application Support, or, in the
    /// demo, invented sessions in memory. Made on first use and kept.
    func training() -> TrainingModel {
        if let model = trainingModels[demoMode] { return model }
        // Invented sessions to send, only ever to a test gateway.
        let fixture = TestGateway.current != nil && ProcessInfo.processInfo.arguments.contains("--training-fixture")
        #if os(iOS)
        let workout: WorkoutSession? = demoMode ? nil : PhoneWorkout.shared
        #else
        let workout: WorkoutSession? = nil
        #endif
        let model = TrainingModel.standard(demo: demoMode, fixture: fixture, workout: workout)
        trainingModels[demoMode] = model
        #if os(iOS)
        if !demoMode {
            model.attachSync(GatewayTrainingTransport())
            if trainingReachability == nil {
                let watch = ReachabilityWatch()
                watch.start { [weak self] in Task { @MainActor in self?.syncTraining() } }
                trainingReachability = watch
            }
            model.requestSync()
            // The Home Screen widget follows the programme and sessions.
            GlanceWriter.shared.follow(training: model)
        }
        #endif
        return model
    }

    /// Sends what the Training pane has waiting and takes the programme
    /// back: when the app comes to the front and when the network returns.
    /// Nothing happens in the demo, with sync off, or before the pane has
    /// been made.
    func syncTraining() {
        guard !demoMode, let model = trainingModels[false] else { return }
        model.requestSync()
    }

    /// Demo only (`--demo-training=<screen>`): opens the pane on one of
    /// its screens, for screenshots. `session` starts the next routine,
    /// logs a few sets and leaves a rest running; `summary` shows the
    /// last finished session.
    func openDemoTraining(screen: String?) {
        guard demoMode else { return }
        // The demo's relay banner would cover the pane tabs.
        relayInbox.remove("demo-relay")
        guard let screen else { return }
        let training = training()
        switch screen {
        case "session":
            training.start(training.nextRoutine)
            for _ in 0..<3 { training.logSet() }
        case "card":
            // The first set in hand, nothing logged: the raised line shows.
            training.start(training.nextRoutine)
        case "keypad", "keypad-reps", "plates", "change", "change-typed", "change-search":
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
        case "exercises":
            training.open(.programme)
            training.open(.exercises)
        default:
            break
        }
    }
}
