import AegisCore
import AegisHouse
import Foundation

/// The demo's house: invented, like everything in the demo.
enum DemoHouse {
    private static let onOff = ["on_off"]

    static let entities: [EntityState] = [
        light("light.workshop", "Workshop lights", on: false),
        light("light.den", "Den lamp", on: true, 80, kelvin: 2700),
        light("light.studio", "Studio lights", on: true, 100, kelvin: 4500),
        light("light.sunroom", "Sunroom lights", on: false),
        light("light.loft", "Loft lamp", on: true, 45, kelvin: 2400),
        light("light.porch", "Porch lamp", on: true, 90, kelvin: 2500),
        light("light.yard", "Yard lamp", on: true, 100, kelvin: 4200),
        EntityState(
            id: "fan.studio", name: "Studio fan", state: "on", attributes: ["percentage": .number(60)],
            capabilities: ["on_off", "percentage"], controllable: true),
        EntityState(
            id: "cover.workshop_door", name: "Workshop door", state: "closed",
            attributes: ["position": .number(0), "device_class": .string("garage")], capabilities: ["open_close", "position", "stop"],
            controllable: true, tier: .confirm),
        EntityState(
            id: "cover.studio_blind", name: "Studio blind", state: "open", attributes: ["position": .number(55)],
            capabilities: ["open_close", "position", "stop"], controllable: true),
        EntityState(
            id: "binary_sensor.hall_motion", name: "Hall motion", state: "on",
            attributes: ["device_class": .string("motion")]),
        EntityState(
            id: "sensor.loft_temperature", name: "Loft temperature", state: "unavailable",
            attributes: ["device_class": .string("temperature"), "unit": .string("°C")], available: false),
        EntityState(
            id: "button.side_door", name: "Side door", state: "closed", capabilities: ["unlock"], controllable: true, tier: .locked),
        automation("automation.hall_light", "Hall light on motion", ago: 6 * 60),
        automation("automation.close_up", "Close up at night", ago: 11 * 3600),
        automation("automation.fan_when_warm", "Fan when it is warm", ago: 26 * 3600, on: false),
    ]

    static let automations = [
        HouseAutomation(
            id: "automation.hall_light", name: "Hall light on motion", triggers: ["binary_sensor.hall_motion"], targets: ["light.hall"]),
        HouseAutomation(
            id: "automation.close_up", name: "Close up at night", triggers: ["lock.front_door"],
            targets: ["cover.workshop_door", "light.workshop", "light.den", "light.studio"]),
        HouseAutomation(
            id: "automation.fan_when_warm", name: "Fan when it is warm", triggers: ["climate.hallway"], targets: ["fan.studio"]),
    ]

    private static func light(_ id: String, _ name: String, on: Bool, _ level: Double = 100, kelvin: Double = 3000) -> EntityState {
        EntityState(
            id: id, name: name, state: on ? "on" : "off", attributes: ["brightness": .number(level), "color_temp_k": .number(kelvin)],
            capabilities: ["on_off", "brightness", "color_temp"], controllable: true)
    }

    private static func automation(_ id: String, _ name: String, ago: TimeInterval, on: Bool = true) -> EntityState {
        EntityState(
            id: id, name: name, state: on ? "on" : "off",
            attributes: ["last_triggered": .string(DemoEntities.timestamp(Date().addingTimeInterval(-ago)))],
            capabilities: ["on_off", "run"], controllable: true, tier: id == "automation.close_up" ? .confirm : .direct)
    }

    /// Room, height over its floor, and where in its box.
    private static let places: [(id: String, room: String, x: Double, y: Double, height: Double)] = [
        ("light.workshop", "Workshop", 0.5, 0.5, 2.5), ("cover.workshop_door", "Workshop", 0.5, 0.05, 1.2),
        ("button.side_door", "Workshop", 0.95, 0.2, 1.05),
        ("light.den", "Den", 0.5, 0.5, 2.3), ("switch.desk_lamp", "Den", 0.8, 0.8, 0.9),
        ("light.hall", "Hall", 0.5, 0.6, 2.4), ("binary_sensor.hall_motion", "Hall", 0.5, 0.35, 2.1),
        ("lock.front_door", "Hall", 0.4, 0.04, 1.1), ("climate.hallway", "Hall", 0.05, 0.75, 1.5),
        (HousePlaced.camera("demo-garage"), "Workshop", 0.1, 0.9, 2.1), ("light.studio", "Studio", 0.35, 0.5, 2.4), ("fan.studio", "Studio", 0.65, 0.5, 2.3),
        ("cover.studio_blind", "Studio", 0.6, 0.96, 1.6), ("light.sunroom", "Sunroom", 0.5, 0.5, 2.4),
        ("light.loft", "Loft", 0.5, 0.5, 2.1), ("sensor.loft_temperature", "Loft", 0.1, 0.3, 1.5),
    ]

