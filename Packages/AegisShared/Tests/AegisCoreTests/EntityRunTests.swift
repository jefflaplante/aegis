import XCTest
@testable import AegisCore

// Scenes and scripts (contract v1.5): decoding, which control is drawn,
// the `run` command, no guessed state, the confirm card, busy until the
// answer, the acknowledgement, the 10 s release, the display rule and
// `last_run`. Synthetic entities only.

private let t0 = Date(timeIntervalSince1970: 2_000_000)

private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

final class EntityRunTests: XCTestCase {
    private let scene = EntityState(
        id: "scene.movie_night", name: "Movie night", state: "idle", capabilities: ["run"], controllable: true,
        tier: .confirm)
    private let script = EntityState(
        id: "script.goodnight", name: "Goodnight", state: "idle", capabilities: ["run"], controllable: true,
        tier: .direct)

    /// The queue and the store, as AppModel holds them.
    private struct Harness {
        var store: EntityStore
        var queue = EntityCommandQueue()
        var counter = 0

        mutating func run(_ entity: String, at now: Date) -> EntityOutgoing? {
            counter += 1
            return queue.send(entity: entity, command: EntityControl.run, requestID: "ec_\(counter)", now: now, store: &store)
        }

        mutating func confirm(_ id: String, at now: Date) -> EntityOutgoing? {
            counter += 1
            return queue.confirm(id: id, code: nil, requestID: "ec_\(counter)", now: now, store: &store)
        }

        mutating func answer(_ result: EntityResultIn, at now: Date) -> EntityNotice? {
            queue.result(result, now: now, store: &store)
        }
    }

    private func world() -> Harness { Harness(store: EntityStore(states: [scene, script])) }

    // MARK: Wire

