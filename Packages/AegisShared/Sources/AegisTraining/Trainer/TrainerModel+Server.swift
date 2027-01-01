import Foundation

// The clients kept on the owner's server beside this device, so that
// every device of the trainer's shows the same ones. Only an app that has
// a server attaches one; without it nothing here runs and the clients are
// on this device only.

/// What the server says of keeping clients.
public struct TrainerOffer: Codable, Equatable, Sendable {
    public var available: Bool
    /// Why it is not.
    public var why: String?
    /// Whether the server's own backups hold the clients.
    public var backedUp: Bool?
    /// Whether a client can be talked over with the assistant.
    public var talks: Bool?
    public var provider: String?
    public var model: String?

    enum CodingKeys: String, CodingKey {
        case available, why, talks, provider, model
        case backedUp = "backed_up"
    }

    public init(available: Bool, why: String? = nil, backedUp: Bool? = nil, talks: Bool? = nil, provider: String? = nil, model: String? = nil) {
        (self.available, self.why, self.backedUp, self.talks, self.provider, self.model) = (available, why, backedUp, talks, provider, model)
    }
}

/// The server as the trainer's side uses it. Errors are
/// `SyncTransportError`s.
public protocol TrainerServer: Sendable {
    func offer() async throws -> TrainerOffer
    func sync(_ body: Data) async throws -> Data
    /// Everything of the trainer's goes from the server, when it is still
    /// the store that is named.
    func wipe(store: String) async throws
}

public struct TrainerServerStatus: Equatable, Sendable {
    /// The app has a server at all.
    public internal(set) var isAttached = false
    /// What the server said last. Nil: it was not reached yet.
    public internal(set) var offer: TrainerOffer?
    /// The owner wants the clients there.
    public internal(set) var isKept = true
    public internal(set) var isSyncing = false
    public internal(set) var synced: Date?
    public internal(set) var problem: String?
    /// It was turned off here because the clients are no longer there.
    public internal(set) var wasRemoved = false

    public var isOn: Bool { isAttached && isKept && offer?.available == true }
}

/// Whether the clients' own stores may be sent: only to a server whose
/// registry was just compared with this device's.
final class TrainerGate: @unchecked Sendable {
    private let lock = NSLock()
    private var open = false
    var isOpen: Bool {
        get { lock.withLock { open } }
        set { lock.withLock { open = newValue } }
    }
}

/// Carries one client's training, named on the envelope.
private struct ClientTransport: SyncTransport {
    let server: TrainerServer
    let gate: TrainerGate
    let client: String

    func post(_ body: Data) async throws -> Data {
        guard gate.isOpen else { throw SyncTransportError.notConfigured }
        do {
            return try await server.sync(Data("{\"client\":\(TrainerWire.quoted(client)),\"sync\":".utf8) + body + Data("}".utf8))
        } catch SyncTransportError.refused(let reason) where reason.contains("no such client") {
            // The registry goes first and brings them; this comes after it.
            throw SyncTransportError.notConfigured
        }
    }
}

enum TrainerWire {
    struct Answer {
        var store: String
        var acked: [(name: String, rev: Int)]
        var refused: [(name: String, reason: String, held: TrainerRecord?)]
        var records: [TrainerRecord]
        var cursor: Int
        var more: Bool
    }

