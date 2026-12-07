import SwiftUI

// Custom controls. None of these is a stock button, toggle or picker: each
// is drawn here and driven by gestures, with accessibility traits added
// back by hand so VoiceOver and keyboard users are not left out.

/// Press tracking shared by the controls: reports pressed state and fires
/// on release inside the view.
private struct PressAction: ViewModifier {
    @Binding var pressed: Bool
    let enabled: Bool
    let action: () -> Void

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in if enabled { pressed = true } }
                    .onEnded { value in
                        let wasPressed = pressed
                        pressed = false
                        let moved = abs(value.translation.width) + abs(value.translation.height)
                        if enabled, wasPressed, moved < 24 { action() }
                    }
            )
    }
}

/// A small square button that shows only a symbol: the corner controls.
/// The label is what assistive technology reads and what the pointer shows.
struct HUDIconButton: View {
    let symbol: String
    let label: String
    var tint: Color = Theme.dim
    var lit = false
    let action: () -> Void

    @State private var pressed = false
    @State private var hovering = false

    var body: some View {
        let on = pressed || hovering || lit
        Image(systemName: symbol)
            .font(.system(size: Theme.scaled(12), weight: .semibold))
            .foregroundStyle(tint)
            .frame(
                width: max(Theme.minTarget, Theme.scaled(30)),
                height: max(Theme.minTarget, Theme.scaled(24)))
            .background(ChamferedRect(cut: 6).fill(tint.opacity(on ? 0.18 : 0.06)))
            .overlay(ChamferedRect(cut: 6).strokeBorder(tint.opacity(on ? 0.9 : 0.45), lineWidth: 1))
            .shadow(color: tint.opacity(on ? 0.4 : 0), radius: 6)
            .scaleEffect(pressed ? 0.95 : 1)
            .animation(.easeOut(duration: 0.12), value: pressed)
            .animation(.easeOut(duration: 0.15), value: hovering)
            .onHover { hovering = $0 }
            .modifier(PressAction(pressed: $pressed, enabled: true, action: action))
            .help(label)
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
    }
}

struct HUDButton: View {
    let title: String
    var tint: Color = Theme.accent
    var prominent = false
    var enabled = true
    let action: () -> Void

    @State private var pressed = false
    @State private var hovering = false

    init(title: String, tint: Color = Theme.accent, prominent: Bool = false, enabled: Bool = true, action: @escaping () -> Void) {
        self.title = title
        self.tint = tint
        self.prominent = prominent
        self.enabled = enabled
        self.action = action
    }

    var body: some View {
        let lit = pressed || hovering
        Text(title.uppercased())
            .font(Theme.label(11))
            .tracking(1.8)
            .foregroundStyle(prominent ? Theme.void : tint.opacity(enabled ? 1 : 0.35))
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .frame(minHeight: Theme.minTarget)
            .background(
                ChamferedRect(cut: 7)
                    .fill(prominent ? tint.opacity(pressed ? 0.75 : 1) : tint.opacity(lit ? 0.18 : 0.06))
            )
            .overlay(ChamferedRect(cut: 7).strokeBorder(tint.opacity(enabled ? (lit ? 0.9 : 0.5) : 0.2), lineWidth: 1))
            .shadow(color: tint.opacity(lit && enabled ? 0.45 : 0), radius: 8)
            .scaleEffect(pressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: pressed)
            .animation(.easeOut(duration: 0.15), value: hovering)
            .onHover { hovering = $0 }
            .modifier(PressAction(pressed: $pressed, enabled: enabled, action: action))
            .accessibilityElement()
            .accessibilityLabel(title)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { if enabled { action() } }
    }
}

/// A two-state switch drawn as a sliding lit segment.
struct HUDSwitch: View {
    let title: String
    @Binding var isOn: Bool
    @State private var pressed = false

    init(title: String, isOn: Binding<Bool>) {
        self.title = title
        self._isOn = isOn
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(title).font(Theme.body()).foregroundStyle(Theme.text)
            Spacer(minLength: 12)
            ZStack(alignment: isOn ? .trailing : .leading) {
                ChamferedRect(cut: 4)
                    .fill(isOn ? Theme.accent.opacity(0.16) : Theme.deep)
                    .overlay(ChamferedRect(cut: 4).strokeBorder(isOn ? Theme.accent.opacity(0.7) : Theme.line, lineWidth: 1))
                ChamferedRect(cut: 3)
                    .fill(isOn ? Theme.accent : Theme.ghost)
                    .frame(width: 18, height: 12)
                    .padding(3)
                    .shadow(color: Theme.accent.opacity(isOn ? 0.6 : 0), radius: 5)
            }
            .frame(width: 44, height: 18)
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: isOn)
        }
        .frame(minHeight: Theme.minTarget)
        .modifier(PressAction(pressed: $pressed, enabled: true) { isOn.toggle() })
        .accessibilityElement()
        .accessibilityLabel(title)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { isOn.toggle() }
    }
}

