import XCTest
@testable import AegisCore

// Values the queue holds back and sends later (slider releases, thermostat
// targets, cover positions), what clears them, and the prompt's lifetime.

private let t0 = Date(timeIntervalSince1970: 4_000_000)

private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

final class EntityHeldTests: XCTestCase {
    private let ceiling = EntityState(
        id: "light.kitchen_ceiling", name: "Kitchen ceiling", state: "on", attributes: ["brightness": .number(62)],
        capabilities: ["on_off", "brightness"], controllable: true)
    private let hallway = EntityState(
        id: "climate.hallway", name: "Hallway", state: "heat",
        attributes: ["target_temperature": .number(21), "unit": .string("°C")],
        capabilities: ["target_temperature", "hvac_mode"], controllable: true)
    private let door = EntityState(
        id: "cover.garage_door", name: "Garage door", state: "open", attributes: ["position": .number(100)],
        capabilities: ["position", "stop"], controllable: true, tier: .direct)
    private let lock = EntityState(
        id: "lock.front_door", name: "Front door", state: "locked", capabilities: ["lock"], controllable: true, tier: .confirm)

    private var ids = 0
    private func makeID() -> String {
        ids += 1
        return "ec_h\(ids)"
    }

    private func submit(
        _ queue: inout EntityCommandQueue, _ store: inout EntityStore, _ entity: String, _ command: EntityCommand,
        at now: Date, coalesce: Bool = false
    ) -> EntitySendOutcome {
        queue.submit(entity: entity, command: command, requestID: makeID(), now: now, store: &store, coalesce: coalesce)
    }

    private func target(_ value: Double) -> EntityCommand {
        EntityCommand(action: "set", value: ["target_temperature": .number(value)])
    }

    // MARK: N2. A later command wins over a held value

    func testAHeldSliderValueDoesNotOutliveALaterCommand() {
        var store = EntityStore(states: [ceiling])
        var queue = EntityCommandQueue()
        guard case .sent = submit(&queue, &store, ceiling.id, EntityControl.setLevel(.brightness, to: 60), at: t0, coalesce: true)
        else { return XCTFail("the first release goes out") }
        XCTAssertEqual(submit(&queue, &store, ceiling.id, EntityControl.setLevel(.brightness, to: 30), at: at(0.1), coalesce: true), .held)
        guard case .sent(let off) = submit(&queue, &store, ceiling.id, EntityCommand(action: "turn_off"), at: at(0.3))
        else { return XCTFail("the switch goes out once the gate opens") }
        XCTAssertEqual(off.command.action, "turn_off")
        XCTAssertEqual(queue.flush(now: at(0.6), makeID: makeID, store: &store), EntityFlush(), "nothing further is sent")
        XCTAssertEqual(queue.flush(now: at(5), makeID: makeID, store: &store), EntityFlush())
    }

    func testARefusedTapDoesNotClearAHeldValue() {
        var store = EntityStore(states: [ceiling])
        var queue = EntityCommandQueue()
        _ = submit(&queue, &store, ceiling.id, EntityControl.setLevel(.brightness, to: 60), at: t0, coalesce: true)
        XCTAssertEqual(submit(&queue, &store, ceiling.id, EntityControl.setLevel(.brightness, to: 30), at: at(0.1), coalesce: true), .held)
        XCTAssertEqual(submit(&queue, &store, ceiling.id, EntityCommand(action: "turn_off"), at: at(0.2)), .refused(.gated))
        XCTAssertEqual(queue.flush(now: at(0.35), makeID: makeID, store: &store).sent.map(\.command),
                       [EntityControl.setLevel(.brightness, to: 30)])
    }

    // MARK: N1. Thermostat targets are held, not lost

    func testATargetDueInsideTheGateIsHeldAndSent() {
        var store = EntityStore(states: [hallway])
        var queue = EntityCommandQueue()
        guard case .sent = submit(&queue, &store, hallway.id, EntityControl.setHVACMode("cool"), at: t0)
        else { return XCTFail("the mode goes out") }
        XCTAssertEqual(submit(&queue, &store, hallway.id, target(21.5), at: at(0.1), coalesce: true), .held)
        XCTAssertEqual(queue.flush(now: at(0.2), makeID: makeID, store: &store), EntityFlush())
        XCTAssertEqual(queue.flush(now: at(0.35), makeID: makeID, store: &store).sent.map(\.command), [target(21.5)])
    }

