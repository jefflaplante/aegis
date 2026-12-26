import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

// How a list row takes a sideways drag, a hold and a tap without taking
// anything from the scroll views around it: the home page scrolls up and
// down, and the pager turns pages sideways.
//
// Two ways are built, so they can be compared on a device:
//
//   pan   (the default on iOS 18 and later) UIKit recognizers on the row.
//         The pan begins only for a drag the row claims (clearly sideways,
//         towards a side that has actions), and every scroll view's own pan
//         waits for it to decline. A declined drag scrolls as if the row
//         were not there.
//   drag  SwiftUI's DragGesture and onLongPressGesture. Used on iOS 17 and
//         with `--list-gesture=drag`. On a touch screen a drag that starts
//         on a row then never scrolls the page.
//   both  (`--list-gesture=both`) the same DragGesture, recognized along
//         with the scroll views' own instead of before them.
//
// On the Mac a row takes a click only. Its swipe is two fingers on a
// trackpad (ListTrackpad, below); a pointer has the buttons under it and
// the right-click menu instead of a press-and-drag.

enum ListGestureMode: String {
    case pan, drag, both

    /// `--list-gesture=drag` picks the SwiftUI gestures, to compare.
    static let current: ListGestureMode = {
        let flag = ProcessInfo.processInfo.arguments.first { $0.hasPrefix("--list-gesture=") }
        return flag.flatMap { ListGestureMode(rawValue: String($0.dropFirst("--list-gesture=".count))) } ?? .pan
    }()

    /// How long a row is held before its details open.
    static let holdSeconds: Double = 0.45
}

/// The drag of a row's bullet along the row (ListSlider): a drag that
/// starts on the bullet and heads away from it is the slider's, not the
/// row's swipe.
struct ListRowSlide {
    /// Where the bullet is, in the window.
    let zone: () -> CGRect
    /// Whether a drag starting out by (dx, dy) from the bullet is the
    /// slider's.
    let claims: (CGFloat, CGFloat) -> Bool
    /// The drag's sideways travel so far.
    let onDrag: (CGFloat) -> Void
    /// The drag ended at this travel.
    let onDrop: (CGFloat) -> Void

    /// Whether a drag that started at `point` (in the window) heading
    /// (dx, dy) is the slider's. The bullet is small, so a touch a little
    /// outside it counts.
    func takes(from point: CGPoint, dx: CGFloat, dy: CGFloat) -> Bool {
        zone().insetBy(dx: -10, dy: -8).contains(point) && claims(dx, dy)
    }
}

struct ListRowGestures: ViewModifier {
    /// Whether a drag starting out by (dx, dy) is the row's.
    let claims: (CGFloat, CGFloat) -> Bool
    /// The drag's sideways travel so far.
    let onDrag: (CGFloat) -> Void
    /// The drag ended: its travel and its speed, points a second.
    let onDrop: (CGFloat, CGFloat) -> Void
    let onTap: () -> Void
    let onHold: () -> Void
    /// Nil: the row's bullet is not dragged.
    var slide: ListRowSlide?

    /// Whether the drag under way is the slider's. A reference, so that
    /// deciding it draws nothing again.
    private final class Mode {
        var sliding = false
    }