    static func quoted(_ text: String) -> String {
        (try? JSONEncoder().encode(text)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
    }

    static func name(_ record: TrainerRecord) -> String { "\(record.kind.rawValue) \(record.id)" }

    /// The bodies go as they are written: they are JSON already.
    static func request(since: Int, _ sending: [TrainerOutgoing]) -> Data {
        let records = sending.map { one in
            var fields = ["\"kind\":\"\(one.record.kind.rawValue)\"", "\"id\":\(quoted(one.record.id))", "\"base_rev\":\(one.record.rev)"]
            if let client = one.record.client { fields.append("\"client\":\(quoted(client))") }
            fields.append(one.record.body.map { "\"body\":\($0)" } ?? "\"deleted\":true")
            return "{\(fields.joined(separator: ","))}"
        }
        return Data("{\"registry\":{\"since\":\(since),\"records\":[\(records.joined(separator: ","))]}}".utf8)
    }

    static func answer(_ data: Data) -> Answer? {
        guard let all = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let store = all["store"] as? String,
              let acked = all["acked"] as? [[String: Any]], let refused = all["refused"] as? [[String: Any]], let cursor = all["cursor"] as? Int
        else { return nil }
        func name(_ one: [String: Any]) -> String { "\(one["kind"] as? String ?? "") \(one["id"] as? String ?? "")" }
        return Answer(
            store: store, acked: acked.map { (name($0), $0["rev"] as? Int ?? 0) },
            refused: refused.map { (name($0), $0["reason"] as? String ?? "refused", ($0["held"] as? [String: Any]).flatMap(record)) },
            records: (all["records"] as? [[String: Any]] ?? []).compactMap(record), cursor: cursor, more: all["more"] as? Bool ?? false)
    }

    private static func record(_ one: [String: Any]) -> TrainerRecord? {
        // A kind a later version has is that version's.
        guard let kind = (one["kind"] as? String).flatMap(TrainerRecord.Kind.init), let id = one["id"] as? String else { return nil }
        var body: String?
        if one["deleted"] as? Bool != true {
            guard let object = one["body"] as? [String: Any], let data = try? JSONSerialization.data(withJSONObject: object) else { return nil }
            body = String(decoding: data, as: UTF8.self)
        }
        let client = one["client"] as? String
        return TrainerRecord(kind: kind, id: id, client: client?.isEmpty == true ? nil : client, rev: one["rev"] as? Int ?? 0, body: body)
    }
}

extension TrainerModel {
    static let libraryOnServer = "library"

    private struct Removed: Error {}

    /// Gives the clients a server to be on as well. They go there unless
    /// the owner turned that off.
    public func attachServer(_ server: TrainerServer) {
        guard !isDemo, link == nil else { return }
        link = server
        self.server.isAttached = true
        refreshServer()
        for (id, model) in models { attachServer(to: model, of: id.isEmpty ? nil : id) }
        requestServerSync()
    }

    func attachServer(to model: TrainingModel, of clientID: String?) {
        guard let link else { return }
        model.attachSync(ClientTransport(server: link, gate: gate, client: clientID ?? Self.libraryOnServer))
    }

    private func refreshServer() {
        server.isKept = (try? store.state(TrainerStore.StateKey.kept)) != "off"
        server.wasRemoved = (try? store.state(TrainerStore.StateKey.removed)) == "yes"
        server.synced = (try? store.state(TrainerStore.StateKey.synced)).flatMap { $0 }.flatMap(TrainingTime.date)
    }

    /// Everything: when the app comes to the front, when the network is
    /// back, and by hand.
    public func requestServerSync() {
        guard link != nil else { return }
        Task { await syncWithServer() }
    }

    /// After a change here: in a moment, so that several go together.
    func tellServerSoon() {
        guard link != nil, server.isKept else { return }
        serverSoon?.cancel()
        serverSoon = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.syncWithServer(all: false)
        }
    }

    /// Brings this device and the server to the same clients. `all`: each
    /// client's training is compared too, not only where something is
    /// known to wait. True: everything went both ways.
    @discardableResult
    public func syncWithServer(all: Bool = true) async -> Bool {
        let before = serverRun
        let run = Task { [weak self] in
            _ = await before?.value
            return await self?.syncOnce(all: all) ?? false
        }
        serverRun = run
        return await run.value
    }

