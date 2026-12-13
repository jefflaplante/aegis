import AegisCore
import SwiftUI

// The `entity` node: one home device as a row of symbol, name, state and
// control. What it shows and what a tap sends are decided in AegisCore
// (EntityControl); the gateway decides whether a command is carried out.
// Kiosk mode does not touch these controls: a wall display is where they
// are most useful.

private struct EntityModelKey: EnvironmentKey {
    static let defaultValue: AppModel? = nil
}

extension EnvironmentValues {
    /// The model entity rows send their commands through. Without it (a
    /// scene drawn outside the main window) a row shows as unavailable.
    var entityModel: AppModel? {
        get { self[EntityModelKey.self] }
        set { self[EntityModelKey.self] = newValue }
    }
}

/// What a row can do. Nil: nothing (no model to send through).
struct EntityActions {
    let toggle: () -> Void
    let send: (EntityCommand) -> Void
    /// A slider let go (a quick second release is sent, not dropped).
    let setLevel: (EntityCommand) -> Void
    /// − (false) or + (true) on a thermostat.
    let step: (Bool) -> Void
}

struct EntityNodeView: View {
    let node: SceneNode

    @Environment(\.entityModel) private var model

    var body: some View {
        if let spec = EntityNodeSpec(node) {
            if let model {
                LiveEntityRow(spec: spec, tone: node.tone, model: model, hub: model.entityHub)
            } else {
                EntityRow(spec: spec, tone: node.tone, state: nil, reported: nil, pending: false, busy: false, notice: nil, actions: nil)
            }
        } else {
            EntityPlaceholder()
        }
    }
}

/// Watches the entity store only, so a reply streaming in does not redraw
/// every device on screen.
private struct LiveEntityRow: View {
    let spec: EntityNodeSpec
    let tone: Tone?
    let model: AppModel
    @ObservedObject var hub: EntityHub

    var body: some View {
        let id = spec.entity
        // A thermostat target being set with − and + shows before it is sent.
        let shown = hub.store.shown(id).map { hub.drafts.applied(to: $0) }
        EntityRow(
            spec: spec, tone: tone, state: shown, reported: hub.store.states[id],
            pending: hub.store.isPending(id), busy: hub.queue.isBusy(id), notice: hub.notices[id],
            awaitingAnswer: hub.queue.isAwaitingAnswer(id),
            actions: EntityActions(
                toggle: { model.toggleEntity(id) },
                send: { command in model.sendEntityCommand(entity: id, action: command.action, value: command.value) },
                setLevel: { command in model.setEntityLevel(id, command) },
                step: { up in model.stepThermostat(id, up: up) }))
    }
}

/// A node whose `entity` is missing or not a valid id: a quiet line that
/// takes no input, so the rest of the scene is unaffected.
private struct EntityPlaceholder: View {
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "questionmark.square.dashed")
                .font(.system(size: Theme.scaled(14)))
                .foregroundStyle(Theme.faint)
            HUDLabel(text: "no such device", color: Theme.faint, size: 9)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Device not available")
    }
}

struct EntityRow: View {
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

    private var name: String { EntityControl.displayName(label: spec.label, state: state, id: spec.entity) }
    /// The gateway's name when the label differs from it (contract v1.1).
    private var gatewayName: String? { EntityControl.secondaryName(label: spec.label, state: state) }
    /// Buttons of a lock, alarm or cover wait while a command to it is out.
    private var guardedEnabled: Bool {
        live && !(busy && EntityControl.guardedDomains.contains(state?.domain ?? ""))
    }
    private var live: Bool { state?.available == true && actions != nil }

    /// What to draw. An entity that went unavailable keeps its control,
    /// dimmed and disabled, so the row does not change shape.
    private var kind: EntityControlKind {
        guard var shown = state, actions != nil else { return .unavailable }
        if !shown.available, shown.state != "unknown" { shown.available = true }
        return EntityControl.kind(for: shown, show: spec.show)
    }

    private var alert: Bool { state.map(EntityControl.isAlert) ?? false }

    private var tint: Color {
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
        if state.domain == "script", state.state == "running" { return Theme.accent }
        switch state.state {
        case "on", "open", "opening", "unlocked", "heat", "cool", "heat_cool", "auto": return Theme.accent
        case "jammed", "triggered": return Theme.crit
        default: return Theme.dim
        }
    }

    private var readout: String {
        guard let state else { return "unavailable" }
        // A scene, or an idle script, has no state word (contract v1.5).
        let words = EntityControl.readout(state, sigDigits: spec.sigDigits)
        if state.available { return words }
        return state.state == "unknown" || words.isEmpty ? "unavailable" : "unavailable · \(words)"
    }

    /// A scene or script `run` is out and not answered yet: "sending…".
    private var runSending: Bool { kind == .run && awaitingAnswer && notice == nil }

