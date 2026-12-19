import AegisCore
import AegisDesign
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// The conversation on a phone. It lives to the left of the home screen, as
// it does on the Mac and iPad: a thin pill at the left edge (the page
// wheel's pill mirrored) shows it is there, and a swipe from that edge
// brings it in over the home screen. The pill takes the avatar's colour
// and ripples when the assistant starts or changes what it is doing.
//
// The arithmetic is `ChatEdgeSwipe` and `ChatPillCue` in AegisCore.

/// Whether this is a phone, which has the compact header, the icons in its
/// corner and the conversation at the left edge. An iPad, even in a narrow
/// split, and the Mac keep the tabs and the header buttons.
enum PhoneLayout {
    static var applies: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .phone
        #else
        false
        #endif
    }
}

extension CorePhase {
    /// The phase as the left-edge pill cares about it.
    var pillActivity: ChatPillCue.Activity {
        switch self {
        case .offline, .connecting, .fault: return .quiet
        case .idle: return .idle
        case .listening: return .listening
        case .thinking, .working, .writing, .speaking: return .turn
        }
    }

    /// A name for the phase that tells every one apart.
    var pillKey: String { statusText }
}

/// The left-edge pill: its colour, its ripple and its breathing.
struct ChatEdgePill: View {
    let phase: CorePhase
    let cue: ChatPillCue
    /// The ripple is running.
    let bursting: Bool
    let open: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The pill's colour: the avatar's while it works; once a reply has
    /// come in away from the conversation, the colour of "done".
    static func colour(phase: CorePhase, replyWaiting: Bool) -> Color {
        if replyWaiting, phase.pillActivity != .turn, phase.pillActivity != .listening { return Theme.ok }
        return phase.tint
    }

    /// The resting pill of the page wheel, mirrored.
    static let width: CGFloat = 5
    static let length: CGFloat = 72
    /// From the screen's edge to the pill's outer side.
    static let inset: CGFloat = 3
    /// The still glow's diameter with Reduce Motion.
    static let glowDiameter: CGFloat = 320

    var body: some View {
        let colour = Self.colour(phase: phase, replyWaiting: cue.replyWaiting)
        ZStack(alignment: .leading) {
            // With motion the ripple is the home screen's own
            // (`ChatRippleEffect`); without, a soft glow that comes and goes.
            if bursting, reduceMotion { stillGlow(colour) }
            bar(colour)
            if cue.replyWaiting {
                Circle()
                    .fill(Theme.ok)
                    .frame(width: 6, height: 6)
                    .shadow(color: Theme.ok.opacity(0.8), radius: 4)
                    .offset(x: Self.inset + Self.width + 5, y: -Self.length / 2 + 4)
                    .transition(.opacity)
            }
        }
        .frame(width: Self.inset + Self.width, height: Self.length, alignment: .leading)
        .animation(.easeInOut(duration: 0.4), value: colour)
        .animation(.easeInOut(duration: 0.3), value: cue.replyWaiting)
        .animation(.easeInOut(duration: 0.6), value: bursting)
        .allowsHitTesting(false)
        .accessibilityElement()
        .accessibilityLabel("Chat")
        .accessibilityValue(cue.replyWaiting ? "Reply waiting" : phase.statusText)
        .accessibilityHint("Opens the conversation")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { open() }
    }

    /// The bar itself, glowing in its colour. With motion it breathes
    /// slowly; the fade is the system's (`Breathing`), costing nothing.
    private func bar(_ colour: Color) -> some View {
        let shape = Capsule()
            .fill(colour)
            .overlay(Capsule().strokeBorder(Theme.void.opacity(0.6), lineWidth: 0.5))
            .frame(width: Self.width, height: Self.length)
            .shadow(color: colour.opacity(0.7), radius: 6)
            .shadow(color: .black.opacity(0.6), radius: 3, x: 1, y: 0)
        return Breathing(
            active: !reduceMotion, low: 0.55, period: 4,
            size: CGSize(width: Self.width, height: Self.length)
        ) { shape }
            .padding(.leading, Self.inset)
    }