    @State private var mode = Mode()
    /// Whether the SwiftUI drag under way is the row's or the slider's
    /// (nil: not decided).
    @State private var mine: Bool?

    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 18.0, *), ListGestureMode.current == .pan {
            content
                .onTapGesture(perform: onTap)
                .gesture(RowPanGesture(
                    // Which of the two the drag is, is settled by where it
                    // starts, so the second say decides.
                    claims: { _, _ in true },
                    allows: { pan in
                        let speed = pan.velocity(in: pan.view)
                        // Where the finger came down, not where it has
                        // got to by the time the pan begins: a quick drag
                        // is already off the bullet by then.
                        let now = pan.location(in: nil)
                        let moved = pan.translation(in: nil)
                        let start = CGPoint(x: now.x - moved.x, y: now.y - moved.y)
                        if let slide, slide.takes(from: start, dx: speed.x, dy: speed.y) {
                            mode.sliding = true
                            return true
                        }
                        mode.sliding = false
                        return claims(speed.x, speed.y)
                    },
                    onDrag: { travel in
                        if mode.sliding { slide?.onDrag(travel) } else { onDrag(travel) }
                    },
                    onDrop: { travel, velocity in
                        if mode.sliding { slide?.onDrop(travel) } else { onDrop(travel, velocity) }
                        mode.sliding = false
                    }))
                .gesture(RowHoldGesture(onHold: onHold))
        } else {
            swiftUIDrag(content)
                .onLongPressGesture(minimumDuration: ListGestureMode.holdSeconds, perform: onHold)
        }
        #else
        // A click, and a press-and-drag that starts on the bullet. The
        // row's swipe is two fingers on a trackpad (ListTrackpad).
        content
            .onTapGesture(perform: onTap)
            .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .global)
                .onChanged { value in
                    if mine == nil {
                        mine = slide?.takes(
                            from: value.startLocation, dx: value.translation.width, dy: value.translation.height) ?? false
                    }
                    if mine == true { slide?.onDrag(value.translation.width) }
                }
                .onEnded { value in
                    if mine == true { slide?.onDrop(value.translation.width) }
                    mine = nil
                }, including: slide == nil ? .subviews : .all)
        #endif
    }

    #if os(iOS)
    private func swiftUIDrag(_ content: Content) -> some View {
        let drag = DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .onChanged { value in
                if mine == nil {
                    let dx = value.translation.width
                    let dy = value.translation.height
                    mode.sliding = slide?.takes(from: value.startLocation, dx: dx, dy: dy) ?? false
                    mine = mode.sliding || claims(dx, dy)
                }
                guard mine == true else { return }
                if mode.sliding { slide?.onDrag(value.translation.width) } else { onDrag(value.translation.width) }
            }
            .onEnded { value in
                if mine == true {
                    if mode.sliding {
                        slide?.onDrop(value.translation.width)
                    } else {
                        onDrop(value.translation.width, value.velocity.width)
                    }
                }
                mine = nil
                mode.sliding = false
            }
        return content
            .onTapGesture(perform: onTap)
            .gesture(drag, including: ListGestureMode.current == .both ? .subviews : .all)
            .simultaneousGesture(drag, including: ListGestureMode.current == .both ? .all : .subviews)
    }
    #endif
}

/// A sideways drag on a view that sits in scrolling pages, with nothing
/// else: an entity row whose level is set by dragging along it. Built on
/// the same recognizers as a list row's swipe, so a drag up or down still
/// scrolls the page. On the Mac it is a press-and-drag with the pointer.
public struct SidewaysDrag: ViewModifier {
    let enabled: Bool
    /// The drag's sideways travel so far.
    let onDrag: (CGFloat) -> Void
    /// The drag ended at this travel.
    let onDrop: (CGFloat) -> Void

    #if os(iOS)
    @State private var mine: Bool?
    #endif

    private func claims(_ dx: CGFloat, _ dy: CGFloat) -> Bool {
        enabled && abs(dx) > abs(dy) * 1.5
    }

    public init(enabled: Bool, onDrag: @escaping (CGFloat) -> Void, onDrop: @escaping (CGFloat) -> Void) {
        self.enabled = enabled
        self.onDrag = onDrag
        self.onDrop = onDrop
    }

    public func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 18.0, *), ListGestureMode.current == .pan {
            content.gesture(RowPanGesture(claims: claims, onDrag: onDrag, onDrop: { travel, _ in onDrop(travel) }))
        } else {
            content.gesture(
                DragGesture(minimumDistance: 12)
                    .onChanged { value in
                        if mine == nil { mine = claims(value.translation.width, value.translation.height) }
                        if mine == true { onDrag(value.translation.width) }
                    }
                    .onEnded { value in
                        if mine == true { onDrop(value.translation.width) }
                        mine = nil
                    })
        }
        #else
        content.gesture(
            DragGesture(minimumDistance: 4)
                .onChanged { value in if enabled { onDrag(value.translation.width) } }
                .onEnded { value in if enabled { onDrop(value.translation.width) } })
        #endif
    }
}

/// A tap and a hold on a view that sits in scrolling pages, taking no drag
/// at all: a device tile or pill. On a touch screen a drag that starts on
/// it scrolls the page as if it were not there, which a press tracked with
/// a DragGesture (PressAction) would stop. The Mac has no such conflict and
/// keeps PressAction.
public struct TapOrHold: ViewModifier {
    let enabled: Bool
    let onTap: () -> Void
    /// Nil: holding does nothing.
    let onHold: (() -> Void)?
    /// Lit for a moment after a tap, as a press would light it.
    @Binding var pressed: Bool

    /// When a hold last fired or was let go: the tap that the same touch
    /// may still deliver is dropped.
    @State private var heldAt: Date?

    public init(enabled: Bool, onTap: @escaping () -> Void, onHold: (() -> Void)?, pressed: Binding<Bool>) {
        self.enabled = enabled
        self.onTap = onTap
        self.onHold = onHold
        self._pressed = pressed
    }

