import AegisCore
import AegisScene
import SwiftUI

// What every drawing of a home device has in common, whatever its style
// (row, dense line, tile, pill, card): its name, colour, words and symbol,
// and whether its controls take input. Worked out once here from the
// decisions in AegisCore, so the styles cannot disagree.

/// What a device's controls can do. Nil where there is no model to send
/// through: the device then draws as unavailable.
///
/// Everything here is made from a model and a node's spec, and two sets
/// made from the same pair do the same things, so that pair is what is
/// compared: a face can then tell whether it changed.
struct EntityActions: Equatable {
    private let model: ObjectIdentifier
    private let spec: EntityNodeSpec

    let toggle: () -> Void
    let send: (EntityCommand) -> Void
    /// A slider let go (a quick second release is sent, not dropped).
    let setLevel: (EntityCommand) -> Void
    /// − (false) or + (true) on a thermostat.
    let step: (Bool) -> Void
    /// The thermostat's scale let go at a target.
    let setTarget: (Double) -> Void
    /// Open the card with the device's full controls.
    let detail: () -> Void

    @MainActor
    init(model: AppModel, spec: EntityNodeSpec) {
        let id = spec.entity
        self.model = ObjectIdentifier(model)
        self.spec = spec
        toggle = { model.toggleEntity(id) }
        send = { command in model.sendEntityCommand(entity: id, action: command.action, value: command.value) }
        setLevel = { command in model.setEntityLevel(id, command) }
        step = { up in model.stepThermostat(id, up: up) }
        setTarget = { target in model.setThermostatTarget(id, to: target) }
        detail = { model.showEntityDetail(spec) }
    }

    static func == (lhs: EntityActions, rhs: EntityActions) -> Bool {
        lhs.model == rhs.model && lhs.spec == rhs.spec
    }
}

struct EntityFace: Equatable {
    let spec: EntityNodeSpec
    let tone: Tone?
    /// What is drawn: the reported state with any guesses laid over it.
    let state: EntityState?
    /// What the gateway last reported. Security commands (lock, alarm) are
    /// worked out from this, never from a guess.
    let reported: EntityState?
    let pending: Bool
    /// A command is in flight or a confirmation is open for this device.
    let busy: Bool
    /// A failure, or a brief "Activated"/"Started" after a scene or script run.
    let notice: EntityNotice?
    /// A command to this device is out and not answered yet.
    var awaitingAnswer = false
    let actions: EntityActions?

    /// A device with nothing known about it and nothing to send through.
    static func idle(_ spec: EntityNodeSpec, tone: Tone?) -> EntityFace {
        EntityFace(
            spec: spec, tone: tone, state: nil, reported: nil, pending: false, busy: false, notice: nil, actions: nil)
    }

    var name: String { EntityControl.displayName(label: spec.label, state: state, id: spec.entity) }
    /// The gateway's name when the label differs from it (contract v1.1).
    var gatewayName: String? { EntityControl.secondaryName(label: spec.label, state: state) }
    var live: Bool { state?.available == true && actions != nil }
    /// Buttons of a lock, alarm or cover wait while a command to it is out.
    var guardedEnabled: Bool {
        live && !(busy && EntityControl.guardedDomains.contains(state?.domain ?? ""))
    }

    /// What to draw. An entity that went unavailable keeps its control,
    /// dimmed and disabled, so it does not change shape.
    var kind: EntityControlKind {
        guard var shown = state, actions != nil else { return .unavailable }
        if !shown.available, shown.state != "unknown" { shown.available = true }
        return EntityControl.kind(for: shown, show: spec.show)
    }

    /// The level to draw and set, for a device that has one.
    var level: (slider: EntitySlider, value: Double)? {
        guard let state, case .slider(let slider, _) = kind else { return nil }
        return (slider, EntityControl.level(slider, of: state))
    }

    var alert: Bool { state.map(EntityControl.isAlert) ?? false }

