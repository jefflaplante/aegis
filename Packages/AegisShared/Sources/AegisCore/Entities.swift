import Foundation

// Home devices: the `entity_state`, `entity_command` and `entity_result`
// frames (Conduit's home entities contract, v1). The gateway owns every
// decision: which devices exist, their names, what a command may do and
// whether it needs a confirmation or a code. This app holds no Home
// Assistant or MQTT credentials; it draws what it is sent and sends what the
// user taps.
//
// Decoding is lenient on purpose. A gateway older or newer than this build
// may leave a field out, add one, or send a value this build has no name
// for; none of that may fail a frame.

extension Capability {
    /// This client draws `entity` nodes and wants `entity_state` frames; it
    /// may send `entity_command`.
    public static let entities = "entities"
    /// Everything this build declares in `client_hello`.
    public static let declared: [String] = [
        surfaceV1, surfaceHomeV1, surfaceHomePagesV1, surfaceViewsV1, surfaceListV1, surfaceListV2, surfaceSheetV1,
        surfaceHealthV1, sessionInfoV1, entities, sharedV1,
        threadsV1, camerasV1, camerasWallV1, camerasEventsV1, surfaceFlapV1, surfaceMediaV1, surfaceRichV1, surfaceLayoutV1, surfaceCompactV1,
        surfaceBarsV1, surfaceFormsV1, houseV1, houseCamerasV1,
    ]
}

/// Entity ids as the contract allows them: `domain.object`, lowercase.
public enum EntityID {
    public static let maxLength = 96

    public static func isValid(_ id: String) -> Bool {
        guard !id.isEmpty, id.count <= maxLength else { return false }
        return id.range(of: #"^[a-z_]+\.[a-z0-9_]+$"#, options: .regularExpression) != nil
    }

    /// The part before the dot ("light" for "light.kitchen_ceiling").
    public static func domain(of id: String) -> String {
        guard let dot = id.firstIndex(of: ".") else { return "" }
        return String(id[..<dot])
    }
}

/// What the gateway says an entity can be asked to do.
public enum EntityCapability: String, CaseIterable, Sendable {
    case onOff = "on_off"
    case brightness
    case colorTemp = "color_temp"
    case percentage
    case position
    case stop
    case lock
    case targetTemperature = "target_temperature"
    case hvacMode = "hvac_mode"
    case arm
    /// A scene can be activated, a script started (contract v1.5).
    case run
    /// A door can be unlocked for a moment; it locks by itself (contract
    /// v1.10).
    case unlock
}

/// How the gateway guards commands to an entity. Drawn only as a hint (a
/// small lock for `locked`); the gateway enforces it.
public enum EntityTier: String, Sendable {
    case direct, confirm, locked
}

/// One device as the gateway reports it, with values already normalized
/// (brightness 0-100, cover position 100 = open, temperatures in `unit`).
public struct EntityState: Decodable, Equatable, Sendable, Identifiable {
    public var id: String
    public var domain: String
    /// The gateway's name for it; may be empty.
    public var name: String
    public var state: String
    public var attributes: [String: JSONValue]
    /// Capability names as sent; ones this build does not know are kept
    /// and ignored.
    public var capabilities: [String]
    public var available: Bool
    /// False: no command will be accepted, draw it read-only.
    public var controllable: Bool
    /// Nil when the gateway did not say or said something this build does
    /// not know.
    public var tier: EntityTier?
    public var ts: String?
    /// Snapshot frames only (contract v1.3): past values of the reading a
    /// `spark` node is bound to, oldest first, at most
    /// `EntitySeries.maxPoints`. Nil when absent or not a list; entries
    /// that are not finite numbers are skipped.
    public var history: [Double]?
    /// The gateway's area name for the device ("Kitchen"), when it knows
    /// one (contract v1.3). Nil when absent, empty or not a string.
    public var area: String?

    enum CodingKeys: String, CodingKey {
        case id, domain, name, state, attributes, capabilities, available, controllable, tier, ts, history, area
    }

