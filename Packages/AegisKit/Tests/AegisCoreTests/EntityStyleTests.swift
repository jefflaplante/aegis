import XCTest
@testable import AegisCore

// Entity node `icon`, `style` and `control` (home contract v1.8): parsing,
// the style `auto` picks from the room, what a tap on a tile or pill
// sends, and the thermostat's drag scale.

private func node(_ json: String) throws -> SceneNode {
    let value = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
    return try XCTUnwrap(SceneNode(value))
}

private func spec(_ props: String) throws -> EntityNodeSpec {
    try XCTUnwrap(EntityNodeSpec(try node(#"{"type": "entity", "entity": "light.guest_room"\#(props)}"#)))
}

private func device(
    _ id: String, state: String, attributes: [String: JSONValue] = [:], capabilities: [String] = [],
    available: Bool = true, controllable: Bool = true, tier: EntityTier = .direct
) -> EntityState {
    EntityState(
        id: id, name: "Device", state: state, attributes: attributes, capabilities: capabilities,
        available: available, controllable: controllable, tier: tier)
}

final class EntityStyleTests: XCTestCase {
    // MARK: Parsing

    func testAbsentPropsAreTheDefaults() throws {
        let plain = try spec("")
        XCTAssertNil(plain.icon)
        XCTAssertEqual(plain.style, .auto)
        XCTAssertEqual(plain.control, .standard)
    }

    func testPropsParse() throws {
        let all = try spec(#", "icon": "pendant", "style": "tile", "control": "classic", "label": "Lamp""#)
        XCTAssertEqual(all.icon, .pendant)
        XCTAssertEqual(all.style, .tile)
        XCTAssertEqual(all.control, .classic)
        XCTAssertEqual(all.label, "Lamp", "label stays the name override")
        XCTAssertEqual(try spec(#", "control": "default""#).control, .standard)
        for style in EntityStyle.allCases {
            XCTAssertEqual(try spec(#", "style": "\#(style.rawValue)""#).style, style)
        }
    }

    /// A newer gateway's value, or a wrong type, reads as absent.
    func testUnknownValuesFallBack() throws {
        let odd = try spec(#", "icon": "lamp", "style": "card", "control": "modern""#)
        XCTAssertNil(odd.icon, "an unknown icon name falls back to the automatic icon")
        XCTAssertEqual(odd.style, .auto)
        XCTAssertEqual(odd.control, .standard)
        let wrong = try spec(#", "icon": 3, "style": true, "control": ["classic"]"#)
        XCTAssertNil(wrong.icon)
        XCTAssertEqual(wrong.style, .auto)
        XCTAssertEqual(wrong.control, .standard)
        XCTAssertNil(try spec(#", "icon": "Bulb""#).icon, "names are lower case")
    }

    /// The contract's list (Conduit `surface.EntityIcons`), in its order.
    func testIconNamesAreTheContracts() {
        let contract = "bulb pendant plug cup tv speaker sofa bed car garage door lock shield thermo fan blinds drop bolt washer tree gauge sparkles play"
        XCTAssertEqual(EntityIconName.allCases.map(\.rawValue).joined(separator: " "), contract)
        XCTAssertEqual(EntityStyle.allCases.map(\.rawValue), ["auto", "rows", "dense", "tile", "pill"])
        XCTAssertEqual(EntityControlSet.allCases.map(\.rawValue), ["default", "classic"])
    }

    func testIconSymbols() {
        for name in EntityIconName.allCases {
            XCTAssertFalse(name.symbol(active: true).isEmpty)
            XCTAssertFalse(name.symbol(active: false).isEmpty)
        }
        XCTAssertEqual(EntityIconName.bulb.symbol(active: true), "lightbulb.fill")
        XCTAssertEqual(EntityIconName.bulb.symbol(active: false), "lightbulb")
        XCTAssertEqual(EntityIconName.garage.symbol(active: true), "door.garage.open")
        XCTAssertEqual(EntityIconName.sparkles.symbol(active: true), EntityIconName.sparkles.symbol(active: false))
    }

    // MARK: auto

    func testANamedStyleIsKeptWhateverTheRoom() {
        let cramped = EntitySpace(width: 40, height: 10, count: 30, columns: 1)
        for style in [EntityStyle.rows, .dense, .tile, .pill] {
            XCTAssertEqual(style.resolved(in: cramped), style)
            XCTAssertEqual(style.resolved(in: EntitySpace()), style)
        }
    }

    func testAutoIsRowsWhenThereIsRoom() {
        XCTAssertEqual(EntityStyle.auto.resolved(in: EntitySpace()), .rows, "nothing known yet")
        XCTAssertEqual(EntityStyle.auto.resolved(in: EntitySpace(width: 320, count: 4)), .rows)
        XCTAssertEqual(EntityStyle.auto.resolved(in: EntitySpace(width: 220, count: 1)), .rows, "at the threshold")
        XCTAssertEqual(EntityStyle.auto.resolved(in: EntitySpace(width: 300, height: 380, count: 5)), .rows, "76 each")
        // Eleven devices in two columns are six lines: not a crowd.
        XCTAssertEqual(EntityStyle.auto.resolved(in: EntitySpace(width: 260, count: 11, columns: 2)), .rows)
    }

    func testAutoIsDenseWhenNarrowShortOrCrowded() {
        XCTAssertEqual(EntityStyle.auto.resolved(in: EntitySpace(width: 219, count: 1)), .dense, "narrow")
        XCTAssertEqual(EntityStyle.auto.resolved(in: EntitySpace(width: 132, count: 1)), .dense, "at the pill threshold")
        XCTAssertEqual(EntityStyle.auto.resolved(in: EntitySpace(width: 320, height: 315, count: 5)), .dense, "63 each")
        XCTAssertEqual(EntityStyle.auto.resolved(in: EntitySpace(width: 320, height: 260, count: 5)), .dense, "52 each")
        XCTAssertEqual(EntityStyle.auto.resolved(in: EntitySpace(width: 320, count: 8)), .dense, "eight lines")
        XCTAssertEqual(EntityStyle.auto.resolved(in: EntitySpace(width: 320, count: 7)), .rows, "seven are not")
        XCTAssertEqual(EntityStyle.auto.resolved(in: EntitySpace(width: 260, count: 16, columns: 2)), .dense)
        XCTAssertEqual(EntityStyle.auto.resolved(in: EntitySpace(count: 12)), .dense, "before the width is measured")
    }

    func testAutoIsAPillWhenVeryNarrowOrVeryShort() {
        XCTAssertEqual(EntityStyle.auto.resolved(in: EntitySpace(width: 131, count: 1)), .pill)
        XCTAssertEqual(EntityStyle.auto.resolved(in: EntitySpace(width: 320, height: 28, count: 1)), .pill)
        XCTAssertEqual(EntityStyle.auto.resolved(in: EntitySpace(width: 320, height: 120, count: 4)), .pill, "30 each")
        XCTAssertEqual(EntityStyle.auto.resolved(in: EntitySpace(width: 320, height: 255, count: 5)), .pill, "51 each")
        // Columns give each line more height.
        XCTAssertEqual(EntityStyle.auto.resolved(in: EntitySpace(width: 320, height: 152, count: 4, columns: 2)), .rows)
    }

    /// A touch screen keeps 44 point controls, so each style needs more
    /// room there than with a pointer.
    func testAutoNeedsMoreRoomOnATouchScreen() {
        func touch(_ width: Double, height: Double? = nil, count: Int = 1) -> EntityStyle {
            EntityStyle.auto.resolved(in: EntitySpace(width: width, height: height, count: count, touch: true))
        }
        XCTAssertEqual(touch(350), .rows, "a phone's full width")
        XCTAssertEqual(touch(260), .rows, "at the threshold")
        XCTAssertEqual(touch(259), .dense)
        XCTAssertEqual(touch(180), .dense, "at the pill threshold")
        XCTAssertEqual(touch(165), .pill, "half a phone: a pill, where a pointer gets a dense line")
        XCTAssertEqual(EntityStyle.auto.resolved(in: EntitySpace(width: 165)), .dense)
        XCTAssertEqual(touch(350, height: 170, count: 3), .pill, "57 each: under a touch line")
        XCTAssertEqual(EntityStyle.auto.resolved(in: EntitySpace(width: 350, height: 170, count: 3)), .dense)
        XCTAssertEqual(touch(350, height: 186, count: 3), .dense, "62 each")
        XCTAssertEqual(touch(350, height: 270, count: 3), .rows, "90 each")
        XCTAssertEqual(touch(350, count: 8), .dense, "a crowd is a crowd on any screen")
    }

    /// Larger text makes every style larger, so the same room gives a
    /// shorter style.
    func testAutoNeedsMoreRoomWithLargerText() {
        func large(_ width: Double, height: Double? = nil, count: Int = 1) -> EntityStyle {
            EntityStyle.auto.resolved(in: EntitySpace(width: width, height: height, count: count, scale: 1.3))
        }
        XCTAssertEqual(large(286), .rows, "220 x 1.3")
        XCTAssertEqual(large(285), .dense)
        XCTAssertEqual(large(171), .pill, "under 132 x 1.3")
        XCTAssertEqual(large(400, height: 170, count: 3), .pill, "57 each, a dense line now needs 67.6")
        XCTAssertEqual(large(400, height: 204, count: 3), .dense, "68 each")
        XCTAssertEqual(EntityStyle.auto.resolved(in: EntitySpace(width: 400, scale: 0)), .rows, "no scale reads as 1")
        XCTAssertEqual(EntityStyle.auto.resolved(in: EntitySpace(width: 400, scale: .nan)), .rows)
    }

    func testAutoNeverPicksATile() {
        for width in stride(from: 20.0, through: 900, by: 20) {
            for height in [nil, 20.0, 72, 80, 200, 600] as [Double?] {
                for count in [1, 2, 6, 9, 30] {
                    let picked = EntityStyle.auto.resolved(
                        in: EntitySpace(width: width, height: height, count: count, columns: 2))
                    XCTAssertNotEqual(picked, .tile)
                    XCTAssertNotEqual(picked, .auto)
                }
            }
        }
    }

    func testOddSpacesAreHarmless() {
        XCTAssertEqual(EntitySpace(count: 0, columns: 0).lines, 1)
        XCTAssertEqual(EntitySpace(count: 5, columns: 2).lines, 3)
        XCTAssertEqual(EntityStyle.auto.resolved(in: EntitySpace(width: 300, height: 0, count: -3, columns: -1)), .rows)
    }

    // MARK: Taps

    private let lamp = device(
        "light.guest_room", state: "on", attributes: ["brightness": .number(40)], capabilities: ["on_off", "brightness"])

    func testTapTogglesLightsAndSwitches() {
        XCTAssertEqual(
            EntityControl.tap(shown: lamp, reported: lamp, show: .auto, busy: false),
            .command(EntityCommand(action: "turn_off")))
        let plug = device("switch.guest_plug", state: "off", capabilities: ["on_off"])
        XCTAssertEqual(
            EntityControl.tap(shown: plug, reported: plug, show: .auto, busy: false),
            .command(EntityCommand(action: "turn_on")))
        XCTAssertEqual(
            EntityControl.tap(shown: plug, reported: plug, show: .buttons, busy: false),
            .command(EntityCommand(action: "turn_on")), "never `toggle`")
    }

    func testTapOnALockOrCoverUsesWhatTheGatewayReported() {
        let locked = device("lock.guest_door", state: "locked", capabilities: ["lock"], tier: .confirm)
        var guess = locked
        guess.state = "unlocking"
        XCTAssertEqual(
            EntityControl.tap(shown: guess, reported: locked, show: .auto, busy: false),
            .command(EntityCommand(action: "unlock")))
        XCTAssertEqual(EntityControl.tap(shown: guess, reported: locked, show: .auto, busy: true), .none, "waits")
        let door = device("cover.guest_blind", state: "open", attributes: ["position": .number(100)], capabilities: ["position", "stop"])
        XCTAssertEqual(
            EntityControl.tap(shown: door, reported: door, show: .auto, busy: false),
            .command(EntityCommand(action: "close")))
        XCTAssertEqual(
            EntityControl.tap(shown: door, reported: door, show: .slider, busy: false),
            .command(EntityCommand(action: "close")))
        var closed = door
        closed.state = "closed"
        XCTAssertEqual(
            EntityControl.tap(shown: closed, reported: closed, show: .auto, busy: false),
            .command(EntityCommand(action: "open")))
    }

    func testTapRunsAScene() {
        let scene = device("scene.guest_evening", state: "idle", capabilities: ["run"], tier: .confirm)
        XCTAssertEqual(EntityControl.tap(shown: scene, reported: scene, show: .auto, busy: false), .command(EntityControl.run))
        XCTAssertEqual(EntityControl.tap(shown: scene, reported: scene, show: .auto, busy: true), .none)
    }

    func testTapOpensTheCardForAThermostatAndAnAlarm() {
        let stat = device("climate.guest_room", state: "heat", attributes: ["target_temperature": .number(20)], capabilities: ["target_temperature"])
        XCTAssertEqual(EntityControl.tap(shown: stat, reported: stat, show: .auto, busy: false), .detail)
        let alarm = device("alarm_control_panel.guest", state: "disarmed", capabilities: ["arm"], tier: .confirm)
        XCTAssertEqual(EntityControl.tap(shown: alarm, reported: alarm, show: .auto, busy: false), .detail)
        XCTAssertEqual(EntityControl.tap(shown: alarm, reported: alarm, show: .auto, busy: true), .none)
    }

    func testTapDoesNothingForSensorsAndDevicesThatTakeNoCommands() {
        let sensor = device("sensor.guest_temp", state: "19.5", controllable: false)
        XCTAssertEqual(EntityControl.tap(shown: sensor, reported: sensor, show: .auto, busy: false), .none)
        let leak = device("binary_sensor.guest_leak", state: "off", controllable: false)
        XCTAssertEqual(EntityControl.tap(shown: leak, reported: leak, show: .auto, busy: false), .none)
        var readOnly = lamp
        readOnly.controllable = false
        XCTAssertEqual(EntityControl.tap(shown: readOnly, reported: readOnly, show: .auto, busy: false), .none)
        var gone = lamp
        gone.available = false
        XCTAssertEqual(EntityControl.tap(shown: gone, reported: gone, show: .auto, busy: false), .none)
        XCTAssertEqual(EntityControl.tap(shown: nil, reported: nil, show: .auto, busy: false), .none)
        XCTAssertEqual(EntityControl.tap(shown: lamp, reported: lamp, show: .value, busy: false), .none, "show: value")
    }

    func testWhichDevicesHaveACard() {
        XCTAssertTrue(EntityControl.hasDetail(lamp, show: .auto), "a level")
        XCTAssertFalse(EntityControl.hasDetail(lamp, show: .toggle))
        XCTAssertFalse(EntityControl.hasDetail(device("switch.guest_plug", state: "on", capabilities: ["on_off"]), show: .auto))
        XCTAssertTrue(EntityControl.hasDetail(
            device("cover.guest_blind", state: "open", capabilities: ["position", "stop"]), show: .auto))
        XCTAssertFalse(EntityControl.hasDetail(device("cover.guest_gate", state: "open"), show: .auto), "open and close only")
        XCTAssertTrue(EntityControl.hasDetail(
            device("climate.guest_room", state: "heat", capabilities: ["target_temperature"]), show: .auto))
        XCTAssertTrue(EntityControl.hasDetail(
            device("alarm_control_panel.guest", state: "disarmed", capabilities: ["arm"]), show: .auto))
        XCTAssertFalse(EntityControl.hasDetail(device("lock.guest_door", state: "locked", capabilities: ["lock"]), show: .auto))
        XCTAssertFalse(EntityControl.hasDetail(device("sensor.guest_temp", state: "19.5", controllable: false), show: .auto))
        XCTAssertFalse(EntityControl.hasDetail(nil, show: .auto))
    }

    func testShortValues() {
        XCTAssertEqual(EntityControl.shortValue(lamp), "40%")
        var off = lamp
        off.state = "off"
        XCTAssertEqual(EntityControl.shortValue(off), "off")
        let stat = device(
            "climate.guest_room", state: "heat",
            attributes: ["target_temperature": .number(20.5), "temperature": .number(19.8), "unit": .string("°C")])
        XCTAssertEqual(EntityControl.shortValue(stat), "20.5°", "the target, not the reading")
        let sensor = device(
            "sensor.guest_temp", state: "17.4375", attributes: ["unit": .string("°C")], controllable: false)
        XCTAssertEqual(EntityControl.shortValue(sensor, sigDigits: 3), "17.4 °C")
        XCTAssertEqual(EntityControl.shortValue(device("cover.guest_blind", state: "open", attributes: ["position": .number(40)])), "40%")
        var gone = lamp
        gone.available = false
        XCTAssertEqual(EntityControl.shortValue(gone), "\u{2014}")
        XCTAssertEqual(EntityControl.shortValue(nil), "\u{2014}")
        XCTAssertEqual(EntityControl.degrees(21), "21°")
    }

    // MARK: Thermostat scale

    private let hallway = device(
        "climate.guest_room", state: "heat",
        attributes: ["target_temperature": .number(20.5), "temperature": .number(19.8), "unit": .string("°C"),
                     "min": .number(7), "max": .number(30)],
        capabilities: ["target_temperature", "hvac_mode"])

    func testScaleMapsBothWays() throws {
        let scale = try XCTUnwrap(EntityControl.thermostatScale(hallway))
        XCTAssertEqual(scale.low, 7)
        XCTAssertEqual(scale.high, 30)
        XCTAssertEqual(scale.step, 0.5)
        XCTAssertEqual(scale.fraction(of: 7), 0)
        XCTAssertEqual(scale.fraction(of: 30), 1)
        XCTAssertEqual(scale.fraction(of: 18.5), 0.5, accuracy: 1e-9)
        XCTAssertEqual(scale.fraction(of: 2), 0, "a reading below the range sits at the end")
        XCTAssertEqual(scale.fraction(of: 44), 1)
        XCTAssertEqual(scale.value(at: 0), 7)
        XCTAssertEqual(scale.value(at: 1), 30)
        XCTAssertEqual(scale.value(at: 0.5), 18.5)
        XCTAssertEqual(scale.value(at: 0.51), 18.5, "on the half-degree grid")
        XCTAssertEqual(scale.value(at: 0.53), 19)
        XCTAssertEqual(scale.value(at: -4), 7, "within the device's limits")
        XCTAssertEqual(scale.value(at: 9), 30)
        XCTAssertEqual(scale.value(at: .nan), 7)
    }

    func testFahrenheitStepsByWholeDegrees() throws {
        var stat = hallway
        stat.attributes["unit"] = .string("°F")
        stat.attributes["min"] = .number(45)
        stat.attributes["max"] = .number(90)
        let scale = try XCTUnwrap(EntityControl.thermostatScale(stat))
        XCTAssertEqual(scale.value(at: 0.5), 68, "67.5 rounds to a whole degree")
    }

    func testNoScaleWithoutLimitsOrASingleTarget() {
        var noLimits = hallway
        noLimits.attributes["min"] = nil
        XCTAssertNil(EntityControl.thermostatScale(noLimits))
        var flat = hallway
        flat.attributes["max"] = .number(7)
        XCTAssertNil(EntityControl.thermostatScale(flat))
        var pair = hallway
        pair.attributes["target_temperature"] = nil
        pair.attributes["target_low"] = .number(18)
        pair.attributes["target_high"] = .number(24)
        XCTAssertNil(EntityControl.thermostatScale(pair), "a low and high pair keeps the stepper")
    }

    // MARK: A drag is one command

    private let t0 = Date(timeIntervalSince1970: 3_000_000)

    private func sentTarget(_ item: (entity: String, command: EntityCommand)?) -> Double? {
        item?.command.value?["target_temperature"]?.numberValue
    }

    func testADragIsShownAtOnceAndSentOnceAfterTheDelay() {
        let store = EntityStore(states: [hallway])
        var drafts = ThermostatDrafts()
        XCTAssertTrue(drafts.set(hallway, target: 22.26, now: t0))
        XCTAssertEqual(drafts.applied(to: hallway).targetTemperature, 22.5, "snapped and shown")
        XCTAssertTrue(drafts.due(now: t0.addingTimeInterval(0.5), store: store).isEmpty)
        let sent = drafts.due(now: t0.addingTimeInterval(0.61), store: store)
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sentTarget(sent.first), 22.5)
        XCTAssertTrue(drafts.isEmpty)
    }

    func testADragThenAPressIsStillOneCommand() {
        let store = EntityStore(states: [hallway])
        var drafts = ThermostatDrafts()
        XCTAssertTrue(drafts.set(hallway, target: 23, now: t0))
        XCTAssertTrue(drafts.press(hallway, up: true, now: t0.addingTimeInterval(0.3)))
        XCTAssertTrue(drafts.due(now: t0.addingTimeInterval(0.7), store: store).isEmpty, "the press restarted the wait")
        let sent = drafts.due(now: t0.addingTimeInterval(0.95), store: store)
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sentTarget(sent.first), 23.5)
    }

    func testADragRespectsTheLimitsAndIgnoresNoChange() {
        var drafts = ThermostatDrafts()
        XCTAssertTrue(drafts.set(hallway, target: 99, now: t0))
        XCTAssertEqual(drafts.target(for: hallway.id), 30)
        XCTAssertTrue(drafts.set(hallway, target: -5, now: t0))
        XCTAssertEqual(drafts.target(for: hallway.id), 7)
        var fresh = ThermostatDrafts()
        XCTAssertFalse(fresh.set(hallway, target: 20.6, now: t0), "snaps back to the target shown")
        XCTAssertFalse(fresh.set(hallway, target: .nan, now: t0))
        XCTAssertTrue(fresh.isEmpty)
        var pair = hallway
        pair.attributes["target_temperature"] = nil
        XCTAssertFalse(fresh.set(pair, target: 21, now: t0), "no single target")
    }

    /// Let go where the device already is: nothing is sent.
    func testADragBackToTheReportedTargetSendsNothing() {
        let store = EntityStore(states: [hallway])
        var drafts = ThermostatDrafts()
        XCTAssertTrue(drafts.set(hallway, target: 24, now: t0))
        XCTAssertTrue(drafts.set(hallway, target: 20.5, now: t0.addingTimeInterval(0.2)))
        XCTAssertTrue(drafts.due(now: t0.addingTimeInterval(1), store: store).isEmpty)
        XCTAssertTrue(drafts.isEmpty)
    }
}
