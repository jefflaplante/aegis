import AegisFitness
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
        guard demoMode || records != nil else { return .nobody() }
        let person = records ?? .original
        // Invented sessions to send, only ever to a test gateway.
        let fixture = TestGateway.current != nil && ProcessInfo.processInfo.arguments.contains("--training-fixture")
        let model = FitnessTraining.model(demo: demoMode, fixture: fixture, person: person)
        trainingModels[demoMode] = model
        #if os(iOS)
        if !demoMode {
            model.attachSync(GatewayTrainingTransport(person: person))
            if trainingReachability == nil {
                let watch = ReachabilityWatch()
                watch.start { [weak self] in Task { @MainActor in self?.syncTraining() } }
                trainingReachability = watch
            }
            if trainingOffered { model.requestSync() }
            FitnessTraining.follow(model)
        }
        #endif
        return model
    }

    /// Sends what the Training pane has waiting and takes the programme
    /// back: when the app comes to the front and when the network returns.
    /// Nothing happens in the demo, with sync off, or before the pane has
    /// been made.
    func syncTraining() {
        guard !demoMode, trainingOffered, let model = trainingModels[false] else { return }
        model.requestSync()
    }

    /// A programme someone sent, opened from Messages or Files. True when
    /// the file is one. It is shown in Training once it is known whose
    /// Training that is, which at a cold start may take the gateway.
    @discardableResult
    func openProgramme(_ url: URL) -> Bool {
        guard SharedProgramme.isProgramme(url) else { return false }
        waitingProgramme = SharedProgramme.read(url)
        showWaitingProgramme()
        return true
    }

    /// Called again whenever who is signed in may have changed.
    func showWaitingProgramme() {
        guard let programme = waitingProgramme, demoMode || records != nil else { return }
        waitingProgramme = nil
        guard trainingOffered else {
            pushNotice("Training is not on for you on this gateway, so the programme was not opened.")
            return
        }
        showSettings = false
        canvasPresented = false
        foodLog = nil
        training().receive(programme)
        programmesShown += 1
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
        training().openDemoScreen(screen)
    }
}
