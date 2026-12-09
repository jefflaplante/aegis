import XCTest
@testable import AegisCore

// Contract v1.2: every alarm state, climate modes that cannot be set, and a
// code asked for when arming.

private let t0 = Date(timeIntervalSince1970: 3_000_000)

private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

final class EntityAlarmTests: XCTestCase {
    private func panel(_ value: String, controllable: Bool = true) -> EntityState {
        EntityState(
            id: "alarm_control_panel.house", name: "House alarm", state: value, capabilities: ["arm"],
            controllable: controllable, tier: .confirm)
    }

    private let armTitles = ["Arm home", "Arm away", "Arm night"]

    // MARK: Alarm states

    func testEveryContractStateAndAnUnknownOne() {
        struct Case {
            let state: String
            let phase: AlarmPhase
            let readout: String
            let buttons: [String]?
            let enabled: Bool
        }
        let cases = [
            Case(state: "disarmed", phase: .disarmed, readout: "disarmed", buttons: armTitles, enabled: true),
            Case(state: "armed_home", phase: .armed(mode: "home"), readout: "armed, home", buttons: ["Disarm"], enabled: true),
            Case(state: "armed_away", phase: .armed(mode: "away"), readout: "armed, away", buttons: ["Disarm"], enabled: true),
            Case(state: "armed_night", phase: .armed(mode: "night"), readout: "armed, night", buttons: ["Disarm"], enabled: true),
            Case(state: "armed_vacation", phase: .armed(mode: "vacation"), readout: "armed, vacation",
                 buttons: ["Disarm"], enabled: true),
            Case(state: "armed_custom_bypass", phase: .armed(mode: "custom_bypass"), readout: "armed, custom bypass",
                 buttons: ["Disarm"], enabled: true),
            Case(state: "arming", phase: .transitional("arming"), readout: "arming", buttons: ["Disarm"], enabled: true),
            Case(state: "disarming", phase: .transitional("disarming"), readout: "disarming", buttons: armTitles, enabled: false),
            Case(state: "pending", phase: .transitional("pending"), readout: "pending", buttons: ["Disarm"], enabled: true),
            Case(state: "triggered", phase: .triggered, readout: "triggered", buttons: ["Disarm"], enabled: true),
            Case(state: "maintenance_mode", phase: .unknown("maintenance_mode"), readout: "maintenance mode",
                 buttons: nil, enabled: false),
        ]
        for item in cases {
            let state = panel(item.state)
            XCTAssertEqual(EntityControl.alarmPhase(state), item.phase, item.state)
            XCTAssertEqual(EntityControl.readout(state), item.readout, item.state)
            XCTAssertEqual(EntityControl.isArmed(state), item.state.hasPrefix("armed_"), item.state)
            XCTAssertEqual(EntityControl.isAlert(state), item.state == "triggered", item.state)
            let controls = EntityControl.alarmControls(state)
            XCTAssertEqual(controls?.buttons.map(\.title), item.buttons, item.state)
            if let controls { XCTAssertEqual(controls.enabled, item.enabled, item.state) }
            XCTAssertEqual(EntityControl.kind(for: state, show: .auto), item.buttons == nil ? .value : .alarm, item.state)
        }
    }

    func testAnyArmedPrefixCountsAsArmedAndUnknownIsNeverDisarmed() {
        XCTAssertEqual(AlarmPhase(state: "armed_lunar"), .armed(mode: "lunar"))
        XCTAssertEqual(AlarmPhase(state: "armed_lunar").readout, "armed, lunar")
        XCTAssertEqual(EntityControl.alarmControls(panel("armed_lunar"))?.buttons.map(\.command), [EntityControl.disarm])
        XCTAssertEqual(AlarmPhase(state: "armed"), .unknown("armed"), "no underscore: not the contract's form")
        XCTAssertEqual(AlarmPhase(state: ""), .unknown(""))
        XCTAssertEqual(AlarmPhase(state: "").readout, "unknown")
        XCTAssertNil(EntityControl.alarmControls(panel("")), "an unknown state offers no button")
        XCTAssertEqual(EntityControl.spoken(name: "House alarm", state: panel("armed_vacation"), id: "alarm_control_panel.house"),
                       "House alarm, alarm, armed, vacation")
    }

