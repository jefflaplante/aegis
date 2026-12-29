import Foundation

// The house view: the `house` scene node and its frames (Conduit's
// docs/rich-client.md, "House view"). The gateway keeps the plan and where
// each device is; the drawing is this app's (AegisHouse, AegisKit's
// UI/House). Devices' states and commands travel as for `entity` nodes.

extension Capability {
    /// This client draws `house` nodes. In `gateway_info.supports` once a
    /// plan is stored that this connection may see.
    public static let houseV1 = "house.v1"
    /// It also draws the gateway's cameras placed in a house
    /// (`HousePlaced.camera`); no other client is sent one.
    public static let houseCamerasV1 = "house.cameras.v1"
}

/// `{"type": "house", "house": "home", "view": "3d", "floor": "ground"}`.
public struct HouseSpec: Hashable, Sendable {
    public static let nodeType = "house"
    public static let defaultHouse = "home"

    public enum Look: String, CaseIterable, Sendable {
        case model = "3d"
        case blueprint
    }

    public var house: String
    public var look: Look
    /// The floor it opens on; nil for the whole house.
    public var floor: String?

    public init(house: String = HouseSpec.defaultHouse, look: Look = .model, floor: String? = nil) {
        self.house = house
        self.look = look
        self.floor = floor
    }

    public init?(_ node: SceneNode) {
        guard node.type == Self.nodeType else { return nil }
        let id = node.string("house") ?? Self.defaultHouse
        guard Self.isValid(id) else { return nil }
        house = id
        look = node.string("view").flatMap(Look.init(rawValue:)) ?? .model
        floor = node.string("floor").flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The id goes into a path.
    public static func isValid(_ id: String) -> Bool {
        id.range(of: #"^[a-z0-9][a-z0-9_-]{0,63}$"#, options: .regularExpression) != nil
    }

    /// The house a tile consists of, if it is nothing else.
    public static func filling(_ root: SceneNode) -> HouseSpec? {
        var node = root
        while node.type == "stack" || node.type == "grid", node.children.count == 1 { node = node.children[0] }
        return HouseSpec(node)
    }
}

/// Where a device is: in the plan's frame at its default sizes, and as
/// fractions of the room's box, which hold when the walls move.
public struct HousePlaced: Codable, Equatable, Sendable, Identifiable {
    public var entity: String
    public var floor: String
    public var x: Double, y: Double
    /// The height in the building, not over the floor.
    public var z: Double
    public var room: String?
    public var dx: Double?, dy: Double?
    /// Outside the house: metres north and west of the point `dx`, `dy`
    /// names. Both or neither; a gateway keeps them if `outside` says so.
    public var ox: Double?, oy: Double?
    public var label: String?
    /// What it is drawn as, `light` or `switch`; nil: not said. The drawing
    /// only: commands and confirmations follow the entity.
    public var shows: String?

    /// For a door: whose picture stands over the question about it. A
    /// camera's placement id, or `doorCameraNone`; nil: none was chosen.
    /// `doorCameraAuto` takes a choice back, as nil says nothing.
    public var doorCamera: String?

    public static let showsLight = "light", showsSwitch = "switch"
    public static let doorCameraAuto = "auto", doorCameraNone = "none"

    private enum CodingKeys: String, CodingKey {
        case entity, floor, x, y, z, room, dx, dy, ox, oy, label, shows
        case doorCamera = "camera"
    }

    public var id: String { entity }

    private static let cameraPrefix = "camera:"
    /// What a camera of `/api/cameras` is placed under. No home entity has
    /// a colon in its id.
    public static func camera(_ id: String) -> String { cameraPrefix + id }
    /// The camera placed under this id; nil for a home entity, a Home
    /// Assistant `camera.*` included.
    public static func camera(in entity: String) -> String? {
        guard entity.hasPrefix(cameraPrefix) else { return nil }
        let id = String(entity.dropFirst(cameraPrefix.count))
        return CameraID.isValid(id) ? id : nil
    }
    public var camera: String? { Self.camera(in: entity) }

    public var isOutside: Bool { ox != nil && oy != nil }

    /// A light, or a switch that turns one on: most do, so a switch is one
    /// unless its owner says otherwise.
    public var isLight: Bool {
        switch EntityID.domain(of: entity) {
        case "light": return true
        case "switch": return shows != Self.showsSwitch
        default: return false
        }
    }

    public init(
        entity: String, floor: String, x: Double, y: Double, z: Double, room: String? = nil, dx: Double? = nil,
        dy: Double? = nil, label: String? = nil, shows: String? = nil, ox: Double? = nil, oy: Double? = nil,
        doorCamera: String? = nil
    ) {
        self.entity = entity
        self.floor = floor
        self.x = x
        self.y = y
        self.z = z
        self.room = room
        self.dx = dx
        self.dy = dy
        self.ox = ox
        self.oy = oy
        self.label = label
        self.shows = shows
        self.doorCamera = doorCamera
    }
}

/// A Home Assistant automation: what starts it and what it acts on.
public struct HouseAutomation: Decodable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var triggers: [String]
    public var targets: [String]

    enum CodingKeys: String, CodingKey { case id, name, triggers, targets }

    public init(id: String, name: String, triggers: [String] = [], targets: [String] = []) {
        self.id = id
        self.name = name
        self.triggers = triggers
        self.targets = targets
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        let name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        self.name = name.isEmpty ? id : name
        triggers = (try? c.decodeIfPresent([String].self, forKey: .triggers)) ?? []
        targets = (try? c.decodeIfPresent([String].self, forKey: .targets)) ?? []
    }
}

/// One entry of the picker: a device that is not in the house yet.
public struct HouseCandidate: Decodable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var domain: String
    public var area: String?
    public var controllable: Bool

