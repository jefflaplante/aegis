import Foundation
import GRDB

/// One request to the server: the records it carries and its body.
public struct SyncBatch: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        public var type: RecordType
        public var id: String
        /// The copy that was sent (see `OutboxEntry.gen`).
        public var gen: Int
    }

    public var entries: [Entry]
    /// `{"device", "tz", "have": {"programme_rev", "history", "catalog_rev"}, "records": [...]}`.
    public var body: Data
    public var haveProgrammeRev: Int
}

/// A record the server would not take.
public struct SyncRefusal: Equatable, Identifiable, Sendable {
    public var type: RecordType
    public var recordID: String
    /// What it is, in words: "Routine Upper A", "Set in the session of Mon 2 Mar".
    public var label: String
    public var reason: String
    public var id: String { "\(type.rawValue)/\(recordID)" }
}

/// A routine (or the rotation) changed here and on the server at once. The
/// server kept its own; this is its copy, waiting for a choice.
public struct SyncConflict: Equatable, Identifiable, Sendable {
    public var type: RecordType
    public var recordID: String
    public var name: String
    /// The server's revision and who made it.
    public var serverRev: Int
    public var serverBy: UpdatedBy?
    /// What differs, in a line: "5 exercises here, 4 on the server".
    public var detail: String
    public var id: String { "\(type.rawValue)/\(recordID)" }
}

/// Where the sync stands, for the pane and for Config.
public struct SyncStatus: Equatable, Sendable {
    public var enabled: Bool
    /// Records waiting to go, refused ones not counted.
    public var pending: Int
    public var refused: [SyncRefusal]
    public var conflicts: [SyncConflict]
    public var lastSyncedAt: Date?
    /// Why the last attempt did not get through. Nil: it did, or none was made.
    public var problem: String?
    /// Sessions taken from the server soFar in a fetch of its history
    /// that has more to come. Nil: none is under way.
    public var fetchingHistory: Int?

    public init(
        enabled: Bool = true, pending: Int = 0, refused: [SyncRefusal] = [], conflicts: [SyncConflict] = [],
        lastSyncedAt: Date? = nil, problem: String? = nil, fetchingHistory: Int? = nil
    ) {
        self.fetchingHistory = fetchingHistory
        self.enabled = enabled
        self.pending = pending
        self.refused = refused
        self.conflicts = conflicts
        self.lastSyncedAt = lastSyncedAt
        self.problem = problem
    }
}

/// What applying an answer did.
public struct SyncOutcome: Equatable, Sendable {
    public var acked = 0
    public var refused = 0
    public var programmeApplied = false
    /// The server's store is not the one synced with before: everything
    /// was queued again for it.
    public var storeChanged = false
    /// Ask once more: the server refused a change as stale and did not
    /// say what it has.
    public var needsPull = false
    /// Sessions of the server's history written here from this answer.
    public var historySessions = 0
    /// The server has more history after this page.
    public var historyMore = false
    /// The server sent its catalog of standard movements, and it was kept.
    public var catalogApplied = false
}

enum SyncKey {
    static let programmeRev = "programme_rev"
    static let store = "store"
    static let lastSyncedAt = "last_synced_at"
    static let serverTime = "server_time"
    static let problem = "problem"
    /// The server's mark for how much of its history this device has.
    static let historyCursor = "history_cursor"
    /// Sessions fetched soFar while more pages wait.
    static let historyFetching = "history_fetching"
    /// The name this install syncs under.
    static let device = "device"
    /// The server's catalog of standard movements, as JSON, the revision
    /// it was sent at, and the start weights that came with it.
    static let catalog = "catalog"
    static let catalogRev = "catalog_rev"
    static let starts = "starts"
}

extension TrainingStore {
    // MARK: Sending

