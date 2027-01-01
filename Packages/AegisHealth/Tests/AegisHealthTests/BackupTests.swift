@testable import AegisBackup
@testable import AegisHealth
@testable import AegisCore
@testable import AegisFood
@testable import AegisTraining
import Foundation
import XCTest
#if canImport(AegisPlugins)
import AegisPlugins
#endif

/// The folder moves of a restore: whenever the app is killed, the next
/// launch finds one complete set.
final class DataFoldersTests: XCTestCase {
    private struct Killed: Error {}
    private var base = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("folders-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: base) }

    /// A set is whole when both its files say its name.
    private func put(_ name: String, in folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for file in ["a", "b"] { try Data(name.utf8).write(to: folder.appendingPathComponent(file)) }
    }

    private func set(in folder: URL) -> String? {
        let said = ["a", "b"].map { try? String(contentsOf: folder.appendingPathComponent($0), encoding: .utf8) }
        return said[0] == said[1] ? said[0] : "torn"
    }

    private func killed(at step: Int) -> DataFolders {
        var folders = DataFolders(base: base)
        var left = step
        folders.beforeStep = {
            if left == 0 { throw Killed() }
            left -= 1
        }
        return folders
    }

    func testARestoreKilledAnywhereLeavesOneCompleteSet() throws {
        var finished = false
        for step in 0..<40 where !finished {
            try? FileManager.default.removeItem(at: base)
            let folders = DataFolders(base: base)
            try put("old", in: folders.live)
            // Left from an earlier restore.
            try put("older", in: folders.previous)
            try put("new", in: folders.checking)
            var decided = false
            do {
                let dying = killed(at: step)
                try dying.commit()
                decided = true
                try dying.settle()
                finished = true
            } catch is Killed {}
            // The next launch.
            try folders.settle()
            XCTAssertEqual(set(in: folders.live), decided ? "new" : "old", "killed at step \(step)")
            if decided { XCTAssertEqual(set(in: folders.previous), "old", "kept until the new set has opened, step \(step)") }
            folders.opened(true)
            try folders.settle()
            XCTAssertEqual(set(in: folders.live), decided ? "new" : "old")
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: base.path), ["Health"], "step \(step)")
        }
        XCTAssertTrue(finished)
    }

    func testASetThatDoesNotOpenGivesWayToTheOldOneWhereverItIsKilled() throws {
        var finished = false
        for step in 0..<40 where !finished {
            try? FileManager.default.removeItem(at: base)
            let folders = DataFolders(base: base)
            try put("old", in: folders.live)
            try put("new", in: folders.checking)
            try folders.commit()
            try folders.settle()
            folders.opened(false)
            do {
                try killed(at: step).settle()
                finished = true
            } catch is Killed {}
            try folders.settle()
            XCTAssertEqual(set(in: folders.live), "old", "killed at step \(step)")
            XCTAssertFalse(folders.isTrying)
        }
        XCTAssertTrue(finished)
    }

    func testAFileOnlyTriedIsForgotten() throws {
        let folders = DataFolders(base: base)
        try put("old", in: folders.live)
        try put("new", in: folders.checking)
        try folders.settle()
        XCTAssertEqual(set(in: folders.live), "old")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folders.checking.path))
    }

    /// Set again at every launch, also on a folder that was made anew.
    func testTheDataIsLeftOutOfBackups() throws {
        let folders = DataFolders(base: base)
        for _ in 0..<2 {
            try folders.settle()
            let values = try URL(fileURLWithPath: folders.live.path).resourceValues(forKeys: [.isExcludedFromBackupKey])
            XCTAssertEqual(values.isExcludedFromBackup, true)
            try FileManager.default.removeItem(at: folders.live)
        }
        HostApp.override = ("Aegis Health", true)
        defer { HostApp.override = nil }
        let glances = base.appendingPathComponent("Glance")
        GlanceStore.write(["water": 8], name: "x.json", in: glances)
        XCTAssertEqual(try URL(fileURLWithPath: glances.path).resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
    }

    func testTheReminderComesAfterAMonthAndCanBePutOff() throws {
        let name = "backup-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let reminder = BackupReminder(defaults: defaults)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func day(_ n: Double) -> Date { start.addingTimeInterval(n * 86_400) }
        XCTAssertFalse(reminder.isDue(now: start), "nothing begun")
        reminder.begin(now: start)
        XCTAssertFalse(reminder.isDue(now: day(29)))
        XCTAssertTrue(reminder.isDue(now: day(31)))
        reminder.putOff(now: day(31))
        XCTAssertFalse(reminder.isDue(now: day(40)))
        XCTAssertTrue(reminder.isDue(now: day(46)))
        reminder.saved(now: day(46))
        XCTAssertFalse(reminder.isDue(now: day(70)))
        XCTAssertTrue(reminder.isDue(now: day(77)))
    }
}

