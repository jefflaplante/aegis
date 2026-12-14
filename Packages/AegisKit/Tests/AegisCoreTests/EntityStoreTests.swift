import XCTest
@testable import AegisCore

// Home devices: the entity store with its optimistic overlay, the control
// decisions and the confirmation step. All time is passed in.

private let t0 = Date(timeIntervalSince1970: 1_000_000)

final class EntityStoreTests: XCTestCase {
    private func light(_ state: String = "on", brightness: Double? = 62, available: Bool = true) -> EntityState {
        var attributes: [String: JSONValue] = [:]
        if let brightness { attributes["brightness"] = .number(brightness) }
        return EntityState(
            id: "light.kitchen_ceiling", name: "Kitchen ceiling", state: state, attributes: attributes,
            capabilities: ["on_off", "brightness"], available: available, controllable: true)
    }

    private let lamp = EntityState(id: "switch.desk_lamp", name: "Desk lamp", state: "off", capabilities: ["on_off"], controllable: true)

    func testSnapshotReplacesAndDropsTheRest() {
        var store = EntityStore()
        store.apply(EntityStateIn(snapshot: true, entities: [light(), lamp]))
        XCTAssertEqual(Set(store.states.keys), ["light.kitchen_ceiling", "switch.desk_lamp"])
        store.apply(EntityStateIn(snapshot: true, entities: [lamp]))
        XCTAssertNil(store.shown("light.kitchen_ceiling"), "an entity left out of a snapshot is dropped")
        XCTAssertEqual(store.shown("switch.desk_lamp"), lamp)
    }

    func testDeltaMergesByID() {
        var store = EntityStore()
        store.apply(EntityStateIn(snapshot: true, entities: [light(), lamp]))
        store.apply(EntityStateIn(snapshot: false, entities: [light("off", brightness: nil)]))
        XCTAssertEqual(store.shown("light.kitchen_ceiling")?.state, "off")
        XCTAssertEqual(store.shown("switch.desk_lamp"), lamp, "entities not in a delta are kept")
        let added = EntityState(id: "sensor.water_flow", state: "3")
        store.apply(EntityStateIn(snapshot: false, entities: [added]))
        XCTAssertEqual(store.states.count, 3)
    }

    /// Runs `change` and checks the revision moved exactly when the store
    /// did. Returns whether it did.
    @discardableResult
    private func changes(
        _ store: inout EntityStore, _ what: String, file: StaticString = #filePath, line: UInt = #line,
        _ change: (inout EntityStore) -> Void
    ) -> Bool {
        let before = store
        change(&store)
        XCTAssertEqual(store.revision != before.revision, store != before, what, file: file, line: line)
        return store != before
    }