    func testArmButtonsCarryTheContractModes() {
        let controls = EntityControl.alarmControls(panel("disarmed"))
        XCTAssertEqual(controls?.buttons.map(\.command), ["home", "away", "night"].map(EntityControl.arm))
    }

    func testDisarmIsShownAsOnItsWayAndEitherReportConfirmsIt() throws {
        let guess = try XCTUnwrap(EntityControl.predict(panel("armed_away"), action: "disarm", value: nil))
        XCTAssertEqual(guess.state, "disarming")
        XCTAssertEqual(guess.accepts, ["disarming", "disarmed"])

        var store = EntityStore(states: [panel("armed_away")])
        XCTAssertTrue(store.applyOptimistic(requestID: "ec_1", entity: "alarm_control_panel.house", action: "disarm",
                                            value: nil, now: t0))
        XCTAssertEqual(store.shown("alarm_control_panel.house")?.state, "disarming")
        store.apply(EntityStateIn(snapshot: false, entities: [panel("disarming")]))
        XCTAssertFalse(store.isPending("alarm_control_panel.house"))
    }

    // MARK: A guess never masks what the panel reports

    /// An armed panel with a confirmed disarm showing "disarming".
    private func disarmShowing() throws -> (World, EntityOutgoing) {
        var w = World(store: EntityStore(states: [panel("armed_away")]))
        let first = try XCTUnwrap(w.queue.send(
            entity: "alarm_control_panel.house", command: EntityControl.disarm, requestID: "ec_1", now: t0, store: &w.store))
        _ = w.queue.result(codeAnswer(first, prompt: "Code?", token: "ct_1"), now: at(0.1), store: &w.store)
        let prompt = try XCTUnwrap(w.queue.prompt)
        let resend = try XCTUnwrap(w.queue.confirm(
            id: prompt.id, code: "1", requestID: "ec_2", now: at(1), store: &w.store))
        XCTAssertEqual(w.store.shown("alarm_control_panel.house")?.state, "disarming")
        return (w, resend)
    }

    func testAFailedDisarmShowsTheArmedStateAgain() throws {
        let start = try disarmShowing()
        var w = start.0
        let resend = start.1
        let notice = w.queue.result(EntityResultIn(requestID: resend.requestID, entity: resend.entity, ok: false,
                                                   code: "denied"), now: at(1.2), store: &w.store)
        XCTAssertEqual(notice?.text, "Not allowed")
        XCTAssertEqual(w.store.shown("alarm_control_panel.house")?.state, "armed_away")
        XCTAssertFalse(w.store.isPending("alarm_control_panel.house"))
    }

    func testADisarmTheDeviceNeverReportsIsTakenBackAfterThreeSeconds() throws {
        var (w, _) = try disarmShowing()
        XCTAssertEqual(w.store.shown("alarm_control_panel.house")?.state, "disarming")
        let notices = w.queue.expire(now: at(4.1), store: &w.store)
        XCTAssertEqual(w.store.shown("alarm_control_panel.house")?.state, "armed_away")
        XCTAssertTrue(notices.contains { $0.entity == "alarm_control_panel.house" })
    }

    func testATriggeredReportReplacesTheDisarmGuessAtOnce() throws {
        var (w, _) = try disarmShowing()
        w.store.apply(EntityStateIn(snapshot: false, entities: [panel("triggered")]))
        let shown = try XCTUnwrap(w.store.shown("alarm_control_panel.house"))
        XCTAssertEqual(shown.state, "triggered")
        XCTAssertTrue(EntityControl.isAlert(shown), "the alert is never masked by a guess")
        XCTAssertFalse(w.store.isPending("alarm_control_panel.house"))
    }

    func testAPendingReportReplacesTheDisarmGuessAtOnce() throws {
        var (w, _) = try disarmShowing()
        w.store.apply(EntityStateIn(snapshot: false, entities: [panel("pending")]))
        XCTAssertEqual(w.store.shown("alarm_control_panel.house")?.state, "pending")
        XCTAssertFalse(w.store.isPending("alarm_control_panel.house"))
        XCTAssertEqual(EntityControl.alarmControls(panel("pending")), AlarmControls(
            buttons: [EntityButton(title: "Disarm", command: EntityControl.disarm)], enabled: true))
    }

