import XCTest
@testable import AegisCore

// The command state machine between a tap and the gateway's answer
// (EntityCommandQueue), and the store rules it relies on: no guess before
// a confirmation, per-attribute confirmation tolerance, no-op commands.

private let t0 = Date(timeIntervalSince1970: 2_000_000)

private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

final class EntityQueueTests: XCTestCase {
    private let lock = EntityState(
        id: "lock.front_door", name: "Front door", state: "locked", capabilities: ["lock"], controllable: true, tier: .confirm)
    private let alarm = EntityState(
        id: "alarm_control_panel.house", name: "House alarm", state: "disarmed", capabilities: ["arm"], controllable: true,
        tier: .confirm)
    private let door = EntityState(
        id: "cover.garage_door", name: "Garage door", state: "closed", attributes: ["position": .number(0)],
        capabilities: ["position", "stop"], controllable: true, tier: .confirm)
    private let lamp = EntityState(id: "switch.desk_lamp", name: "Desk lamp", state: "off", capabilities: ["on_off"], controllable: true)
    private let ceiling = EntityState(
        id: "light.kitchen_ceiling", name: "Kitchen ceiling", state: "on", attributes: ["brightness": .number(62)],
        capabilities: ["on_off", "brightness"], controllable: true)

    private func world() -> (EntityQueueTests.Harness) {
        Harness(store: EntityStore(states: [lock, alarm, door, lamp, ceiling]))
    }

    /// The queue and the store, as AppModel holds them.
    struct Harness {
        var store: EntityStore
        var queue = EntityCommandQueue()
        var counter = 0

        mutating func send(_ entity: String, _ command: EntityCommand, at now: Date) -> EntityOutgoing? {
            counter += 1
            return queue.send(entity: entity, command: command, requestID: "ec_\(counter)", now: now, store: &store)
        }

        mutating func confirm(_ id: String, code: String? = nil, at now: Date) -> EntityOutgoing? {
            counter += 1
            return queue.confirm(id: id, code: code, requestID: "ec_\(counter)", now: now, store: &store)
        }

        mutating func answer(_ result: EntityResultIn, at now: Date) -> EntityNotice? {
            queue.result(result, now: now, store: &store)
        }

        mutating func needs(_ out: EntityOutgoing?, _ kind: EntityNeeds = .confirm, prompt: String, at now: Date) -> EntityNotice? {
            guard let out else { return EntityNotice(entity: "-", text: "nothing was sent") }
            return answer(EntityResultIn(
                requestID: out.requestID, entity: out.entity, ok: false, needs: kind, prompt: prompt,
                confirmToken: "ct_\(out.requestID)"), at: now)
        }
    }

    // MARK: 1. One prompt, bound to its id

    func testASecondConfirmationWhileOneIsOpenFailsAndIsNotQueued() throws {
        var h = world()
        let unlock = h.send(lock.id, EntityCommand(action: "unlock"), at: t0)
        XCTAssertNil(h.needs(unlock, prompt: "Unlock Front door?", at: at(0.1)))
        let first = try XCTUnwrap(h.queue.prompt)
        XCTAssertEqual(first.text, "Unlock Front door?")

        let openDoor = h.send(door.id, EntityCommand(action: "open"), at: at(0.2))
        XCTAssertNotNil(openDoor)
        XCTAssertEqual(h.needs(openDoor, prompt: "Open Garage door?", at: at(0.3)),
                       EntityNotice(entity: door.id, text: "Another confirmation is open"))
        XCTAssertEqual(h.queue.prompt, first, "the open card is never replaced")
        XCTAssertFalse(h.queue.isBusy(door.id), "the newer request is dropped, not kept for later")

        // Closing the first one does not bring the second back.
        XCTAssertTrue(h.queue.cancel(id: first.id, now: at(1)))
        XCTAssertNil(h.queue.prompt)
    }