    func testTheRevisionMovesExactlyWhenTheStoreChanges() {
        let reading = EntityState(id: "sensor.power", state: "410")
        let key = EntitySeriesKey(entity: "sensor.power")
        var store = EntityStore()
        XCTAssertTrue(changes(&store, "first snapshot") { $0.apply(EntityStateIn(snapshot: true, entities: [light(), lamp, reading])) })
        XCTAssertFalse(changes(&store, "same snapshot") { $0.apply(EntityStateIn(snapshot: true, entities: [light(), lamp, reading])) })
        XCTAssertFalse(changes(&store, "same delta") { $0.apply(EntityStateIn(snapshot: false, entities: [lamp])) })
        XCTAssertTrue(changes(&store, "delta") { $0.apply(EntityStateIn(snapshot: false, entities: [light("on", brightness: 40)])) })

        XCTAssertTrue(changes(&store, "track") { $0.track([key]) })
        XCTAssertFalse(changes(&store, "track again") { $0.track([key]) })
        var moved = reading
        moved.state = "420"
        XCTAssertTrue(changes(&store, "a reading with a line") { $0.apply(EntityStateIn(snapshot: false, entities: [moved])) })
        XCTAssertEqual(store.series.values(for: key), [410, 420])

        XCTAssertFalse(changes(&store, "nothing to expire") { $0.expire(now: t0) })
        XCTAssertFalse(changes(&store, "nothing to resolve") { $0.resolve(requestID: "r0", ok: false) })
        XCTAssertTrue(changes(&store, "guess") {
            $0.applyOptimistic(requestID: "r1", entity: "switch.desk_lamp", action: "turn_on", value: nil, now: t0)
        })
        XCTAssertFalse(changes(&store, "nothing to guess") {
            $0.applyOptimistic(requestID: "r2", entity: "switch.missing", action: "turn_on", value: nil, now: t0)
        })
        XCTAssertFalse(changes(&store, "accepted, not yet reported") { $0.resolve(requestID: "r1", ok: true) })
        XCTAssertFalse(changes(&store, "too young to expire") { $0.expire(now: t0.addingTimeInterval(1)) })
        XCTAssertTrue(changes(&store, "expired") { $0.expire(now: t0.addingTimeInterval(EntityStore.predictionLifetime)) })
        store.applyOptimistic(requestID: "r3", entity: "switch.desk_lamp", action: "turn_on", value: nil, now: t0)
        XCTAssertTrue(changes(&store, "failed") { $0.resolve(requestID: "r3", ok: false) })
        store.applyOptimistic(requestID: "r4", entity: "switch.desk_lamp", action: "turn_on", value: nil, now: t0)
        var on = lamp
        on.state = "on"
        XCTAssertTrue(changes(&store, "confirmed") { $0.apply(EntityStateIn(snapshot: false, entities: [on])) })
        XCTAssertFalse(store.isPending("switch.desk_lamp"))

        XCTAssertTrue(changes(&store, "offline") { $0.markAllUnavailable() })
        XCTAssertFalse(changes(&store, "offline again") { $0.markAllUnavailable() })
        let last = store.revision
        XCTAssertTrue(changes(&store, "reset") { $0.reset() })
        XCTAssertGreaterThan(store.revision, last, "a reset store is never taken for an earlier one")
        XCTAssertEqual(store, EntityStore(), "the revision is not part of what a store holds")
    }

    func testOptimisticThenConfirmed() {
        var store = EntityStore(states: [light()])
        XCTAssertTrue(store.applyOptimistic(requestID: "ec_1", entity: "light.kitchen_ceiling", action: "turn_off", value: nil, now: t0))
        XCTAssertEqual(store.shown("light.kitchen_ceiling")?.state, "off", "shown at once")
        XCTAssertEqual(store.states["light.kitchen_ceiling"]?.state, "on", "the reported state is untouched")
        XCTAssertTrue(store.isPending("light.kitchen_ceiling"))
        store.resolve(requestID: "ec_1", ok: true)
        XCTAssertTrue(store.isPending("light.kitchen_ceiling"), "success waits for the state")

        // A change to something else does not confirm it.
        store.apply(EntityStateIn(snapshot: false, entities: [light("on", brightness: 63)]))
        XCTAssertTrue(store.isPending("light.kitchen_ceiling"))
        XCTAssertEqual(store.shown("light.kitchen_ceiling")?.state, "off")

        store.apply(EntityStateIn(snapshot: false, entities: [light("off", brightness: nil)]))
        XCTAssertFalse(store.isPending("light.kitchen_ceiling"))
        XCTAssertEqual(store.shown("light.kitchen_ceiling")?.state, "off")
        XCTAssertTrue(store.expire(now: t0.addingTimeInterval(10)).isEmpty, "nothing left to revert")
    }

    func testOptimisticThenFailure() {
        var store = EntityStore(states: [light()])
        store.applyOptimistic(requestID: "ec_1", entity: "light.kitchen_ceiling", action: "set", value: ["brightness": .number(20)], now: t0)
        XCTAssertEqual(store.shown("light.kitchen_ceiling")?.brightness, 20)
        store.resolve(requestID: "ec_1", ok: false)
        XCTAssertEqual(store.shown("light.kitchen_ceiling")?.brightness, 62, "reverted at once")
        XCTAssertFalse(store.isPending("light.kitchen_ceiling"))
    }

