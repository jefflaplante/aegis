import AegisCore
import AegisFood
import AegisTraining
import Foundation
import os
#if canImport(AegisPlugins)
import AegisPlugins
#endif

/// Standalone mode: fuel, reps and vitals inside the app, the on-device
/// stores beside them, and nothing that reaches a server. One per process,
/// made at launch (`Standalone.launch`) before anything else, so Health
/// sync's background wakes and the quick actions find it.
///
/// Its files are a folder of their own under Application Support
/// (`Standalone`, or `Standalone-Sample` for the sample data): the stores
/// and sync positions of conduit mode are never opened.
@MainActor
public final class Standalone: ObservableObject {
    public private(set) static var shared: Standalone?

    /// The sample data, not the owner's.
    public let sample: Bool
    public let root: URL
    public let plugins: LocalPlugins
    public let health: LocalSurface
    public let nutrition: LocalSurface
    public let progress: LocalSurface
    public let timers: LocalTimers
    /// Why the plugins could not be opened, if they could not.
    @Published public private(set) var problem: String?

    private static let log = Logger(subsystem: "dev.aegis.client", category: "standalone")

    /// The tiles each tab shows: the plugins' own lists (their READMEs'
    /// entries), without the agent's and the server's tiles.
    public static let healthTiles = ["today", "sleep", "heart", "activity", "workouts", "body", "vitals", "labs", "trends"]
        .map { LocalSurface.TileSpec(plugin: "vitals", view: $0) }
    public static let nutritionTiles = ["today", "log", "quicklog", "supplements", "checkin", "trend", "week", "expenditure", "phase", "caffeine", "vitamins"]
        .map { LocalSurface.TileSpec(plugin: "fuel", view: $0) }
    public static let progressTiles = ["next", "week", "prs", "lift"]
        .map { LocalSurface.TileSpec(plugin: "reps", view: $0) }

    /// Called first thing at launch in standalone mode: points the stores
    /// at standalone's folder, hands the food log and Health sync their
    /// in-app ends, and starts opening the plugins.
    @discardableResult
    public static func launch(sample: Bool, plugins: LocalPlugins? = nil) -> Standalone {
        if let shared { return shared }
        let made = Standalone(sample: sample, plugins: plugins)
        shared = made
        return made
    }

    init(sample: Bool, plugins given: LocalPlugins?) {
        self.sample = sample
        let support = (try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        root = support.appendingPathComponent(sample ? "Standalone-Sample" : "Standalone", isDirectory: true)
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
        // The Home Screen and Lock Screen widgets draw this mode's own
        // figures, and what is tapped on them (a coffee, a glass of water)
        // is logged here. Never the sample's, as the conduit demo leaves
        // the widgets alone too.
        if !sample { GlanceWriter.shared.follow(food: FoodBridge.shared.model) }
        #endif
        timers.onChanged = { [weak self] plugin, views in
            Task { await self?.changed(plugin, views: views) }
        }
        Task { [weak self] in
            if let failure = await opening.ready() { self?.problem = failure }
        }
        if sample { loadSample() }
    }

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

    /// The food log's and the training store's sync alone, both ways.
    public func syncStores() async {
        guard await (plugins as? OpeningPlugins)?.ready() == nil else { return }
        await FoodBridge.shared.model.sync()
        _ = await trainingModel().syncNow()
    }

    /// Every tile again: a merge may have changed any of them.
    public func redraw() async {
        for (plugin, tiles) in [("vitals", Self.healthTiles), ("fuel", Self.nutritionTiles), ("reps", Self.progressTiles)] {
            await changed(plugin, views: tiles.map(\.view))
        }
    }

    /// Everything waiting, to the plugins: the food log, the training
    /// store, Health's new readings. Not while a merge has the stores.
    public func syncAll() async {
        guard !timers.held, await (plugins as? OpeningPlugins)?.ready() == nil else { return }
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