    func testConfirmAndCancelOnlyAnswerTheirOwnPromptAndNotTooSoon() throws {
        var h = world()
        let lockIt = h.send(lock.id, EntityCommand(action: "unlock"), at: t0)
        _ = h.needs(lockIt, prompt: "Unlock Front door?", at: at(1))
        let prompt = try XCTUnwrap(h.queue.prompt)

        XCTAssertNil(h.confirm("ec_stale", at: at(2)), "a stale prompt id confirms nothing")
        XCTAssertFalse(h.queue.cancel(id: "ec_stale", now: at(2)))
        XCTAssertNotNil(h.queue.prompt)

        XCTAssertNil(h.confirm(prompt.id, at: at(1.3)), "ignored in the first 400 ms")
        XCTAssertFalse(h.queue.cancel(id: prompt.id, now: at(1.3)))

        let resend = try XCTUnwrap(h.confirm(prompt.id, at: at(1.5)))
        XCTAssertEqual(resend.command, EntityCommand(action: "unlock"), "the same command")
        XCTAssertEqual(resend.entity, lock.id)
        XCTAssertEqual(resend.confirmToken, "ct_\(prompt.id)")
        XCTAssertNil(resend.code)
        XCTAssertNotEqual(resend.requestID, prompt.id, "a new request id")
        XCTAssertNil(h.queue.prompt)
        XCTAssertNil(h.confirm(prompt.id, at: at(2)), "a prompt is answered once")
    }

    func testTheCodeIsNeverHeldByTheQueue() throws {
        var h = world()
        var armed = alarm
        armed.state = "armed_away"
        h.store.apply(EntityStateIn(snapshot: false, entities: [armed]))
        let disarm = h.send(alarm.id, EntityControl.disarm, at: t0)
        _ = h.needs(disarm, .code, prompt: "Enter the code to disarm House alarm.", at: at(0.1))
        let prompt = try XCTUnwrap(h.queue.prompt)
        XCTAssertNil(h.confirm(prompt.id, code: "", at: at(1)), "an empty code sends nothing")
        XCTAssertNotNil(h.queue.prompt, "and leaves the card open")

        let out = try XCTUnwrap(h.confirm(prompt.id, code: "4321", at: at(1.1)))
        XCTAssertEqual(out.code, "4321")
        XCTAssertFalse(String(reflecting: h.queue).contains("4321"))
        XCTAssertFalse(String(reflecting: h.store).contains("4321"))
        XCTAssertFalse(String(describing: out).contains("4321"))
    }

    func testAnExpiredTokenAsksOnceMoreThenGivesUp() throws {
        var h = world()
        var out = h.send(door.id, EntityCommand(action: "open"), at: t0)
        _ = h.needs(out, prompt: "Open Garage door?", at: at(0.1))
        out = h.confirm(try XCTUnwrap(h.queue.prompt).id, at: at(1))
        XCTAssertNil(h.needs(out, prompt: "Open Garage door?", at: at(1.1)))
        out = h.confirm(try XCTUnwrap(h.queue.prompt).id, at: at(2))
        XCTAssertEqual(h.needs(out, prompt: "Open Garage door?", at: at(2.1)),
                       EntityNotice(entity: door.id, text: "Not confirmed in time"))
        XCTAssertNil(h.queue.prompt)
        XCTAssertTrue(h.queue.isIdle)
    }

    // MARK: 2. Gates on every first send; chips from the reported state

    func testDoubleTapsOnSecurityChipsSendOneCommand() {
        var h = world()
        let lockChip = EntityControl.lockCommand(lock)
        XCTAssertNotNil(h.send(lock.id, lockChip, at: t0))
        XCTAssertNil(h.send(lock.id, lockChip, at: at(0.1)), "tap gate")
        XCTAssertNil(h.send(lock.id, lockChip, at: at(0.5)),
                     "still in flight: a lock takes one command at a time")

        XCTAssertNotNil(h.send(alarm.id, EntityControl.arm("away"), at: t0))
        XCTAssertNil(h.send(alarm.id, EntityControl.arm("away"), at: at(0.1)))
        XCTAssertNil(h.send(alarm.id, EntityControl.disarm, at: at(1)))

        XCTAssertNotNil(h.send(door.id, EntityCommand(action: "open"), at: t0))
        XCTAssertNil(h.send(door.id, EntityCommand(action: "close"), at: at(0.1)))
        XCTAssertNil(h.send(door.id, EntityCommand(action: "close"), at: at(1)))

        // Any entity: the gate also holds a light's double tap.
        XCTAssertNotNil(h.send(lamp.id, EntityCommand(action: "turn_on"), at: t0))
        XCTAssertNil(h.send(lamp.id, EntityCommand(action: "turn_off"), at: at(0.2)))
        XCTAssertNotNil(h.send(lamp.id, EntityCommand(action: "turn_off"), at: at(0.4)), "lights are not held while in flight")
    }

