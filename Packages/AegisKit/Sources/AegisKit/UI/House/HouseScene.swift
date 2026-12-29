import AegisCore
import AegisHouse
import Foundation
import simd

/// A device where it is in the house, with its state: what both views and
/// the list draw from. Pure, so the rules are tested without a view.
struct HouseDevice: Identifiable, Equatable {
    var id: String
    var name: String
    var placed: HousePlaced
    var spot: HouseModel.Spot
    /// Nil: the gateway has not said.
    var state: EntityState?
    /// The state is the present one.
    var live: Bool
    /// For a camera of the gateway's, what is known of it.
    var camera: HouseCameras.Known?
    var camerasListed = false

    var cameraID: String? { HousePlaced.camera(in: id) }
    var domain: String { cameraID == nil ? EntityID.domain(of: id) : "camera" }
    var available: Bool { live && (cameraID == nil ? state?.available == true : camera?.online == true) }
    /// The name it has without one given in the house.
    var ownName: String? { state?.name ?? camera?.name }
    var symbol: String {
        if cameraID != nil { return available ? "video.fill" : "video.slash.fill" }
        if isGarage || isDoor {
            // A door never looks closed when nobody knows.
            guard available, let state else { return "questionmark" }
            switch state.state {
            case "opening": return "arrow.up.to.line"
            case "closing": return "arrow.down.to.line"
            case "open", "closed": break
            default: return "questionmark"
            }
        }
        if isDoorSensor, !available || !["on", "off"].contains(state?.state ?? "") { return "questionmark" }
        // A door that stands open is not shut by its lock.
        if domain == "lock", available, let state {
            if state.state == "unknown" { return "questionmark" }
            if state.doorPosition == "open" { return "door.left.hand.open" }
        }
        if isLight, domain != "light" { return isActive ? "lightbulb.fill" : "lightbulb" }
        return EntityIcon.symbol(state: state, id: id)
    }

    /// Doing its thing.
    var isActive: Bool {
        guard available, let state else { return false }
        if domain == "lock", state.doorPosition == "open" { return true }
        return ["on", "open", "opening", "closing", "unlocked", "unlocking", "heat", "cool", "heat_cool", "auto", "playing"]
            .contains(state.state)
    }

    var isLight: Bool { placed.isLight }

    /// "Den", or "Outside, by Den".
    func place(in made: HouseModel) -> String? {
        let room = spot.room.map { made.rooms[$0].name }
        return spot.outside ? room.map { "Outside, by \($0)" } ?? "Outside" : room
    }

    /// To be seen from afar: a leak, an open lock, motion.
    var isAlarming: Bool {
        guard available, let state else { return false }
        return EntityControl.isAlert(state) || isMotion && isActive || isUnlocked
    }

    /// A lock that says so itself, now. A door behind a reader does not say.
    var isUnlocked: Bool {
        available && domain == "lock" && ["unlocked", "unlocking", "open", "opening"].contains(state?.state ?? "")
    }

    /// A contact on a door; what makes it does not matter.
    var isDoorSensor: Bool { domain == "binary_sensor" && ["door", "garage_door", "opening"].contains(state?.deviceClass ?? "") }
    /// The contact says so now.
    var isOpenContact: Bool { isDoorSensor && available && state?.isOn == true }

    /// Its door stands open, as itself or the reader's own contact says.
    var saysOpen: Bool {
        isOpenContact || available && (domain == "lock" && state?.doorPosition == "open" || isDoor && state?.state == "open")
    }

    /// The doorways it can belong to.
    var doorways: Set<HouseModel.Door.Kind> {
        guard isDoorSensor else { return [.hinged] }
        switch state?.deviceClass {
        case "garage_door": return [.overhead]
        case "door": return [.hinged, .opening]
        default: return [.hinged, .opening, .overhead]
        }
    }

    /// What kind of thing it is, in the order the lists have them.
    enum Kind: Int, CaseIterable { case light, toggle, camera, lock, cover, fan, climate, alarm, sensor, other }

