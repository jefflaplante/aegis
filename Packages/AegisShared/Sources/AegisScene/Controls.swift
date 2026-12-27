import AegisDesign
import SwiftUI

// Custom controls. None of these is a stock button, toggle or picker: each
// is drawn here and driven by gestures, with accessibility traits added
// back by hand so VoiceOver and keyboard users are not left out.

/// Press tracking shared by the controls: reports pressed state and fires
/// on release inside the view. With a long-press action, holding still for
/// `PressSpark.holdDuration` fires that instead, and the release that
/// follows does nothing. Every press draws its particles (PressSpark).
public struct PressAction: ViewModifier {
    @Binding var pressed: Bool
    let enabled: Bool
    let onLongPress: (() -> Void)?
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var spark = PressSpark()
    @State private var hold: Task<Void, Never>?
    /// The long press fired during this press.
    @State private var held = false

    public init(pressed: Binding<Bool>, enabled: Bool, onLongPress: (() -> Void)? = nil, action: @escaping () -> Void) {
        self._pressed = pressed
        self.enabled = enabled
        self.onLongPress = onLongPress
        self.action = action
    }

    @Environment(\.pressesLetScroll) private var letsScroll

    public func body(content: Content) -> some View {
        #if os(iOS)
        if letsScroll, onLongPress == nil {
            tapped(content)
        } else {
            tracked(content)
        }
        #else
        tracked(content)
        #endif
    }

    #if os(iOS)
    /// A tap, taking no drag: a drag that starts on the control scrolls
    /// the page it is in. Lit for a moment, as a press would light it.
    private func tapped(_ content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .onTapGesture {
                guard enabled else { return }
                pressed = true
                action()
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 120_000_000)
                    pressed = false
                }
            }
    }
    #endif

    /// The press followed from where the finger lands. On a touch screen
    /// it has the touch from then on: a drag that starts here scrolls
    /// nothing.
    private func tracked(_ content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard enabled else { return }
                        if !pressed {
                            pressed = true
                            begin(at: value.startLocation)
                        }
                        // A finger that wanders off is not holding.
                        if Self.moved(value) >= Self.slop { hold?.cancel() }
                        // One that slides is scrolling the list the
                        // control is in, not pressing it: no embers.
                        if Self.moved(value) >= Self.scrollSlop, spark.isActive, spark.fired == nil { spark = PressSpark() }
                    }
                    .onEnded { value in
                        let wasPressed = pressed
                        let wasHeld = held
                        pressed = false
                        held = false
                        hold?.cancel()
                        hold = nil
                        end()
                        if enabled, wasPressed, !wasHeld, Self.moved(value) < Self.slop { action() }
                    }
            )
            .overlay { if !reduceMotion { PressSparkView(spark: spark) } }
    }

    private static let slop: CGFloat = 24
    /// About where a scroll view takes a drag for its own.
    private static let scrollSlop: CGFloat = 10

    private static func moved(_ value: DragGesture.Value) -> CGFloat {
        abs(value.translation.width) + abs(value.translation.height)
    }

    private func begin(at point: CGPoint) {
        held = false
        spark = PressSpark(
            origin: point, seed: UInt64.random(in: 0...UInt64.max), began: Date(), charges: onLongPress != nil)
        guard let onLongPress else { return }
        hold?.cancel()
        hold = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(PressSpark.holdDuration * 1_000_000_000))
            guard !Task.isCancelled, pressed else { return }
            held = true
            spark.fired = Date()
            Haptics.thump()
            onLongPress()
        }
    }

    /// The press is over: the particles finish, then the drawing stops.
    private func end() {
        let ended = Date()
        spark.ended = ended
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(PressSpark.afterglow * 1_000_000_000))
            if spark.ended == ended { spark = PressSpark() }
        }
    }
}

private struct PressesLetScrollKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Set on a scrolling page of controls (Config): on a touch screen a
    /// switch, a segment or a button there takes a tap and no drag, so a
    /// drag that starts on one scrolls the page. A control with a long
    /// press keeps following the touch.
    public var pressesLetScroll: Bool {
        get { self[PressesLetScrollKey.self] }
        set { self[PressesLetScrollKey.self] = newValue }
    }
}

/// How a control lights up under a finger: on at once, off slowly, so the
/// glow outlasts a quick tap.
extension Animation {
    public static func pressGlow(_ pressed: Bool) -> Animation {
        pressed ? .easeOut(duration: 0.07) : .easeOut(duration: 0.55)
    }
}

/// The tap a long press gives when it fires. Nothing on the Mac.
public enum Haptics {
    @MainActor
    public static func thump() {
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        #endif
    }

    /// A light tick: something dragged took a new place.
    @MainActor
    public static func tick() {
        #if os(iOS)
        UISelectionFeedbackGenerator().selectionChanged()
        #endif
    }

    /// A page coming to the page wheel's slot. On a Mac it is felt through
    /// a Force Touch trackpad while two fingers turn the wheel, and only
    /// with Quiet Click off in System Settings. The system has no strength
    /// to ask for and one tick is hardly felt: two this close together feel
    /// like a stronger one (picked by feel among single, double and triple
    /// ticks of each pattern).
    @MainActor
    public static func wheelTick() {
        #if os(iOS)
        tick()
        #elseif os(macOS)
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(15)) {
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        }
        #endif
    }
}