    func testOptimisticThenTimeout() {
        var store = EntityStore(states: [light()])
        store.applyOptimistic(requestID: "ec_1", entity: "light.kitchen_ceiling", action: "turn_off", value: nil, now: t0)
        XCTAssertTrue(store.expire(now: t0.addingTimeInterval(2.9)).isEmpty)
        XCTAssertEqual(store.shown("light.kitchen_ceiling")?.state, "off")
        XCTAssertEqual(store.expire(now: t0.addingTimeInterval(3)), ["light.kitchen_ceiling"])
        XCTAssertEqual(store.shown("light.kitchen_ceiling")?.state, "on", "back to what the gateway reported")
    }

    func testTwoRapidCommandsOnOneEntity() {
        var store = EntityStore(states: [light()])
        store.applyOptimistic(requestID: "ec_1", entity: "light.kitchen_ceiling", action: "set", value: ["brightness": .number(40)], now: t0)
        store.applyOptimistic(requestID: "ec_2", entity: "light.kitchen_ceiling", action: "set", value: ["brightness": .number(70)], now: t0.addingTimeInterval(0.5))
        XCTAssertEqual(store.shown("light.kitchen_ceiling")?.brightness, 70, "the newest command shows")

        // The first one lands: the second still shows, no flicker back to 40.
        store.apply(EntityStateIn(snapshot: false, entities: [light(brightness: 40)]))
        XCTAssertEqual(store.predictions.map(\.requestID), ["ec_2"])
        XCTAssertEqual(store.shown("light.kitchen_ceiling")?.brightness, 70)

        // The first guess's clock no longer matters; the second's does.
        XCTAssertTrue(store.expire(now: t0.addingTimeInterval(3.2)).isEmpty)
        store.apply(EntityStateIn(snapshot: false, entities: [light(brightness: 70.4)]))
        XCTAssertTrue(store.predictions.isEmpty)
        XCTAssertEqual(store.shown("light.kitchen_ceiling")?.brightness, 70.4)
    }

    func testConfirmingTheNewerCommandSettlesTheOlderOne() {
        var store = EntityStore(states: [lamp])
        store.applyOptimistic(requestID: "ec_1", entity: "switch.desk_lamp", action: "turn_on", value: nil, now: t0)
        store.applyOptimistic(requestID: "ec_2", entity: "switch.desk_lamp", action: "turn_off", value: nil, now: t0)
        XCTAssertEqual(store.shown("switch.desk_lamp")?.state, "off")
        store.apply(EntityStateIn(snapshot: false, entities: [lamp]))
        XCTAssertTrue(store.predictions.isEmpty, "a state matching the last guess settles every earlier one")
    }

    func testTransitionalStatesConfirmAndOtherEntitiesAreUntouched() {
        let door = EntityState(id: "cover.garage_door", state: "closed", attributes: ["position": .number(0)], capabilities: ["stop"], controllable: true, tier: .confirm)
        var store = EntityStore(states: [door, lamp])
        store.applyOptimistic(requestID: "ec_1", entity: "cover.garage_door", action: "open", value: nil, now: t0)
        store.applyOptimistic(requestID: "ec_2", entity: "switch.desk_lamp", action: "turn_on", value: nil, now: t0)
        XCTAssertEqual(store.shown("cover.garage_door")?.state, "opening")
        var moving = door
        moving.state = "opening"
        store.apply(EntityStateIn(snapshot: false, entities: [moving]))
        XCTAssertFalse(store.isPending("cover.garage_door"))
        XCTAssertTrue(store.isPending("switch.desk_lamp"))
        XCTAssertFalse(store.applyOptimistic(requestID: "ec_3", entity: "cover.garage_door", action: "stop", value: nil, now: t0),
                       "stop has nothing to guess")
    }