    private func syncOnce(all: Bool) async -> Bool {
        guard let link else { return false }
        do {
            if all || server.offer == nil { server.offer = try await link.offer() }
            guard server.isKept, server.offer?.available == true else {
                gate.isOpen = false
                server.problem = nil
                return false
            }
            server.isSyncing = true
            defer { server.isSyncing = false }
            try await syncRegistry(link)
            gate.isOpen = true
            for id in [nil] + clients.map({ Optional($0.id) }) {
                let waits = try id.map(store.isWaiting) ?? false
                if all || waits || !compared.contains(id ?? "") || (models[id ?? ""]?.syncStatus.pending ?? 0) > 0 { try await syncTraining(of: id) }
            }
            // What came of it here: files that are covered, a new day.
            try await syncRegistry(link)
            try store.setState(TrainerStore.StateKey.synced, TrainingTime.string(now()))
            refreshServer()
            server.problem = try store.refusals().first.map { "Something could not be kept on the server: \($0)" }
            return true
        } catch is Removed {
            // From another device, or the server is a new one. To send it
            // all again could undo what the owner did there, so they are
            // asked.
            turnedOff(removed: true)
            return false
        } catch {
            server.problem = (error as? SyncTransportError)?.message ?? "The clients could not be compared with the server's."
            return false
        }
    }

    private func turnedOff(removed: Bool) {
        gate.isOpen = false
        compared = []
        attempt("The setting") {
            try store.forgetServer()
            try store.setState(TrainerStore.StateKey.kept, "off")
            try store.setState(TrainerStore.StateKey.removed, removed ? "yes" : nil)
        }
        server.problem = nil
        refreshServer()
        for client in clients where (try? store.isStale(client.id)) == true && models[client.id] != nil { rebuild(client.id) }
    }

    // MARK: Who they are

    private func ask(_ link: TrainerServer, since: Int, _ sending: [TrainerOutgoing]) async throws -> TrainerWire.Answer {
        for attempt in 1... {
            do {
                guard let answer = TrainerWire.answer(try await link.sync(TrainerWire.request(since: since, sending))) else {
                    throw SyncTransportError.unreachable("the answer could not be read")
                }
                if let known = try store.state(TrainerStore.StateKey.store), known != answer.store { throw Removed() }
                return answer
            } catch SyncTransportError.busy(let wait) where attempt < 5 {
                try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            }
        }
        throw SyncTransportError.unreachable("no answer")
    }

    private func syncRegistry(_ link: TrainerServer) async throws {
        // Nothing is sent before it is known that it is still the same
        // store, with the same clients.
        try await pull(link)
        var bytes = 600_000
        for _ in 0..<1000 {
            let sending = try store.toSend(bytes: bytes)
            guard !sending.isEmpty else { return }
            let since = Int(try store.state(TrainerStore.StateKey.cursor) ?? "") ?? 0
            let answer: TrainerWire.Answer
            do {
                answer = try await ask(link, since: since, sending)
            } catch SyncTransportError.tooLarge where sending.count > 1 {
                bytes /= 2
                continue
            } catch SyncTransportError.tooLarge {
                try store.refused(sending[0], "it is larger than the server takes")
                continue
            }
            let sent = Dictionary(sending.map { (TrainerWire.name($0.record), $0) }, uniquingKeysWith: { a, _ in a })
            for one in answer.acked { if let record = sent[one.name] { try store.sent(record, rev: one.rev) } }
            var news = answer.records
            for one in answer.refused {
                guard let record = sent[one.name] else { continue }
                if let held = one.held {
                    news.append(held)
                } else if one.reason.hasPrefix("removed") {
                    news.append(TrainerRecord(kind: record.record.kind, id: record.record.id, client: nil, body: nil))
                } else {
                    try store.refused(record, one.reason)
                }
            }
            if answer.more {
                // The rest of it may hold whose these are.
                try take(news, cursor: nil)
                try await pull(link)
            } else {
                try take(news, cursor: answer.cursor)
            }
        }
    }