    func testAnAttributeOnlyReportWithTheOldStateKeepsTheGuess() throws {
        let start = try disarmShowing()
        var w = start.0
        var report = panel("armed_away")
        report.attributes["changed_by"] = .string("Keypad")
        w.store.apply(EntityStateIn(snapshot: false, entities: [report]))
        XCTAssertEqual(w.store.shown("alarm_control_panel.house")?.state, "disarming",
                       "the state did not change: the guess stays")
        XCTAssertTrue(w.store.isPending("alarm_control_panel.house"))
        _ = w.queue.expire(now: at(4.1), store: &w.store)
        XCTAssertEqual(w.store.shown("alarm_control_panel.house")?.state, "armed_away", "until it times out")
    }

    func testAChangedUnexpectedStateDropsTheGuess() throws {
        let start = try disarmShowing()
        var w = start.0
        w.store.apply(EntityStateIn(snapshot: false, entities: [panel("armed_night")]))
        XCTAssertEqual(w.store.shown("alarm_control_panel.house")?.state, "armed_night")
        XCTAssertFalse(w.store.isPending("alarm_control_panel.house"))
    }

    func testAnAlertAlreadyReportedIsNeverMasked() throws {
        var w = World(store: EntityStore(states: [panel("triggered")]))
        let first = try XCTUnwrap(w.queue.send(
            entity: "alarm_control_panel.house", command: EntityControl.disarm, requestID: "ec_1", now: t0, store: &w.store))
        _ = w.queue.result(codeAnswer(first, prompt: "Code?", token: "ct_1"), now: at(0.1), store: &w.store)
        let prompt = try XCTUnwrap(w.queue.prompt)
        XCTAssertNotNil(w.queue.confirm(id: prompt.id, code: "1", requestID: "ec_2", now: at(1), store: &w.store))
        XCTAssertTrue(EntityControl.isAlert(try XCTUnwrap(w.store.shown("alarm_control_panel.house"))),
                      "no guess is laid over a sounding alarm")
        w.store.apply(EntityStateIn(snapshot: false, entities: [panel("triggered")]))
        XCTAssertTrue(EntityControl.isAlert(try XCTUnwrap(w.store.shown("alarm_control_panel.house"))))

        // A guess made before the alert is dropped by it, whatever came before.
        var store = EntityStore(states: [panel("armed_away")])
        XCTAssertTrue(store.applyOptimistic(requestID: "ec_3", entity: "alarm_control_panel.house", action: "disarm",
                                            value: nil, now: t0))
        store.apply(EntityStateIn(snapshot: false, entities: [panel("triggered")]))
        store.apply(EntityStateIn(snapshot: false, entities: [panel("triggered")]))
        XCTAssertTrue(EntityControl.isAlert(try XCTUnwrap(store.shown("alarm_control_panel.house"))))
        XCTAssertFalse(store.isPending("alarm_control_panel.house"))
    }

    func testAnArmGuessStaysForTheStatesItExpects() throws {
        var store = EntityStore(states: [panel("disarmed")])
        XCTAssertTrue(store.applyOptimistic(requestID: "ec_1", entity: "alarm_control_panel.house", action: "arm",
                                            value: ["mode": .string("away")], now: t0))
        store.apply(EntityStateIn(snapshot: false, entities: [panel("arming")]))
        XCTAssertFalse(store.isPending("alarm_control_panel.house"), "arming confirms it")
        XCTAssertTrue(store.applyOptimistic(requestID: "ec_2", entity: "alarm_control_panel.house", action: "disarm",
                                            value: nil, now: t0))
        store.apply(EntityStateIn(snapshot: false, entities: [panel("disarming")]))
        XCTAssertFalse(store.isPending("alarm_control_panel.house"))
    }

    // MARK: Climate

