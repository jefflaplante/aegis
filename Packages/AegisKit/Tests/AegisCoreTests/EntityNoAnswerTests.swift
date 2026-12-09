import XCTest
@testable import AegisCore

// Timed-out commands (contract v1.6): an `entity_result` with
// `no_answer: true` says the gateway gave up waiting for the device, which
// may still act. Decoding, the row text, and a confirmed command that times
// out. Synthetic entities only.

private let t0 = Date(timeIntervalSince1970: 2_000_000)

private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

private func result(_ json: String) throws -> EntityResultIn {
    guard case .entityResult(let decoded) = try WireCodec.decode(Data(json.utf8)) else {
        throw NSError(domain: "EntityNoAnswerTests", code: 1)
    }
    return decoded
}

final class EntityNoAnswerTests: XCTestCase {
    private let noAnswerText = "No answer in time. It may still have gone through."

    private let lock = EntityState(
        id: "lock.front_door", name: "Front door", state: "locked", capabilities: ["lock"], controllable: true, tier: .confirm)
    private let alarm = EntityState(
        id: "alarm_control_panel.house", name: "House alarm", state: "armed_away", capabilities: ["arm"], controllable: true,
        tier: .confirm)
    private let lamp = EntityState(
        id: "switch.desk_lamp", name: "Desk lamp", state: "off", capabilities: ["on_off"], controllable: true, tier: .direct)
    private let scene = EntityState(
        id: "scene.movie_night", name: "Movie night", state: "idle", capabilities: ["run"], controllable: true,
        tier: .direct)

    private func world() -> EntityQueueTests.Harness {
        EntityQueueTests.Harness(store: EntityStore(states: [lock, alarm, lamp, scene]))
    }

    private func timedOut(_ out: EntityOutgoing) -> EntityResultIn {
        EntityResultIn(
            requestID: out.requestID, entity: out.entity, ok: false, code: "unavailable",
            error: "No answer in time; it may still have gone through.", noAnswer: true)
    }

    // MARK: Decoding

    func testNoAnswerDecodesLeniently() throws {
        let base = #""type":"entity_result","request_id":"ec_1","entity":"lock.front_door","ok":false,"code":"unavailable""#
        XCTAssertTrue(try result("{\(base),\"no_answer\":true}").noAnswer)
        XCTAssertFalse(try result("{\(base),\"no_answer\":false}").noAnswer)
        XCTAssertFalse(try result("{\(base)}").noAnswer, "an older gateway sends no field")
        for garbage in [#""yes""#, "1", "null", "{}", "[true]"] {
            let decoded = try result("{\(base),\"no_answer\":\(garbage)}")
            XCTAssertFalse(decoded.noAnswer, "not a bool: \(garbage)")
            XCTAssertEqual(decoded.code, "unavailable", "and the rest still decodes")
        }
        XCTAssertEqual(EntityResultIn(requestID: "ec_1", entity: "x.y", ok: false).noAnswer, false)
    }

    // MARK: Row text