    enum CodingKeys: String, CodingKey { case id, name, domain, area, controllable }

    public init(id: String, name: String, domain: String? = nil, area: String? = nil, controllable: Bool = true) {
        self.id = id
        self.name = name
        self.domain = domain ?? EntityID.domain(of: id)
        self.area = area
        self.controllable = controllable
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        let name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        self.name = name.isEmpty ? id : name
        domain = (try? c.decodeIfPresent(String.self, forKey: .domain)) ?? EntityID.domain(of: id)
        area = EntityState.cleanArea(try? c.decodeIfPresent(String.self, forKey: .area))
        controllable = (try? c.decodeIfPresent(Bool.self, forKey: .controllable)) ?? false
    }
}

/// A list whose unreadable entries are left out.
private struct Lenient<Element: Decodable>: Decodable {
    var items: [Element] = []
    private struct Skip: Decodable {}

    init(from decoder: Decoder) throws {
        var list = try decoder.unkeyedContainer()
        while !list.isAtEnd {
            if let item = try? list.decode(Element.self) { items.append(item) } else { _ = try list.decode(Skip.self) }
        }
    }
}

// MARK: From the gateway

/// `house_state`: everything about a house but its drawing.
public struct HouseStateIn: Decodable, Equatable, Sendable {
    public var requestID: String?
    public var house: String
    /// Names the plan's content (the plan route's ETag); nil without a plan.
    public var plan: String?
    public var rev: Int64
    public var placements: [HousePlaced]
    /// This connection may place devices.
    public var editable: Bool
    public var automations: [HouseAutomation]
    /// Whether anything is known of what starts the automations and what
    /// they act on.
    public var relations: Bool
    /// The gateway keeps what a device is drawn as (`HousePlaced.shows`).
    public var shows: Bool
    /// The gateway keeps places outside the house (`HousePlaced.ox`).
    public var outside: Bool
    /// The gateway tells of cameras here and keeps the one chosen for a
    /// door (`HousePlaced.doorCamera`).
    public var doorCameras: Bool

    enum CodingKeys: String, CodingKey {
        case house, plan, rev, placements, editable, automations, relations, shows, outside
        case doorCameras = "door_cameras"
        case requestID = "request_id"
    }

