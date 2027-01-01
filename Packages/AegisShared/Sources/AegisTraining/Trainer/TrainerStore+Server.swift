import AegisCore
import CryptoKit
import Foundation
import GRDB

// What of the trainer's side the server has, and what it lacks. The
// clients' own training goes by the sync every training store has
// (`TrainingSync`); this is for the rest: who they are, the trainer's
// keys, the programs and the progress files.
//
// Nothing is queued when something changes. What the server held last is
// kept beside what is here, and what differs is sent, so no change can be
// forgotten. When both sides changed, the three are put together field by
// field.

/// One of the trainer's keys, as the server keeps it.
struct TrainerKey: Codable, Equatable {
    var key: Data
    var made: Date

    /// By the public half, which every program of the trainer's shows.
    var id: String {
        get throws { ClientID(publicKey: try P256.KeyAgreement.PrivateKey(rawRepresentation: key).publicKey.x963Representation).id }
    }
}

/// A progress file as the server keeps it. What it says is packed: years
/// of training would not fit in a record otherwise.
private struct TrainerFile: Codable, Equatable {
    var phone: String
    var made: String
    var number: Int
    var received: String
    /// Nil: a later file covers it.
    var report: Data?

    static func id(_ phone: String, _ made: String, _ number: Int) -> String { "\(phone)/\(made)/\(number)" }
}

struct TrainerRecord: Equatable {
    enum Kind: String, CaseIterable { case key, client, program, file }

    var kind: Kind
    var id: String
    /// Whose a program or a file is.
    var client: String?
    var rev = 0
    /// Nil: removed.
    var body: String?
}

/// A record on its way, with what it will be held as once it is there.
struct TrainerOutgoing: Equatable {
    var record: TrainerRecord
    var held: String
}

extension TrainerStore {
    enum StateKey {
        static let kept = "kept", store = "store", cursor = "cursor", synced = "synced", removed = "removed"
    }

    func state(_ key: String) throws -> String? {
        try db.read { db in try String.fetchOne(db, sql: "SELECT value FROM server_state WHERE key = ?", arguments: [key]) }
    }

    func setState(_ key: String, _ value: String?) throws { try db.write { db in try Self.setState(key, value, db) } }

    private static func setState(_ key: String, _ value: String?, _ db: Database) throws {
        if let value {
            try db.execute(sql: "INSERT OR REPLACE INTO server_state (key, value) VALUES (?, ?)", arguments: [key, value])
        } else {
            try db.execute(sql: "DELETE FROM server_state WHERE key = ?", arguments: [key])
        }
    }

    /// Nothing is known of a server any more: all of it would be sent to
    /// the next one. What is here stays.
    func forgetServer() throws {
        try db.write { db in
            try db.execute(sql: "DELETE FROM server")
            for key in [StateKey.store, StateKey.cursor, StateKey.synced] { try Self.setState(key, nil, db) }
            try db.execute(sql: "UPDATE clients SET stale = 1 WHERE stale = 2")
        }
    }

    /// Makes the stores of a restored file this device's own: what they say
    /// of a server was true when the file was made, and is not now.
    public static func settleRestored(_ root: URL, kept: Bool) throws {
        let store = try TrainerStore(root: root)
        try store.forgetServer()
        try store.setState(StateKey.removed, nil)
        try store.setState(StateKey.kept, kept ? nil : "off")
        try store.db.close()
    }

    /// The server was put back from an older copy of itself: what is here
    /// is the later, all of it, and is compared with it again.
    func serverIsOlder() throws {
        try db.write { db in
            try db.execute(sql: "UPDATE server SET held = '', rev = 0")
            try Self.setState(StateKey.cursor, nil, db)
        }
    }

    /// Whether a client's store may be made from their files only once the
    /// program has come from the server.
    func isWaiting(_ clientID: String) throws -> Bool {
        try db.read { db in try Int.fetchOne(db, sql: "SELECT stale FROM clients WHERE id = ?", arguments: [clientID]) == 2 }
    }

    func programArrived(_ clientID: String) throws {
        try db.write { db in try db.execute(sql: "UPDATE clients SET stale = 1 WHERE id = ? AND stale = 2", arguments: [clientID]) }
    }