    /// Outside: before the front door, and behind the house.
    private static let outside: [(id: String, at: PlanPoint)] = [("light.porch", PlanPoint(5.9, -0.9)), ("light.yard", PlanPoint(8.4, 7.8)),
        (HousePlaced.camera("demo-front-door"), PlanPoint(4.6, -0.9)), (HousePlaced.camera("demo-side-gate"), PlanPoint(2.2, 7.6))]

    static func placements(in model: HouseModel) -> [HousePlaced] {
        places.compactMap { p in
            guard let room = model.room(named: p.room) else { return nil }
            let at = room.low + PlanPoint(p.x, p.y) * room.size
            return model.place(at: at, height: p.height, floor: room.floor).map { HousePlaced(entity: p.id, $0) }
        } + outside.compactMap { p in
            model.place(at: p.at, height: HouseModel.porch, floor: model.entrance).map { HousePlaced(entity: p.id, $0) }
        }
    }

    static func candidates(_ query: String, placed: [HousePlaced]) -> [HouseCandidate] {
        let there = Set(placed.map(\.entity)), all = DemoEntities.snapshot.entities + entities
        let cameras = DemoCameras.list().map { HouseCandidate(id: HousePlaced.camera($0.id), name: $0.name, domain: "camera", area: "UniFi camera") }
        return cameras.filter { c in
            !there.contains(c.id) && (query.isEmpty || "\(c.name) \(c.area ?? "")".localizedCaseInsensitiveContains(query))
        } + all.filter { !there.contains($0.id) && $0.domain != "automation" }
            .filter { query.isEmpty || "\($0.name) \($0.id)".localizedCaseInsensitiveContains(query) }
            .map { HouseCandidate(id: $0.id, name: $0.name, area: $0.area, controllable: $0.controllable) }
    }
}

extension HousePlaced {
    init(entity: String, _ p: HousePlacement, label: String? = nil) {
        self.init(entity: entity, floor: p.floor, x: p.x, y: p.y, z: p.z, room: p.room, dx: p.dx, dy: p.dy, label: label, ox: p.ox, oy: p.oy)
    }

    /// The same device somewhere else.
    func moved(to p: HousePlacement) -> HousePlaced {
        var next = HousePlaced(entity: entity, p, label: label)
        (next.shows, next.doorCamera) = (shows, doorCamera)
        return next
    }

    var placement: HousePlacement { HousePlacement(floor: floor, x: x, y: y, z: z, room: room, dx: dx, dy: dy, ox: ox, oy: oy) }
}

extension AppModel {
    func startDemoHouse() {
        houseHub.forget()
        houseHub.offered = true
        houseHub.live = true
        handleEntityState(EntityStateIn(snapshot: false, entities: DemoHouse.entities))
        let member = ProcessInfo.processInfo.arguments.contains("--demo-member")
        Task { [weak self] in
            let model = await HouseModelCache.shared.model(SampleHouse.plan)
            guard let self, self.demoMode else { return }
            var state = HouseStateIn(
                plan: "demo", rev: 1, placements: DemoHouse.placements(in: model), editable: true,
                automations: DemoHouse.automations, relations: true, shows: true, outside: true)
            if member {
                state.editable = false
                state.automations = []
                state.placements.removeAll { $0.entity.hasPrefix("lock.") || $0.entity.hasPrefix("cover.") || $0.entity.hasPrefix("button.") }
            }
            self.houseHub.update(state.house) {
                $0.contents.restart(state)
                $0.fresh = false
                ($0.model, $0.tag) = (model, "demo")
            }
        }
    }
}
