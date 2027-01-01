import AegisCore
import AegisFood
import AegisTraining
import Foundation
#if canImport(AegisPlugins)
import AegisPlugins
#endif

/// The plugins' stores, as a backup needs them (`LocalPluginHost`).
protocol PluginStores: Sendable {
    func snapshot(to dest: URL) async throws -> [String: [String: Int]]
    func counts() async throws -> [String: [String: Int]]
    func check(_ root: URL, foodsDB: URL?) async throws -> [String: [String: Int]]
}

#if canImport(AegisPlugins)
extension LocalPluginHost: PluginStores {}
#endif

/// How many records of each kind a set of stores holds.
struct RecordCounts: Equatable {
    /// Store, then table, then rows.
    var tables: [String: [String: Int]]

    /// What an owner would count, in their words.
    var lines: [(label: String, count: Int)] {
        [("Training sessions", "training", "sessions"), ("Routines", "training", "routines"),
         ("Food entries", "fuel", "entries"), ("Supplements", "fuel", "supplements"), ("Weigh-ins", "fuel", "weights"),
         ("Nights of sleep", "vitals", "nights"), ("Health readings by day", "vitals", "daily"),
         ("Lab results", "vitals", "lab_results"), ("Clients", "trainer", "clients"), ("Clients' sessions", "trainer", "sessions")]
            .map { ($0.0, tables[$0.1]?[$0.2] ?? 0) }
    }

    /// Whether a line is worth a row: a trainer's, only where there are clients.
    func says(_ line: Int) -> Bool { lines[line].count > 0 || !lines[line].label.hasPrefix("Clients") }
}

/// Making a backup file, and trying one before it replaces anything.
struct HealthBackup {
    static let training = "Training/training.sqlite"
    static let food = "Food/food.sqlite"
    static let plugins = "Plugins"
    /// Everything the app keeps of its owner's, in this order. Left out:
    /// how far Apple Health was read (`HealthStateFile`), which means
    /// nothing on another phone. A restored phone reads it again.
    static let paths = [training, food] + ["fuel", "reps", "vitals"].map { "\(plugins)/\($0)/\($0).db" }

    /// And a trainer's clients, whoever has any.
    static let trainer = TrainerStore.folder
    static func isClients(_ path: String) -> Bool {
        path.hasPrefix(trainer + "/") && TrainerStore.isPath(String(path.dropFirst(trainer.count + 1)))
    }

    let folders: DataFolders
    let stores: any PluginStores
    var keys = BackupKeys()
    var foodsDB: URL? = Bundle.main.url(forResource: "foods", withExtension: "db")