    func testNoAnswerReplacesDeviceOffline() throws {
        let timed = try result(
            #"{"type":"entity_result","request_id":"ec_1","entity":"cover.garage_door","ok":false,"code":"unavailable","error":"No answer in time; it may still have gone through.","no_answer":true}"#)
        XCTAssertEqual(timed.shortMessage, noAnswerText)
        XCTAssertEqual(EntityResultIn.noAnswerMessage, noAnswerText)

        let offline = EntityResultIn(requestID: "ec_2", entity: "cover.garage_door", ok: false, code: "unavailable", error: "broker offline")
        XCTAssertEqual(offline.shortMessage, "Device offline", "without the flag nothing changes")
    }

    func testOtherCodesIgnoreTheFlag() {
        let expected = [
            "not_shown": "Not on this screen", "denied": "Not allowed", "rate_limited": "Too many commands",
            "not_controllable": "Read-only", "invalid": "Not accepted", "failed": "Command failed",
            "brand_new": "Something new went wrong",
        ]
        for (code, text) in expected {
            let flagged = EntityResultIn(
                requestID: "ec_1", entity: "lock.front_door", ok: false, code: code, error: "Something new went wrong", noAnswer: true)
            XCTAssertEqual(flagged.shortMessage, text, code)
        }
        let open = EntityCommand(action: "unlock")
        let accepted = EntityResultIn(requestID: "ec_1", entity: "lock.front_door", ok: true, code: "unavailable", noAnswer: true)
        XCTAssertEqual(EntityControl.step(for: accepted, entity: "lock.front_door", command: open, attempt: 0), .done)
        let asks = EntityResultIn(
            requestID: "ec_1", entity: "lock.front_door", ok: false, code: "unavailable", needs: .confirm,
            prompt: "Unlock Front door?", confirmToken: "ct_1", noAnswer: true)
        guard case .ask(_) = EntityControl.step(for: asks, entity: "lock.front_door", command: open, attempt: 0) else {
            return XCTFail("a needs answer still opens the card")
        }
    }

    // MARK: The queue

    func testAConfirmedLockCommandThatTimesOutShowsTheTextAndReleasesTheRow() throws {
        var h = world()
        let first = try XCTUnwrap(h.send(lock.id, EntityControl.lockCommand(lock), at: t0))
        XCTAssertEqual(first.command.action, "unlock")
        XCTAssertNil(h.needs(first, prompt: "Unlock Front door?", at: at(0.1)))
        let resend = try XCTUnwrap(h.confirm(try XCTUnwrap(h.queue.prompt).id, at: at(1)))
        XCTAssertEqual(h.store.shown(lock.id)?.state, "unlocking")
        XCTAssertTrue(h.queue.isBusy(lock.id))

        XCTAssertEqual(h.answer(timedOut(resend), at: at(9)), EntityNotice(entity: lock.id, text: noAnswerText))
        XCTAssertEqual(h.store.shown(lock.id)?.state, "locked", "the guess is dropped; the real state comes as entity_state")
        XCTAssertFalse(h.store.isPending(lock.id))
        XCTAssertFalse(h.queue.isBusy(lock.id), "the row is released")
        XCTAssertNil(h.queue.prompt, "no card left open")
        XCTAssertTrue(h.queue.isIdle)
        XCTAssertNotNil(h.send(lock.id, EntityControl.lockCommand(lock), at: at(10)), "a new tap goes out")
    }

    func testACodedCommandThatTimesOutShowsTheText() throws {
        var h = world()
        let first = try XCTUnwrap(h.send(alarm.id, EntityControl.disarm, at: t0))
        XCTAssertNil(h.needs(first, .code, prompt: "Enter the code to disarm House alarm.", at: at(0.1)))
        let resend = try XCTUnwrap(h.confirm(try XCTUnwrap(h.queue.prompt).id, code: "0000", at: at(1)))
        XCTAssertEqual(h.answer(timedOut(resend), at: at(9)), EntityNotice(entity: alarm.id, text: noAnswerText))
        XCTAssertFalse(h.queue.isBusy(alarm.id))
        XCTAssertNil(h.queue.prompt)
        XCTAssertEqual(h.store.shown(alarm.id)?.state, "armed_away")
    }

    func testEveryDomainGetsTheTextAndOptimisticStateIsDropped() throws {
        var h = world()
        let on = try XCTUnwrap(h.send(lamp.id, EntityCommand(action: "turn_on"), at: t0))
        XCTAssertEqual(h.store.shown(lamp.id)?.state, "on")
        XCTAssertEqual(h.answer(timedOut(on), at: at(0.5)), EntityNotice(entity: lamp.id, text: noAnswerText))
        XCTAssertEqual(h.store.shown(lamp.id)?.state, "off")

        let run = try XCTUnwrap(h.send(scene.id, EntityControl.run, at: t0))
        XCTAssertEqual(h.answer(timedOut(run), at: at(0.5)), EntityNotice(entity: scene.id, text: noAnswerText))
        XCTAssertFalse(h.queue.isBusy(scene.id))
    }
}