    func testATargetThatCannotGoSaysWhy() throws {
        var confirmTier = hallway
        confirmTier.tier = .confirm
        var store = EntityStore(states: [confirmTier])
        var queue = EntityCommandQueue()
        guard case .sent(let mode) = submit(&queue, &store, hallway.id, EntityControl.setHVACMode("cool"), at: t0)
        else { return XCTFail("the mode goes out") }
        XCTAssertNil(queue.result(EntityResultIn(
            requestID: mode.requestID, entity: hallway.id, ok: false, needs: .confirm, prompt: "Cool Hallway?",
            confirmToken: "ct_1"), now: at(0.1), store: &store))
        XCTAssertTrue(queue.isBusy(hallway.id))
        let refused = submit(&queue, &store, hallway.id, target(22), at: at(1), coalesce: true)
        XCTAssertEqual(refused, .refused(.promptOpen))
        XCTAssertEqual(EntityRefusal.promptOpen.notice, "Not sent: a confirmation is open")

        var offline = confirmTier
        offline.available = false
        store.apply(EntityStateIn(snapshot: false, entities: [offline]))
        XCTAssertEqual(submit(&queue, &store, hallway.id, target(22), at: at(2), coalesce: true), .refused(.unavailable))
        XCTAssertEqual(EntityRefusal.unavailable.notice, "Not sent: device unavailable")
    }

    func testAHeldValueForADeviceThatGoesAwayIsDroppedWithANotice() {
        var store = EntityStore(states: [hallway])
        var queue = EntityCommandQueue()
        _ = submit(&queue, &store, hallway.id, EntityControl.setHVACMode("cool"), at: t0)
        XCTAssertEqual(submit(&queue, &store, hallway.id, target(21.5), at: at(0.1), coalesce: true), .held)
        store.apply(EntityStateIn(snapshot: true, entities: [ceiling]))
        XCTAssertEqual(queue.entitiesChanged(store: store), [EntityNotice(entity: hallway.id, text: "Not sent: device unavailable")])
        XCTAssertEqual(queue.flush(now: at(1), makeID: makeID, store: &store), EntityFlush())
    }

    // MARK: N5. A cover position waits for the cover

    func testASecondCoverPositionIsHeldUntilTheCoverIsFree() {
        var store = EntityStore(states: [door])
        var queue = EntityCommandQueue()
        guard case .sent(let first) = submit(&queue, &store, door.id, EntityControl.setLevel(.position, to: 40), at: t0, coalesce: true)
        else { return XCTFail("the first position goes out") }
        XCTAssertEqual(submit(&queue, &store, door.id, EntityControl.setLevel(.position, to: 60), at: at(0.5), coalesce: true), .held)
        XCTAssertEqual(submit(&queue, &store, door.id, EntityControl.setLevel(.position, to: 70), at: at(0.6), coalesce: true), .held,
                       "the newest replaces it")
        XCTAssertEqual(submit(&queue, &store, door.id, EntityCommand(action: "close"), at: at(0.7)), .refused(.busy),
                       "a button repeat is still dropped, and does not clear the held value")
        XCTAssertEqual(queue.flush(now: at(1), makeID: makeID, store: &store), EntityFlush(), "busy: still held")

        XCTAssertNil(queue.result(EntityResultIn(requestID: first.requestID, entity: door.id, ok: true), now: at(1.5), store: &store))
        let flushed = queue.flush(now: at(1.6), makeID: makeID, store: &store)
        XCTAssertEqual(flushed.sent.map(\.command), [EntityControl.setLevel(.position, to: 70)])
        XCTAssertEqual(queue.flush(now: at(3), makeID: makeID, store: &store), EntityFlush())
    }

    func testAHeldCoverPositionIsDroppedWhenTheEarlierCommandFails() {
        var store = EntityStore(states: [door])
        var queue = EntityCommandQueue()
        guard case .sent(let first) = submit(&queue, &store, door.id, EntityControl.setLevel(.position, to: 40), at: t0, coalesce: true)
        else { return XCTFail("sent") }
        XCTAssertEqual(submit(&queue, &store, door.id, EntityControl.setLevel(.position, to: 70), at: at(0.5), coalesce: true), .held)
        let notice = queue.result(EntityResultIn(requestID: first.requestID, entity: door.id, ok: false, code: "unavailable"),
                                  now: at(1), store: &store)
        XCTAssertEqual(notice, EntityNotice(entity: door.id, text: "Device offline"), "the failure's own words stay on the row")
        XCTAssertEqual(queue.flush(now: at(1.1), makeID: makeID, store: &store), EntityFlush(), "nothing goes out after a failure")
        XCTAssertTrue(queue.isIdle)
    }