/// A small square button that shows only a symbol: the corner controls.
/// The label is what assistive technology reads and what the pointer shows.
public struct HUDIconButton<Mark: View>: View {
    let label: String
    var tint: Color = Theme.dim
    var lit = false
    let action: () -> Void
    let mark: Mark

    @State private var pressed = false
    @State private var hovering = false

    /// With a mark of its own in place of a symbol: the button is as wide
    /// as the mark, and no narrower than one with a symbol.
    public init(
        label: String, tint: Color = Theme.dim, lit: Bool = false, action: @escaping () -> Void,
        @ViewBuilder mark: () -> Mark
    ) {
        self.label = label
        self.tint = tint
        self.lit = lit
        self.action = action
        self.mark = mark()
    }

    public var body: some View {
        let on = pressed || hovering || lit
        mark
            .foregroundStyle(tint)
            .frame(minWidth: max(Theme.minTarget, Theme.scaled(30)))
            .frame(height: max(Theme.minTarget, Theme.scaled(24)))
            .brightness(pressed ? 0.25 : 0)
            .background(ChamferedRect(cut: 6).fill(tint.opacity(pressed ? 0.5 : (on ? 0.18 : 0.06))))
            .overlay(ChamferedRect(cut: 6).strokeBorder(tint.opacity(on ? 0.9 : 0.45), lineWidth: pressed ? 1.5 : 1))
            .shadow(color: tint.opacity(pressed ? 0.85 : (on ? 0.4 : 0)), radius: pressed ? 14 : 6)
            .scaleEffect(pressed ? 0.95 : 1)
            .animation(.pressGlow(pressed), value: pressed)
            .animation(.easeOut(duration: 0.15), value: hovering)
            .onHover { hovering = $0 }
            .modifier(PressAction(pressed: $pressed, enabled: true, action: action))
            .help(label)
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action() }
    }
}

/// An icon button's symbol.
public struct HUDIconSymbol: View {
    let name: String

    public init(name: String) { self.name = name }

    public var body: some View {
        // No wider for a wide symbol: the buttons of a row are alike.
        Image(systemName: name)
            .font(.system(size: Theme.scaled(12), weight: .semibold))
            .frame(width: max(Theme.minTarget, Theme.scaled(30)))
    }
}

extension HUDIconButton where Mark == HUDIconSymbol {
    public init(
        symbol: String, label: String, tint: Color = Theme.dim, lit: Bool = false,
        action: @escaping () -> Void
    ) {
        self.init(label: label, tint: tint, lit: lit, action: action) { HUDIconSymbol(name: symbol) }
    }
}

public struct HUDButton: View {
    let title: String
    /// A symbol drawn before the title.
    var symbol: String?
    var tint: Color = Theme.accent
    var prominent = false
    var enabled = true
    /// Fires when the button is held instead of tapped.
    var onLongPress: (() -> Void)?
    let action: () -> Void

    @State private var pressed = false
    @State private var hovering = false

    public init(
        title: String, symbol: String? = nil, tint: Color = Theme.accent, prominent: Bool = false,
        enabled: Bool = true, onLongPress: (() -> Void)? = nil, action: @escaping () -> Void
    ) {
        self.title = title
        self.symbol = symbol
        self.tint = tint
        self.prominent = prominent
        self.enabled = enabled
        self.onLongPress = onLongPress
        self.action = action
    }

    public var body: some View {
        let lit = pressed || hovering
        HStack(spacing: 7) {
            if let symbol {
                Image(systemName: symbol).font(.system(size: Theme.scaled(11), weight: .semibold))
            }
            Text(title.capitals)
                .font(Theme.label(11))
                .tracking(1.8)
                .modifier(WholeWords(text: title))
        }
            // One that is off is an outline, however prominent it is when on.
            .foregroundStyle(prominent && enabled ? Theme.void : tint.opacity(enabled ? 1 : 0.35))
            // Under a finger the label brightens with the frame.
            .brightness(pressed && !prominent ? 0.25 : 0)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .frame(minHeight: Theme.minTarget)
            .background(
                // Touched, the button fills with its own colour and glows.
                ChamferedRect(cut: 7)
                    .fill(prominent && enabled ? tint : tint.opacity(pressed ? 0.5 : (lit && enabled ? 0.18 : 0.06)))
                    .brightness(pressed && prominent ? 0.18 : 0)
            )
            .overlay(
                ChamferedRect(cut: 7)
                    .strokeBorder(tint.opacity(enabled ? (lit ? 1 : 0.5) : 0.2), lineWidth: pressed ? 1.5 : 1))
            .shadow(color: tint.opacity(enabled ? (pressed ? 0.9 : (lit ? 0.45 : 0)) : 0), radius: pressed ? 18 : 8)
            .scaleEffect(pressed ? 0.97 : 1)
            .animation(.pressGlow(pressed), value: pressed)
            .animation(.easeOut(duration: 0.15), value: hovering)
            .onHover { hovering = $0 }
            .modifier(PressAction(pressed: $pressed, enabled: enabled, onLongPress: onLongPress, action: action))
            .accessibilityElement()
            .accessibilityLabel(title)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { if enabled { action() } }
    }
}