    var kind: Kind {
        if isLight { return .light }
        switch domain {
        case "switch", "input_boolean": return .toggle
        case "camera": return .camera
        case "lock", "button": return .lock
        case "cover": return .cover
        case "fan": return .fan
        case "climate": return .climate
        case "alarm_control_panel": return .alarm
        case "sensor", "binary_sensor": return .sensor
        default: return .other
        }
    }

    /// The device as a point on the overview, and points across.
    var dot: (look: HouseShow.Look, size: Float) {
        // Hollow: told from "off" without the colour.
        if !available {
            return (.init(symbol: "", glyph: 0x0A111B, fill: 0x0A111B, border: 0x66809A, opacity: 0.8), HouseMarks.dot)
        }
        if isOpenContact {
            return (.init(symbol: "", glyph: HouseShow.Doorway.amber, fill: 0x0A111B, border: HouseShow.Doorway.amber, heavy: true), HouseMarks.alarm)
        }
        if isAlarming {
            let color: UInt32 = isMotion ? 0x5BE1FF : 0xFF5A78
            return (.init(symbol: "", glyph: color, fill: 0x0A111B, border: color, heavy: true), HouseMarks.alarm)
        }
        let color: UInt32 = !isActive ? 0x5E7F95 : isLight ? 0xFFD9A0 : 0x5BE1FF
        return (.init(symbol: "", glyph: color, fill: color, border: color), HouseMarks.dot)
    }

    var look: HouseShow.Look {
        if !available {
            return .init(symbol: symbol, glyph: 0x66809A, fill: 0x0A111B, border: 0x3A4E5F, opacity: 0.55)
        }
        if let state, EntityControl.isAlert(state) {
            return .init(symbol: symbol, glyph: 0xFF5A78, fill: 0x0A111B, border: 0xFF5A78, heavy: true)
        }
        if isUnlocked { return .init(symbol: symbol, glyph: HouseShow.Doorway.red, fill: 0x3D101C, border: HouseShow.Doorway.red, heavy: true) }
        if isOpenContact { return .init(symbol: symbol, glyph: HouseShow.Doorway.amber, fill: 0x33240F, border: HouseShow.Doorway.amber, heavy: true) }
        if isLight, isActive { return .init(symbol: symbol, glyph: 0x04070C, fill: 0xFFD9A0, border: 0xFFD9A0) }
        if isGarage, isMoving { return .init(symbol: symbol, glyph: 0xFFB85C, fill: 0x0A111B, border: 0xFFB85C, heavy: true) }
        if isActive { return .init(symbol: symbol, glyph: 0x5BE1FF, fill: 0x0A111B, border: 0x5BE1FF) }
        return .init(symbol: symbol, glyph: 0xA9C6D8, fill: 0x0A111B, border: 0x4A7390)
    }

    var status: String {
        guard live else { return "not connected" }
        if cameraID != nil {
            guard let camera else { return camerasListed ? "not found" : "no state yet" }
            return camera.online ? "online" : "offline"
        }
        guard let state else { return "no state yet" }
        guard state.available else { return "unavailable" }
        return isGarage ? EntityControl.readout(state) : EntityControl.shortValue(state, sigDigits: nil)
    }

    /// 0 to 1, for a light that is on.
    var brightness: Double {
        guard isLight, isActive, let state else { return 0 }
        return max(0.15, min(1, (state.brightness ?? 100) / 100))
    }

    /// 0 closed, 1 open.
    var openness: Double {
        guard let state else { return 0 }
        if let p = state.position { return min(1, max(0, p / 100)) }
        return ["open", "opening"].contains(state.state) ? 1 : 0
    }

    var isMotion: Bool {
        domain == "binary_sensor" && ["motion", "occupancy", "presence"].contains(state?.deviceClass ?? "")
    }
    /// A door that a reader guards.
    var isDoor: Bool { domain == "button" }
    var isMoving: Bool { available && ["opening", "closing"].contains(state?.state ?? "") }
    /// Open, closed or on its way, and not only that it answers.
    var knowsPosition: Bool { available && (state?.position != nil || ["open", "closed", "opening", "closing"].contains(state?.state ?? "")) }
    var isGarage: Bool { domain == "cover" && (["garage", "garage_door", "gate"].contains(state?.deviceClass ?? "") || id.contains("garage")) }
}

