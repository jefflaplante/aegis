import AegisCore
import SwiftUI

// The pieces of an entity row: a switch, a level slider, compact buttons,
// the thermostat's steppers, and the confirmation that floats over the
// window. Drawn in the HUD style and driven by gestures, so they work the
// same with a pointer and with touch, and in kiosk mode.

/// An on/off switch with no title of its own (the row names it).
struct EntitySwitch: View {
    let isOn: Bool
    let label: String
    var enabled = true
    /// The small switch of a dense row.
    var compact = false
    let action: () -> Void

    @State private var pressed = false

    var body: some View {
        ZStack(alignment: isOn ? .trailing : .leading) {
            ChamferedRect(cut: 4)
                .fill(isOn ? Theme.accent.opacity(0.16) : Theme.deep)
                .overlay(ChamferedRect(cut: 4).strokeBorder(isOn ? Theme.accent.opacity(0.7) : Theme.line, lineWidth: 1))
            ChamferedRect(cut: 3)
                .fill(isOn ? Theme.accent : Theme.ghost)
                .frame(width: compact ? 13 : 18, height: compact ? 8 : 12)
                .padding(3)
                .shadow(color: Theme.accent.opacity(isOn ? 0.6 : 0), radius: 5)
        }
        .frame(width: compact ? 32 : 44, height: compact ? 14 : 18)
        .animation(.spring(response: 0.25, dampingFraction: 0.8), value: isOn)
        .frame(minWidth: Theme.minTarget, minHeight: Theme.minTarget)
        .scaleEffect(pressed ? 0.95 : 1)
        .opacity(enabled ? 1 : 0.4)
        .modifier(PressAction(pressed: $pressed, enabled: enabled, action: action))
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
        .accessibilityAction { if enabled { action() } }
    }
}

/// A small button for a row of device commands.
struct EntityChip: View {
    let title: String
    var accessibility: String?
    var tint: Color = Theme.accent
    var selected = false
    var enabled = true
    /// The small chip of a dense row. Its touch target stays full height.
    var compact = false
    let action: () -> Void

    @State private var pressed = false
    @State private var hovering = false

    var body: some View {
        let lit = pressed || hovering || selected
        Text(title.uppercased())
            .font(Theme.label(compact ? 8 : 9))
            .tracking(compact ? 1 : 1.2)
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(selected ? Theme.void : tint.opacity(enabled ? 1 : 0.35))
            .padding(.horizontal, compact ? 7 : 10)
            .padding(.vertical, compact ? 4 : 6)
            .frame(minWidth: compact ? 0 : Theme.minTarget, minHeight: compact ? 0 : Theme.minTarget)
            .background(
                ChamferedRect(cut: 5)
                    .fill(selected ? tint : tint.opacity(enabled ? (pressed ? 0.5 : (lit ? 0.18 : 0.06)) : 0.06)))
            .overlay(ChamferedRect(cut: 5).strokeBorder(tint.opacity(enabled ? (lit ? 0.9 : 0.5) : 0.2), lineWidth: 1))
            .shadow(color: tint.opacity(pressed && enabled ? 0.85 : 0), radius: 12)
            .scaleEffect(pressed ? 0.96 : 1)
            .animation(.pressGlow(pressed), value: pressed)
            .frame(minHeight: compact ? Theme.minTarget : 0)
            .onHover { hovering = enabled && $0 }
            .modifier(PressAction(pressed: $pressed, enabled: enabled, action: action))
            .accessibilityElement()
            .accessibilityLabel(accessibility ?? title)
            .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { if enabled { action() } }
    }
}

/// Chips side by side, or one under another when the row is too narrow.
struct EntityChipRow: View {
    let buttons: [EntityButton]
    let name: String
    var enabled = true
    let send: (EntityCommand) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { chips }
            VStack(alignment: .leading, spacing: 6) { chips }
        }
    }

    private var chips: some View {
        ForEach(buttons) { button in
            EntityChip(title: button.title, accessibility: "\(button.title) \(name)", enabled: enabled) {
                send(button.command)
            }
        }
    }
}

/// A level from 0 to 100. The value follows the finger or pointer and is
/// sent once, on release; VoiceOver steps it by ten.
struct EntityLevelSlider: View {
    let level: Double
    let label: String
    var enabled = true
    let commit: (Double) -> Void

    @State private var dragging: Double?

