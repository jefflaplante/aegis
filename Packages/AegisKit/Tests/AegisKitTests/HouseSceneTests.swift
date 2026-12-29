import AegisCore
import AegisHouse
import SwiftUI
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
        XCTAssertEqual(s.devices.count, 20)
        XCTAssertEqual(s.device("light.loft")?.spot.room, made.room(named: "Loft")?.id)
        XCTAssertTrue(s.devices.allSatisfy { $0.state != nil || $0.cameraID != nil }, "\(s.devices.filter { $0.state == nil }.map(\.id))")
    }

    func testALampLightsOnlyItsRoom() {
        let show = scene().show(in: made, .init())
        XCTAssertEqual(show.lamps.first { $0.id == "light.den" }?.room, made.room(named: "Den")?.id)
        XCTAssertEqual(show.lamps.first { $0.id == "light.den" }?.level ?? 0, 0.8, accuracy: 0.001)
        XCTAssertEqual(show.lamps.first { $0.id == "light.workshop" }?.level, 0)
    }

    /// Outside, next to a room: lit out there, found with the room, and
    /// tied to its wall while devices are moved.
    func testALampOutside() throws {
        let s = scene(), d = try XCTUnwrap(s.device("light.porch")), hall = try XCTUnwrap(made.room(named: "Hall"))
        XCTAssertTrue(d.spot.outside)
        XCTAssertEqual(d.place(in: made), "Outside, by Hall")
        XCTAssertEqual(s.device("light.den")?.place(in: made), "Den")
        XCTAssertEqual(d.spot.z, HouseModel.porch)
        let show = s.show(in: made, .init(room: hall.id))
        XCTAssertEqual(show.lamps.first { $0.id == d.id }?.room, HouseShow.Lamp.outside)
        let badge = try XCTUnwrap(show.badges.first { $0.id == d.id })
        XCTAssertEqual(badge.beside, hall.id)
        XCTAssertTrue(badge.near)
        XCTAssertNil(show.badges.first { $0.id == "light.hall" }?.beside)
        XCTAssertTrue(show.tethers.isEmpty)
        XCTAssertEqual(s.show(in: made, .init(icons: true)).tethers.count, 4)
        XCTAssertTrue(DemoHouse.placements(in: made).filter { !$0.entity.hasSuffix("porch") && !$0.entity.hasSuffix("yard") && $0.camera == nil }.allSatisfy { !$0.isOutside })

        // Into the house by the list of rooms, the same room too, and out.
        let inside = try XCTUnwrap(HouseProperties.moved(d, to: hall, in: made))
        XCTAssertFalse(inside.isOutside)
        XCTAssertEqual(inside.z, HouseModel.porch, accuracy: 1e-9)
        XCTAssertEqual(HouseScene.height(for: "light.new", in: nil), 2.4)
    }

    /// A light, a sensor, a lock and a switch: at one height over their
    /// floors, however high each is stored, in any view.
    func testDevicesAreAtOneHeight() throws {
        var s = scene { $0["binary_sensor.hall_motion"]?.state = "on" }
        let usual = s.show(in: made, .init(icons: true))
        for i in s.devices.indices { s.devices[i].spot.z += [-1, 0.7, 3][i % 3] }
        let odd = s.show(in: made, .init(icons: true))
        XCTAssertEqual(odd.badges, usual.badges)
        XCTAssertEqual(odd.lamps, usual.lamps)
        XCTAssertEqual(odd.tethers, usual.tethers)
        XCTAssertEqual(odd.pulses, usual.pulses)
        XCTAssertEqual(s.show(in: made, .init(floor: 0)).badges.map(\.at), usual.badges.map(\.at))
        XCTAssertEqual(s.show(in: made, .init(apart: 1)).badges.map(\.at), usual.badges.map(\.at))
        for b in usual.badges {
            let d = try XCTUnwrap(s.device(b.id))
            XCTAssertEqual(Double(b.at.y) - made.level(of: d.spot), HouseModel.markHeight, accuracy: 1e-5, b.id)
        }
        XCTAssertFalse(usual.pulses.isEmpty)
        for p in usual.pulses { XCTAssertEqual(p.at, usual.badges.first { $0.id == p.id }?.at) }
        for t in usual.tethers { XCTAssertEqual(t.from.y, t.to.y) }

        // A lamp and a switch that is one shine from the same height.
        let den = usual.lamps.filter { $0.room == made.room(named: "Den")?.id }
        XCTAssertEqual(den.count, 2)
        XCTAssertEqual(den.first?.at.y, den.last?.at.y)
    }

    func testThePlanShowsWhatIsOutside() {
        let size = CGSize(width: 900, height: 600), gate = PlanPoint(-6, 3)
        let whole = HouseBlueprint.Fit(model: made, floor: 0, room: nil, size: size, tight: false)
        XCTAssertFalse((0...600).contains(whole.point(gate).y) && (0...900).contains(whole.point(gate).x))
        let fit = HouseBlueprint.Fit(model: made, floor: 0, room: nil, size: size, tight: false, outside: [gate])
        XCTAssertTrue((0...600).contains(fit.point(gate).y) && (0...900).contains(fit.point(gate).x))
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

    private func on(_ id: String) -> (inout [String: EntityState]) -> Void {
        { $0[id] = EntityState(id: id, name: "Desk lamp", state: "on", capabilities: ["on_off"], controllable: true) }
    }

    func testASwitchLightsItsRoomUnlessItIsASwitch() throws {
        var s = scene(on("switch.desk_lamp"))
        let d = try XCTUnwrap(s.device("switch.desk_lamp"))
        XCTAssertTrue(d.isLight)
        XCTAssertEqual(d.symbol, "lightbulb.fill")
        XCTAssertEqual(d.dot.look.fill, 0xFFD9A0)
        let lamp = s.show(in: made, .init()).lamps.first { $0.id == d.id }
        XCTAssertEqual(lamp?.level, 1, "on without a brightness is full")
        XCTAssertEqual(lamp?.room, made.room(named: "Den")?.id)
        let i = try XCTUnwrap(s.devices.firstIndex { $0.id == d.id })
        s.devices[i].placed.shows = HousePlaced.showsSwitch
        XCTAssertFalse(s.devices[i].isLight)
        XCTAssertEqual(s.devices[i].symbol, EntityIcon.symbol(state: d.state, id: d.id))
        XCTAssertNil(s.show(in: made, .init()).lamps.first { $0.id == d.id })
        XCTAssertEqual(scene(live: false, on("switch.desk_lamp")).show(in: made, .init()).lamps.first { $0.id == d.id }?.level, 0)
    }

    func testPointsSayWhatMatters() {
        let s = scene { $0["lock.front_door"]?.state = "unlocked" }
        let lock = s.device("lock.front_door")!.dot, motion = s.device("binary_sensor.hall_motion")!.dot
        let off = s.device("light.workshop")!.dot, gone = s.device("sensor.loft_temperature")!.dot
        XCTAssertTrue(lock.look.heavy && motion.look.heavy)
        XCTAssertGreaterThan(lock.size, off.size)
        XCTAssertNotEqual(off.look.fill, s.device("light.den")!.dot.look.fill)
        XCTAssertNotEqual(gone.look.fill, gone.look.border, "hollow")
        XCTAssertFalse(scene(live: false).devices.contains(where: \.isAlarming))
    }

    /// A camera has no entity: its name and whether it is there come from
    /// the camera list, and one that is off or gone keeps its place.
    func testCamerasInTheHouse() throws {
        let made = HouseModel(SampleHouse.plan)
        let den = try XCTUnwrap(made.room(named: "Den")), at = try XCTUnwrap(made.place(at: den.label, height: 2, floor: den.floor))
        let id = HousePlaced.camera("cam1")
        func device(_ cameras: HouseCameras, label: String? = nil, live: Bool = true) throws -> HouseDevice {
            var contents = HouseContents()
            contents.take(HouseStateIn(plan: "p", rev: 1, placements: [HousePlaced(entity: id, at, label: label)]))
            return try XCTUnwrap(HouseScene(model: made, contents: contents, states: { _ in nil }, cameras: cameras, live: live).device(id))
        }
        let on = try device(HouseCameras(known: ["cam1": .init(name: "Yard", online: true)]))
        XCTAssertEqual([on.name, on.status, on.domain, on.symbol], ["Yard", "online", "camera", "video.fill"])
        XCTAssertTrue(on.available)
        XCTAssertFalse(on.isLight)
        XCTAssertEqual(try device(HouseCameras(known: ["cam1": .init(name: "Yard", online: true)]), label: "Gate").name, "Gate")
        let off = try device(HouseCameras(known: ["cam1": .init(name: "Yard", online: false)]))
        XCTAssertEqual(off.status, "offline")
        XCTAssertLessThan(off.look.opacity, 1)
        let gone = try device(HouseCameras())
        XCTAssertEqual([gone.name, gone.status], ["Camera", "not found"])
        XCTAssertEqual(try device(HouseCameras(listed: false)).status, "no state yet")
        for lost in [try device(HouseCameras(known: ["cam1": .init(name: "Yard", online: true)], available: false)),
                     try device(HouseCameras(known: ["cam1": .init(name: "Yard", online: true)]), live: false)] {
            XCTAssertFalse(lost.available)
            XCTAssertEqual(lost.status, "not connected")
        }
        // A stream only for a camera that is on and a panel that is seen.
        XCTAssertTrue(HouseCameraPanel.streams(running: true, online: on.available, demo: false, full: false))
        XCTAssertFalse(HouseCameraPanel.streams(running: false, online: on.available, demo: false, full: false), "in the background")
        XCTAssertFalse(HouseCameraPanel.streams(running: true, online: on.available, demo: false, full: true), "the whole view has its own")
        XCTAssertFalse(HouseCameraPanel.streams(running: true, online: on.available, demo: true, full: false))
        XCTAssertFalse(HouseCameraPanel.streams(running: true, online: off.available, demo: false, full: false))
        // The one that is open stands out.
        var contents = HouseContents()
        contents.take(HouseStateIn(plan: "p", rev: 1, placements: [HousePlaced(entity: id, at)]))
        let scene = HouseScene(model: made, contents: contents, states: { _ in nil }, live: true)
        XCTAssertEqual(scene.show(in: made, .init(watched: id)).badges.map(\.look.heavy), [true])
        XCTAssertEqual(scene.show(in: made, .init()).badges.map(\.look.heavy), [false])
    }

    func testEscapeTakesTheTopmostAway() {
        var there = Set(HouseScreen.Layer.allCases), order: [HouseScreen.Layer] = []
        while !there.isEmpty {
            order.append(HouseScreen.top(there))
            there.remove(order.last!)
        }
        XCTAssertEqual(order, [.camera, .sheet, .question, .picture, .placing, .editing, .room, .house])
        XCTAssertEqual(HouseScreen.top([]), .house)
    }

    /// The list by room: floors and rooms as the plan has them, names in
    /// order, empty rooms left out, outside and nowhere at the end.
    func testDevicesAreListedByRoom() throws {
        let made = HouseModel(SampleHouse.plan)
        var contents = HouseContents()
        var all = DemoHouse.placements(in: made)
        all.append(HousePlaced(entity: "sensor.lost", floor: made.floors[0].id, x: 400, y: 400, z: 1))
        contents.take(HouseStateIn(plan: "p", rev: 1, placements: all.shuffled()))
        let names = ["light.den": "Zebra lamp", "switch.desk_lamp": "a lamp"]
        let scene = HouseScene(model: made, contents: contents, states: { id in names[id].map { EntityState(id: id, name: $0, state: "on") } }, live: true)
        let groups = scene.groups(in: made)
        XCTAssertEqual(groups.flatMap(\.devices).count, all.count, "each device once")
        XCTAssertEqual(groups.suffix(2).map(\.place), [.outside, .nowhere])
        XCTAssertEqual(groups.last?.devices.map(\.id), ["sensor.lost"])
        let rooms = groups.compactMap { g -> Int? in if case .room(let r) = g.place { return r } else { return nil } }
        XCTAssertEqual(rooms, made.floors.flatMap(\.rooms).filter { r in all.contains { made.spot($0.placement)?.room == r && !$0.isOutside } })
        XCTAssertLessThan(rooms.count, made.rooms.count, "a room with nothing in it is not listed")
        XCTAssertEqual(groups.compactMap(\.opensFloor), made.floors.filter { f in f.rooms.contains(where: rooms.contains) }.map(\.index))
        let den = try XCTUnwrap(made.room(named: "Den")?.id)
        XCTAssertEqual(groups.first { $0.place == .room(den) }?.devices.map(\.name), ["a lamp", "Zebra lamp"])
        // Nothing upstairs: no heading for that floor either.
        contents.take(HouseStateIn(plan: "p", rev: 2, placements: all.filter { made.spot($0.placement)?.floor == 0 }))
        let low = HouseScene(model: made, contents: contents, states: { _ in nil }, live: true).groups(in: made)
        XCTAssertEqual(low.compactMap(\.opensFloor), [0])
        XCTAssertTrue(HouseScene().groups(in: made).isEmpty)
    }

    /// On a Mac every device of the overview is an icon; with fingers none.
    func testAPointerMeetsIcons() throws {
        let made = HouseModel(SampleHouse.plan)
        var contents = HouseContents()
        contents.take(HouseStateIn(plan: "p", rev: 1, placements: DemoHouse.placements(in: made)))
        let scene = HouseScene(model: made, contents: contents, states: { _ in nil }, live: true)
        let fit = HouseBlueprint.Fit(model: made, floor: 0, room: nil, size: CGSize(width: 1000, height: 700), tight: false)
        func marks(_ pointer: Bool) -> [HouseBlueprint.Mark] {
            HouseBlueprint.marks(scene, made, floor: 0, fit, whole: fit.scale, room: nil, focus: 0, editing: false, pointer: pointer)
        }
        XCTAssertTrue(marks(true).allSatisfy { $0.size >= HouseMarks.small })
        XCTAssertTrue(marks(false).allSatisfy { $0.size < HouseMarks.small })
        XCTAssertTrue(HouseMarks.hasPointer)
        XCTAssertTrue(scene.show(in: made, .init(pointer: true)).badges.allSatisfy(\.pointer))
        XCTAssertFalse(scene.show(in: made, .init()).badges.contains(where: \.pointer))
    }

    func testOnlyThePickedRoomIsNear() {
        let den = made.room(named: "Den")!.id, s = scene()
        XCTAssertFalse(s.show(in: made, .init()).badges.contains(where: \.near))
        XCTAssertEqual(Set(s.show(in: made, .init(room: den)).badges.filter(\.near).map(\.id)), ["light.den", "switch.desk_lamp", HousePlaced.camera("demo-side-gate")])
        XCTAssertTrue(s.show(in: made, .init(icons: true)).badges.allSatisfy(\.near), "editing takes hold of any")
    }

    func testThePlanShowsTheFloorOfThePickedRoom() {
        let loft = made.room(named: "Loft")!, s = scene()
        XCTAssertNotEqual(loft.floor, HouseScreen.mainFloor(made, s))
        XCTAssertEqual(HouseScreen.planFloor(.init(room: loft.id), made, s), loft.floor)
        XCTAssertEqual(HouseScreen.planFloor(.init(), made, s), HouseScreen.mainFloor(made, s))
        XCTAssertEqual(HouseScreen.planFloor(.init(floor: 0, room: loft.id), made, s), 0, "a floor that was chosen stays")
    }

    // MARK: The plan under the fingers

    func testThePlanZoomsAroundTheFingersWithinLimits() {
        let size = CGSize(width: 400, height: 380), whole = HouseBlueprint.Fit(model: made, floor: 0, room: nil, size: size, tight: false, below: 44)
        func fit(_ l: HouseBlueprint.Lens) -> HouseBlueprint.Fit {
            var f = whole
            (f.scale, f.middle) = (f.scale * l.zoom, l.middle)
            return f
        }
        let p = CGPoint(x: 210, y: 150), under = whole.plan(p)
        let near = fit(HouseBlueprint.moved(whole, whole: whole, by: .zero, zoom: 3, at: p))
        XCTAssertEqual(near.scale, whole.scale * 3, accuracy: 0.001)
        XCTAssertEqual(near.point(under).x, p.x, accuracy: 0.01)
        XCTAssertEqual(near.point(under).y, p.y, accuracy: 0.01)
        // A finger takes the paper along.
        let slid = fit(HouseBlueprint.moved(near, whole: whole, by: CGSize(width: 12, height: -7), zoom: 1, at: .zero))
        XCTAssertEqual(slid.point(under).x, p.x + 12, accuracy: 0.01)
        XCTAssertEqual(slid.point(under).y, p.y - 7, accuracy: 0.01)
        // In and out as far as it goes, and not off the edge.
        XCTAssertEqual(fit(HouseBlueprint.moved(near, whole: whole, by: .zero, zoom: 1000, at: p)).scale, HouseBlueprint.closest, accuracy: 0.001)
        let out = HouseBlueprint.moved(near, whole: whole, by: .zero, zoom: 0.01, at: p)
        XCTAssertEqual(out.zoom, 1, accuracy: 1e-9)
        XCTAssertEqual(fit(out).middle.x, whole.middle.x, accuracy: 1e-9)
        let far = fit(HouseBlueprint.moved(near, whole: whole, by: CGSize(width: 99999, height: 99999), zoom: 1, at: .zero))
        XCTAssertEqual(abs(far.middle.y - whole.middle.y), whole.half.width, accuracy: 0.001)
    }

    func testPlanMarksGrowNearARoom() throws {
        let size = CGSize(width: 400, height: 380), den = try XCTUnwrap(made.room(named: "Den")), d = try XCTUnwrap(scene().device("light.den"))
        let whole = HouseBlueprint.Fit(model: made, floor: 0, room: nil, size: size, tight: false)
        func growth(_ zoom: CGFloat, room: Int? = nil, editing: Bool = false) -> Float {
            var f = whole
            f.scale *= zoom
            return HouseBlueprint.growth(d, made, f, whole: whole.scale, room: room, focus: 1, editing: editing)
        }
        XCTAssertEqual(growth(1), 0)
        XCTAssertEqual(growth(4), 1)
        XCTAssertEqual(growth(1, room: den.id), 1)
        XCTAssertEqual(growth(1, editing: true), 1)
    }

    func testFloorsWrapInsteadOfRunningOff() {
        #if os(macOS)
        let names = ["All", "Cellar", "Ground floor", "Upper floor", "Lookout"].enumerated().map { (value: $0.offset, label: $0.element) }
        for width in [240, 370, 900] as [CGFloat] {
            let host = NSHostingView(rootView: HouseFloors(options: names, selection: .constant(0)).frame(width: width))
            XCTAssertEqual(host.fittingSize.width, width, accuracy: 1)
            XCTAssertGreaterThan(host.fittingSize.height, 10)
        }
        let one = NSHostingView(rootView: HouseFloors(options: names, selection: .constant(0)).frame(width: 900)).fittingSize.height
        XCTAssertGreaterThan(NSHostingView(rootView: HouseFloors(options: names, selection: .constant(0)).frame(width: 240)).fittingSize.height, one * 1.8)
        #endif
    }

    // MARK: Properties

    func testLabelsAreWhatTheGatewayTakes() {
        XCTAssertNil(HouseProperties.clean("  "))
        XCTAssertEqual(HouseProperties.clean(" Reading\nlamp "), "Readinglamp")
        XCTAssertEqual(HouseProperties.clean(String(repeating: "é", count: 60))?.utf8.count, 80)
    }

    func testAnotherRoomKeepsTheHeightAndTheRest() throws {
        var d = try XCTUnwrap(scene().device("switch.desk_lamp"))
        (d.placed.shows, d.placed.label) = ("switch", "Heater")
        let loft = try XCTUnwrap(made.room(named: "Loft")), next = try XCTUnwrap(HouseProperties.moved(d, to: loft, in: made))
        XCTAssertEqual(next.room, "Loft")
        XCTAssertEqual(next.z - loft.z.lowerBound, 0.9, accuracy: 0.001)
        XCTAssertEqual([next.shows, next.label], ["switch", "Heater"])
        XCTAssertNil(HouseProperties.moved(d, to: made.rooms[d.spot.room!], in: made))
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

    /// Taken back in so many words: a gateway keeps what a change leaves out.
    func testUndoSaysThatASwitchIsALightAgain() async throws {
        let model = await demo(), hub = model.houseHub
        var next = try XCTUnwrap(hub.houses["home"]?.contents.placed("switch.desk_lamp"))
        XCTAssertNil(next.shows)
        next.shows = HousePlaced.showsSwitch
        model.changeHouse("home", entity: next.entity, to: next)
        await settle(model)
        XCTAssertEqual(hub.houses["home"]?.contents.placed(next.entity)?.isLight, false)
        model.undoHouse("home")
        XCTAssertEqual(hub.houses["home"]?.contents.placed(next.entity)?.shows, HousePlaced.showsLight)
        await settle(model)
    }

    /// The same for a door's camera, and moving the door keeps it.
    func testUndoTakesADoorsCameraBack() async throws {
        let model = await demo(), hub = model.houseHub
        func now() -> HousePlaced? { hub.houses["home"]?.contents.placed("lock.front_door") }
        var next = try XCTUnwrap(now())
        next.doorCamera = HousePlaced.camera("demo-side-gate")
        XCTAssertEqual(next.moved(to: next.placement).doorCamera, next.doorCamera)
        model.changeHouse("home", entity: next.entity, to: next)
        await settle(model)
        XCTAssertEqual(now()?.doorCamera, "camera:demo-side-gate")
        model.undoHouse("home")
        XCTAssertEqual(now()?.doorCamera, HousePlaced.doorCameraAuto)
        await settle(model)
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

    /// By kind, then by name as people count, in every list of a room.
    func testListsGoByKindThenName() throws {
        let made = HouseModel(SampleHouse.plan), den = try XCTUnwrap(made.room(named: "Den"))
        let at = try XCTUnwrap(made.place(at: den.label, height: 1, floor: den.floor))
        let names = [
            "sensor.a": "Air", "climate.a": "Heat", "lock.a": "Back", "button.a": "Alley", "switch.pump": "Pump", "switch.b": "bench 10",
            "light.a": "Bench 9", "light.b": "arch", "fan.a": "Fan", "cover.a": "Blind", "camera.old": "Porch", "alarm_control_panel.a": "Alarm",
            "media_player.a": "Radio", "input_boolean.a": "Away",
        ]
        var placed = names.keys.map { HousePlaced(entity: $0, at) } + [HousePlaced(entity: HousePlaced.camera("c1"), at, label: "Bell")]
        placed[placed.firstIndex { $0.entity == "switch.pump" }!].shows = HousePlaced.showsSwitch
        func groups() throws -> [[String]] {
            var contents = HouseContents()
            contents.take(HouseStateIn(plan: "p", rev: 1, placements: placed.shuffled()))
            let scene = HouseScene(model: made, contents: contents, states: { id in names[id].map { EntityState(id: id, name: $0, state: "on") } }, live: true)
            let g = try XCTUnwrap(scene.groups(in: made).first), runs = HouseScene.runs(g.devices)
            XCTAssertEqual(runs.flatMap { $0 }, g.devices)
            return runs.map { $0.map(\.name) }
        }
        let rest = [["Bell", "Porch"], ["Alley", "Back"], ["Blind"], ["Fan"], ["Heat"], ["Alarm"], ["Air"], ["Radio"]]
        XCTAssertEqual(try groups(), [["arch", "Bench 9", "bench 10"], ["Away", "Pump"]] + rest)
        // Said to be a lamp after all, it moves.
        placed[placed.firstIndex { $0.entity == "switch.pump" }!].shows = HousePlaced.showsLight
        XCTAssertEqual(try groups(), [["arch", "Bench 9", "bench 10", "Pump"], ["Away"]] + rest)
        XCTAssertTrue(HouseScene.runs([]).isEmpty)
    }

    /// Red while the lock says it is open, and its door with it.
    func testAnUnlockedDoorIsRed() throws {
        let made = HouseModel(SampleHouse.plan), red = HouseShow.Doorway.red
        let front = try XCTUnwrap(made.floors[0].doors.firstIndex { $0.panel != nil && $0.kind == .hinged })
        var contents = HouseContents(), all = DemoHouse.placements(in: made)
        contents.take(HouseStateIn(plan: "p", rev: 1, placements: all, automations: [HouseAutomation(id: "automation.x", name: "X", targets: ["lock.front_door"])]))
        func scene(_ state: String, available: Bool = true, live: Bool = true, door: String? = nil) -> HouseScene {
            HouseScene(model: made, contents: contents, states: { id in
                guard ["lock.front_door", "button.side_door"].contains(id) else { return nil }
                return EntityState(id: id, name: id, state: state, attributes: door.map { ["door": .string($0)] } ?? [:], available: available)
            }, live: live)
        }
        for state in ["unlocked", "unlocking", "open", "opening"] {
            let s = scene(state), d = try XCTUnwrap(s.device("lock.front_door"))
            XCTAssertEqual([d.look.glyph, d.look.border, d.dot.look.glyph], [red, red, red], state)
            XCTAssertEqual(s.show(in: made, .init()).doorways.filter(\.unlocked), [.init(floor: 0, index: front, unlocked: true)], state)
            // Picked, or part of the automation looked at, it is still red.
            for o in [HouseScene.Options(picked: d.id), HouseScene.Options(automation: "automation.x")] {
                let b = try XCTUnwrap(s.show(in: made, o).badges.first { $0.id == d.id })
                XCTAssertEqual([b.look.glyph, b.dot.glyph], [red, red], state)
            }
            XCTAssertNotEqual(s.device("button.side_door")?.look.glyph, red, "it does not say whether it is locked")
        }
        for s in [scene("locked"), scene("locking"), scene("unknown"), scene("unlocked", available: false), scene("unlocked", live: false), scene("locked", door: "open")] {
            XCTAssertNotEqual(s.device("lock.front_door")?.look.glyph, red)
            XCTAssertFalse(s.show(in: made, .init()).doorways.contains(where: \.unlocked))
        }
        // Away from any door only the icon is.
        let hall = try XCTUnwrap(made.room(named: "Studio")), i = try XCTUnwrap(all.firstIndex { $0.entity == "lock.front_door" })
        all[i] = HousePlaced(entity: "lock.front_door", try XCTUnwrap(made.place(at: hall.label, height: 1, floor: hall.floor)))
        contents.take(HouseStateIn(plan: "p", rev: 2, placements: all))
        XCTAssertTrue(scene("unlocked").show(in: made, .init()).doorways.isEmpty)
        XCTAssertEqual(scene("unlocked").device("lock.front_door")?.look.glyph, red)
    }

    /// A contact on a door lights its doorway while it says "open".
    func testAnOpenContactLightsItsDoorway() throws {
        let made = HouseModel(SampleHouse.plan), g = made.floors[0], amber = HouseShow.Doorway.amber
        let front = try XCTUnwrap(g.doors.firstIndex { $0.panel != nil && $0.kind == .hinged })
        let up = try XCTUnwrap(g.doors.firstIndex { $0.kind == .overhead })
        let gap = try XCTUnwrap(g.doors.firstIndex { $0.kind == .opening })
        func by(_ i: Int, _ entity: String) throws -> HousePlaced {
            let d = g.doors[i], p = (d.from + d.to) / 2 + d.inwards * 0.3
            return HousePlaced(entity: entity, try XCTUnwrap(made.place(at: p, height: 1, floor: 0)))
        }
        func scene(_ all: [HousePlaced], _ states: [String: (String, String?)], gone: Set<String> = []) -> HouseScene {
            var contents = HouseContents()
            contents.take(HouseStateIn(plan: "p", rev: 1, placements: all))
            return HouseScene(model: made, contents: contents, states: { id in
                states[id].map { EntityState(id: id, name: id, state: $0.0, attributes: $0.1.map { ["device_class": .string($0)] } ?? [:], available: !gone.contains(id)) }
            }, live: true)
        }
        func ways(_ s: HouseScene) -> [HouseShow.Doorway] { s.show(in: made, .init()).doorways }
        let a = "binary_sensor.zone_1", b = "binary_sensor.zone_2", lock = "lock.front_door"

        // Each class, and only at the doorways it may be on.
        for (at, kind, lit) in [(front, "door", true), (front, "opening", true), (front, "garage_door", false), (front, "window", false), (front, "motion", false),
                                (gap, "door", true), (gap, "opening", true), (up, "garage_door", true), (up, "opening", true), (up, "door", false)] {
            let s = scene([try by(at, a)], [a: ("on", kind)])
            XCTAssertEqual(ways(s), lit ? [.init(floor: 0, index: at, open: true)] : [], "\(kind) at \(at)")
        }
        XCTAssertTrue(ways(scene([try by(front, a)], [a: ("on", nil)])).isEmpty, "without a class it is no door sensor")

        // The icon says so too, near and far.
        let open = try XCTUnwrap(scene([try by(front, a)], [a: ("on", "door")]).device(a))
        XCTAssertEqual([open.look.glyph, open.look.border, open.dot.look.glyph], [amber, amber, amber])
        XCTAssertEqual([open.symbol, open.status], ["door.left.hand.open", "open"])
        let shut = scene([try by(front, a)], [a: ("off", "door")]), closed = try XCTUnwrap(shut.device(a))
        XCTAssertEqual([closed.symbol, closed.status], ["door.left.hand.closed", "closed"])
        XCTAssertNotEqual(closed.look.glyph, amber)
        XCTAssertTrue(ways(shut).isEmpty)
        // Nobody knows: not lit, and not drawn as closed.
        for s in [scene([try by(front, a)], [a: ("on", "door")], gone: [a]), scene([try by(front, a)], [a: ("unknown", "door")])] {
            XCTAssertTrue(ways(s).isEmpty)
            XCTAssertEqual(s.device(a)?.symbol, "questionmark")
        }

        // With a lock at the same door red wins, and the door still stands open.
        let both = [try by(front, a), try by(front, b), try by(front, lock)]
        XCTAssertEqual(ways(scene(both, [a: ("on", "door"), b: ("off", "door"), lock: ("unlocked", nil)])), [.init(floor: 0, index: front, unlocked: true, open: true)])
        XCTAssertEqual(ways(scene(both, [a: ("off", "door"), b: ("on", "door"), lock: ("locked", nil)])), [.init(floor: 0, index: front, open: true)])
        XCTAssertEqual(HouseShow.Doorway(floor: 0, index: 0, unlocked: true, open: true).color, HouseShow.Doorway.red)

        // Nothing near.
        let studio = try XCTUnwrap(made.room(named: "Studio"))
        XCTAssertTrue(ways(scene([HousePlaced(entity: a, try XCTUnwrap(made.place(at: studio.label, height: 1, floor: studio.floor)))], [a: ("on", "door")])).isEmpty)

        // The cover moves the overhead door; the contact only without one.
        let contact = try by(up, a), cover = try by(up, "cover.garage")
        func raised(_ s: HouseScene) -> [Float] { s.show(in: made, .init()).covers.filter(\.isDoor).map(\.open) }
        XCTAssertEqual(raised(scene([contact], [a: ("on", "garage_door")])), [1])
        let differ = scene([contact, cover], [a: ("on", "garage_door"), "cover.garage": ("closed", "garage")])
        XCTAssertEqual(raised(differ), [0])
        XCTAssertEqual(ways(differ), [.init(floor: 0, index: up, open: true)])
    }
}