    private func thermostat(_ mode: String, modes: [String]? = nil) -> EntityState {
        var attributes: [String: JSONValue] = ["temperature": .number(20.5), "target_temperature": .number(21),
                                               "unit": .string("°C")]
        if let modes { attributes["hvac_modes"] = .array(modes.map { JSONValue.string($0) }) }
        return EntityState(
            id: "climate.hallway", name: "Hallway", state: mode, attributes: attributes,
            capabilities: ["target_temperature", "hvac_mode"], controllable: true)
    }

    func testModesThatCannotBeSetAreShownAsTextAndNeverOffered() {
        let dry = thermostat("dry", modes: ["off", "heat", "dry", "fan_only", "cool", "heat"])
        XCTAssertEqual(EntityControl.modes(for: dry), ["off", "heat", "cool"], "settable ones only, each once")
        XCTAssertEqual(EntityControl.readout(dry), "dry · 20.5 °C")
        XCTAssertEqual(EntityControl.kind(for: dry, show: .auto), .thermostat)
        XCTAssertFalse(EntityControl.modes(for: dry).contains(dry.state), "no chip is lit for a mode without one")

        let fan = thermostat("fan_only")
        XCTAssertEqual(EntityControl.modes(for: fan), EntityControl.hvacModes, "no list: the five settable modes")
        XCTAssertEqual(EntityControl.readout(fan), "fan only · 20.5 °C")

        let odd = thermostat("eco_boost", modes: ["eco_boost", "dry"])
        XCTAssertEqual(EntityControl.modes(for: odd), [], "nothing settable is listed: nothing is offered")
        XCTAssertEqual(EntityControl.readout(odd), "eco boost · 20.5 °C")

        XCTAssertEqual(EntityControl.setHVACMode("heat"), EntityCommand(action: "set", value: ["hvac_mode": .string("heat")]))
    }

    // MARK: A code to arm

    private struct World {
        var store: EntityStore
        var queue = EntityCommandQueue()
    }

    private func codeAnswer(_ out: EntityOutgoing, prompt: String?, token: String) -> EntityResultIn {
        EntityResultIn(requestID: out.requestID, entity: out.entity, ok: false, needs: .code, prompt: prompt, confirmToken: token)
    }

    func testArmingWithACodeResendsTheSameCommandWithTokenAndCode() throws {
        var w = World(store: EntityStore(states: [panel("disarmed")]))
        let away = EntityControl.arm("away")
        let first = try XCTUnwrap(w.queue.send(
            entity: "alarm_control_panel.house", command: away, requestID: "ec_1", now: t0, store: &w.store))
        XCTAssertNil(first.code)
        XCTAssertNil(first.confirmToken)
        XCTAssertFalse(w.store.isPending("alarm_control_panel.house"), "an arm is not shown before it is accepted")

        XCTAssertNil(w.queue.result(codeAnswer(first, prompt: "Enter the code to arm House alarm.", token: "ct_1"),
                                    now: at(0.1), store: &w.store))
        let prompt = try XCTUnwrap(w.queue.prompt)
        XCTAssertEqual(prompt.needs, .code)
        XCTAssertEqual(prompt.text, "Enter the code to arm House alarm.", "the gateway's words, verbatim")
        XCTAssertEqual(prompt.confirmTitle, "Arm")
        XCTAssertEqual(prompt.command, away)

        XCTAssertNil(w.queue.confirm(id: prompt.id, code: "2468", requestID: "ec_2", now: at(0.3), store: &w.store),
                     "taps in the first 400 ms do nothing")
        XCTAssertNil(w.queue.confirm(id: prompt.id, code: "", requestID: "ec_2", now: at(1), store: &w.store),
                     "an empty code sends nothing")
        XCTAssertNil(w.queue.confirm(id: "ec_other", code: "2468", requestID: "ec_2", now: at(1), store: &w.store),
                     "bound to its own id")

        let resend = try XCTUnwrap(w.queue.confirm(
            id: prompt.id, code: "2468", requestID: "ec_2", now: at(1.1), store: &w.store))
        XCTAssertEqual(resend.entity, "alarm_control_panel.house")
        XCTAssertEqual(resend.command, away, "the same action and value")
        XCTAssertEqual(resend.confirmToken, "ct_1")
        XCTAssertEqual(resend.code, "2468")
        XCTAssertEqual(resend.requestID, "ec_2")
        XCTAssertEqual(w.store.shown("alarm_control_panel.house")?.state, "arming", "shown once the user confirmed")
        XCTAssertFalse(String(reflecting: w.queue).contains("2468"), "the queue keeps no code")
        XCTAssertFalse(String(reflecting: w.store).contains("2468"))
        XCTAssertFalse(String(describing: resend).contains("2468"))

        let frame = try JSONSerialization.jsonObject(with: JSONEncoder().encode(resend.frame)) as? [String: Any]
        XCTAssertEqual(frame?["action"] as? String, "arm")
        XCTAssertEqual((frame?["value"] as? [String: Any])?["mode"] as? String, "away")
        XCTAssertEqual(frame?["code"] as? String, "2468")
        XCTAssertEqual(frame?["confirm_token"] as? String, "ct_1")
    }

