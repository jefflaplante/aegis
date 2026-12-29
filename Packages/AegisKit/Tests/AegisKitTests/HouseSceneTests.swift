import AegisCore
import AegisHouse
import XCTest
@testable import AegisKit

/// What the devices of the invented house do to its drawing.
@MainActor
final class HouseSceneTests: XCTestCase {
    private let made = HouseModel(SampleHouse.plan)

    private func scene(live: Bool = true, _ change: (inout [String: EntityState]) -> Void = { _ in }) -> HouseScene {
        var contents = HouseContents()
        contents.take(HouseStateIn(plan: "p", rev: 1, placements: DemoHouse.placements(in: made), automations: DemoHouse.automations))
        var states = Dictionary(uniqueKeysWithValues: (DemoEntities.snapshot.entities + DemoHouse.entities).map { ($0.id, $0) })
        change(&states)
        return HouseScene(model: made, contents: contents, states: { states[$0] }, live: live)
    }

    func testEveryDemoDeviceIsInItsRoom() {
        let s = scene()
        XCTAssertEqual(s.devices.count, 14)
        XCTAssertEqual(s.device("light.loft")?.spot.room, made.room(named: "Loft")?.id)
        XCTAssertTrue(s.devices.allSatisfy { $0.state != nil }, "\(s.devices.filter { $0.state == nil }.map(\.id))")
    }

    func testALampLightsOnlyItsRoom() {
        let show = scene().show(in: made, .init())
        XCTAssertEqual(show.lamps.first { $0.id == "light.den" }?.room, made.room(named: "Den")?.id)
        XCTAssertEqual(show.lamps.first { $0.id == "light.den" }?.level ?? 0, 0.8, accuracy: 0.001)
        XCTAssertEqual(show.lamps.first { $0.id == "light.workshop" }?.level, 0)
    }

    func testNothingOldIsShownAsThePresent() {
        let s = scene(live: false), show = s.show(in: made, .init())
        XCTAssertTrue(show.lamps.allSatisfy { $0.level == 0 })
        XCTAssertTrue(show.fans.allSatisfy { $0.speed == 0 })
        XCTAssertTrue(show.pulses.isEmpty)
        XCTAssertTrue(show.badges.allSatisfy { $0.look.opacity < 1 })
        XCTAssertTrue(show.covers.allSatisfy(\.faint))
        XCTAssertEqual(s.device("light.den")?.status, "not connected")
    }

    func testUnavailableLooksUnavailable() {
        let d = scene().device("sensor.loft_temperature")
        XCTAssertEqual(d?.status, "unavailable")
        XCTAssertLessThan(d?.look.opacity ?? 1, 1)
    }

    func testCoversFollowTheirPosition() throws {
        let show = scene { $0["cover.workshop_door"]?.attributes["position"] = .number(40) }.show(in: made, .init())
        let door = try XCTUnwrap(show.covers.first { $0.isDoor })
        XCTAssertTrue(made.floors[door.floor].panels[door.index].isOverhead)
        XCTAssertEqual(door.open, 0.4, accuracy: 0.001)
        let blind = try XCTUnwrap(show.covers.first { !$0.isDoor })
        XCTAssertEqual(made.floors[blind.floor].windows[blind.index].room, made.room(named: "Studio")?.id)
    }

    func testAnAutomationLinksWhatItTouches() {
        let s = scene(), show = s.show(in: made, .init(automation: "automation.close_up"))
        XCTAssertEqual(show.arcs.count, 4)
        XCTAssertEqual(show.badges.first { $0.id == "lock.front_door" }?.look.border, 0xFFB85C)
        XCTAssertEqual(s.automations(in: made.room(named: "Sunroom")?.id).count, 0)
        XCTAssertEqual(s.automations(in: made.room(named: "Workshop")?.id).map(\.id), ["automation.close_up"])
    }

    func testSizesInFeetAndInches() {
        XCTAssertEqual(HouseScene.feet(3.048), "10′ 0″")
        XCTAssertEqual(HouseScene.feet(2.997), "9′ 10″")
    }

    // MARK: The hub, in the demo

    private func demo() async -> AppModel {
        let model = AppModel()
        model.demoMode = true
        model.startDemoHouse()
        for _ in 0..<200 where model.houseHub.houses["home"]?.model == nil { try? await Task.sleep(nanoseconds: 20_000_000) }
        return model
    }

    private func settle(_ model: AppModel) async {
        for _ in 0..<100 where !model.houseHub.changes.isEmpty { try? await Task.sleep(nanoseconds: 20_000_000) }
    }

    func testMoveRemoveAndUndo() async throws {
        let model = await demo(), hub = model.houseHub
        let was = try XCTUnwrap(hub.houses["home"]?.contents.placed("light.den"))
        var moved = was
        moved.x += 0.5
        model.changeHouse("home", entity: "light.den", to: moved)
        XCTAssertEqual(hub.houses["home"]?.contents.placed("light.den"), moved, "at once")
        await settle(model)
        model.changeHouse("home", entity: "light.den", to: nil)
        await settle(model)
        XCTAssertNil(hub.houses["home"]?.contents.placed("light.den"))
        XCTAssertEqual(hub.undo.count, 2)
        model.undoHouse("home")
        await settle(model)
        XCTAssertEqual(hub.houses["home"]?.contents.placed("light.den"), moved)
        model.undoHouse("home")
        await settle(model)
        XCTAssertEqual(hub.houses["home"]?.contents.placed("light.den"), was)
        XCTAssertTrue(hub.undo.isEmpty)
    }

    func testNobodyElseMayChangeIt() async {
        let model = await demo(), hub = model.houseHub
        hub.update("home") { $0.contents.offline() }
        model.changeHouse("home", entity: "light.den", to: nil)
        XCTAssertNotNil(hub.houses["home"]?.contents.placed("light.den"))
        XCTAssertTrue(hub.changes.isEmpty)
    }

    func testAnotherGatewayForgetsTheHouse() async {
        let model = await demo(), hub = model.houseHub
        hub.belongs(to: 1)
        hub.update("home") { _ in }
        hub.belongs(to: 1)
        XCTAssertNotNil(hub.houses["home"])
        hub.belongs(to: 2)
        XCTAssertTrue(hub.houses.isEmpty)
    }
}