    func testUnavailableAndDisconnect() {
        var store = EntityStore(states: [light(), lamp])
        XCTAssertFalse(store.applyOptimistic(requestID: "ec_0", entity: "sensor.unknown", action: "turn_on", value: nil, now: t0))
        store.applyOptimistic(requestID: "ec_1", entity: "light.kitchen_ceiling", action: "turn_off", value: nil, now: t0)
        store.apply(EntityStateIn(snapshot: false, entities: [light(available: false)]))
        XCTAssertFalse(store.isPending("light.kitchen_ceiling"), "a device going away takes its guesses with it")
        XCTAssertFalse(store.applyOptimistic(requestID: "ec_2", entity: "light.kitchen_ceiling", action: "turn_off", value: nil, now: t0))

        store.applyOptimistic(requestID: "ec_3", entity: "switch.desk_lamp", action: "turn_on", value: nil, now: t0)
        store.markAllUnavailable()
        XCTAssertTrue(store.predictions.isEmpty)
        XCTAssertEqual(store.shown("switch.desk_lamp")?.available, false)
        XCTAssertEqual(store.shown("switch.desk_lamp")?.state, "off", "last values are kept")
        XCTAssertEqual(store.shown("light.kitchen_ceiling")?.brightness, 62)

        store.apply(EntityStateIn(snapshot: true, entities: [lamp]))
        XCTAssertEqual(store.shown("switch.desk_lamp")?.available, true, "the next snapshot brings it back")
        XCTAssertNil(store.shown("light.kitchen_ceiling"))
    }

    func testGuessesAreBounded() {
        var store = EntityStore(states: [light()])
        for index in 0 ..< (EntityStore.maxPredictions + 10) {
            store.applyOptimistic(requestID: "ec_\(index)", entity: "light.kitchen_ceiling", action: "set",
                                  value: ["brightness": .number(Double(index % 100))], now: t0)
        }
        XCTAssertEqual(store.predictions.count, EntityStore.maxPredictions)
        XCTAssertEqual(store.predictions.first?.requestID, "ec_10")
    }

    func testTapGateLetsOneToggleThroughPer300ms() {
        var gate = EntityTapGate()
        XCTAssertTrue(gate.allow("switch.desk_lamp", now: t0))
        XCTAssertFalse(gate.allow("switch.desk_lamp", now: t0.addingTimeInterval(0.1)))
        XCTAssertTrue(gate.allow("light.hall", now: t0.addingTimeInterval(0.1)), "per entity")
        XCTAssertTrue(gate.allow("switch.desk_lamp", now: t0.addingTimeInterval(0.31)))
        XCTAssertTrue(gate.allow("switch.desk_lamp", now: t0.addingTimeInterval(-60)), "a clock set back does not block")
    }
}

final class EntityControlTests: XCTestCase {
    private func state(
        _ id: String, _ value: String = "on", attributes: [String: JSONValue] = [:], capabilities: [String] = [],
        available: Bool = true, controllable: Bool = true, tier: EntityTier = .direct
    ) -> EntityState {
        EntityState(id: id, state: value, attributes: attributes, capabilities: capabilities, available: available,
                    controllable: controllable, tier: tier)
    }

    func testKinds() {
        let dimmer = state("light.kitchen_ceiling", capabilities: ["on_off", "brightness"])
        XCTAssertEqual(EntityControl.kind(for: dimmer, show: .auto), .slider(.brightness, toggle: true))
        XCTAssertEqual(EntityControl.kind(for: dimmer, show: .toggle), .toggle)
        XCTAssertEqual(EntityControl.kind(for: dimmer, show: .value), .indicator)
        XCTAssertEqual(EntityControl.kind(for: dimmer, show: .buttons), .buttons)
        XCTAssertEqual(EntityControl.kind(for: state("light.hall", capabilities: ["on_off"]), show: .slider), .toggle,
                       "no slider without the capability")
        XCTAssertEqual(EntityControl.kind(for: state("switch.desk_lamp"), show: .auto), .toggle)
        XCTAssertEqual(EntityControl.kind(for: state("fan.attic", capabilities: ["on_off", "percentage"]), show: .auto),
                       .slider(.percentage, toggle: true))
        let door = state("cover.garage_door", "closed", capabilities: ["position", "stop"])
        XCTAssertEqual(EntityControl.kind(for: door, show: .auto), .buttons)
        XCTAssertEqual(EntityControl.kind(for: door, show: .slider), .slider(.position, toggle: false))
        XCTAssertEqual(EntityControl.kind(for: state("climate.hallway", "heat"), show: .auto), .thermostat)
        XCTAssertEqual(EntityControl.kind(for: state("lock.front_door", "locked"), show: .auto), .lock)
        XCTAssertEqual(EntityControl.kind(for: state("alarm_control_panel.house", "disarmed"), show: .auto), .alarm)
        XCTAssertEqual(EntityControl.kind(for: state("binary_sensor.washer_leak", "off", controllable: false), show: .auto), .indicator)
        XCTAssertEqual(EntityControl.kind(for: state("sensor.water_flow", "3", controllable: false), show: .auto), .value)
        XCTAssertEqual(EntityControl.kind(for: state("vacuum.downstairs", "docked"), show: .auto), .value)
        XCTAssertEqual(EntityControl.kind(for: state("input_boolean.guest_mode"), show: .auto), .toggle)

        // Read-only and unavailable.
        XCTAssertEqual(EntityControl.kind(for: state("switch.water_main", controllable: false, tier: .locked), show: .auto), .indicator)
        XCTAssertEqual(EntityControl.kind(for: state("lock.front_door", "locked", controllable: false), show: .auto), .value)
        XCTAssertEqual(EntityControl.kind(for: state("light.hall", available: false), show: .auto), .unavailable)
        XCTAssertEqual(EntityControl.kind(for: nil, show: .auto), .unavailable)
    }