    func testArmingWithACodeAsksOnceMoreThenGivesUp() throws {
        var w = World(store: EntityStore(states: [panel("disarmed")]))
        let night = EntityControl.arm("night")
        let first = try XCTUnwrap(w.queue.send(
            entity: "alarm_control_panel.house", command: night, requestID: "ec_1", now: t0, store: &w.store))
        _ = w.queue.result(codeAnswer(first, prompt: "Code?", token: "ct_1"), now: at(0.1), store: &w.store)
        let firstPrompt = try XCTUnwrap(w.queue.prompt)
        let second = try XCTUnwrap(w.queue.confirm(
            id: firstPrompt.id, code: "1", requestID: "ec_2", now: at(1), store: &w.store))
        XCTAssertNil(w.queue.result(codeAnswer(second, prompt: "Code?", token: "ct_2"), now: at(1.1), store: &w.store))
        let again = try XCTUnwrap(w.queue.prompt)
        XCTAssertEqual(again.attempt, 2)
        XCTAssertEqual(again.token, "ct_2")
        let third = try XCTUnwrap(w.queue.confirm(id: again.id, code: "1", requestID: "ec_3", now: at(2), store: &w.store))
        XCTAssertEqual(third.command, night)
        XCTAssertEqual(w.queue.result(codeAnswer(third, prompt: "Code?", token: "ct_3"), now: at(2.1), store: &w.store),
                       EntityNotice(entity: "alarm_control_panel.house", text: "Not confirmed in time"))
        XCTAssertNil(w.queue.prompt)
    }

    func testAnUnansweredArmCodeCardClosesAfterAMinute() throws {
        var w = World(store: EntityStore(states: [panel("disarmed")]))
        let first = try XCTUnwrap(w.queue.send(
            entity: "alarm_control_panel.house", command: EntityControl.arm("home"), requestID: "ec_1", now: t0,
            store: &w.store))
        _ = w.queue.result(codeAnswer(first, prompt: nil, token: "ct_1"), now: at(0.1), store: &w.store)
        XCTAssertNotNil(w.queue.prompt)
        XCTAssertTrue(w.queue.expire(now: at(59), store: &w.store).isEmpty)
        XCTAssertEqual(w.queue.expire(now: at(61), store: &w.store),
                       [EntityNotice(entity: "alarm_control_panel.house", text: "Confirmation timed out")])
        XCTAssertNil(w.queue.prompt)
    }

    func testFallbackWordingNeverSaysDisarmForAnArm() {
        let result = EntityResultIn(requestID: "ec_1", entity: "alarm_control_panel.house", ok: false, needs: .code,
                                    prompt: nil, confirmToken: "ct_1")
        guard case .ask(let prompt) = EntityControl.step(
            for: result, entity: "alarm_control_panel.house", name: "House alarm", command: EntityControl.arm("away"),
            attempt: 0)
        else { return XCTFail("expected a code prompt") }
        XCTAssertEqual(prompt.text, "Enter the code: House alarm")
        XCTAssertFalse(prompt.text.lowercased().contains("disarm"))
        XCTAssertEqual(prompt.confirmTitle, "Arm")
    }
}