    func testASceneAndAScriptDecode() throws {
        let raw = #"""
        {"type": "entity_state", "snapshot": true, "entities": [
          {"id": "scene.movie_night", "domain": "scene", "name": "Movie night", "state": "idle",
           "attributes": {"last_run": "2026-01-01T10:00:00Z"}, "capabilities": ["run"],
           "available": true, "controllable": true, "tier": "confirm", "area": "Living room"},
          {"id": "script.goodnight", "domain": "script", "name": "Goodnight", "state": "running",
           "attributes": {"last_run": "2026-01-01T21:30:00.123456789Z"}, "capabilities": ["run"],
           "available": true, "controllable": true, "tier": "direct"}
        ]}
        """#
        guard case .entityState(let frame) = try WireCodec.decode(Data(raw.utf8)) else { return XCTFail("not entity_state") }
        XCTAssertEqual(frame.entities.count, 2)
        let movie = frame.entities[0]
        XCTAssertEqual(movie.domain, "scene")
        XCTAssertEqual(movie.state, "idle")
        XCTAssertTrue(movie.has(.run))
        XCTAssertEqual(movie.tier, .confirm)
        XCTAssertEqual(movie.area, "Living room")
        XCTAssertEqual(movie.text("last_run"), "2026-01-01T10:00:00Z")
        let night = frame.entities[1]
        XCTAssertEqual(night.domain, "script")
        XCTAssertEqual(night.state, "running")
        XCTAssertEqual(night.tier, .direct)
        XCTAssertEqual(EntityCapability(rawValue: "run"), .run)
    }

    func testRunIsSentWithNoValue() throws {
        let out = EntityCommandOut(requestID: "ec_1", entity: scene.id, command: EntityControl.run)
        let encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: WireCodec.encode(out)) as? [String: Any])
        XCTAssertEqual(encoded["type"] as? String, "entity_command")
        XCTAssertEqual(encoded["action"] as? String, "run")
        XCTAssertEqual(encoded["entity"] as? String, scene.id)
        XCTAssertNil(encoded["value"], "run takes no value")
        XCTAssertNil(encoded["confirm_token"])
        XCTAssertEqual(EntityControl.run, EntityCommand(action: "run"))
        XCTAssertNil(EntityControl.run.value)
    }

    // MARK: Which control

    func testControlKindMatrix() {
        func kind(_ base: EntityState, show: EntityShow = .auto, _ change: (inout EntityState) -> Void = { _ in })
            -> EntityControlKind {
            var state = base
            change(&state)
            return EntityControl.kind(for: state, show: show)
        }
        for base in [scene, script] {
            XCTAssertEqual(kind(base), .run, base.id)
            XCTAssertEqual(kind(base, show: .buttons), .run, "buttons is the button")
            XCTAssertEqual(kind(base, show: .toggle), .run, "toggle means nothing here: auto")
            XCTAssertEqual(kind(base, show: .slider), .run, "slider means nothing here: auto")
            XCTAssertEqual(kind(base, show: .value), .value, "value is a readout only")
            XCTAssertEqual(kind(base) { $0.capabilities = [] }, .value, "no run capability: read-only")
            XCTAssertEqual(kind(base) { $0.capabilities = ["on_off"] }, .value, "other capabilities do not make a button")
            XCTAssertEqual(kind(base) { $0.controllable = false }, .value, "not controllable: read-only")
            XCTAssertEqual(kind(base) { $0.tier = .locked; $0.controllable = false }, .value, "locked: read-only")
            XCTAssertEqual(kind(base) { $0.available = false }, .unavailable)
        }
        XCTAssertEqual(kind(script) { $0.state = "running" }, .run, "still the button, disabled while running")
        XCTAssertEqual(EntityControl.kind(for: nil, show: .auto), .unavailable)
        XCTAssertEqual(EntityControl.kind(for: EntityState.unknown(id: scene.id), show: .auto), .unavailable,
                       "a scene the gateway does not know is drawn like any unavailable row")
    }

    func testOtherDomainsAreUnchanged() {
        let lamp = EntityState(id: "switch.desk_lamp", name: "Desk lamp", state: "off", capabilities: ["on_off"], controllable: true)
        XCTAssertEqual(EntityControl.kind(for: lamp, show: .auto), .toggle)
        XCTAssertEqual(EntityControl.verb("turn_on"), "Turn on")
        XCTAssertEqual(EntityControl.verb("open", domain: "cover"), "Open")
        XCTAssertNotNil(EntityControl.predict(lamp, action: "turn_on", value: nil))
    }

    func testWhenTheButtonTakesATap() {
        XCTAssertTrue(EntityControl.canRun(scene, busy: false))
        XCTAssertTrue(EntityControl.canRun(script, busy: false))
        XCTAssertFalse(EntityControl.canRun(scene, busy: true), "busy in the queue")
        var running = script
        running.state = "running"
        XCTAssertFalse(EntityControl.canRun(running, busy: false), "a running script cannot be run again or stopped")
        var offline = scene
        offline.available = false
        XCTAssertFalse(EntityControl.canRun(offline, busy: false))
        var readOnly = scene
        readOnly.controllable = false
        XCTAssertFalse(EntityControl.canRun(readOnly, busy: false))
        var noRun = scene
        noRun.capabilities = []
        XCTAssertFalse(EntityControl.canRun(noRun, busy: false))
        XCTAssertFalse(EntityControl.canRun(nil, busy: false))
        let lamp = EntityState(id: "switch.desk_lamp", state: "off", capabilities: ["run"], controllable: true)
        XCTAssertFalse(EntityControl.canRun(lamp, busy: false), "only scenes and scripts run")
    }

    func testVerbs() {
        XCTAssertEqual(EntityControl.runVerb(domain: "scene"), "Activate")
        XCTAssertEqual(EntityControl.runVerb(domain: "script"), "Run")
        XCTAssertEqual(EntityControl.verb("run", domain: "scene"), "Activate")
        XCTAssertEqual(EntityControl.verb("run", domain: "script"), "Run")
        XCTAssertEqual(EntityControl.runAcknowledgement(domain: "scene"), "Activated")
        XCTAssertEqual(EntityControl.runAcknowledgement(domain: "script"), "Started")
    }

    // MARK: No guess

    func testRunCreatesNoPrediction() throws {
        var h = world()
        let out = try XCTUnwrap(h.run(script.id, at: t0), "direct tier: sent on the tap")
        XCTAssertEqual(out.command, EntityControl.run)
        XCTAssertNil(out.confirmToken)
        XCTAssertTrue(h.store.predictions.isEmpty, "never a guessed `running`")
        XCTAssertFalse(h.store.isPending(script.id))
        XCTAssertEqual(h.store.shown(script.id), h.store.states[script.id], "shown is what was reported")
        XCTAssertEqual(h.store.shown(script.id)?.state, "idle")
        XCTAssertFalse(EntityControl.predictsOnSend(script, action: "run", confirmed: false))
        XCTAssertFalse(EntityControl.predictsOnSend(script, action: "run", confirmed: true))
        XCTAssertNil(EntityControl.predict(script, action: "run", value: nil))
        XCTAssertFalse(h.store.applyOptimistic(requestID: "x", entity: script.id, action: "run", value: nil, now: t0))

        // The 3 s revert never fires: there is nothing to take back.
        XCTAssertEqual(h.store.expire(now: at(3)), [])
        XCTAssertEqual(h.queue.expire(now: at(3), store: &h.store), [])
        XCTAssertTrue(h.queue.isBusy(script.id), "still waiting for the answer")
    }

    // MARK: Busy, acknowledgement, failure, timeout

    func testBusyFromSendToResultThenAcknowledged() throws {
        var h = world()
        let out = try XCTUnwrap(h.run(script.id, at: t0))
        XCTAssertTrue(h.queue.isBusy(script.id))
        XCTAssertFalse(EntityControl.canRun(h.store.shown(script.id), busy: h.queue.isBusy(script.id)))
        XCTAssertNil(h.run(script.id, at: at(1)), "a second tap while busy is refused")
        XCTAssertEqual(h.queue.submit(entity: script.id, command: EntityControl.run, requestID: "ec_x", now: at(1), store: &h.store),
                       .refused(.busy))

        let notice = h.answer(EntityResultIn(requestID: out.requestID, entity: script.id, ok: true), at: at(0.5))
        XCTAssertEqual(notice, EntityNotice(entity: script.id, text: "Started", isAcknowledgement: true))
        XCTAssertFalse(h.queue.isBusy(script.id))
        XCTAssertTrue(h.store.predictions.isEmpty)
        XCTAssertEqual(h.store.shown(script.id)?.state, "idle", "running arrives only as entity_state")

        // The gateway then reports it running: the button waits.
        var running = script
        running.state = "running"
        h.store.apply(EntityStateIn(snapshot: false, entities: [running]))
        XCTAssertFalse(EntityControl.canRun(h.store.shown(script.id), busy: h.queue.isBusy(script.id)))
    }

    func testASceneIsAcknowledgedAsActivated() throws {
        var h = world()
        var direct = scene
        direct.tier = .direct
        h.store.apply(EntityStateIn(snapshot: false, entities: [direct]))
        let out = try XCTUnwrap(h.run(scene.id, at: t0))
        XCTAssertEqual(h.answer(EntityResultIn(requestID: out.requestID, entity: scene.id, ok: true), at: at(0.2)),
                       EntityNotice(entity: scene.id, text: "Activated", isAcknowledgement: true))
    }

    func testAFailureShowsTheGatewaysWords() throws {
        var h = world()
        let out = try XCTUnwrap(h.run(script.id, at: t0))
        let notice = h.answer(EntityResultIn(
            requestID: out.requestID, entity: script.id, ok: false, error: "Home Assistant rejected the call"), at: at(0.3))
        XCTAssertEqual(notice, EntityNotice(entity: script.id, text: "Home Assistant rejected the call"))
        XCTAssertEqual(notice?.isAcknowledgement, false)
        XCTAssertFalse(h.queue.isBusy(script.id))

        let again = try XCTUnwrap(h.run(script.id, at: at(1)))
        XCTAssertEqual(h.answer(EntityResultIn(requestID: again.requestID, entity: script.id, ok: false, code: "invalid",
                                               error: "bad"), at: at(1.1)),
                       EntityNotice(entity: script.id, text: "Not accepted"), "a known code reads as other controls do")
    }

    func testNoAnswerReleasesAfterTenSeconds() throws {
        var h = world()
        let out = try XCTUnwrap(h.run(script.id, at: t0))
        XCTAssertEqual(h.queue.expire(now: at(9.9), store: &h.store), [])
        XCTAssertTrue(h.queue.isBusy(script.id))
        XCTAssertEqual(h.queue.expire(now: at(10), store: &h.store),
                       [EntityNotice(entity: script.id, text: "No answer from the gateway. It may still have run.")])
        XCTAssertFalse(h.queue.isBusy(script.id), "the button works again")
        XCTAssertNil(h.answer(EntityResultIn(requestID: out.requestID, entity: script.id, ok: true), at: at(11)),
                     "a late answer to a forgotten request is ignored")
        XCTAssertNotNil(h.run(script.id, at: at(11)))
    }

    // MARK: Confirm

    func testConfirmTierAsksWithTheGatewaysPromptAndResendsWithTheToken() throws {
        var h = world()
        let first = try XCTUnwrap(h.run(scene.id, at: t0))
        XCTAssertNil(first.confirmToken)
        let gatewayPrompt = "Activate \u{201C}Movie night\u{201D} (scene.movie_night)?"
        XCTAssertNil(h.answer(EntityResultIn(
            requestID: first.requestID, entity: scene.id, ok: false, needs: .confirm, prompt: gatewayPrompt,
            confirmToken: "ct_1"), at: at(0.1)))
        let card = try XCTUnwrap(h.queue.prompt)
        XCTAssertEqual(card.id, first.requestID, "bound to the request it answers")
        XCTAssertEqual(card.text, gatewayPrompt, "verbatim")
        XCTAssertEqual(card.confirmTitle, "Activate")
        XCTAssertTrue(h.queue.isBusy(scene.id), "busy while the card is open")
        XCTAssertFalse(EntityControl.canRun(scene, busy: h.queue.isBusy(scene.id)))

        XCTAssertNil(h.confirm(card.id, at: at(0.2)), "the card's 400 ms guard holds")
        let resend = try XCTUnwrap(h.confirm(card.id, at: at(0.6)))
        XCTAssertEqual(resend.entity, scene.id)
        XCTAssertEqual(resend.command, EntityControl.run, "the same action, still no value")
        XCTAssertEqual(resend.confirmToken, "ct_1")
        XCTAssertNil(resend.code)
        XCTAssertNotEqual(resend.requestID, first.requestID)
        XCTAssertNil(resend.frame.value)
        XCTAssertTrue(h.store.predictions.isEmpty, "not guessed even after the confirmation")
        XCTAssertTrue(h.queue.isBusy(scene.id))

        XCTAssertEqual(h.answer(EntityResultIn(requestID: resend.requestID, entity: scene.id, ok: true), at: at(0.8)),
                       EntityNotice(entity: scene.id, text: "Activated", isAcknowledgement: true))
        XCTAssertTrue(h.queue.isIdle)
    }

    func testAScriptCardSaysRunAndCancelSendsNothing() throws {
        var h = world()
        var confirmTier = script
        confirmTier.tier = .confirm
        h.store.apply(EntityStateIn(snapshot: false, entities: [confirmTier]))
        let first = try XCTUnwrap(h.run(script.id, at: t0))
        XCTAssertNil(h.answer(EntityResultIn(
            requestID: first.requestID, entity: script.id, ok: false, needs: .confirm,
            prompt: "Run \u{201C}Goodnight\u{201D} (script.goodnight)?", confirmToken: "ct_2"), at: at(0.1)))
        let card = try XCTUnwrap(h.queue.prompt)
        XCTAssertEqual(card.confirmTitle, "Run")
        XCTAssertTrue(h.queue.cancel(id: card.id, now: at(0.6)))
        XCTAssertTrue(h.queue.isIdle)
        XCTAssertNil(h.confirm(card.id, at: at(0.7)), "a closed card cannot be answered")
    }

    func testAnUnansweredCardTimesOut() throws {
        var h = world()
        let first = try XCTUnwrap(h.run(scene.id, at: t0))
        _ = h.answer(EntityResultIn(requestID: first.requestID, entity: scene.id, ok: false, needs: .confirm,
                                    prompt: "Activate?", confirmToken: "ct_3"), at: at(0.1))
        XCTAssertNotNil(h.queue.prompt)
        XCTAssertEqual(h.queue.expire(now: at(61), store: &h.store),
                       [EntityNotice(entity: scene.id, text: "Confirmation timed out")])
        XCTAssertNil(h.queue.prompt)
    }

    func testReadOnlyAndUnavailableAreNotSent() {
        var h = world()
        var locked = scene
        locked.tier = .locked
        locked.controllable = false
        var offline = script
        offline.available = false
        h.store.apply(EntityStateIn(snapshot: false, entities: [locked, offline]))
        XCTAssertNil(h.run(scene.id, at: t0))
        XCTAssertNil(h.run(script.id, at: t0))
        XCTAssertTrue(h.queue.isIdle)
    }

    // MARK: Words

    func testReadouts() {
        XCTAssertEqual(EntityControl.readout(scene), "", "a scene shows no state word")
        XCTAssertEqual(EntityControl.readout(script), "", "an idle script shows none either")
        var running = script
        running.state = "running"
        XCTAssertEqual(EntityControl.readout(running), "running")
        XCTAssertEqual(EntityControl.readout(EntityState.unknown(id: scene.id)), "unavailable")
    }

    func testDisplayRuleKeepsTheGatewaysNameWithLastRun() {
        var movie = scene
        movie.area = "Living room"
        movie.attributes["last_run"] = .string("2026-01-01T10:00:00Z")
        let now = ISO8601DateFormatter().date(from: "2026-01-01T10:05:00Z")!
        XCTAssertEqual(EntityControl.displayName(label: "Movies", state: movie, id: movie.id), "Movies")
        XCTAssertEqual(EntityControl.secondaryName(label: "Movies", state: movie), "Movie night")
        XCTAssertEqual(EntityControl.secondaryLine(label: "Movies", state: movie, now: now),
                       "Movie night · Living room · ran 5 min ago", "the name is never lost to last_run")
        XCTAssertEqual(EntityControl.secondaryLine(label: nil, state: movie, now: now), "Living room · ran 5 min ago")
        movie.area = nil
        XCTAssertEqual(EntityControl.secondaryLine(label: "Movies", state: movie, now: now), "Movie night · ran 5 min ago")
        movie.attributes["last_run"] = .string("garbage")
        XCTAssertEqual(EntityControl.secondaryLine(label: "Movies", state: movie, now: now), "Movie night")
        XCTAssertNil(EntityControl.secondaryLine(label: nil, state: movie, now: now))

        // Another domain with a last_run attribute is not given one.
        let lamp = EntityState(id: "switch.desk_lamp", name: "Desk lamp", state: "on",
                               attributes: ["last_run": .string("2026-01-01T10:00:00Z")])
        XCTAssertNil(EntityControl.secondaryLine(label: nil, state: lamp, now: now))
    }

    func testLastRunFormatting() {
        let now = ISO8601DateFormatter().date(from: "2026-01-02T12:00:00Z")!
        func ran(_ text: String?) -> String? { EntityRelativeTime.ran(text, now: now) }
        XCTAssertEqual(ran("2026-01-02T11:59:30Z"), "ran just now")
        XCTAssertEqual(ran("2026-01-02T11:55:00Z"), "ran 5 min ago")
        XCTAssertEqual(ran("2026-01-02T11:00:00Z"), "ran 1 h ago")
        XCTAssertEqual(ran("2026-01-02T09:00:00Z"), "ran 3 h ago")
        XCTAssertEqual(ran("2026-01-01T12:00:00Z"), "ran 1 d ago")
        XCTAssertEqual(ran("2024-01-01T12:00:00Z"), "ran over a year ago")
        XCTAssertEqual(ran("2026-01-02T11:55:00.123456789Z"), "ran 5 min ago", "nine fractional digits")
        XCTAssertEqual(ran("2026-01-02T12:55:00+01:00"), "ran 5 min ago", "an offset is honoured")
        // Clock skew: a little in the future is "just now", far is not believed.
        XCTAssertEqual(ran("2026-01-02T12:01:00Z"), "ran just now")
        XCTAssertNil(ran("2026-01-02T12:10:00Z"))
        XCTAssertNil(ran("2030-01-01T00:00:00Z"))
        // Garbage.
        XCTAssertNil(ran(nil))
        XCTAssertNil(ran(""))
        XCTAssertNil(ran("   "))
        XCTAssertNil(ran("yesterday"))
        XCTAssertNil(ran("2026-01-02"))
        XCTAssertNil(ran(String(repeating: "9", count: 200)))
        XCTAssertNil(ran(String(repeating: "x", count: 1_000_000)), "a very long string is refused")
        XCTAssertNil(ran("2026-01-02T11:55:00Z" + String(repeating: " ", count: 60)),
                     "the length is checked before trimming")
        XCTAssertNil(ran(String(repeating: "\u{00E9}", count: 40)), "counted in UTF-8 bytes")
        XCTAssertEqual(ran("  2026-01-02T11:55:00Z  "), "ran 5 min ago", "short padding is trimmed")

        var movie = scene
        movie.attributes["last_run"] = .number(1_700_000_000)
        XCTAssertNil(EntityControl.lastRunText(movie, now: now), "not a string: not shown")
    }

    func testSendingAndNoAnswerWords() throws {
        XCTAssertEqual(EntityControl.runSendingText, "sending\u{2026}")
        var h = world()
        _ = try XCTUnwrap(h.run(script.id, at: t0))
        XCTAssertTrue(h.queue.isAwaitingAnswer(script.id), "a run that is out reads as sending")
        let first = try XCTUnwrap(h.run(scene.id, at: t0))
        _ = h.answer(EntityResultIn(requestID: first.requestID, entity: scene.id, ok: false, needs: .confirm,
                                    prompt: "Activate?", confirmToken: "ct_4"), at: at(0.1))
        XCTAssertTrue(h.queue.isBusy(scene.id))
        XCTAssertFalse(h.queue.isAwaitingAnswer(scene.id), "an open card is not sending")
        XCTAssertEqual(h.queue.expire(now: at(10), store: &h.store),
                       [EntityNotice(entity: script.id, text: "No answer from the gateway. It may still have run.")])

        // Other guarded devices keep their words.
        let lock = EntityState(id: "lock.front_door", name: "Front door", state: "locked", capabilities: ["lock"],
                               controllable: true, tier: .confirm)
        var other = Harness(store: EntityStore(states: [lock]))
        XCTAssertNotNil(other.queue.send(entity: lock.id, command: EntityCommand(action: "unlock"), requestID: "ec_l",
                                         now: t0, store: &other.store))
        XCTAssertEqual(other.queue.expire(now: at(10), store: &other.store),
                       [EntityNotice(entity: lock.id, text: "No answer from the gateway")])
    }

    func testButtonAccessibilityLabelKeepsTheGatewayName() {
        XCTAssertEqual(EntityControl.actionLabel(verb: "Activate", name: "Movies", secondary: "Movie night"),
                       "Activate Movies (Movie night)")
        XCTAssertEqual(EntityControl.actionLabel(verb: "Run", name: "Goodnight", secondary: nil), "Run Goodnight")
        XCTAssertEqual(EntityControl.actionLabel(verb: "Unlock", name: "Door", secondary: "Front door"), "Unlock Door (Front door)")
        XCTAssertEqual(EntityControl.actionLabel(verb: "Lock", name: "Front door", secondary: ""), "Lock Front door")
        var movie = scene
        movie.name = "Movie night"
        let secondary = EntityControl.secondaryName(label: "Movies", state: movie)
        XCTAssertEqual(EntityControl.actionLabel(verb: EntityControl.runVerb(domain: "scene"), name: "Movies", secondary: secondary),
                       "Activate Movies (Movie night)")
    }

    func testAccessibilityText() {
        let now = ISO8601DateFormatter().date(from: "2026-01-01T10:05:00Z")!
        var movie = scene
        movie.attributes["last_run"] = .string("2026-01-01T10:00:00Z")
        XCTAssertEqual(
            EntityControl.spoken(name: "Movies", secondary: "Movie night", state: movie, id: movie.id, now: now),
            "Movies (Movie night), scene, ran 5 min ago")
        var running = script
        running.state = "running"
        running.attributes["last_run"] = .string("2026-01-01T10:04:30Z")
        XCTAssertEqual(EntityControl.spoken(name: "Goodnight", state: running, id: running.id, now: now),
                       "Goodnight, script, running, ran just now")
        XCTAssertEqual(EntityControl.spoken(name: "Goodnight", state: script, id: script.id, now: now), "Goodnight, script")
        var offline = movie
        offline.available = false
        XCTAssertEqual(EntityControl.spoken(name: "Movie night", state: offline, id: offline.id, now: now),
                       "Movie night, scene, unavailable, ran 5 min ago")
    }
}
