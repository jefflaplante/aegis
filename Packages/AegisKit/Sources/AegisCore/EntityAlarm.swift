import Foundation

// Alarm panels (contract v1.2). Every place that reads an alarm state goes
// through `AlarmPhase`, so a state this build has no name for can never be
// mistaken for one it does (an unknown state is never shown as disarmed and
// never offers a button).

/// What an alarm panel's state amounts to.
public enum AlarmPhase: Equatable, Sendable {
    case disarmed
    /// Any state beginning `armed_`; `mode` is the rest (`vacation`,
    /// `custom_bypass`, or one this build does not know).
    case armed(mode: String)
    /// `arming` (exit delay), `pending` (entry delay) or `disarming`: the
    /// panel is on its way somewhere, and the readout says so. Disarm stays
    /// available during `arming` and `pending`; only `disarming` takes no
    /// command.
    case transitional(String)
    case triggered
    /// A state outside the contract: shown as text, read-only.
    case unknown(String)

    public static let transitionalStates: Set<String> = ["arming", "disarming", "pending"]

    public init(state: String) {
        if state == "disarmed" {
            self = .disarmed
        } else if state == "triggered" {
            self = .triggered
        } else if Self.transitionalStates.contains(state) {
            self = .transitional(state)
        } else if state.hasPrefix("armed_") {
            self = .armed(mode: String(state.dropFirst("armed_".count)))
        } else {
            self = .unknown(state)
        }
    }

    public var isArmed: Bool {
        if case .armed = self { return true }
        return false
    }

    public var isTransitional: Bool {
        if case .transitional = self { return true }
        return false
    }

    public var isKnown: Bool {
        if case .unknown = self { return false }
        return true
    }

    /// The state line: "disarmed", "armed, vacation", "arming",
    /// "triggered", or an unknown state as its words.
    public var readout: String {
        switch self {
        case .disarmed: return "disarmed"
        case .armed(let mode):
            let words = mode.replacingOccurrences(of: "_", with: " ")
            return words.isEmpty ? "armed" : "armed, \(words)"
        case .transitional(let state): return state
        case .triggered: return "triggered"
        case .unknown(let state):
            let words = state.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces)
            return words.isEmpty ? "unknown" : words
        }
    }
}

/// The buttons an alarm row shows, and whether they take taps.
public struct AlarmControls: Equatable, Sendable {
    public var buttons: [EntityButton]
    public var enabled: Bool

    public init(buttons: [EntityButton], enabled: Bool) {
        self.buttons = buttons
        self.enabled = enabled
    }
}

extension EntityControl {
    public static func alarmPhase(_ state: EntityState) -> AlarmPhase { AlarmPhase(state: state.state) }

    /// Whether an alarm panel is armed: any state beginning `armed_`.
    /// `triggered` and the transitional states are not (see AlarmPhase).
    public static func isArmed(_ state: EntityState) -> Bool { alarmPhase(state).isArmed }

    /// The buttons for a panel in `state` (the state the panel last
    /// reported, never a guess): the arm modes when disarmed; Disarm when
    /// armed, sounding, or in an exit (`arming`) or entry (`pending`) delay,
    /// when it is needed most; the arm modes, disabled, while `disarming`.
    /// Nil for a state outside the contract: the row is read-only then.
    public static func alarmControls(_ state: EntityState) -> AlarmControls? {
        let disarmRow = [EntityButton(title: "Disarm", command: disarm)]
        let armRow = armModes.map { EntityButton(title: "Arm \($0)", command: arm($0)) }
        switch alarmPhase(state) {
        case .disarmed: return AlarmControls(buttons: armRow, enabled: true)
        case .armed, .triggered: return AlarmControls(buttons: disarmRow, enabled: true)
        case .transitional(let next):
            if next == "disarming" { return AlarmControls(buttons: armRow, enabled: false) }
            return AlarmControls(buttons: disarmRow, enabled: true)
        case .unknown: return nil
        }
    }
}
