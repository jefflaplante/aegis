import AegisBackup
import AegisCore
import AegisFitness
import AegisFood
import AegisTraining
import Foundation
import os
import SwiftUI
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
    let coach: Coach
    /// Why the plugins could not be opened, if they could not.
    @Published public private(set) var problem: String?
    /// A restore was confirmed: the app is to be closed and opened again.
    @Published private(set) var restarting = false
    @Published private(set) var backupDue = false

    private static let log = Logger(subsystem: "dev.aegis.client", category: "home")

    /// The tiles each tab shows: the plugins' own lists (their READMEs'
    /// entries, and what those leave out because Conduit shows at most 12
    /// tiles of a plugin). `untiled` names every view not in a list.
    public static let healthTiles = ["today", "sleep", "heart", "activity", "workouts", "body", "vitals", "labs", "trends"]
        .map { LocalSurface.TileSpec(plugin: "vitals", view: $0) }
    public static let nutritionTiles = ["today", "log", "quicklog", "water", "supplements", "checkin", "trend", "week", "expenditure", "phase", "caffeine", "vitamins", "after_drinking"]
        .map { LocalSurface.TileSpec(plugin: "fuel", view: $0) }
    public static let progressTiles = ["next", "week", "prs", "lift"]
        .map { LocalSurface.TileSpec(plugin: "reps", view: $0) }

    /// The plugins' views that are no tile here, and why. A test holds the
    /// lists and this one against the plugins' manifests, so that a new
    /// view is not forgotten.
    static let untiled = [
        "vitals.sync": "how collected data is shared; Settings has the categories and the coach's access",
    ]

    /// The food log's sheet, wherever it was asked for.
    @Published public var foodLog: FoodLogRequest?
    /// What the coach opens with once the food log's sheet has gone.
    var coachNext: CoachStart?
    private let dictation = Dictation()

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
        coach = Coach(
            engine: Self.coachEngine, keys: KeychainCoachKey(), plugins: opening,
            folder: sample ? folders.coachSample : folders.coach,
            also: [sample ? folders.coach : folders.coachSample])
        if !sample, folders.isTrying { coach.storeWasReplaced() }
        FitnessHooks.sampleHealth = sample
        FoodBridge.shared.makeGateway = { _ in LocalFoodGateway(plugins: opening) }
        FoodBridge.shared.model.inApp = true
        FoodBridge.wire(FoodBridge.shared.model, demo: sample)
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
        for surface in [health, nutrition, progress] {
            surface.onWrote = { [weak self] plugin in await self?.takeOver(plugin) }
        }
        coach.prepare = { [weak self] in await self?.syncRecords() }
        coach.onChanged = { [weak self] plugin, views in await self?.coachChanged(plugin, views: views) }
        coach.onSwitched = { [weak self] _ in self?.offerCoachOnGoal() }
        coach.clientFolders = { [folders.live, folders.sample].flatMap { TrainerStore.coachFolders(in: $0.appendingPathComponent(TrainerStore.folder)) } }
        offerCoachOnGoal()
        // A label's photo, to the coach: offered without a key too, and then
        // the screen that sets the coach up comes first. Sent only from there.
        FoodBridge.shared.model.askAssistant = (
            name: { "the coach" },
            send: { [weak self] photo, request in self?.askCoach(photo: photo, request) }
        )
        if !sample {
            FoodBridge.shared.model.dictation = (
                start: { [dictation] in try await dictation.start() },
                stop: { [dictation] in await dictation.stop() }
            )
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
            if let failure { self?.problem = failure } else if !sample { await self?.beginFood() }
        }
        checkBackup()
        if sample { loadSample() }
    }

    /// fuel begins with its author's diet; a new owner of this app has none
    /// until they choose one.
    private func beginFood() async {
        struct Status: Decodable {
            struct Kept: Decodable { var seq: Int }
            var data: Kept
        }
        let owner = Data(#"{"origin":"device","principal":"owner"}"#.utf8)
        guard let raw = try? await plugins.call("fuel", "status", context: owner, args: Data("{}".utf8)),
            let status = try? JSONDecoder().decode(Status.self, from: raw), status.data.seq == 0
        else { return }
        _ = try? await plugins.call("fuel", "settings_set", context: owner, args: Data(#"{"diet":"none"}"#.utf8))
        await syncFood()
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

    // MARK: Coach

    static var coachEngine: any CoachEngine {
        #if canImport(AegisPlugins)
        GoCoach()
        #else
        NoCoach()
        #endif
    }

    /// The food log's goal screen asks the coach only while there is one.
    private func offerCoachOnGoal() {
        guard coach.isOn else {
            FoodBridge.shared.model.askCoach = nil
            return
        }
        FoodBridge.shared.model.askCoach = { [coach] close in
            AnyView(CoachSheet(coach: coach, start: CoachStart(question: CoachStart.target), onClose: close))
        }
    }

    /// Closes the food log, and leaves the photo with its request in the
    /// coach's message box, where the owner sends it.
    private func askCoach(photo: Data, _ request: String) {
        coachNext = CoachStart(question: request, photo: photo)
        foodLog = nil
    }

    /// What was just logged, to the plugins, so that the coach reads it.
    func syncRecords() async {
        await FoodBridge.shared.model.sync()
        if let training { _ = await training.syncNow() }
    }

    /// The coach changed something: the app's own stores take it over, and
    /// the tiles are drawn again.
    private func coachChanged(_ plugin: String, views: [String]) async {
        await takeOver(plugin)
        await changed(plugin, views: views)
    }

    /// A plugin was written to by a tap on a tile or by the coach: the
    /// app's own store of its records takes that over.
    private func takeOver(_ plugin: String) async {
        switch plugin {
        case "fuel": await FoodBridge.shared.model.takeOver()
        case "reps": _ = await trainingModel().syncNow()
        default: break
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
        let plugins = plugins
        HealthSync.shared.start { _ in LocalHealthUploader(plugins: plugins) }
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

    /// The trainer's clients and programs, asked for only while the
    /// trainer tools are on. Nothing of them goes to the plugins.
    func trainer() -> TrainerModel? {
        if let trainerModel { return trainerModel }
        trainerModel = TrainerModel.standard(mine: trainingModel(), sample: sample)
        return trainerModel
    }

    private var trainerModel: TrainerModel?

    /// Clients are on this device and nowhere else: a week without a
    /// backup is long.
    func clientsNotBackedUp(_ open: @escaping () -> Void) -> TrainerNotice? {
        guard !sample else { return nil }
        let days = BackupReminder().made.map { Int(Date().timeIntervalSince($0) / 86_400) }
        guard days ?? .max > 7 else { return nil }
        return TrainerNotice(
            text: "\(days.map { "Last backup \($0) days ago." } ?? "There is no backup yet.") Without one, a lost \(HostApp.device) loses your clients.",
            button: "Back up", action: open)
    }

    /// The food log's waiting changes, to fuel; then fuel's tiles again.
    public func syncFood() async {
        await FoodBridge.shared.model.syncAfresh()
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
        if !sample { await FoodBridge.readHealth() }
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
        refreshFood()
    }

    /// Something was logged outside the sheet (a reminder's button).
    public func refreshFood() {
        Task {
            if !sample { await FoodBridge.readHealth() }
            await syncFood()
            await FoodBridge.shared.model.rescheduleReminders()
        }
    }
}

#if !canImport(AegisPlugins)
private struct NoCoach: CoachEngine {
    private let no = Data(#"{"ok":false,"error":"this build has no plugins"}"#.utf8)
    func open(_ request: Data) async -> Data { no }
    func tell(_ handle: Int64, client: Data) async -> Data { no }
    func send(_ handle: Int64, text: String, photo: Data?, now: String) async -> Data { no }
    func next(_ handle: Int64, wait: TimeInterval) async -> Data { no }
    func decide(_ handle: Int64, item: String, accept: Bool) async -> Data { no }
    func undo(_ handle: Int64, item: String) async -> Data { no }
    func stop(_ handle: Int64) async -> Data { no }
    func close(_ handle: Int64) async {}
    func list(_ folder: String) async -> Data { no }
    func delete(_ folder: String, id: String) async -> Data { no }
    func testKey(_ key: String, model: String, base: String) async -> Data { no }
}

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
