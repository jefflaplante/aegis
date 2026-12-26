import AegisCore
import AegisFitness
import AegisFood
import AegisTraining
import Foundation
import os
#if canImport(AegisPlugins)
import AegisPlugins
#endif

/// Aegis Health's data and what works on it: fuel, reps and vitals inside
/// the app, and the on-device stores beside them. Nothing here reaches a
/// server. One per process, made at launch (`HealthLaunch`) before anything
/// else, so Health sync's background wakes and the quick actions find it.
///
/// Its files are one folder under Application Support: `Health`, or
/// `Health-Sample` for the sample data.
@MainActor
public final class HealthHome: ObservableObject {
    public private(set) static var shared: HealthHome?

    /// The sample data, not the owner's.
    public let sample: Bool
    public let root: URL
    let folders: DataFolders
    public let plugins: LocalPlugins
    public let health: LocalSurface
    public let nutrition: LocalSurface
    public let progress: LocalSurface
    public let timers: LocalTimers
    /// Why the plugins could not be opened, if they could not.
    @Published public private(set) var problem: String?
    /// A restore was confirmed: the app is to be closed and opened again.
    @Published private(set) var restarting = false
    @Published private(set) var backupDue = false

    private static let log = Logger(subsystem: "dev.aegis.client", category: "home")

    /// The tiles each tab shows: the plugins' own lists (their READMEs'
    /// entries), without the agent's and the server's tiles.
    public static let healthTiles = ["today", "sleep", "heart", "activity", "workouts", "body", "vitals", "labs", "trends"]
        .map { LocalSurface.TileSpec(plugin: "vitals", view: $0) }
    public static let nutritionTiles = ["today", "log", "quicklog", "supplements", "checkin", "trend", "week", "expenditure", "phase", "caffeine", "vitamins"]
        .map { LocalSurface.TileSpec(plugin: "fuel", view: $0) }
    public static let progressTiles = ["next", "week", "prs", "lift"]
        .map { LocalSurface.TileSpec(plugin: "reps", view: $0) }

    /// The food log's sheet, wherever it was asked for.
    @Published public var foodLog: FoodLogRequest?

    /// Called first thing at launch: points the stores at their folder, hands
    /// the food log and Health sync their in-app ends, and starts opening
    /// the plugins.
    @discardableResult
    public static func launch(sample: Bool, plugins: LocalPlugins? = nil) -> HealthHome {
        if let shared { return shared }
        let made = HealthHome(sample: sample, plugins: plugins)
        shared = made
        return made
    }

    init(sample: Bool, plugins given: LocalPlugins?) {
        self.sample = sample
        let folders = DataFolders.standard()
        self.folders = folders
        root = sample ? folders.sample : folders.live
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        folders.leaveOutOfBackups()
        // The widgets' files, in the App Group.
        if let glances = GlanceStore.directory { GlanceStore.leaveOutOfBackups(glances) }
        StoreRoot.override = root
        let opening = OpeningPlugins(given: given, dataRoot: root.appendingPathComponent("Plugins", isDirectory: true))
        plugins = opening
        health = LocalSurface(plugins: opening, tiles: Self.healthTiles)
        nutrition = LocalSurface(plugins: opening, tiles: Self.nutritionTiles)
        progress = LocalSurface(plugins: opening, tiles: Self.progressTiles)
        timers = LocalTimers(plugins: opening)
        FitnessHooks.sampleHealth = sample
        FoodBridge.shared.makeGateway = { LocalFoodGateway(plugins: opening) }
        FoodBridge.shared.model.inApp = true
        #if os(iOS)
        // The Home Screen and Lock Screen widgets draw the owner's own
        // figures, never the sample's; and only the owner is reminded.
        if !sample {
            GlanceWriter.shared.follow(food: FoodBridge.shared.model)
            SupplementReminders.register(also: [WaterNudges.category(FoodBridge.shared.model.waterSettings)])
        }
        #endif
        FoodBridge.shared.app = self
        if FoodBridge.shared.logRequested {
            FoodBridge.shared.logRequested = false
            foodLog = FoodLogRequest()
        }
        timers.onChanged = { [weak self] plugin, views in
            Task { await self?.changed(plugin, views: views) }
        }
        Task { [weak self] in
            let failure = await opening.ready()
            if !sample, folders.isTrying {
                // The first launch after a restore: the old set goes once
                // the new one has opened, and comes back if it did not.
                let well = failure == nil && Self.ownStoresOpen()
                folders.opened(well)
                if !well {
                    self?.problem = "The restored data could not be opened. Close \(HostApp.name) and open it again: your data from before the restore comes back."
                    return
                }
            }
            if let failure { self?.problem = failure }
        }
        checkBackup()
        if sample { loadSample() }
    }

    private static func ownStoresOpen() -> Bool {
        do {
            _ = try TrainingStore(url: TrainingStore.defaultURL())
            _ = try FoodStore(url: FoodStore.defaultURL())
            return true
        } catch {
            return false
        }
    }

    // MARK: Backup

    var backup: HealthBackup { HealthBackup(folders: folders, stores: Self.stores) }

    static var stores: any PluginStores {
        #if canImport(AegisPlugins)
        LocalPluginHost.shared
        #else
        NoStores()
        #endif
    }