    /// Reduce Motion's ripple: a soft glow in the pill's colour, still,
    /// fading in and out with the burst.
    private func stillGlow(_ colour: Color) -> some View {
        RadialGradient(
            colors: [colour.opacity(0.28), colour.opacity(0.08), .clear],
            center: .center, startRadius: 0, endRadius: Self.glowDiameter / 2)
            .frame(width: Self.glowDiameter, height: Self.glowDiameter)
            // Centred on the pill, half of it off the screen.
            .frame(width: 0, height: 0)
            .offset(x: Self.inset + Self.width / 2, y: 0)
            .transition(.opacity)
            .accessibilityHidden(true)
    }
}

/// The water-drop ripple from the pill, where it is (global points) and
/// how far it has run: set on the home screen while a ripple runs, and
/// read by its tiles (`ChatRippleBob`) and by the waves drawn over them
/// (`ChatRippleWaves`).
struct ChatRipple: Equatable {
    /// Seconds into the ripple, animated by the system from 0 to its end.
    var elapsed: Double = ChatPillCue.tailSeconds
    /// The pill's centre, in global points.
    var origin: CGPoint = .zero
    var seed: Double = 0

    var running: Bool { elapsed > 0 && elapsed < ChatPillCue.tailSeconds }

    /// The surface under a point given in global points.
    func surface(at point: CGPoint) -> (height: Double, slope: Double, direction: CGVector) {
        let dx = Double(point.x - origin.x), dy = Double(point.y - origin.y)
        let r = (dx * dx + dy * dy).squareRoot()
        let s = ChatPillCue.surface(r: r, angle: atan2(dy, dx), elapsed: elapsed, seed: seed)
        let direction = r > 0.5 ? CGVector(dx: dx / r, dy: dy / r) : CGVector(dx: 0, dy: 0)
        return (s.height, s.slope, direction)
    }
}

extension EnvironmentValues {
    @Entry var chatRipple = ChatRipple()
}

/// A tile on the water: as a wave passes under it, it rides up and over
/// it, pushed along the wave's way by its slope and lifted a little by its
/// height. Still between ripples.
struct ChatRippleBob: ViewModifier {
    @Environment(\.chatRipple) private var ripple

    func body(content: Content) -> some View {
        content.modifier(ChatRippleBobEffect(elapsed: ripple.elapsed, origin: ripple.origin, seed: ripple.seed))
    }
}

/// See `ChatRippleBob`. Animatable: the system steps `elapsed` along, and
/// only this is evaluated for each frame, not the tile.
private struct ChatRippleBobEffect: ViewModifier, Animatable {
    var elapsed: Double
    let origin: CGPoint
    let seed: Double

    var animatableData: Double {
        get { elapsed }
        set { elapsed = newValue }
    }

    func body(content: Content) -> some View {
        let ripple = ChatRipple(elapsed: elapsed, origin: origin, seed: seed)
        return content.visualEffect { view, proxy in
            guard ripple.running else {
                return view.offset(.zero).scaleEffect(1)
            }
            let frame = proxy.frame(in: .global)
            // Where the wave meets the tile: the side nearest the pill.
            let near = CGPoint(x: max(frame.minX, min(ripple.origin.x, frame.maxX)), y: frame.midY)
            let s = ripple.surface(at: CGPoint(x: (near.x + frame.midX) / 2, y: near.y))
            let push = CGFloat(max(-1, min(1, s.slope))) * 7
            return view
                .offset(CGSize(width: s.direction.dx * push, height: s.direction.dy * push))
                .scaleEffect(1 + CGFloat(max(-1, min(1, s.height))) * 0.018)
        }
    }
}

/// The waves themselves, drawn over the home screen in the pill's colour:
/// for each drop, a few crests behind its front, the rings wobbling like
/// water held by its surface, the nearest brightest, all dying away.
struct ChatRippleWaves: View, Animatable {
    var elapsed: Double
    /// The pill's centre, in this view's points.
    let origin: CGPoint
    let tint: Color
    let seed: Double