    public init(
        requestID: String? = nil, house: String = HouseSpec.defaultHouse, plan: String?, rev: Int64 = 0,
        placements: [HousePlaced] = [], editable: Bool = false, automations: [HouseAutomation] = [], relations: Bool = false,
        shows: Bool = false, outside: Bool = false, doorCameras: Bool = false
    ) {
        self.requestID = requestID
        self.house = house
        self.plan = plan
        self.rev = rev
        self.placements = placements
        self.editable = editable
        self.automations = automations
        self.relations = relations
        self.shows = shows
        self.outside = outside
        self.doorCameras = doorCameras
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        requestID = try? c.decodeIfPresent(String.self, forKey: .requestID)
        house = (try? c.decodeIfPresent(String.self, forKey: .house)) ?? HouseSpec.defaultHouse
        let tag = (try? c.decodeIfPresent(String.self, forKey: .plan)) ?? ""
        plan = tag.isEmpty ? nil : tag
        rev = (try? c.decodeIfPresent(Int64.self, forKey: .rev)) ?? 0
        placements = (try? c.decodeIfPresent(Lenient<HousePlaced>.self, forKey: .placements))?.items ?? []
        editable = (try? c.decodeIfPresent(Bool.self, forKey: .editable)) ?? false
        automations = (try? c.decodeIfPresent(Lenient<HouseAutomation>.self, forKey: .automations))?.items ?? []
        relations = (try? c.decodeIfPresent(Bool.self, forKey: .relations)) ?? false
        shows = (try? c.decodeIfPresent(Bool.self, forKey: .shows)) ?? false
        outside = (try? c.decodeIfPresent(Bool.self, forKey: .outside)) ?? false
        doorCameras = (try? c.decodeIfPresent(Bool.self, forKey: .doorCameras)) ?? false
    }
}

/// `house_changed`: one device moved, came or went, on another device.
public struct HouseChangedIn: Decodable, Equatable, Sendable {
    public var house: String
    public var rev: Int64
    public var placed: HousePlaced?
    public var removed: String?

    public init(house: String = HouseSpec.defaultHouse, rev: Int64, placed: HousePlaced? = nil, removed: String? = nil) {
        self.house = house
        self.rev = rev
        self.placed = placed
        self.removed = removed
    }
}

/// `house_result`: the answer to placing or removing a device, and the
/// refusal of anything else about a house.
public struct HouseResultIn: Decodable, Equatable, Sendable {
    public var requestID: String
    public var ok: Bool
    public var code: String?
    public var message: String?
    public var house: String?
    public var rev: Int64?
    public var placed: HousePlaced?

    enum CodingKeys: String, CodingKey {
        case ok, code, message, house, rev, placed
        case requestID = "request_id"
    }

    public init(
        requestID: String, ok: Bool, code: String? = nil, message: String? = nil, house: String? = nil, rev: Int64? = nil,
        placed: HousePlaced? = nil
    ) {
        self.requestID = requestID
        self.ok = ok
        self.code = code
        self.message = message
        self.house = house
        self.rev = rev
        self.placed = placed
    }

    /// What to tell the user.
    public var notice: String {
        switch code {
        case "no_plan": return "The gateway has no plan of this house."
        case "unknown_entity": return "The gateway does not know this device."
        case "not_placed": return "The device was removed already."
        case "full": return "The house holds no more devices."
        case "rate_limited": return "Too many changes at once. Try again in a moment."
        case "not_allowed": return "Only the owner can move devices."
        case "unavailable": return "The gateway cannot change the house right now."
        default:
            let text = (message ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? "The gateway refused the change." : text
        }
    }
}

/// `house_entities_list`: a page of the picker.
public struct HouseEntitiesListIn: Decodable, Equatable, Sendable {
    public var requestID: String
    public var house: String
    public var entities: [HouseCandidate]
    public var more: Bool

    enum CodingKeys: String, CodingKey {
        case house, entities, more
        case requestID = "request_id"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        requestID = try c.decode(String.self, forKey: .requestID)
        house = (try? c.decodeIfPresent(String.self, forKey: .house)) ?? HouseSpec.defaultHouse
        entities = (try? c.decodeIfPresent(Lenient<HouseCandidate>.self, forKey: .entities))?.items ?? []
        more = (try? c.decodeIfPresent(Bool.self, forKey: .more)) ?? false
    }
}

// MARK: To the gateway

public struct HouseGetOut: Encodable, Equatable, Sendable {
    public let type = "house_get"
    public var requestID: String
    public var house: String

    enum CodingKeys: String, CodingKey {
        case type, house
        case requestID = "request_id"
    }

    public init(requestID: String, house: String) {
        self.requestID = requestID
        self.house = house
    }
}

public struct HousePlaceOut: Encodable, Equatable, Sendable {
    public var requestID: String
    public var house: String
    public var placed: HousePlaced

    private enum CodingKeys: String, CodingKey {
        case type, house
        case requestID = "request_id"
    }

    public init(requestID: String, house: String, placed: HousePlaced) {
        self.requestID = requestID
        self.house = house
        self.placed = placed
    }