    /// A scene's or script's "ran 5 min ago" moves on by itself, so its
    /// text is redrawn every half minute; other rows are not.
    private var showsLastRun: Bool {
        guard let state else { return false }
        return EntityControl.runDomains.contains(state.domain) && state.text("last_run") != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: EntityIcon.symbol(state: state, id: spec.entity))
                    .font(.system(size: Theme.scaled(15)))
                    .foregroundStyle(tint)
                    .shadow(color: tint.opacity(live && tint != Theme.dim ? 0.5 : 0), radius: 5)
                    .frame(width: Theme.scaled(22))
                    .accessibilityHidden(true)
                if showsLastRun {
                    TimelineView(.periodic(from: Date(), by: 30)) { context in details(now: context.date) }
                } else {
                    details(now: Date())
                }
                Spacer(minLength: 6)
                trailing
            }
            below
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(live ? 1 : 0.45)
        .animation(.easeOut(duration: 0.15), value: state)
        .accessibilityElement(children: .contain)
    }

    /// The name, the line under it and the state, read by VoiceOver as one.
    private func details(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name)
                .font(Theme.body(13))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
            if let line = EntityControl.secondaryLine(label: spec.label, state: state, now: now) {
                Text(line)
                    .font(Theme.body(10))
                    .foregroundStyle(Theme.dim)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            statusLine
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(EntityControl.spoken(
            name: name, secondary: gatewayName, area: state?.area, state: state, id: spec.entity, now: now,
            sigDigits: spec.sigDigits))
        .accessibilityValue(notice?.text ?? (runSending ? EntityControl.runSendingText : ""))
    }

    private var statusText: String {
        if let notice { return notice.text }
        return runSending ? EntityControl.runSendingText : readout
    }

    private var noticeColor: Color {
        guard let notice else { return alert ? Theme.crit : Theme.dim }
        return notice.isAcknowledgement ? Theme.accent : Theme.warn
    }

    private var statusLine: some View {
        HStack(spacing: 4) {
            if let state, !state.controllable, state.tier == .locked {
                Image(systemName: "lock.fill")
                    .font(.system(size: Theme.scaled(8)))
                    .foregroundStyle(Theme.faint)
                    .help("Read-only: the gateway does not take commands for this device")
            }
            if !statusText.isEmpty {
                HUDLabel(text: statusText, color: noticeColor, size: 9)
                    .modifier(PendingPulse(active: (pending || runSending) && notice == nil))
            }
        }
    }

    // MARK: Controls

    @ViewBuilder
    private var trailing: some View {
        if let state, let actions {
            switch kind {
            case .toggle, .slider(_, toggle: true):
                EntitySwitch(isOn: state.isOn, label: name, enabled: live, action: actions.toggle)
            case .lock:
                lockChip(reported ?? state, actions: actions)
            case .run:
                runChip(reported ?? state, actions: actions)
            case .indicator:
                Circle()
                    .fill(state.isOn ? tint : Theme.ghost)
                    .frame(width: 8, height: 8)
                    .shadow(color: tint.opacity(state.isOn ? 0.8 : 0), radius: 4)
                    .accessibilityHidden(true)
            default:
                EmptyView()
            }
        }
    }

    @ViewBuilder
    private var below: some View {
        if let state, let actions {
            switch kind {
            case .slider(let slider, _):
                EntityLevelSlider(
                    level: EntityControl.level(slider, of: state), label: "\(name) \(slider.rawValue)", enabled: live
                ) { level in actions.setLevel(EntityControl.setLevel(slider, to: level)) }
            case .buttons:
                EntityChipRow(buttons: EntityControl.buttons(for: state), name: name, enabled: guardedEnabled, send: actions.send)
            case .thermostat:
                // A confirm-tier thermostat waits for its open command or
                // card before taking another.
                ThermostatControls(
                    state: state, name: name, enabled: live && !(busy && state.tier != .direct),
                    send: actions.send, step: actions.step)
            case .alarm:
                // From what the panel last reported, never a guess; the
                // buttons wait only while it is disarming.
                if let controls = EntityControl.alarmControls(reported ?? state) {
                    EntityChipRow(
                        buttons: controls.buttons, name: name, enabled: guardedEnabled && controls.enabled,
                        send: actions.send)
                }
            default:
                EmptyView()
            }
        }
    }

    /// "Activate" (scene) or "Run" (script): sends `run`, nothing else.
    /// Waits while the command is out or its card is open, and while a
    /// script runs; nothing here can stop one.
    private func runChip(_ state: EntityState, actions: EntityActions) -> some View {
        let title = EntityControl.runVerb(domain: state.domain)
        return EntityChip(
            title: title, accessibility: EntityControl.actionLabel(verb: title, name: name, secondary: gatewayName),
            enabled: live && EntityControl.canRun(state, busy: busy)
        ) { actions.send(EntityControl.run) }
    }

    private func lockChip(_ state: EntityState, actions: EntityActions) -> some View {
        let command = EntityControl.lockCommand(state)
        let title = EntityControl.verb(command.action)
        return EntityChip(
            title: title, accessibility: EntityControl.actionLabel(verb: title, name: name, secondary: gatewayName), tint: command.action == "unlock" ? Theme.warn : Theme.accent,
            enabled: guardedEnabled
        ) { actions.send(command) }
    }
}

/// A command on its way: the state line breathes until the device
/// confirms it.
private struct PendingPulse: ViewModifier {
    let active: Bool

    func body(content: Content) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 15, paused: !active)) { timeline in
            let phase = active ? (sin(timeline.date.timeIntervalSinceReferenceDate * 5) + 1) / 2 : 1
            content.opacity(active ? 0.45 + 0.55 * phase : 1)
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
        case "climate": return "thermometer.medium"
        // SF Symbols 1.0 (macOS 11, iOS 13), well under this package's minimums.
        case "scene": return "sparkles"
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
