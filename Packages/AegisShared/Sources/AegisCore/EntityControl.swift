import Foundation

/// What an `entity` node asks to be drawn as (`show`). Anything this build
/// does not know reads as `auto`.
public enum EntityShow: String, CaseIterable, Sendable {
    case auto, toggle, slider, value, buttons
}

/// An `entity` scene node: `{"type": "entity", "entity": "light.kitchen_ceiling",
/// "label": "Ceiling", "show": "auto"}`. Nil for a node whose `entity` is
/// missing or not a valid id; the view draws a harmless placeholder then.
public struct EntityNodeSpec: Equatable, Sendable {
    public static let nodeType = "entity"

    public var entity: String
    public var label: String?
    public var show: EntityShow
    /// `sig_digits`: a sensor's numeric state is rounded to this many
    /// significant digits in the readout (home contract v1.7).
    public var sigDigits: Int?
    /// `icon`: replaces the picture picked from the device's kind (home
    /// contract v1.8). Nil, also for a name this build does not know: the
    /// automatic picture.
    public var icon: EntityIconName?
    /// `style`: how much room the device takes. Unknown reads as `auto`.
    public var style: EntityStyle
    /// `control`: the controls of a full row. Unknown reads as the default.
    public var control: EntityControlSet

    public init(
        entity: String, label: String? = nil, show: EntityShow = .auto, sigDigits: Int? = nil,
        icon: EntityIconName? = nil, style: EntityStyle = .auto, control: EntityControlSet = .standard
    ) {
        self.entity = entity
        self.label = label
        self.show = show
        self.sigDigits = sigDigits
        self.icon = icon
        self.style = style
        self.control = control
    }

    public init?(_ node: SceneNode) {
        guard node.type == Self.nodeType, let id = node.string("entity"), EntityID.isValid(id) else { return nil }
        entity = id
        let label = node.string("label")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.label = label.isEmpty ? nil : label
        show = node.string("show").flatMap(EntityShow.init(rawValue:)) ?? .auto
        sigDigits = SceneFormat.sigDigits(node)
        icon = node.string("icon").flatMap(EntityIconName.init(rawValue:))
        style = node.string("style").flatMap(EntityStyle.init(rawValue:)) ?? .auto
        control = node.string("control").flatMap(EntityControlSet.init(rawValue:)) ?? .standard
    }
}

/// The level a slider sets; the raw value is the attribute and the `set`
/// value key.
public enum EntitySlider: String, Sendable {
    case brightness, percentage, position
}

/// What to draw for an entity.
public enum EntityControlKind: Equatable, Sendable {
    case toggle
    /// A level from 0 to 100, with a switch beside it for lights and fans.
    case slider(EntitySlider, toggle: Bool)
    /// A readout only.
    case value
    /// A row of buttons (`EntityControl.buttons(for:)`).
    case buttons
    case thermostat
    case lock
    case alarm
    /// One button that activates a scene or starts a script (contract
    /// v1.5); see EntityRun.swift.
    case run
    /// On/off shown as a lit mark, read-only.
    case indicator
    case unavailable
}

/// A labelled command, for rows of buttons.
public struct EntityButton: Equatable, Sendable, Identifiable {
    public var title: String
    public var command: EntityCommand
    /// Titles are unique within a row (three "arm" buttons share an action).
    public var id: String { title }

    public init(title: String, command: EntityCommand) {
        self.title = title
        self.command = command
    }
}

/// What the gateway's guess for a command amounts to (see EntityPrediction).
public struct EntityGuess: Equatable, Sendable {
    public var state: String?
    public var attributes: [String: JSONValue]
    public var accepts: Set<String>?
}

/// The decisions behind an entity control: what to draw, what a gesture
/// sends, and what the app expects it to do. Pure, so it is tested without
/// any interface.
public enum EntityControl {
    static let onOffDomains: Set<String> = ["light", "switch", "fan", "input_boolean"]

    // MARK: What to draw

    public static func kind(for state: EntityState?, show: EntityShow) -> EntityControlKind {
        guard let state, state.available else { return .unavailable }
        if show == .value || !state.controllable { return readOnlyKind(state) }
        switch state.domain {
        case "light":
            if show == .buttons { return .buttons }
            if state.has(.brightness), show != .toggle { return .slider(.brightness, toggle: true) }
            return .toggle
        case "fan":
            if show == .buttons { return .buttons }
            if state.has(.percentage), show != .toggle { return .slider(.percentage, toggle: true) }
            return .toggle
        case "switch", "input_boolean":
            return show == .buttons ? .buttons : .toggle
        case "cover":
            if show == .slider, state.has(.position) { return .slider(.position, toggle: false) }
            return .buttons
        case "lock": return .lock
        // A door that a reader guards: all one can do is unlock it for a moment.
        case "button": return state.has(.unlock) ? .lock : .value
        case "climate": return .thermostat
        // A state outside the contract is shown as text, with no buttons.
        case "alarm_control_panel": return alarmPhase(state).isKnown ? .alarm : .value
        case "binary_sensor": return .indicator
        case "sensor": return .value
        case "scene", "script": return runKind(state)
        default:
            guard state.has(.onOff) else { return .value }
            return show == .buttons ? .buttons : .toggle
        }
    }

