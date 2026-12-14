import AegisCore
import SwiftUI

// The controls of the default set (`control: "default"`) and of the short
// styles: a row that is its own level slider, the thermostat's drag scale,
// and small symbol buttons. The classic set is in EntityControls.swift.

/// Makes a whole row the level slider: a faint fill behind it up to the
/// level with a bright edge, set by dragging along the row. The drag is
/// relative (the level moves by as much of the row as the finger or pointer
/// travels), so touching the row never jumps the level, and it is sent
/// once, on release. A drag up or down still scrolls the page.
struct LevelRow: ViewModifier {
    /// Nil: the device has no level, and the row is left alone.
    let level: Double?
    let enabled: Bool
    var tint: Color = Theme.accent
    let commit: (Double) -> Void

    @State private var width: CGFloat = 1
    /// The level shown while a drag is under way.
    @State private var dragging: Double?
    /// The level the drag started from.
    @State private var origin: Double?

    func body(content: Content) -> some View {
        if let level {
            let shown = dragging ?? level
            content
                .background(alignment: .leading) { fill(shown) }
                .background(GeometryReader { geometry in
                    Color.clear
                        .onAppear { width = max(1, geometry.size.width) }
                        .onChange(of: geometry.size.width) { _, new in width = max(1, new) }
                })
                .contentShape(Rectangle())
                .modifier(SidewaysDrag(
                    enabled: enabled,
                    onDrag: { travel in
                        let start = origin ?? level
                        origin = start
                        dragging = Self.clamp(start + Double(travel / width) * 100)
                    },
                    onDrop: { travel in
                        let start = origin ?? level
                        origin = nil
                        dragging = nil
                        commit(Self.clamp(start + Double(travel / width) * 100))
                    }))
                .overlay(alignment: .trailing) {
                    // The number under the finger, while it moves.
                    if let dragging {
                        Text("\(Int(dragging.rounded()))%")
                            .font(Theme.mono(11))
                            .monospacedDigit()
                            .foregroundStyle(Theme.void)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(ChamferedRect(cut: 3).fill(tint))
                            .padding(.trailing, 4)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
        } else {
            content
        }
    }

    private func fill(_ shown: Double) -> some View {
        let reach = width * CGFloat(shown / 100)
        return ZStack(alignment: .leading) {
            Rectangle()
                .fill(tint.opacity(enabled ? 0.13 : 0.06))
                .frame(width: reach)
            Rectangle()
                .fill(tint.opacity(enabled ? 1 : 0.4))
                .frame(width: 2)
                .shadow(color: tint.opacity(enabled ? 0.8 : 0), radius: 4)
                .offset(x: max(0, reach - 2))
                .opacity(shown > 0 ? 1 : 0)
        }
        .frame(maxHeight: .infinity)
        .allowsHitTesting(false)
        .animation(dragging == nil ? .easeOut(duration: 0.15) : nil, value: shown)
        .accessibilityHidden(true)
    }

    private static func clamp(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(100, max(0, value))
    }
}

/// A thermostat's range drawn left to right: a tick where the room is
/// now and a handle at the target, which is dragged along the scale. The
/// target moves on the device's own steps and is handed over once, on
/// release. VoiceOver steps it like − and +.
struct ThermostatScaleBar: View {
    let state: EntityState
    let scale: ThermostatScale
    let name: String
    var enabled = true
    /// Released at this target.
    let commit: (Double) -> Void
    /// VoiceOver: down (false) or up (true) one step.
    let step: (Bool) -> Void

    @State private var dragging: Double?
    /// Where on the scale the drag started, 0 to 1.
    @State private var origin: Double?

    var body: some View {
        let target = dragging ?? state.targetTemperature ?? scale.low
        VStack(alignment: .leading, spacing: 2) {
            GeometryReader { geometry in
                let width = max(1, geometry.size.width)
                let at = width * CGFloat(scale.fraction(of: target))
                ZStack(alignment: .leading) {
                    Rectangle()
                        .fill(Theme.line)
                        .frame(height: 2)
                    Rectangle()
                        .fill(Theme.accent.opacity(0.55))
                        .frame(width: at, height: 2)
                    if let now = state.temperature {
                        // Where the room is.
                        Rectangle()
                            .fill(Theme.text.opacity(0.75))
                            .frame(width: 1.5, height: Theme.scaled(10))
                            .offset(x: min(width - 1.5, max(0, width * CGFloat(scale.fraction(of: now)) - 0.75)))
                    }
                    ChamferedRect(cut: 3)
                        .fill(Theme.accent)
                        .frame(width: Theme.scaled(10), height: Theme.scaled(16))
                        .shadow(color: Theme.accent.opacity(0.7), radius: dragging == nil ? 4 : 9)
                        .offset(x: min(width - Theme.scaled(10), max(0, at - Theme.scaled(5))))
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                // Relative, like a level row: the handle moves by as much
                // of the scale as the finger travels, so a drag up or down
                // that starts here still scrolls the page.
                .modifier(SidewaysDrag(
                    enabled: enabled,
                    onDrag: { travel in
                        let start = origin ?? scale.fraction(of: target)
                        origin = start
                        dragging = scale.value(at: start + Double(travel / width))
                    },
                    onDrop: { travel in
                        let start = origin ?? scale.fraction(of: target)
                        origin = nil
                        dragging = nil
                        commit(scale.value(at: start + Double(travel / width)))
                    }))
            }
            .frame(height: max(Theme.minTarget, Theme.scaled(22)))
            HStack(spacing: 6) {
                if let now = state.temperature {
                    HUDLabel(text: "now \(EntityControl.degrees(now))", color: Theme.dim, size: 9)
                }
                Spacer(minLength: 4)
                HUDLabel(text: "set \(EntityControl.degrees(target))", color: Theme.accent, size: 9)
            }
        }
        .opacity(enabled ? 1 : 0.4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name) target")
        .accessibilityValue(spokenValue(target))
        .accessibilityAdjustableAction { direction in
            guard enabled else { return }
            switch direction {
            case .increment: step(true)
            case .decrement: step(false)
            @unknown default: break
            }
        }
    }

    private func spokenValue(_ target: Double) -> String {
        let set = EntityControl.measure(target, unit: state.unit)
        guard let now = state.temperature else { return set }
        return "\(set), now \(EntityControl.measure(now, unit: state.unit))"
    }
}

/// A small button that shows only a symbol: a cover's up, stop and down,
/// a thermostat's − and +, a scene's play.
struct EntityIconButton: View {
    let symbol: String
    let label: String
    var tint: Color = Theme.accent
    var enabled = true
    let action: () -> Void

    @State private var pressed = false
    @State private var hovering = false

    var body: some View {
        let on = pressed || hovering
        Image(systemName: symbol)
            .font(.system(size: Theme.scaled(10), weight: .semibold))
            .foregroundStyle(tint.opacity(enabled ? 1 : 0.35))
            .frame(width: Theme.scaled(26), height: Theme.scaled(22))
            .background(ChamferedRect(cut: 4).fill(tint.opacity(enabled ? (pressed ? 0.5 : (on ? 0.18 : 0.06)) : 0.05)))
            .overlay(ChamferedRect(cut: 4).strokeBorder(tint.opacity(enabled ? (on ? 0.9 : 0.5) : 0.2), lineWidth: 1))
            .shadow(color: tint.opacity(pressed && enabled ? 0.85 : 0), radius: 10)
            // Touch gets the whole target; the drawing stays small.
            .frame(minWidth: max(Theme.scaled(26), Theme.minTarget * 0.82), minHeight: Theme.minTarget)
            .scaleEffect(pressed ? 0.95 : 1)
            .animation(.pressGlow(pressed), value: pressed)
            .onHover { hovering = enabled && $0 }
            .modifier(PressAction(pressed: $pressed, enabled: enabled, action: action))
            .help(label)
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { if enabled { action() } }
    }
}

/// A cover's open, stop and close as up, stop and down symbols. The same
/// commands as the OPEN / STOP / CLOSE chips.
struct CoverIconButtons: View {
    let buttons: [EntityButton]
    let name: String
    var enabled = true
    let send: (EntityCommand) -> Void

    var body: some View {
        HStack(spacing: Theme.minTarget > 30 ? 0 : 4) {
            ForEach(buttons) { button in
                EntityIconButton(
                    symbol: Self.symbol(button.command.action), label: "\(button.title) \(name)", enabled: enabled
                ) { send(button.command) }
            }
        }
    }

    static func symbol(_ action: String) -> String {
        switch action {
        case "open": return "chevron.up"
        case "close": return "chevron.down"
        case "stop": return "stop.fill"
        default: return "circle"
        }
    }
}

/// − target + on one line, for a dense row: the same presses as the
/// stepper, collected and sent once (ThermostatDrafts).
struct ThermostatInlineStepper: View {
    let state: EntityState
    let name: String
    var enabled = true
    let step: (Bool) -> Void

    var body: some View {
        if let target = state.targetTemperature {
            HStack(spacing: Theme.minTarget > 30 ? 0 : 4) {
                EntityIconButton(
                    symbol: "minus", label: "Lower \(name) target",
                    enabled: enabled && EntityControl.stepTarget(state, up: false) != nil
                ) { step(false) }
                Text(EntityControl.degrees(target))
                    .font(Theme.mono(12))
                    .monospacedDigit()
                    .foregroundStyle(Theme.text)
                    .frame(minWidth: Theme.scaled(40))
                    .accessibilityLabel("\(name) target")
                    .accessibilityValue(EntityControl.measure(target, unit: state.unit))
                EntityIconButton(
                    symbol: "plus", label: "Raise \(name) target",
                    enabled: enabled && EntityControl.stepTarget(state, up: true) != nil
                ) { step(true) }
            }
        } else if let low = state.targetLow, let high = state.targetHigh {
            Text("\(EntityControl.format(low))\u{2013}\(EntityControl.degrees(high))")
                .font(Theme.mono(12))
                .foregroundStyle(Theme.text)
        }
    }
}
