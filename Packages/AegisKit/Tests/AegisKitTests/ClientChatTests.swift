import AegisCore
import XCTest

@testable import AegisKit
@testable import AegisTraining

/// The gateway's conversations about clients, in memory: a message is
/// answered when the test says so.
private final class FakeTalks: ClientTalks, @unchecked Sendable {
    private let lock = NSLock()
    var sent: [(client: String, talk: String, message: ClientMessage)] = []
    var decided: [(card: String, state: String, lines: [String])] = []
    var deleted: [String] = []
    var answers: [Result<ClientTalkView, SyncTransportError>] = []
    var refuse: SyncTransportError?

    func list(_ client: String) async throws -> [ClientTalk] { [ClientTalk(id: "t1", title: "How is it going?", updated: "2026-03-02T10:00:00Z")] }

    func send(_ client: String, _ talk: String, _ message: ClientMessage) async throws -> ClientTalkView {
        try lock.withLock {
            if let refuse { throw refuse }
            sent.append((client, talk, message))
            return ClientTalkView(id: "t1", rev: 1, state: "thinking", items: message.text.isEmpty ? [] : [.init(id: "1", kind: .you, text: message.text)])
        }
    }

    func next(_ client: String, _ talk: String, since: Int, wait: Int) async throws -> ClientTalkView {
        while true {
            if let answer = lock.withLock({ answers.isEmpty ? nil : answers.removeFirst() }) { return try answer.get() }
            try await Task.sleep(nanoseconds: 2_000_000)
        }
    }

    func stop(_ client: String, _ talk: String) async throws {}
    func decide(_ client: String, _ talk: String, card: String, state: String, lines: [String]) async throws { decided.append((card, state, lines)) }
    func delete(_ client: String, _ talk: String) async throws { deleted.append(talk) }
}