    /// Writes a backup of the open stores into the temporary folder, locked
    /// for this device and with the passphrase, which has to be set.
    func make(training: TrainingStore, food: FoodStore, app: String, now: Date = Date()) async throws -> URL {
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("backup-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let keys = keys
        let (recovery, device) = try await Self.offMain { (try keys.recoveryLock(), try keys.deviceKeyOrNew()) }
        // The app's own stores first. What they hand to the plugins
        // meanwhile is then in both copies, which a sync takes as nothing
        // new; the other way round it would be in neither.
        let clients = folders.live.appendingPathComponent(Self.trainer, isDirectory: true)
        let more = try await Self.offMain {
            try training.snapshot(to: work.appendingPathComponent(Self.training))
            try food.snapshot(to: work.appendingPathComponent(Self.food))
            return try TrainerStore.snapshot(clients, to: work.appendingPathComponent(Self.trainer, isDirectory: true)).map { "\(Self.trainer)/\($0)" }
        }
        _ = try await stores.snapshot(to: work.appendingPathComponent(Self.plugins, isDirectory: true))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(Self.name(now))
        try await Self.offMain { try BackupFile.write(Self.paths + more, from: work, to: url, made: now, app: app, device: device, recovery: recovery) }
        return url
    }

    static func name(_ now: Date) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: now)
        return String(format: "Aegis Health %04d-%02d-%02d.%@", c.year ?? 0, c.month ?? 0, c.day ?? 0, BackupFile.pathExtension)
    }

    /// A file that passed every check, unpacked beside the owner's data.
    struct Tried: Equatable {
        var made: Date
        var app: String
        var counts: RecordCounts
    }

    /// Unpacks a file and opens every store in it as the app would. The
    /// owner's data is not touched; a file that fails leaves nothing. A file
    /// of this device needs no passphrase; any other throws
    /// `needsPassphrase` without one.
    func examine(_ file: URL, passphrase: String? = nil) async throws -> Tried {
        let checking = folders.checking
        let keys = keys
        do {
            let manifest = try await Self.offMain {
                try? FileManager.default.removeItem(at: checking)
                try FileManager.default.createDirectory(at: checking, withIntermediateDirectories: true)
                GlanceStore.leaveOutOfBackups(checking)
                return try BackupFile.unpack(file, paths: Self.paths, also: Self.isClients, into: checking, device: (try? keys.deviceKey()) ?? nil, passphrase: passphrase)
            }
            var tables = try await Self.offMain {
                ["training": try TrainingStore.examine(checking.appendingPathComponent(Self.training)),
                 "food": try FoodStore.examine(checking.appendingPathComponent(Self.food)),
                 "trainer": try TrainerStore.examine(checking.appendingPathComponent(Self.trainer, isDirectory: true))]
            }
            tables.merge(try await stores.check(checking.appendingPathComponent(Self.plugins), foodsDB: foodsDB)) { mine, _ in mine }
            return Tried(made: manifest.made, app: manifest.app, counts: RecordCounts(tables: tables))
        } catch {
            try? FileManager.default.removeItem(at: checking)
            throw Self.failure(error)
        }
    }

    /// What the open stores hold now.
    func counts(training: TrainingStore, food: FoodStore) async throws -> RecordCounts {
        let clients = folders.live.appendingPathComponent(Self.trainer, isDirectory: true)
        var tables = try await Self.offMain {
            ["training": try training.counts(), "food": try food.counts(), "trainer": try TrainerStore.counts(clients)]
        }
        tables.merge(try await stores.counts()) { mine, _ in mine }
        return RecordCounts(tables: tables)
    }

    static func failure(_ error: Error) -> BackupFile.Failure {
        switch error {
        case let known as BackupFile.Failure: return known
        case StoreFileError.newer: return .newer
        case StoreFileError.damaged: return .damaged
        case let error as CocoaError where error.code == .fileWriteOutOfSpace: return .noSpace
        default:
            let text = "\(error)"
            if text.contains(": use a newer ") { return .newer }
            if text.contains("malformed") || text.contains("not a database") || text.contains("not one of the stores") || text.contains("damaged") {
                return .damaged
            }
            return .other(text)
        }
    }

    static func offMain<T>(_ work: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async { done.resume(with: Result { try work() }) }
        }
    }
}

/// When to mention that there is no recent backup: a month after the first
/// day or the last file, and again two weeks after being put off.
struct BackupReminder {
    static let begunKey = "aegis.health.begun.at"
    static let madeKey = "aegis.health.backup.at"
    static let putOffKey = "aegis.health.backup.later"
    static let after: TimeInterval = 30 * 86_400
    static let again: TimeInterval = 14 * 86_400

    var defaults: UserDefaults = .standard

    var made: Date? { defaults.object(forKey: Self.madeKey) as? Date }

    func begin(now: Date = Date()) {
        if defaults.object(forKey: Self.begunKey) == nil { defaults.set(now, forKey: Self.begunKey) }
    }

    func saved(now: Date = Date()) {
        defaults.set(now, forKey: Self.madeKey)
        defaults.removeObject(forKey: Self.putOffKey)
    }

    func putOff(now: Date = Date()) { defaults.set(now, forKey: Self.putOffKey) }

    func isDue(now: Date = Date()) -> Bool {
        guard let since = made ?? defaults.object(forKey: Self.begunKey) as? Date else { return false }
        if let later = defaults.object(forKey: Self.putOffKey) as? Date, now.timeIntervalSince(later) < Self.again { return false }
        return now.timeIntervalSince(since) >= Self.after
    }
}