    // MARK: What is here

    private struct Local {
        var kind: TrainerRecord.Kind
        var id: String
        var client: String?
        /// What tells one state of it from another: its body, and for a
        /// file, which never says anything else, whether it still has one.
        var mark: String
        var held: String { "\(client ?? "")\n\(mark)" }
    }

    private static func locals(_ db: Database) throws -> [Local] {
        var out: [Local] = []
        for row in try Row.fetchAll(db, sql: "SELECT id, client FROM clients ORDER BY rowid") {
            out.append(Local(kind: .client, id: row["id"], client: nil, mark: row["client"]))
        }
        for row in try Row.fetchAll(db, sql: "SELECT id, key, made FROM keys") {
            let key = TrainerKey(key: row["key"], made: Date(timeIntervalSinceReferenceDate: row["made"]))
            out.append(Local(kind: .key, id: row["id"], client: nil, mark: TrainingStore.encode(key)))
        }
        for text in try String.fetchAll(db, sql: "SELECT program FROM programs ORDER BY rowid") {
            guard let program = TrainingStore.decode(TrainerProgram.self, text) else { continue }
            out.append(Local(kind: .program, id: program.id, client: program.clientID, mark: TrainingStore.encode(program.onServer)))
        }
        for row in try Row.fetchAll(db, sql: """
            SELECT files.phone, files.made, files.number, files.report IS NOT NULL AS said, phones.client_id AS client
            FROM files JOIN phones ON phones.phone = files.phone ORDER BY files.rowid
            """) {
            out.append(Local(
                kind: .file, id: TrainerFile.id(row["phone"], row["made"], row["number"]), client: row["client"],
                mark: row["said"] ? "said" : "covered"))
        }
        return out
    }

    private static func fileBody(_ id: String, _ db: Database) throws -> String? {
        let parts = id.split(separator: "/").map(String.init)
        guard parts.count == 3, let row = try Row.fetchOne(
            db, sql: "SELECT received, report FROM files WHERE phone = ? AND made = ? AND number = ?", arguments: [parts[0], parts[1], parts[2]])
        else { return nil }
        let report: String? = row["report"]
        return TrainingStore.encode(TrainerFile(
            phone: parts[0], made: parts[1], number: Int(parts[2]) ?? 0, received: row["received"],
            report: try report.map { try (Data($0.utf8) as NSData).compressed(using: .zlib) as Data }))
    }

    // MARK: Sending

    /// The next records the server lacks, up to about `bytes` of them and
    /// at least one. Empty: it has everything.
    func toSend(most: Int = 400, bytes: Int = 600_000) throws -> [TrainerOutgoing] {
        try db.read { db in
            var known: [String: Row] = [:]
            for row in try Row.fetchAll(db, sql: "SELECT * FROM server") { known["\(row["kind"] as String) \(row["id"] as String)"] = row }
            var out: [TrainerOutgoing] = [], size = 0
            let locals = try Self.locals(db)
            var here: Set<String> = []
            for local in locals { here.insert("\(local.kind.rawValue) \(local.id)") }
            for (name, row) in known.sorted(by: { $0.key < $1.key }) where !here.contains(name) && out.count < most {
                guard let kind = TrainerRecord.Kind(rawValue: row["kind"]) else { continue }
                out.append(.init(record: .init(kind: kind, id: row["id"], client: nil, rev: row["rev"], body: nil), held: ""))
            }
            for local in locals {
                let row = known["\(local.kind.rawValue) \(local.id)"]
                if let row, row["held"] as String? == local.held || row["refused"] as String? == local.held { continue }
                guard let body = local.kind == .file ? try Self.fileBody(local.id, db) : local.mark else { continue }
                if !out.isEmpty, out.count >= most || size + body.utf8.count > bytes { break }
                size += body.utf8.count + 200
                out.append(.init(
                    record: .init(kind: local.kind, id: local.id, client: local.client, rev: row?["rev"] ?? 0, body: body), held: local.held))
            }
            return out
        }
    }

