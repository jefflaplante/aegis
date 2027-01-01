import XCTest

@testable import AegisTraining

/// The server as reps keeps a trainer's clients: a registry that refuses
/// what was changed on an older copy, and a store for each client.
final class FakeTrainerServer: TrainerServer, @unchecked Sendable {
    private let lock = NSLock()
    var offer = TrainerOffer(available: true, backedUp: true, talks: true, provider: "test", model: "test")
    var store = "one"
    var records: [String: [String: Any]] = [:]
    var stores: [String: FakeServer] = [:]
    /// Thrown in place of the next answers.
    var failures: [SyncTransportError] = []
    var page = 500
    var wipes = 0
    /// Every body that arrived.
    var bodies: [String] = []

    private var top: Int { records.values.compactMap { $0["rev"] as? Int }.max() ?? 0 }

    func offer() async throws -> TrainerOffer { offer }

    func wipe(store: String) async throws {
        try lock.withLock {
            if !failures.isEmpty { throw failures.removeFirst() }
            guard store == self.store else { throw SyncTransportError.refused("another store") }
            (records, stores) = ([:], [:])
            self.store += "-next"
            wipes += 1
        }
    }

    func sync(_ body: Data) async throws -> Data {
        let request = try JSONSerialization.jsonObject(with: body) as? [String: Any] ?? [:]
        if let client = request["client"] as? String {
            let inner: FakeServer = try lock.withLock {
                bodies.append(String(decoding: body, as: UTF8.self))
                if !failures.isEmpty { throw failures.removeFirst() }
                guard client == "library" || records["client \(client)"]?["deleted"] as? Bool == false else { throw SyncTransportError.refused("no such client") }
                if stores[client] == nil {
                    stores[client] = FakeServer()
                    stores[client]?.storeID = "\(store)-\(client)"
                }
                return stores[client]!
            }
            return try await inner.post(try JSONSerialization.data(withJSONObject: request["sync"] ?? [:]))
        }
        return try lock.withLock {
            bodies.append(String(decoding: body, as: UTF8.self))
            if !failures.isEmpty { throw failures.removeFirst() }
            return try registry(request["registry"] as? [String: Any] ?? [:])
        }
    }

    private func registry(_ request: [String: Any]) throws -> Data {
        var acked: [[String: Any]] = [], refused: [[String: Any]] = [], own: Set<Int> = []
        let sent = request["records"] as? [[String: Any]] ?? []
        for record in sent.filter({ $0["kind"] as? String == "client" }) + sent.filter({ $0["kind"] as? String != "client" }) {
            let kind = record["kind"] as? String ?? "", id = record["id"] as? String ?? "", name = "\(kind) \(id)"
            let old = records[name], gone = record["deleted"] as? Bool ?? false, client = record["client"] as? String ?? ""
            func put(_ name: String, _ fields: [String: Any]) -> Int {
                let rev = top + 1
                records[name] = fields.merging(["rev": rev]) { _, b in b }
                return rev
            }
            func ack(_ rev: Int) { acked.append(["kind": kind, "id": id, "rev": rev]); own.insert(rev) }
            func refuse(_ why: String, _ held: [String: Any]? = nil) {
                refused.append(["kind": kind, "id": id, "reason": why].merging(held.map { ["held": $0] } ?? [:]) { a, _ in a })
            }
            if let old, old["deleted"] as? Bool == true {
                if gone { ack(old["rev"] as? Int ?? 0) } else { refuse("removed: it was deleted on another device") }
            } else if gone {
                if kind == "client" {
                    for (key, one) in records where one["client"] as? String == id {
                        _ = put(key, ["kind": one["kind"]!, "id": one["id"]!, "deleted": true])
                    }
                    stores[id] = nil
                }
                ack(put(name, ["kind": kind, "id": id, "deleted": true]))
            } else if !client.isEmpty, records["client \(client)"]?["deleted"] as? Bool != false {
                refuse("removed: there is no such client")
            } else if let old, (old["body"] as? NSObject) == (record["body"] as? NSObject), old["client"] as? String == client {
                ack(old["rev"] as? Int ?? 0)
            } else if let old, old["rev"] as? Int != record["base_rev"] as? Int {
                refuse("stale: it was changed on another device", old)
            } else {
                ack(put(name, ["kind": kind, "id": id, "client": client, "body": record["body"]!, "deleted": false]))
            }
        }
        var since = request["since"] as? Int ?? 0
        if since > top { since = 0 }
        let news = records.values.filter { ($0["rev"] as? Int ?? 0) > since }.sorted { ($0["rev"] as? Int ?? 0) < ($1["rev"] as? Int ?? 0) }
        let some = Array(news.prefix(page))
        return try JSONSerialization.data(withJSONObject: [
            "store": store, "acked": acked, "refused": refused, "records": some.filter { !own.contains($0["rev"] as? Int ?? 0) },
            "cursor": some.last?["rev"] as? Int ?? since, "more": news.count > some.count,
        ])
    }
}