    var animatableData: Double {
        get { elapsed }
        set { elapsed = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let drops = ChatPillCue.drops(elapsed: elapsed)
            for (index, drop) in drops.enumerated() where drop.amplitude > 0.01 {
                let s = seed + Double(index) * 1.7
                let front = ChatPillCue.dropFront(age: drop.age)
                // Three crests: at the front and a wavelength or so behind.
                for crest in 0..<3 {
                    let behind = (Double(crest) + 0.25) * 38
                    let radius = front - behind
                    guard radius > 8 else { continue }
                    let fade = drop.amplitude * exp(-behind / 80) / (1 + radius / 420)
                    guard fade > 0.01 else { continue }
                    let ring = wobblyRing(radius: radius, age: drop.age, seed: s)
                    var glow = context
                    glow.addFilter(.blur(radius: 6))
                    glow.stroke(ring, with: .color(tint.opacity(0.5 * fade)), lineWidth: 8)
                    context.stroke(ring, with: .color(tint.opacity(0.95 * fade)), lineWidth: 1.6)
                    // The light on the crest's back, faint and narrow.
                    context.stroke(
                        wobblyRing(radius: radius - 5, age: drop.age, seed: s),
                        with: .color(.white.opacity(0.12 * fade)), lineWidth: 0.8)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// A ring of `radius` around the pill whose edge wanders with the
    /// angle and, slowly, with time: never quite round.
    private func wobblyRing(radius: Double, age: Double, seed: Double) -> Path {
        var path = Path()
        let steps = 72
        for step in 0...steps {
            let angle = Double(step) / Double(steps) * 2 * .pi
            let wobble = (ChatPillCue.smoothNoiseForDrawing(angle * 2.2 + seed * 7, age * 0.9 + seed) - 0.5) * 18
            let r = max(radius + wobble, 1)
            let point = CGPoint(x: origin.x + cos(angle) * r, y: origin.y + sin(angle) * r)
            if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }
}

/// A borderless icon in the phone header's corner: at least 44 points to
/// touch, the symbol in the accent with a short bar under it while its
/// pane is open.
struct PhoneHeaderIcon: View {
    let symbol: String
    let label: String
    var lit = false
    let action: () -> Void

    @State private var pressed = false

    var body: some View {
        let tint = lit ? Theme.accent : Theme.dim
        Image(systemName: symbol)
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(tint)
            .shadow(color: lit ? Theme.accent.opacity(0.5) : .clear, radius: 6)
            .frame(width: 44, height: 44)
            .overlay(alignment: .bottom) {
                Capsule()
                    .fill(Theme.accent)
                    .frame(width: 16, height: 2)
                    .shadow(color: Theme.accent.opacity(0.9), radius: 4)
                    .padding(.bottom, 5)
                    .opacity(lit ? 1 : 0)
            }
            .brightness(pressed ? 0.25 : 0)
            .scaleEffect(pressed ? 0.92 : 1)
            .animation(.pressGlow(pressed), value: pressed)
            .animation(.easeOut(duration: 0.15), value: lit)
            .contentShape(Rectangle())
            .modifier(PressAction(pressed: $pressed, enabled: true, action: action))
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityAddTraits(lit ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { action() }
    }
}

/// A small icon chip in the conversation's session bar, beside "/": the
/// household space and the canvas live there on a phone.
struct BarIconChip: View {
    let symbol: String
    var count: Int = 0
    var tint: Color = Theme.accent
    let accessibilityName: String
    var onLongPress: (() -> Void)?
    let action: () -> Void

    @State private var pressed = false

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: Theme.scaled(11), weight: .semibold))
            if count > 0 {
                Text("\(count)")
                    .font(Theme.label(9))
                    .monospacedDigit()
            }
        }
        .foregroundStyle(tint)
        .fixedSize()
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .frame(minHeight: max(Theme.scaled(24), Theme.pillTarget))
        .background(ChamferedRect(cut: 5).fill(tint.opacity(pressed ? 0.2 : 0.07)))
        .overlay(ChamferedRect(cut: 5).strokeBorder(tint.opacity(pressed ? 0.8 : 0.4), lineWidth: 1))
        .contentShape(Rectangle())
        .modifier(PressAction(pressed: $pressed, enabled: true, onLongPress: onLongPress, action: action))
        .accessibilityElement()
        .accessibilityLabel(accessibilityName)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { action() }
    }
}

#if canImport(UIKit)
/// Where a swipe for the conversation may start: a strip at a side of the
/// screen. Like the page wheel's touch area (`HomePagePillTouchArea`) its
/// recognizer is on the window and looks only at touches that begin inside
/// the strip. A touch there is the swipe's once it has moved about ten
/// points mostly sideways the right way; one that lifts, scrolls or goes
/// the other way first is let go, and the tile, the scroll or the page
/// swipe under it has it as if it had never been looked at.
struct ChatEdgeTouchArea: UIViewRepresentable {
    var enabled: Bool
    /// True: a swipe to the right brings the conversation in. False: one
    /// to the left puts it away.
    var opening: Bool
    /// The swipe was claimed.
    var began: () -> Void
    /// Points moved to the right since the touch came down.
    var moved: (Double) -> Void
    /// Let go: how far, and how fast (points a second), to the right.
    var ended: (Double, Double) -> Void
    /// Taken away.
    var cancelled: () -> Void

    func makeUIView(context: Context) -> ChatEdgeTouchView {
        let view = ChatEdgeTouchView()
        view.area = self
        return view
    }

    func updateUIView(_ view: ChatEdgeTouchView, context: Context) {
        view.area = self
    }

    static func dismantleUIView(_ view: ChatEdgeTouchView, coordinator: ()) {
        view.detach()
    }
}

final class ChatEdgeTouchView: UIView, UIGestureRecognizerDelegate {
    var area: ChatEdgeTouchArea?
    private lazy var recognizer = ChatEdgeRecognizer(view: self)

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        backgroundColor = .clear
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        detach()
        if let window {
            recognizer.delegate = self
            window.addGestureRecognizer(recognizer)
        }
    }

    func detach() {
        recognizer.view?.removeGestureRecognizer(recognizer)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let area, area.enabled, let window, !isHidden, alpha > 0 else { return false }
        var front = window.rootViewController
        while let presented = front?.presentedViewController, !presented.isBeingDismissed { front = presented }
        guard front === window.rootViewController else { return false }
        return bounds.contains(touch.location(in: self))
    }
}

/// See `ChatEdgeTouchArea`.
final class ChatEdgeRecognizer: UIGestureRecognizer {
    private weak var area: ChatEdgeTouchView?
    private weak var touch: UITouch?
    private var start = CGPoint.zero
    private var claimed = false
    /// The last two places, for the speed at letting go.
    private var last: (point: CGPoint, time: TimeInterval) = (.zero, 0)
    private var before: (point: CGPoint, time: TimeInterval) = (.zero, 0)

