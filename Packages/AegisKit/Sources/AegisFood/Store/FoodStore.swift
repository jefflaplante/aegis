import Foundation
import GRDB

/// The kinds of record the store keeps and syncs.
public enum RecordType: String, CaseIterable, Sendable {
    case food, meal, supplement, entry, dose, day
    /// Plain water, by volume. Synced both ways like an entry.
    case water
    /// Sent to fuel and not kept once it has them.
    case weight, waist
    case intakeExt = "intake_ext"
}

/// A decision the owner made on this phone that fuel applies: a phase, a
/// check-in answer, a target, a setting. It rides with the next sync.
public struct FoodAction: Equatable, Sendable {
    public var id: String
    public var tool: String
    /// The tool's arguments, a JSON object.
    public var args: String
}

public struct OutboxEntry: Equatable, Sendable {
    public var type: RecordType
    public var recordID: String
    /// For a meal: the revision the change was made from.
    public var baseRev: Int?
    public var queuedAt: String
}

/// What the screens read, loaded in one go.
public struct FoodSnapshot: Equatable, Sendable {
    public var foods: [String: Food] = [:]
    public var meals: [Meal] = []
    public var supplements: [Supplement] = []
    /// Off the schedule. What was taken of them stays counted.
    public var archivedSupplements: [Supplement] = []
    public var entries: [Entry] = []
    public var doses: [Dose] = []
    /// Removed ones included, as entries are.
    public var waters: [Water] = []
    public var days: [String: DayMark] = [:]
    public var settings = FoodSettings()
    public var target: Target?
    public var phase: Phase?
    public var checkin: Checkin?
    public var expenditure: ExpenditureNow?
    /// The carbohydrate and fat targets as shown on a day with alcohol,
    /// when fuel gave them at the last sync.
    public var room: DayRoom?
    public var outboxCount = 0
    public var lastSync: String?

    public init() {}

    public func entries(on day: String) -> [Entry] {
        entries.filter { $0.day == day && !$0.isDeleted }.sorted { $0.at < $1.at }
    }

    /// Every supplement, the archived ones too: a dose names either.
    public var supplementsByID: [String: Supplement] {
        Dictionary((supplements + archivedSupplements).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    public func totals(on day: String) -> DayTotals {
        DayTotals.of(day: day, entries: entries, doses: doses, supplements: supplementsByID)
    }

    /// A day's alcohol.
    public func drinks(on day: String) -> Drinks.Day { Drinks.day(day, entries: entries) }

    /// A day's water, oldest first, removed ones left out.
    public func waters(on day: String) -> [Water] {
        waters.filter { $0.day == day && !$0.isDeleted }.sorted { ($0.at, $0.id) < ($1.at, $1.id) }
    }

    /// A day's water in ml.
    public func water(on day: String) -> Double { waters(on: day).reduce(0) { $0 + $1.ml } }

    /// Days that have entries, newest first. Water alone does not make a
    /// day logged.
    public var loggedDays: [String] { Array(Set(entries.filter { !$0.isDeleted }.map(\.day))).sorted(by: >) }
}

/// The food store: one SQLite file on this phone. The log sheet reads
/// from here and nowhere else, so copying a day and picking a meal work
/// with no connection. Every write of a record also queues it in `outbox`
/// for the next sync.
///
/// Records are kept as fuel's own JSON, one row each: the phone holds a
/// few thousand at most, and the shape then never drifts from the wire.
public final class FoodStore: @unchecked Sendable {
    private let db: DatabaseQueue

    /// How many days of entries and doses the phone keeps.
    public static let keepDays = 60

    public init(url: URL) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        Self.protect(folder)
        db = try DatabaseQueue(path: url.path)
        try Self.migrator.migrate(db)
        for suffix in ["", "-wal", "-shm", "-journal"] {
            Self.protect(URL(fileURLWithPath: url.path + suffix))
        }
    }

    /// A store in memory: tests and the demo.
    public init() throws {
        db = try DatabaseQueue()
        try Self.migrator.migrate(db)
    }

    /// `Application Support/Food/food.sqlite`.
    public static func defaultURL() throws -> URL {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return support.appendingPathComponent("Food", isDirectory: true).appendingPathComponent("food.sqlite")
    }

    private static func protect(_ url: URL) {
        #if os(iOS) || os(watchOS)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        // A reminder's "Taken" records a dose with the screen locked.
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: url.path)
        #endif
    }