/// A two-state switch drawn as a sliding lit segment.
public struct HUDSwitch: View {
    let title: String
    @Binding var isOn: Bool
    @State private var pressed = false

    public init(title: String, isOn: Binding<Bool>) {
        self.title = title
        self._isOn = isOn
    }

    public var body: some View {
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
public struct HUDSegments<Value: Hashable>: View {
    let options: [(value: Value, label: String)]
    @Binding var selection: Value
    /// Drawn as given: units, where capitals change the meaning.
    var verbatim = false

    public init(
        options: [(value: Value, label: String)], selection: Binding<Value>, verbatim: Bool = false
    ) {
        self.options = options
        self._selection = selection
        self.verbatim = verbatim
    }

    public var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                SegmentCell(label: option.label, selected: option.value == selection, verbatim: verbatim) {
                    selection = option.value
                }
            }
        }
    }

    private struct SegmentCell: View {
        let label: String
        let selected: Bool
        let verbatim: Bool
        let action: () -> Void
        @State private var pressed = false

        init(label: String, selected: Bool, verbatim: Bool, action: @escaping () -> Void) {
            self.label = label
            self.selected = selected
            self.verbatim = verbatim
            self.action = action
        }

        var body: some View {
            Text(verbatim ? label : label.capitals)
                .font(Theme.label(10))
                .tracking(1.4)
                .multilineTextAlignment(.center)
                .modifier(WholeWords(text: label))
                .foregroundStyle(selected ? Theme.void : Theme.dim)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, minHeight: Theme.minTarget)
                .background(ChamferedRect(cut: 5).fill(selected ? Theme.accent : Theme.accent.opacity(pressed ? 0.45 : 0.04)))
                .overlay(ChamferedRect(cut: 5).strokeBorder(selected || pressed ? Theme.accent : Theme.line, lineWidth: 1))
                .shadow(color: Theme.accent.opacity(pressed ? 0.8 : 0), radius: 12)
                .animation(.pressGlow(pressed), value: pressed)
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
public struct HUDField: View {
    let label: String
    var placeholder: String = ""
    @Binding var text: String
    var secure = false
    /// Takes the keyboard as soon as it is shown.
    var autofocus = false
    var onSubmit: () -> Void = {}

    @FocusState private var focused: Bool

    public init(
        label: String, placeholder: String = "", text: Binding<String>, secure: Bool = false, autofocus: Bool = false,
        onSubmit: @escaping () -> Void = {}
    ) {
        self.label = label
        self.placeholder = placeholder
        self._text = text
        self.secure = secure
        self.autofocus = autofocus
        self.onSubmit = onSubmit
    }

    public var body: some View {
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
        .onAppear { if autofocus { focused = true } }
    }
}

/// Connection / tailnet indicator: a lit dot and a label.
public struct StatusPill: View {
    let label: String
    /// What is drawn in place of `label` where that is too long. VoiceOver
    /// reads the label all the same.
    var shown: String?
    let color: Color
    var pulsing = false
    /// The pill's own height, at least (the phone's header: a pill to
    /// touch, not only to read).
    var minHeight: CGFloat?
    /// Narrower, and the text smaller before it is cut short.
    var tight = false

    public init(
        label: String, shown: String? = nil, color: Color, pulsing: Bool = false,
        minHeight: CGFloat? = nil, tight: Bool = false
    ) {
        self.label = label
        self.shown = shown
        self.color = color
        self.pulsing = pulsing
        self.minHeight = minHeight
        self.tight = tight
    }

    public var body: some View {
        HStack(spacing: tight ? 5 : 7) {
            // Not drawn again for every step of the pulse: see Breathing.
            let dot = Circle()
                .fill(color)
                .frame(width: 6, height: 6)
                .shadow(color: color.opacity(0.8), radius: 4)
            if pulsing { Breathing(period: .pi / 2, size: CGSize(width: 6, height: 6)) { dot } } else { dot }
            HUDLabel(text: shown ?? label, color: color.opacity(0.9), size: 9, single: tight, shrinks: tight)
        }
        .padding(.horizontal, tight ? 6 : 9)
        .padding(.vertical, 5)
        .frame(minHeight: minHeight)
        .background(ChamferedRect(cut: 5).fill(color.opacity(0.07)))
        .overlay(ChamferedRect(cut: 5).strokeBorder(color.opacity(0.35), lineWidth: 1))
        .accessibilityElement()
        .accessibilityLabel(label)
    }
}

/// In large text a label on a button takes a line a word at most, and gets
/// smaller before a word is broken in two.
private struct WholeWords: ViewModifier {
    let text: String

    func body(content: Content) -> some View {
        content
            .lineLimit(TextSize.stacks ? TextSize.lines(for: text) : nil)
            .minimumScaleFactor(TextSize.stacks ? 0.6 : 1)
    }
}
