import AegisCore
import AegisTraining
import Foundation

/// A trainer's clients in one file, in the app that keeps nothing else on
/// the device alone: who they are, their programs, the files they sent and
/// the key that opens more of them. Locked as Aegis Health's files are
/// (`BackupFile`), and no file of the one is taken for the other's.
public struct ClientBackup {
    public static let magic = Data("AEGIS CLIENTS\n".utf8)
    public static let pathExtension = "aegisclients"
    static let madeKey = "aegis.clients.backup.at"

    /// The folder the clients are in (`TrainerStore`).
    public let folder: URL
    public let keys: BackupKeys
    private let defaults: UserDefaults

    /// This app's keys. A file is opened with the passphrase elsewhere.
    public static var appKeys: BackupKeys {
        BackupKeys(secrets: KeychainSecrets(service: "dev.aegis.clients.backup"), setKey: "aegis.clients.backup.passphrase.at")
    }

    public init(folder: URL, keys: BackupKeys = appKeys, defaults: UserDefaults = .standard) {
        (self.folder, self.keys, self.defaults) = (folder, keys, defaults)
    }

    /// When a file was last saved.
    public var made: Date? { defaults.object(forKey: Self.madeKey) as? Date }
    public func saved(now: Date = Date()) { defaults.set(now, forKey: Self.madeKey) }

    /// Writes a file of the open stores into the temporary folder, locked
    /// for this device and with the passphrase, which has to be set.
    public func make(app: String, now: Date = Date()) async throws -> URL {
        let (folder, keys) = (folder, keys)
        return try await BackupFile.offMain {
            let (recovery, device) = (try keys.recoveryLock(), try keys.deviceKeyOrNew())
            let work = FileManager.default.temporaryDirectory.appendingPathComponent("clients-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: work) }
            let paths = try TrainerStore.snapshot(folder, to: work)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(Self.name(now))
            try BackupFile.write(paths, from: work, to: url, made: now, app: app, device: device, recovery: recovery, magic: Self.magic)
            return url
        }
    }

    static func name(_ now: Date) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: now)
        return String(format: "Aegis clients %04d-%02d-%02d.%@", c.year ?? 0, c.month ?? 0, c.day ?? 0, pathExtension)
    }

    /// A file that passed every check, unpacked beside the clients.
    public struct Tried: Equatable {
        public var made: Date
        public var clients: Int
        public var sessions: Int
    }

    private var checking: URL { folder.deletingLastPathComponent().appendingPathComponent("\(folder.lastPathComponent).checking", isDirectory: true) }
    private var before: URL { folder.deletingLastPathComponent().appendingPathComponent("\(folder.lastPathComponent).before", isDirectory: true) }

    /// Unpacks a file and opens every store in it as the app would. The
    /// clients here are not touched; a file that fails leaves nothing.
    public func examine(_ file: URL, passphrase: String? = nil) async throws -> Tried {
        let (checking, keys) = (checking, keys)
        return try await BackupFile.offMain {
            do {
                try? FileManager.default.removeItem(at: checking)
                let manifest = try BackupFile.unpack(
                    file, paths: [TrainerStore.database], also: TrainerStore.isPath, into: checking,
                    device: (try? keys.deviceKey()) ?? nil, passphrase: passphrase, magic: Self.magic)
                let counts = try TrainerStore.examine(checking)
                return Tried(made: manifest.made, clients: counts["clients"] ?? 0, sessions: counts["sessions"] ?? 0)
            } catch {
                try? FileManager.default.removeItem(at: checking)
                throw BackupFile.Failure.of(error)
            }
        }
    }

    /// How many clients and sessions there are here now.
    public func counts() async throws -> (clients: Int, sessions: Int) {
        let folder = folder
        let counts = try await BackupFile.offMain { try TrainerStore.counts(folder) }
        return (counts["clients"] ?? 0, counts["sessions"] ?? 0)
    }

    /// Before the clients are opened: a restore that was cut short is put
    /// right. Where the new set had not come in yet, the old one goes back.
    public static func settle(_ folder: URL) throws {
        let files = FileManager.default, backup = ClientBackup(folder: folder)
        backup.forget()
        guard files.fileExists(atPath: backup.before.path) else { return }
        if files.fileExists(atPath: folder.path) {
            try files.removeItem(at: backup.before)
        } else {
            try files.moveItem(at: backup.before, to: folder)
        }
    }

    /// Throws away what `examine` unpacked.
    public func forget() { try? FileManager.default.removeItem(at: checking) }

    /// Puts the examined file's clients in place of the ones here. Whoever
    /// has the stores open opens them anew. What was here is kept until the
    /// new set has opened, and put back when it does not. `kept`: whether
    /// this device wants them on the server, which the file does not decide.
    public func replace(kept: Bool) throws {
        let files = FileManager.default
        guard files.fileExists(atPath: checking.path) else { throw BackupFile.Failure.other("it is no longer there") }
        try TrainerStore.settleRestored(checking, kept: kept)
        try? files.removeItem(at: before)
        let had = files.fileExists(atPath: folder.path)
        if had { try files.moveItem(at: folder, to: before) }
        do {
            try files.moveItem(at: checking, to: folder)
            _ = try TrainerStore.counts(folder)
        } catch {
            if had {
                try? files.removeItem(at: folder)
                try files.moveItem(at: before, to: folder)
            }
            throw error
        }
        try? files.removeItem(at: before)
    }
}