    /// The server has it, at `rev`.
    func sent(_ sent: TrainerOutgoing, rev: Int) throws {
        try db.write { db in
            if sent.record.body == nil {
                try db.execute(sql: "DELETE FROM server WHERE kind = ? AND id = ?", arguments: [sent.record.kind.rawValue, sent.record.id])
            } else {
                try Self.hold(sent.record, as: sent.held, rev: rev, db)
            }
        }
    }

    /// The server will not take it as it is. It is not sent again before
    /// it changes.
    func refused(_ sent: TrainerOutgoing, _ reason: String) throws {
        try db.write { db in
            try db.execute(
                sql: """
                    INSERT INTO server (kind, id, rev, held, refused, reason) VALUES (?, ?, ?, '', ?, ?)
                    ON CONFLICT(kind, id) DO UPDATE SET refused = excluded.refused, reason = excluded.reason
                    """,
                arguments: [sent.record.kind.rawValue, sent.record.id, sent.record.rev, sent.held, reason])
        }
    }

    func refusals() throws -> [String] {
        try db.read { db in try String.fetchAll(db, sql: "SELECT reason FROM server WHERE reason IS NOT NULL ORDER BY kind, id") }
    }

    private static func hold(_ record: TrainerRecord, as held: String, rev: Int, _ db: Database) throws {
        try db.execute(
            sql: """
                INSERT INTO server (kind, id, rev, held) VALUES (?, ?, ?, ?)
                ON CONFLICT(kind, id) DO UPDATE SET rev = excluded.rev, held = excluded.held, refused = NULL, reason = NULL
                """,
            arguments: [record.kind.rawValue, record.id, rev, held])
    }

    // MARK: Taking

    struct Taken: Equatable {
        /// Clients who are gone: their folders are still there.
        var deleted: [String] = []
        /// Clients with new files or phones.
        var changed: [String] = []
    }