    func testSecurityChipsAreWorkedOutFromTheReportedState() throws {
        var h = world()
        let first = h.send(lock.id, EntityControl.lockCommand(lock), at: t0)
        XCTAssertEqual(first?.command.action, "unlock")
        _ = h.needs(first, prompt: "Unlock Front door?", at: at(0.1))
        let resend = h.confirm(try XCTUnwrap(h.queue.prompt).id, at: at(1))
        XCTAssertEqual(h.store.shown(lock.id)?.state, "unlocking", "shown once confirmed")
        XCTAssertEqual(EntityControl.lockCommand(try XCTUnwrap(h.store.shown(lock.id))).action, "lock",
                       "computed from the guess, the chip would flip under the finger")
        XCTAssertEqual(EntityControl.lockCommand(try XCTUnwrap(h.store.states[lock.id])).action, "unlock",
                       "from the reported state it does not")
        XCTAssertTrue(h.queue.isBusy(lock.id))
        XCTAssertNil(h.answer(EntityResultIn(requestID: try XCTUnwrap(resend).requestID, entity: lock.id, ok: true), at: at(1.2)))
        XCTAssertFalse(h.queue.isBusy(lock.id))
    }

    // MARK: 3. Nothing shown before a confirmation

    func testNoGuessBeforeAConfirmation() throws {
        var h = world()
        let unlock = h.send(lock.id, EntityCommand(action: "unlock"), at: t0)
        XCTAssertNotNil(unlock)
        XCTAssertFalse(h.store.isPending(lock.id))
        XCTAssertEqual(h.store.shown(lock.id)?.state, "locked")

        var armed = alarm
        armed.state = "armed_home"
        h.store.apply(EntityStateIn(snapshot: false, entities: [armed]))
        _ = h.send(alarm.id, EntityControl.disarm, at: t0)
        XCTAssertEqual(h.store.shown(alarm.id)?.state, "armed_home", "never shows disarmed before the code")

        // Guarded actions on a direct-tier entity are not guessed either.
        var directLock = lock
        directLock.id = "lock.shed"
        directLock.tier = .direct
        h.store.apply(EntityStateIn(snapshot: false, entities: [directLock]))
        _ = h.send("lock.shed", EntityCommand(action: "unlock"), at: t0)
        XCTAssertFalse(h.store.isPending("lock.shed"))

        // A switch on an unknown tier is not guessed; a direct one is.
        var odd = lamp
        odd.id = "switch.odd"
        odd.tier = nil
        h.store.apply(EntityStateIn(snapshot: false, entities: [odd]))
        _ = h.send("switch.odd", EntityCommand(action: "turn_on"), at: t0)
        XCTAssertFalse(h.store.isPending("switch.odd"))
        _ = h.send(lamp.id, EntityCommand(action: "turn_on"), at: t0)
        XCTAssertTrue(h.store.isPending(lamp.id))

        // After the confirmation it is.
        _ = h.needs(unlock, prompt: "Unlock Front door?", at: at(0.1))
        _ = h.confirm(try XCTUnwrap(h.queue.prompt).id, at: at(1))
        XCTAssertTrue(h.store.isPending(lock.id))
    }

    // MARK: 8. A prompt whose device goes away

    func testAPromptClosesWhenItsDeviceGoesAway() throws {
        var h = world()
        let unlock = h.send(lock.id, EntityCommand(action: "unlock"), at: t0)
        _ = h.needs(unlock, prompt: "Unlock Front door?", at: at(0.1))
        XCTAssertEqual(h.queue.entitiesChanged(store: h.store), [], "nothing changed for it")
        XCTAssertNotNil(h.queue.prompt)

        var offline = lock
        offline.available = false
        h.store.apply(EntityStateIn(snapshot: false, entities: [offline]))
        XCTAssertEqual(h.queue.entitiesChanged(store: h.store), [EntityNotice(entity: lock.id, text: "No longer available")])
        XCTAssertNil(h.queue.prompt)

        var g = world()
        let openDoor = g.send(door.id, EntityCommand(action: "open"), at: t0)
        _ = g.needs(openDoor, prompt: "Open Garage door?", at: at(0.1))
        let id = try XCTUnwrap(g.queue.prompt).id
        g.store.apply(EntityStateIn(snapshot: true, entities: [lamp]))
        XCTAssertEqual(g.queue.entitiesChanged(store: g.store).first?.entity, door.id)
        XCTAssertNil(g.confirm(id, at: at(2)), "nothing is sent")
    }

