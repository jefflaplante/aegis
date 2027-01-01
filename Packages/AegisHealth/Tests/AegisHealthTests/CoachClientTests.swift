@testable import AegisHealth
@testable import AegisTraining
import Foundation
import XCTest
#if canImport(AegisPlugins)
import AegisPlugins
#endif

/// A trainer's conversation about one client: what it is opened on, what
/// it is told, and where an accepted day goes.
@MainActor
final class CoachClientTests: XCTestCase {
    private var base = URL(fileURLWithPath: "/")
    private var defaults = UserDefaults.standard
    private var suite = ""
    private let engine = FakeCoach()
    private let plugins = FakePlugins()

    override func setUp() async throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("coach-client-\(UUID().uuidString)")
        suite = "coach-client-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: base)
    }

    private func coach() -> Coach {
        let coach = Coach(engine: engine, keys: FakeKeys(), plugins: plugins, folder: base.appendingPathComponent("own"), defaults: defaults)
        XCTAssertTrue(coach.turnOn(key: "sk-mine"))
        let trainer = base.appendingPathComponent("trainer")
        coach.clientFolders = { TrainerStore.coachFolders(in: trainer) }
        return coach
    }

    private func desk() throws -> TrainerModel {
        let mine = try TrainingStore()
        try TrainingDemo.load(into: mine, now: Date())
        return TrainerModel(store: try TrainerStore(root: base.appendingPathComponent("trainer")), mine: TrainingModel(store: mine))
    }

    private func client(_ name: String, _ desk: TrainerModel) throws -> TrainerClient {
        let client = try XCTUnwrap(desk.addClient(name: name))
        XCTAssertNotNil(desk.addProgram(name: "Base", for: client.id, from: .mine(Programme.rotation(in: desk.mine.snapshot).prefix(2).map(\.id))))
        return client
    }

    func testItIsOpenedOnTheClientsFolderAndToldOnlyOfThem() async throws {
        let coach = coach(), desk = try desk()
        let robin = try client("Robin Example", desk), kim = try client("Kim Sample", desk)
        var prepared = 0, changed = 0
        coach.prepare = { prepared += 1 }
        coach.onChanged = { _, _ in changed += 1 }
        let about = CoachClient(robin.id, desk: desk)
        let chat = CoachChat(coach: coach, client: about)
        await chat.open()
        let sent = await chat.send("How is Robin?")
        XCTAssertTrue(sent)

        let opened = try XCTUnwrap(engine.calls.first).replacingOccurrences(of: "\\/", with: "/")
        XCTAssertTrue(opened.contains("\"client\":\"\(about.folder.path)\""), opened)
        XCTAssertTrue(about.talks.path.hasPrefix(about.folder.path + "/"))
        XCTAssertFalse(opened.contains(kim.id) || opened.contains(coach.folder.path), opened)
        XCTAssertEqual(engine.calls.dropFirst().map { String($0.prefix(5)) }, ["tell ", "send "], "told before each question")
        let told = engine.calls[1]
        XCTAssertFalse(told.contains(kim.id) || told.contains("Kim"))
        XCTAssertEqual(prepared, 0, "nothing of the owner is brought up to date for it")
        XCTAssertEqual(plugins.calls.count, 0, "nor is a plugin of theirs asked anything")

        // A day the trainer accepted.
        var day = try XCTUnwrap(desk.training(of: robin.id).snapshot.routines.first)
        day.name = "Changed day"
        let routine = try JSONSerialization.jsonObject(with: JSONEncoder().encode(day))
        let program = String(decoding: try JSONSerialization.data(withJSONObject: [
            "acked": [String](), "programme": ["exercises": [Any](), "routines": [routine]],
        ]), as: UTF8.self)
        let event = try JSONSerialization.data(withJSONObject: ["type": "changed", "plugin": "reps", "program": program])
        engine.events(String(decoding: event, as: UTF8.self), #"{"type":"state","state":"idle"}"#)
        for _ in 0..<400 where chat.state != "idle" { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertEqual(desk.training(of: robin.id).snapshot.routine(day.id)?.name, "Changed day")
        XCTAssertEqual(changed, 0, "the owner's screens are not told")
        XCTAssertNil(chat.problem)

        let photo = await chat.send("This", photo: Data([1]))
        XCTAssertFalse(photo)
        await chat.close()
    }

    func testTurningTheCoachOffDeletesTheirConversationsToo() async throws {
        let coach = coach(), desk = try desk()
        let robin = try client("Robin Example", desk)
        let about = CoachClient(robin.id, desk: desk)
        let chat = CoachChat(coach: coach, client: about)
        await chat.open()
        XCTAssertTrue(FileManager.default.fileExists(atPath: about.talks.path))
        await chat.close()
        await coach.turnOff()
        XCTAssertFalse(FileManager.default.fileExists(atPath: about.folder.path))
        XCTAssertNotNil(desk.client(robin.id), "the client stays")
    }

    func testADeletedClientHasNone() async throws {
        let coach = coach(), desk = try desk()
        let robin = try client("Robin Example", desk)
        let about = CoachClient(robin.id, desk: desk)
        desk.deleteClient(robin.id)
        let answer = await coach.open("", about: about)
        XCTAssertFalse(answer.ok)
        XCTAssertNil(about.training())
        XCTAssertFalse(FileManager.default.fileExists(atPath: about.folder.path))
        XCTAssertEqual(engine.calls, [])
    }

    #if canImport(AegisPlugins)
    /// Swift's records are what reps reads: all of them, none refused.
    func testTheRealLibraryTakesTheClientsTraining() async throws {
        let desk = try desk()
        let robin = try client("Robin Example", desk)
        // The trainer's invented history stands in for the client's.
        let theirs = desk.training(of: robin.id).store
        try TrainingDemo.load(into: theirs, now: Date())
        desk.training(of: robin.id).reload()
        let about = CoachClient(robin.id, desk: desk)
        try FileManager.default.createDirectory(at: about.talks, withIntermediateDirectories: true)
        let opened = CoachAnswer.read(await CoachHost.open(try JSONEncoder().encode([
            "dir": about.talks.path, "client": about.folder.path, "id": "", "model": "claude-opus-5-6", "key": "sk-test",
            "base_url": "http://127.0.0.1:9",
        ])))
        let handle = try XCTUnwrap(opened.handle, opened.error ?? "")
        let early = CoachAnswer.read(await CoachHost.send(handle, text: "Hello", photo: nil, now: "today"))
        XCTAssertFalse(early.ok, "not before it was told of the client")
        let training = try XCTUnwrap(about.training())
        XCTAssertGreaterThan(desk.training(of: robin.id).snapshot.finished.count, 5)
        for _ in 0..<2 {
            let told = CoachAnswer.read(await CoachHost.tell(handle, client: training))
            XCTAssertTrue(told.ok, told.error ?? "")
        }
        let sent = CoachAnswer.read(await CoachHost.send(handle, text: "How is Robin?", photo: nil, now: "today"))
        XCTAssertTrue(sent.ok, sent.error ?? "")
        await CoachHost.close(handle)
        // What went out: the name is not in it, and no record was refused.
        let files = try FileManager.default.contentsOfDirectory(at: about.talks, includingPropertiesForKeys: nil)
        let kept = try files.map { try String(contentsOf: $0, encoding: .utf8) }.joined()
        XCTAssertTrue(kept.contains("How is the client?"), kept)
        XCTAssertFalse(kept.contains("could not be read"), kept)
    }
    #endif
}