/// A server that keeps nothing and takes everything.
private struct Willing: TrainerServer {
    func offer() async throws -> TrainerOffer { TrainerOffer(available: true, talks: true) }
    func sync(_ body: Data) async throws -> Data {
        let all = try JSONSerialization.jsonObject(with: body) as? [String: Any] ?? [:]
        if let sync = all["sync"] as? [String: Any] {
            let ids = (sync["records"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
            return try JSONSerialization.data(withJSONObject: ["store": "s", "acked": ids, "refused": [Any](), "programme_rev": 0])
        }
        let registry = all["registry"] as? [String: Any] ?? [:]
        let acked = (registry["records"] as? [[String: Any]] ?? []).map { ["kind": $0["kind"]!, "id": $0["id"]!, "rev": 1] }
        return try JSONSerialization.data(withJSONObject: [
            "store": "s", "acked": acked, "refused": [Any](), "records": [Any](), "cursor": registry["since"] ?? 0, "more": false])
    }
    func wipe(store: String) async throws {}
}

@MainActor
final class ClientChatTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws { root = FileManager.default.temporaryDirectory.appendingPathComponent("chat-\(UUID().uuidString)") }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func desk() throws -> (TrainerModel, TrainerClient, TrainerProgram) {
        let mine = try TrainingStore()
        try TrainingDemo.load(into: mine)
        let desk = TrainerModel(store: try TrainerStore(root: root), mine: TrainingModel(store: mine))
        desk.attachServer(Willing())
        let client = try XCTUnwrap(desk.addClient(name: "Robin Example"))
        let ids = Programme.rotation(in: desk.mine.snapshot).prefix(2).map(\.id)
        return (desk, client, try XCTUnwrap(desk.addProgram(name: "Base", for: client.id, from: .mine(ids))))
    }

    private func wait(_ what: String, line: UInt = #line, _ done: () -> Bool) async {
        for _ in 0..<2000 {
            if done() { return }
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
        XCTFail("timed out: \(what)", line: line)
    }

    /// A card for a day, as reps writes the days a suggestion is about.
    private func card(_ day: Routine, state: String = "waiting") throws -> ClientTalkView.Item {
        let routine = try XCTUnwrap(SyncRecordBody.object(day, type: .routine, extra: ["rev": day.rev + 1]))
        let data = try JSONSerialization.data(withJSONObject: ["acked": [String](), "programme": ["exercises": [Any](), "routines": [routine]]])
        return .init(id: "3", kind: .card, text: "Change \(day.name)", state: state, program: try JSONDecoder().decode(JSONValue.self, from: data))
    }

    func testAMessageIsAnsweredAndACardChangesTheProgram() async throws {
        let (desk, client, program) = try desk(), server = FakeTalks()
        let chat = ClientChat(client.id, desk: desk, server: server, pause: 1_000_000)
        XCTAssertEqual(chat.firstName, "Robin")
        let sent = await chat.send("How is it going?")
        XCTAssertTrue(sent)
        XCTAssertEqual(server.sent.map(\.client), [client.id])
        XCTAssertTrue(server.sent[0].message.about.contains("Base"))
        let named = desk.days(of: program).map { "\($0.name) (id \($0.id))" }.joined(separator: ", ")
        XCTAssertTrue(server.sent[0].message.about.hasSuffix("Its days, in order: \(named)."), server.sent[0].message.about)
        XCTAssertFalse(server.sent[0].message.about.contains("Robin"))
        XCTAssertEqual(chat.state, "thinking")
        let twice = await chat.send("And now?")
        XCTAssertFalse(twice, "one at a time")

        // A network that drops out loses nothing.
        var day = try XCTUnwrap(desk.days(of: program).first)
        day.items[0].sets.append(day.items[0].sets[0])
        server.answers = [
            .failure(.unreachable("gone")),
            .success(.init(id: "t1", rev: 2, state: "thinking", items: [.init(id: "2", kind: .tool, text: "Read training: history")])),
            .success(.init(id: "t1", rev: 3, state: "idle", cost_usd: 0.02, items: [try card(day)])),
        ]
        await wait("the answer") { chat.state == "idle" }
        XCTAssertEqual(chat.items.map(\.kind), [.you, .tool, .card])
        XCTAssertNil(chat.problem)
        XCTAssertEqual(chat.cost, 0.02)
        let lines = chat.lines(chat.items[2])
        XCTAssertEqual(lines.count, 1)

        let before = desk.mine.snapshot
        await chat.decide(chat.items[2], accept: true)
        XCTAssertEqual(desk.days(of: program).first?.items[0].sets, day.items[0].sets)
        XCTAssertEqual(server.decided.map(\.state), ["accepted"])
        XCTAssertEqual(server.decided.first?.lines, lines)
        XCTAssertEqual(chat.lines(chat.items[2]), lines, "it says what was done")
        XCTAssertEqual(desk.mine.snapshot, before)
        // Once is enough.
        await chat.decide(try card(day), accept: true)
        XCTAssertEqual(server.decided.count, 1)
    }

    func testDecliningChangesNothing() async throws {
        let (desk, client, program) = try desk(), server = FakeTalks()
        let chat = ClientChat(client.id, desk: desk, server: server, pause: 1_000_000)
        var day = try XCTUnwrap(desk.days(of: program).first)
        let held = day
        day.items[0].sets.append(day.items[0].sets[0])
        server.answers = [.success(.init(id: "t1", rev: 3, state: "idle", items: [try card(day)]))]
        await chat.send("One more set?")
        await wait("the answer") { chat.state == "idle" }
        await chat.decide(chat.items[1], accept: false)
        XCTAssertEqual(server.decided.map(\.state), ["declined"])
        XCTAssertEqual(desk.days(of: program).first?.items, held.items)
    }

    func testWhatIsNotSentSaysWhy() async throws {
        let (desk, client, _) = try desk(), server = FakeTalks()
        let chat = ClientChat(client.id, desk: desk, server: server, pause: 1_000_000)
        server.refuse = .refused("no such client")
        let sent = await chat.send("How is it going?")
        XCTAssertFalse(sent)
        XCTAssertEqual(chat.problem, "No such client.")
        XCTAssertEqual(chat.state, "idle")
        // An answer that never comes back can be tried again.
        server.refuse = nil
        await chat.send("How is it going?")
        server.answers = Array(repeating: .failure(.unreachable("gone")), count: 5)
        await wait("stuck") { chat.state == "stuck" }
        await chat.tryAgain()
        XCTAssertEqual(server.sent.last?.talk, "t1")
        XCTAssertEqual(server.sent.last?.message.text, "")
        chat.close()
    }

    func testADeletedClientIsNotAskedAbout() async throws {
        let (desk, client, _) = try desk(), server = FakeTalks()
        let chat = ClientChat(client.id, desk: desk, server: server)
        desk.deleteClient(client.id)
        let sent = await chat.send("How is it going?")
        XCTAssertFalse(sent)
        XCTAssertTrue(server.sent.isEmpty)
    }
}