    // MARK: Results, offline, timing

    func testUnknownAndStaleResultsAreIgnored() {
        var h = world()
        XCTAssertNil(h.answer(EntityResultIn(requestID: "ec_nobody", entity: lock.id, ok: false, needs: .confirm,
                                             prompt: "Unlock Front door?", confirmToken: "ct_x"), at: t0))
        XCTAssertNil(h.queue.prompt, "a result for no request of ours opens nothing")
        let out = h.send(lamp.id, EntityCommand(action: "turn_on"), at: t0)
        XCTAssertNil(h.answer(EntityResultIn(requestID: out!.requestID, entity: lamp.id, ok: true), at: at(0.1)))
        XCTAssertNil(h.answer(EntityResultIn(requestID: out!.requestID, entity: lamp.id, ok: false, code: "failed"), at: at(0.2)),
                     "a second answer to the same request is ignored")
        XCTAssertTrue(h.store.isPending(lamp.id), "and does not revert the guess")
    }

    func testFailureRevertsAndNotifies() {
        var h = world()
        let out = h.send(lamp.id, EntityCommand(action: "turn_on"), at: t0)
        XCTAssertEqual(h.store.shown(lamp.id)?.state, "on")
        XCTAssertEqual(h.answer(EntityResultIn(requestID: out!.requestID, entity: lamp.id, ok: false, code: "unavailable"), at: at(0.1)),
                       EntityNotice(entity: lamp.id, text: "Device offline"))
        XCTAssertEqual(h.store.shown(lamp.id)?.state, "off")
    }

    func testOfflineDropsEverything() {
        var h = world()
        _ = h.send(lamp.id, EntityCommand(action: "turn_on"), at: t0)
        let unlock = h.send(lock.id, EntityCommand(action: "unlock"), at: t0)
        _ = h.needs(unlock, prompt: "Unlock Front door?", at: at(0.1))
        h.queue.offline(store: &h.store)
        XCTAssertTrue(h.queue.isIdle)
        XCTAssertTrue(h.store.predictions.isEmpty)
        XCTAssertEqual(h.store.states[lamp.id]?.available, false)
        XCTAssertNil(h.send(lamp.id, EntityCommand(action: "turn_on"), at: at(5)), "nothing goes to an unavailable device")
    }

    func testExpiryNotifiesOnlyForAChangeThatNeverCame() {
        var h = world()
        _ = h.send(lamp.id, EntityCommand(action: "turn_on"), at: t0)
        XCTAssertEqual(h.queue.expire(now: at(1), store: &h.store), [])
        XCTAssertEqual(h.queue.expire(now: at(3), store: &h.store), [EntityNotice(entity: lamp.id, text: "No response from the device")])
        XCTAssertEqual(h.store.shown(lamp.id)?.state, "off")
        XCTAssertFalse(h.queue.isIdle, "the request still waits for its answer")
        XCTAssertEqual(h.queue.expire(now: at(31), store: &h.store), [])
        XCTAssertTrue(h.queue.isIdle, "an answer that never came is forgotten")
    }

    func testAGuardedDeviceWithNoAnswerIsLetGoAfterTenSeconds() {
        var h = world()
        let out = h.send(lock.id, EntityCommand(action: "unlock"), at: t0)
        let lamp1 = h.send(lamp.id, EntityCommand(action: "turn_on"), at: t0)
        XCTAssertTrue(h.queue.isBusy(lock.id))
        XCTAssertFalse(h.queue.expire(now: at(9.9), store: &h.store).contains { $0.entity == lock.id })
        XCTAssertTrue(h.queue.isBusy(lock.id), "held while it may still be answered")

        let notices = h.queue.expire(now: at(10), store: &h.store)
        XCTAssertTrue(notices.contains(EntityNotice(entity: lock.id, text: "No answer from the gateway")))
        XCTAssertFalse(h.queue.isBusy(lock.id), "its buttons work again")
        XCTAssertNotNil(h.send(lock.id, EntityCommand(action: "unlock"), at: at(10.1)))
        XCTAssertTrue(h.queue.isBusy(lamp.id), "other devices keep the 30 s limit")

        // The late answer to the forgotten request is unknown now.
        XCTAssertNil(h.answer(EntityResultIn(requestID: out!.requestID, entity: lock.id, ok: false, needs: .confirm,
                                             prompt: "Unlock Front door?", confirmToken: "ct_late"), at: at(11)))
        XCTAssertNil(h.queue.prompt)
        XCTAssertNotNil(lamp1)
    }

