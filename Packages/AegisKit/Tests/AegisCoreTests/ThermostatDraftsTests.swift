import XCTest
@testable import AegisCore

// Thermostat − and +: presses add up on screen and go out as one `set`
// 600 ms after the last one.

private let t0 = Date(timeIntervalSince1970: 3_000_000)

private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

final class ThermostatDraftsTests: XCTestCase {
    private let hallway = EntityState(
        id: "climate.hallway", name: "Hallway", state: "heat",
        attributes: ["target_temperature": .number(21), "unit": .string("°C"), "min": .number(7), "max": .number(22)],
        capabilities: ["target_temperature"], controllable: true)

    private func target(_ command: EntityCommand?) -> Double? { command?.value?["target_temperature"]?.numberValue }

    func testThreeQuickPressesAreOneCommandOfThreeSteps() {
        var roomy = hallway
        roomy.attributes["max"] = .number(30)
        let store = EntityStore(states: [roomy])
        var drafts = ThermostatDrafts()
        XCTAssertTrue(drafts.press(roomy, up: true, now: t0))
        XCTAssertTrue(drafts.press(roomy, up: true, now: at(0.1)))
        XCTAssertTrue(drafts.press(roomy, up: true, now: at(0.2)))
        XCTAssertEqual(drafts.target(for: roomy.id), 22.5, "shown at once")
        XCTAssertEqual(drafts.applied(to: roomy).targetTemperature, 22.5)
        XCTAssertTrue(drafts.due(now: at(0.7), store: store).isEmpty, "600 ms after the last press, not the first")
        let sent = drafts.due(now: at(0.85), store: store)
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent.first?.entity, roomy.id)
        XCTAssertEqual(target(sent.first?.command), 22.5, "+3 steps of 0.5 in one command")
        XCTAssertNil(drafts.target(for: roomy.id), "cleared once sent")
    }

    func testPressesStopAtTheLimit() {
        let store = EntityStore(states: [hallway])
        var drafts = ThermostatDrafts()
        XCTAssertTrue(drafts.press(hallway, up: true, now: t0))
        XCTAssertTrue(drafts.press(hallway, up: true, now: at(0.1)))
        XCTAssertFalse(drafts.press(hallway, up: true, now: at(0.2)), "max is 22")
        XCTAssertEqual(drafts.target(for: hallway.id), 22)
        XCTAssertEqual(drafts.due(now: at(0.75), store: store).map { target($0.command) }, [22])
    }

    func testPressWaitPressIsTwoCommands() {
        let store = EntityStore(states: [hallway])
        var drafts = ThermostatDrafts()
        drafts.press(hallway, up: false, now: t0)
        XCTAssertEqual(drafts.due(now: at(0.6), store: store).map { target($0.command) }, [20.5])
        var moved = hallway
        moved.attributes["target_temperature"] = .number(20.5)
        drafts.press(moved, up: false, now: at(1))
        XCTAssertEqual(drafts.due(now: at(1.65), store: store).map { target($0.command) }, [20])
    }

    func testClampingAndNoOps() {
        var atMax = hallway
        atMax.attributes["target_temperature"] = .number(22)
        var drafts = ThermostatDrafts()
        XCTAssertFalse(drafts.press(atMax, up: true, now: t0), "already at max")
        XCTAssertTrue(drafts.isEmpty)

        // Up then down ends where it started: nothing to send.
        let store = EntityStore(states: [hallway])
        drafts.press(hallway, up: true, now: t0)
        drafts.press(hallway, up: false, now: at(0.1))
        XCTAssertEqual(drafts.target(for: hallway.id), 21)
        XCTAssertTrue(drafts.due(now: at(1), store: store).isEmpty)
        XCTAssertTrue(drafts.isEmpty)
    }

    func testOfflineOrUnavailableClearsIt() {
        var drafts = ThermostatDrafts()
        drafts.press(hallway, up: true, now: t0)
        var store = EntityStore(states: [hallway])
        drafts.prune(store: store)
        XCTAssertNotNil(drafts.target(for: hallway.id), "kept while the device is fine")
        store.markAllUnavailable()
        drafts.prune(store: store)
        XCTAssertTrue(drafts.isEmpty)

        drafts.press(hallway, up: true, now: t0)
        drafts.prune(store: EntityStore())
        XCTAssertTrue(drafts.isEmpty, "gone from the snapshot")

        drafts.press(hallway, up: true, now: t0)
        drafts.removeAll()
        XCTAssertTrue(drafts.due(now: at(5), store: EntityStore(states: [hallway])).isEmpty)
    }
}