struct HouseScene: Equatable {
    var devices: [HouseDevice] = []
    var automations: [HouseAutomation] = []

    init() {}

    init(model: HouseModel, contents: HouseContents, states: (String) -> EntityState?, cameras: HouseCameras = HouseCameras(), live: Bool) {
        devices = contents.placements.compactMap { p in
            guard let spot = model.spot(p.placement) else { return nil }
            let state = states(p.entity)
            let camera = p.camera.flatMap { cameras.known[$0] }
            let name = [p.label, state?.name, camera?.name].compactMap { $0 }.first { !$0.isEmpty } ?? (p.camera == nil ? p.entity : "Camera")
            return HouseDevice(
                id: p.entity, name: name, placed: p, spot: spot, state: state, live: live && (p.camera == nil || cameras.available),
                camera: camera, camerasListed: cameras.listed)
        }
        automations = contents.state?.automations ?? []
    }

    func device(_ id: String) -> HouseDevice? { devices.first { $0.id == id } }

    struct Options: Equatable {
        var floor: Int?
        var room: Int?
        var apart: Double = 0
        var still = false
        var automation: String?
        var picked: String?
        /// The camera whose picture is open.
        var watched: String?
        var runs = 0
        /// Icons at any distance: to place devices, one has to take hold of
        /// them.
        var icons = false
        /// Every device an icon one can click, however small the house.
        var pointer = false
    }

    /// Devices that belong together in a list.
    struct Group: Equatable, Identifiable {
        enum Place: Hashable { case room(Int), outside, nowhere }
        var place: Place
        var devices: [HouseDevice]
        /// The first of its floor: the floor's name goes over it.
        var opensFloor: Int?
        var id: Place { place }
    }

    /// Devices by kind, and by name in each: one run for a kind that is
    /// there.
    static func runs(_ devices: [HouseDevice]) -> [[HouseDevice]] {
        let kinds = Dictionary(grouping: devices, by: \.kind)
        return HouseDevice.Kind.allCases.compactMap { kinds[$0] }.map { run in
            run.sorted {
                let order = $0.name.localizedStandardCompare($1.name)
                return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
            }
        }
    }

    /// The devices by room, in the order of the plan's floors and rooms and
    /// by kind and name in each; then what is outside, and last what is in no room.
    /// A room with nothing in it is not among them, nor its floor.
    func groups(in made: HouseModel) -> [Group] {
        let sorted = Self.runs(devices).flatMap { $0 }
        let inside = Dictionary(grouping: sorted.filter { !$0.spot.outside && $0.spot.room != nil }, by: { $0.spot.room! })
        var all: [Group] = []
        for f in made.floors {
            var opens: Int? = f.index
            for r in f.rooms {
                guard let here = inside[r] else { continue }
                all.append(Group(place: .room(r), devices: here, opensFloor: opens))
                opens = nil
            }
        }
        for (place, rest) in [(Group.Place.outside, sorted.filter(\.spot.outside)), (.nowhere, sorted.filter { !$0.spot.outside && $0.spot.room == nil })]
        where !rest.isEmpty { all.append(Group(place: place, devices: rest)) }
        return all
    }

    /// Those that touch the room, or all.
    func automations(in room: Int?) -> [HouseAutomation] {
        guard let room else { return automations }
        return automations.filter { a in (a.triggers + a.targets).contains { device($0)?.spot.room == room } }
    }

    /// The device ids the automation starts from and acts on.
    func links(_ id: String?) -> (from: [HouseDevice], to: [HouseDevice]) {
        guard let a = automations.first(where: { $0.id == id }) else { return ([], []) }
        return (a.triggers.compactMap(device), a.targets.compactMap(device))
    }