    init(view: ChatEdgeTouchView) {
        area = view
        super.init(target: nil, action: nil)
        cancelsTouchesInView = true
        delaysTouchesBegan = false
    }

    // Whatever else is under the touch waits until this lets it go: the
    // pager's sideways swipe, the page's scroll, a tile's tap.
    override func shouldBeRequiredToFail(by other: UIGestureRecognizer) -> Bool { true }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard touch == nil, let first = touches.first, touches.count == 1 else {
            for extra in touches { ignore(extra, for: event) }
            if touch != nil { finish(claimed ? .cancelled : .failed) } else { state = .failed }
            return
        }
        touch = first
        start = first.location(in: nil)
        claimed = false
        last = (start, first.timestamp)
        before = last
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch, touches.contains(touch), let area = area?.area else { return }
        let now = touch.location(in: nil)
        before = last
        last = (now, touch.timestamp)
        let dx = Double(now.x - start.x), dy = Double(now.y - start.y)
        if !claimed {
            switch ChatEdgeSwipe.decide(dx: dx, dy: dy, opening: area.opening) {
            case .undecided: return
            case .release: return finish(.failed)
            case .claim:
                claimed = true
                area.began()
                area.moved(dx)
                state = .began
                return
            }
        }
        area.moved(dx)
        state = .changed
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch, touches.contains(touch) else { return }
        guard claimed, let area = area?.area else { return finish(.failed) }
        let now = touch.location(in: nil)
        let interval = max(last.time - before.time, 0.001)
        let velocity = Double(last.point.x - before.point.x) / interval
        claimed = false
        area.ended(Double(now.x - start.x), velocity)
        state = .ended
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch, touches.contains(touch) else { return }
        finish(claimed ? .cancelled : .failed)
    }

    private func finish(_ end: UIGestureRecognizer.State) {
        if claimed {
            claimed = false
            area?.area?.cancelled()
        }
        state = end
    }

    override func reset() {
        super.reset()
        if claimed {
            claimed = false
            area?.area?.cancelled()
        }
        touch = nil
    }
}
#endif