    /// One migration per change, never edited once shipped.
    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("1 records") { db in
            try db.execute(sql: """
                CREATE TABLE records (
                    type TEXT NOT NULL,
                    id TEXT NOT NULL,
                    day TEXT NOT NULL DEFAULT '',
                    json TEXT NOT NULL,
                    PRIMARY KEY (type, id)
                );
                CREATE INDEX records_day ON records (type, day);
                CREATE TABLE outbox (
                    type TEXT NOT NULL,
                    record_id TEXT NOT NULL,
                    base_rev INTEGER,
                    queued_at TEXT NOT NULL,
                    PRIMARY KEY (type, record_id)
                );
                CREATE TABLE actions (
                    id TEXT PRIMARY KEY NOT NULL,
                    tool TEXT NOT NULL,
                    args TEXT NOT NULL,
                    queued_at TEXT NOT NULL
                );
                CREATE TABLE kv (
                    key TEXT PRIMARY KEY NOT NULL,
                    value TEXT NOT NULL
                );
                """)
        }
        // A build before water skipped fuel's water records but still
        // moved its seq past them: start the pull again from nothing, so
        // water logged before this build (by Jules, or another device)
        // comes down on the first sync.
        migrator.registerMigration("2 pull again for water") { db in
            try db.execute(sql: "DELETE FROM kv WHERE key = 'seq'")
        }
        return migrator
    }

    // MARK: Reading

    public func snapshot() throws -> FoodSnapshot {
        try db.read { db in
            var s = FoodSnapshot()
            let foods: [Food] = try Self.all(.food, db)
            s.foods = Dictionary(foods.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            s.meals = (try Self.all(.meal, db) as [Meal]).filter { !($0.archived ?? false) }.sorted { $0.name < $1.name }
            let supplements = (try Self.all(.supplement, db) as [Supplement]).sorted { $0.name < $1.name }
            s.supplements = supplements.filter { !$0.isArchived }
            s.archivedSupplements = supplements.filter(\.isArchived)
            s.entries = try Self.all(.entry, db)
            s.doses = try Self.all(.dose, db)
            s.waters = try Self.all(.water, db)
            let marks: [DayMark] = try Self.all(.day, db)
            s.days = Dictionary(marks.map { ($0.day, $0) }, uniquingKeysWith: { a, _ in a })
            s.settings = try Self.value(FoodSettings.self, "settings", db) ?? FoodSettings()
            s.target = try Self.value(Target.self, "target", db)
            s.phase = try Self.value(Phase.self, "phase", db)
            s.checkin = try Self.value(Checkin.self, "checkin", db)
            s.expenditure = try Self.value(ExpenditureNow.self, "expenditure", db)
            s.room = try Self.value(DayRoom.self, "room", db)
            s.outboxCount = (try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM outbox") ?? 0)
                + (try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM actions") ?? 0)
            s.lastSync = try String.fetchOne(db, sql: "SELECT value FROM kv WHERE key = 'last_sync'")
            return s
        }
    }

    public func food(id: String) throws -> Food? { try db.read { try Self.one(.food, id, $0) } }
    public func meal(id: String) throws -> Meal? { try db.read { try Self.one(.meal, id, $0) } }
    public func entry(id: String) throws -> Entry? { try db.read { try Self.one(.entry, id, $0) } }
    public func supplement(id: String) throws -> Supplement? { try db.read { try Self.one(.supplement, id, $0) } }

    public func outbox() throws -> [OutboxEntry] {
        try db.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM outbox ORDER BY queued_at, rowid").compactMap { row in
                guard let type = RecordType(rawValue: row["type"]) else { return nil }
                return OutboxEntry(type: type, recordID: row["record_id"], baseRev: row["base_rev"], queuedAt: row["queued_at"])
            }
        }
    }

    public func actions() throws -> [FoodAction] {
        try db.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM actions ORDER BY queued_at, rowid").map {
                FoodAction(id: $0["id"], tool: $0["tool"], args: $0["args"])
            }
        }
    }

    /// The JSON of a stored record, as it goes on the wire.
    public func json(_ type: RecordType, id: String) throws -> String? {
        try db.read { try String.fetchOne($0, sql: "SELECT json FROM records WHERE type = ? AND id = ?", arguments: [type.rawValue, id]) }
    }

    public func text(_ key: String) throws -> String? {
        try db.read { try String.fetchOne($0, sql: "SELECT value FROM kv WHERE key = ?", arguments: [key]) }
    }

    public func setText(_ key: String, _ value: String?) throws {
        try db.write { try Self.setText(key, value, $0) }
    }

    /// The newest change of fuel's this phone has seen.
    public func seq() throws -> Int { Int(try text("seq") ?? "") ?? 0 }

    // MARK: Writing (each queues the record for sync)

    public func save(_ food: Food, now: Date = Date()) throws {
        var food = food
        food.updatedAt = FoodTime.stamp(now)
        try db.write { db in
            try Self.put(.food, food.id, "", food, db)
            try Self.queue(.food, food.id, nil, now, db)
        }
    }

    /// Saves a meal as one revision past the one fuel has. Several edits
    /// before a sync are one revision.
    @discardableResult
    public func save(_ meal: Meal, now: Date = Date()) throws -> Meal {
        try db.write { db in
            var meal = meal
            meal.updatedAt = FoodTime.stamp(now)
            meal.updatedBy = "device"
            let pending = try Row.fetchOne(db, sql: "SELECT base_rev FROM outbox WHERE type = 'meal' AND record_id = ?", arguments: [meal.id])
            let base: Int
            if let pending {
                base = pending["base_rev"] ?? 0
            } else {
                base = (try Self.one(.meal, meal.id, db) as Meal?)?.rev ?? 0
            }
            meal.rev = base + 1
            try Self.put(.meal, meal.id, "", meal, db)
            try Self.queue(.meal, meal.id, base, now, db)
            return meal
        }
    }

    /// Saves a supplement, revised as fuel will revise it. `today` is the
    /// day of the log a change counts from when it names none.
    public func save(_ supplement: Supplement, now: Date = Date(), today: String? = nil) throws {
        var supplement = supplement
        supplement.updatedAt = FoodTime.stamp(now)
        let today = today ?? FoodTime.day(now)
        try db.write { db in
            let had: Supplement? = try Self.one(.supplement, supplement.id, db)
            // Several edits before a sync go as one record. The day an
            // earlier one was to count from is not lost to a later one
            // that only renames.
            let waiting = try Self.isWaiting(.supplement, supplement.id, db)
            if waiting, let had, supplement.appliesFrom == nil, let given = had.appliesFrom {
                supplement.appliesFrom = supplement.sameAmounts(as: had) ? given : today
            }
            supplement = supplement.revised(from: had, today: today)
            try Self.put(.supplement, supplement.id, "", supplement, db)
            try Self.queue(.supplement, supplement.id, nil, now, db)
        }
    }

    /// Takes the change proposed for a supplement, or drops it, here: fuel
    /// hears the owner's answer as an action, and its own copy of the
    /// record follows.
    func decide(_ id: String, accept: Bool, now: Date, today: String) throws {
        try db.write { db in
            guard let had: Supplement = try Self.one(.supplement, id, db) else { return }
            var s = had
            if accept, let proposal = had.proposed, var next = proposal.now {
                next.appliesFrom = proposal.appliesFrom
                next.updatedAt = FoodTime.stamp(now)
                s = next.revised(from: had, today: today)
                s.appliesFrom = nil
            }
            if accept { s.confirmed = true }
            s.proposed = nil
            try Self.put(.supplement, id, "", s, db)
        }
    }

    public func save(_ entries: [Entry], now: Date = Date()) throws {
        try db.write { db in
            for var entry in entries {
                entry.updatedAt = FoodTime.stamp(now)
                try Self.put(.entry, entry.id, entry.day, entry, db)
                try Self.queue(.entry, entry.id, nil, now, db)
            }
        }
    }

    /// Removes an entry by leaving a mark that it is gone, so the removal
    /// reaches fuel.
    public func removeEntry(id: String, now: Date = Date()) throws {
        try db.write { db in
            guard var entry: Entry = try Self.one(.entry, id, db) else { return }
            entry.deleted = true
            entry.updatedAt = FoodTime.stamp(now)
            try Self.put(.entry, id, entry.day, entry, db)
            try Self.queue(.entry, id, nil, now, db)
        }
    }

    public func save(_ doses: [Dose], now: Date = Date()) throws {
        try db.write { db in
            for dose in doses {
                try Self.put(.dose, dose.id, dose.day, dose, db)
                try Self.queue(.dose, dose.id, nil, now, db)
            }
        }
    }

    /// Saves water records: a new one, or one marked removed.
    public func save(_ waters: [Water], now: Date = Date()) throws {
        try db.write { db in
            for water in waters {
                try Self.put(.water, water.id, water.day, water, db)
                try Self.queue(.water, water.id, nil, now, db)
            }
        }
    }

    public func water(id: String) throws -> Water? { try db.read { try Self.one(.water, id, $0) } }

    public func save(_ mark: DayMark, now: Date = Date()) throws {
        try db.write { db in
            try Self.put(.day, mark.day, mark.day, mark, db)
            try Self.queue(.day, mark.day, nil, now, db)
        }
    }

    /// Queues a reading for fuel (a weight, a waist, an amount another
    /// app wrote to Apple Health). It is dropped here once fuel has it.
    public func send<T: Encodable>(_ type: RecordType, id: String, _ record: T, now: Date = Date()) throws {
        try db.write { db in
            try Self.put(type, id, "", record, db)
            try Self.queue(type, id, nil, now, db)
        }
    }

    public func queue(action tool: String, args: [String: Any], now: Date = Date()) throws {
        let data = try JSONSerialization.data(withJSONObject: args, options: [.sortedKeys])
        try db.write { db in
            try db.execute(
                sql: "INSERT INTO actions (id, tool, args, queued_at) VALUES (?, ?, ?, ?)",
                arguments: [FoodID.new(), tool, String(decoding: data, as: UTF8.self), FoodTime.stamp(now)])
        }
    }

    /// What fuel said about the settings, target, phase and check-in. A
    /// nil clears the value: fuel has none.
    public func setState(
        settings: FoodSettings?, target: Target?, phase: Phase?, checkin: Checkin?, expenditure: ExpenditureNow?, room: DayRoom? = nil
    ) throws {
        try db.write { db in
            if let settings { try Self.setValue("settings", settings, db) }
            try Self.setValue("target", target, db)
            try Self.setValue("phase", phase, db)
            try Self.setValue("checkin", checkin, db)
            try Self.setValue("expenditure", expenditure, db)
            try Self.setValue("room", room, db)
        }
    }

    /// Queues one setting for fuel (a `settings_set` action). A change to
    /// the same setting still waiting is replaced: only the last one goes.
    public func queue(setting key: String, value: Any, now: Date = Date()) throws {
        let data = try JSONSerialization.data(withJSONObject: [key: value], options: [.sortedKeys])
        guard let name = String(data: try JSONSerialization.data(withJSONObject: [key], options: []), encoding: .utf8) else { return }
        // The args of such an action are an object with this one key.
        let prefix = "{" + name.dropFirst().dropLast() + ":"
        try db.write { db in
            try db.execute(
                sql: "DELETE FROM actions WHERE tool = 'settings_set' AND substr(args, 1, ?) = ?",
                arguments: [prefix.count, prefix])
            try db.execute(
                sql: "INSERT INTO actions (id, tool, args, queued_at) VALUES (?, ?, ?, ?)",
                arguments: [FoodID.new(), "settings_set", String(decoding: data, as: UTF8.self), FoodTime.stamp(now)])
        }
    }

    public func setSettings(_ settings: FoodSettings) throws {
        try db.write { try Self.setValue("settings", settings, $0) }
    }

    public func setCheckin(_ checkin: Checkin?) throws {
        try db.write { try Self.setValue("checkin", checkin, $0) }
    }

    // MARK: Sync

    /// After a sync: what fuel took or refused leaves the queue (unless
    /// it changed again since `sentBefore`), and readings fuel now has
    /// are dropped.
    public func settle(sent: [OutboxEntry], actions: [String], seq: Int?, at: Date = Date()) throws {
        try db.write { db in
            for entry in sent {
                try db.execute(
                    sql: "DELETE FROM outbox WHERE type = ? AND record_id = ? AND queued_at = ?",
                    arguments: [entry.type.rawValue, entry.recordID, entry.queuedAt])
                if [.weight, .waist, .intakeExt].contains(entry.type) {
                    try db.execute(
                        sql: "DELETE FROM records WHERE type = ? AND id = ?", arguments: [entry.type.rawValue, entry.recordID])
                }
            }
            for id in actions { try db.execute(sql: "DELETE FROM actions WHERE id = ?", arguments: [id]) }
            if let seq { try Self.setText("seq", String(seq), db) }
            try Self.setText("last_sync", FoodTime.stamp(at), db)
        }
    }

    /// Takes records fuel sent. One that has a change waiting here to be
    /// sent is left alone: the phone's change goes first. A supplement
    /// just `sent` comes back as fuel revised it, and is taken unless it
    /// changed here again meanwhile.
    public func apply(pulled: [(type: RecordType, id: String, day: String, json: String)], sent: [OutboxEntry] = []) throws {
        let answered = Dictionary(
            sent.filter { $0.type == .supplement }.map { ($0.recordID, $0.queuedAt) }, uniquingKeysWith: { _, b in b })
        try db.write { db in
            for record in pulled {
                let queued = try String.fetchOne(
                    db, sql: "SELECT queued_at FROM outbox WHERE type = ? AND record_id = ?", arguments: [record.type.rawValue, record.id])
                if let queued, record.type != .supplement || answered[record.id] != queued { continue }
                try db.execute(
                    sql: "INSERT OR REPLACE INTO records (type, id, day, json) VALUES (?, ?, ?, ?)",
                    arguments: [record.type.rawValue, record.id, record.day, record.json])
            }
        }
    }

    /// Drops entries, doses, water and day marks older than the phone keeps,
    /// except any still waiting to be sent.
    public func prune(today: String) throws {
        let cutoff = FoodTime.addDays(today, -Self.keepDays)
        try db.write { db in
            try db.execute(
                sql: """
                    DELETE FROM records WHERE type IN ('entry', 'dose', 'water', 'day') AND day < ?
                    AND NOT EXISTS (SELECT 1 FROM outbox o WHERE o.type = records.type AND o.record_id = records.id)
                    """, arguments: [cutoff])
        }
    }

    // MARK: Rows

    private static func isWaiting(_ type: RecordType, _ id: String, _ db: Database) throws -> Bool {
        try Bool.fetchOne(db, sql: "SELECT 1 FROM outbox WHERE type = ? AND record_id = ?", arguments: [type.rawValue, id]) ?? false
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return e
    }()

    static func encode<T: Encodable>(_ value: T) throws -> String {
        String(decoding: try encoder.encode(value), as: UTF8.self)
    }

    private static func put<T: Encodable>(_ type: RecordType, _ id: String, _ day: String, _ value: T, _ db: Database) throws {
        try db.execute(
            sql: "INSERT OR REPLACE INTO records (type, id, day, json) VALUES (?, ?, ?, ?)",
            arguments: [type.rawValue, id, day, try encode(value)])
    }

    private static func queue(_ type: RecordType, _ id: String, _ baseRev: Int?, _ now: Date, _ db: Database) throws {
        // A second change to a record already waiting keeps the first
        // base revision and takes a new time, so a sync under way does not
        // clear it.
        try db.execute(
            sql: """
                INSERT INTO outbox (type, record_id, base_rev, queued_at) VALUES (?, ?, ?, ?)
                ON CONFLICT (type, record_id) DO UPDATE SET queued_at = excluded.queued_at
                """, arguments: [type.rawValue, id, baseRev, FoodTime.stamp(now) + "#" + FoodID.new().prefix(8)])
    }

    private static func all<T: Decodable>(_ type: RecordType, _ db: Database) throws -> [T] {
        try String.fetchAll(db, sql: "SELECT json FROM records WHERE type = ?", arguments: [type.rawValue]).compactMap {
            try? JSONDecoder().decode(T.self, from: Data($0.utf8))
        }
    }

    private static func one<T: Decodable>(_ type: RecordType, _ id: String, _ db: Database) throws -> T? {
        guard let json = try String.fetchOne(db, sql: "SELECT json FROM records WHERE type = ? AND id = ?", arguments: [type.rawValue, id])
        else { return nil }
        return try? JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    private static func value<T: Decodable>(_ type: T.Type, _ key: String, _ db: Database) throws -> T? {
        guard let json = try String.fetchOne(db, sql: "SELECT value FROM kv WHERE key = ?", arguments: [key]) else { return nil }
        return try? JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    private static func setValue<T: Encodable>(_ key: String, _ value: T?, _ db: Database) throws {
        try setText(key, try value.map(encode), db)
    }

    private static func setText(_ key: String, _ value: String?, _ db: Database) throws {
        if let value {
            try db.execute(sql: "INSERT OR REPLACE INTO kv (key, value) VALUES (?, ?)", arguments: [key, value])
        } else {
            try db.execute(sql: "DELETE FROM kv WHERE key = ?", arguments: [key])
        }
    }
}