    func makeBackup() async throws -> URL {
        if let failure = await (plugins as? OpeningPlugins)?.ready() { throw BackupFile.Failure.other(failure) }
        return try await backup.make(
            training: trainingModel().store, food: FoodBridge.shared.model.store, app: HealthSettings.version)
    }

    func recordCounts() async throws -> RecordCounts {
        try await backup.counts(training: trainingModel().store, food: FoodBridge.shared.model.store)
    }

    func restartToRestore() {
        timers.stop()
        restarting = true
    }

    func checkBackup() { backupDue = !sample && BackupReminder().isDue() }

    /// Starts Health sync with its uploads to vitals in the app. With the
    /// sample, every category is on and the readings are invented.
    public func startHealth() {
        HealthSync.shared.start(uploader: LocalHealthUploader(plugins: plugins))
        guard sample else { return }
        HealthSync.shared.setEnabled(true)
        for category in HealthCategory.allCases { HealthSync.shared.setCategory(category, on: true) }
    }

    /// The Training pane's model, syncing with reps in the app.
    public func trainingModel() -> TrainingModel {
        if let made = training { return made }
        let model = FitnessTraining.model(demo: false, fixture: sample)
        model.syncInApp = true
        model.attachSync(LocalTrainingTransport(plugins: plugins))
        model.requestSync()
        if !sample { FitnessTraining.follow(model) }
        training = model
        return model
    }

    private var training: TrainingModel?

    /// The food log's waiting changes, to fuel; then fuel's tiles again.
    public func syncFood() async {
        await FoodBridge.shared.model.sync()
        await nutrition.changed("fuel", views: Self.nutritionTiles.map(\.view))
    }

    /// Everything waiting, to the plugins: the food log, the training
    /// store, Health's new readings.
    public func syncAll() async {
        guard await (plugins as? OpeningPlugins)?.ready() == nil else { return }
        #if os(iOS)
        // The widgets' days move on with the clock.
        if !sample { GlanceWriter.shared.write(food: FoodBridge.shared.model) }
        #endif
        await syncFood()
        if let training { _ = await training.syncNow() }
        await progress.changed("reps", views: Self.progressTiles.map(\.view))
        if HealthSync.shared.status.state.enabled { HealthSync.shared.uploadNow() }
    }

    /// A plugin said these views changed (a timer, a sync): every tab's
    /// tiles of them are drawn again.
    public func changed(_ plugin: String, views: [String]) async {
        for surface in [health, nutrition, progress] { await surface.changed(plugin, views: views) }
    }

    /// The sample: the food log's invented days (queued, so fuel gets them
    /// on the first sync), the training demo (`fixture`), and invented
    /// health readings with every category on.
    private func loadSample() {
        let food = FoodBridge.shared.model
        if food.snapshot.entries.isEmpty { try? FoodDemo.load(into: food.store, queued: true) }
    }
}

extension HealthHome: FoodLogPresenter {
    /// The Home Screen quick action, and a tap on a widget.
    public func openFoodLog(start: String?, route: String?) {
        foodLog = FoodLogRequest(start: start, route: route)
    }

    /// Something was logged outside the sheet (a reminder's button).
    public func refreshFood() {
        Task { await syncFood() }
    }
}

#if !canImport(AegisPlugins)
private struct NoStores: PluginStores {
    func snapshot(to dest: URL) async throws -> [String: [String: Int]] { throw BackupFile.Failure.other("this build has no plugins") }
    func counts() async throws -> [String: [String: Int]] { throw BackupFile.Failure.other("this build has no plugins") }
    func check(_ root: URL, foodsDB: URL?) async throws -> [String: [String: Int]] { throw BackupFile.Failure.other("this build has no plugins") }
}
#endif

/// The plugins, opened once on first use: every call waits for the open.
final class OpeningPlugins: LocalPlugins, @unchecked Sendable {
    private let given: LocalPlugins?
    private let dataRoot: URL
    private let opened: Task<String?, Never>

    init(given: LocalPlugins?, dataRoot: URL) {
        self.given = given
        self.dataRoot = dataRoot
        opened = Task {
            guard given == nil else { return nil }
            #if canImport(AegisPlugins)
            do {
                try FileManager.default.createDirectory(at: dataRoot, withIntermediateDirectories: true)
                try await LocalPluginHost.shared.open(dataRoot: dataRoot, foodsDB: Bundle.main.url(forResource: "foods", withExtension: "db"))
                return nil
            } catch {
                return "The app's data could not be opened: \(error)"
            }
            #else
            return "This build has no plugins in it."
            #endif
        }
    }

    /// Nil once open, or why not.
    func ready() async -> String? { await opened.value }

    private func target() async throws -> LocalPlugins {
        if let given { return given }
        if let failure = await opened.value { throw OpenFailure(reason: failure) }
        #if canImport(AegisPlugins)
        return LocalPluginHost.shared
        #else
        throw OpenFailure(reason: "This build has no plugins in it.")
        #endif
    }

    struct OpenFailure: Error, CustomStringConvertible {
        var reason: String
        var description: String { reason }
    }

    func call(_ plugin: String, _ tool: String, context: Data, args: Data) async throws -> Data {
        try await target().call(plugin, tool, context: context, args: args)
    }

    func view(_ plugin: String, _ view: String, request: Data) async throws -> Data {
        try await target().view(plugin, view, request: request)
    }
}
