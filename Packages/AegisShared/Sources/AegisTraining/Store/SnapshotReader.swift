import Foundation
import GRDB

/// What was written since the store was last read, as SQLite tells it.
/// Whoever writes, a tap or a sync, it is seen here. A transaction that is
/// rolled back leaves its marks too: that costs a read, never an error.
final class StoreChanges: TransactionObserver {
    private(set) var tables: Set<String> = []
    /// The rows of `sets` that were added or changed.
    private(set) var sets: Set<Int64> = []
    /// Read all of the sets again: some were deleted, or so many changed
    /// that one pass is quicker.
    private(set) var allSets = false

    private static let most = 400

    func observes(eventsOfKind eventKind: DatabaseEventKind) -> Bool { true }

    func databaseDidChange(with event: DatabaseEvent) {
        let table = event.tableName
        tables.insert(table)
        guard table == "sets", !allSets else { return }
        if event.kind == .delete || sets.count >= Self.most { allSets = true } else { sets.insert(event.rowID) }
    }

    func databaseDidCommit(_ db: Database) {}
    func databaseDidRollback(_ db: Database) {}

    func clear() {
        tables = []
        sets = []
        allSets = false
    }
}

/// Keeps the last snapshot and reads only what changed since. Logging a
/// set used to read every set ever logged again, each time.
///
/// Used inside the store's queue only, which lets one caller in at a time.
final class SnapshotReader: @unchecked Sendable {
    let changes = StoreChanges()
    private var held: TrainingSnapshot?
    /// The row of each of `held.sets`, in the same order: a full read
    /// gives them by row.
    private var rows: [Int64] = []
    /// The removed sessions: their sets are left out.
    private var removed: Set<String> = []
    private var catalog: String?
    private var starts: String?
    /// Moves when another connection wrote to the file.
    private var version: Int?

    func read(_ db: Database) throws -> TrainingSnapshot {
        do {
            let now = try Int.fetchOne(db, sql: "PRAGMA data_version")
            if now != version { held = nil }
            let snapshot = try held.map { try update($0, db) } ?? everything(db)
            version = now
            held = snapshot
            changes.clear()
            return snapshot
        } catch {
            // Half an update is no base for the next one.
            held = nil
            throw error
        }
    }

    private func everything(_ db: Database) throws -> TrainingSnapshot {
        removed = try Self.removedSessions(db)
        catalog = try TrainingStore.syncState(SyncKey.catalog, db)
        starts = try TrainingStore.syncState(SyncKey.starts, db)
        return TrainingSnapshot(
            exercises: try Self.exercises(db), routines: try Self.routines(db), schedule: try Self.schedule(db),
            sessions: try Self.sessions(db), sets: try allSets(db), settings: try TrainingStore.settings(db),
            outboxCount: try Self.outbox(db), catalog: Self.list(catalog), starts: Self.list(starts),
            routineRevs: try Self.revs(db), seenRevs: try TrainingStore.seenRevs(db))
    }

    /// Only a part that changed is assigned: what was worked out from the
    /// records (`SnapshotIndex`) stays good until one of them does.
    private func update(_ old: TrainingSnapshot, _ db: Database) throws -> TrainingSnapshot {
        var new = old
        let tables = changes.tables
        if tables.contains("exercises") { new.exercises = try Self.exercises(db) }
        if tables.contains("routines") { new.routines = try Self.routines(db) }
        if tables.contains("routine_revs") { new.routineRevs = try Self.revs(db) }
        if tables.contains("schedule") { new.schedule = try Self.schedule(db) }
        if tables.contains("settings") {
            new.settings = try TrainingStore.settings(db)
            new.seenRevs = try TrainingStore.seenRevs(db)
        }
        if tables.contains("outbox") { new.outboxCount = try Self.outbox(db) }
        if tables.contains("sync_state") {
            // Every sync writes here; the catalog itself seldom changes.
            let (catalog, starts) = (try TrainingStore.syncState(SyncKey.catalog, db), try TrainingStore.syncState(SyncKey.starts, db))
            if catalog != self.catalog { new.catalog = Self.list(catalog) }
            if starts != self.starts { new.starts = Self.list(starts) }
            (self.catalog, self.starts) = (catalog, starts)
        }
        var again = changes.allSets
        if tables.contains("sessions") {
            new.sessions = try Self.sessions(db)
            let removed = try Self.removedSessions(db)
            if removed != self.removed { again = true }
            self.removed = removed
        }
        if again {
            new.sets = try allSets(db)
        } else if !changes.sets.isEmpty {
            new.sets = try changedSets(new.sets, db)
        }
        return new
    }