    func show(in model: HouseModel, _ o: Options) -> HouseShow {
        var show = HouseShow()
        (show.floor, show.room, show.apart) = (o.floor, o.room, Float(o.apart))
        (show.still, show.runs, show.holdsMarks) = (o.still, o.runs, o.icons)
        // All at one height, whatever is stored: see `markHeight`.
        func at(_ d: HouseDevice) -> SIMD3<Float> { HouseFrame.world(model.mark(d.spot)) }
        func lamp(_ d: HouseDevice) -> SIMD3<Float> { HouseFrame.world(model.lamp(d.spot)) }
        let links = links(o.automation), linked = Set((links.from + links.to).map(\.id))
        for d in devices {
            var look = d.look, dot = d.dot
            if linked.contains(d.id) {
                (look.border, look.heavy, look.opacity) = (0xFFB85C, true, 1)
                dot = Self.linkedDot
                if d.isUnlocked { dot.look.glyph = HouseShow.Doorway.red }
            }
            if d.id == o.watched { (look.border, look.glyph, look.heavy, look.opacity) = (0x5BE1FF, 0x5BE1FF, true, 1) }
            if d.id == o.picked { (look.border, look.heavy, look.opacity) = (0xFFFFFF, true, 1) }
            show.badges.append(.init(
                id: d.id, floor: d.spot.floor, at: at(d), look: look, dot: dot.look, dotSize: dot.size, room: Self.side(d, in: model),
                near: (o.icons && !o.pointer) || (o.room != nil && d.spot.room == o.room),
                beside: d.spot.outside ? d.spot.room : nil, pointer: o.pointer))
            if o.icons, d.spot.outside, let wall = model.wall(nearest: d.spot.point, floor: d.spot.floor) {
                show.tethers.append(.init(floor: d.spot.floor, from: at(d), to: HouseFrame.world(wall, model.mark(d.spot).z)))
            }
            if d.isLight, let room = d.spot.room {
                show.lamps.append(.init(
                    id: d.id, room: d.spot.outside ? HouseShow.Lamp.outside : room, at: lamp(d), color: Self.color(kelvin: d.state?.number("color_temp_k")), level: Float(d.brightness)))
            }
            if d.domain == "fan" {
                let speed = d.isActive ? (d.state?.percentage ?? 60) / 100 : 0
                show.fans.append(.init(id: d.id, floor: d.spot.floor, at: lamp(d), speed: Float(speed)))
            }
            if d.isMotion, d.isActive { show.pulses.append(.init(id: d.id, floor: d.spot.floor, at: at(d))) }
            if d.domain == "cover", let c = Self.cover(d, in: model) {
                if !show.covers.contains(where: { $0.floor == c.floor && $0.index == c.index && $0.isDoor == c.isDoor }) {
                    show.covers.append(c)
                }
            }
        }
        show.doorways = doorways(in: model)
        for w in show.doorways where w.open {
            // Nothing else tells how far the overhead door is up.
            let d = model.floors[w.floor].doors[w.index]
            guard d.kind == .overhead, let i = d.panel, !show.covers.contains(where: { $0.isDoor && $0.floor == w.floor && $0.index == i }) else { continue }
            show.covers.append(.init(floor: w.floor, index: i, isDoor: true, open: 1))
        }
        for a in links.from {
            for b in links.to where a.id != b.id && show.arcs.count < 40 {
                show.arcs.append(.init(from: at(a), fromFloor: a.spot.floor, to: at(b), toFloor: b.spot.floor))
            }
        }
        return show
    }

    /// A device of the automation looked at.
    static let linkedDot = (look: HouseShow.Look(symbol: "", glyph: 0xFFB85C, fill: 0x0A111B, border: 0xFFB85C, heavy: true), size: HouseMarks.alarm)

    /// The doorways with a door that is not locked or stands open, whichever
    /// of the devices at them says so.
    func doorways(in model: HouseModel) -> [HouseShow.Doorway] {
        var all: [HouseShow.Doorway] = []
        for d in devices where d.isUnlocked || d.saysOpen {
            guard let i = model.door(at: d.spot, d.doorways) else { continue }
            if let k = all.firstIndex(where: { $0.floor == d.spot.floor && $0.index == i }) {
                all[k].unlocked = all[k].unlocked || d.isUnlocked
                all[k].open = all[k].open || d.saysOpen
            } else {
                all.append(.init(floor: d.spot.floor, index: i, unlocked: d.isUnlocked, open: d.saysOpen))
            }
        }
        return all
    }

