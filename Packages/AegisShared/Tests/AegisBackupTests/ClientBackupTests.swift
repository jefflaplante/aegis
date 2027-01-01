import AegisCore
import XCTest

@testable import AegisBackup
@testable import AegisTraining

private final class Secrets: SecretStore, @unchecked Sendable {
    private var kept: [String: Data] = [:]
    func read(_ name: String) throws -> Data? { kept[name] }
    func write(_ data: Data?, _ name: String) throws { kept[name] = data }
}

/// A trainer's clients out into a file and back. Everybody is invented.
@MainActor
final class ClientBackupTests: XCTestCase {
    private var root: URL!
    private let passphrase = "copper lantern wide river"

    override func setUpWithError() throws { root = FileManager.default.temporaryDirectory.appendingPathComponent("clients-\(UUID().uuidString)") }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func keys() -> BackupKeys {
        BackupKeys(secrets: Secrets(), defaults: UserDefaults(suiteName: "client-keys-\(UUID().uuidString)")!, setKey: "k")
    }

    private func backup(_ device: String, _ keys: BackupKeys) -> ClientBackup {
        ClientBackup(folder: root.appendingPathComponent(device).appendingPathComponent("Trainer"), keys: keys,
                     defaults: UserDefaults(suiteName: "client-made-\(UUID().uuidString)")!)
    }

    private func desk(_ backup: ClientBackup) throws -> TrainerModel {
        let mine = try TrainingStore()
        try TrainingDemo.load(into: mine)
        return TrainerModel(store: try TrainerStore(root: backup.folder), mine: TrainingModel(store: mine))
    }

    private func refused(_ want: BackupFile.Failure, _ backup: ClientBackup, _ file: URL, _ passphrase: String? = nil, line: UInt = #line) async {
        do {
            _ = try await backup.examine(file, passphrase: passphrase)
            XCTFail("taken", line: line)
        } catch { XCTAssertEqual(error as? BackupFile.Failure, want, line: line) }
    }

