import XCTest

@testable import AegisTraining

/// What a conversation about one client gets, and what it may give back.
@MainActor
final class ClientCoachingTests: XCTestCase {
    private var root: URL!
    private let now = Date(timeIntervalSince1970: 1_798_200_000)

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("coaching-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func desk() throws -> TrainerModel {
        let mine = try TrainingStore(), now = now
        try TrainingDemo.load(into: mine, now: now)
        return TrainerModel(store: try TrainerStore(root: root), mine: TrainingModel(store: mine, now: { now }), now: { now })
    }

    private func client(_ name: String, _ desk: TrainerModel, days: Int = 2) throws -> TrainerClient {
        let client = try XCTUnwrap(desk.addClient(name: name))
        let ids = Programme.rotation(in: desk.mine.snapshot).prefix(days).map(\.id)
        XCTAssertNotNil(desk.addProgram(name: "Base", for: client.id, from: .mine(ids)))
        return client
    }

    private func read(_ data: Data?) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(data)) as? [String: Any])
    }

    func testItGetsThisClientAndNobodyElse() throws {
        let desk = try desk()
        let robin = try client("Robin Example", desk), kim = try client("Kim Sample", desk, days: 1)
        let told = try read(desk.coaching(robin.id))
        XCTAssertEqual(Set(told.keys), ["name", "about", "tz", "records"])
        XCTAssertEqual(told["name"] as? String, "Robin Example")
        let about = try XCTUnwrap(told["about"] as? String)
        XCTAssertFalse(about.contains("Robin") || about.contains(robin.code), about)
        XCTAssertTrue(about.hasPrefix("Their program is Base"), about)
        XCTAssertTrue(about.contains("not sent to them yet"), about)

        let records = try XCTUnwrap(told["records"] as? [[String: Any]])
        func ids(_ type: String) -> Set<String> { Set(records.filter { $0["type"] as? String == type }.compactMap { $0["id"] as? String }) }
        let theirs = desk.training(of: robin.id).snapshot
        XCTAssertEqual(ids("routine"), Set(theirs.routines.map(\.id)))
        XCTAssertEqual(ids("session"), [], "the trainer's own sessions are in no client's conversation")
        XCTAssertTrue(ids("routine").isDisjoint(with: desk.training(of: kim.id).snapshot.routines.map(\.id)))
        XCTAssertTrue(ids("routine").isDisjoint(with: desk.mine.snapshot.routines.map(\.id)))
        let schedule = try XCTUnwrap(records.first { $0["type"] as? String == "schedule" })
        XCTAssertEqual(schedule["rotation"] as? [String], desk.current(of: robin.id)?.days)
        XCTAssertNil(desk.coaching("nobody"))
    }

    private func answer(_ routine: Routine, exercises: [Exercise] = []) throws -> Data {
        func object(_ value: some Encodable) throws -> Any { try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) }
        return try JSONSerialization.data(withJSONObject: [
            "acked": [String](), "programme": ["exercises": try exercises.map(object), "routines": [try object(routine)]],
        ])
    }

    func testAnAcceptedDayGoesIntoThatClientsProgram() throws {
        let desk = try desk()
        let robin = try client("Robin Example", desk), kim = try client("Kim Sample", desk)
        let mine = desk.mine.snapshot, others = desk.training(of: kim.id).snapshot
        let before = try XCTUnwrap(desk.current(of: robin.id))
        _ = try XCTUnwrap(desk.makeFile(before.id))
        desk.sent(before.id)
        let sent = try XCTUnwrap(desk.current(of: robin.id)?.lastSent?.number)

        var day = try XCTUnwrap(desk.training(of: robin.id).snapshot.routine(before.days[0]))
        day.name = "Lower, lighter"
        XCTAssertTrue(desk.take(try answer(day), for: robin.id))
        XCTAssertEqual(desk.training(of: robin.id).snapshot.routine(day.id)?.name, "Lower, lighter")
        XCTAssertEqual(desk.current(of: robin.id)?.days, before.days, "the same day in the same place")
        XCTAssertEqual(desk.nextVersion(try XCTUnwrap(desk.current(of: robin.id))), sent + 1, "a version to send")

        var new = day
        (new.id, new.name) = (TrainingID.make(), "Third day")
        var exercise = try XCTUnwrap(mine.exercises.first)
        (exercise.id, exercise.name) = (TrainingID.make(), "Invented Press")
        XCTAssertTrue(desk.take(try answer(new, exercises: [exercise]), for: robin.id))
        XCTAssertEqual(desk.current(of: robin.id)?.days, before.days + [new.id])
        XCTAssertEqual(desk.training(of: robin.id).snapshot.exercise(exercise.id)?.name, "Invented Press")

        XCTAssertEqual(desk.mine.snapshot, mine, "nothing of the trainer's own changed")
        XCTAssertEqual(desk.training(of: kim.id).snapshot, others, "nor of the other client")
        XCTAssertFalse(desk.take(Data("nonsense".utf8), for: robin.id))
        XCTAssertFalse(desk.take(try answer(new), for: "nobody"))
    }

    func testTheConversationsAreInNoBackupAndGoWithTheClient() throws {
        let desk = try desk()
        let robin = try client("Robin Example", desk), kim = try client("Kim Sample", desk)
        for one in [robin, kim] {
            let talks = desk.store.coachFolder(of: one.id).appendingPathComponent("Talks")
            try FileManager.default.createDirectory(at: talks, withIntermediateDirectories: true)
            try Data("{}".utf8).write(to: talks.appendingPathComponent("a.json"))
        }
        XCTAssertEqual(TrainerStore.coachFolders(in: root).count, 2)
        XCTAssertFalse(try TrainerStore.paths(in: root).contains { $0.contains(TrainerStore.coach) })
        desk.deleteClient(robin.id)
        XCTAssertEqual(TrainerStore.coachFolders(in: root).map(\.path), [desk.store.coachFolder(of: kim.id).path])
    }
}
