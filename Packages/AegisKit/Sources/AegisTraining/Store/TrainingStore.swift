import Foundation
import GRDB

/// The training store: one SQLite file on this device. Every screen reads
/// from here and nowhere else, so nothing waits for a network.
///
/// Every write of a record also queues it in `outbox`. Nothing sends the
/// queue yet (`SyncClient`); it is there so that the first sync has
/// everything to send.
public final class TrainingStore: @unchecked Sendable {
    private let db: DatabaseQueue

    /// A store in a file. The folder is made when missing and marked so
    /// the file can be read once the device has been unlocked after a
    /// restart (a rest timer ending with the screen locked still reads it).
    public init(url: URL) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        Self.protect(folder)
        db = try DatabaseQueue(path: url.path)
        try Self.migrator.migrate(db)
        // The file and what SQLite keeps beside it.
        for suffix in ["", "-wal", "-shm", "-journal"] {
            Self.protect(URL(fileURLWithPath: url.path + suffix))
        }
    }

    /// A store in memory: tests and the demo.
    public init() throws {
        db = try DatabaseQueue()
        try Self.migrator.migrate(db)
    }

    /// `Application Support/Training/training.sqlite`.
    public static func defaultURL() throws -> URL {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return support.appendingPathComponent("Training", isDirectory: true).appendingPathComponent("training.sqlite")
    }

    private static func protect(_ url: URL) {
        #if os(iOS) || os(watchOS)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: url.path)
        #endif
    }

    // MARK: Schema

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
        return migrator
    }

    /// The migrations applied, in order (for a test and for diagnostics).
    public func appliedMigrations() throws -> [String] {
        try db.read { db in try Self.migrator.appliedMigrations(db) }
    }

    // MARK: Reading

    /// Everything, read in one go. The store is small (a few thousand
    /// sets a year), and the derived figures want all of it.
    public func snapshot() throws -> TrainingSnapshot {
        try db.read { db in
            let exercises = try Row.fetchAll(db, sql: "SELECT * FROM exercises").map(Self.exercise)
            let routines = try Row.fetchAll(db, sql: "SELECT * FROM routines").map(Self.routine)
            let schedule = try Row.fetchOne(db, sql: "SELECT * FROM schedule WHERE id = 1").map(Self.schedule) ?? Schedule()
            let sessions = try Row.fetchAll(db, sql: "SELECT * FROM sessions").map(Self.session)
            let sets = try Row.fetchAll(db, sql: "SELECT * FROM sets WHERE deleted = 0").map(Self.set)
            let outbox = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM outbox") ?? 0
            return TrainingSnapshot(
                exercises: exercises, routines: routines, schedule: schedule, sessions: sessions, sets: sets,
                settings: try Self.settings(db), outboxCount: outbox)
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
            ).map { row in
                RoutineRev(
                    routineID: row["routine_id"], rev: row["rev"], items: Self.decode([RoutineItem].self, row["items"]) ?? [],
                    at: row["at"], by: UpdatedBy(rawValue: row["by"]) ?? .device)
            }
        }
    }

    /// What waits to be sent, oldest first.
    public func outbox() throws -> [OutboxEntry] {
        try db.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM outbox ORDER BY queued_at, rowid").compactMap { row in
                guard let type = RecordType(rawValue: row["type"]) else { return nil }
                return OutboxEntry(recordID: row["record_id"], type: type, attempts: row["attempts"], queuedAt: row["queued_at"])
            }
        }
    }

    public func settings() throws -> TrainingSettings {
        try db.read { db in try Self.settings(db) }
    }

    private static func settings(_ db: Database) throws -> TrainingSettings {
        var settings = TrainingSettings()
        for row in try Row.fetchAll(db, sql: "SELECT key, value FROM settings") {
            let key: String = row["key"]
            let value: String = row["value"]
            switch key {
            case SettingKey.units: settings.units = WeightUnit(rawValue: value) ?? settings.units
            case SettingKey.defaultRest: settings.defaultRestS = Int(value) ?? settings.defaultRestS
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
            try Self.write(exercise, db)
            try Self.queue(.exercise, exercise.id, now, db)
        }
    }

    /// Writes a routine as its next revision and keeps the one it
    /// replaces. `routine.rev` is ignored: the store counts.
    @discardableResult
    public func save(_ routine: Routine, by: UpdatedBy = .device, now: Date = Date()) throws -> Routine {
        try db.write { db in
            var routine = routine
            if let row = try Row.fetchOne(db, sql: "SELECT * FROM routines WHERE id = ?", arguments: [routine.id]) {
                let old = Self.routine(row)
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
    }

    public func save(_ schedule: Schedule, now: Date = Date()) throws {
        try db.write { db in
            var schedule = schedule
            let rev = try Int.fetchOne(db, sql: "SELECT rev FROM schedule WHERE id = 1") ?? 0
            schedule.rev = rev + 1
            try Self.write(schedule, db)
            try Self.queue(.schedule, Schedule.recordID, now, db)
        }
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
    public func discardEmptySession(id: String) throws -> Bool {
        try db.write { db in
            let sets = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM sets WHERE session_id = ?", arguments: [id]) ?? 0
            guard sets == 0 else { return false }
            try db.execute(sql: "DELETE FROM sessions WHERE id = ?", arguments: [id])
            try db.execute(sql: "DELETE FROM outbox WHERE type = 'session' AND record_id = ?", arguments: [id])
            try db.execute(sql: "DELETE FROM active_session WHERE session_id = ?", arguments: [id])
            return true
        }
    }

    /// Settings are the device's own: not queued.
    public func save(_ settings: TrainingSettings) throws {
        try db.write { db in
            for (key, value) in [
                (SettingKey.units, settings.units.rawValue), (SettingKey.defaultRest, "\(settings.defaultRestS)"),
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
        sessions: [SessionRecord] = [], sets: [SetRecord] = []
    ) throws {
        try db.write { db in
            for exercise in exercises { try Self.write(exercise, db) }
            for routine in routines { try Self.write(routine, db) }
            if let schedule { try Self.write(schedule, db) }
            for session in sessions { try Self.write(session, db) }
            for set in sets { try Self.write(set, db) }
        }
    }

    // MARK: The running session

    public func activePlan() throws -> SessionPlan? {
        try db.read { db in
            guard let text = try String.fetchOne(db, sql: "SELECT plan FROM active_session WHERE id = 1") else { return nil }
            return Self.decode(SessionPlan.self, text)
        }
    }

    public func saveActivePlan(_ plan: SessionPlan?) throws {
        try db.write { db in
            guard let plan else {
                try db.execute(sql: "DELETE FROM active_session")
                return
            }
            try db.execute(
                sql: "INSERT OR REPLACE INTO active_session (id, session_id, plan) VALUES (1, ?, ?)",
                arguments: [plan.sessionID, Self.encode(plan)])
        }
    }

    // MARK: Rows

    private static func queue(_ type: RecordType, _ id: String, _ now: Date, _ db: Database) throws {
        // A record already waiting keeps its place and its attempts.
        try db.execute(
            sql: "INSERT OR IGNORE INTO outbox (type, record_id, attempts, queued_at) VALUES (?, ?, 0, ?)",
            arguments: [type.rawValue, id, TrainingTime.string(now)])
    }

    private static func write(_ e: Exercise, _ db: Database) throws {
        try db.execute(
            sql: """
                INSERT OR REPLACE INTO exercises
                (id, name, equipment, muscles, kind, per_side, default_rest_s, step, bar_weight, notes, archived, source_ref, updated_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
            arguments: [
                e.id, e.name, e.equipment.rawValue, encode(e.muscles), e.kind.rawValue, e.perSide, e.defaultRestS, e.step,
                e.barWeight, e.notes, e.archived, e.sourceRef, e.updatedAt,
            ])
    }

    private static func write(_ r: Routine, _ db: Database) throws {
        try db.execute(
            sql: """
                INSERT OR REPLACE INTO routines (id, name, rev, items, note, archived, updated_at, updated_by)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                """,
            arguments: [r.id, r.name, r.rev, encode(r.items), r.note, r.archived, r.updatedAt, r.updatedBy.rawValue])
    }

    private static func write(_ s: Schedule, _ db: Database) throws {
        try db.execute(
            sql: "INSERT OR REPLACE INTO schedule (id, rotation, pins, rev) VALUES (1, ?, ?, ?)",
            arguments: [encode(s.rotation), encode(s.pins), s.rev])
    }

    private static func write(_ s: SessionRecord, _ db: Database) throws {
        try db.execute(
            sql: """
                INSERT OR REPLACE INTO sessions
                (id, routine_id, routine_rev, started_at, ended_at, hk_workout_uuid, note, device, energy_kcal, hr_avg, hr_min, hr_max, source_ref)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
            arguments: [
                s.id, s.routineID, s.routineRev, s.startedAt, s.endedAt, s.hkWorkoutUUID, s.note, s.device.rawValue,
                s.energyKcal, s.hrAvg, s.hrMin, s.hrMax, s.sourceRef,
            ])
    }

    private static func write(_ s: SetRecord, _ db: Database) throws {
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

    private static func exercise(_ row: Row) -> Exercise {
        Exercise(
            id: row["id"], name: row["name"], equipment: Equipment(rawValue: row["equipment"]) ?? .other,
            muscles: decode([String].self, row["muscles"]) ?? [], kind: ExerciseKind(rawValue: row["kind"]) ?? .weightReps,
            perSide: row["per_side"], defaultRestS: row["default_rest_s"], step: row["step"], barWeight: row["bar_weight"],
            notes: row["notes"], archived: row["archived"], sourceRef: row["source_ref"], updatedAt: row["updated_at"])
    }

    private static func routine(_ row: Row) -> Routine {
        Routine(
            id: row["id"], name: row["name"], rev: row["rev"], items: decode([RoutineItem].self, row["items"]) ?? [],
            note: row["note"], archived: row["archived"], updatedAt: row["updated_at"],
            updatedBy: UpdatedBy(rawValue: row["updated_by"]) ?? .device)
    }

    private static func schedule(_ row: Row) -> Schedule {
        Schedule(
            rotation: decode([String].self, row["rotation"]) ?? [], pins: decode([String: String].self, row["pins"]) ?? [:],
            rev: row["rev"])
    }

    private static func session(_ row: Row) -> SessionRecord {
        SessionRecord(
            id: row["id"], routineID: row["routine_id"], routineRev: row["routine_rev"], startedAt: row["started_at"],
            endedAt: row["ended_at"], hkWorkoutUUID: row["hk_workout_uuid"], note: row["note"],
            device: RecordDevice(rawValue: row["device"]) ?? .phone, energyKcal: row["energy_kcal"], hrAvg: row["hr_avg"],
            hrMin: row["hr_min"], hrMax: row["hr_max"], sourceRef: row["source_ref"])
    }

    private static func set(_ row: Row) -> SetRecord {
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