    func testAnotherDeviceHasTheSameClientsWithThePassphrase() async throws {
        let here = keys()
        let mac = backup("mac", here), pad = backup("pad", keys())
        var desk: TrainerModel? = try self.desk(mac)
        let client = try XCTUnwrap(desk?.addClient(name: "Robin Example"))
        let ids = Programme.rotation(in: desk!.mine.snapshot).prefix(2).map(\.id)
        let program = try XCTUnwrap(desk?.addProgram(name: "Base", for: client.id, from: .mine(ids)))
        let sent = try XCTUnwrap(desk?.makeFile(program.id))
        let key = try desk!.store.keys().map(\.rawRepresentation)
        let days = desk!.days(of: program).map(\.items)

        do {
            _ = try await mac.make(app: "1")
            XCTFail("made without a passphrase")
        } catch { XCTAssertEqual(error as? BackupFile.Failure, .noPassphraseSet) }
        try here.setPassphrase(passphrase)
        let file = try await mac.make(app: "1")
        defer { try? FileManager.default.removeItem(at: file) }
        let bytes = try Data(contentsOf: file)
        XCTAssertEqual(file.pathExtension, "aegisclients")
        for word in ["Robin Example", client.id, "sqlite"] { XCTAssertNil(bytes.range(of: Data(word.utf8)), word) }
        XCTAssertFalse(try Data(contentsOf: sent).isEmpty)

        // This device opens its own; another asks.
        let own = try await mac.examine(file)
        XCTAssertEqual(own.clients, 1)
        mac.forget()
        desk = nil
        var other: TrainerModel? = try self.desk(pad)
        _ = other?.addClient(name: "Sam Sample")
        try other?.store.setState(TrainerStore.StateKey.store, "the pad's server")
        await refused(.needsPassphrase, pad, file)
        await refused(.wrongPassphrase, pad, file, "not this one at all")
        XCTAssertEqual(try TrainerStore.counts(pad.folder)["clients"], 1)
        let tried = try await pad.examine(file, passphrase: passphrase)
        XCTAssertEqual(tried.clients, 1)
        XCTAssertEqual(other?.clients.map(\.name), ["Sam Sample"], "nothing is replaced before the trainer says so")

        other = nil
        try pad.replace(kept: false)
        let restored = try self.desk(pad)
        XCTAssertEqual(restored.clients.map(\.name), ["Robin Example"])
        XCTAssertEqual(restored.days(of: try XCTUnwrap(restored.program(program.id))).map(\.items), days)
        XCTAssertEqual(try restored.store.keys().map(\.rawRepresentation), key, "the clients' files still open")
        // Nothing stays beside it.
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: pad.folder.deletingLastPathComponent().path), ["Trainer"])
    }

    /// Killed between any two steps of the swap, one whole set is there.
    func testARestoreCutShortLeavesOneSet() async throws {
        let files = FileManager.default, mac = backup("mac", keys())
        let beside = mac.folder.deletingLastPathComponent()
        let (before, checking) = (beside.appendingPathComponent("Trainer.before"), beside.appendingPathComponent("Trainer.checking"))
        func set(_ name: String, _ folder: URL) throws { try TrainerStore(root: folder).save(TrainerClient(id: name, slot: name, name: name, added: Date())) }
        func names() throws -> [String] {
            try ClientBackup.settle(mac.folder)
            XCTAssertEqual(try files.contentsOfDirectory(atPath: beside.path), ["Trainer"])
            return try TrainerStore(root: mac.folder).clients().map(\.name)
        }
        try set("Old", mac.folder)
        try set("New", checking)
        XCTAssertEqual(try names(), ["Old"], "before anything moved")
        try set("New", checking)
        try files.moveItem(at: mac.folder, to: before)
        XCTAssertEqual(try names(), ["Old"], "the old set aside, the new one not in")
        try files.moveItem(at: mac.folder, to: before)
        try set("New", mac.folder)
        XCTAssertEqual(try names(), ["New"], "the new set in, the old one still there")
        XCTAssertEqual(try names(), ["New"], "and nothing to do")
    }

    /// What a file says of a server was true when it was made.
    func testARestoredSetKnowsNoServer() async throws {
        let here = keys()
        try here.setPassphrase(passphrase)
        let mac = backup("mac", here)
        var desk: TrainerModel? = try self.desk(mac)
        _ = desk?.addClient(name: "Robin Example")
        for (key, value) in [(TrainerStore.StateKey.store, "s"), (TrainerStore.StateKey.cursor, "9")] { try desk?.store.setState(key, value) }
        let file = try await mac.make(app: "1")
        defer { try? FileManager.default.removeItem(at: file) }
        desk = nil
        for kept in [false, true] {
            _ = try await mac.examine(file)
            try mac.replace(kept: kept)
            let store = try TrainerStore(root: mac.folder)
            XCTAssertNil(try store.state(TrainerStore.StateKey.store))
            XCTAssertNil(try store.state(TrainerStore.StateKey.cursor))
            XCTAssertEqual(try store.state(TrainerStore.StateKey.kept), kept ? nil : "off")
            XCTAssertEqual(try store.toSend().isEmpty, false)
        }
    }

    func testOtherAndDamagedFilesChangeNothing() async throws {
        let here = keys()
        try here.setPassphrase(passphrase)
        let mac = backup("mac", here), desk = try self.desk(mac)
        _ = desk.addClient(name: "Robin Example")
        let file = try await mac.make(app: "1")
        defer { try? FileManager.default.removeItem(at: file) }
        let whole = try Data(contentsOf: file), bad = root.appendingPathComponent("bad")

        // Everything of Aegis Health's is not a file of clients.
        try BackupFile.write(
            [TrainerStore.database], from: mac.folder, to: bad, made: Date(), app: "1", device: try here.deviceKeyOrNew(), recovery: try here.recoveryLock())
        await refused(.notABackup, mac, bad)
        XCTAssertThrowsError(try BackupFile.manifest(of: file, device: try here.deviceKey(), passphrase: nil)) {
            XCTAssertEqual($0 as? BackupFile.Failure, .notABackup)
        }
        try (ClientBackup.magic + whole.dropFirst(ClientBackup.magic.count).dropLast(40)).write(to: bad)
        await refused(.damaged, mac, bad)
        var turned = whole
        turned[whole.count / 2] ^= 1
        try turned.write(to: bad)
        await refused(.damaged, mac, bad)
        XCTAssertThrowsError(try mac.replace(kept: false), "nothing was examined")
        XCTAssertEqual(desk.clients.map(\.name), ["Robin Example"])
        XCTAssertEqual(try TrainerStore.counts(mac.folder)["clients"], 1)
    }
}
