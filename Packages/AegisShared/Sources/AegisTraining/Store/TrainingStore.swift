import AegisCore
import Foundation
import GRDB

/// The training store: one SQLite file on this device. Every screen reads
/// from here and nowhere else, so nothing waits for a network.
///
/// Every write of a record also queues it in `outbox`, which
/// `TrainingSync` drains to the server when there is one.
public final class TrainingStore: @unchecked Sendable {
    let db: DatabaseQueue
    private let reader = SnapshotReader()

    /// A store in a file. The folder is made when missing and marked so
    /// the file can be read once the device has been unlocked after a
    /// restart (a rest timer ending with the screen locked still reads it).
    public init(url: URL) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        Self.protect(folder)
        db = try DatabaseQueue(path: url.path)
        try Self.migrator.migrate(db)
        db.add(transactionObserver: reader.changes, extent: .databaseLifetime)
        // The file and what SQLite keeps beside it.
        for suffix in ["", "-wal", "-shm", "-journal"] {
            Self.protect(URL(fileURLWithPath: url.path + suffix))
        }
    }

    /// A store in memory: tests and the demo.
    public init() throws {
        db = try DatabaseQueue()
        try Self.migrator.migrate(db)
        db.add(transactionObserver: reader.changes, extent: .databaseLifetime)
    }

    /// `Application Support/Training/training.sqlite`, or the person's own.
    public static func defaultURL(for person: RecordsPerson = .original) throws -> URL {
        let support = try StoreRoot.support(for: person)
        return support.appendingPathComponent("Training", isDirectory: true).appendingPathComponent("training.sqlite")
    }

    static func protect(_ url: URL) {
        #if os(iOS) || os(watchOS)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: url.path)
        #endif
    }

    // MARK: Schema

    /// A copy of the store as one transaction sees it, in a file of its own.
    public func snapshot(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try db.vacuum(into: url.path)
    }

    /// How many rows each table has.
    public func counts() throws -> [String: Int] { try Self.counts(db) }

    private static func counts(_ db: DatabaseQueue) throws -> [String: Int] {
        try db.read { db in
            var out: [String: Int] = [:]
            for table in try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'") {
                out[table] = try Int.fetchOne(db, sql: "SELECT count(*) FROM \"\(table)\"")
            }
            return out
        }
    }

    /// For tests: as if a later version had been here.
    func pretendNewer() throws {
        try db.write { try $0.execute(sql: "INSERT INTO grdb_migrations (identifier) VALUES ('9999 later')") }
    }

    /// Tries a file that is not the open store: whole, one of these, not
    /// from a newer version, and brought up to date. Its counts.
    public static func examine(_ url: URL) throws -> [String: Int] {
        do {
            let db = try DatabaseQueue(path: url.path)
            let (whole, ours, newer) = try db.read { db in
                (try String.fetchOne(db, sql: "PRAGMA integrity_check(1)") == "ok",
                 try db.tableExists("grdb_migrations"),
                 try migrator.hasBeenSuperseded(db))
            }
            guard whole, ours else { throw StoreFileError.damaged }
            guard !newer else { throw StoreFileError.newer }
            try migrator.migrate(db)
            let counts = try counts(db)
            try db.close()
            return counts
        } catch let error as DatabaseError {
            throw error.resultCode == .SQLITE_FULL ? error as Error : StoreFileError.damaged
        }
    }

    /// One migration per change, never edited once shipped.
    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("1 records") { db in
            try db.execute(sql: """
                CREATE TABLE exercises (
                    id TEXT PRIMARY KEY NOT NULL,
                    name TEXT NOT NULL,
                    equipment TEXT NOT NULL DEFAULT 'other',
                    muscles TEXT NOT NULL DEFAULT '[]',
                    kind TEXT NOT NULL DEFAULT 'weight_reps',
                    per_side INTEGER NOT NULL DEFAULT 0,
                    default_rest_s INTEGER,
                    step REAL,
                    bar_weight REAL,
                    notes TEXT NOT NULL DEFAULT '',
                    archived INTEGER NOT NULL DEFAULT 0,
                    source_ref TEXT UNIQUE,
                    updated_at TEXT NOT NULL
                );
                CREATE TABLE routines (
                    id TEXT PRIMARY KEY NOT NULL,
                    name TEXT NOT NULL,
                    rev INTEGER NOT NULL,
                    items TEXT NOT NULL DEFAULT '[]',
                    note TEXT NOT NULL DEFAULT '',
                    archived INTEGER NOT NULL DEFAULT 0,
                    updated_at TEXT NOT NULL,
                    updated_by TEXT NOT NULL DEFAULT 'device'
                );
                CREATE TABLE routine_revs (
                    routine_id TEXT NOT NULL,
                    rev INTEGER NOT NULL,
                    items TEXT NOT NULL,
                    at TEXT NOT NULL,
                    by TEXT NOT NULL,
                    PRIMARY KEY (routine_id, rev)
                );
                CREATE TABLE schedule (
                    id INTEGER PRIMARY KEY CHECK (id = 1),
                    rotation TEXT NOT NULL DEFAULT '[]',
                    pins TEXT NOT NULL DEFAULT '{}',
                    rev INTEGER NOT NULL DEFAULT 0
                );
                CREATE TABLE sessions (
                    id TEXT PRIMARY KEY NOT NULL,
                    routine_id TEXT,
                    routine_rev INTEGER,
                    started_at TEXT NOT NULL,
                    ended_at TEXT,
                    hk_workout_uuid TEXT,
                    note TEXT NOT NULL DEFAULT '',
                    device TEXT NOT NULL DEFAULT 'phone',
                    energy_kcal REAL,
                    hr_avg REAL,
                    hr_min REAL,
                    hr_max REAL,
                    source_ref TEXT UNIQUE
                );
                CREATE TABLE sets (
                    id TEXT PRIMARY KEY NOT NULL,
                    session_id TEXT NOT NULL,
                    exercise_id TEXT NOT NULL,
                    ord INTEGER NOT NULL,
                    kind TEXT NOT NULL DEFAULT 'work',
                    weight REAL,
                    unit TEXT NOT NULL DEFAULT 'lb',
                    reps INTEGER,
                    seconds INTEGER,
                    rpe REAL,
                    done_at TEXT,
                    rest_before_s INTEGER,
                    hr_avg REAL,
                    hr_peak REAL,
                    device TEXT NOT NULL DEFAULT 'phone',
                    note TEXT NOT NULL DEFAULT '',
                    deleted INTEGER NOT NULL DEFAULT 0,
                    source_ref TEXT UNIQUE
                );
                CREATE INDEX sets_session ON sets (session_id);
                CREATE INDEX sets_exercise ON sets (exercise_id);
                CREATE TABLE settings (
                    key TEXT PRIMARY KEY NOT NULL,
                    value TEXT NOT NULL
                );
                CREATE TABLE outbox (
                    type TEXT NOT NULL,
                    record_id TEXT NOT NULL,
                    attempts INTEGER NOT NULL DEFAULT 0,
                    queued_at TEXT NOT NULL,
                    PRIMARY KEY (type, record_id)
                );
                """)
        }
        // This device only, never sent: the session that is running, with
        // today's changes to it and the rest timer's end time.
        migrator.registerMigration("2 active session") { db in
            try db.execute(sql: """
                CREATE TABLE active_session (
                    id INTEGER PRIMARY KEY CHECK (id = 1),
                    session_id TEXT NOT NULL,
                    plan TEXT NOT NULL
                );
                """)
        }
        // What a sync needs to know: the server's revision of a routine
        // and of the schedule, which records it has heard of, what it
        // refused, and the changes of its own that crossed with ours.
        migrator.registerMigration("3 sync") { db in
            try db.execute(sql: """
                ALTER TABLE exercises ADD COLUMN step_unit TEXT;
                ALTER TABLE exercises ADD COLUMN bar_unit TEXT;
                ALTER TABLE routines ADD COLUMN server_rev INTEGER NOT NULL DEFAULT 0;
                ALTER TABLE schedule ADD COLUMN server_rev INTEGER NOT NULL DEFAULT 0;
                ALTER TABLE sessions ADD COLUMN deleted INTEGER NOT NULL DEFAULT 0;
                ALTER TABLE outbox ADD COLUMN refused TEXT;
                ALTER TABLE outbox ADD COLUMN gen INTEGER NOT NULL DEFAULT 0;
                CREATE TABLE sync_known (
                    type TEXT NOT NULL,
                    record_id TEXT NOT NULL,
                    PRIMARY KEY (type, record_id)
                );
                CREATE TABLE sync_conflicts (
                    type TEXT NOT NULL,
                    record_id TEXT NOT NULL,
                    server TEXT NOT NULL,
                    at TEXT NOT NULL,
                    PRIMARY KEY (type, record_id)
                );
                CREATE TABLE sync_state (
                    key TEXT PRIMARY KEY NOT NULL,
                    value TEXT NOT NULL
                );
                """)
            // A step and a bar had no unit: they were read in the unit of
            // the set. Give each the unit its exercise was last logged in.
            let fallback = try String.fetchOne(db, sql: "SELECT value FROM settings WHERE key = 'units'") ?? "lb"
            for row in try Row.fetchAll(db, sql: "SELECT id FROM exercises WHERE step IS NOT NULL OR bar_weight IS NOT NULL") {
                let id: String = row["id"]
                let unit = try lastUnit(of: id, db) ?? fallback
                try db.execute(
                    sql: """
                        UPDATE exercises SET step_unit = CASE WHEN step IS NULL THEN NULL ELSE ? END,
                            bar_unit = CASE WHEN bar_weight IS NULL THEN NULL ELSE ? END WHERE id = ?
                        """,
                    arguments: [unit, unit, id])
            }
            // Weekday pins were keyed "1" to "7"; the server keys them
            // "mon" to "sun".
            if let text = try String.fetchOne(db, sql: "SELECT pins FROM schedule WHERE id = 1"),
               let pins = decode([String: String].self, text) {
                let named = Schedule.namedPins(pins)
                if named != pins {
                    try db.execute(sql: "UPDATE schedule SET pins = ? WHERE id = 1", arguments: [encode(named)])
                }
            }
        }
        // This device only, never sent: the trainers whose programmes are
        // followed here, and the key made for each (`TrainerLink`).
        migrator.registerMigration("4 trainers") { db in
            try db.execute(sql: "CREATE TABLE trainers (key TEXT PRIMARY KEY NOT NULL, link TEXT NOT NULL)")
        }
        return migrator
    }

    /// The unit of the newest set of an exercise, removed ones included.
    static func lastUnit(of exerciseID: String, _ db: Database) throws -> String? {
        try String.fetchOne(
            db, sql: "SELECT unit FROM sets WHERE exercise_id = ? ORDER BY done_at IS NULL, done_at DESC, rowid DESC LIMIT 1",
            arguments: [exerciseID])
    }

    /// The migrations applied, in order (for a test and for diagnostics).
    public func appliedMigrations() throws -> [String] {
        try db.read { db in try Self.migrator.appliedMigrations(db) }
    }

    // MARK: Reading

    /// Everything, as it stands now. The derived figures want all of it;
    /// only what was written since the last call is read.
    public func snapshot() throws -> TrainingSnapshot {
        try db.read { db in try reader.read(db) }
    }

    static func seenRevs(_ db: Database) throws -> [String: Int] {
        try String.fetchOne(db, sql: "SELECT value FROM settings WHERE key = ?", arguments: [SettingKey.programmeSeen])
            .flatMap { decode([String: Int].self, $0) } ?? [:]
    }

    /// Where a session's records are: what of it waits to be sent, whether
    /// the server has been sent it, whether Health has its workout.
    public func saved(sessionID: String) throws -> SessionSaved {
        try db.read { db in
            let mine = """
                (type = 'session' AND record_id = ?)
                OR (type = 'set' AND record_id IN (SELECT id FROM sets WHERE session_id = ?))
                """
            let waiting = try Int.fetchOne(
                db, sql: "SELECT COUNT(*) FROM outbox WHERE \(mine)", arguments: [sessionID, sessionID]) ?? 0
            let refused = try Int.fetchOne(
                db, sql: "SELECT COUNT(*) FROM outbox WHERE refused IS NOT NULL AND (\(mine))", arguments: [sessionID, sessionID]) ?? 0
            let sent = try Int.fetchOne(
                db, sql: "SELECT COUNT(*) FROM sync_known WHERE type = 'session' AND record_id = ?", arguments: [sessionID]) ?? 0
            let workout = try String.fetchOne(db, sql: "SELECT hk_workout_uuid FROM sessions WHERE id = ?", arguments: [sessionID])
            return SessionSaved(waiting: waiting, refused: refused > 0, sent: sent > 0, inHealth: !(workout ?? "").isEmpty)
        }
    }

    public func exercise(id: String) throws -> Exercise? {
        try db.read { db in try Row.fetchOne(db, sql: "SELECT * FROM exercises WHERE id = ?", arguments: [id]).map(Self.exercise) }
    }

    public func routine(id: String) throws -> Routine? {
        try db.read { db in try Row.fetchOne(db, sql: "SELECT * FROM routines WHERE id = ?", arguments: [id]).map(Self.routine) }
    }

    public func session(id: String) throws -> SessionRecord? {
        try db.read { db in try Row.fetchOne(db, sql: "SELECT * FROM sessions WHERE id = ?", arguments: [id]).map(Self.session) }
    }

    /// A set by id, tombstones included.
    public func set(id: String) throws -> SetRecord? {
        try db.read { db in try Row.fetchOne(db, sql: "SELECT * FROM sets WHERE id = ?", arguments: [id]).map(Self.set) }
    }

    /// Every row of `sets`, tombstones included.
    public func allSets() throws -> [SetRecord] {
        try db.read { db in try Row.fetchAll(db, sql: "SELECT * FROM sets").map(Self.set) }
    }

    /// A routine's earlier versions, newest first.
    public func routineRevs(id: String) throws -> [RoutineRev] {
        try db.read { db in
            try Row.fetchAll(
                db, sql: "SELECT * FROM routine_revs WHERE routine_id = ? ORDER BY rev DESC", arguments: [id]
            ).map(Self.routineRev)
        }
    }

    /// What waits to be sent, oldest first.
    public func outbox() throws -> [OutboxEntry] {
        try db.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM outbox ORDER BY queued_at, rowid").compactMap { row in
                guard let type = RecordType(rawValue: row["type"]) else { return nil }
                return OutboxEntry(
                    recordID: row["record_id"], type: type, attempts: row["attempts"], queuedAt: row["queued_at"],
                    refused: row["refused"], gen: row["gen"])
            }
        }
    }

    public func settings() throws -> TrainingSettings {
        try db.read { db in try Self.settings(db) }
    }

    static func settings(_ db: Database) throws -> TrainingSettings {
        var settings = TrainingSettings()
        for row in try Row.fetchAll(db, sql: "SELECT key, value FROM settings") {
            let key: String = row["key"]
            let value: String = row["value"]
            switch key {
            case SettingKey.units: settings.units = WeightUnit(rawValue: value) ?? settings.units
            case SettingKey.defaultRest: settings.defaultRestS = Int(value) ?? settings.defaultRestS
            case SettingKey.sync: settings.syncEnabled = value != "off"
            default: break
            }
        }
        return settings
    }

    // MARK: Writing

    public func save(_ exercise: Exercise, now: Date = Date()) throws {
        try db.write { db in
            var exercise = exercise
            exercise.updatedAt = TrainingTime.string(now)
            // A step or a bar always has a unit: the one the exercise was
            // last logged in, else the one new exercises start in.
            if exercise.step == nil { exercise.stepUnit = nil }
            if exercise.barWeight == nil { exercise.barUnit = nil }
            if (exercise.step != nil && exercise.stepUnit == nil) || (exercise.barWeight != nil && exercise.barUnit == nil) {
                let last = try Self.lastUnit(of: exercise.id, db).flatMap(WeightUnit.init)
                let unit = try last ?? Self.settings(db).units
                if exercise.step != nil, exercise.stepUnit == nil { exercise.stepUnit = unit }
                if exercise.barWeight != nil, exercise.barUnit == nil { exercise.barUnit = unit }
            }
            try Self.write(exercise, db)
            try Self.queue(.exercise, exercise.id, now, db)
        }
    }

    /// Writes a routine as its next revision and keeps the one it
    /// replaces. `routine.rev` is ignored: the store counts.
    @discardableResult
    public func save(_ routine: Routine, by: UpdatedBy = .device, now: Date = Date()) throws -> Routine {
        try db.write { db in try Self.put(routine, by: by, now, db) }
    }

    private static func put(_ routine: Routine, by: UpdatedBy, _ now: Date, _ db: Database) throws -> Routine {
        var routine = routine
        if let row = try Row.fetchOne(db, sql: "SELECT * FROM routines WHERE id = ?", arguments: [routine.id]) {
            let old = Self.routine(row)
            // Saved with nothing changed: not a new revision.
            if old.name == routine.name, old.items == routine.items, old.note == routine.note, old.archived == routine.archived {
                return old
            }
            try db.execute(
                sql: "INSERT OR REPLACE INTO routine_revs (routine_id, rev, items, at, by) VALUES (?, ?, ?, ?, ?)",
                arguments: [old.id, old.rev, Self.encode(old.items), old.updatedAt, old.updatedBy.rawValue])
            routine.rev = old.rev + 1
        } else {
            routine.rev = 1
        }
        routine.updatedAt = TrainingTime.string(now)
        routine.updatedBy = by
        try Self.write(routine, db)
        try Self.queue(.routine, routine.id, now, db)
        return routine
    }

    public func save(_ schedule: Schedule, now: Date = Date()) throws {
        try db.write { db in
            var schedule = schedule
            schedule.pins = Schedule.namedPins(schedule.pins)
            let rev = try Int.fetchOne(db, sql: "SELECT rev FROM schedule WHERE id = 1") ?? 0
            schedule.rev = rev + 1
            try Self.write(schedule, db)
            try Self.queue(.schedule, Schedule.recordID, now, db)
        }
    }

    /// Writes a received programme (`ProgrammeArrival`), all of it or none,
    /// and queues each record as if it had been made here.
    /// `updates`: routines that are here already, each written as its next
    /// revision. `link`: the trainer the programme is from.
    public func add(
        _ records: ProgrammeArrival.Records, updates: [Routine] = [], link: TrainerLink? = nil, now: Date = Date()
    ) throws {
        try db.write { db in
            let at = TrainingTime.string(now)
            if let link { try Self.write(link, db) }
            for var exercise in records.exercises {
                exercise.updatedAt = at
                try Self.write(exercise, db)
                try Self.queue(.exercise, exercise.id, now, db)
            }
            for var routine in records.routines {
                (routine.rev, routine.updatedAt, routine.updatedBy) = (1, at, .device)
                try Self.write(routine, db)
                try Self.queue(.routine, routine.id, now, db)
            }
            for routine in updates { _ = try Self.put(routine, by: .device, now, db) }
            if var schedule = records.schedule {
                schedule.rev = (try Int.fetchOne(db, sql: "SELECT rev FROM schedule WHERE id = 1") ?? 0) + 1
                try Self.write(schedule, db)
                try Self.queue(.schedule, Schedule.recordID, now, db)
            }
        }
    }

    // MARK: Trainers

    /// The trainers followed here, in the order they were added.
    public func trainerLinks() throws -> [TrainerLink] {
        try db.read { db in
            try String.fetchAll(db, sql: "SELECT link FROM trainers ORDER BY rowid").compactMap { Self.decode(TrainerLink.self, $0) }
        }
    }

    public func save(_ link: TrainerLink) throws { try db.write { db in try Self.write(link, db) } }

    private static func write(_ link: TrainerLink, _ db: Database) throws {
        try db.execute(
            sql: "INSERT INTO trainers (key, link) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET link = excluded.link",
            arguments: [link.trainer.base64EncodedString(), encode(link)])
    }

    public func save(_ session: SessionRecord, now: Date = Date()) throws {
        try db.write { db in
            try Self.write(session, db)
            try Self.queue(.session, session.id, now, db)
        }
    }

    public func save(_ set: SetRecord, now: Date = Date()) throws {
        try db.write { db in
            try Self.write(set, db)
            try Self.queue(.set, set.id, now, db)
        }
    }

    /// Removes a set: the row stays, marked, and is queued so the server
    /// hears of it.
    public func removeSet(id: String, now: Date = Date()) throws {
        try db.write { db in
            try db.execute(sql: "UPDATE sets SET deleted = 1 WHERE id = ?", arguments: [id])
            guard db.changesCount > 0 else { return }
            try Self.queue(.set, id, now, db)
        }
    }

    /// Takes back a session that was started and never used: no set was
    /// logged in it. Refused (false) when it has any set row.
    @discardableResult
    public func discardEmptySession(id: String, now: Date = Date()) throws -> Bool {
        try db.write { db in
            let sets = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sets WHERE session_id = ?", arguments: [id]) ?? 0
            guard sets == 0 else { return false }
            try Self.remove(sessionID: id, now, db)
            return true
        }
    }

    /// Removes a session and its sets. A session the server may have
    /// heard of stays as a tombstone and is queued, so the server removes
    /// it too; one that never left this device is simply deleted.
    public func removeSession(id: String, now: Date = Date()) throws {
        try db.write { db in try Self.remove(sessionID: id, now, db) }
    }

    private static func remove(sessionID id: String, _ now: Date, _ db: Database) throws {
        // The server removes a session's sets with it: none need sending.
        try db.execute(
            sql: "DELETE FROM outbox WHERE type = 'set' AND record_id IN (SELECT id FROM sets WHERE session_id = ?)",
            arguments: [id])
        try db.execute(sql: "DELETE FROM active_session WHERE session_id = ?", arguments: [id])
        let known = try Int.fetchOne(
            db, sql: "SELECT COUNT(*) FROM sync_known WHERE type = 'session' AND record_id = ?", arguments: [id]) ?? 0
        if known > 0 {
            try db.execute(sql: "UPDATE sessions SET deleted = 1 WHERE id = ?", arguments: [id])
            try db.execute(sql: "UPDATE sets SET deleted = 1 WHERE session_id = ?", arguments: [id])
            try queue(.session, id, now, db)
        } else {
            try db.execute(sql: "DELETE FROM sets WHERE session_id = ?", arguments: [id])
            try db.execute(sql: "DELETE FROM sessions WHERE id = ?", arguments: [id])
            try db.execute(sql: "DELETE FROM outbox WHERE type = 'session' AND record_id = ?", arguments: [id])
        }
    }

    /// Makes the finished sessions these and no others: a client's, as
    /// their files say. What is the same already is left alone, so a file
    /// that says nothing new writes nothing.
    func replaceHistory(exercises: [Exercise], sessions: [SessionRecord], sets: [SetRecord], now: Date = Date()) throws {
        let held = try snapshot()
        let old = Dictionary(held.sessions.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let oldSets = Dictionary(try allSets().filter { !$0.deleted }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let kept = Set(sessions.map(\.id)), keptSets = Set(sets.map(\.id))
        try db.write { db in
            for exercise in exercises where held.exercise(exercise.id) == nil {
                try Self.write(exercise, db)
                try Self.queue(.exercise, exercise.id, now, db)
            }
            for id in old.keys where !kept.contains(id) { try Self.remove(sessionID: id, now, db) }
            for session in sessions where old[session.id] != session {
                try Self.write(session, db)
                try Self.queue(.session, session.id, now, db)
            }
            for (id, set) in oldSets where kept.contains(set.sessionID) && !keptSets.contains(id) {
                try db.execute(sql: "UPDATE sets SET deleted = 1 WHERE id = ?", arguments: [id])
                try Self.queue(.set, id, now, db)
            }
            for set in sets where oldSets[set.id] != set {
                try Self.write(set, db)
                try Self.queue(.set, set.id, now, db)
            }
        }
    }

    /// The owner has looked at a routine as it stands at `rev` and keeps
    /// it: its change is no longer shown as news. This device's own note,
    /// not a record: nothing is queued.
    public func markSeen(routineID: String, rev: Int) throws {
        try db.write { db in
            var seen = try Self.seenRevs(db)
            seen[routineID] = max(rev, seen[routineID] ?? 0)
            try db.execute(
                sql: "INSERT OR REPLACE INTO settings (key, value) VALUES (?, ?)",
                arguments: [SettingKey.programmeSeen, Self.encode(seen)])
        }
    }

    /// Settings are the device's own: not queued.
    public func save(_ settings: TrainingSettings) throws {
        try db.write { db in
            for (key, value) in [
                (SettingKey.units, settings.units.rawValue), (SettingKey.defaultRest, "\(settings.defaultRestS)"),
                (SettingKey.sync, settings.syncEnabled ? "on" : "off"),
            ] {
                try db.execute(sql: "INSERT OR REPLACE INTO settings (key, value) VALUES (?, ?)", arguments: [key, value])
            }
        }
    }

    /// Fills a store with records that are taken as already known
    /// elsewhere: nothing is queued. The demo's history, and later what a
    /// sync brings down.
    public func load(
        exercises: [Exercise] = [], routines: [Routine] = [], schedule: Schedule? = nil,
        sessions: [SessionRecord] = [], sets: [SetRecord] = [], revs: [RoutineRev] = []
    ) throws {
        try db.write { db in
            for exercise in exercises { try Self.write(exercise, db) }
            for routine in routines { try Self.write(routine, db) }
            for rev in revs {
                try db.execute(
                    sql: "INSERT OR REPLACE INTO routine_revs (routine_id, rev, items, at, by) VALUES (?, ?, ?, ?, ?)",
                    arguments: [rev.routineID, rev.rev, Self.encode(rev.items), rev.at, rev.by.rawValue])
            }
            if let schedule { try Self.write(schedule, db) }
            for session in sessions { try Self.write(session, db) }
            for set in sets { try Self.write(set, db) }
        }
    }

    // MARK: The catalog

    /// The server's standard movements and the first weights it suggests,
    /// kept as it sent them so the picker has them with no network. They
    /// are the server's, not records of this device: nothing is queued.
    public func saveCatalog(_ catalog: [CatalogEntry], rev: Int, starts: [StartWeight] = []) throws {
        try db.write { db in
            try Self.setSyncState(SyncKey.catalog, Self.encode(catalog), db)
            try Self.setSyncState(SyncKey.catalogRev, "\(rev)", db)
            try Self.setSyncState(SyncKey.starts, Self.encode(starts), db)
        }
    }

    /// The revision of the catalog held here, 0 for none.
    public func catalogRev() throws -> Int {
        try db.read { db in try Self.catalogRev(db) }
    }

    static func catalogRev(_ db: Database) throws -> Int {
        guard try syncState(SyncKey.catalog, db) != nil else { return 0 }
        return Int(try syncState(SyncKey.catalogRev, db) ?? "") ?? 0
    }

    // MARK: The running session

    public func activePlan() throws -> SessionPlan? {
        try db.read { db in
            guard let text = try String.fetchOne(db, sql: "SELECT plan FROM active_session WHERE id = 1") else { return nil }
            return Self.decode(SessionPlan.self, text)
        }
    }

    public func saveActivePlan(_ plan: SessionPlan?) throws {
        try db.write { db in try Self.write(activePlan: plan, db) }
    }

    /// The same without waiting for it. The store does one thing after
    /// another in the order asked, so whoever reads it next finds the plan.
    func keepActivePlan(_ plan: SessionPlan?) {
        db.asyncWrite({ db in try Self.write(activePlan: plan, db) }, completion: { _, _ in })
    }

    private static func write(activePlan plan: SessionPlan?, _ db: Database) throws {
        guard let plan else {
            try db.execute(sql: "DELETE FROM active_session")
            return
        }
        try db.execute(
            sql: "INSERT OR REPLACE INTO active_session (id, session_id, plan) VALUES (1, ?, ?)",
            arguments: [plan.sessionID, encode(plan)])
    }

    // MARK: Rows

    static func queue(_ type: RecordType, _ id: String, _ now: Date, _ db: Database) throws {
        // A record already waiting keeps its place and its attempts. It is
        // a new copy, so an old refusal no longer holds and an answer about
        // the copy before it must not clear it.
        try db.execute(
            sql: """
                INSERT INTO outbox (type, record_id, attempts, queued_at) VALUES (?, ?, 0, ?)
                ON CONFLICT(type, record_id) DO UPDATE SET gen = gen + 1, refused = NULL
                """,
            arguments: [type.rawValue, id, TrainingTime.string(now)])
    }

    static func write(_ e: Exercise, _ db: Database) throws {
        try db.execute(
            sql: """
                INSERT OR REPLACE INTO exercises
                (id, name, equipment, muscles, kind, per_side, default_rest_s, step, step_unit, bar_weight, bar_unit, notes, archived, source_ref, updated_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
            arguments: [
                e.id, e.name, e.equipment.rawValue, encode(e.muscles), e.kind.rawValue, e.perSide, e.defaultRestS, e.step,
                e.stepUnit?.rawValue, e.barWeight, e.barUnit?.rawValue, e.notes, e.archived, e.sourceRef, e.updatedAt,
            ])
    }

    static func write(_ r: Routine, _ db: Database) throws {
        try db.execute(
            sql: """
                INSERT INTO routines (id, name, rev, items, note, archived, updated_at, updated_by)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET name = excluded.name, rev = excluded.rev, items = excluded.items,
                    note = excluded.note, archived = excluded.archived, updated_at = excluded.updated_at,
                    updated_by = excluded.updated_by
                """,
            arguments: [r.id, r.name, r.rev, encode(r.items), r.note, r.archived, r.updatedAt, r.updatedBy.rawValue])
    }

    static func write(_ s: Schedule, _ db: Database) throws {
        try db.execute(
            sql: """
                INSERT INTO schedule (id, rotation, pins, rev) VALUES (1, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET rotation = excluded.rotation, pins = excluded.pins, rev = excluded.rev
                """,
            arguments: [encode(s.rotation), encode(s.pins), s.rev])
    }

    static func write(_ s: SessionRecord, _ db: Database) throws {
        try db.execute(
            sql: """
                INSERT OR REPLACE INTO sessions
                (id, routine_id, routine_rev, started_at, ended_at, hk_workout_uuid, note, device, energy_kcal, hr_avg, hr_min, hr_max, source_ref, deleted)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
            arguments: [
                s.id, s.routineID, s.routineRev, s.startedAt, s.endedAt, s.hkWorkoutUUID, s.note, s.device.rawValue,
                s.energyKcal, s.hrAvg, s.hrMin, s.hrMax, s.sourceRef, s.deleted,
            ])
    }

    static func write(_ s: SetRecord, _ db: Database) throws {
        try db.execute(
            sql: """
                INSERT OR REPLACE INTO sets
                (id, session_id, exercise_id, ord, kind, weight, unit, reps, seconds, rpe, done_at, rest_before_s, hr_avg, hr_peak, device, note, deleted, source_ref)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
            arguments: [
                s.id, s.sessionID, s.exerciseID, s.ord, s.kind.rawValue, s.weight, s.unit.rawValue, s.reps, s.seconds,
                s.rpe, s.doneAt, s.restBeforeS, s.hrAvg, s.hrPeak, s.device.rawValue, s.note, s.deleted, s.sourceRef,
            ])
    }

    static func exercise(_ row: Row) -> Exercise {
        Exercise(
            id: row["id"], name: row["name"], equipment: Equipment(rawValue: row["equipment"]) ?? .other,
            muscles: decode([String].self, row["muscles"]) ?? [], kind: ExerciseKind(rawValue: row["kind"]) ?? .weightReps,
            perSide: row["per_side"], defaultRestS: row["default_rest_s"], step: row["step"],
            stepUnit: (row["step_unit"] as String?).flatMap(WeightUnit.init), barWeight: row["bar_weight"],
            barUnit: (row["bar_unit"] as String?).flatMap(WeightUnit.init),
            notes: row["notes"], archived: row["archived"], sourceRef: row["source_ref"], updatedAt: row["updated_at"])
    }

    static func routine(_ row: Row) -> Routine {
        Routine(
            id: row["id"], name: row["name"], rev: row["rev"], items: decode([RoutineItem].self, row["items"]) ?? [],
            note: row["note"], archived: row["archived"], updatedAt: row["updated_at"],
            updatedBy: UpdatedBy(rawValue: row["updated_by"]) ?? .device)
    }

    static func routineRev(_ row: Row) -> RoutineRev {
        RoutineRev(
            routineID: row["routine_id"], rev: row["rev"], items: decode([RoutineItem].self, row["items"]) ?? [],
            at: row["at"], by: UpdatedBy(rawValue: row["by"]) ?? .device)
    }

    static func schedule(_ row: Row) -> Schedule {
        Schedule(
            rotation: decode([String].self, row["rotation"]) ?? [], pins: decode([String: String].self, row["pins"]) ?? [:],
            rev: row["rev"])
    }

    static func session(_ row: Row) -> SessionRecord {
        SessionRecord(
            id: row["id"], routineID: row["routine_id"], routineRev: row["routine_rev"], startedAt: row["started_at"],
            endedAt: row["ended_at"], hkWorkoutUUID: row["hk_workout_uuid"], note: row["note"],
            device: RecordDevice(rawValue: row["device"]) ?? .phone, energyKcal: row["energy_kcal"], hrAvg: row["hr_avg"],
            hrMin: row["hr_min"], hrMax: row["hr_max"], sourceRef: row["source_ref"], deleted: row["deleted"])
    }

    static func set(_ row: Row) -> SetRecord {
        SetRecord(
            id: row["id"], sessionID: row["session_id"], exerciseID: row["exercise_id"], ord: row["ord"],
            kind: SetKind(rawValue: row["kind"]) ?? .work, weight: row["weight"],
            unit: WeightUnit(rawValue: row["unit"]) ?? .lb, reps: row["reps"], seconds: row["seconds"], rpe: row["rpe"],
            doneAt: row["done_at"], restBeforeS: row["rest_before_s"], hrAvg: row["hr_avg"], hrPeak: row["hr_peak"],
            device: RecordDevice(rawValue: row["device"]) ?? .phone, note: row["note"], deleted: row["deleted"],
            sourceRef: row["source_ref"])
    }

    static func encode<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(value) else { return "null" }
        return String(decoding: data, as: UTF8.self)
    }

    static func decode<T: Decodable>(_ type: T.Type, _ text: String) -> T? {
        try? JSONDecoder().decode(type, from: Data(text.utf8))
    }
}