/// One trainer with two devices, and a server between them.
@MainActor
final class TrainerServerTests: XCTestCase {
    private var root: URL!
    private let clock = FollowingTests.Clock()
    private let server = FakeTrainerServer()

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("trainer-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func desk(_ device: String, attached: Bool = true) async throws -> TrainerModel {
        let mine = try TrainingStore(), clock = clock
        try TrainingDemo.load(into: mine, now: clock.now)
        let desk = TrainerModel(
            store: try TrainerStore(root: root.appendingPathComponent(device)), mine: TrainingModel(store: mine, now: { clock.now }), now: { clock.now })
        if attached {
            desk.attachServer(server)
            await desk.syncWithServer()
        }
        return desk
    }

    private func client(_ name: String, _ desk: TrainerModel) throws -> (TrainerClient, TrainerProgram) {
        let client = try XCTUnwrap(desk.addClient(name: name))
        let ids = Programme.rotation(in: desk.mine.snapshot).prefix(2).map(\.id)
        return (client, try XCTUnwrap(desk.addProgram(name: "Base", for: client.id, from: .mine(ids))))
    }

    private func phone(_ program: TrainerProgram, _ desk: TrainerModel) throws -> TrainingModel {
        let clock = clock, phone = TrainingModel(store: try TrainingStore(), now: { clock.now })
        let file = try XCTUnwrap(desk.makeFile(program.id))
        desk.sent(program.id)
        phone.receive(SharedProgramme.read(file))
        XCTAssertTrue(phone.addFromTrainer(theirs: [], shares: true, placement: .after))
        return phone
    }

    private func lift(_ phone: TrainingModel) throws -> Data {
        phone.start(Programme.rotation(in: phone.snapshot)[0])
        for _ in 0..<4 {
            phone.setWeight(100)
            phone.logSet()
        }
        clock.now += 1800
        phone.finish()
        phone.commitFinish()
        clock.pass(days: 1)
        return try Data(contentsOf: try XCTUnwrap(phone.progressFile(phone.trainers[0].trainer)).url)
    }

    private func sessions(_ desk: TrainerModel, _ id: String) -> [String] { desk.training(of: id).snapshot.finished.map(\.id).sorted() }

    private func sync(_ desks: TrainerModel..., file: StaticString = #filePath, line: UInt = #line) async {
        for desk in desks {
            let done = await desk.syncWithServer()
            XCTAssertTrue(done, desk.server.problem ?? "not synced", file: file, line: line)
            XCTAssertNil(desk.server.problem, file: file, line: line)
        }
    }

    func testBothDevicesShowTheSame() async throws {
        let mac = try await desk("mac"), pad = try await desk("pad")
        let (robin, program) = try client("Robin Example", mac), (sam, _) = try client("Sam Example", mac)
        let phone = try phone(program, mac)
        mac.receive(.success(try lift(phone)))
        mac.assign(to: robin.id)
        server.page = 2
        await sync(mac, pad)

        XCTAssertEqual(pad.clients.map(\.name).sorted(), ["Robin Example", "Sam Example"])
        XCTAssertEqual(pad.clients, mac.clients.filter { one in pad.clients.contains(one) })
        XCTAssertEqual(pad.programs(of: robin.id), mac.programs(of: robin.id))
        XCTAssertEqual(pad.days(of: try XCTUnwrap(pad.program(program.id))).map(\.items), mac.days(of: program).map(\.items))
        XCTAssertEqual(sessions(pad, robin.id), sessions(mac, robin.id))
        XCTAssertEqual(sessions(pad, robin.id).count, 1)
        XCTAssertEqual(sessions(pad, sam.id), [])
        // Made from the file only once the program was there.
        XCTAssertFalse(pad.training(of: robin.id).snapshot.exercises.contains { $0.name.hasPrefix("Exercise no longer") })

        // The pad can open the next file: it has the key.
        pad.receive(.success(try lift(phone)))
        guard case .added(let added)? = pad.arrival else { return XCTFail("\(String(describing: pad.arrival))") }
        XCTAssertEqual(added.clientID, robin.id)
        await sync(pad, mac)
        XCTAssertEqual(sessions(mac, robin.id).count, 2)
        XCTAssertEqual(sessions(mac, robin.id), sessions(pad, robin.id))

        // Nothing is left to send, and once more sends nothing.
        for desk in [mac, pad] { XCTAssertEqual(try desk.store.toSend(), []) }
        let revs = server.records.values.compactMap { $0["rev"] as? Int }.max()
        await sync(mac, pad, mac)
        XCTAssertEqual(server.records.values.compactMap { $0["rev"] as? Int }.max(), revs)
    }