    private static func readOnlyKind(_ state: EntityState) -> EntityControlKind {
        state.domain == "binary_sensor" || onOffDomains.contains(state.domain) ? .indicator : .value
    }

    /// The buttons a `.buttons` control shows.
    public static func buttons(for state: EntityState) -> [EntityButton] {
        if state.domain == "cover" {
            var row = [EntityButton(title: "Open", command: EntityCommand(action: "open"))]
            if state.has(.stop) { row.append(EntityButton(title: "Stop", command: EntityCommand(action: "stop"))) }
            row.append(EntityButton(title: "Close", command: EntityCommand(action: "close")))
            return row
        }
        return [
            EntityButton(title: "On", command: EntityCommand(action: "turn_on")),
            EntityButton(title: "Off", command: EntityCommand(action: "turn_off")),
        ]
    }

    // MARK: What a gesture sends

    /// A switch flipped: the explicit opposite of what is shown, never
    /// `toggle`, so a repeated tap cannot undo itself.
    public static func toggle(_ shown: EntityState) -> EntityCommand {
        EntityCommand(action: shown.isOn ? "turn_off" : "turn_on")
    }

    /// A slider let go at `level` (0-100, rounded).
    public static func setLevel(_ slider: EntitySlider, to level: Double) -> EntityCommand {
        let clamped = level.isFinite ? min(100, max(0, level.rounded())) : 0
        return EntityCommand(action: "set", value: [slider.rawValue: .number(clamped)])
    }

    /// The level a slider shows.
    public static func level(_ slider: EntitySlider, of state: EntityState) -> Double {
        let value: Double?
        switch slider {
        case .brightness: value = state.brightness ?? (state.isOn ? 100 : 0)
        case .percentage: value = state.percentage ?? (state.isOn ? 100 : 0)
        case .position: value = state.position ?? (state.state == "open" ? 100 : 0)
        }
        return min(100, max(0, value ?? 0))
    }

    /// Thermostat target steps: half a degree Celsius, one degree Fahrenheit.
    public static func temperatureStep(unit: String?) -> Double {
        let unit = (unit ?? "").uppercased()
        return unit.hasSuffix("F") ? 1 : 0.5
    }

    /// One step of the thermostat's target up or down, to the next value on
    /// the step grid in that direction and within the device's `min`/`max`.
    /// A target outside the limits moves to the nearest limit, and the
    /// button that would take it further out does nothing. Nil when there is
    /// no single target or the step would change nothing.
    public static func stepTarget(_ state: EntityState, up: Bool) -> EntityCommand? {
        guard let target = state.targetTemperature else { return nil }
        let step = temperatureStep(unit: state.unit)
        let low = state.minValue
        let high = state.maxValue
        let slack = 1e-9
        var next: Double
        if up {
            if let high, target >= high - slack { return nil }
            if let low, target < low - slack {
                next = low
            } else {
                next = (floor(target / step + slack) + 1) * step
            }
            if let high { next = min(high, next) }
        } else {
            if let low, target <= low + slack { return nil }
            if let high, target > high + slack {
                next = high
            } else {
                next = (ceil(target / step - slack) - 1) * step
            }
            if let low { next = max(low, next) }
        }
        guard abs(next - target) > slack else { return nil }
        return EntityCommand(action: "set", value: ["target_temperature": .number(next)])
    }

    /// The modes the contract lets a client set. A device may report
    /// others (`dry`, `fan_only`, contract v1.2); they are shown as text and
    /// never offered.
    public static let hvacModes = ["off", "heat", "cool", "heat_cool", "auto"]

    /// The modes to offer: those of the device's own list (`hvac_modes`)
    /// that the contract lets a client set, when the gateway sends a list;
    /// otherwise every settable mode. Each once, in the device's order.
    public static func modes(for state: EntityState) -> [String] {
        let own = state.hvacModes ?? []
        guard !own.isEmpty else { return hvacModes }
        var seen = Set<String>()
        return own.filter { hvacModes.contains($0) && seen.insert($0).inserted }
    }

    public static func setHVACMode(_ mode: String) -> EntityCommand {
        EntityCommand(action: "set", value: ["hvac_mode": .string(mode)])
    }

    /// Lock or unlock, the opposite of what is shown. A door behind a reader
    /// locks by itself: only unlock.
    public static func lockCommand(_ shown: EntityState) -> EntityCommand {
        if shown.unlocksOnly || shown.domain == "button" { return EntityCommand(action: "unlock") }
        return EntityCommand(action: ["locked", "locking"].contains(shown.state) ? "unlock" : "lock")
    }