    public func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 18.0, *) {
            tappable(content)
                .gesture(RowHoldGesture(onHold: hold, onRelease: { heldAt = Date() }))
        } else if onHold != nil {
            tappable(content)
                .onLongPressGesture(minimumDuration: ListGestureMode.holdSeconds, perform: hold)
        } else {
            tappable(content)
        }
        #else
        content.modifier(PressAction(pressed: $pressed, enabled: enabled, onLongPress: onHold, action: onTap))
        #endif
    }

    #if os(iOS)
    private func tappable(_ content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .onTapGesture {
                guard enabled else { return }
                if let heldAt, Date().timeIntervalSince(heldAt) < 0.5 { return }
                pressed = true
                onTap()
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 120_000_000)
                    pressed = false
                }
            }
    }

    private func hold() {
        guard enabled, let onHold else { return }
        heldAt = Date()
        Haptics.thump()
        onHold()
    }
    #endif
}

#if os(iOS)
/// A pan that belongs to the row: it begins only when the row claims the
/// drag, and scroll views wait for its answer.
@available(iOS 18.0, *)
public struct RowPanGesture: UIGestureRecognizerRepresentable {
    let claims: (CGFloat, CGFloat) -> Bool
    /// A second say on a drag the row claims, with the recognizer to ask
    /// where the touch is.
    var allows: (UIPanGestureRecognizer) -> Bool = { _ in true }
    let onDrag: (CGFloat) -> Void
    let onDrop: (CGFloat, CGFloat) -> Void
    /// The drag was taken away (a sheet came up, the app left). Nil: it
    /// is dropped where it is.
    var onCancel: (() -> Void)?

    public func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator(claims: claims, allows: allows)
    }

    public func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    public func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        context.coordinator.claims = claims
        context.coordinator.allows = allows
    }

    public func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let travel = recognizer.translation(in: recognizer.view).x
        switch recognizer.state {
        case .began, .changed:
            onDrag(travel)
        case .ended:
            onDrop(travel, recognizer.velocity(in: recognizer.view).x)
        case .cancelled, .failed:
            // Taken away (a sheet came up, the app left): settle where it is.
            if let onCancel { onCancel() } else { onDrop(travel, 0) }
        default:
            break
        }
    }

    public final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var claims: (CGFloat, CGFloat) -> Bool
        var allows: (UIPanGestureRecognizer) -> Bool

        init(claims: @escaping (CGFloat, CGFloat) -> Bool, allows: @escaping (UIPanGestureRecognizer) -> Bool) {
            self.claims = claims
            self.allows = allows
        }

        public func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            // The travel so far is a few points; the velocity says the
            // same thing with less noise.
            let speed = pan.velocity(in: pan.view)
            return claims(speed.x, speed.y) && allows(pan)
        }

        /// Every scroll view's pan waits until this one has begun or
        /// declined, so a drag is the row's or the scroll view's, never
        /// both, and which one does not depend on who noticed first.
        public func gestureRecognizer(
            _ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer
        ) -> Bool {
            other is UIPanGestureRecognizer && other.view is UIScrollView
        }
    }

    public init(
        claims: @escaping (CGFloat, CGFloat) -> Bool,
        allows: @escaping (UIPanGestureRecognizer) -> Bool = { _ in true },
        onDrag: @escaping (CGFloat) -> Void, onDrop: @escaping (CGFloat, CGFloat) -> Void,
        onCancel: (() -> Void)? = nil
    ) {
        self.claims = claims
        self.allows = allows
        self.onDrag = onDrag
        self.onDrop = onDrop
        self.onCancel = onCancel
    }
}

/// Holding a row still. UIKit's own recognizer: it leaves scrolling alone.
@available(iOS 18.0, *)
private struct RowHoldGesture: UIGestureRecognizerRepresentable {
    let onHold: () -> Void
    /// The finger left after a hold.
    var onRelease: () -> Void = {}

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let hold = UILongPressGestureRecognizer()
        hold.minimumPressDuration = ListGestureMode.holdSeconds
        return hold
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began: onHold()
        case .ended, .cancelled: onRelease()
        default: break
        }
    }
}
#endif