    public init(
        id: String, domain: String? = nil, name: String = "", state: String = "unknown",
        attributes: [String: JSONValue] = [:], capabilities: [String] = [], available: Bool = true,
        controllable: Bool = false, tier: EntityTier? = .direct, ts: String? = nil, history: [Double]? = nil,
        area: String? = nil
    ) {
        self.id = id
        self.domain = (domain ?? "").isEmpty ? EntityID.domain(of: id) : (domain ?? "")
        self.name = name
        self.state = state
        self.attributes = attributes
        self.capabilities = capabilities
        self.available = available
        self.controllable = controllable
        self.tier = tier
        self.ts = ts
        self.history = history.map { Self.cleanHistory($0) }
        self.area = Self.cleanArea(area)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = try c.decode(String.self, forKey: .id)
        guard !id.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .id, in: c, debugDescription: "empty entity id")
        }
        self.id = id
        let domain = (try? c.decodeIfPresent(String.self, forKey: .domain)) ?? ""
        self.domain = domain.isEmpty ? EntityID.domain(of: id) : domain
        self.name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        let raw = try? c.decodeIfPresent(JSONValue.self, forKey: .state)
        self.state = Self.stateText(raw)
        self.attributes = (try? c.decodeIfPresent([String: JSONValue].self, forKey: .attributes)) ?? [:]
        self.capabilities = ((try? c.decodeIfPresent([JSONValue].self, forKey: .capabilities)) ?? [])
            .compactMap(\.stringValue)
        self.available = (try? c.decodeIfPresent(Bool.self, forKey: .available)) ?? true
        // Commands are offered only when the gateway says so.
        self.controllable = (try? c.decodeIfPresent(Bool.self, forKey: .controllable)) ?? false
        self.tier = (try? c.decodeIfPresent(String.self, forKey: .tier)).flatMap(EntityTier.init(rawValue:))
        self.ts = try? c.decodeIfPresent(String.self, forKey: .ts)
        let history: JSONValue? = try? c.decodeIfPresent(JSONValue.self, forKey: .history)
        if let list = history?.arrayValue {
            self.history = Self.cleanHistory(list.compactMap(\.numberValue))
        } else {
            self.history = nil
        }
        self.area = Self.cleanArea(try? c.decodeIfPresent(String.self, forKey: .area))
    }

    /// Finite numbers only, the newest `EntitySeries.maxPoints` of them.
    static func cleanHistory(_ values: [Double]) -> [Double] {
        Array(values.filter(\.isFinite).suffix(EntitySeries.maxPoints))
    }

    static func cleanArea(_ area: String?) -> String? {
        guard let text = area?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    /// `state` is a string in the contract; a sensor reading sent as a
    /// number is taken as its text rather than dropped.
    private static func stateText(_ value: JSONValue?) -> String {
        switch value {
        case .string(let text)?: return text
        case .number(let number)?:
            if abs(number) < 1e15, number == number.rounded() { return String(Int64(number)) }
            return String(number)
        case .bool(let on)?: return on ? "on" : "off"
        default: return "unknown"
        }
    }

    /// What the gateway sends for an entity a scene names that it does not
    /// know, and what this app shows before it has heard anything.
    public static func unknown(id: String) -> EntityState {
        EntityState(id: id, state: "unknown", available: false, controllable: false, tier: .direct)
    }

    // MARK: Attributes

    /// A numeric attribute. A number sent as a string is read too.
    public func number(_ key: String) -> Double? {
        switch attributes[key] {
        case .number(let value)?: return value.isFinite ? value : nil
        case .string(let text)?: return Double(text).flatMap { $0.isFinite ? $0 : nil }
        default: return nil
        }
    }

    public func text(_ key: String) -> String? {
        guard let value = attributes[key]?.stringValue, !value.isEmpty else { return nil }
        return value
    }

    public var brightness: Double? { number("brightness") }
    public var colorTempK: Double? { number("color_temp_k") }
    public var percentage: Double? { number("percentage") }
    public var position: Double? { number("position") }
    /// Climate: the current temperature.
    public var temperature: Double? { number("temperature") }
    public var targetTemperature: Double? { number("target_temperature") }
    public var targetLow: Double? { number("target_low") }
    public var targetHigh: Double? { number("target_high") }
    public var hvacAction: String? { text("hvac_action") }
    public var humidity: Double? { number("humidity") }
    public var unit: String? { text("unit") }
    /// Climate: the lowest and highest target the device accepts.
    public var minValue: Double? { number("min") }
    public var maxValue: Double? { number("max") }
    public var deviceClass: String? { text("device_class") }
    /// Of a lock that also knows its door: "open" or "closed".
    public var doorPosition: String? { text("door").flatMap { ["open", "closed"].contains($0) ? $0 : nil } }
    /// A door that locks itself again: it is unlocked, and never locked by hand.
    public var unlocksOnly: Bool { has(.unlock) && !has(.lock) }
    /// Climate: the modes the device supports, when the gateway says.
    public var hvacModes: [String]? {
        guard let list = attributes["hvac_modes"]?.arrayValue else { return nil }
        return list.compactMap(\.stringValue)
    }
    public var battery: Double? { number("battery") }
    public var linkQuality: Double? { number("link_quality") }

    public func has(_ capability: EntityCapability) -> Bool {
        capabilities.contains(capability.rawValue)
    }

    public var isOn: Bool { state == "on" }
}

/// An `entity_state` frame. A snapshot replaces everything the client
/// holds; otherwise the entities are merged in by id.
public struct EntityStateIn: Decodable, Equatable, Sendable {
    public var snapshot: Bool
    public var entities: [EntityState]

    enum CodingKeys: String, CodingKey { case snapshot, entities }

    public init(snapshot: Bool, entities: [EntityState]) {
        self.snapshot = snapshot
        self.entities = entities
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        snapshot = (try? c.decodeIfPresent(Bool.self, forKey: .snapshot)) ?? false
        // One entry this build cannot read is skipped, not the frame.
        let entries = (try? c.decodeIfPresent([Lossy].self, forKey: .entities)) ?? []
        entities = entries.compactMap(\.value)
    }