#if canImport(AegisPlugins)
/// Save, wipe, restore with the real stores; and files that are refused.
@MainActor
final class BackupTests: XCTestCase {
    private var base = URL(fileURLWithPath: "/")
    private let host = LocalPluginHost.shared
    private var folders: DataFolders { DataFolders(base: base) }
    /// The device the file is made on, and another one.
    private var mine = BackupKeys.forTests()
    private let other = BackupKeys.forTests()
    private var backup: HealthBackup { HealthBackup(folders: folders, stores: host, keys: mine, foodsDB: nil) }
    private var elsewhere: HealthBackup { HealthBackup(folders: folders, stores: host, keys: other, foodsDB: nil) }
    private let passphrase = "quiet lamp orbit seven"

    override func setUp() async throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("backup-tests-\(UUID().uuidString)")
        await host.close()
        try folders.settle()
        try mine.setPassphrase(passphrase)
    }

    override func tearDown() async throws {
        await host.close()
        try? FileManager.default.removeItem(at: base)
    }

    private struct Open {
        var training: TrainingStore
        var food: FoodStore
    }

    /// The stores as the app opens them.
    private func open() async throws -> Open {
        try await host.open(dataRoot: folders.live.appendingPathComponent("Plugins"), foodsDB: nil)
        return Open(
            training: try TrainingStore(url: folders.live.appendingPathComponent(HealthBackup.training)),
            food: try FoodStore(url: folders.live.appendingPathComponent(HealthBackup.food)))
    }

    /// Invented food and training, some of it given to the plugins, and a lab result.
    private func fill(_ stores: Open) async throws {
        try FoodDemo.load(into: stores.food, queued: true)
        await FoodModel(store: stores.food, gateway: LocalFoodGateway(plugins: host)).sync()
        try TrainingDemo.load(into: stores.training)
        let endpoint = LocalEndpoint(plugins: host)
        _ = try await endpoint.call("vitals", "labs_add", args: Data(#"{"marker":"vitamin_d","value":"31","unit":"ng/mL","day":"2026-01-05"}"#.utf8))
        _ = try await endpoint.call("reps", "exercise_put", args: Data(#"{"name":"Farmer's walk"}"#.utf8))
    }

    private func contents(_ stores: Open) async throws -> [String] {
        let endpoint = LocalEndpoint(plugins: host)
        var out = [String(describing: try stores.training.snapshot().sessions), String(describing: try stores.training.allSets())]
        for (plugin, format) in [("fuel", "csv"), ("reps", "json")] {
            // When it was exported is not one of the records.
            out.append(try await endpoint.call(plugin, "export", args: Data(#"{"format":"\#(format)"}"#.utf8))
                .replacingOccurrences(of: #""exported_at":\s*"[^"]*""#, with: "", options: .regularExpression))
        }
        return out
    }

    /// A trainer's clients come along, each in their own store. Without
    /// any, the file is as it always was.
    func testClientsAreInTheBackup() async throws {
        let first = try await open()
        let clients = folders.live.appendingPathComponent(HealthBackup.trainer)
        func desk(_ training: TrainingStore) throws -> TrainerModel {
            TrainerModel(store: try TrainerStore(root: clients), mine: TrainingModel(store: training))
        }
        let plain = try await backup.make(training: first.training, food: first.food, app: "1.0")
        defer { try? FileManager.default.removeItem(at: plain) }
        XCTAssertEqual(try BackupFile.manifest(of: plain, device: try mine.deviceKey(), passphrase: nil).files.map(\.path), HealthBackup.paths)
        let none = try await backup.examine(plain)
        XCTAssertFalse(none.counts.says(none.counts.lines.count - 1))

        let before = try desk(first.training)
        let robin = try XCTUnwrap(before.addClient(name: "Robin Example"))
        XCTAssertNotNil(before.addProgram(name: "Base", for: robin.id))
        XCTAssertNotNil(before.addClient(name: "Sam Example"))
        let file = try await backup.make(training: first.training, food: first.food, app: "1.0")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertNil(try Data(contentsOf: file).range(of: Data("Robin".utf8)))

        await host.close()
        try FileManager.default.removeItem(at: folders.live)
        try folders.settle()
        let tried = try await elsewhere.examine(file, passphrase: passphrase)
        XCTAssertEqual(tried.counts.tables["trainer"], ["clients": 2, "sessions": 0])
        try folders.commit()
        try folders.settle()
        let again = try await open()
        let after = try desk(again.training)
        XCTAssertEqual(after.clients, before.clients)
        XCTAssertEqual(after.programs, before.programs)
        XCTAssertEqual(after.training(of: robin.id).snapshot.routines.map(\.name), ["Day 1"])
    }

    func testOnlyClientsMayBeAddedToTheList() {
        XCTAssertTrue(HealthBackup.isClients("Trainer/trainer.db"))
        XCTAssertTrue(HealthBackup.isClients("Trainer/Clients/ab-1/training.sqlite"))
        for path in ["Trainer/Clients/../training.sqlite", "Trainer/../x", "trainer.db", "Trainer/Clients/a/b/training.sqlite", "Other/trainer.db"] {
            XCTAssertFalse(HealthBackup.isClients(path), path)
        }
    }

    func testSaveWipeRestoreGivesTheSameRecords() async throws {
        let first = try await open()
        try await fill(first)
        let counts = try await backup.counts(training: first.training, food: first.food)
        let had = try await contents(first)
        let hadFood = try first.food.snapshot().entries
        XCTAssertFalse(hadFood.isEmpty)
        XCTAssertGreaterThan(counts.lines[0].count, 0)
        XCTAssertGreaterThan(counts.tables["fuel"]?["entries"] ?? 0, 0)
        XCTAssertEqual(counts.tables["vitals"]?["lab_results"], 1)
        let file = try await backup.make(training: first.training, food: first.food, app: "1.0 (1)")
        defer { try? FileManager.default.removeItem(at: file) }

        await host.close()
        try FileManager.default.removeItem(at: folders.live)
        try folders.settle()
        let empty = try await open()
        let none = try await backup.counts(training: empty.training, food: empty.food)
        XCTAssertEqual(none.lines.map(\.count).reduce(0, +), 0, "wiped")

        let tried = try await backup.examine(file)
        XCTAssertEqual(tried.app, "1.0 (1)")
        XCTAssertEqual(tried.counts.lines.map(\.count), counts.lines.map(\.count))
        try folders.commit()
        await host.close()
        try folders.settle()
        let again = try await open()
        let restored = try await backup.counts(training: again.training, food: again.food)
        for (store, tables) in counts.tables {
            for (table, rows) in tables where !["access_log", "grdb_migrations"].contains(table) {
                XCTAssertEqual(restored.tables[store]?[table], rows, "\(store).\(table)")
            }
        }
        XCTAssertTrue(try again.food.snapshot().entries == hadFood)
        let have = try await contents(again)
        for (n, (a, b)) in zip(had, have).enumerated() { XCTAssertTrue(a == b, "contents \(n) differ") }
    }

    /// Every file under the owner's folder, byte for byte.
    private func bytes() throws -> [String: Data] {
        var out: [String: Data] = [:]
        for path in try FileManager.default.subpathsOfDirectory(atPath: folders.live.path) where path.hasSuffix(".db") || path.hasSuffix(".sqlite") {
            out[path] = try Data(contentsOf: folders.live.appendingPathComponent(path))
        }
        return out
    }

    func testSpoiledFilesAreRefusedAndNothingChanges() async throws {
        let stores = try await open()
        try await fill(stores)
        let file = try await backup.make(training: stores.training, food: stores.food, app: "1.0 (1)")
        defer { try? FileManager.default.removeItem(at: file) }
        await host.close()
        let before = try bytes()
        let whole = try Data(contentsOf: file)

        func refused(_ data: Data, _ want: [BackupFile.Failure], _ what: String) async throws {
            let spoiled = base.appendingPathComponent("spoiled")
            try data.write(to: spoiled)
            do {
                _ = try await backup.examine(spoiled)
                XCTFail("\(what) was taken")
            } catch let failure as BackupFile.Failure {
                XCTAssertTrue(want.contains(failure), "\(what): \(failure)")
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: folders.checking.path), what)
            XCTAssertTrue(try bytes() == before, "\(what) changed the data")
        }

        for part in [0, 5, 13, 16, 40, 60, 200, 393, whole.count / 3, whole.count / 2, whole.count - 1] {
            try await refused(whole.prefix(part), [.damaged, .notABackup], "cut to \(part)")
        }
        for at in [0, 18, 30, 80, 160, 230, 245, 300, 380, 400, whole.count / 4, whole.count / 2, whole.count - 3] {
            var bad = whole
            bad[at] ^= 0x41
            try await refused(bad, [.damaged, .notABackup], "a byte changed at \(at)")
        }
        try await refused(whole + Data([0]), [.damaged], "something after the end")
        try await refused(Data("not a backup, a letter".utf8), [.notABackup], "another file")
        var newer = whole
        newer[BackupFile.magic.count + 3] = 3
        try await refused(newer, [.newer], "a newer format")
    }

    /// Whole files whose stores this app cannot use.
    func testStoresFromANewerAppOrNoStoresAreRefused() async throws {
        let stores = try await open()
        let work = base.appendingPathComponent("work")
        try stores.training.snapshot(to: work.appendingPathComponent(HealthBackup.training))
        try stores.food.snapshot(to: work.appendingPathComponent(HealthBackup.food))
        _ = try await host.snapshot(to: work.appendingPathComponent(HealthBackup.plugins))
        try TrainingStore(url: work.appendingPathComponent(HealthBackup.training)).pretendNewer()
        let file = base.appendingPathComponent("newer")
        let device = try mine.deviceKeyOrNew(), recovery = try mine.recoveryLock()
        try BackupFile.write(HealthBackup.paths, from: work, to: file, made: Date(), app: "9.0", device: device, recovery: recovery)
        do {
            _ = try await backup.examine(file)
            XCTFail("a newer store was taken")
        } catch { XCTAssertEqual(error as? BackupFile.Failure, .newer) }

        try Data("no store".utf8).write(to: work.appendingPathComponent(HealthBackup.food))
        try FileManager.default.removeItem(at: work.appendingPathComponent(HealthBackup.training))
        try stores.training.snapshot(to: work.appendingPathComponent(HealthBackup.training))
        try BackupFile.write(HealthBackup.paths, from: work, to: file, made: Date(), app: "1.0", device: device, recovery: recovery)
        do {
            _ = try await backup.examine(file)
            XCTFail("no store was taken")
        } catch { XCTAssertEqual(error as? BackupFile.Failure, .damaged) }

        // A file that names a path of its own choosing.
        try Data("x".utf8).write(to: work.appendingPathComponent("evil"))
        try BackupFile.write(["evil"], from: work, to: file, made: Date(), app: "1.0", device: device, recovery: recovery)
        do {
            _ = try await backup.examine(file)
            XCTFail("another path was taken")
        } catch { XCTAssertEqual(error as? BackupFile.Failure, .damaged) }
    }

    /// No key, token or password belongs in the file. What goes in is a
    /// fixed list of stores.
    func testTheFileHoldsTheStoresAndNothingElse() async throws {
        let stores = try await open()
        let file = try await backup.make(training: stores.training, food: stores.food, app: "1.0")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertEqual(try BackupFile.manifest(of: file, device: mine.deviceKey(), passphrase: nil).files.map(\.path), [
            "Training/training.sqlite", "Food/food.sqlite", "Plugins/fuel/fuel.db", "Plugins/reps/reps.db", "Plugins/vitals/vitals.db",
        ])
    }

    private func outcome(_ backup: HealthBackup, _ file: URL, _ passphrase: String? = nil) async throws -> BackupFile.Failure? {
        do {
            _ = try await backup.examine(file, passphrase: passphrase)
            XCTAssertTrue(FileManager.default.fileExists(atPath: folders.checking.path))
            return nil
        } catch let failure as BackupFile.Failure {
            XCTAssertFalse(FileManager.default.fileExists(atPath: folders.checking.path))
            return failure
        }
    }

    /// The real stores through every way in and every way to be kept out.
    func testThisDeviceOpensItsFilesAndAnotherNeedsThePassphrase() async throws {
        let stores = try await open()
        try await fill(stores)
        let file = try await backup.make(training: stores.training, food: stores.food, app: "1.0 (1)")
        defer { try? FileManager.default.removeItem(at: file) }
        await host.close()
        let before = try bytes()

        let here = try await outcome(backup, file)
        XCTAssertNil(here, "the device that made it asks nothing")
        let asked = try await outcome(elsewhere, file)
        XCTAssertEqual(asked, .needsPassphrase)
        let wrong = try await outcome(elsewhere, file, "quiet lamp orbit eight")
        XCTAssertEqual(wrong, .wrongPassphrase)
        let right = try await outcome(elsewhere, file, passphrase)
        XCTAssertNil(right)

        // The same device without its key: erased, or the Keychain lost it.
        try mine.secrets.write(nil, "device")
        let lost = try await outcome(backup, file)
        XCTAssertEqual(lost, .needsPassphrase)
        let typed = try await outcome(backup, file, passphrase)
        XCTAssertNil(typed)
        XCTAssertTrue(try bytes() == before, "trying files changed the data")
    }

    /// A file from before they were encrypted, as the app wrote it then.
    func testAVersionOneFileStillRestores() async throws {
        let stores = try await open()
        try await fill(stores)
        let counts = try await backup.counts(training: stores.training, food: stores.food)
        let work = base.appendingPathComponent("work")
        try stores.training.snapshot(to: work.appendingPathComponent(HealthBackup.training))
        try stores.food.snapshot(to: work.appendingPathComponent(HealthBackup.food))
        _ = try await host.snapshot(to: work.appendingPathComponent(HealthBackup.plugins))
        let file = base.appendingPathComponent("old.aegishealth")
        try VersionOne.write(HealthBackup.paths, from: work, to: file, made: Date(), app: "0.35.0")
        let tried = try await elsewhere.examine(file)
        XCTAssertEqual(tried.app, "0.35.0")
        XCTAssertEqual(tried.counts.lines.map(\.count), counts.lines.map(\.count))

        var bad = try Data(contentsOf: file)
        bad[bad.count / 2] ^= 1
        try bad.write(to: file)
        let spoiled = try await outcome(elsewhere, file)
        XCTAssertEqual(spoiled, .damaged)
    }
}
#endif
