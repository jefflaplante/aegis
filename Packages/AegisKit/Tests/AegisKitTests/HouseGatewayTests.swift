import AegisCore
import AegisHouse
#if os(macOS)
import AppKit
#endif
import SwiftUI
import XCTest
import simd
@testable import AegisKit

/// The house against a running gateway with the invented plan and a
/// pretend Home Assistant: only with AEGIS_TEST_GATEWAY and
/// AEGIS_TEST_TOKEN, and AEGIS_TEST_MEMBER=1 for a member's token.
/// AEGIS_TEST_GATEWAY_CONTROL names a script that takes `down` or `up`.
@MainActor
final class HouseGatewayTests: XCTestCase {
    private func wait(_ what: String, _ seconds: Double = 8, line: UInt = #line, _ done: () -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while !done() {
            if Date() > end { return XCTFail("timed out: \(what)", line: line) }
            try? await Task.sleep(nanoseconds: 30_000_000)
        }
    }

    private func start(member: Bool) async throws -> AppModel {
        let env = ProcessInfo.processInfo.environment
        guard TestGateway.current != nil, (env["AEGIS_TEST_MEMBER"] != nil) == member else {
            throw XCTSkip("Needs a test gateway.")
        }
        let model = AppModel()
        model.connect()
        await wait("online") { model.connection == .online }
        model.needHouse("home")
        await wait("plan and state") { model.houseHub.houses["home"]?.model != nil && model.houseHub.houses["home"]?.contents.state != nil }
        return model
    }

    private func control(_ what: String) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [try XCTUnwrap(ProcessInfo.processInfo.environment["AEGIS_TEST_GATEWAY_CONTROL"]), what]
        try p.run()
        p.waitUntilExit()
    }

    private func confirm(_ model: AppModel, _ entity: String) async {
        await wait("prompt for \(entity)") { model.entityHub.queue.prompt?.entity == entity }
        // Taps in a prompt's first moments are ignored.
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        if let id = model.entityHub.queue.prompt?.id { model.confirmEntityPrompt(id: id, code: nil) }
    }

    func testTheOwnersHouse() async throws {
        let model = try await start(member: false), hub = model.houseHub
        defer { model.disconnect() }
        let made = try XCTUnwrap(hub.houses["home"]?.model)
        func contents() -> HouseContents { hub.houses["home"]!.contents }
        XCTAssertEqual(contents().state?.editable, true)

        // The picker, and a device put in a room.
        model.searchHouse("home", query: "lamp")
        await wait("candidates") { !hub.candidates.isEmpty }
        XCTAssertTrue(hub.candidates.contains { $0.id == "light.den" })
        for (id, name) in [("light.den", "Den"), ("switch.desk", "Den"), ("light.studio", "Studio"), ("light.hall", "Hall"),
                           ("binary_sensor.hall_motion", "Hall"), ("lock.front_door", "Hall"), ("cover.workshop_door", "Workshop")] {
            let r = try XCTUnwrap(made.room(named: name))
            let p = try XCTUnwrap(made.place(at: r.label, height: HouseScene.height(for: id, in: r), floor: r.floor))
            model.changeHouse("home", entity: id, to: HousePlaced(entity: id, p))
        }
        await wait("placed") { hub.changes.isEmpty && contents().placements.count == 7 }
        XCTAssertNil(hub.notice)
        await wait("states") { model.entityHub.store.states["light.den"]?.isOn == true && model.entityHub.store.states["lock.front_door"] != nil }
        func scene() -> HouseScene {
            HouseScene(model: made, contents: contents(), states: { model.entityHub.store.shown($0) }, live: hub.live)
        }
        XCTAssertEqual(scene().device("light.den")?.spot.room, made.room(named: "Den")?.id)
        XCTAssertEqual(scene().show(in: made, .init()).lamps.first { $0.id == "light.den" }?.level ?? 0, 0.8, accuracy: 0.02)

        // Moved, and taken back.
        let was = try XCTUnwrap(contents().placed("light.den"))
        let to = try XCTUnwrap(made.place(at: PlanPoint(was.x + 0.4, was.y + 0.3), height: 2, floor: 0))
        model.changeHouse("home", entity: "light.den", to: HousePlaced(entity: "light.den", to))
        await wait("moved") { hub.changes.isEmpty }
        XCTAssertEqual(contents().placed("light.den")!.x, was.x + 0.4, accuracy: 0.001)
        model.undoHouse("home")
        await wait("undone") { hub.changes.isEmpty }
        XCTAssertEqual(contents().placed("light.den")!.x, was.x, accuracy: 0.001)

        // Out of the front door, renamed there, and back in. A gateway from
        // before keeps it at the wall, and the app knows.
        let porch = PlanPoint(5.5, -1.2), outside = contents().state?.outside == true
        let out = try XCTUnwrap(made.place(at: porch, height: 2.4, floor: 0, outside: outside))
        XCTAssertEqual(out.ox != nil, outside)
        let hall = try XCTUnwrap(contents().placed("light.hall"))
        model.changeHouse("home", entity: "light.hall", to: hall.moved(to: out))
        await wait("outside") { hub.changes.isEmpty }
        XCTAssertNil(hub.notice)
        var named = try XCTUnwrap(contents().placed("light.hall"))
        XCTAssertEqual(named.isOutside, outside)
        named.label = "Porch"
        model.changeHouse("home", entity: "light.hall", to: named)
        await wait("renamed") { hub.changes.isEmpty && contents().placed("light.hall")?.label == "Porch" }
        let spot = try XCTUnwrap(scene().device("light.hall")?.spot)
        XCTAssertEqual(spot.outside, outside)
        if outside { XCTAssertLessThan(simd_distance(spot.point, porch), 1e-6) }
        // Sent as an app that does not know of it sends it.
        if outside {
            var older = named
            (older.ox, older.oy, older.label) = (nil, nil, nil)
            model.changeHouse("home", entity: "light.hall", to: older)
            await wait("from an older app") { hub.changes.isEmpty }
            XCTAssertEqual(contents().placed("light.hall")?.isOutside, true)
            model.undoHouse("home")
            await wait("undone") { hub.changes.isEmpty }
        }
        for _ in 0..<2 {
            model.undoHouse("home")
            await wait("undone") { hub.changes.isEmpty }
        }
        XCTAssertEqual(contents().placed("light.hall")?.isOutside, false)
        XCTAssertEqual(contents().placed("light.hall")?.y ?? 0, hall.y, accuracy: 1e-6)
        print("gateway keeps outside: \(outside)")

        // What a switch shows as: kept, through a move too, and taken back.
        // A gateway from before says it cannot, and the switch is a light.
        XCTAssertTrue(contents().placed("switch.desk")!.isLight)
        if contents().state?.shows == true {
            var desk = try XCTUnwrap(contents().placed("switch.desk"))
            desk.shows = "switch"
            model.changeHouse("home", entity: "switch.desk", to: desk)
            await wait("shows as a switch") { hub.changes.isEmpty && contents().placed("switch.desk")?.shows == "switch" }
            XCTAssertFalse(contents().placed("switch.desk")!.isLight)
            model.undoHouse("home")
            await wait("a light again") { hub.changes.isEmpty && contents().placed("switch.desk")?.isLight == true }
        }
        print("gateway keeps shows: \(contents().state?.shows == true)")

        // A light, a lock that asks first, and an automation.
        model.toggleEntity("light.den")
        await wait("light off") { model.entityHub.store.states["light.den"]?.isOn == false }
        model.sendEntityCommand(entity: "lock.front_door", action: "unlock", value: nil)
        await confirm(model, "lock.front_door")
        await wait("unlocked") { model.entityHub.store.states["lock.front_door"]?.text("state") == "unlocked" || scene().device("lock.front_door")?.status == "unlocked" }

        await wait("relations") { contents().state?.relations == true && contents().state?.automations.count == 2 }
        let links = scene().links("automation.hall_light")
        XCTAssertEqual(links.from.map(\.id), ["binary_sensor.hall_motion"])
        XCTAssertEqual(links.to.map(\.id), ["light.hall"])
        let ran = model.entityHub.store.states["automation.hall_light"]?.text("last_triggered")
        XCTAssertNotNil(ran)
        model.sendEntityCommand(entity: "automation.hall_light", action: "run", value: nil)
        await confirm(model, "automation.hall_light")
        await wait("it ran") { model.entityHub.store.states["automation.hall_light"]?.text("last_triggered") != ran }
        await wait("its light") { model.entityHub.store.states["light.hall"]?.isOn == true }

        // The gateway goes away and comes back.
        try control("down")
        await wait("offline") { !hub.live }
        XCTAssertEqual(contents().placements.count, 7, "the house stays, as last known")
        XCTAssertEqual(contents().state?.editable, false)
        XCTAssertTrue(scene().show(in: made, .init()).lamps.allSatisfy { $0.level == 0 })
        try control("up")
        await wait("back", 45) { hub.live && contents().state?.editable == true }
        await wait("hall light again", 15) { model.entityHub.store.shown("light.hall")?.isOn == true }
        XCTAssertEqual(contents().placements.count, 7)
    }

    #if os(macOS)
    /// With cameras behind the gateway: one is found, placed, moved and
    /// named, its live picture plays over the house, stops for the whole
    /// camera view and plays again after it, and it is taken out.
    func testACameraInTheHouse() async throws {
        let model = try await start(member: false), hub = model.houseHub
        defer { model.disconnect() }
        guard model.cameraHub.available else { throw XCTSkip("The gateway has no cameras.") }
        let made = try XCTUnwrap(hub.houses["home"]?.model), den = try XCTUnwrap(made.room(named: "Den"))
        func contents() -> HouseContents { hub.houses["home"]!.contents }
        func device(_ id: String) -> HouseDevice? {
            HouseScene(
                model: made, contents: contents(), states: { _ in nil }, cameras: HouseCameras(model.cameraHub), live: hub.live).device(id)
        }
        model.refreshCameraList(maxAge: 0)
        await wait("cameras") { !model.cameraHub.cameras.isEmpty }
        model.searchHouse("home", query: "unifi")
        await wait("candidates") { !hub.candidates.isEmpty && !hub.searching }
        let found = try XCTUnwrap(hub.candidates.first), camera = try XCTUnwrap(HousePlaced.camera(in: found.id))
        XCTAssertEqual(found.domain, "camera")
        XCTAssertEqual(found.name, model.cameraHub.cameras[camera]?.name)

        let at = try XCTUnwrap(made.place(at: den.label, height: 2.1, floor: den.floor))
        model.changeHouse("home", entity: found.id, to: HousePlaced(entity: found.id, at))
        await wait("placed") { hub.changes.isEmpty && contents().placed(found.id) != nil }
        XCTAssertNil(hub.notice)
        XCTAssertEqual(device(found.id)?.name, found.name)
        XCTAssertEqual(device(found.id)?.status, "online")
        let porch = try XCTUnwrap(made.place(at: PlanPoint(5.5, -1.2), height: 2.1, floor: 0, outside: true))
        var out = try XCTUnwrap(contents().placed(found.id)).moved(to: porch)
        out.label = "Step"
        model.changeHouse("home", entity: found.id, to: out)
        await wait("outside") { hub.changes.isEmpty && contents().placed(found.id)?.isOutside == true }
        XCTAssertEqual(device(found.id)?.name, "Step")

        let feed = CameraLiveFeed(), d = try XCTUnwrap(device(found.id))
        let panel = HouseCameraPanel(name: d.name, online: d.available, camera: camera, model: model, hub: model.cameraHub, running: true, feed: feed)
        let host = NSHostingView(rootView: panel.frame(width: 420, height: 260).environment(\.scenePhase, .active))
        let w = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 420, height: 260), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = host
        w.orderFrontRegardless()
        await wait("a still", 10) { model.cameraHub.shot(camera).image != nil }
        await wait("live, with a frame on the layer", 20) { feed.shown.phase == .playing && feed.shown.picture }
        XCTAssertTrue(feed.muted)
        XCTAssertTrue(feed.shown.player.isMuted)
        model.openCamera(CameraNodeSpec(camera: camera, label: "Step"))
        await wait("stopped under the whole view") { feed.shown.player.currentItem == nil }
        model.closeCamera()
        await wait("live again", 20) { feed.shown.phase == .playing && feed.shown.picture }
        w.contentView = nil
        w.close()
        await wait("stopped with the panel") { feed.shown.player.currentItem == nil }

        model.changeHouse("home", entity: found.id, to: nil)
        await wait("out") { hub.changes.isEmpty && contents().placed(found.id) == nil }
    }
    #endif

    /// A contact of an alarm panel: found, placed at a door, and its class
    /// and state come through.
    func testAContactAtADoor() async throws {
        guard let home = ProcessInfo.processInfo.environment["AEGIS_TEST_HOME"] else { throw XCTSkip("Needs a pretend Home Assistant.") }
        let model = try await start(member: false), hub = model.houseHub, entities = model.entityHub, id = "binary_sensor.zone_den"
        defer { model.disconnect() }
        func set(_ state: String) async throws { _ = try await URLSession.shared.data(from: XCTUnwrap(URL(string: "\(home)/test/set?id=\(id)&state=\(state)"))) }
        try await set("off")
        model.searchHouse("home", query: "zone")
        await wait("candidates") { hub.candidates.contains { $0.id == id } }
        let made = try XCTUnwrap(hub.houses["home"]?.model), den = try XCTUnwrap(made.room(named: "Den")), f = made.floors[den.floor]
        let i = try XCTUnwrap(f.doors.firstIndex { $0.kind != .overhead && $0.sides.contains(den.id) }), d = f.doors[i], middle = (d.from + d.to) / 2
        let inside = middle + simd_normalize(den.label - middle) * 0.3
        model.changeHouse("home", entity: id, to: HousePlaced(entity: id, try XCTUnwrap(made.place(at: inside, height: 2.1, floor: den.floor))))
        await wait("stored") { hub.changes.isEmpty }
        XCTAssertNil(hub.notice)
        func open() -> Bool {
            HouseScene(model: made, contents: hub.houses["home"]!.contents, states: { entities.store.shown($0) }, live: hub.live)
                .doorways(in: made).contains(.init(floor: den.floor, index: i, open: true))
        }
        await wait("the contact") { entities.store.states[id]?.deviceClass == "opening" }
        XCTAssertFalse(open())
        try await set("on")
        await wait("open") { open() }
        try await set("off")
        await wait("closed") { !open() }
        model.changeHouse("home", entity: id, to: nil)
        await wait("out") { hub.changes.isEmpty }
    }

    #if os(macOS)
    /// The camera chosen for a door is the gateway's to keep, and its live
    /// picture is on the card, takes over from the open one, and stops with
    /// the card.
    func testACameraBesideADoor() async throws {
        guard ProcessInfo.processInfo.environment["AEGIS_TEST_HOME"] != nil else { throw XCTSkip("Needs a pretend Home Assistant.") }
        let model = try await start(member: false), hub = model.houseHub, entities = model.entityHub
        defer { model.disconnect() }
        guard model.cameraHub.available else { throw XCTSkip("The gateway has no cameras.") }
        let made = try XCTUnwrap(hub.houses["home"]?.model), room = try XCTUnwrap(made.room(named: "Workshop")), door = "lock.front_door"
        model.refreshCameraList(maxAge: 0)
        await wait("cameras") { model.cameraHub.cameras.count > 1 }
        let ids = model.cameraHub.cameras.values.filter(\.online).map(\.id).sorted(), near = ids[0], other = ids[1]
        func scene() -> HouseScene {
            HouseScene(
                model: made, contents: hub.houses["home"]!.contents, states: { entities.store.shown($0) }, cameras: HouseCameras(model.cameraHub),
                live: hub.live)
        }
        func camera() -> HouseDoorCamera? {
            let s = scene()
            return s.device(door).flatMap { HouseDoorCamera.of($0, in: s, cameras: HouseCameras(model.cameraHub)) }
        }
        func change(_ p: HousePlaced) async {
            model.changeHouse("home", entity: p.entity, to: p)
            await wait("stored") { hub.changes.isEmpty }
            XCTAssertNil(hub.notice)
        }
        var placed = HousePlaced(entity: door, try XCTUnwrap(made.place(at: room.label, height: 1, floor: room.floor)))
        await change(placed)
        XCTAssertNil(camera())
        await wait("the lock") { entities.store.states[door]?.available == true }
        let beside = try XCTUnwrap(made.place(at: room.label + PlanPoint(0.5, 0), height: 2, floor: room.floor))
        await change(HousePlaced(entity: HousePlaced.camera(near), beside))
        XCTAssertEqual(camera()?.id, near)
        guard hub.houses["home"]?.contents.state?.doorCameras == true else { return print("an older gateway: no choice is kept") }
        for (choice, expected) in [(HousePlaced.camera(other), other), (HousePlaced.doorCameraNone, nil), (HousePlaced.doorCameraAuto, near)] {
            placed.doorCamera = choice
            await change(placed)
            XCTAssertEqual(camera()?.id, expected, choice)
        }
        XCTAssertNil(hub.houses["home"]?.contents.placed(door)?.doorCamera, "taken back")

        let feed = CameraLiveFeed(), panelFeed = CameraLiveFeed(), c = try XCTUnwrap(camera()), d = try XCTUnwrap(scene().device(door))
        let ask = try HouseAsk.about(d, reported: entities.store.states[door]).get(), cameras = model.cameraHub
        func panel(_ running: Bool) -> some View {
            HouseCameraPanel(name: "Open", online: true, camera: other, model: model, hub: cameras, running: running, feed: panelFeed)
                .frame(width: 300, height: 200)
        }
        func card() -> some View {
            HouseAskCard(ask: ask, face: .question(ready: true), prompt: nil, yes: {}, no: {}, size: CGSize(width: 300, height: 169)) {
                HouseCameraPanel(name: c.name, online: true, camera: c.id, model: model, hub: cameras, running: true, bare: true, feed: feed)
            }
        }
        func show(_ asking: Bool) -> AnyView {
            AnyView(VStack { panel(!asking); if asking { card() } }.frame(width: 420, height: 560).environment(\.scenePhase, .active))
        }
        let host = NSHostingView(rootView: show(false))
        let w = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 420, height: 560), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = host
        w.orderFrontRegardless()
        await wait("the open camera", 20) { panelFeed.shown.phase == .playing && panelFeed.shown.picture }
        host.rootView = show(true)
        await wait("live on the card", 20) { feed.shown.phase == .playing && feed.shown.picture }
        XCTAssertTrue(feed.muted)
        XCTAssertNil(panelFeed.shown.player.currentItem, "one stream at a time")
        host.rootView = show(false)
        await wait("stopped with the card") { feed.shown.player.currentItem == nil }
        await wait("the open camera again", 20) { panelFeed.shown.phase == .playing && panelFeed.shown.picture }
        w.contentView = nil
        w.close()
        for id in [door, HousePlaced.camera(near)] { model.changeHouse("home", entity: id, to: nil) }
        await wait("out") { hub.changes.isEmpty }
    }
    #endif

    /// What the pretend Home Assistant was asked to do to `entity`.
    private func calls(_ entity: String) async throws -> [String] {
        let home = try XCTUnwrap(ProcessInfo.processInfo.environment["AEGIS_TEST_HOME"].flatMap(URL.init(string:)))
        let (data, _) = try await URLSession.shared.data(from: home.appendingPathComponent("test/calls"))
        return String(decoding: data, as: UTF8.self).split(separator: "\n").filter { $0.contains("\"\(entity)\"") }.map { String($0.prefix { $0 != " " }) }
    }

    /// Doors behind a reader and the overhead door, as Home Assistant has
    /// them: found once each, and nothing happens at the first tap. With
    /// AEGIS_TEST_HOME, the address of the pretend Home Assistant.
    func testDoorsInTheHouse() async throws {
        guard ProcessInfo.processInfo.environment["AEGIS_TEST_HOME"] != nil else { throw XCTSkip("Needs a pretend Home Assistant.") }
        let model = try await start(member: false), hub = model.houseHub, entities = model.entityHub
        defer { model.disconnect() }
        let made = try XCTUnwrap(hub.houses["home"]?.model), room = try XCTUnwrap(made.room(named: "Workshop"))
        let gate = "button.side_gate_unlock", store = "button.store_room_unlock", garage = "cover.workshop_door"

        model.searchHouse("home", query: "")
        await wait("candidates") { hub.candidates.contains { $0.id == gate } }
        let ids = Set(hub.candidates.map(\.id))
        XCTAssertTrue(ids.contains(store))
        XCTAssertTrue(ids.isDisjoint(with: ["binary_sensor.side_gate", "binary_sensor.store_room", "switch.access_evacuation", "button.vacuum_dock"]), "\(ids)")
        XCTAssertEqual(hub.candidates.first { $0.id == gate }?.name, "Side gate")
        for id in [gate, store, garage] {
            let p = try XCTUnwrap(made.place(at: room.label, height: HouseScene.height(for: id, in: room), floor: room.floor))
            model.changeHouse("home", entity: id, to: HousePlaced(entity: id, p))
        }
        await wait("placed") { hub.changes.isEmpty }
        XCTAssertNil(hub.notice)
        func device(_ id: String) -> HouseDevice? {
            hub.houses["home"].flatMap { h in
                HouseScene(model: made, contents: h.contents, states: { entities.store.shown($0) }, live: hub.live).device(id)
            }
        }
        await wait("states") { device(gate)?.status == "closed" && device(garage)?.status == "closed" && device(store)?.status == "closed" }
        for id in [gate, store, garage] { XCTAssertTrue(HouseAsk.takes(try XCTUnwrap(device(id))), "\(id) is not taken for a door") }
        func about(_ id: String) throws -> HouseAsk { try HouseAsk.about(XCTUnwrap(device(id)), reported: entities.store.states[id]).get() }
        func tap(_ id: String) async throws -> HouseAsk {
            let ask = try about(id)
            XCTAssertFalse(ask.local)
            model.sendEntityCommand(entity: id, action: ask.command.action, value: ask.command.value)
            await wait("a question about \(id)") { ask.prompt(in: entities.queue) != nil }
            return ask
        }

        // Not on the owner's list: seen, and refused by both.
        XCTAssertThrowsError(try about(store))
        model.sendEntityCommand(entity: store, action: "unlock", value: nil)
        XCTAssertTrue(entities.queue.isIdle)

        // The first tap and a no: nothing happened.
        let before = try await calls(gate).count
        _ = try await tap(gate)
        model.withdrawEntityCommand(gate)
        XCTAssertTrue(entities.queue.isIdle)
        try await Task.sleep(nanoseconds: 700_000_000)
        var ask = try await tap(gate)
        let after = try await calls(gate).count
        XCTAssertEqual(after, before, "asking presses nothing")
        await confirm(model, gate)
        ask.sent = true
        await wait("unlock sent") { ask.face(entities.queue, notice: entities.notices[gate]) == .said("Unlock sent", good: true) }
        let pressed = try await calls(gate)
        XCTAssertEqual(pressed.count, before + 1)
        XCTAssertEqual(pressed.last, "button.press")
        await wait("somebody went through") { device(gate)?.status == "open" }
        await wait("closed again", 12) { device(gate)?.status == "closed" }

        // A lock of the custom integration. An older gateway says that it
        // can be locked, and nothing of its door.
        let alley = "lock.alley_door", p = try XCTUnwrap(made.place(at: room.label, height: 1.05, floor: room.floor))
        model.changeHouse("home", entity: alley, to: HousePlaced(entity: alley, p))
        await wait("the lock") { device(alley)?.state?.state == "locked" }
        let knows = entities.store.states[alley]?.unlocksOnly == true
        XCTAssertEqual(device(alley)?.status, knows ? "locked · door closed" : "locked")
        XCTAssertTrue(HouseAsk.takes(try XCTUnwrap(device(alley))))
        let unlocks = try await calls(alley).count, ask2 = try await tap(alley), asked = try await calls(alley).count
        XCTAssertEqual(asked, unlocks)
        XCTAssertEqual(ask2.command.action, "unlock")
        await confirm(model, alley)
        if knows { await wait("said") { entities.notices[alley]?.text == "Unlock sent" } }
        await wait("unlocked") { entities.store.states[alley]?.state == "unlocked" }
        XCTAssertEqual(try about(alley).command.action, knows ? "unlock" : "lock")
        await wait("locked again", 12) { entities.store.states[alley]?.state == "locked" }
        let sent = try await calls(alley)
        XCTAssertEqual(sent.count, unlocks + 1)
        XCTAssertEqual(sent.last, "lock.unlock")

        // The overhead door: open, stopped on its way, closed.
        for (action, service, status) in [("open", "cover.open_cover", "opening"), ("stop", "cover.stop_cover", "open"), ("close", "cover.close_cover", "closing")] {
            try await Task.sleep(nanoseconds: 700_000_000)
            let n = try await calls(garage).count, ask = try await tap(garage)
            XCTAssertEqual(ask.command.action, action)
            let asked = try await calls(garage).count
            XCTAssertEqual(asked, n)
            await confirm(model, garage)
            await wait(status) { device(garage)?.state?.state == status }
            await wait("the call") { !entities.queue.isBusy(garage) }
            let done = try await calls(garage)
            XCTAssertEqual(done.last, service)
            XCTAssertEqual(done.count, n + 1)
        }
        await wait("closed", 12) { device(garage)?.state?.state == "closed" }
        XCTAssertEqual(device(garage)?.openness, 0)
    }

    /// After the owner's: what a member granted a lamp, a plug and the
    /// workshop door sees of the same house.
    func testAMembersHouse() async throws {
        let model = try await start(member: true), hub = model.houseHub
        defer { model.disconnect() }
        let state = try XCTUnwrap(hub.houses["home"]?.contents.state)
        XCTAssertFalse(state.editable)
        XCTAssertTrue(state.automations.isEmpty)
        XCTAssertEqual(Set(state.placements.map(\.entity)), ["light.den", "switch.desk"], "a garage door is not theirs, granted or not")
        await wait("states") { model.entityHub.store.states["light.den"] != nil }
        XCTAssertNil(model.entityHub.store.states["lock.front_door"])
        model.changeHouse("home", entity: "light.den", to: nil)
        XCTAssertTrue(hub.changes.isEmpty)
        let on = model.entityHub.store.states["light.den"]?.isOn
        model.toggleEntity("light.den")
        await wait("toggled") { model.entityHub.store.states["light.den"]?.isOn == !(on ?? false) }
    }
}
