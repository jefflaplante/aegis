import AegisCore
import AegisFitness
import AegisFood
import AegisTraining
import Foundation

/// The merge as each mode has it. Both reach both copies; each starts
/// only its own syncs, and only for its own copy.
@MainActor
enum MergeSetup {
    private static var made: StoreMerge?

    /// Standalone: its own plugins are open already, and Conduit is
    /// reached with the address and token the app has kept.
    static func standalone(_ standalone: Standalone) -> StoreMerge {
        if let made { return made }
        var hooks = MergeHooks()
        hooks.flush = { await standalone.syncStores() }
        hooks.refresh = {
            await standalone.syncStores()
            await standalone.redraw()
            HealthSync.shared.readAgain()
        }
        hooks.blocked = { workoutRunning(standalone.trainingModel()) }
        hooks.waitingInOther = { (try? waiting(in: StandaloneFiles.support())) ?? 0 }
        hooks.hold = { on in
            standalone.timers.held = on
            // The tailnet node is up for the merge only.
            if !on, SettingsStore.shared.load().endpoint.useTailnet { await TailnetManager.shared.stop() }
        }
        return make(.standalone, LocalMergeEnd(plugins: standalone.plugins), hooks)
    }

    /// Conduit mode: the standalone copy is opened for the merge and
    /// closed after it.
    static func conduit(_ model: AppModel) -> StoreMerge? {
        if let made { return made }
        guard let root = try? StandaloneFiles.root() else { return nil }
        let copy = StandaloneCopy(root: root)
        var hooks = MergeHooks()
        let sync = { @MainActor in
            await FoodBridge.shared.model.sync()
            _ = await model.training().syncNow()
        }
        hooks.flush = sync
        hooks.refresh = {
            await sync()
            HealthSync.shared.readAgain()
        }
        hooks.blocked = { workoutRunning(model.training()) }
        hooks.waitingInOther = { StandaloneFiles.exist ? ((try? waiting(in: root)) ?? 0) : 0 }
        hooks.hold = { on in if !on { await copy.close() } }
        return make(.conduit, LocalMergeEnd(plugins: copy), hooks)
    }

    private static func make(_ mode: MergeSide, _ local: MergeEnd, _ hooks: MergeHooks) -> StoreMerge {
        var hooks = hooks
        hooks.closed = { StandaloneSwitches.closed($0) }
        let merge = StoreMerge(mode: mode, standalone: local, conduit: GatewayMergeEnd(), file: .standard(), hooks: hooks)
        made = merge
        return merge
    }

    private static func workoutRunning(_ training: TrainingModel) -> String? {
        training.plan == nil ? nil : "A workout is running. Finish it first."
    }

    /// What the other mode's food log and training store have not sent,
    /// read from their files. Nothing is sent from here.
    static func waiting(in root: URL) throws -> Int {
        var count = 0
        let food = root.appendingPathComponent("Food/food.sqlite"), training = root.appendingPathComponent("Training/training.sqlite")
        if FileManager.default.fileExists(atPath: food.path) {
            let store = try FoodStore(url: food)
            count += try store.outbox().count + store.actions().count
        }
        if FileManager.default.fileExists(atPath: training.path) {
            let store = try TrainingStore(url: training)
            // With sync off nothing is ever going to be sent.
            if try store.settings().syncEnabled { count += try store.outbox().count }
        }
        return count
    }

    /// Deletes everything standalone keeps on this iPhone. Only from the
    /// owner's second confirmation, in conduit mode.
    static func removeStandalone() async throws {
        guard AegisLaunch.mode == .conduit else { return }
        #if canImport(AegisPlugins)
        await StandaloneCopy(root: try StandaloneFiles.root()).close()
        #endif
        try FileManager.default.removeItem(at: try StandaloneFiles.root())
    }
}
