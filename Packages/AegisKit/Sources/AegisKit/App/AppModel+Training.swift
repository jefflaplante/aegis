import AegisBackup
import AegisFitness
import AegisTraining
import Foundation

// The Training pane (the gym logger, AegisTraining). It has a store of its
// own on this device and nothing in the pane waits for the gateway. The
// store syncs with the gateway's reps plugin beside it, through a session
// of its own, not the conversation's connection. On the Mac the pane is
// for the programme and the exercises: no session is run there.

extension AppModel {
    /// The pane's model: the store in Application Support, or, in the
    /// demo, invented sessions in memory. Made on first use and kept.
    func training() -> TrainingModel {
        if let model = trainingModels[demoMode] { return model }
        guard demoMode || records != nil else { return Self.forThisDevice(.nobody()) }
        let person = records ?? .original
        // Invented sessions to send, only ever to a test gateway.
        let fixture = TestGateway.current != nil && ProcessInfo.processInfo.arguments.contains("--training-fixture")
        let model = Self.forThisDevice(FitnessTraining.model(demo: demoMode, fixture: fixture, person: person))
        trainingModels[demoMode] = model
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
        return model
    }

    private static func forThisDevice(_ model: TrainingModel) -> TrainingModel {
        #if os(macOS)
        model.logsSessions = false
        #endif
        return model
    }

    /// View > Show Training, on the Mac.
    public func toggleTraining() { trainingToggles += 1 }

    /// Whether it can be shown or put away now: not over Config or a
    /// sheet, and not on a wall display.
    public var canToggleTraining: Bool { trainingOffered && !kiosk && !showSettings && statusSheet == nil }

    /// Sends what the Training pane has waiting and takes the programme
    /// back: when the app comes to the front and when the network returns.
    /// Nothing happens in the demo, with sync off, or before the pane has
    /// been made.
    func syncTraining() {
        guard !demoMode, trainingOffered, let model = trainingModels[false] else { return }
        model.requestSync()
        trainerModels[false]?.requestServerSync()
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

    /// The trainer's clients and programs, beside this person's training.
    /// Asked for only while the trainer tools are on. Nil: it is not known
    /// yet who is signed in.
    func trainer() -> TrainerModel? {
        if let desk = trainerModels[demoMode] { return desk }
        guard demoMode || records != nil else { return nil }
        let desk = TrainerModel.standard(mine: training(), person: records ?? .original, demo: demoMode, first: ClientBackup.settle)
        trainerModels[demoMode] = desk
        if !demoMode { desk?.attachServer(GatewayTrainer(person: records ?? .original)) }
        return desk
    }

    /// Keys for backup files of the clients. A test run does not touch the
    /// Keychain, and forgets them.
    private static let testBackupKeys = BackupKeys(
        secrets: PassingSecrets(), defaults: UserDefaults(suiteName: "dev.aegis.test.\(UUID().uuidString)") ?? .standard)

    /// The clients on this device as a file.
    func clientBackup(_ desk: TrainerModel) -> ClientBackup {
        ClientBackup(folder: desk.folder, keys: TestGateway.current == nil ? ClientBackup.appKeys : Self.testBackupKeys)
    }

    /// Puts an examined file's clients in place of the ones here, and opens
    /// them. Whoever shows a client asks for the desk again.
    func restoreClients(_ desk: TrainerModel) throws {
        try clientBackup(desk).replace(kept: desk.server.isKept)
        trainerModels[false] = nil
        objectWillChange.send()
    }

    /// A progress file someone sent. It waits for Training, which shows
    /// it or offers to turn the trainer tools on.
    func openProgress(_ url: URL) -> Bool {
        guard ProgressInbox.shared.open(url) else { return false }
        guard trainingOffered else {
            pushNotice("Training is not on for you on this gateway, so the progress file was not opened.")
            return true
        }
        showSettings = false
        canvasPresented = false
        foodLog = nil
        programmesShown += 1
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

/// Secrets for as long as the app runs.
private final class PassingSecrets: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var kept: [String: Data] = [:]

    func read(_ name: String) throws -> Data? { lock.withLock { kept[name] } }
    func write(_ data: Data?, _ name: String) throws { lock.withLock { kept[name] = data } }
}
