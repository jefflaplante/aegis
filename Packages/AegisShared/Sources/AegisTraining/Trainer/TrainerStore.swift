import AegisCore
import CryptoKit
import Foundation
import GRDB

/// A client as their trainer keeps them. The name is the trainer's own
/// word for them: no file holds it, sent or received.
public struct TrainerClient: Codable, Equatable, Identifiable, Sendable {
    public struct Phone: Codable, Equatable, Sendable {
        /// Who the files it makes are signed by.
        public var id: ClientID
        public var since: Date
    }

    public var id: String
    /// The code in every program sent to them. Their first file answers it.
    public var slot: String
    public var name: String
    public var added: Date
    public var phones: [Phone] = []
    /// When their latest file was made, as the file says.
    public var lastFile: String?

    init(id: String = TrainingID.make(), slot: String = TrainingID.make(), name: String = "", added: Date) {
        (self.id, self.slot, self.name, self.added) = (id, slot, name, added)
    }

    /// "7F3K": the phone their files come from, or before there is one
    /// the code they were sent.
    public var code: String { phones.last?.id.code ?? ClientID(publicKey: Data(slot.utf8)).code }
    public var title: String { name.isEmpty ? "Client \(code)" : name }
}

/// A program the trainer wrote: for one client, or for nobody yet. Its
/// days are routines in that client's store, or in the library.
public struct TrainerProgram: Codable, Equatable, Identifiable, Sendable {
    public struct Version: Codable, Equatable, Sendable {
        public var number: Int
        public var made: Date
        /// The share sheet said that it went.
        public var sent: Date?
        /// The file as it was made.
        public var file: Data

        var programme: SharedProgramme? { try? SharedProgramme(data: file) }
    }

    public var id: String
    /// Nil: in the library.
    public var clientID: String?
    /// How the files name it. Two clients have the same one only when
    /// one passed it on to the other.
    public var fileID: String
    public var name: String
    public var days: [String]
    public var perWeek: Int?
    public var weeks: Int?
    public var notes = false
    public var asksHeart = false
    public var versions: [Version] = []

    init(
        id: String = TrainingID.make(), clientID: String?, fileID: String = TrainingID.make(), name: String, days: [String] = [],
        perWeek: Int? = nil, weeks: Int? = nil
    ) {
        (self.id, self.clientID, self.fileID, self.name, self.days) = (id, clientID, fileID, name, days)
        (self.perWeek, self.weeks) = (perWeek, weeks)
    }

    public var lastSent: Version? { versions.last { $0.sent != nil } }
}

/// The trainer's side on disk, beside the owner's training and apart from
/// it. One folder:
///
///     trainer.db                          who the clients are, the key,
///                                         programs, received files
///     Library/training.sqlite             programs for nobody yet
///     Clients/<id>/training.sqlite        one client, and no other
///
/// A client is deleted by deleting their folder and their rows.
public final class TrainerStore: @unchecked Sendable {
    public static let folder = "Trainer", database = "trainer.db", library = "Library/training.sqlite"

    public let root: URL
    let db: DatabaseQueue

    public init(root: URL) throws {
        self.root = root
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        TrainingStore.protect(root)
        let url = root.appendingPathComponent(Self.database)
        db = try DatabaseQueue(path: url.path)
        try Self.migrator.migrate(db)
        for suffix in ["", "-wal", "-shm", "-journal"] { TrainingStore.protect(URL(fileURLWithPath: url.path + suffix)) }
    }

    /// In the folder the owner's own stores are in.
    public static func defaultRoot(for person: RecordsPerson = .original) throws -> URL {
        try StoreRoot.support(for: person).appendingPathComponent(folder, isDirectory: true)
    }

    /// Where a client's own data is, and nothing else.
    public func folder(of clientID: String) -> URL {
        root.appendingPathComponent("Clients", isDirectory: true).appendingPathComponent(clientID, isDirectory: true)
    }

