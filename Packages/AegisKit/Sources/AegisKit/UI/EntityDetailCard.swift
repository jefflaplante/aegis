import AegisCore
import AegisScene
import SwiftUI

// The card a tile or a pill opens when it is held: one device, its value
// large, and every control it has. The controls are the ones a full row
// uses and send through the same model, so a lock, a cover or an alarm
// still gets the gateway's confirmation or code prompt, which is drawn
// over this card (EntityPromptHost).

/// Shows the card for `hub.detail` over the window until it is closed.
struct EntityDetailHost: View {
    @ObservedObject var hub: EntityHub
    let model: AppModel

    var body: some View {
        if let spec = hub.detail {
            ZStack {
                // A tap outside closes it: nothing here is a question.
                Theme.void.opacity(0.6)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { model.closeEntityDetail() }
                    .accessibilityHidden(true)
                LiveEntity(spec: spec, tone: nil, model: model, hub: hub, card: true)
                    .id(spec.entity)
            }
            .transition(.opacity)
        }
    }
}

struct EntityDetailCard: View {
    let face: EntityFace
    /// What a screen adds of its own, under the controls.
    var more: AnyView?
    let close: () -> Void

    private var state: EntityState? { face.state }
    private var name: String { face.name }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            Text(largeValue)
                .font(Theme.display(40))
                .monospacedDigit()
                .foregroundStyle(face.lit || face.alert ? face.tint : Theme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .accessibilityHidden(true)
            if !face.statusText.isEmpty {
                PendingBreath(active: face.pulsing) {
                    HUDLabel(text: face.statusText, color: face.statusColor, size: 10)
                }
                    .accessibilityHidden(true)
            }
            controls
            more
        }
        .padding(20)
        .frame(maxWidth: 400, alignment: .leading)
        .background(ChamferedRect(cut: 12).fill(Theme.deep))
        .overlay(ChamferedRect(cut: 12).strokeBorder(Theme.accent.opacity(0.7), lineWidth: 1.5))
        .shadow(color: Theme.accent.opacity(0.25), radius: 22)
        .shadow(color: .black.opacity(0.6), radius: 30, y: 10)
        .padding(24)
        .animation(.easeOut(duration: 0.15), value: state)
        #if os(macOS)
        .onExitCommand(perform: close)
        #endif
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: face.symbol)
                .font(.system(size: Theme.scaled(20)))
                .foregroundStyle(face.tint)
                .frame(width: Theme.scaled(26))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(name)
                    .font(Theme.heading(17))
                    .foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                if let line = EntityControl.secondaryLine(label: face.spec.label, state: state) {
                    Text(line)
                        .font(Theme.body(11))
                        .foregroundStyle(Theme.dim)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(face.spoken(now: Date()))
            .accessibilityValue(face.spokenValue)
            Spacer(minLength: 8)
            HUDIconButton(symbol: "xmark", label: "Close", action: close)
        }
    }

    /// The reading or level in large type; the state word for the rest.
    private var largeValue: String {
        guard let state, state.available else { return "\u{2014}" }
        if state.domain == "climate", let target = state.targetTemperature {
            return EntityControl.measure(target, unit: state.unit)
        }
        let short = EntityControl.shortValue(state, sigDigits: face.spec.sigDigits)
        return short.isEmpty ? EntityControl.kindWord(state.domain) : short
    }

    @ViewBuilder
    private var controls: some View {
        if let state, let actions = face.actions {
            let reported = face.reported ?? state
            switch face.kind {
            case .toggle:
                onOff(state, actions: actions)
            case .slider(let slider, let toggle):
                EntityLevelSlider(
                    level: EntityControl.level(slider, of: state), label: "\(name) \(slider.rawValue)", enabled: face.live
                ) { level in actions.setLevel(EntityControl.setLevel(slider, to: level)) }
                if toggle {
                    onOff(state, actions: actions)
                } else {
                    EntityChipRow(
                        buttons: EntityControl.buttons(for: state), name: name, enabled: face.guardedEnabled,
                        send: actions.send)
                }
            case .buttons:
                EntityChipRow(
                    buttons: EntityControl.buttons(for: state), name: name, enabled: face.guardedEnabled, send: actions.send)
                if state.domain == "cover", state.has(.position) {
                    EntityLevelSlider(
                        level: EntityControl.level(.position, of: state), label: "\(name) position",
                        enabled: face.guardedEnabled
                    ) { level in actions.setLevel(EntityControl.setLevel(.position, to: level)) }
                }
            case .thermostat:
                thermostat(state, actions: actions)
            case .alarm:
                if let controls = EntityControl.alarmControls(reported) {
                    EntityChipRow(
                        buttons: controls.buttons, name: name, enabled: face.guardedEnabled && controls.enabled,
                        send: actions.send)
                }
            case .lock:
                EntityLockChip(face: face, state: reported, actions: actions)
            case .run:
                EntityRunChip(face: face, state: reported, actions: actions)
            case .value, .indicator, .unavailable:
                EmptyView()
            }
        }
    }

    private func onOff(_ state: EntityState, actions: EntityActions) -> some View {
        HStack(spacing: 10) {
            HUDLabel(text: state.isOn ? "on" : "off", color: state.isOn ? Theme.accent : Theme.dim, size: 10)
                .accessibilityHidden(true)
            Spacer(minLength: 8)
            EntitySwitch(isOn: state.isOn, label: name, enabled: face.live, action: actions.toggle)
        }
    }

    /// − / + with the scale under them and the modes always in view.
    @ViewBuilder
    private func thermostat(_ state: EntityState, actions: EntityActions) -> some View {
        let enabled = face.live && !(face.busy && state.tier != .direct)
        HStack(spacing: 8) {
            ThermostatInlineStepper(state: state, name: name, enabled: enabled, step: actions.step)
            Spacer(minLength: 0)
        }
        if let scale = EntityControl.thermostatScale(state) {
            ThermostatScaleBar(
                state: state, scale: scale, name: name, enabled: enabled, commit: actions.setTarget, step: actions.step)
        }
        ThermostatModeChoices(state: state, name: name, pinned: true) { mode in
            if enabled { actions.send(EntityControl.setHVACMode(mode)) }
        }
        .opacity(enabled ? 1 : 0.4)
    }
}