    private struct Lossy: Decodable {
        let value: EntityState?
        init(from decoder: Decoder) { value = try? EntityState(from: decoder) }
    }
}

/// What to ask a device to do: an action and its optional value object.
public struct EntityCommand: Equatable, Sendable {
    public var action: String
    public var value: [String: JSONValue]?

    public init(action: String, value: [String: JSONValue]? = nil) {
        self.action = action
        self.value = value
    }
}

/// An `entity_command` frame. `code` is what the user typed for a
/// `needs: "code"` answer; it exists only in this frame and is never kept,
/// so the type does not print it.
public struct EntityCommandOut: Encodable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let type = "entity_command"
    public var requestID: String
    public var entity: String
    public var action: String
    public var value: [String: JSONValue]?
    public var confirmToken: String?
    public var code: String?

    enum CodingKeys: String, CodingKey {
        case type, entity, action, value, code
        case requestID = "request_id"
        case confirmToken = "confirm_token"
    }

    public init(
        requestID: String, entity: String, command: EntityCommand, confirmToken: String? = nil, code: String? = nil
    ) {
        self.requestID = requestID
        self.entity = entity
        self.action = command.action
        self.value = (command.value ?? [:]).isEmpty ? nil : command.value
        self.confirmToken = confirmToken
        self.code = code
    }

    public var description: String {
        "entity_command \(requestID) \(entity) \(action)\(confirmToken == nil ? "" : " confirmed")\(code == nil ? "" : " code=<hidden>")"
    }

    public var debugDescription: String { description }
}

/// The second step some commands need before the gateway carries them out.
public enum EntityNeeds: String, Sendable {
    /// Show the gateway's prompt with Cancel and the verb.
    case confirm
    /// Show the gateway's prompt and a secure field.
    case code
}

/// An `entity_result` frame: the answer to one `entity_command`. The state
/// change itself arrives as `entity_state`.
public struct EntityResultIn: Decodable, Equatable, Sendable {
    public var requestID: String
    public var entity: String
    public var ok: Bool
    /// Why not, as a code (`not_shown`, `denied`, `rate_limited`,
    /// `unavailable`, `not_controllable`, `invalid`, `failed`, or one this
    /// build does not know).
    public var code: String?
    public var error: String?
    /// The raw `needs` value; see `needs`.
    public var needsRaw: String?
    public var prompt: String?
    public var confirmToken: String?
    /// The gateway timed out waiting for the device (contract v1.6): the
    /// command may still have gone through. Only meaningful with
    /// `code == "unavailable"`; absent or not a bool reads as false.
    public var noAnswer: Bool

    enum CodingKeys: String, CodingKey {
        case entity, ok, code, error, prompt
        case requestID = "request_id"
        case needsRaw = "needs"
        case confirmToken = "confirm_token"
        case noAnswer = "no_answer"
    }

    public init(
        requestID: String, entity: String, ok: Bool, code: String? = nil, error: String? = nil,
        needs: EntityNeeds? = nil, prompt: String? = nil, confirmToken: String? = nil,
        noAnswer: Bool = false
    ) {
        self.requestID = requestID
        self.entity = entity
        self.ok = ok
        self.code = code
        self.error = error
        self.needsRaw = needs?.rawValue
        self.prompt = prompt
        self.confirmToken = confirmToken
        self.noAnswer = noAnswer
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        requestID = (try? c.decodeIfPresent(String.self, forKey: .requestID)) ?? ""
        entity = (try? c.decodeIfPresent(String.self, forKey: .entity)) ?? ""
        ok = (try? c.decodeIfPresent(Bool.self, forKey: .ok)) ?? false
        code = try? c.decodeIfPresent(String.self, forKey: .code)
        error = try? c.decodeIfPresent(String.self, forKey: .error)
        needsRaw = try? c.decodeIfPresent(String.self, forKey: .needsRaw)
        prompt = try? c.decodeIfPresent(String.self, forKey: .prompt)
        confirmToken = try? c.decodeIfPresent(String.self, forKey: .confirmToken)
        noAnswer = (try? c.decodeIfPresent(Bool.self, forKey: .noAnswer)) ?? false
    }

    /// The second step asked for, when this build knows it.
    public var needs: EntityNeeds? { needsRaw.flatMap(EntityNeeds.init(rawValue:)) }

    /// Shown instead of "Device offline" when the gateway timed out waiting
    /// for the device: a slow lock or cover may still act.
    public static let noAnswerMessage = "No answer in time. It may still have gone through."

    /// A few words for the control that sent the command.
    public var shortMessage: String {
        if needsRaw != nil, needs == nil { return "Needs a step this app cannot do" }
        switch code {
        case "not_shown": return "Not on this screen"
        case "denied": return "Not allowed"
        case "rate_limited": return "Too many commands"
        case "unavailable": return noAnswer ? Self.noAnswerMessage : "Device offline"
        case "not_controllable": return "Read-only"
        case "invalid": return "Not accepted"
        case "failed": return "Command failed"
        default:
            let text = (error ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return "Command failed" }
            return text.count > 60 ? String(text.prefix(59)) + "\u{2026}" : text
        }
    }
}