/// One-of-many selector drawn as adjoining lit cells.
struct HUDSegments<Value: Hashable>: View {
    let options: [(value: Value, label: String)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                SegmentCell(label: option.label, selected: option.value == selection) {
                    selection = option.value
                }
            }
        }
    }

    private struct SegmentCell: View {
        let label: String
        let selected: Bool
        let action: () -> Void
        @State private var pressed = false

        init(label: String, selected: Bool, action: @escaping () -> Void) {
            self.label = label
            self.selected = selected
            self.action = action
        }

        var body: some View {
            Text(label.uppercased())
                .font(Theme.label(10))
                .tracking(1.4)
                .foregroundStyle(selected ? Theme.void : Theme.dim)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, minHeight: Theme.minTarget)
                .background(ChamferedRect(cut: 5).fill(selected ? Theme.accent : Theme.accent.opacity(pressed ? 0.15 : 0.04)))
                .overlay(ChamferedRect(cut: 5).strokeBorder(selected ? Theme.accent : Theme.line, lineWidth: 1))
                .modifier(PressAction(pressed: $pressed, enabled: true, action: action))
                .accessibilityElement()
                .accessibilityLabel(label)
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction { action() }
        }
    }
}

/// Text entry. The editing engine is the platform's (so IME, dictation,
/// paste and accessibility work); every visible part of it is drawn here.
struct HUDField: View {
    let label: String
    var placeholder: String = ""
    @Binding var text: String
    var secure = false
    var onSubmit: () -> Void = {}

    @FocusState private var focused: Bool

    init(label: String, placeholder: String = "", text: Binding<String>, secure: Bool = false, onSubmit: @escaping () -> Void = {}) {
        self.label = label
        self.placeholder = placeholder
        self._text = text
        self.secure = secure
        self.onSubmit = onSubmit
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !label.isEmpty { HUDLabel(text: label, color: focused ? Theme.accent : Theme.dim) }
            ZStack(alignment: .leading) {
                if text.isEmpty {
                    Text(placeholder).font(Theme.mono(13)).foregroundStyle(Theme.faint).allowsHitTesting(false)
                }
                Group {
                    if secure {
                        SecureField("", text: $text)
                    } else {
                        TextField("", text: $text)
                    }
                }
                .textFieldStyle(.plain)
                .font(Theme.mono(13))
                .foregroundStyle(Theme.text)
                .tint(Theme.accent)
                .focused($focused)
                .onSubmit(onSubmit)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                #endif
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(ChamferedRect(cut: 6).fill(Theme.void.opacity(0.6)))
            .overlay(ChamferedRect(cut: 6).strokeBorder(focused ? Theme.accent.opacity(0.85) : Theme.line, lineWidth: 1))
            .shadow(color: Theme.accent.opacity(focused ? 0.25 : 0), radius: 6)
            .animation(.easeOut(duration: 0.15), value: focused)
        }
    }
}

/// Connection / tailnet indicator: a lit dot and a label.
struct StatusPill: View {
    let label: String
    let color: Color
    var pulsing = false

    var body: some View {
        HStack(spacing: 7) {
            TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !pulsing)) { timeline in
                let phase = pulsing ? (sin(timeline.date.timeIntervalSinceReferenceDate * 4) + 1) / 2 : 1
                Circle()
                    .fill(color)
                    .frame(width: 6, height: 6)
                    .opacity(0.45 + 0.55 * phase)
                    .shadow(color: color.opacity(0.8), radius: 4)
            }
            HUDLabel(text: label, color: color.opacity(0.9), size: 9)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(ChamferedRect(cut: 5).fill(color.opacity(0.07)))
        .overlay(ChamferedRect(cut: 5).strokeBorder(color.opacity(0.35), lineWidth: 1))
        .accessibilityElement()
        .accessibilityLabel(label)
    }
}