    var body: some View {
        let shown = dragging ?? level
        HStack(spacing: 10) {
            GeometryReader { geometry in
                let width = max(1, geometry.size.width)
                ZStack(alignment: .leading) {
                    ChamferedRect(cut: 3)
                        .fill(Theme.deep)
                        .overlay(ChamferedRect(cut: 3).strokeBorder(Theme.line, lineWidth: 1))
                    ChamferedRect(cut: 3)
                        .fill(Theme.accent.opacity(0.5))
                        .frame(width: width * shown / 100)
                    Rectangle()
                        .fill(Theme.accent)
                        .frame(width: 2)
                        .shadow(color: Theme.accent.opacity(0.8), radius: 4)
                        .offset(x: max(0, width * shown / 100 - 2))
                }
                .frame(height: Theme.scaled(10))
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard enabled else { return }
                            dragging = Self.clamp(value.location.x / width * 100)
                        }
                        .onEnded { value in
                            dragging = nil
                            guard enabled else { return }
                            let next = Self.clamp(value.location.x / width * 100).rounded()
                            if next != level.rounded() { commit(next) }
                        }
                )
            }
            .frame(height: max(Theme.minTarget, Theme.scaled(24)))
            Text("\(Int(shown.rounded()))%")
                .font(Theme.mono(11))
                .monospacedDigit()
                .foregroundStyle(Theme.dim)
                .frame(minWidth: Theme.scaled(38), alignment: .trailing)
        }
        .opacity(enabled ? 1 : 0.4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue("\(Int(shown.rounded())) percent")
        .accessibilityAdjustableAction { direction in
            guard enabled else { return }
            let current = level.rounded()
            let next: Double
            switch direction {
            case .increment: next = min(100, current + 10)
            case .decrement: next = max(0, current - 10)
            @unknown default: next = current
            }
            if next != current { commit(next) }
        }
    }

    private static func clamp(_ value: CGFloat) -> Double {
        guard value.isFinite else { return 0 }
        return Double(min(100, max(0, value)))
    }
}

/// Target temperature with − and + (half a degree Celsius, one Fahrenheit,
/// within the device's limits) and, when the device has modes, a chip that
/// opens them.
struct ThermostatControls: View {
    let state: EntityState
    let name: String
    var enabled = true
    let send: (EntityCommand) -> Void
    /// − (false) or + (true). The model collects presses and sends one
    /// target once they stop (ThermostatDrafts); `state` already shows it.
    let step: (Bool) -> Void

    @State private var choosingMode = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if let target = state.targetTemperature {
                    let canLower = EntityControl.stepTarget(state, up: false) != nil
                    let canRaise = EntityControl.stepTarget(state, up: true) != nil
                    EntityChip(title: "\u{2212}", accessibility: "Lower \(name) target", enabled: enabled && canLower) {
                        step(false)
                    }
                    Text(EntityControl.measure(target, unit: state.unit))
                        .font(Theme.mono(13))
                        .monospacedDigit()
                        .foregroundStyle(Theme.text)
                        .accessibilityLabel("\(name) target")
                        .accessibilityValue(EntityControl.measure(target, unit: state.unit))
                    EntityChip(title: "+", accessibility: "Raise \(name) target", enabled: enabled && canRaise) {
                        step(true)
                    }
                } else if let low = state.targetLow, let high = state.targetHigh {
                    Text("\(EntityControl.format(low))\u{2013}\(EntityControl.measure(high, unit: state.unit))")
                        .font(Theme.mono(13))
                        .foregroundStyle(Theme.text)
                }
                Spacer(minLength: 6)
                ThermostatModeChip(state: state, name: name, choosing: $choosingMode, enabled: enabled)
            }
            if choosingMode, enabled {
                ThermostatModeChoices(state: state, name: name) { mode in
                    choosingMode = false
                    if mode != state.state { send(EntityControl.setHVACMode(mode)) }
                }
            }
        }
    }

    static func modeTitle(_ mode: String) -> String {
        mode == "heat_cool" ? "heat/cool" : mode.replacingOccurrences(of: "_", with: " ")
    }
}

/// The chip that shows a thermostat's mode and opens the modes to pick
/// from. Nothing for a device without modes.
struct ThermostatModeChip: View {
    let state: EntityState
    let name: String
    @Binding var choosing: Bool
    var enabled = true
    var compact = false