    func testToggleSendsTheExplicitOpposite() {
        XCTAssertEqual(EntityControl.toggle(state("switch.desk_lamp", "on")), EntityCommand(action: "turn_off"))
        XCTAssertEqual(EntityControl.toggle(state("switch.desk_lamp", "off")), EntityCommand(action: "turn_on"))
        XCTAssertEqual(EntityControl.toggle(state("switch.desk_lamp", "unknown")), EntityCommand(action: "turn_on"))
    }

    func testSlidersSendSet() {
        XCTAssertEqual(EntityControl.setLevel(.brightness, to: 40.4), EntityCommand(action: "set", value: ["brightness": .number(40)]))
        XCTAssertEqual(EntityControl.setLevel(.percentage, to: 140), EntityCommand(action: "set", value: ["percentage": .number(100)]))
        XCTAssertEqual(EntityControl.setLevel(.position, to: -3), EntityCommand(action: "set", value: ["position": .number(0)]))
        XCTAssertEqual(EntityControl.setLevel(.position, to: .nan), EntityCommand(action: "set", value: ["position": .number(0)]))
        XCTAssertEqual(EntityControl.level(.brightness, of: state("light.hall", "on")), 100, "on without a level reads as full")
        XCTAssertEqual(EntityControl.level(.brightness, of: state("light.hall", "off")), 0)
        XCTAssertEqual(EntityControl.level(.position, of: state("cover.garage_door", "open", attributes: ["position": .number(35)])), 35)
    }

    func testCoverButtons() {
        let titles = EntityControl.buttons(for: state("cover.garage_door", "closed", capabilities: ["stop"])).map(\.title)
        XCTAssertEqual(titles, ["Open", "Stop", "Close"])
        let noStop = EntityControl.buttons(for: state("cover.blind", "open"))
        XCTAssertEqual(noStop.map(\.command.action), ["open", "close"], "stop only with the stop capability")
        XCTAssertEqual(EntityControl.buttons(for: state("switch.desk_lamp")).map(\.command.action), ["turn_on", "turn_off"])
    }