    func testAHeldCoverPositionIsDroppedWhenTheEarlierCommandIsUnanswered() {
        var store = EntityStore(states: [door])
        var queue = EntityCommandQueue()
        _ = submit(&queue, &store, door.id, EntityControl.setLevel(.position, to: 40), at: t0, coalesce: true)
        _ = submit(&queue, &store, door.id, EntityControl.setLevel(.position, to: 70), at: at(0.5), coalesce: true)
        XCTAssertEqual(queue.flush(now: at(9), makeID: makeID, store: &store), EntityFlush())
        let notices = queue.expire(now: at(10), store: &store)
        XCTAssertEqual(notices.filter { $0.entity == door.id }, [EntityNotice(entity: door.id, text: "No answer from the gateway")])
        XCTAssertEqual(queue.flush(now: at(10.1), makeID: makeID, store: &store), EntityFlush(), "not sent ten seconds late")
        XCTAssertTrue(queue.isIdle)
    }

    func testAHeldCoverPositionIsClearedByOfflineAndCancel() throws {
        var store = EntityStore(states: [door])
        var queue = EntityCommandQueue()
        _ = submit(&queue, &store, door.id, EntityControl.setLevel(.position, to: 40), at: t0, coalesce: true)
        _ = submit(&queue, &store, door.id, EntityControl.setLevel(.position, to: 70), at: at(0.5), coalesce: true)
        queue.offline(store: &store)
        XCTAssertTrue(queue.isIdle)

        // A confirm-tier cover: the card's Cancel drops a value held for it.
        var guarded = door
        guarded.tier = .confirm
        var store2 = EntityStore(states: [guarded])
        var queue2 = EntityCommandQueue()
        guard case .sent(let first) = submit(&queue2, &store2, door.id, EntityControl.setLevel(.position, to: 40), at: t0, coalesce: true)
        else { return XCTFail("sent") }
        XCTAssertEqual(submit(&queue2, &store2, door.id, EntityControl.setLevel(.position, to: 70), at: at(0.5), coalesce: true), .held)
        _ = queue2.result(EntityResultIn(requestID: first.requestID, entity: door.id, ok: false, needs: .confirm,
                                         prompt: "Move Garage door?", confirmToken: "ct_1"), now: at(1), store: &store2)
        let prompt = try XCTUnwrap(queue2.prompt)
        XCTAssertTrue(queue2.cancel(id: prompt.id, now: at(2)))
        XCTAssertEqual(queue2.flush(now: at(3), makeID: makeID, store: &store2), EntityFlush(), "cancel means do not move it")
        XCTAssertTrue(queue2.isIdle)
    }

    // MARK: N3. An open prompt expires

    func testAnOpenPromptClosesAfterSixtySeconds() throws {
        var store = EntityStore(states: [lock])
        var queue = EntityCommandQueue()
        guard case .sent(let unlock) = submit(&queue, &store, lock.id, EntityCommand(action: "unlock"), at: t0)
        else { return XCTFail("sent") }
        _ = queue.result(EntityResultIn(requestID: unlock.requestID, entity: lock.id, ok: false, needs: .confirm,
                                        prompt: "Unlock Front door?", confirmToken: "ct_1"), now: at(1), store: &store)
        let prompt = try XCTUnwrap(queue.prompt)
        XCTAssertEqual(queue.expire(now: at(60.5), store: &store), [], "59.5 s: still open")
        XCTAssertNotNil(queue.prompt)
        XCTAssertEqual(queue.expire(now: at(61), store: &store), [EntityNotice(entity: lock.id, text: "Confirmation timed out")])
        XCTAssertNil(queue.prompt)
        XCTAssertTrue(queue.isIdle, "nothing keeps the ticker alive")
        XCTAssertNil(queue.confirm(id: prompt.id, code: nil, requestID: makeID(), now: at(62), store: &store), "nothing is sent")
    }
}