    /// The next records to send, oldest first within their kind, and the
    /// request that carries them. Exercises go before routines, routines
    /// before the schedule, sessions before sets, so a record never
    /// arrives before what it points at, even across two requests.
    ///
    /// Refused records are left out unless `retryRefused`. A queued record
    /// that no longer exists is dropped from the queue here.
    ///
    /// `timeZone` goes along by its IANA name, so the server can put a
    /// session on the owner's day and not its own.
    public func syncBatch(
        device: String, limit: Int, retryRefused: Bool = false, timeZone: TimeZone = .current
    ) throws -> SyncBatch {
        try db.write { db in
            if retryRefused { try db.execute(sql: "UPDATE outbox SET refused = NULL, gen = gen + 1 WHERE refused IS NOT NULL") }
            let rows = try Row.fetchAll(
                db,
                sql: """
                    SELECT type, record_id, gen FROM outbox WHERE refused IS NULL
                    ORDER BY CASE type WHEN 'exercise' THEN 0 WHEN 'routine' THEN 1 WHEN 'schedule' THEN 2
                        WHEN 'session' THEN 3 ELSE 4 END, queued_at, rowid
                    LIMIT ?
                    """, arguments: [max(1, limit)])
            var entries: [SyncBatch.Entry] = []
            var records: [[String: Any]] = []
            for row in rows {
                let id: String = row["record_id"]
                guard let type = RecordType(rawValue: row["type"]), let record = try Self.syncRecord(type, id, db) else {
                    try db.execute(sql: "DELETE FROM outbox WHERE type = ? AND record_id = ?", arguments: [row["type"] as String, id])
                    continue
                }
                entries.append(SyncBatch.Entry(type: type, id: id, gen: row["gen"]))
                records.append(record)
                try db.execute(
                    sql: "UPDATE outbox SET attempts = attempts + 1 WHERE type = ? AND record_id = ?", arguments: [type.rawValue, id])
                // From here the server may hold it, answer or no answer.
                try db.execute(
                    sql: "INSERT OR IGNORE INTO sync_known (type, record_id) VALUES (?, ?)", arguments: [type.rawValue, id])
            }
            let have = Int(try Self.syncState(SyncKey.programmeRev, db) ?? "") ?? 0
            // The cursor says this device takes the server's history too.
            let cursor = try Self.syncState(SyncKey.historyCursor, db) ?? ""
            // The catalog's revision says this device takes the catalog
            // too: 0 asks for all of it.
            let request: [String: Any] = [
                "device": device,
                "tz": timeZone.identifier,
                "have": ["programme_rev": have, "history": cursor, "catalog_rev": try Self.catalogRev(db)] as [String: Any],
                "records": records,
            ]
            let body = try JSONSerialization.data(withJSONObject: request, options: [.sortedKeys])
            return SyncBatch(entries: entries, body: body, haveProgrammeRev: have)
        }
    }

    private static func syncRecord(_ type: RecordType, _ id: String, _ db: Database) throws -> [String: Any]? {
        switch type {
        case .exercise:
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM exercises WHERE id = ?", arguments: [id]) else { return nil }
            return SyncRecordBody.object(exercise(row), type: type)
        case .routine:
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM routines WHERE id = ?", arguments: [id]) else { return nil }
            let base: Int = row["server_rev"]
            return SyncRecordBody.object(routine(row), type: type, extra: ["base_rev": base])
        case .schedule:
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM schedule WHERE id = 1") else { return nil }
            let base: Int = row["server_rev"]
            return SyncRecordBody.object(schedule(row), type: type, extra: ["id": Schedule.recordID, "base_rev": base])
        case .session:
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM sessions WHERE id = ?", arguments: [id]) else { return nil }
            return SyncRecordBody.object(session(row), type: type)
        case .set:
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM sets WHERE id = ?", arguments: [id]) else { return nil }
            return SyncRecordBody.object(set(row), type: type)
        }
    }

    // MARK: The answer