    /// What is new on the server, every page of it, then taken together.
    private func pull(_ link: TrainerServer) async throws {
        var since = Int(try store.state(TrainerStore.StateKey.cursor) ?? "") ?? 0
        var records: [TrainerRecord] = []
        while true {
            let answer = try await ask(link, since: since, [])
            if answer.cursor < since {
                // An older copy of the same store was put back. What it
                // lacks is sent again.
                try store.serverIsOlder()
                (since, records) = (0, [])
                continue
            }
            if try store.state(TrainerStore.StateKey.store) == nil { try store.setState(TrainerStore.StateKey.store, answer.store) }
            records += answer.records
            since = answer.cursor
            if !answer.more { break }
        }
        try take(records, cursor: since)
    }

    private func take(_ records: [TrainerRecord], cursor: Int?) throws {
        let taken = try store.take(records, cursor: cursor)
        for id in taken.deleted {
            models[id]?.retire()
            models[id] = nil
            compared.remove(id)
            try store.deleteFolder(of: id)
        }
        guard !records.isEmpty else { return }
        reload()
        // A page of something that is gone.
        let left = path.filter { route in
            switch route {
            case .client(let id): return client(id) != nil
            case .program(let id), .send(let id): return program(id) != nil
            case .newProgram(let id): return id == nil || client(id) != nil
            case .arrival: return true
            }
        }
        if left != path { path = left }
    }

    // MARK: What they did

    private func syncTraining(of clientID: String?) async throws {
        let model = training(of: clientID)
        try await finish(model)
        // The same day changed on two devices: the one that comes last
        // stays, as with everything else of a program.
        let crossed = model.syncStatus.conflicts
        for conflict in crossed {
            try model.store.resolveConflict(type: conflict.type, recordID: conflict.recordID, keepMine: true, now: now())
        }
        if !crossed.isEmpty { try await finish(model) }
        if let clientID, try store.isWaiting(clientID) {
            try store.programArrived(clientID)
            rebuild(clientID)
            try await finish(model)
        }
        compared.insert(clientID ?? "")
        changes += 1
    }

    /// Runs a training store's sync to its end.
    private func finish(_ model: TrainingModel) async throws {
        for _ in 0..<40 {
            let run = await model.syncNow()
            if run.skipped {
                // One is going: the next tells how it stands.
                try await Task.sleep(nanoseconds: 200_000_000)
            } else if case .busy(let wait)? = run.failure {
                try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            } else if let failure = run.failure {
                throw failure
            } else {
                return
            }
        }
        throw SyncTransportError.unreachable("it is busy")
    }

    // MARK: The switch

    /// Where the clients are on this device.
    public var folder: URL { store.root }

    /// Turning it on sends what is here. Turning it off first brings
    /// everything here and then removes it from the server; when either
    /// fails nothing is turned off. Nil: done, else why not.
    @discardableResult
    public func keepOnServer(_ on: Bool) async -> String? {
        guard let link else { return "There is no server." }
        guard on != server.isKept else { return nil }
        if on {
            attempt("The setting") {
                try store.setState(TrainerStore.StateKey.kept, nil)
                try store.setState(TrainerStore.StateKey.removed, nil)
            }
            refreshServer()
            await syncWithServer()
            return server.problem
        }
        guard server.offer?.available == true else {
            // Nothing of it is there, or it cannot be asked.
            guard (try? store.state(TrainerStore.StateKey.store)) == .some(nil) else { return "The server cannot be reached, so nothing was changed." }
            turnedOff(removed: false)
            return nil
        }
        guard await syncWithServer() else {
            return server.wasRemoved ? nil : "Not everything could be copied to this device, so nothing was changed. \(server.problem ?? "")"
        }
        do {
            guard let held = try store.state(TrainerStore.StateKey.store) else { throw SyncTransportError.unreachable("it is not known") }
            gate.isOpen = false
            try await link.wipe(store: held)
        } catch {
            gate.isOpen = true
            return "The clients are still on the server. \((error as? SyncTransportError)?.message ?? "")"
        }
        turnedOff(removed: false)
        return nil
    }
}