    public func encode(to encoder: Encoder) throws {
        try placed.encode(to: encoder)
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode("house_place", forKey: .type)
        try c.encode(requestID, forKey: .requestID)
        try c.encode(house, forKey: .house)
    }
}

public struct HouseUnplaceOut: Encodable, Equatable, Sendable {
    public let type = "house_unplace"
    public var requestID: String
    public var house: String
    public var entity: String

    enum CodingKeys: String, CodingKey {
        case type, house, entity
        case requestID = "request_id"
    }

    public init(requestID: String, house: String, entity: String) {
        self.requestID = requestID
        self.house = house
        self.entity = entity
    }
}

public struct HouseEntitiesOut: Encodable, Equatable, Sendable {
    public let type = "house_entities"
    public var requestID: String
    public var house: String
    public var query: String?
    public var after: String?

    enum CodingKeys: String, CodingKey {
        case type, house, query, after
        case requestID = "request_id"
    }

    public init(requestID: String, house: String, query: String? = nil, after: String? = nil) {
        self.requestID = requestID
        self.house = house
        self.query = query
        self.after = after
    }
}

// MARK: State

/// What is in a house, by the gateway's frames, with this device's own
/// changes laid over it until they are answered.
public struct HouseContents: Equatable, Sendable {
    public private(set) var state: HouseStateIn?
    /// Changes sent and not answered: the placement, or nil for a removal.
    public private(set) var pending: [Change] = []

    public struct Change: Equatable, Sendable {
        public var requestID: String
        public var entity: String
        public var placed: HousePlaced?

        public init(requestID: String, entity: String, placed: HousePlaced?) {
            self.requestID = requestID
            self.entity = entity
            self.placed = placed
        }
    }

    public init() {}

    public var placements: [HousePlaced] {
        var all = state?.placements ?? []
        for change in pending {
            let at = all.firstIndex { $0.entity == change.entity }
            switch (at, change.placed) {
            case (let at?, let placed?): all[at] = placed
            case (nil, let placed?): all.append(placed)
            case (let at?, nil): all.remove(at: at)
            case (nil, nil): break
            }
        }
        return all
    }

    public func placed(_ entity: String) -> HousePlaced? { placements.first { $0.entity == entity } }

    public mutating func take(_ frame: HouseStateIn) {
        // An answer that was overtaken by a change says less than is known.
        if let state, state.plan == frame.plan, frame.rev < state.rev { return }
        state = frame
    }

    /// False: a change is missing, so the house has to be asked for again.
    public mutating func take(_ frame: HouseChangedIn) -> Bool {
        guard let rev = state?.rev else { return false }
        if frame.rev <= rev { return true }
        apply(placed: frame.placed, removed: frame.removed)
        guard frame.rev == rev + 1 else { return false }
        state?.rev = frame.rev
        return true
    }

    public mutating func send(_ change: Change) { pending.append(change) }

    /// The change `result` answers, taken out of those waiting; `gap` when
    /// another change came in between. Nil: it answers none of them.
    public mutating func take(_ result: HouseResultIn) -> (change: Change, gap: Bool)? {
        guard let at = pending.firstIndex(where: { $0.requestID == result.requestID }) else { return nil }
        let change = pending.remove(at: at)
        guard result.ok else { return (change, false) }
        if change.placed == nil {
            apply(placed: nil, removed: change.entity)
        } else {
            apply(placed: result.placed ?? change.placed, removed: nil)
        }
        let gap = result.rev.map { rev in rev > (state?.rev ?? 0) + 1 } ?? false
        if let rev = result.rev, !gap, rev > (state?.rev ?? 0) { state?.rev = rev }
        return (change, gap)
    }

    /// The connection went: what was sent may or may not have arrived. The
    /// next `house_state` says.
    public mutating func offline() {
        pending = []
        state?.editable = false
    }

    /// Everything after a reconnect counts, whatever its number.
    public mutating func restart(_ frame: HouseStateIn) {
        pending = []
        state = frame
    }

    private mutating func apply(placed: HousePlaced?, removed: String?) {
        if let placed {
            if let at = state?.placements.firstIndex(where: { $0.entity == placed.entity }) {
                state?.placements[at] = placed
            } else {
                state?.placements.append(placed)
            }
        }
        if let removed { state?.placements.removeAll { $0.entity == removed } }
    }
}
