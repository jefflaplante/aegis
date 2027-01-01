import AegisCore
import XCTest

@testable import AegisKit
@testable import AegisTraining

/// Two devices of one trainer against a running gateway with the real reps
/// plugin and a pretend model: only with AEGIS_TEST_GATEWAY and
/// AEGIS_TEST_TOKEN, and AEGIS_TEST_MODEL_PUT, the file the pretend model
/// takes its suggestion from. It empties the trainer's side of that
/// gateway. Everybody in it is invented.
@MainActor
final class TrainerGatewayTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws { root = FileManager.default.temporaryDirectory.appendingPathComponent("live-\(UUID().uuidString)") }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func wait(_ what: String, _ seconds: Double = 15, line: UInt = #line, _ done: () -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while !done() {
            if Date() > end { return XCTFail("timed out: \(what)", line: line) }
            try? await Task.sleep(nanoseconds: 30_000_000)
        }
    }

    private func desk(_ device: String) throws -> TrainerModel {
        let mine = try TrainingStore()
        try TrainingDemo.load(into: mine)
        let desk = TrainerModel(store: try TrainerStore(root: root.appendingPathComponent(device)), mine: TrainingModel(store: mine))
        desk.attachServer(GatewayTrainer(person: .original))
        return desk
    }

    private func client(_ name: String, _ desk: TrainerModel, day: Int) throws -> (TrainerClient, TrainerProgram) {
        let client = try XCTUnwrap(desk.addClient(name: name))
        let ids = [Programme.rotation(in: desk.mine.snapshot)[day].id]
        return (client, try XCTUnwrap(desk.addProgram(name: "Base", for: client.id, from: .mine(ids))))
    }

    /// The client's own phone: takes the program, trains, and answers.
    private func progress(_ program: TrainerProgram, _ desk: TrainerModel, weight: Double) throws -> Data {
        let phone = TrainingModel(store: try TrainingStore())
        let file = try XCTUnwrap(desk.makeFile(program.id))
        desk.sent(program.id)
        phone.receive(SharedProgramme.read(file))
        XCTAssertTrue(phone.addFromTrainer(theirs: [], shares: true, placement: .after))
        phone.start(Programme.rotation(in: phone.snapshot)[0])
        for _ in 0..<3 {
            phone.setWeight(weight)
            phone.logSet()
        }
        phone.finish()
        phone.commitFinish()
        return try Data(contentsOf: try XCTUnwrap(phone.progressFile(phone.trainers[0].trainer)).url)
    }

    private func sync(_ desks: TrainerModel..., line: UInt = #line) async {
        for desk in desks {
            let done = await desk.syncWithServer()
            XCTAssertTrue(done, desk.server.problem ?? "not synced", line: line)
            XCTAssertNil(desk.server.problem, line: line)
        }
    }

    func testTwoDevicesAndTwoClients() async throws {
        guard TestGateway.current != nil, let put = ProcessInfo.processInfo.environment["AEGIS_TEST_MODEL_PUT"] else { throw XCTSkip("Needs a test gateway.") }
        let app = AppModel()
        app.connect()
        defer { app.disconnect() }
        await wait("online") { app.connection == .online }
        let mac = try desk("mac"), pad = try desk("pad")
        await mac.syncWithServer()
        XCTAssertTrue(mac.server.isOn, "\(mac.server)")
        for client in mac.clients { mac.deleteClient(client.id) }

        let (robin, one) = try client("Robin Example", mac, day: 0), (sam, two) = try client("Sam Sample", mac, day: 1)
        mac.receive(.success(try progress(one, mac, weight: 137.5)))
        XCTAssertTrue(mac.assign(to: robin.id))
        mac.receive(.success(try progress(two, mac, weight: 62.5)))
        XCTAssertTrue(mac.assign(to: sam.id))
        await sync(mac, pad)
        XCTAssertEqual(Set(pad.clients.map(\.name)), ["Robin Example", "Sam Sample"])
        for id in [robin.id, sam.id] {
            let (here, there) = (mac.training(of: id).snapshot, pad.training(of: id).snapshot)
            XCTAssertEqual(there.finished.map(\.id), here.finished.map(\.id))
            XCTAssertEqual(there.finished.count, 1)
            XCTAssertEqual(there.sets.map(\.weight), here.sets.map(\.weight))
            XCTAssertEqual(there.routines.map(\.items), here.routines.map(\.items))
        }
        for desk in [mac, pad] { XCTAssertEqual(try desk.store.toSend(), []) }

        // A day changed on the one is changed on the other.
        var day = try XCTUnwrap(pad.days(of: try XCTUnwrap(pad.program(one.id))).first)
        let first = day.items[0].sets.count
        day.items[0].sets.append(day.items[0].sets[0])
        pad.training(of: robin.id).save(day)
        await sync(pad, mac)
        XCTAssertEqual(mac.days(of: one).first?.items[0].sets.count, first + 1)

        // The conversation reads Robin, and suggests another set.
        day = try XCTUnwrap(mac.days(of: one).first)
        day.items[0].sets.append(day.items[0].sets[0])
        let record = try XCTUnwrap(SyncRecordBody.object(day, type: .routine))
        let ask: [String: Any] = ["id": day.id, "name": day.name, "base_rev": day.rev, "items": record["items"]!]
        try JSONSerialization.data(withJSONObject: ask).write(to: URL(fileURLWithPath: put))
        let chat = ClientChat(robin.id, desk: mac, server: GatewayTrainer(person: .original))
        let sent = await chat.send("Should Robin do one more set?")
        XCTAssertTrue(sent, chat.problem ?? "")
        await wait("the answer") { !chat.busy }
        XCTAssertEqual(chat.items.map(\.kind), [.you, .tool, .card, .coach], "\(chat.items.map(\.text))")
        let card = try XCTUnwrap(chat.items.first { $0.kind == .card })
        XCTAssertEqual(chat.lines(card).count, 1, "\(chat.lines(card))")
        await chat.decide(card, accept: true)
        XCTAssertNil(chat.problem)
        XCTAssertEqual(mac.days(of: one).first?.items[0].sets.count, first + 2)
        await sync(mac, pad)
        XCTAssertEqual(pad.days(of: one).first?.items[0].sets.count, first + 2)
        // It is there on the other device, and not for the other client.
        let kept = try await GatewayTrainer(person: .original).list(robin.id), others = try await GatewayTrainer(person: .original).list(sam.id)
        XCTAssertEqual(kept.count, 1)
        XCTAssertEqual(others, [])
        let again = ClientChat(robin.id, desk: pad, server: GatewayTrainer(person: .original))
        await again.open(kept[0].id)
        XCTAssertEqual(again.items.first { $0.kind == .card }?.state, "accepted")

        // For looking at the same two in the app.
        if ProcessInfo.processInfo.environment["AEGIS_TEST_LEAVE"] != nil { return }

        // Gone from one, gone from all.
        mac.deleteClient(sam.id)
        await sync(mac, pad)
        XCTAssertEqual(pad.clients.map(\.id), [robin.id])

        let why = await pad.keepOnServer(false)
        XCTAssertNil(why)
        await mac.syncWithServer()
        XCTAssertTrue(mac.server.wasRemoved)
        XCTAssertEqual(mac.training(of: robin.id).snapshot.finished.count, 1)
        let none = try await GatewayTrainer(person: .original).list(robin.id)
        XCTAssertEqual(none, [])
    }
}