#if os(macOS)
/// Two fingers sideways on a trackpad, over a row: the row's swipe. One
/// per list, watching scroll events while the list is on screen. A scroll
/// the row under the pointer does not claim is passed on untouched, so the
/// page still scrolls and the pager still turns.
@MainActor
public final class ListTrackpad {
    /// The row under the pointer.
    public var hovered: String? {
        didSet {
            guard hovered != nil, hovered != oldValue else { return }
            let number = NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0)
            hoveredWindow = NSApp.window(withWindowNumber: number)
        }
    }
    public var claims: (String, CGFloat, CGFloat) -> Bool = { _, _, _ in false }
    public var onChanged: (String, CGFloat) -> Void = { _, _ in }
    public var onEnded: (String, CGFloat) -> Void = { _, _ in }
    /// The secondary button (or a click with Control) on the row under the
    /// pointer; false leaves the click to whatever else wants it.
    public var onSecondary: (String) -> Bool = { _ in false }
    private var clickMonitor: Any?
    /// The window the hovered row is in: a click in another one (a sheet
    /// over it) is not the row's.
    private weak var hoveredWindow: NSWindow?

    /// Set on a watcher for something around lists (the conversation): a
    /// swipe that a row of another watcher claims is left to that row.
    public var yields = false

    public init() {}
    /// Every watcher installed, for `yields`.
    private static let installed = NSHashTable<ListTrackpad>.weakObjects()

    private var monitor: Any?
    /// The row the gesture under way belongs to.
    private var active: String?
    private var decided = false
    private var total: CGFloat = 0
    /// The travel before the gesture is decided (`yields` only).
    private var early = CGSize.zero
    /// The glide after a swipe that was the row's is dropped too. Shared:
    /// the view that took the swipe may be gone by the time it glides.
    private static var swallowGlide = false

    public func install() {
        guard monitor == nil else { return }
        Self.installed.add(self)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            // Sign: follow the fingers, whichever way the user has
            // scrolling set.
            let sign: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
            let scroll = Scroll(
                phase: event.phase, glide: event.momentumPhase,
                dx: event.scrollingDeltaX * sign, dy: event.scrollingDeltaY * sign)
            let taken = MainActor.assumeIsolated { self?.take(scroll) ?? false }
            return taken ? nil : event
        }
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .leftMouseDown]) { [weak self] event in
            guard event.type == .rightMouseDown || event.modifierFlags.contains(.control) else { return event }
            let number = event.windowNumber
            let taken = MainActor.assumeIsolated { () -> Bool in
                guard let self, let hovered = self.hovered, self.hoveredWindow?.windowNumber == number else { return false }
                return self.onSecondary(hovered)
            }
            return taken ? nil : event
        }
    }

    /// What is read from one scroll event.
    private struct Scroll: Sendable {
        var phase: NSEvent.Phase
        var glide: NSEvent.Phase
        var dx: CGFloat
        var dy: CGFloat
    }

    public func remove() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        clickMonitor = nil
        monitor = nil
        active = nil
        Self.installed.remove(self)
    }

    /// Whether the row under the pointer here claims a swipe starting out
    /// by (dx, dy).
    private func wouldClaim(_ dx: CGFloat, _ dy: CGFloat) -> Bool {
        hovered.map { claims($0, dx, dy) } ?? false
    }

    /// Whether the event was the row's, and so goes no further.
    private func take(_ event: Scroll) -> Bool {
        // The glide after the fingers lift.
        if !event.glide.isEmpty {
            // Asked of every watcher for the same event: the flag is put
            // down when the next gesture begins, not here.
            return Self.swallowGlide
        }
        // A wheel that clicks has no phases: never a swipe.
        guard !event.phase.isEmpty else { return false }
        if event.phase.contains(.began) || event.phase.contains(.mayBegin) {
            active = nil
            decided = false
            total = 0
            early = .zero
            Self.swallowGlide = false
        }
        if !decided, event.dx != 0 || event.dy != 0 {
            early.width += event.dx
            early.height += event.dy
            // A row decides on the first movement. What is around rows
            // (the conversation) waits for a few points of travel, so a
            // scroll up or down that starts a hair sideways stays a scroll.
            if !yields || abs(early.width) + abs(early.height) >= 5 {
                decided = true
                let others = yields && Self.installed.allObjects.contains {
                    $0 !== self && !$0.yields && $0.wouldClaim(early.width, early.height)
                }
                if !others, let hovered, claims(hovered, early.width, early.height) {
                    active = hovered
                    total = early.width - event.dx
                }
            }
        }
        guard let active else { return false }
        total += event.dx
        if event.phase.contains(.ended) || event.phase.contains(.cancelled) {
            onEnded(active, total)
            self.active = nil
            Self.swallowGlide = true
        } else {
            onChanged(active, total)
        }
        return true
    }
}
#endif