    /// The side of a square as large as the device's room, in metres.
    static func side(_ d: HouseDevice, in model: HouseModel) -> Float {
        d.spot.room.map { Float(model.rooms[$0].area).squareRoot() } ?? 3
    }

    /// The overhead door or the window that a cover moves: the nearest one.
    static func cover(_ d: HouseDevice, in model: HouseModel) -> HouseShow.Cover? {
        let f = model.floors[d.spot.floor]
        func nearest(_ all: [(Int, PlanPoint)]) -> Int? {
            all.min { simd_distance($0.1, d.spot.point) < simd_distance($1.1, d.spot.point) }?.0
        }
        let doors = f.panels.enumerated().filter { $0.element.isOverhead }.map { ($0.offset, $0.element.middle) }
        if d.isGarage, let i = nearest(doors) {
            return .init(floor: f.index, index: i, isDoor: true, open: Float(d.openness), faint: !d.knowsPosition)
        }
        let windows = f.windows.enumerated().filter { $0.element.room == nil || $0.element.room == d.spot.room }
            .map { ($0.offset, $0.element.middle) }
        return nearest(windows).map { .init(floor: f.index, index: $0, isDoor: false, open: Float(d.openness), faint: !d.available) }
    }

    /// A lamp's colour, from candle to daylight.
    static func color(kelvin: Double?) -> SIMD3<Float> {
        let t = Float(min(1, max(0, ((kelvin ?? 2900) - 2200) / 4300)))
        return SIMD3(1, 0.80, 0.52) * (1 - t) + SIMD3(0.92, 0.96, 1) * t
    }

    /// How high a new device is stored over the floor of its room; outside,
    /// over the floor inside. This Aegis draws all at one height; one from
    /// before draws them there.
    static func height(for id: String, in room: HouseModel.Room?) -> Double {
        if room == nil, EntityID.domain(of: id) == "light" { return HouseModel.porch }
        let ceiling = room.map { $0.z.upperBound - $0.z.lowerBound } ?? 2.4
        if HousePlaced.camera(in: id) != nil { return min(2.1, ceiling) }
        switch EntityID.domain(of: id) {
        case "light", "fan": return max(1, ceiling - 0.15)
        case "binary_sensor", "camera": return min(2.1, ceiling)
        case "lock", "button": return 1.05
        case "cover": return 1.5
        default: return 1.3
        }
    }

    /// "12′ 4″ × 10′ 0″, ceiling 8′ 0″": inside the walls.
    static func size(_ r: HouseModel.Room) -> String {
        "\(feet(r.size.x - 0.1)) × \(feet(r.size.y - 0.1)), ceiling \(feet(r.z.upperBound - r.z.lowerBound))"
    }
    static func feet(_ m: Double) -> String {
        let inches = Int((max(0, m) / 0.0254).rounded())
        return "\(inches / 12)′ \(inches % 12)″"
    }
    static func spokenSize(_ r: HouseModel.Room) -> String {
        func say(_ m: Double) -> String {
            let inches = Int((max(0, m) / 0.0254).rounded())
            return "\(inches / 12) feet \(inches % 12)"
        }
        return "\(say(r.size.x - 0.1)) by \(say(r.size.y - 0.1)), ceiling \(say(r.z.upperBound - r.z.lowerBound))"
    }
}

/// How the house is drawn on this device, remembered.
enum HouseLook {
    static func key(_ house: String) -> String { "house.look.\(house)" }

    /// 3D needs RealityKit's own renderer: older systems get the blueprint.
    static var canModel: Bool {
        if #available(macOS 15, iOS 18, *) { return true }
        return false
    }

    static func resolved(_ stored: String, spec: HouseSpec) -> HouseSpec.Look {
        guard canModel else { return .blueprint }
        return HouseSpec.Look(rawValue: stored) ?? spec.look
    }
}
