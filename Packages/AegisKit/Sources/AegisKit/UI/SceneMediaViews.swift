import AegisCore
import SwiftUI

// What a music page draws (`surface.media.v1`, AegisCore/MediaScene.swift):
// a slider, a progress bar that moves with its track, and a round button
// that shows a symbol.

/// A `slider` node: the line every slider of a home device uses, with its
/// value beside it. The value follows the drag on this device and is sent
/// once, on release; what was set stays shown until the gateway has drawn
/// the tile again.
struct SliderNodeView: View {
    let node: SceneNode

    @Environment(\.sceneActionsEnabled) private var enabled
    @Environment(\.sceneAction) private var action
    @Environment(\.sceneBusyActions) private var busyActions
    @Environment(\.sceneListActions) private var demo
    /// The value under the finger, while a drag is under way.
    @State private var dragging: Double?
    /// The value this device set and the gateway has not shown yet.
    @State private var held: Double?

    /// How long a value that was answered is still shown when the tile
    /// has not changed: the redraw may follow its answer.
    static let grace: TimeInterval = 0.8

    var body: some View {
        if let spec = SliderSpec(node) {
            let shown = dragging ?? held ?? spec.value
            let busy = busyActions.contains(spec.id)
            let usable = enabled && spec.sends && (demo || action != nil)
            let tint = Theme.mark(spec.tone)
            HStack(spacing: 10) {
                ScaleSlider(
                    fraction: spec.fraction(of: shown), tint: tint, enabled: usable,
                    onDrag: { dragging = spec.value(at: $0) },
                    onDrop: { fraction in
                        dragging = nil
                        commit(spec.value(at: fraction), spec: spec, from: shown)
                    })
                Text(verbatim: spec.text(shown))
                    .font(Theme.mono(11))
                    .monospacedDigit()
                    .foregroundStyle(spec.tone == nil ? Theme.dim : Theme.color(spec.tone))
                    .frame(minWidth: Theme.scaled(26), alignment: .trailing)
            }
            .opacity(usable ? 1 : 0.5)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spec.label ?? "Slider")
            .accessibilityValue(spec.text(shown))
            .accessibilityAdjustableAction { direction in
                guard usable else { return }
                switch direction {
                case .increment: commit(spec.stepped(from: shown, up: true), spec: spec, from: shown)
                case .decrement: commit(spec.stepped(from: shown, up: false), spec: spec, from: shown)
                @unknown default: break
                }
            }
            // The gateway's word replaces what was set here, once nothing
            // of this slider's is on its way.
            .onChange(of: spec.value) { _, _ in if !busy { held = nil } }
            .onChange(of: busy) { was, now in
                guard was, !now, let value = held else { return }
                if spec.value == value {
                    held = nil
                } else {
                    // Answered, and the tile says something else: refused,
                    // capped, or not drawn again yet.
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: UInt64(Self.grace * 1_000_000_000))
                        if held == value {
                            withAnimation(.easeOut(duration: 0.15)) { held = nil }
                        }
                    }
                }
            }
        }
    }

    private func commit(_ value: Double, spec: SliderSpec, from shown: Double) {
        guard value != shown else { return }
        held = value
        // In the demo the value is kept on this device only.
        if demo { return }
        if action?.slider(spec.id, value: value) != true { held = nil }
    }
}

/// A `progress` node with a `playhead`: a thin bar, the time gone by and
/// the time left under it. While the track plays the bar is worked out
/// again once a second, and only while it can be seen.
struct PlayheadProgressView: View {
    let node: SceneNode
    let playhead: Playhead

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.homePageInView) private var pageInView
    @Environment(\.windowInView) private var windowInView
    @State private var onScreen = false

    private var showing: Bool {
        onScreen && pageInView && AppShowing.now(windowInView: windowInView, scenePhase: scenePhase)
    }

    var body: some View {
        Ticking(every: playhead.playing && showing ? 1 : nil) { now in
            PlayheadBar(label: node.string("label"), playhead: playhead, now: now, tint: Theme.mark(node.tone))
        }
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false }
    }
}

/// The bar and its two times at one moment.
struct PlayheadBar: View {
    let label: String?
    let playhead: Playhead
    let now: Date
    var tint: Color = Theme.accent

    var body: some View {
        let fraction = playhead.fraction(at: now)
        VStack(alignment: .leading, spacing: 5) {
            if let label, !label.isEmpty {
                Text(label).font(Theme.body(12)).foregroundStyle(Theme.text).lineLimit(1)
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Rectangle().fill(Theme.line)
                    Rectangle().fill(tint)
                        .frame(width: max(0, geometry.size.width * CGFloat(fraction)))
                        .shadow(color: tint.opacity(0.5), radius: 3)
                }
            }
            .frame(height: 3)
            HStack {
                Text(verbatim: playhead.elapsed(at: now))
                Spacer(minLength: 8)
                Text(verbatim: playhead.remaining(at: now))
            }
            .font(Theme.mono(10))
            .monospacedDigit()
            .foregroundStyle(Theme.dim)
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label ?? "Progress")
        .accessibilityValue(playhead.spoken(at: now))
    }
}

/// A round button that shows only a symbol: play, pause, next. Outlined,
/// and filled when `on` (the main button of its row). The label is what
/// assistive technology reads and what the pointer shows.
struct RoundIconButton: View {
    /// The button's width and height, in points at standard text size.
    static let side: CGFloat = 52

    let symbol: String
    let label: String
    var tint: Color = Theme.accent
    var on = false
    var enabled = true
    let action: () -> Void

    @State private var pressed = false
    @State private var hovering = false

    var body: some View {
        let lit = pressed || hovering
        let side = max(Theme.minTarget, Theme.scaled(Self.side))
        Image(systemName: symbol)
            .font(.system(size: Theme.scaled(19), weight: .semibold))
            .foregroundStyle(on ? Theme.void : tint.opacity(enabled ? 1 : 0.35))
            .brightness(pressed && !on ? 0.25 : 0)
            .frame(width: side, height: side)
            .background(
                Circle()
                    .fill(on ? tint.opacity(enabled ? 1 : 0.45) : tint.opacity(pressed ? 0.5 : (lit ? 0.18 : 0.06)))
                    .brightness(pressed && on ? 0.18 : 0))
            .overlay(Circle().strokeBorder(tint.opacity(enabled ? (lit ? 1 : 0.55) : 0.2), lineWidth: pressed ? 1.5 : 1))
            .shadow(color: tint.opacity(enabled ? (pressed ? 0.85 : (lit || on ? 0.4 : 0)) : 0), radius: pressed ? 14 : 7)
            .contentShape(Circle())
            .scaleEffect(pressed ? 0.95 : 1)
            .animation(.pressGlow(pressed), value: pressed)
            .animation(.easeOut(duration: 0.15), value: hovering)
            .onHover { hovering = enabled && $0 }
            .modifier(PressAction(pressed: $pressed, enabled: enabled, action: action))
            .help(label)
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { if enabled { action() } }
    }
}
