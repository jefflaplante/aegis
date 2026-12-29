import Foundation

// Words for entity controls: what a row says, what VoiceOver reads, and
// the confirmation step some commands need.

extension EntityControl {
    /// The name on screen: the node's label, else the gateway's name for
    /// the entity, else its id.
    public static func displayName(label: String?, state: EntityState?, id: String) -> String {
        if let label, !label.isEmpty { return label }
        if let name = state?.name, !name.isEmpty { return name }
        return id
    }

    /// The gateway's name for the entity when the node's label hides it
    /// (contract v1.1): shown under the label and read by VoiceOver, so a
    /// control cannot hide which device it operates. Nil otherwise.
    public static func secondaryName(label: String?, state: EntityState?) -> String? {
        guard let label, !label.isEmpty, let name = state?.name, !name.isEmpty, name != label else { return nil }
        return name
    }

    /// The line under the name: the gateway's name when the label hides it,
    /// the entity's area (contract v1.3) when the gateway sent one, or both
    /// as "name · area". Nil when there is neither.
    /// A scene or script adds when it last ran (contract v1.5), as
    /// "name · area · ran 5 min ago", counted from `now`.
    public static func secondaryLine(label: String?, state: EntityState?, now: Date = Date()) -> String? {
        let parts = [secondaryName(label: label, state: state), state?.area, lastRunText(state, now: now)]
            .compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The short state line ("on · 62%", "heat · 20.5 °C", "leak").
    /// With `sigDigits`, a sensor's state that is a number is rounded to
    /// that many significant digits; every other readout is unchanged.
    public static func readout(_ state: EntityState, sigDigits: Int? = nil) -> String {
        if state.state == "unknown", !state.available { return "unavailable" }
        let words = state.state.replacingOccurrences(of: "_", with: " ")
        switch state.domain {
        case "light":
            guard state.isOn, let level = state.brightness else { return words }
            return "on · \(format(level))%"
        case "fan":
            guard state.isOn, let level = state.percentage else { return words }
            return "on · \(format(level))%"
        case "lock":
            return state.doorPosition.map { "\(words) · door \($0)" } ?? words
        case "cover":
            guard let position = state.position, position > 0, position < 100 else { return words }
            return "\(words) · \(format(position))%"
        case "climate":
            guard let current = state.temperature else { return words }
            return "\(words) · \(measure(current, unit: state.unit))"
        case "sensor":
            let reading = SceneFormat.text(state.state, sigDigits: sigDigits)
            guard let unit = state.unit else { return reading }
            return unit == "%" ? reading + unit : "\(reading) \(unit)"
        case "binary_sensor":
            return binaryWord(state)
        case "alarm_control_panel":
            return alarmPhase(state).readout
        case "scene", "script":
            return runReadout(state)
        default:
            return words
        }
    }

    /// "on"/"off" in the words of the sensor's device class.
    static func binaryWord(_ state: EntityState) -> String {
        let on = state.isOn
        guard state.state == "on" || state.state == "off" else { return state.state }
        switch state.deviceClass {
        case "moisture": return on ? "leak" : "dry"
        case "smoke", "gas", "carbon_monoxide": return on ? "detected" : "clear"
        case "door", "window", "opening", "garage_door": return on ? "open" : "closed"
        case "motion", "occupancy", "presence": return on ? "detected" : "clear"
        case "problem", "safety", "tamper": return on ? "problem" : "ok"
        case "battery": return on ? "low" : "normal"
        case "connectivity": return on ? "connected" : "disconnected"
        default: return state.state
        }
    }

    /// Whether the entity reports something that needs attention: a leak,
    /// smoke or a problem, a jammed lock, a triggered alarm.
    public static func isAlert(_ state: EntityState) -> Bool {
        switch state.domain {
        case "binary_sensor":
            let alarming: Set<String> = ["moisture", "smoke", "gas", "carbon_monoxide", "problem", "safety", "tamper"]
            return state.isOn && alarming.contains(state.deviceClass ?? "")
        case "lock": return state.state == "jammed"
        case "alarm_control_panel": return alarmPhase(state) == .triggered
        default: return false
        }
    }

    /// What the entity is, in a word, for VoiceOver.
    public static func kindWord(_ domain: String) -> String {
        switch domain {
        case "climate": return "thermostat"
        case "alarm_control_panel": return "alarm"
        case "binary_sensor": return "sensor"
        case "button": return "door"
        default: return domain.replacingOccurrences(of: "_", with: " ")
        }
    }

    /// "Kitchen ceiling, light, on, 62 percent"; with a label that differs
    /// from the gateway's name, "Ceiling (Kitchen ceiling), light, ...";
    /// with an area, "Ceiling (Kitchen ceiling), Kitchen, light, ...".
    /// A scene or script ends with when it last ran, counted from `now`
    /// ("Goodnight, script, running, ran 5 min ago").
    public static func spoken(
        name: String, secondary: String? = nil, area: String? = nil, state: EntityState?, id: String,
        now: Date = Date(), sigDigits: Int? = nil
    ) -> String {
        let domain = state?.domain ?? EntityID.domain(of: id)
        let value: String
        if let state, state.available {
            value = readout(state, sigDigits: sigDigits)
                .replacingOccurrences(of: " · ", with: ", ")
                .replacingOccurrences(of: "%", with: " percent")
        } else {
            value = "unavailable"
        }
        let title = secondary.map { "\(name) (\($0))" } ?? name
        let ran = lastRunText(state, now: now) ?? ""
        return [title, area ?? "", kindWord(domain), value, ran].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// A number as a person writes it: no fraction when there is none, else
    /// one decimal.
    public static func format(_ value: Double) -> String {
        guard value.isFinite else { return "–" }
        if abs(value) < 1e12, value == value.rounded() { return String(Int64(value)) }
        return String(format: "%.1f", value)
    }

    /// "20.5 °C"; a percent sign goes straight after the number.
    public static func measure(_ value: Double, unit: String?) -> String {
        guard let unit, !unit.isEmpty else { return format(value) }
        return unit == "%" ? format(value) + unit : "\(format(value)) \(unit)"
    }
}

// MARK: Confirmation and code

/// A command the gateway wants confirmed (or a code for) before it acts.
/// Holds no code: what the user types goes straight into the frame.
public struct EntityPrompt: Identifiable, Equatable, Sendable {
    /// The request the gateway answered with `needs`.
    public var id: String
    public var needs: EntityNeeds
    /// The gateway's own words, shown verbatim (never the node's label).
    public var text: String
    public var entity: String
    public var command: EntityCommand
    public var token: String
    /// Which attempt with a token answering this prompt makes (1 or 2).
    public var attempt: Int
    /// When it was put up; taps in its first moments are ignored
    /// (`EntityCommandQueue.promptArmDelay`).
    public var shownAt: Date

    public init(
        id: String, needs: EntityNeeds, text: String, entity: String, command: EntityCommand, token: String,
        attempt: Int, shownAt: Date = .distantPast
    ) {
        self.shownAt = shownAt
        self.id = id
        self.needs = needs
        self.text = text
        self.entity = entity
        self.command = command
        self.token = token
        self.attempt = attempt
    }

    /// The confirm button: the command's verb ("Activate" for a scene's
    /// `run`, "Run" for a script's).
    public var confirmTitle: String { EntityControl.verb(command.action, domain: EntityID.domain(of: entity)) }
}

/// What the app does with an `entity_result`.
public enum EntityResultStep: Equatable, Sendable {
    case done
    /// Ask the user, then send the same command again with the token.
    case ask(EntityPrompt)
    /// Show this on the control.
    case failed(String)
}

extension EntityControl {
    /// Attempts with a token for one command: the first, and one more when
    /// the token had expired by the time the user answered.
    public static let maxConfirmAttempts = 2

    /// Decides the next step for the answer to `command`, which went out
    /// with `attempt` tokens before (0 for the first send). `name` is the
    /// gateway's name for the entity, used only when the gateway sent no
    /// prompt; the node's label never is.
    public static func step(
        for result: EntityResultIn, entity: String, name: String? = nil, command: EntityCommand, attempt: Int,
        now: Date = .distantPast
    ) -> EntityResultStep {
        if result.ok { return .done }
        guard let needs = result.needs else { return .failed(result.shortMessage) }
        guard let token = result.confirmToken, !token.isEmpty else { return .failed("Could not be confirmed") }
        guard attempt < maxConfirmAttempts else { return .failed("Not confirmed in time") }
        let given = result.prompt ?? ""
        let device = (name ?? "").isEmpty ? entity : (name ?? entity)
        let text = given.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (needs == .code ? "Enter the code: \(device)" : "Confirm: \(device)?")
            : given
        return .ask(EntityPrompt(
            id: result.requestID, needs: needs, text: text, entity: entity, command: command, token: token,
            attempt: attempt + 1, shownAt: now))
    }
}