    func testThermostatSteps() {
        let celsius = state("climate.hallway", "heat", attributes: [
            "target_temperature": .number(21), "unit": .string("°C"), "min": .number(7), "max": .number(21.5),
        ])
        XCTAssertEqual(EntityControl.stepTarget(celsius, up: true), EntityCommand(action: "set", value: ["target_temperature": .number(21.5)]))
        XCTAssertEqual(EntityControl.stepTarget(celsius, up: false), EntityCommand(action: "set", value: ["target_temperature": .number(20.5)]))
        var top = celsius
        top.attributes["target_temperature"] = .number(21.5)
        XCTAssertNil(EntityControl.stepTarget(top, up: true), "clamped at max")

        let fahrenheit = state("climate.hallway", "cool", attributes: ["target_temperature": .number(70), "unit": .string("°F")])
        XCTAssertEqual(EntityControl.stepTarget(fahrenheit, up: true), EntityCommand(action: "set", value: ["target_temperature": .number(71)]))
        let offGrid = state("climate.hallway", "heat", attributes: ["target_temperature": .number(20.3), "unit": .string("°C")])
        XCTAssertEqual(EntityControl.stepTarget(offGrid, up: true), EntityCommand(action: "set", value: ["target_temperature": .number(20.5)]),
                       "up to the next grid value")
        XCTAssertEqual(EntityControl.stepTarget(offGrid, up: false), EntityCommand(action: "set", value: ["target_temperature": .number(20)]),
                       "down to the previous grid value")
        let halfF = state("climate.hallway", "heat", attributes: ["target_temperature": .number(70.5), "unit": .string("°F")])
        XCTAssertEqual(EntityControl.stepTarget(halfF, up: true), EntityCommand(action: "set", value: ["target_temperature": .number(71)]))
        XCTAssertEqual(EntityControl.stepTarget(halfF, up: false), EntityCommand(action: "set", value: ["target_temperature": .number(70)]))

        // Outside the limits: the way further out does nothing, the other
        // goes to the nearest limit.
        let tooHot = state("climate.hallway", "heat", attributes: [
            "target_temperature": .number(32), "unit": .string("°C"), "min": .number(7), "max": .number(30),
        ])
        XCTAssertNil(EntityControl.stepTarget(tooHot, up: true))
        XCTAssertEqual(EntityControl.stepTarget(tooHot, up: false), EntityCommand(action: "set", value: ["target_temperature": .number(30)]))
        let tooCold = state("climate.hallway", "heat", attributes: [
            "target_temperature": .number(5), "unit": .string("°C"), "min": .number(7), "max": .number(30),
        ])
        XCTAssertNil(EntityControl.stepTarget(tooCold, up: false))
        XCTAssertEqual(EntityControl.stepTarget(tooCold, up: true), EntityCommand(action: "set", value: ["target_temperature": .number(7)]))
        var atMin = tooCold
        atMin.attributes["target_temperature"] = .number(7)
        XCTAssertNil(EntityControl.stepTarget(atMin, up: false))

        // Modes: the device's own list when it sends one.
        XCTAssertEqual(EntityControl.modes(for: celsius), EntityControl.hvacModes)
        var limited = celsius
        limited.attributes["hvac_modes"] = .array([.string("off"), .string("heat"), .number(3)])
        XCTAssertEqual(limited.hvacModes, ["off", "heat"])
        XCTAssertEqual(EntityControl.modes(for: limited), ["off", "heat"])
        limited.attributes["hvac_modes"] = .array([])
        XCTAssertEqual(EntityControl.modes(for: limited), EntityControl.hvacModes)
        XCTAssertNil(EntityControl.stepTarget(state("climate.hallway", "heat"), up: true), "no target, no steppers")
        XCTAssertEqual(EntityControl.setHVACMode("cool"), EntityCommand(action: "set", value: ["hvac_mode": .string("cool")]))
    }

    func testLockAndAlarm() {
        XCTAssertEqual(EntityControl.lockCommand(state("lock.front_door", "locked")), EntityCommand(action: "unlock"))
        XCTAssertEqual(EntityControl.lockCommand(state("lock.front_door", "unlocked")), EntityCommand(action: "lock"))
        XCTAssertEqual(EntityControl.lockCommand(state("lock.front_door", "jammed")), EntityCommand(action: "lock"))
        XCTAssertEqual(EntityControl.arm("night"), EntityCommand(action: "arm", value: ["mode": .string("night")]))
        XCTAssertEqual(EntityControl.disarm, EntityCommand(action: "disarm"))
        XCTAssertFalse(EntityControl.isArmed(state("alarm_control_panel.house", "disarmed")))
        XCTAssertFalse(EntityControl.isArmed(state("alarm_control_panel.house", "triggered")),
                       "sounding is not armed (contract v1.2), but it still offers Disarm")
        XCTAssertEqual(EntityControl.alarmControls(state("alarm_control_panel.house", "triggered"))?.buttons.map(\.title), ["Disarm"])
    }