    func testTheOwnersTrainingIsNotSent() async throws {
        let mac = try await desk("mac")
        let before = mac.mine.snapshot
        _ = try client("Robin Example", mac)
        await sync(mac)
        let sent = server.bodies.joined()
        for session in before.sessions { XCTAssertFalse(sent.contains(session.id)) }
        for routine in before.routines { XCTAssertFalse(sent.contains("\"\(routine.id)\"")) }
        XCTAssertEqual(mac.mine.snapshot, before)
    }

    func testChangesOnBothArePutTogether() async throws {
        let mac = try await desk("mac"), pad = try await desk("pad")
        let (robin, program) = try client("Robin", mac)
        await sync(mac, pad)
        mac.rename(robin.id, "Robin Example")
        var there = try XCTUnwrap(pad.program(program.id))
        there.weeks = 6
        pad.save(there)
        pad.addDays(.empty, to: program.id)
        var here = try XCTUnwrap(mac.program(program.id))
        here.perWeek = 4
        mac.save(here)
        mac.addDays(.empty, to: program.id)
        await sync(mac, pad, mac)
        for desk in [mac, pad] {
            let now = try XCTUnwrap(desk.program(program.id))
            XCTAssertEqual([now.weeks, now.perWeek, now.days.count], [6, 4, 4])
            XCTAssertEqual(desk.clients.map(\.name), ["Robin Example"])
            XCTAssertEqual(desk.days(of: now).count, 4)
        }
    }

    func testADeletedClientGoesEverywhere() async throws {
        let mac = try await desk("mac"), pad = try await desk("pad")
        let (robin, program) = try client("Robin", mac), (sam, _) = try client("Sam", mac)
        await sync(mac, pad)
        pad.open(.client(robin.id))
        pad.rename(robin.id, "Robin Example")
        _ = pad.training(of: robin.id)
        mac.deleteClient(robin.id)
        await sync(mac, pad)
        XCTAssertEqual(pad.clients.map(\.id), [sam.id])
        XCTAssertNil(pad.program(program.id))
        XCTAssertEqual(pad.path, [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: pad.store.folder(of: robin.id).path))
        XCTAssertNil(server.stores[robin.id])
        await sync(pad, mac)
        XCTAssertEqual(mac.clients.map(\.id), [sam.id])
    }

    func testTwoKeysAreBothKept() async throws {
        // Two devices that each sent a program before they met.
        let mac = try await desk("mac", attached: false), pad = try await desk("pad", attached: false)
        let (robin, one) = try client("Robin", mac)
        let first = try phone(one, mac)
        clock.pass(days: 1)
        let (sam, two) = try client("Sam", pad)
        let second = try phone(two, pad)
        for desk in [mac, pad] { desk.attachServer(server) }
        await sync(mac, pad, mac)
        mac.receive(.success(try lift(second)))
        XCTAssertTrue(mac.assign(to: sam.id), "sealed to the pad's key")
        pad.receive(.success(try lift(first)))
        XCTAssertTrue(pad.assign(to: robin.id))
        // Sam's app knows the trainer by the pad's key, and goes on so.
        mac.addDays(.mine([mac.mine.snapshot.routines[0].id]), to: two.id)
        let file = try SharedProgramme(data: Data(contentsOf: try XCTUnwrap(mac.makeFile(two.id))))
        XCTAssertEqual(file.trainer?.key, second.trainers[0].trainer)
        XCTAssertNotEqual(file.trainer?.key, first.trainers[0].trainer)
    }

    func testOnePhoneTakenOnTwoDevices() async throws {
        let mac = try await desk("mac"), pad = try await desk("pad")
        let (robin, program) = try client("Robin", mac)
        let data = try lift(try phone(program, mac))
        await sync(mac, pad)
        mac.receive(.success(data))
        mac.assign(to: robin.id)
        pad.receive(.success(data))
        pad.assign(to: nil, name: "Somebody")
        await sync(mac, pad, mac)
        for desk in [mac, pad] {
            XCTAssertEqual(desk.clients.filter { !$0.phones.isEmpty }.map(\.id), [robin.id])
            XCTAssertEqual(sessions(desk, robin.id).count, 1)
            let other = try XCTUnwrap(desk.clients.first { $0.id != robin.id })
            XCTAssertEqual(sessions(desk, other.id), [])
        }
    }