    /// The device is doing its thing: on, open, unlocked, heating, armed,
    /// running. It takes the accent (or its tone) then, and grey otherwise.
    var lit: Bool {
        guard let state, state.available else { return false }
        if state.domain == "alarm_control_panel" {
            switch EntityControl.alarmPhase(state) {
            case .triggered, .armed, .transitional: return true
            case .disarmed, .unknown: return false
            }
        }
        if state.domain == "script" { return state.state == "running" }
        return ["on", "open", "opening", "unlocked", "heat", "cool", "heat_cool", "auto"].contains(state.state)
    }

    var tint: Color {
        if alert { return Theme.crit }
        if let tone { return Theme.mark(tone) }
        guard let state, state.available else { return Theme.faint }
        // An alarm's state is read only through AlarmPhase, so a state this
        // build does not know never takes a colour meant for another domain.
        if state.domain == "alarm_control_panel" {
            switch EntityControl.alarmPhase(state) {
            case .triggered: return Theme.crit
            case .armed, .transitional: return Theme.warn
            case .disarmed, .unknown: return Theme.dim
            }
        }
        if ["jammed", "triggered"].contains(state.state) { return Theme.crit }
        return lit ? Theme.accent : Theme.dim
    }

    /// The symbol: the scene's `icon` when it names one this build draws,
    /// else the one picked from the device's kind. Coloured by `tint`
    /// either way.
    var symbol: String {
        guard let icon = spec.icon else { return EntityIcon.symbol(state: state, id: spec.entity) }
        // A lock's picture is closed while it is locked, whatever colour
        // "unlocked" takes.
        if state?.domain == "lock" { return icon.symbol(active: ["locked", "locking"].contains(state?.state ?? "")) }
        return icon.symbol(active: lit)
    }

    var readout: String {
        guard let state else { return "unavailable" }
        // A scene, or an idle script, has no state word (contract v1.5).
        let words = EntityControl.readout(state, sigDigits: spec.sigDigits)
        if state.available { return words }
        return state.state == "unknown" || words.isEmpty ? "unavailable" : "unavailable · \(words)"
    }

    /// A scene or script `run` is out and not answered yet: "sending…".
    var runSending: Bool { kind == .run && awaitingAnswer && notice == nil }

    /// A scene's or script's "ran 5 min ago" moves on by itself, so its
    /// text is redrawn every half minute; other devices are not.
    var showsLastRun: Bool {
        guard let state else { return false }
        return EntityControl.runDomains.contains(state.domain)
            && (state.text("last_run") ?? state.text("last_triggered")) != nil
    }

    var statusText: String {
        if let notice { return notice.text }
        return runSending ? EntityControl.runSendingText : readout
    }

    /// The few characters a tile or pill has room for.
    var shortValue: String {
        if runSending { return EntityControl.runSendingText }
        return EntityControl.shortValue(state, sigDigits: spec.sigDigits)
    }

    var statusColor: Color {
        guard let notice else { return alert ? Theme.crit : Theme.dim }
        return notice.isAcknowledgement ? Theme.accent : Theme.warn
    }

    /// The state line breathes while a command is on its way.
    var pulsing: Bool { (pending || runSending) && notice == nil }

    /// Read-only by the gateway's policy: marked with a small lock.
    var readOnlyByPolicy: Bool {
        guard let state else { return false }
        return !state.controllable && state.tier == .locked
    }

    /// What a tap on a tile or pill does.
    var tap: EntityTap {
        guard actions != nil else { return .none }
        return EntityControl.tap(shown: state, reported: reported, show: spec.show, busy: busy)
    }

    var hasDetail: Bool { actions != nil && EntityControl.hasDetail(state, show: spec.show) }

    func spoken(now: Date) -> String {
        EntityControl.spoken(
            name: name, secondary: gatewayName, area: state?.area, state: state, id: spec.entity, now: now,
            sigDigits: spec.sigDigits)
    }