    /// Takes what the server has, all of it or nothing. Call with every
    /// page together: a program may come before its client.
    func take(_ records: [TrainerRecord], cursor: Int?) throws -> Taken {
        try db.write { db in
            var taken = Taken()
            var changed: Set<String> = []
            let order: [TrainerRecord.Kind] = [.client, .key, .program, .file]
            for kind in order {
                for record in records where record.kind == kind {
                    guard let body = record.body else {
                        try Self.remove(record, db, &taken)
                        continue
                    }
                    let row = try Row.fetchOne(db, sql: "SELECT * FROM server WHERE kind = ? AND id = ?", arguments: [kind.rawValue, record.id])
                    switch kind {
                    case .key:
                        guard let key = TrainingStore.decode(TrainerKey.self, body), try key.id == record.id else { continue }
                        try db.execute(sql: "DELETE FROM keys WHERE id = ?", arguments: [record.id])
                        try Self.write(key, db)
                        try Self.hold(record, as: "\n" + TrainingStore.encode(key), rev: record.rev, db)
                    case .client:
                        guard let theirs = TrainingStore.decode(TrainerClient.self, body), theirs.id == record.id, SharedProgramme.isID(theirs.id) else { continue }
                        let mine = try String.fetchOne(db, sql: "SELECT client FROM clients WHERE id = ?", arguments: [record.id])
                        guard let client = try Self.together(theirs, mine: mine, row, kind, record, db) else { continue }
                        let phones = Set(client.phones.map(\.id.id))
                        // One phone has one client: the server's, when two
                        // devices each made one for the same file.
                        for text in try String.fetchAll(db, sql: "SELECT client FROM clients WHERE id <> ?", arguments: [client.id]) {
                            guard var other = TrainingStore.decode(TrainerClient.self, text), other.phones.contains(where: { phones.contains($0.id.id) })
                            else { continue }
                            other.phones.removeAll { phones.contains($0.id.id) }
                            try Self.write(other, db)
                            changed.insert(other.id)
                        }
                        let had = mine.flatMap { TrainingStore.decode(TrainerClient.self, $0) }
                        if had?.phones.map(\.id) != client.phones.map(\.id) { changed.insert(client.id) }
                        try Self.write(client, db)
                    case .program:
                        guard let theirs = TrainingStore.decode(TrainerProgram.self, body), theirs.id == record.id else { continue }
                        if let client = theirs.clientID,
                           try Int.fetchOne(db, sql: "SELECT 1 FROM clients WHERE id = ?", arguments: [client]) == nil { continue }
                        let held = try String.fetchOne(db, sql: "SELECT program FROM programs WHERE id = ?", arguments: [record.id])
                            .flatMap { TrainingStore.decode(TrainerProgram.self, $0) }
                        guard var program = try Self.together(theirs, mine: held.map { TrainingStore.encode($0.onServer) }, row, kind, record, db)
                        else { continue }
                        // The older files are on the device that made them.
                        for at in program.versions.indices where program.versions[at].file.isEmpty {
                            let number = program.versions[at].number
                            program.versions[at].file = held?.versions.first { $0.number == number }?.file ?? Data()
                        }
                        try Self.write(program, db)
                        if held == nil, let client = program.clientID { changed.insert(client) }
                    case .file:
                        guard let file = TrainingStore.decode(TrainerFile.self, body), TrainerFile.id(file.phone, file.made, file.number) == record.id,
                              let client = try String.fetchOne(db, sql: "SELECT client_id FROM phones WHERE phone = ?", arguments: [file.phone])
                        else { continue }
                        let report = file.report.flatMap { try? ($0 as NSData).decompressed(using: .zlib) as Data }
                            .flatMap { ProgressReport.read($0) }
                        if let has = try Row.fetchOne(
                            db, sql: "SELECT report IS NOT NULL AS said FROM files WHERE phone = ? AND made = ? AND number = ?",
                            arguments: [file.phone, file.made, file.number]) {
                            // Covered there is covered here: the later file
                            // is in the same answer or was before.
                            if has["said"], file.report == nil {
                                try db.execute(
                                    sql: "UPDATE files SET report = NULL WHERE phone = ? AND made = ? AND number = ?",
                                    arguments: [file.phone, file.made, file.number])
                                changed.insert(client)
                            }
                        } else {
                            try db.execute(
                                sql: "INSERT INTO files (phone, made, number, received, report) VALUES (?, ?, ?, ?, ?)",
                                arguments: [file.phone, file.made, file.number, file.received, report.map { TrainingStore.encode($0) }])
                            changed.insert(client)
                        }
                        try Self.hold(record, as: "\(record.client ?? "")\n\(file.report == nil ? "covered" : "said")", rev: record.rev, db)
                    }
                }
            }
            for id in changed.sorted() {
                guard let text = try String.fetchOne(db, sql: "SELECT client FROM clients WHERE id = ?", arguments: [id]),
                      let client = TrainingStore.decode(TrainerClient.self, text) else { continue }
                try Self.settle(client, stale: 2, db)
                taken.changed.append(id)
            }
            if let cursor { try Self.setState(StateKey.cursor, "\(cursor)", db) }
            return taken
        }
    }