    func testTurningItOffKeepsACopyAndEmptiesTheServer() async throws {
        let mac = try await desk("mac"), pad = try await desk("pad")
        let (robin, program) = try client("Robin", mac)
        mac.receive(.success(try lift(try phone(program, mac))))
        mac.assign(to: robin.id)
        await sync(mac)

        // The pad has nothing yet: it all comes here first.
        let why = await pad.keepOnServer(false)
        XCTAssertNil(why)
        XCTAssertEqual(server.wipes, 1)
        XCTAssertTrue(server.records.isEmpty)
        XCTAssertFalse(pad.server.isOn)
        XCTAssertEqual(sessions(pad, robin.id).count, 1)
        // The Mac does not put them back by itself.
        let done = await mac.syncWithServer()
        XCTAssertFalse(done)
        XCTAssertTrue(mac.server.wasRemoved)
        XCTAssertFalse(mac.server.isKept)
        XCTAssertTrue(server.records.isEmpty)
        XCTAssertEqual(sessions(mac, robin.id).count, 1)
        mac.rename(robin.id, "Robin Example")
        mac.training(of: robin.id).requestSync()
        await mac.syncWithServer()
        XCTAssertTrue(server.records.isEmpty)
        XCTAssertTrue(server.stores.isEmpty)

        // On again: all of it, and the pad too when it is asked.
        let on = await mac.keepOnServer(true)
        XCTAssertNil(on)
        XCTAssertEqual(server.stores[robin.id]?.sessions.count, 1)
        let also = await pad.keepOnServer(true)
        XCTAssertNil(also)
        XCTAssertEqual(pad.clients.map(\.name), ["Robin Example"])
    }

    func testTurningItOffNeedsTheServer() async throws {
        let mac = try await desk("mac")
        _ = try client("Robin", mac)
        await sync(mac)
        server.failures = [.unreachable("no network")]
        let why = await mac.keepOnServer(false)
        XCTAssertNotNil(why)
        XCTAssertTrue(mac.server.isOn)
        XCTAssertFalse(server.records.isEmpty)
    }

    func testABusyServerAndALostAnswer() async throws {
        let mac = try await desk("mac")
        await sync(mac)
        let (robin, _) = try client("Robin", mac)
        server.failures = [.busy(retryAfter: 0.01), .unreachable("lost")]
        let done = await mac.syncWithServer()
        XCTAssertFalse(done)
        XCTAssertNotNil(mac.server.problem)
        await sync(mac)
        XCTAssertNotNil(server.records["client \(robin.id)"])
    }

    func testAnOlderCopyOfTheServerIsFilledUp() async throws {
        let mac = try await desk("mac")
        let (robin, _) = try client("Robin", mac)
        await sync(mac)
        let backup = server.records
        let (sam, _) = try client("Sam", mac)
        mac.rename(robin.id, "Robin Example")
        await sync(mac)
        server.records = backup
        await sync(mac)
        XCTAssertNotNil(server.records["client \(sam.id)"])
        XCTAssertEqual((server.records["client \(robin.id)"]?["body"] as? [String: Any])?["name"] as? String, "Robin Example")
    }

    func testAServerWithoutRoomForClients() async throws {
        server.offer = TrainerOffer(available: false, why: "too old")
        let mac = try await desk("mac")
        _ = try client("Robin", mac)
        let done = await mac.syncWithServer()
        XCTAssertFalse(done)
        XCTAssertFalse(mac.server.isOn)
        XCTAssertNil(mac.server.problem)
        XCTAssertTrue(server.bodies.isEmpty)
    }

    func testAStoreFromBeforeTheServer() throws {
        // What an earlier build made, with a key in it.
        let store = try TrainerStore(root: root)
        let key = try XCTUnwrap(store.key(make: true))
        try store.db.write { db in
            try db.execute(sql: """
                CREATE TABLE trainer (id INTEGER PRIMARY KEY CHECK (id = 1), key BLOB NOT NULL);
                INSERT INTO trainer (id, key) SELECT 1, key FROM keys;
                DROP TABLE keys; DROP TABLE server; DROP TABLE server_state;
                DELETE FROM grdb_migrations WHERE identifier = '2 server';
                """)
        }
        try store.db.close()
        XCTAssertEqual(try TrainerStore(root: root).key(make: false)?.rawRepresentation, key.rawRepresentation)
    }
}