    var body: some View {
        if state.has(.hvacMode) {
            // The current mode may be one that cannot be set (`dry`,
            // `fan_only`): shown here as text, never among the chips.
            // A device that lists no settable mode offers none.
            let title = ThermostatControls.modeTitle(state.state)
            EntityChip(
                title: title, accessibility: "\(name) mode, \(title)", selected: choosing,
                enabled: enabled && !EntityControl.modes(for: state).isEmpty, compact: compact
            ) { choosing.toggle() }
        }
    }
}

/// The modes a thermostat can be set to, as chips. `pick` gets a mode
/// other than the current one; the current one only closes the choice.
struct ThermostatModeChoices: View {
    let state: EntityState
    let name: String
    /// Always shown (the card), so picking the current mode does nothing.
    var pinned = false
    let pick: (String) -> Void

    var body: some View {
        if state.has(.hvacMode) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { modes }
                VStack(alignment: .leading, spacing: 6) { modes }
            }
        }
    }

    private var modes: some View {
        ForEach(EntityControl.modes(for: state), id: \.self) { mode in
            let title = ThermostatControls.modeTitle(mode)
            EntityChip(
                title: title, accessibility: "Set \(name) to \(title)",
                tint: mode == state.state ? Theme.accent : Theme.dim, selected: pinned && mode == state.state
            ) {
                if mode != state.state || !pinned { pick(mode) }
            }
        }
    }
}

// MARK: Confirmation

/// The gateway asked for a confirmation or a code. Shown over everything,
/// with the gateway's own words, until answered or cancelled. Works by
/// touch alone for a confirmation; a code needs a keyboard (on-screen on
/// iPhone and iPad, a real one on a Mac wall display).
struct EntityPromptHost: View {
    @ObservedObject var hub: EntityHub
    /// (prompt id, code) -> nothing. The id binds the answer to the card
    /// it was given on.
    let confirm: (String, String?) -> Void
    let cancel: (String) -> Void

    var body: some View {
        if let prompt = hub.queue.prompt {
            ZStack {
                // Taps outside do nothing: a stray touch must not answer.
                Theme.void.opacity(0.6)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture {}
                    .accessibilityHidden(true)
                EntityPromptCard(prompt: prompt, confirm: confirm, cancel: cancel)
                    .id(prompt.id)
            }
            .transition(.opacity)
        }
    }
}

private struct EntityPromptCard: View {
    let prompt: EntityPrompt
    let confirm: (String, String?) -> Void
    let cancel: (String) -> Void

    /// Lives only while the card is up and is cleared on every way out.
    @State private var code = ""
    /// The buttons wake up a moment after the card appears, so a tap
    /// meant for what was under it does not answer it (the model ignores
    /// such taps too).
    @State private var armed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HUDLabel(text: prompt.needs == .code ? "Code needed" : "Confirm", color: Theme.warn, size: 10)
            Text(prompt.text)
                .font(Theme.body(17))
                .fontWeight(.semibold)
                .foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            if prompt.needs == .code {
                HUDField(label: "Code", text: $code, secure: true, onSubmit: submit)
            }
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                HUDButton(title: "Cancel", tint: Theme.dim, enabled: armed) { close() }
                    .fixedSize()
                HUDButton(
                    title: prompt.confirmTitle, tint: Theme.warn, prominent: true,
                    enabled: armed && (prompt.needs == .confirm || !code.isEmpty)
                ) { submit() }
                .fixedSize()
            }
        }
        .padding(20)
        .frame(maxWidth: 440, alignment: .leading)
        .background(ChamferedRect(cut: 12).fill(Theme.deep))
        .overlay(ChamferedRect(cut: 12).strokeBorder(Theme.warn, lineWidth: 2))
        .shadow(color: Theme.warn.opacity(0.35), radius: 22)
        .shadow(color: .black.opacity(0.6), radius: 30, y: 10)
        .padding(24)
        .task {
            try? await Task.sleep(nanoseconds: UInt64(EntityCommandQueue.promptArmDelay * 1_000_000_000))
            armed = true
        }
        .onDisappear { code = "" }
        #if os(macOS)
        .onExitCommand { close() }
        #endif
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    private func close() {
        guard armed else { return }
        code = ""
        cancel(prompt.id)
    }

    private func submit() {
        guard armed else { return }
        let typed = code
        code = ""
        confirm(prompt.id, prompt.needs == .code ? typed : nil)
    }
}
