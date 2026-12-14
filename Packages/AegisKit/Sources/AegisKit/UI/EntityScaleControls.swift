import AegisCore
import SwiftUI

// The line every slider is drawn with, and the controls of the default
// set (`control: "default"`) and of the short styles: a row that is its
// own level slider, the thermostat's drag scale, and small symbol buttons. The classic set is in EntityControls.swift.

/// The one drawing every slider of a home device uses: a thin line, bright
/// up to the value, with an upright handle on it and, where there is one,
/// a tick at a second reading (a thermostat's room temperature).
struct ScaleLine: View {
    /// Where the handle is, 0 to 1.
    let fraction: Double
    /// Where the tick is, 0 to 1.
    var tick: Double?
    var tint: Color = Theme.accent
    /// A drag is under way: the handle glows and follows without easing.
    var lifted = false
    /// A smaller handle, for the bottom edge of a dense line.
    var compact = false

    var body: some View {
        let handleWidth = Theme.scaled(compact ? 6 : 10)
        let handleHeight = Theme.scaled(compact ? 10 : 16)
        GeometryReader { geometry in
            let width = max(1, geometry.size.width)
            let at = width * CGFloat(Self.clamp(fraction))
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(Theme.line)
                    .frame(height: 2)
                Rectangle()
                    .fill(tint.opacity(0.55))
                    .frame(width: at, height: 2)
                if let tick {
                    Rectangle()
                        .fill(Theme.text.opacity(0.75))
                        .frame(width: 1.5, height: Theme.scaled(compact ? 7 : 10))
                        .offset(x: min(width - 1.5, max(0, width * CGFloat(Self.clamp(tick)) - 0.75)))
                }
                ChamferedRect(cut: compact ? 2 : 3)
                    .fill(tint)
                    .frame(width: handleWidth, height: handleHeight)
                    .shadow(color: tint.opacity(0.7), radius: lifted ? 9 : 4)
                    .offset(x: min(width - handleWidth, max(0, at - handleWidth / 2)))
            }
            .frame(maxHeight: .infinity)
            .animation(lifted ? nil : .easeOut(duration: 0.15), value: fraction)
        }
        .accessibilityHidden(true)
    }

    static func clamp(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(1, max(0, value))
    }
}

/// A `ScaleLine` that is dragged. The drag is relative (the handle moves by
/// as much of the line as the finger or pointer travels), so touching it
/// never jumps the value, and a drag up or down that starts here still
/// scrolls the page. The owner shows the value while it moves and sends
/// it once, on the drop.
struct ScaleSlider: View {
    /// The value shown, 0 to 1 (the dragged one while a drag is under way).
    let fraction: Double
    var tick: Double?
    var tint: Color = Theme.accent
    var enabled = true
    /// The drag is at this fraction.
    let onDrag: (Double) -> Void
    /// Let go at this fraction.
    let onDrop: (Double) -> Void

    /// Where the drag started, 0 to 1.
    @State private var origin: Double?

    var body: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width)
            ScaleLine(fraction: fraction, tick: tick, tint: tint, lifted: origin != nil)
                .contentShape(Rectangle())
                .modifier(SidewaysDrag(
                    enabled: enabled,
                    onDrag: { travel in
                        let start = origin ?? fraction
                        origin = start
                        onDrag(ScaleLine.clamp(start + Double(travel / width)))
                    },
                    onDrop: { travel in
                        let start = origin ?? fraction
                        origin = nil
                        onDrop(ScaleLine.clamp(start + Double(travel / width)))
                    }))
        }
        .frame(height: max(Theme.minTarget, Theme.scaled(22)))
    }
}

/// Makes a whole row the level slider: the line and handle every slider
/// uses, under the row (or along the bottom edge of a dense line), set by
/// dragging anywhere along the row. The drag is relative, so touching the
/// row never jumps the level, and it is sent once, on release. A drag up
/// or down still scrolls the page.
struct LevelRow: ViewModifier {
    /// Nil: the device has no level, and the row is left alone.
    let level: Double?
    let enabled: Bool
    var tint: Color = Theme.accent
    /// A dense line: the scale lies along its bottom edge and adds no height.
    var compact = false
    let commit: (Double) -> Void

    @State private var width: CGFloat = 1
    /// The level shown while a drag is under way.
    @State private var dragging: Double?
    /// The level the drag started from.
    @State private var origin: Double?

    func body(content: Content) -> some View {
        if let level {
            let shown = dragging ?? level
            laidOut(content, shown: shown)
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
                .overlay(alignment: .topTrailing) {
                    // The number under the finger, while it moves.
                    if let dragging {
                        Text("\(Int(dragging.rounded()))%")
                            .font(Theme.mono(11))
                            .monospacedDigit()
                            .foregroundStyle(Theme.void)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(ChamferedRect(cut: 3).fill(tint))
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
        } else {
            content
        }
    }

    @ViewBuilder
    private func laidOut(_ content: Content, shown: Double) -> some View {
        let line = ScaleLine(fraction: shown / 100, tint: tint, lifted: dragging != nil, compact: compact)
            .allowsHitTesting(false)
        if compact {
            content.overlay(alignment: .bottom) { line.frame(height: Theme.scaled(10)) }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                content
                line.frame(height: Theme.scaled(16))
            }
        }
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

    var body: some View {
        let target = dragging ?? state.targetTemperature ?? scale.low
        VStack(alignment: .leading, spacing: 2) {
            ScaleSlider(
                fraction: scale.fraction(of: target), tick: state.temperature.map(scale.fraction(of:)), enabled: enabled,
                onDrag: { dragging = scale.value(at: $0) },
                onDrop: { fraction in
                    dragging = nil
                    commit(scale.value(at: fraction))
                })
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