    // MARK: Slider releases are not lost to the gate

    func testAQuickSecondSliderReleaseIsSentAfterTheGate() {
        var h = world()
        let first = h.send(ceiling.id, EntityControl.setLevel(.brightness, to: 30), at: t0)
        XCTAssertNotNil(first)
        XCTAssertNil(h.queue.send(entity: ceiling.id, command: EntityControl.setLevel(.brightness, to: 40), requestID: "ec_b",
                                  now: at(0.1), store: &h.store, coalesce: true), "too soon: kept, not sent")
        XCTAssertNil(h.queue.send(entity: ceiling.id, command: EntityControl.setLevel(.brightness, to: 45), requestID: "ec_c",
                                  now: at(0.2), store: &h.store, coalesce: true), "replaces the one waiting")
        XCTAssertFalse(h.queue.isIdle)

        var ids = 0
        func makeID() -> String { ids += 1; return "ec_flush\(ids)" }
        XCTAssertEqual(h.queue.flush(now: at(0.25), makeID: makeID, store: &h.store).sent, [])
        let sent = h.queue.flush(now: at(0.35), makeID: makeID, store: &h.store).sent
        XCTAssertEqual(sent.map(\.command), [EntityControl.setLevel(.brightness, to: 45)], "the last value, once")
        XCTAssertEqual(h.store.shown(ceiling.id)?.brightness, 45)
        XCTAssertEqual(h.queue.flush(now: at(1), makeID: makeID, store: &h.store).sent, [])

        // Without coalescing (a switch) the repeat is dropped, as before.
        XCTAssertNil(h.queue.send(entity: ceiling.id, command: EntityCommand(action: "turn_off"), requestID: "ec_d",
                                  now: at(0.5), store: &h.store))
        XCTAssertEqual(h.queue.flush(now: at(2), makeID: makeID, store: &h.store).sent, [])

        // A waiting value does not outlive the connection.
        _ = h.queue.send(entity: ceiling.id, command: EntityControl.setLevel(.brightness, to: 10), requestID: "ec_e",
                         now: at(2.05), store: &h.store, coalesce: true)
        _ = h.queue.send(entity: ceiling.id, command: EntityControl.setLevel(.brightness, to: 20), requestID: "ec_f",
                         now: at(2.1), store: &h.store, coalesce: true)
        h.queue.offline(store: &h.store)
        XCTAssertEqual(h.queue.flush(now: at(3), makeID: makeID, store: &h.store), EntityFlush())
    }

    // MARK: 5. No-op commands

    func testANoOpCommandIsNotGuessedAndEndsQuietly() {
        var h = world()
        // Brightness already 62: asking for 62 changes nothing.
        let same = h.send(ceiling.id, EntityControl.setLevel(.brightness, to: 62), at: t0)
        XCTAssertNotNil(same, "still sent: the gateway decides")
        XCTAssertFalse(h.store.isPending(ceiling.id))
        XCTAssertNil(h.answer(EntityResultIn(requestID: same!.requestID, entity: ceiling.id, ok: true), at: at(0.1)))
        XCTAssertEqual(h.queue.expire(now: at(4), store: &h.store), [])
    }

    func testSuccessDropsAGuessTheReportAlreadySatisfies() {
        var store = EntityStore(states: [lamp])
        store.applyOptimistic(requestID: "ec_1", entity: lamp.id, action: "turn_on", value: nil, now: t0)
        var on = lamp
        on.state = "on"
        store.apply(EntityStateIn(snapshot: false, entities: [on]))
        XCTAssertFalse(store.isPending(lamp.id))
        store.applyOptimistic(requestID: "ec_2", entity: lamp.id, action: "turn_off", value: nil, now: t0)
        store.applyOptimistic(requestID: "ec_3", entity: lamp.id, action: "turn_on", value: nil, now: t0)
        store.resolve(requestID: "ec_3", ok: true)
        XCTAssertEqual(store.predictions.map(\.requestID), ["ec_2"], "ec_3 asked for what is reported: dropped on success")
        XCTAssertEqual(store.expire(now: at(4)), [lamp.id], "ec_2 is an expected change that never came")
    }

    // MARK: 4. Tolerance per attribute