    /// The held sets with the written rows put in. A set is written with
    /// INSERT OR REPLACE, which gives it a new row and takes the old one
    /// away without a word: the old one is the one with its id.
    private func changedSets(_ old: [SetRecord], _ db: Database) throws -> [SetRecord] {
        let asked = changes.sets.sorted()
        let marks = [String](repeating: "?", count: asked.count).joined(separator: ",")
        let written = try Row.fetchAll(
            db, sql: "SELECT \(Self.setColumns) FROM sets WHERE rowid IN (\(marks)) ORDER BY rowid", arguments: StatementArguments(asked)
        ).map { (row: $0[18] as Int64, set: Self.set($0)) }
        // Another row may have gone for its `source_ref`: a full read is sure.
        if written.contains(where: { $0.set.sourceRef != nil }) { return try allSets(db) }
        let ids = Set(written.map(\.set.id))
        var kept: [(row: Int64, set: SetRecord)] = []
        kept.reserveCapacity(old.count + written.count)
        for (index, set) in old.enumerated() where !changes.sets.contains(rows[index]) && !ids.contains(set.id) {
            kept.append((rows[index], set))
        }
        let last = kept.last?.row ?? 0
        kept += written.filter { !$0.set.deleted && !removed.contains($0.set.sessionID) }
        if let first = written.first, first.row < last { kept.sort { $0.row < $1.row } }
        rows = kept.map(\.row)
        return kept.map(\.set)
    }

    private func allSets(_ db: Database) throws -> [SetRecord] {
        var sets: [SetRecord] = []
        rows = []
        let found = try Row.fetchCursor(
            db, sql: """
                SELECT \(Self.setColumns) FROM sets
                WHERE deleted = 0 AND session_id NOT IN (SELECT id FROM sessions WHERE deleted = 1) ORDER BY rowid
                """)
        while let row = try found.next() {
            rows.append(row[18])
            sets.append(Self.set(row))
        }
        return sets
    }

    // MARK: Parts

    private static func exercises(_ db: Database) throws -> [Exercise] {
        try Row.fetchAll(db, sql: "SELECT * FROM exercises").map(TrainingStore.exercise)
    }

    private static func routines(_ db: Database) throws -> [Routine] {
        try Row.fetchAll(db, sql: "SELECT * FROM routines").map(TrainingStore.routine)
    }

    private static func revs(_ db: Database) throws -> [RoutineRev] {
        try Row.fetchAll(db, sql: "SELECT * FROM routine_revs ORDER BY routine_id, rev DESC").map(TrainingStore.routineRev)
    }

    private static func schedule(_ db: Database) throws -> Schedule {
        try Row.fetchOne(db, sql: "SELECT * FROM schedule WHERE id = 1").map(TrainingStore.schedule) ?? Schedule()
    }

    private static func sessions(_ db: Database) throws -> [SessionRecord] {
        try Row.fetchAll(db, sql: "SELECT * FROM sessions WHERE deleted = 0").map(TrainingStore.session)
    }

    private static func removedSessions(_ db: Database) throws -> Set<String> {
        Set(try String.fetchAll(db, sql: "SELECT id FROM sessions WHERE deleted = 1"))
    }

    private static func outbox(_ db: Database) throws -> Int {
        try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM outbox") ?? 0
    }

    private static func list<T: Decodable>(_ text: String?) -> [T] {
        text.flatMap { TrainingStore.decode([T].self, $0) } ?? []
    }

    /// By place, not by name: looking a name up means going through the
    /// row's columns, and there are thousands of rows.
    private static let setColumns = """
        id, session_id, exercise_id, ord, kind, weight, unit, reps, seconds, rpe, done_at, rest_before_s, hr_avg, hr_peak, \
        device, note, deleted, source_ref, rowid
        """

    private static func set(_ row: Row) -> SetRecord {
        SetRecord(
            id: row[0], sessionID: row[1], exerciseID: row[2], ord: row[3], kind: SetKind(rawValue: row[4]) ?? .work,
            weight: row[5], unit: WeightUnit(rawValue: row[6]) ?? .lb, reps: row[7], seconds: row[8], rpe: row[9],
            doneAt: row[10], restBeforeS: row[11], hrAvg: row[12], hrPeak: row[13],
            device: RecordDevice(rawValue: row[14]) ?? .phone, note: row[15], deleted: row[16], sourceRef: row[17])
    }
}