    /// Applies the server's answer to the batch it answers, in one
    /// transaction: acknowledged records leave the queue, refused ones stay
    /// with the reason, and a newer programme replaces what is here, except
    /// a routine (or the rotation) that still has a change of its own
    /// waiting. A session that is running keeps the plan it started with:
    /// the plan is its own copy, and nothing here touches it.
    ///
    /// Safe to apply twice.
    @discardableResult
    public func apply(_ answer: SyncAnswer, to batch: SyncBatch, now: Date = Date()) throws -> SyncOutcome {
        try db.write { db in
            var outcome = SyncOutcome()
            let known = try Self.syncState(SyncKey.store, db)
            if let known, !answer.store.isEmpty, known != answer.store {
                // Another store answers at this address (a restore, a new
                // server). It has none of this, so all of it goes again.
                try Self.queueEverything(now, db)
                try Self.setSyncState(SyncKey.store, answer.store, db)
                try Self.setSyncState(SyncKey.problem, nil, db)
                outcome.storeChanged = true
                outcome.needsPull = true
                return outcome
            }
            if !answer.store.isEmpty { try Self.setSyncState(SyncKey.store, answer.store, db) }

            // The server's history first, while what this request carried
            // still counts as waiting: a copy the server sends of a record
            // that was on its way from here never replaces this device's.
            if let history = answer.history {
                outcome.historySessions = try Self.apply(history, db)
                outcome.historyMore = answer.historyMore
                if let cursor = answer.historyCursor { try Self.setSyncState(SyncKey.historyCursor, cursor, db) }
                let soFar = (Int(try Self.syncState(SyncKey.historyFetching, db) ?? "") ?? 0) + outcome.historySessions
                try Self.setSyncState(SyncKey.historyFetching, answer.historyMore ? "\(soFar)" : nil, db)
            }

            var byID: [String: [SyncBatch.Entry]] = [:]
            for entry in batch.entries { byID[entry.id, default: []].append(entry) }

            for id in answer.acked {
                for entry in byID[id] ?? [] {
                    try db.execute(
                        sql: "DELETE FROM outbox WHERE type = ? AND record_id = ? AND gen = ?",
                        arguments: [entry.type.rawValue, entry.id, entry.gen])
                    outcome.acked += 1
                    switch entry.type {
                    case .routine:
                        if let theirs = answer.programme?.routines.first(where: { $0.id == id }) {
                            try db.execute(sql: "UPDATE routines SET server_rev = ? WHERE id = ?", arguments: [theirs.rev, id])
                        }
                    case .schedule:
                        if let theirs = answer.programme?.schedule {
                            try db.execute(sql: "UPDATE schedule SET server_rev = ? WHERE id = 1", arguments: [theirs.rev])
                        }
                    case .session:
                        // The server has removed it: the tombstone has done its work.
                        if try Int.fetchOne(db, sql: "SELECT deleted FROM sessions WHERE id = ?", arguments: [id]) == 1,
                           try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM outbox WHERE type = 'session' AND record_id = ?", arguments: [id]) == 0 {
                            try db.execute(sql: "DELETE FROM sets WHERE session_id = ?", arguments: [id])
                            try db.execute(sql: "DELETE FROM sessions WHERE id = ?", arguments: [id])
                        }
                    case .exercise, .set:
                        break
                    }
                }
            }

            var staleUnexplained = false
            for refusal in answer.refused {
                for entry in byID[refusal.id] ?? [] {
                    if Self.isRemoved(refusal.reason), try Self.dropRemoved(entry, db) { continue }
                    try db.execute(
                        sql: "UPDATE outbox SET refused = ? WHERE type = ? AND record_id = ? AND gen = ?",
                        arguments: [refusal.reason, entry.type.rawValue, entry.id, entry.gen])
                    outcome.refused += 1
                    if Self.isStale(refusal.reason), entry.type == .routine || entry.type == .schedule, answer.programme == nil,
                       try Int.fetchOne(
                        db, sql: "SELECT COUNT(*) FROM sync_conflicts WHERE type = ? AND record_id = ?",
                        arguments: [entry.type.rawValue, entry.id]) == 0 {
                        staleUnexplained = true
                    }
                }
            }

            if let programme = answer.programme {
                try Self.apply(programme, now, db)
                try Self.setSyncState(SyncKey.programmeRev, "\(answer.programmeRev)", db)
                outcome.programmeApplied = true
            } else if staleUnexplained {
                // The server holds something newer and did not send it:
                // ask for all of it.
                try Self.setSyncState(SyncKey.programmeRev, "0", db)
                outcome.needsPull = true
            }
            // A server that knows of the catalog names its revision every
            // time, sends the catalog when ours differs, and sends the
            // start weights whenever it has any: none sent is none. An
            // older server says nothing, and what is here stays.
            if let rev = answer.catalogRev {
                if let catalog = answer.catalog {
                    try Self.setSyncState(SyncKey.catalog, Self.encode(catalog), db)
                    try Self.setSyncState(SyncKey.catalogRev, "\(rev)", db)
                    outcome.catalogApplied = true
                }
                try Self.setSyncState(SyncKey.starts, Self.encode(answer.starts ?? []), db)
            } else if let starts = answer.starts {
                try Self.setSyncState(SyncKey.starts, Self.encode(starts), db)
            }
            try Self.setSyncState(SyncKey.lastSyncedAt, TrainingTime.string(now), db)
            try Self.setSyncState(SyncKey.serverTime, answer.serverTime, db)
            try Self.setSyncState(SyncKey.problem, nil, db)
            return outcome
        }
    }

    /// Writes a page of the server's history. A record that is waiting to
    /// go from here is left as it is (this device's copy is the newer
    /// word), and so is everything of the session that is running. A
    /// removed record is removed here. Nothing is queued: the server has
    /// it. Safe to apply twice. Answers how many sessions were written.
    private static func apply(_ history: SyncHistory, _ db: Database) throws -> Int {
        let active = try String.fetchOne(db, sql: "SELECT session_id FROM active_session LIMIT 1")
        func waiting(_ type: RecordType, _ id: String) throws -> Bool {
            try Int.fetchOne(
                db, sql: "SELECT COUNT(*) FROM outbox WHERE type = ? AND record_id = ?", arguments: [type.rawValue, id]) ?? 0 > 0
        }
        func known(_ type: RecordType, _ id: String) throws {
            try db.execute(
                sql: "INSERT OR IGNORE INTO sync_known (type, record_id) VALUES (?, ?)", arguments: [type.rawValue, id])
        }
        var written = 0
        for session in history.sessions {
            if session.id == active { continue }
            if try waiting(.session, session.id) { continue }
            if session.deleted {
                try db.execute(
                    sql: "DELETE FROM outbox WHERE type = 'set' AND record_id IN (SELECT id FROM sets WHERE session_id = ?)",
                    arguments: [session.id])
                try db.execute(sql: "DELETE FROM sets WHERE session_id = ?", arguments: [session.id])
                try db.execute(sql: "DELETE FROM sessions WHERE id = ?", arguments: [session.id])
                continue
            }
            try write(session, db)
            try known(.session, session.id)
            written += 1
        }
        for set in history.sets {
            if set.sessionID == active { continue }
            if try waiting(.set, set.id) { continue }
            // Its session is being removed from here: the set goes with it.
            if try Int.fetchOne(db, sql: "SELECT deleted FROM sessions WHERE id = ?", arguments: [set.sessionID]) == 1 { continue }
            if set.deleted {
                try db.execute(sql: "DELETE FROM sets WHERE id = ?", arguments: [set.id])
                continue
            }
            try write(set, db)
            try known(.set, set.id)
        }
        return written
    }

    static func isStale(_ reason: String) -> Bool { reason.hasPrefix("stale") }

    /// The server holds the record, or its session, as removed, and a
    /// removed record stays removed.
    static func isRemoved(_ reason: String) -> Bool { reason.hasPrefix("removed:") }

    /// The server's removal wins: this device's copy goes too and is not
    /// sent again. False for the session that is running, which is left
    /// as a refusal to be seen.
    private static func dropRemoved(_ entry: SyncBatch.Entry, _ db: Database) throws -> Bool {
        let session: String?
        switch entry.type {
        case .session: session = entry.id
        case .set: session = try String.fetchOne(db, sql: "SELECT session_id FROM sets WHERE id = ?", arguments: [entry.id])
        case .exercise, .routine, .schedule: return false
        }
        if let session,
           try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM active_session WHERE session_id = ?", arguments: [session]) ?? 0 > 0 {
            return false
        }
        if entry.type == .session {
            try db.execute(
                sql: "DELETE FROM outbox WHERE type = 'set' AND record_id IN (SELECT id FROM sets WHERE session_id = ?)",
                arguments: [entry.id])
            try db.execute(sql: "DELETE FROM sets WHERE session_id = ?", arguments: [entry.id])
            try db.execute(sql: "DELETE FROM sessions WHERE id = ?", arguments: [entry.id])
        } else {
            try db.execute(sql: "UPDATE sets SET deleted = 1 WHERE id = ?", arguments: [entry.id])
        }
        try db.execute(
            sql: "DELETE FROM outbox WHERE type = ? AND record_id = ?", arguments: [entry.type.rawValue, entry.id])
        return true
    }

    private static func pending(_ type: RecordType, _ id: String, _ db: Database) throws -> Bool {
        try Int.fetchOne(
            db, sql: "SELECT COUNT(*) FROM outbox WHERE type = ? AND record_id = ?", arguments: [type.rawValue, id]) ?? 0 > 0
    }

    private static func apply(_ programme: SyncProgramme, _ now: Date, _ db: Database) throws {
        for theirs in programme.exercises {
            if try pending(.exercise, theirs.id, db) { continue }
            try write(theirs, db)
            try db.execute(sql: "INSERT OR IGNORE INTO sync_known (type, record_id) VALUES ('exercise', ?)", arguments: [theirs.id])
        }
        for theirs in programme.routines {
            let row = try Row.fetchOne(db, sql: "SELECT * FROM routines WHERE id = ?", arguments: [theirs.id])
            if try pending(.routine, theirs.id, db) {
                // Changed here too. The server's copy waits for a choice,
                // unless it is the revision this change was made on.
                let base: Int = row?["server_rev"] ?? 0
                if theirs.rev != base {
                    try keepConflict(.routine, theirs.id, encode(theirs), now, db)
                } else {
                    try dropConflict(.routine, theirs.id, db)
                }
                continue
            }
            try take(theirs, over: row.map(routine), db)
            try dropConflict(.routine, theirs.id, db)
        }
        if try pending(.schedule, Schedule.recordID, db) {
            let base = try Int.fetchOne(db, sql: "SELECT server_rev FROM schedule WHERE id = 1") ?? 0
            if programme.schedule.rev != base {
                try keepConflict(.schedule, Schedule.recordID, encode(programme.schedule), now, db)
            } else {
                try dropConflict(.schedule, Schedule.recordID, db)
            }
        } else {
            try take(programme.schedule, db)
            try dropConflict(.schedule, Schedule.recordID, db)
        }
    }

    /// Writes the server's routine in place of ours. What it replaces is
    /// kept among the routine's earlier versions when it differs.
    private static func take(_ theirs: Routine, over ours: Routine?, _ db: Database) throws {
        if let ours, ours.items != theirs.items {
            try db.execute(
                sql: "INSERT OR IGNORE INTO routine_revs (routine_id, rev, items, at, by) VALUES (?, ?, ?, ?, ?)",
                arguments: [ours.id, ours.rev, encode(ours.items), ours.updatedAt, ours.updatedBy.rawValue])
        }
        try write(theirs, db)
        try db.execute(sql: "UPDATE routines SET server_rev = ? WHERE id = ?", arguments: [theirs.rev, theirs.id])
        try db.execute(sql: "INSERT OR IGNORE INTO sync_known (type, record_id) VALUES ('routine', ?)", arguments: [theirs.id])
    }

    private static func take(_ theirs: Schedule, _ db: Database) throws {
        try write(theirs, db)
        try db.execute(sql: "UPDATE schedule SET server_rev = ? WHERE id = 1", arguments: [theirs.rev])
    }

    private static func keepConflict(_ type: RecordType, _ id: String, _ server: String, _ now: Date, _ db: Database) throws {
        try db.execute(
            sql: "INSERT OR REPLACE INTO sync_conflicts (type, record_id, server, at) VALUES (?, ?, ?, ?)",
            arguments: [type.rawValue, id, server, TrainingTime.string(now)])
    }

    private static func dropConflict(_ type: RecordType, _ id: String, _ db: Database) throws {
        try db.execute(sql: "DELETE FROM sync_conflicts WHERE type = ? AND record_id = ?", arguments: [type.rawValue, id])
    }

    /// Queues every record again and forgets what the old server said.
    /// Queues every record this store holds, as after a change of server.
    public func queueEverythingForSync(now: Date = Date()) throws {
        try db.write { db in try Self.queueEverything(now, db) }
    }

    private static func queueEverything(_ now: Date, _ db: Database) throws {
        try db.execute(sql: "DELETE FROM sync_known; DELETE FROM sync_conflicts; DELETE FROM outbox;")
        try db.execute(sql: "UPDATE routines SET server_rev = 0; UPDATE schedule SET server_rev = 0;")
        // A removed session that the old server knew is nothing to the new one.
        try db.execute(sql: "DELETE FROM sets WHERE session_id IN (SELECT id FROM sessions WHERE deleted = 1)")
        try db.execute(sql: "DELETE FROM sessions WHERE deleted = 1")
        let stamp = TrainingTime.string(now)
        for (type, table) in [("exercise", "exercises"), ("routine", "routines"), ("session", "sessions"), ("set", "sets")] {
            try db.execute(
                sql: "INSERT INTO outbox (type, record_id, attempts, queued_at) SELECT ?, id, 0, ? FROM \(table)",
                arguments: [type, stamp])
        }
        if try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM schedule WHERE id = 1 AND rev > 0") ?? 0 > 0 {
            try db.execute(
                sql: "INSERT INTO outbox (type, record_id, attempts, queued_at) VALUES ('schedule', ?, 0, ?)",
                arguments: [Schedule.recordID, stamp])
        }
        try setSyncState(SyncKey.programmeRev, "0", db)
        // And its history is taken from the start.
        try setSyncState(SyncKey.historyCursor, nil, db)
        try setSyncState(SyncKey.historyFetching, nil, db)
        // Its catalog is asked for again, and the start weights worked
        // from the old server's log are dropped.
        try setSyncState(SyncKey.catalogRev, nil, db)
        try setSyncState(SyncKey.starts, nil, db)
    }

    /// The whole request was refused (the gateway's 400, 413 or 422): the
    /// same body would be refused again, so none of it is sent again
    /// until it changes or a sync is asked for by hand.
    public func refuse(_ batch: SyncBatch, reason: String) throws {
        try db.write { db in
            for entry in batch.entries {
                try db.execute(
                    sql: "UPDATE outbox SET refused = ? WHERE type = ? AND record_id = ? AND gen = ?",
                    arguments: [reason, entry.type.rawValue, entry.id, entry.gen])
            }
        }
    }

    public func setSyncProblem(_ problem: String?) throws {
        try db.write { db in try Self.setSyncState(SyncKey.problem, problem, db) }
    }

    // MARK: A crossed change

    /// Keep mine: the change made here goes again, on top of the server's
    /// revision. Take the server's: its copy replaces ours.
    public func resolveConflict(type: RecordType, recordID: String, keepMine: Bool, now: Date = Date()) throws {
        try db.write { db in
            guard let text = try String.fetchOne(
                db, sql: "SELECT server FROM sync_conflicts WHERE type = ? AND record_id = ?", arguments: [type.rawValue, recordID])
            else { return }
            switch type {
            case .routine:
                guard let theirs = Self.decode(Routine.self, text) else { break }
                if keepMine {
                    try db.execute(sql: "UPDATE routines SET server_rev = ? WHERE id = ?", arguments: [theirs.rev, recordID])
                    try Self.queue(.routine, recordID, now, db)
                } else {
                    let ours = try Row.fetchOne(db, sql: "SELECT * FROM routines WHERE id = ?", arguments: [recordID]).map(Self.routine)
                    try Self.take(theirs, over: ours, db)
                    try db.execute(sql: "DELETE FROM outbox WHERE type = 'routine' AND record_id = ?", arguments: [recordID])
                }
            case .schedule:
                guard let theirs = Self.decode(Schedule.self, text) else { break }
                if keepMine {
                    try db.execute(sql: "UPDATE schedule SET server_rev = ? WHERE id = 1", arguments: [theirs.rev])
                    try Self.queue(.schedule, Schedule.recordID, now, db)
                } else {
                    try Self.take(theirs, db)
                    try db.execute(sql: "DELETE FROM outbox WHERE type = 'schedule'")
                }
            case .exercise, .session, .set:
                break
            }
            try Self.dropConflict(type, recordID, db)
        }
    }

    // MARK: Where it stands

    /// The name this install syncs under: "phone-" and a few letters made
    /// once and kept with the store. The server does not send a device
    /// back what that device sent it, so a new install has a new name
    /// and is sent everything, its predecessor's sessions included.
    public func syncDeviceName() throws -> String {
        try db.write { db in
            if let name = try Self.syncState(SyncKey.device, db), !name.isEmpty { return name }
            #if os(macOS)
            let kind = "mac-"
            #else
            let kind = "phone-"
            #endif
            let name = kind + UUID().uuidString.prefix(8).lowercased()
            try Self.setSyncState(SyncKey.device, name, db)
            return name
        }
    }

    public func syncStatus() throws -> SyncStatus {
        try db.read { db in
            let settings = try Self.settings(db)
            let pending = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM outbox WHERE refused IS NULL") ?? 0
            var refused: [SyncRefusal] = []
            var conflicts: [SyncConflict] = []
            let crossed = try Row.fetchAll(db, sql: "SELECT * FROM sync_conflicts ORDER BY at")
            let crossedIDs = Set(crossed.map { "\($0["type"] as String)/\($0["record_id"] as String)" })
            for row in try Row.fetchAll(db, sql: "SELECT * FROM outbox WHERE refused IS NOT NULL ORDER BY queued_at, rowid") {
                guard let type = RecordType(rawValue: row["type"]) else { continue }
                let id: String = row["record_id"]
                // A crossed change is shown as its card, not as a refusal.
                if crossedIDs.contains("\(type.rawValue)/\(id)") { continue }
                refused.append(SyncRefusal(type: type, recordID: id, label: try Self.label(type, id, db), reason: row["refused"]))
            }
            for row in crossed {
                guard let type = RecordType(rawValue: row["type"]) else { continue }
                let id: String = row["record_id"]
                let text: String = row["server"]
                if type == .routine, let theirs = Self.decode(Routine.self, text) {
                    let ours = try Row.fetchOne(db, sql: "SELECT * FROM routines WHERE id = ?", arguments: [id]).map(Self.routine)
                    let here = ours?.items.count ?? 0
                    conflicts.append(SyncConflict(
                        type: type, recordID: id, name: ours?.name ?? theirs.name, serverRev: theirs.rev, serverBy: theirs.updatedBy,
                        detail: "\(here) \(here == 1 ? "exercise" : "exercises") here, \(theirs.items.count) on the server"))
                } else if type == .schedule, let theirs = Self.decode(Schedule.self, text) {
                    let here = try Row.fetchOne(db, sql: "SELECT * FROM schedule WHERE id = 1").map(Self.schedule)?.rotation.count ?? 0
                    conflicts.append(SyncConflict(
                        type: type, recordID: id, name: "Rotation", serverRev: theirs.rev, serverBy: nil,
                        detail: "\(here) in the rotation here, \(theirs.rotation.count) on the server"))
                }
            }
            return SyncStatus(
                enabled: settings.syncEnabled, pending: pending, refused: refused, conflicts: conflicts,
                lastSyncedAt: try Self.syncState(SyncKey.lastSyncedAt, db).flatMap(TrainingTime.date),
                problem: try Self.syncState(SyncKey.problem, db),
                fetchingHistory: try Self.syncState(SyncKey.historyFetching, db).flatMap(Int.init))
        }
    }

    private static func label(_ type: RecordType, _ id: String, _ db: Database) throws -> String {
        switch type {
        case .exercise:
            return "Exercise \(try String.fetchOne(db, sql: "SELECT name FROM exercises WHERE id = ?", arguments: [id]) ?? "")"
        case .routine:
            return "Routine \(try String.fetchOne(db, sql: "SELECT name FROM routines WHERE id = ?", arguments: [id]) ?? "")"
        case .schedule:
            return "Rotation"
        case .session:
            return "Session of \(try day(of: id, db))"
        case .set:
            let session = try String.fetchOne(db, sql: "SELECT session_id FROM sets WHERE id = ?", arguments: [id]) ?? ""
            let name = try String.fetchOne(
                db, sql: "SELECT e.name FROM sets s JOIN exercises e ON e.id = s.exercise_id WHERE s.id = ?", arguments: [id]) ?? "A set"
            return "\(name), session of \(try day(of: session, db))"
        }
    }

    private static func day(of sessionID: String, _ db: Database) throws -> String {
        guard let text = try String.fetchOne(db, sql: "SELECT started_at FROM sessions WHERE id = ?", arguments: [sessionID]),
              let date = TrainingTime.date(text) else { return "an unknown day" }
        return Fmt.day(date)
    }

    /// The server's revision of a routine, as far as this device knows.
    public func serverRev(routineID: String) throws -> Int {
        try db.read { db in try Int.fetchOne(db, sql: "SELECT server_rev FROM routines WHERE id = ?", arguments: [routineID]) ?? 0 }
    }

    /// Whether the server may hold this record (it was sent at least once).
    public func isKnownToServer(_ type: RecordType, _ id: String) throws -> Bool {
        try db.read { db in
            try Int.fetchOne(
                db, sql: "SELECT COUNT(*) FROM sync_known WHERE type = ? AND record_id = ?", arguments: [type.rawValue, id]) ?? 0 > 0
        }
    }

    static func syncState(_ key: String, _ db: Database) throws -> String? {
        try String.fetchOne(db, sql: "SELECT value FROM sync_state WHERE key = ?", arguments: [key])
    }

    static func setSyncState(_ key: String, _ value: String?, _ db: Database) throws {
        if let value {
            try db.execute(sql: "INSERT OR REPLACE INTO sync_state (key, value) VALUES (?, ?)", arguments: [key, value])
        } else {
            try db.execute(sql: "DELETE FROM sync_state WHERE key = ?", arguments: [key])
        }
    }
}