    /// What VoiceOver adds after the name and state.
    var spokenValue: String { notice?.text ?? (runSending ? EntityControl.runSendingText : "") }

    /// Runs what a tap on a tile or pill does.
    func performTap() {
        guard let actions else { return }
        switch tap {
        case .command(let command):
            // A level goes out like a switch flip; everything else as a
            // plain command, so confirmations and codes apply as on a row.
            if command.action == "turn_on" || command.action == "turn_off" { actions.toggle() } else { actions.send(command) }
        case .detail: actions.detail()
        case .none: break
        }
    }

    /// The level a drag or VoiceOver sets, sent once.
    func commitLevel(_ value: Double) {
        guard let actions, let level, live else { return }
        let next = min(100, max(0, value.rounded()))
        if next != level.value.rounded() { actions.setLevel(EntityControl.setLevel(level.slider, to: next)) }
    }

    /// VoiceOver's swipe up or down on a device with a level: ten at a time.
    func adjustLevel(_ direction: AccessibilityAdjustmentDirection) {
        guard let level else { return }
        switch direction {
        case .increment: commitLevel(level.value.rounded() + 10)
        case .decrement: commitLevel(level.value.rounded() - 10)
        @unknown default: break
        }
    }
}

/// SF Symbols for a device, by domain and device class.
enum EntityIcon {
    static func symbol(state: EntityState?, id: String) -> String {
        let domain = state?.domain ?? EntityID.domain(of: id)
        let on = state?.isOn ?? false
        let value = state?.state ?? ""
        switch domain {
        case "light": return on ? "lightbulb.fill" : "lightbulb"
        case "switch", "input_boolean": return on ? "powerplug.fill" : "powerplug"
        case "fan": return on ? "fan.fill" : "fan"
        case "cover":
            let open = value == "open" || value == "opening"
            if state?.deviceClass == "garage" || id.contains("garage") {
                return open ? "door.garage.open" : "door.garage.closed"
            }
            return open ? "blinds.vertical.open" : "blinds.vertical.closed"
        case "lock":
            if value == "jammed" { return "exclamationmark.lock.fill" }
            return ["locked", "locking"].contains(value) ? "lock.fill" : "lock.open.fill"
        case "button":
            // A door behind a reader; the gateway sends no other button.
            if !["open", "closed"].contains(value) { return "door.left.hand.closed" }
            return value == "open" ? "door.left.hand.open" : "door.left.hand.closed"
        case "climate": return "thermometer.medium"
        // SF Symbols 1.0 (macOS 11, iOS 13), well under this package's minimums.
        case "scene": return "sparkles"
        case "automation": return "bolt.badge.clock"
        case "script": return value == "running" ? "play.circle.fill" : "play.circle"
        case "alarm_control_panel":
            switch AlarmPhase(state: value) {
            case .triggered: return "exclamationmark.shield.fill"
            case .disarmed: return "shield"
            // On its way (still armed, or about to be): the armed symbol.
            case .armed, .transitional: return "shield.fill"
            // A state this build does not know: never the disarmed symbol.
            case .unknown: return "questionmark.square.dashed"
            }
        case "binary_sensor":
            switch state?.deviceClass {
            case "moisture": return on ? "drop.fill" : "drop"
            case "smoke", "gas", "carbon_monoxide": return on ? "smoke.fill" : "smoke"
            case "door", "window", "opening", "garage_door": return on ? "door.left.hand.open" : "door.left.hand.closed"
            case "motion", "occupancy", "presence": return on ? "figure.walk" : "figure.stand"
            default: return on ? "circle.fill" : "circle"
            }
        case "sensor":
            switch state?.deviceClass {
            case "temperature": return "thermometer.medium"
            case "humidity": return "humidity"
            case "battery": return "battery.75percent"
            case "power", "energy": return "bolt"
            default: return "gauge.medium"
            }
        default: return "square.dashed"
        }
    }
}
