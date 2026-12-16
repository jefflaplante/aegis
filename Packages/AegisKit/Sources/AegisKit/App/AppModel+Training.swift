import AegisTraining
import Foundation

// The Training pane (the gym logger, AegisTraining). It has a store of its
// own on this device and no part in the connection: nothing here reads the
// gateway, and nothing in the pane waits for it.

extension AppModel {
    /// The pane's model: the store in Application Support, or, in the
    /// demo, invented sessions in memory. Made on first use and kept.
    func training() -> TrainingModel {
        if let model = trainingModels[demoMode] { return model }
        let model = TrainingModel.standard(demo: demoMode)
        trainingModels[demoMode] = model
        return model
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
        case "summary":
            if let last = training.snapshot.finished.first {
                training.open(.summary(sessionID: last.id))
            }
        case "history":
            training.open(.history)
        case "exercise":
            training.open(.history)
            if let first = training.nextRoutine?.items.first { training.open(.exerciseDetail(exerciseID: first.exerciseID)) }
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