    func testPredictions() {
        let lightState = state("light.kitchen_ceiling", "off")
        XCTAssertEqual(EntityControl.predict(lightState, action: "turn_on", value: ["brightness": .number(40)])?.attributes["brightness"], .number(40))
        XCTAssertEqual(EntityControl.predict(lightState, action: "set", value: ["brightness": .number(30)])?.state, "on")
        XCTAssertEqual(EntityControl.predict(state("climate.hallway", "heat"), action: "set", value: ["hvac_mode": .string("off")])?.accepts, ["off"])
        XCTAssertEqual(EntityControl.predict(state("alarm_control_panel.house", "disarmed"), action: "arm", value: ["mode": .string("home")])?.accepts,
                       ["arming", "pending", "armed_home"])
        XCTAssertNil(EntityControl.predict(lightState, action: "toggle", value: nil))
        XCTAssertNil(EntityControl.predict(lightState, action: "set", value: ["nonsense": .string("x")]))
    }

    func testReadoutsAndSpokenDescription() {
        let ceiling = EntityState(id: "light.kitchen_ceiling", name: "Kitchen ceiling", state: "on",
                                  attributes: ["brightness": .number(62)], capabilities: ["on_off", "brightness"], controllable: true)
        XCTAssertEqual(EntityControl.readout(ceiling), "on · 62%")
        XCTAssertEqual(EntityControl.spoken(name: "Kitchen ceiling", state: ceiling, id: ceiling.id), "Kitchen ceiling, light, on, 62 percent")
        XCTAssertEqual(EntityControl.spoken(name: "Hall", state: nil, id: "light.hall"), "Hall, light, unavailable")
        XCTAssertEqual(EntityControl.readout(state("sensor.outdoor", "11.4", attributes: ["unit": .string("°C")])), "11.4 °C")
        XCTAssertEqual(EntityControl.readout(state("sensor.humidity", "44", attributes: ["unit": .string("%")])), "44%")
        XCTAssertEqual(EntityControl.readout(state("climate.hallway", "heat_cool", attributes: ["temperature": .number(20.5), "unit": .string("°C")])),
                       "heat cool · 20.5 °C")
        XCTAssertEqual(EntityControl.readout(state("cover.garage_door", "open", attributes: ["position": .number(40)])), "open · 40%")
        XCTAssertEqual(EntityControl.readout(state("alarm_control_panel.house", "armed_home")), "armed, home")

        let leak = state("binary_sensor.washer_leak", "on", attributes: ["device_class": .string("moisture")], controllable: false)
        XCTAssertEqual(EntityControl.readout(leak), "leak")
        XCTAssertTrue(EntityControl.isAlert(leak))
        var dry = leak
        dry.state = "off"
        XCTAssertEqual(EntityControl.readout(dry), "dry")
        XCTAssertFalse(EntityControl.isAlert(dry))
        XCTAssertTrue(EntityControl.isAlert(state("lock.front_door", "jammed")))
        XCTAssertFalse(EntityControl.isAlert(state("binary_sensor.door", "on", attributes: ["device_class": .string("door")])))

        XCTAssertEqual(EntityControl.displayName(label: "Ceiling", state: ceiling, id: ceiling.id), "Ceiling", "the node's label wins")
        // Contract v1.1: a label that differs from the gateway's name shows
        // the name too, and VoiceOver reads both.
        XCTAssertEqual(EntityControl.secondaryName(label: "Ceiling", state: ceiling), "Kitchen ceiling")
        XCTAssertNil(EntityControl.secondaryName(label: "Kitchen ceiling", state: ceiling))
        XCTAssertNil(EntityControl.secondaryName(label: nil, state: ceiling))
        XCTAssertNil(EntityControl.secondaryName(label: "Ceiling", state: EntityState.unknown(id: ceiling.id)))
        XCTAssertEqual(EntityControl.spoken(name: "Ceiling", secondary: "Kitchen ceiling", state: ceiling, id: ceiling.id),
                       "Ceiling (Kitchen ceiling), light, on, 62 percent")
        XCTAssertEqual(EntityControl.displayName(label: nil, state: ceiling, id: ceiling.id), "Kitchen ceiling")
        XCTAssertEqual(EntityControl.temperatureStep(unit: "°F"), 1)
        XCTAssertEqual(EntityControl.temperatureStep(unit: nil), 0.5)
    }
}