    /// What a record is to be here, and notes what the server holds. Nil:
    /// it was deleted here, which the server is still to be told.
    private static func together<T: Codable & Equatable>(
        _ theirs: T, mine: String?, _ row: Row?, _ kind: TrainerRecord.Kind, _ record: TrainerRecord, _ db: Database
    ) throws -> T? {
        let text = TrainingStore.encode(theirs), held = "\(record.client ?? "")\n\(text)"
        if let row, mine == nil {
            try hold(record, as: row["held"], rev: record.rev, db)
            return nil
        }
        try hold(record, as: held, rev: record.rev, db)
        guard let mine, mine != text else { return theirs }
        let was = (row?["held"] as String?).flatMap { $0.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).last.map(String.init) }
        if mine == was { return theirs }
        return TrainingStore.decode(T.self, TrainerMerge.text(base: was, mine: mine, theirs: text, first: row == nil)) ?? theirs
    }

    private static func remove(_ record: TrainerRecord, _ db: Database, _ taken: inout Taken) throws {
        var gone = [(record.kind.rawValue, record.id)]
        switch record.kind {
        case .client:
            for id in try String.fetchAll(db, sql: "SELECT id FROM programs WHERE client_id = ?", arguments: [record.id]) { gone.append(("program", id)) }
            for row in try Row.fetchAll(
                db, sql: "SELECT phone, made, number FROM files WHERE phone IN (SELECT phone FROM phones WHERE client_id = ?)", arguments: [record.id]) {
                gone.append(("file", TrainerFile.id(row["phone"], row["made"], row["number"])))
            }
            if try Int.fetchOne(db, sql: "SELECT 1 FROM clients WHERE id = ?", arguments: [record.id]) != nil { taken.deleted.append(record.id) }
            try db.execute(sql: "DELETE FROM clients WHERE id = ?", arguments: [record.id])
        case .program: try db.execute(sql: "DELETE FROM programs WHERE id = ?", arguments: [record.id])
        case .file:
            let parts = record.id.split(separator: "/").map(String.init)
            guard parts.count == 3 else { break }
            try db.execute(sql: "DELETE FROM files WHERE phone = ? AND made = ? AND number = ?", arguments: [parts[0], parts[1], parts[2]])
        // A key is never given up: files may still come that need it.
        case .key: break
        }
        for (kind, id) in gone { try db.execute(sql: "DELETE FROM server WHERE kind = ? AND id = ?", arguments: [kind, id]) }
    }
}

extension TrainerProgram {
    /// Without the files that nothing is compared with any more, which
    /// would outgrow a record after some months.
    fileprivate var onServer: TrainerProgram {
        var out = self
        let kept = [versions.last?.number, lastSent?.number, versions.first?.number]
        for at in out.versions.indices where !kept.contains(out.versions[at].number) { out.versions[at].file = Data() }
        return out
    }
}

/// Puts two changes to one record together. A field that only one side
/// changed is that side's. A list keeps what either added and loses what
/// either took out. Of two values for one thing, this device's is the
/// later: it is the one that is being sent. Not so on the `first` meeting
/// with a server, which the other devices have gone on with.
enum TrainerMerge {
    static func text(base: String?, mine: String, theirs: String, first: Bool) -> String {
        let (was, here, there) = (base.map(object) ?? [:], object(mine), object(theirs))
        var out: [String: Any] = [:]
        for key in Set(here.keys).union(there.keys) { out[key] = value(was[key], here[key], there[key], first) }
        guard let data = try? JSONSerialization.data(withJSONObject: out) else { return theirs }
        return String(decoding: data, as: UTF8.self)
    }

    private static func object(_ text: String) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:]
    }

    private static func same(_ a: Any?, _ b: Any?) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case (let a?, let b?): return (a as? NSObject) == (b as? NSObject)
        default: return false
        }
    }

    private static func value(_ was: Any?, _ here: Any?, _ there: Any?, _ first: Bool) -> Any? {
        if same(here, there) || same(there, was) { return here }
        if same(here, was) { return there }
        if let here = here as? [Any], let there = there as? [Any] { return list(was as? [Any] ?? [], here, there) }
        return first ? there ?? here : here ?? there
    }

    /// What makes an entry itself: a phone's id, a version's number.
    private static func name(_ entry: Any) -> AnyHashable? {
        guard let fields = entry as? [String: Any] else { return entry as? AnyHashable }
        return (fields["id"] ?? fields["number"]) as? AnyHashable
    }

    private static func list(_ was: [Any], _ here: [Any], _ there: [Any]) -> [Any] {
        func find(_ one: Any, in list: [Any]) -> Any? { list.first { name($0) == name(one) } }
        var out: [Any] = here.compactMap { one in
            guard let other = find(one, in: there) else { return find(one, in: was) == nil ? one : nil }
            guard let mine = one as? [String: Any], let theirs = other as? [String: Any], !same(mine, theirs) else { return one }
            // The same version made twice: the one that went out.
            if (mine["sent"] == nil) != (theirs["sent"] == nil) { return mine["sent"] == nil ? theirs : mine }
            return theirs
        }
        out += there.filter { find($0, in: here) == nil && find($0, in: was) == nil }
        return out
    }
}