    /// The training store of a client, or of the library.
    func training(_ clientID: String?) throws -> TrainingStore {
        try TrainingStore(url: clientID.map { folder(of: $0).appendingPathComponent("training.sqlite") }
            ?? root.appendingPathComponent(Self.library))
    }

    private static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("1 clients") { db in
            try db.execute(sql: """
                CREATE TABLE trainer (id INTEGER PRIMARY KEY CHECK (id = 1), key BLOB NOT NULL);
                CREATE TABLE clients (
                    id TEXT PRIMARY KEY NOT NULL, slot TEXT NOT NULL UNIQUE, client TEXT NOT NULL,
                    stale INTEGER NOT NULL DEFAULT 0
                );
                CREATE TABLE phones (phone TEXT PRIMARY KEY NOT NULL, client_id TEXT NOT NULL REFERENCES clients(id) ON DELETE CASCADE);
                CREATE TABLE programs (
                    id TEXT PRIMARY KEY NOT NULL, client_id TEXT REFERENCES clients(id) ON DELETE CASCADE, program TEXT NOT NULL
                );
                CREATE TABLE files (
                    phone TEXT NOT NULL REFERENCES phones(phone) ON DELETE CASCADE, made TEXT NOT NULL, number INTEGER NOT NULL,
                    received TEXT NOT NULL, report TEXT, PRIMARY KEY (phone, made, number)
                );
                """)
        }
        // Two devices may each have made a key before they met on the
        // server, and there are clients who answer to either.
        migrator.registerMigration("2 server") { db in
            try db.execute(sql: """
                CREATE TABLE keys (id TEXT PRIMARY KEY NOT NULL, key BLOB NOT NULL, made REAL NOT NULL);
                CREATE TABLE server (
                    kind TEXT NOT NULL, id TEXT NOT NULL, rev INTEGER NOT NULL, held TEXT NOT NULL, refused TEXT, reason TEXT,
                    PRIMARY KEY (kind, id)
                );
                CREATE TABLE server_state (key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL);
                """)
            if let raw = try Data.fetchOne(db, sql: "SELECT key FROM trainer") {
                try write(TrainerKey(key: raw, made: Date(timeIntervalSinceReferenceDate: 0)), db)
            }
            try db.execute(sql: "DROP TABLE trainer")
        }
        return migrator
    }

    // MARK: The keys

    /// The trainer's key pair: made once, when the first program is sent.
    /// Of two made on two devices, the older one.
    func key(make: Bool, now: Date = Date()) throws -> P256.KeyAgreement.PrivateKey? {
        if let first = try keys().first { return first }
        guard make else { return nil }
        let key = P256.KeyAgreement.PrivateKey()
        try db.write { db in try Self.write(TrainerKey(key: key.rawRepresentation, made: now), db) }
        return key
    }

    /// Every key a client may have sealed a file to, oldest first.
    func keys() throws -> [P256.KeyAgreement.PrivateKey] {
        try db.read { db in
            try Data.fetchAll(db, sql: "SELECT key FROM keys ORDER BY made, id").map { try P256.KeyAgreement.PrivateKey(rawRepresentation: $0) }
        }
    }

    static func write(_ key: TrainerKey, _ db: Database) throws {
        try db.execute(
            sql: "INSERT OR IGNORE INTO keys (id, key, made) VALUES (?, ?, ?)",
            arguments: [try key.id, key.key, key.made.timeIntervalSinceReferenceDate])
    }

    // MARK: Clients

    func clients() throws -> [TrainerClient] {
        try db.read { db in
            try String.fetchAll(db, sql: "SELECT client FROM clients ORDER BY rowid").compactMap { TrainingStore.decode(TrainerClient.self, $0) }
        }
    }

    /// Saves a client, with the phones they have: one that was another
    /// client's is theirs now, and its files with it.
    func save(_ client: TrainerClient) throws { try db.write { db in try Self.write(client, db) } }

    static func write(_ client: TrainerClient, _ db: Database) throws {
        try db.execute(
            sql: """
                INSERT INTO clients (id, slot, client) VALUES (?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET slot = excluded.slot, client = excluded.client
                """,
            arguments: [client.id, client.slot, TrainingStore.encode(client)])
        for phone in client.phones {
            try db.execute(
                sql: "INSERT INTO phones (phone, client_id) VALUES (?, ?) ON CONFLICT(phone) DO UPDATE SET client_id = excluded.client_id",
                arguments: [phone.id.id, client.id])
        }
    }

    /// Everything of a client: the rows first, so that a folder left by a
    /// stop in between is nobody's.
    func delete(clientID: String) throws {
        try db.write { db in try db.execute(sql: "DELETE FROM clients WHERE id = ?", arguments: [clientID]) }
        try deleteFolder(of: clientID)
    }

    func deleteFolder(of clientID: String) throws {
        let folder = folder(of: clientID)
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
    }

    /// Whether a client's store still has to be made to say what their
    /// files say.
    func isStale(_ clientID: String) throws -> Bool {
        try db.read { db in try Bool.fetchOne(db, sql: "SELECT stale FROM clients WHERE id = ?", arguments: [clientID]) ?? false }
    }

    func isFresh(_ clientID: String) throws {
        try db.write { db in try db.execute(sql: "UPDATE clients SET stale = 0 WHERE id = ?", arguments: [clientID]) }
    }

    // MARK: Files

    /// The files of a client that still say something, or of one phone.
    func files(of clientID: String) throws -> [ClientHistory.File] { try db.read { db in try Self.files(of: clientID, db) } }

    private static func files(of clientID: String, _ db: Database) throws -> [ClientHistory.File] {
        try Row.fetchAll(
            db, sql: """
                SELECT files.phone, files.report FROM files JOIN phones ON phones.phone = files.phone
                WHERE phones.client_id = ? AND files.report IS NOT NULL ORDER BY phones.rowid, files.made, files.number
                """, arguments: [clientID]
        ).compactMap { row in
            TrainingStore.decode(ProgressReport.self, row["report"]).map { ClientHistory.File(phone: row["phone"], report: $0) }
        }
    }

    /// Whether this very file was received before.
    func has(_ file: ClientHistory.File) throws -> Bool {
        try db.read { db in
            try Bool.fetchOne(
                db, sql: "SELECT EXISTS (SELECT 1 FROM files WHERE phone = ? AND made = ? AND number = ?)",
                arguments: [file.phone, file.report.made, file.report.number]) ?? false
        }
    }

    /// Keeps clients as they are given, a file with them, and marks their
    /// stores to be made again: all of it or nothing. A file that a later
    /// one covers is kept by its number only.
    func keep(_ clients: [TrainerClient], file: ClientHistory.File? = nil, programs: [TrainerProgram] = [], now: Date) throws {
        try db.write { db in
            for client in clients { try Self.write(client, db) }
            if let file {
                try db.execute(
                    sql: "INSERT OR IGNORE INTO files (phone, made, number, received, report) VALUES (?, ?, ?, ?, ?)",
                    arguments: [file.phone, file.report.made, file.report.number, TrainingTime.string(now), TrainingStore.encode(file.report)])
            }
            for program in programs { try Self.write(program, db) }
            for client in clients { try Self.settle(client, stale: 1, db) }
        }
    }

    /// After a change to a client's files: drops what later ones cover and
    /// marks their store to be made again. One that waits for the program
    /// from the server goes on waiting.
    static func settle(_ client: TrainerClient, stale: Int, _ db: Database) throws {
        var client = client
        let files = try Self.files(of: client.id, db)
        for (file, needed) in zip(files, ClientHistory.needed(files)) where !needed {
            try db.execute(
                sql: "UPDATE files SET report = NULL WHERE phone = ? AND made = ? AND number = ?",
                arguments: [file.phone, file.report.made, file.report.number])
        }
        client.lastFile = files.map(\.report.made).max()
        try Self.write(client, db)
        try db.execute(sql: "UPDATE clients SET stale = max(stale, ?) WHERE id = ?", arguments: [stale, client.id])
    }

    // MARK: Programs

    func programs() throws -> [TrainerProgram] {
        try db.read { db in
            try String.fetchAll(db, sql: "SELECT program FROM programs ORDER BY rowid").compactMap { TrainingStore.decode(TrainerProgram.self, $0) }
        }
    }

    func save(_ program: TrainerProgram) throws { try db.write { db in try Self.write(program, db) } }

    static func write(_ program: TrainerProgram, _ db: Database) throws {
        try db.execute(
            sql: "INSERT INTO programs (id, client_id, program) VALUES (?, ?, ?) ON CONFLICT(id) DO UPDATE SET program = excluded.program",
            arguments: [program.id, program.clientID, TrainingStore.encode(program)])
    }

    func delete(programID: String) throws {
        try db.write { db in try db.execute(sql: "DELETE FROM programs WHERE id = ?", arguments: [programID]) }
    }

    // MARK: Backup

    /// The stores a backup of `root` holds, by their paths under it.
    public static func paths(in root: URL) -> [String] {
        let files = FileManager.default
        guard files.fileExists(atPath: root.appendingPathComponent(database).path) else { return [] }
        let clients = ((try? files.contentsOfDirectory(atPath: root.appendingPathComponent("Clients").path)) ?? []).sorted()
            .map { "Clients/\($0)/training.sqlite" }
        return [database] + ([library] + clients).filter { isPath($0) && files.fileExists(atPath: root.appendingPathComponent($0).path) }
    }

    /// Whether a path is one `paths` can answer. Anything else in a file
    /// is not ours.
    public static func isPath(_ path: String) -> Bool {
        if path == database || path == library { return true }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        return parts.count == 3 && parts[0] == "Clients" && SharedProgramme.isID(parts[1]) && parts[2] == "training.sqlite"
    }

    /// Copies every store of `root` into `dest`, and answers their paths.
    @discardableResult
    public static func snapshot(_ root: URL, to dest: URL) throws -> [String] {
        let paths = paths(in: root)
        for path in paths {
            let (from, to) = (root.appendingPathComponent(path), dest.appendingPathComponent(path))
            try FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            try DatabaseQueue(path: from.path).vacuum(into: to.path)
        }
        return paths
    }

    /// Tries the stores of a folder that is not in use, as the app would
    /// open them. How many clients, and sessions of theirs.
    public static func examine(_ root: URL) throws -> [String: Int] {
        let paths = paths(in: root)
        guard paths.first == database else { return [:] }
        do {
            let db = try DatabaseQueue(path: root.appendingPathComponent(database).path)
            let (whole, newer) = try db.read { db in
                (try String.fetchOne(db, sql: "PRAGMA integrity_check(1)") == "ok", try migrator.hasBeenSuperseded(db))
            }
            guard whole else { throw StoreFileError.damaged }
            guard !newer else { throw StoreFileError.newer }
            try migrator.migrate(db)
            let clients = try db.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM clients") ?? 0 }
            try db.close()
            var sessions = 0
            for path in paths.dropFirst() { sessions += try TrainingStore.examine(root.appendingPathComponent(path))["sessions"] ?? 0 }
            return ["clients": clients, "sessions": sessions]
        } catch let error as DatabaseError {
            throw error.resultCode == .SQLITE_FULL ? error as Error : StoreFileError.damaged
        }
    }

    /// The same of the stores in use.
    public static func counts(_ root: URL) throws -> [String: Int] {
        let paths = paths(in: root)
        guard paths.first == database else { return [:] }
        let clients = try DatabaseQueue(path: root.appendingPathComponent(database).path)
            .read { try $0.tableExists("clients") ? Int.fetchOne($0, sql: "SELECT count(*) FROM clients") ?? 0 : 0 }
        let sessions = try paths.dropFirst().reduce(0) { sum, path in
            try sum + DatabaseQueue(path: root.appendingPathComponent(path).path)
                .read { try Int.fetchOne($0, sql: "SELECT count(*) FROM sessions WHERE deleted = 0") ?? 0 }
        }
        return ["clients": clients, "sessions": sessions]
    }
}