final class EntityPromptTests: XCTestCase {
    private let openDoor = EntityCommand(action: "open")

    private func needs(_ kind: EntityNeeds, prompt: String? = "Open Garage door?", token: String? = "ct_1") -> EntityResultIn {
        EntityResultIn(requestID: "ec_2", entity: "cover.garage_door", ok: false, needs: kind, prompt: prompt, confirmToken: token)
    }

    func testConfirmUsesTheGatewaysWordsAndResendsTheSameCommand() {
        guard case .ask(let prompt) = EntityControl.step(for: needs(.confirm), entity: "cover.garage_door", command: openDoor, attempt: 0)
        else { return XCTFail("expected a prompt") }
        XCTAssertEqual(prompt.text, "Open Garage door?", "verbatim")
        XCTAssertEqual(prompt.needs, .confirm)
        XCTAssertEqual(prompt.command, openDoor)
        XCTAssertEqual(prompt.entity, "cover.garage_door")
        XCTAssertEqual(prompt.token, "ct_1")
        XCTAssertEqual(prompt.attempt, 1)
        XCTAssertEqual(prompt.confirmTitle, "Open")
        XCTAssertEqual(prompt.id, "ec_2")
    }

    func testAnExpiredTokenAsksOnceMore() {
        guard case .ask(let again) = EntityControl.step(for: needs(.confirm), entity: "cover.garage_door", command: openDoor, attempt: 1)
        else { return XCTFail("expected the prompt again") }
        XCTAssertEqual(again.attempt, 2)
        XCTAssertEqual(EntityControl.step(for: needs(.confirm), entity: "cover.garage_door", command: openDoor, attempt: 2),
                       .failed("Not confirmed in time"))
    }

    func testCodePromptAndOddAnswers() {
        guard case .ask(let code) = EntityControl.step(
            for: needs(.code, prompt: "Enter the code to disarm House alarm."), entity: "alarm_control_panel.house",
            command: EntityControl.disarm, attempt: 0)
        else { return XCTFail("expected a code prompt") }
        XCTAssertEqual(code.needs, .code)
        XCTAssertEqual(code.confirmTitle, "Disarm")

        guard case .ask(let blank) = EntityControl.step(for: needs(.confirm, prompt: " "), entity: "lock.front_door",
                                                        command: EntityCommand(action: "unlock"), attempt: 0)
        else { return XCTFail("expected a prompt") }
        XCTAssertEqual(blank.text, "Confirm: lock.front_door?", "never the node's label")
        guard case .ask(let named) = EntityControl.step(for: needs(.confirm, prompt: nil), entity: "lock.front_door", name: "Front door",
                                                        command: EntityCommand(action: "unlock"), attempt: 0)
        else { return XCTFail("expected a prompt") }
        XCTAssertEqual(named.text, "Confirm: Front door?", "the gateway's name")

        XCTAssertEqual(EntityControl.step(for: needs(.confirm, token: nil), entity: "lock.front_door", command: openDoor, attempt: 0),
                       .failed("Could not be confirmed"))
        XCTAssertEqual(EntityControl.step(for: EntityResultIn(requestID: "ec_1", entity: "x.y", ok: true), entity: "x.y", command: openDoor, attempt: 0),
                       .done)
        let denied = EntityResultIn(requestID: "ec_1", entity: "lock.front_door", ok: false, code: "denied", error: "policy says no")
        XCTAssertEqual(EntityControl.step(for: denied, entity: "lock.front_door", command: openDoor, attempt: 0), .failed("Not allowed"))
        let other = EntityResultIn(requestID: "ec_1", entity: "lock.front_door", ok: false, code: "brand_new", error: "Something new went wrong")
        XCTAssertEqual(other.shortMessage, "Something new went wrong")
    }
}