    func testConfirmationTolerancePerAttribute() {
        func guess(_ key: String, _ value: Double, state: String? = nil) -> EntityPrediction {
            EntityPrediction(requestID: "r", entityID: "x.y", state: state, attributes: [key: .number(value)], accepts: nil, at: t0)
        }
        func report(_ key: String, _ value: Double, unit: String? = nil) -> EntityState {
            var attributes: [String: JSONValue] = [key: .number(value)]
            if let unit { attributes["unit"] = .string(unit) }
            return EntityState(id: "x.y", state: "on", attributes: attributes)
        }
        for key in ["brightness", "percentage", "position"] {
            XCTAssertTrue(guess(key, 40).isConfirmed(by: report(key, 41)), key)
            XCTAssertFalse(guess(key, 40).isConfirmed(by: report(key, 41.5)), key)
        }
        for key in ["target_temperature", "target_low", "target_high"] {
            XCTAssertTrue(guess(key, 21.5).isConfirmed(by: report(key, 21.3, unit: "°C")), key)
            XCTAssertFalse(guess(key, 21.5).isConfirmed(by: report(key, 21, unit: "°C")), "\(key): a stale target is not a confirmation")
            XCTAssertTrue(guess(key, 70).isConfirmed(by: report(key, 70.5, unit: "°F")), key)
            XCTAssertFalse(guess(key, 70).isConfirmed(by: report(key, 71, unit: "°F")), key)
        }
        XCTAssertTrue(guess("color_temp_k", 3000).isConfirmed(by: report("color_temp_k", 3049)))
        XCTAssertFalse(guess("color_temp_k", 3000).isConfirmed(by: report("color_temp_k", 3100)))
        XCTAssertFalse(guess("humidity", 40).isConfirmed(by: report("humidity", 40.5)), "anything else is exact")
    }

    // MARK: 6. Down to zero

    func testDraggingToZeroPredictsOffWithoutALevel() throws {
        let guess = try XCTUnwrap(EntityControl.predict(ceiling, action: "set", value: ["brightness": .number(0)]))
        XCTAssertEqual(guess.state, "off")
        XCTAssertNil(guess.attributes["brightness"])
        let fan = EntityState(id: "fan.attic", state: "on", attributes: ["percentage": .number(40)], controllable: true)
        XCTAssertNil(EntityControl.predict(fan, action: "set", value: ["percentage": .number(0)])?.attributes["percentage"])

        var store = EntityStore(states: [ceiling])
        store.applyOptimistic(requestID: "ec_1", entity: ceiling.id, action: "set", value: ["brightness": .number(0)], now: t0)
        XCTAssertEqual(store.shown(ceiling.id)?.state, "off")
        // The gateway reports an off light with no brightness at all.
        store.apply(EntityStateIn(snapshot: false, entities: [EntityState(id: ceiling.id, state: "off", controllable: true)]))
        XCTAssertFalse(store.isPending(ceiling.id))

        // An off report confirms a turn_on guess's level only through the
        // state, which does not match.
        let on = EntityPrediction(requestID: "r", entityID: ceiling.id, state: "on", attributes: ["brightness": .number(40)],
                                  accepts: ["on"], at: t0)
        XCTAssertFalse(on.isConfirmed(by: EntityState(id: ceiling.id, state: "off")))
    }
}

final class SceneContainsTests: XCTestCase {
    func testFindsAnEntityAnywhereInASubtree() throws {
        let raw = #"{"type":"panel","href":"https://example.com","children":[{"type":"stack","children":[{"type":"entity","entity":"switch.desk_lamp"}]}]}"#
        let node = try XCTUnwrap(SceneNode(try JSONDecoder().decode(JSONValue.self, from: Data(raw.utf8))))
        XCTAssertTrue(node.contains(type: "entity"))
        XCTAssertFalse(try XCTUnwrap(node.children.first).contains(type: "chart"))
        let plain = try XCTUnwrap(SceneNode(try JSONDecoder().decode(JSONValue.self, from: Data(#"{"type":"text","value":"entity"}"#.utf8))))
        XCTAssertFalse(plain.contains(type: "entity"), "a string value is not a node")
        let templated = #"{"type":"template","fill":{"main":[{"type":"entity","entity":"light.hall"}]}}"#
        XCTAssertTrue(try XCTUnwrap(SceneNode(try JSONDecoder().decode(JSONValue.self, from: Data(templated.utf8)))).contains(type: "entity"))
    }
}