    public static let armModes = ["home", "away", "night"]

    public static func arm(_ mode: String) -> EntityCommand {
        EntityCommand(action: "arm", value: ["mode": .string(mode)])
    }

    public static let disarm = EntityCommand(action: "disarm")

    /// Actions on security devices. They are never shown before the
    /// gateway accepted them, and a second one waits for the first.
    /// `run` (a scene or script) is among them: what it does is opaque.
    public static let guardedActions: Set<String> = ["lock", "unlock", "arm", "disarm", "open", "close", "run"]
    /// Domains whose buttons are disabled while a command to them is in
    /// flight or waiting for a confirmation, and whose unanswered command
    /// is let go after `EntityCommandQueue.guardedAnswerTimeout`. Scenes
    /// and scripts are among them, so a second tap cannot run one twice.
    public static let guardedDomains: Set<String> = ["lock", "button", "alarm_control_panel", "cover", "scene", "script", "automation"]

    /// Whether to show `action` before the gateway confirms it: only for
    /// a direct-tier entity and an action that is not a security one, or
    /// for any command the user has just confirmed. Never for `run`, not
    /// even confirmed: a scene or script has no state to guess (v1.5).
    public static func predictsOnSend(_ state: EntityState, action: String, confirmed: Bool) -> Bool {
        if action == "run" { return false }
        if confirmed { return true }
        return state.tier == .direct && !guardedActions.contains(action)
    }

    /// The confirm button of a `needs: "confirm"` prompt.
    public static func verb(_ action: String) -> String {
        switch action {
        case "turn_on": return "Turn on"
        case "turn_off": return "Turn off"
        case "toggle": return "Switch"
        case "set": return "Set"
        case "open": return "Open"
        case "close": return "Close"
        case "stop": return "Stop"
        case "lock": return "Lock"
        case "unlock": return "Unlock"
        case "arm": return "Arm"
        case "disarm": return "Disarm"
        // A script's verb; `verb(_:domain:)` gives a scene's.
        case "run": return "Run"
        default: return "Confirm"
        }
    }

    // MARK: What the app expects

    /// What `action` should leave the entity showing. Nil for an action
    /// with no predictable effect (`stop`, `toggle`, anything unknown).
    public static func predict(_ base: EntityState, action: String, value: [String: JSONValue]?) -> EntityGuess? {
        switch action {
        case "turn_on":
            var attributes: [String: JSONValue] = [:]
            if let level = value?["brightness"], level.numberValue != nil { attributes["brightness"] = level }
            return EntityGuess(state: "on", attributes: attributes, accepts: ["on"])
        case "turn_off":
            return EntityGuess(state: "off", attributes: [:], accepts: ["off"])
        case "set":
            guard let value else { return nil }
            var attributes: [String: JSONValue] = [:]
            for key in ["brightness", "percentage", "position", "target_temperature", "target_low", "target_high", "color_temp_k"] {
                if let number = value[key], number.numberValue != nil { attributes[key] = number }
            }
            var state: String?
            if base.domain == "light" || base.domain == "fan",
               let level = (value["brightness"] ?? value["percentage"])?.numberValue {
                state = level > 0 ? "on" : "off"
                // Off is off: the gateway may report no level for it.
                if level <= 0 {
                    attributes["brightness"] = nil
                    attributes["percentage"] = nil
                }
            }
            if let mode = value["hvac_mode"]?.stringValue { state = mode }
            guard state != nil || !attributes.isEmpty else { return nil }
            return EntityGuess(state: state, attributes: attributes, accepts: state.map { Set([$0]) })
        case "open": return EntityGuess(state: "opening", attributes: [:], accepts: ["opening", "open"])
        case "close": return EntityGuess(state: "closing", attributes: [:], accepts: ["closing", "closed"])
        case "lock": return EntityGuess(state: "locking", attributes: [:], accepts: ["locking", "locked"])
        // Unlocked for a moment, which may be over before anything reports it.
        case "unlock" where base.unlocksOnly || base.domain == "button": return nil
        case "unlock": return EntityGuess(state: "unlocking", attributes: [:], accepts: ["unlocking", "unlocked"])
        case "arm":
            let mode = value?["mode"]?.stringValue ?? "away"
            return EntityGuess(state: "arming", attributes: [:], accepts: ["arming", "pending", "armed_\(mode)"])
        case "disarm":
            // Shown as on its way, not done: a panel may report `disarming`
            // first (contract v1.2), and either report confirms the guess.
            return EntityGuess(state: "disarming", attributes: [:], accepts: ["disarming", "disarmed"])
        case "run":
            // Never `running`: a script's state arrives as `entity_state`.
            return nil
        default:
            return nil
        }
    }
}
