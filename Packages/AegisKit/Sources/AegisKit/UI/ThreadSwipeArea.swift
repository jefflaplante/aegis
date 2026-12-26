import AegisCore
import AegisScene
import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// The conversation, swiped sideways to the thread beside it: a finger on
/// a touch screen, two fingers on a trackpad. The conversation follows the
/// drag and the name of the thread it is heading for shows in the room it
/// leaves; letting go far enough shows that thread, by the same path as a
/// tap on its chip. Only the thread on screen is ever built.
///
/// What keeps its own drags: the conversation's scrolling up and down, a
/// list row's swipe, anything that scrolls sideways inside a message (a
/// code block, a table), controls that follow a drag from its first touch,
/// and the edges of the screen, which are the system's.
///
/// A modifier, so that the drag redraws only the offset: the conversation
/// under it is not evaluated again while it moves.
struct ThreadSwipeArea: ViewModifier {
    /// The names of the threads before and after this one; nil at an end.
    /// Both nil: nothing here responds.
    let previous: String?
    let next: String?
    /// A swipe settled: show the next thread (true) or the one before.
    let onSettle: (Bool) -> Void
    /// This thread, brought by a swipe, is on screen: it slides in once.
    let onEntered: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The drag's sideways travel; negative heads for the next thread.
    @State private var travel: CGFloat = 0
    @State private var width: CGFloat = 0
    /// How far this thread still has to slide in after a swipe brought it.
    @State private var entering: CGFloat
    #if os(iOS)
    /// Whether the SwiftUI drag under way is a swipe (nil: not decided).
    @State private var mine: Bool?
    #elseif os(macOS)
    @State private var trackpad = ListTrackpad()
    /// Where the conversation is in its window, for the pointer.
    @State private var probe = PointerProbe.Box()
    #endif

    /// `entered`: this thread was brought by a swipe, forwards (true) or
    /// backwards; it slides in from that side.
    init(
        previous: String?, next: String?, entered: Bool?,
        onSettle: @escaping (Bool) -> Void, onEntered: @escaping () -> Void = {}
    ) {
        self.previous = previous
        self.next = next
        self.onSettle = onSettle
        self.onEntered = onEntered
        _entering = State(initialValue: entered.map { $0 ? Self.entryTravel : -Self.entryTravel } ?? 0)
    }

    private static let entryTravel: CGFloat = 72
    private var enabled: Bool { previous != nil || next != nil }

    /// Where the conversation is drawn for the drag so far.
    private var shown: CGFloat {
        CGFloat(ThreadSwipe.shown(
            travel: Double(travel), width: Double(width), hasPrevious: previous != nil, hasNext: next != nil))
    }

    func body(content: Content) -> some View {
        let moved = reduceMotion ? 0 : shown + entering
        return gestures(
            content
                .offset(x: moved)
                .opacity(entering == 0 || reduceMotion ? 1 : 0.4)
                .overlay(alignment: travel < 0 ? .trailing : .leading) { heading }
                .clipped()
                .contentShape(Rectangle())
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { Measure.set(&width, to: $0, site: "thread swipe width") }
                .onAppear {
                    guard entering != 0 else { return }
                    onEntered()
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) { entering = 0 }
                })
    }

    /// The thread the drag is heading for, named in the room the
    /// conversation has left; lit once letting go would show it.
    @ViewBuilder
    private var heading: some View {
        if travel != 0, let name = travel < 0 ? next : previous {
            let far = ThreadSwipe.direction(travel: Double(travel), velocity: 0, width: Double(width)) != nil
            let room = reduceMotion ? CGFloat(ThreadSwipe.threshold(width: Double(width))) : abs(shown)
            HUDLabel(text: travel < 0 ? "\(name) \u{203A}" : "\u{2039} \(name)", color: far ? Theme.accent : Theme.dim)
                .fixedSize()
                .padding(.horizontal, 10)
                .frame(width: room, alignment: travel < 0 ? .leading : .trailing)
                .clipped()
                .opacity(reduceMotion ? min(1, Double(abs(travel)) / max(1, Double(room))) : 1)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func claims(_ dx: CGFloat, _ dy: CGFloat) -> Bool {
        enabled && ThreadSwipe.claims(dx: Double(dx), dy: Double(dy))
    }

    private func dragged(_ total: CGFloat) {
        if travel == 0 { PagerLog.note("thread swipe: began, width \(Int(width))") }
        travel = total
    }

    /// The drag was taken away by the system: nothing changes.
    private func cancelled() {
        PagerLog.note("thread swipe: cancelled at \(Int(travel))")
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { travel = 0 }
    }

    private func dropped(_ total: CGFloat, velocity: CGFloat) {
        let forward = ThreadSwipe.direction(travel: Double(total), velocity: Double(velocity), width: Double(width))
        PagerLog.note("thread swipe: dropped at \(Int(total)), v \(Int(velocity)), width \(Int(width)), forward \(String(describing: forward)), next \(next ?? "-"), previous \(previous ?? "-")")
        if let forward, (forward ? next : previous) != nil {
            // The thread that comes slides in from where this one went.
            travel = 0
            onSettle(forward)
        } else {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { travel = 0 }
        }
    }

    @ViewBuilder
    private func gestures(_ view: some View) -> some View {
        #if os(iOS)
        if #available(iOS 18.0, *) {
            view.gesture(
                RowPanGesture(
                    claims: claims,
                    allows: { pan in
                        SidewaysScroll.free(at: pan.location(in: nil), in: pan.view?.window)
                    },
                    onDrag: dragged, onDrop: dropped, onCancel: cancelled))
        } else {
            // Recognized along with the scrolling, which a drag that is
            // not a swipe is left to.
            view.simultaneousGesture(
                DragGesture(minimumDistance: 12, coordinateSpace: .global)
                    .onChanged { value in
                        if mine == nil {
                            mine = claims(value.translation.width, value.translation.height)
                                && SidewaysScroll.free(at: value.startLocation, in: SidewaysScroll.keyWindow)
                        }
                        if mine == true { dragged(value.translation.width) }
                    }
                    .onEnded { value in
                        if mine == true { dropped(value.translation.width, velocity: value.velocity.width) }
                        mine = nil
                    },
                isEnabled: enabled)
        }
        #elseif os(macOS)
        view
            .background(PointerProbe(box: probe))
            .onAppear { bindTrackpad() }
            .onChange(of: [previous, next]) { bindTrackpad() }
            .onDisappear { trackpad.remove() }
        #else
        view
        #endif
    }

    #if os(macOS)
    private static let area = "conversation"

    /// Two fingers sideways on a trackpad over the conversation. A list
    /// row under the pointer that takes the swipe keeps it, and so does
    /// anything under the pointer that scrolls sideways. Where the pointer
    /// is is asked when the swipe starts, not followed: a thread that has
    /// just come under a pointer that did not move is swiped like any.
    private func bindTrackpad() {
        guard enabled else { return trackpad.remove() }
        trackpad.yields = true
        trackpad.hovered = Self.area
        trackpad.claims = { [probe] _, dx, dy in
            claims(dx, dy) && probe.underPointer() && SidewaysScroll.freeUnderPointer()
        }
        trackpad.onChanged = { _, total in dragged(total) }
        trackpad.onEnded = { _, total in dropped(total, velocity: 0) }
        trackpad.install()
    }
    #endif
}

/// Whether a sideways drag at a point belongs to something there that
/// scrolls sideways itself, or to the system.
@MainActor
enum SidewaysScroll {
    #if os(iOS)
    /// How near a side of the screen a drag is the system's (going back,
    /// the app switcher on an iPad).
    private static let edge: CGFloat = 24

    static var keyWindow: UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
    }

    /// False at an edge of the screen and over a scroll view with more to
    /// show sideways. `point` is in the window's coordinates.
    static func free(at point: CGPoint, in window: UIWindow?) -> Bool {
        guard let window else { return true }
        if point.x < edge || point.x > window.bounds.width - edge { return false }
        let free = !scrollsSideways(under: point, in: window)
        if !free { PagerLog.note("thread swipe: left to a sideways scroll under \(Int(point.x)),\(Int(point.y))") }
        return free
    }

    /// Whether the view the touch lands on, or one it sits in, scrolls
    /// sideways. Only what the touch is on: a view merely under the point
    /// but covered (the home pages behind the conversation) is no
    /// reason, or no swipe would ever start there.
    private static func scrollsSideways(under point: CGPoint, in window: UIWindow) -> Bool {
        var view = window.hitTest(point, with: nil)
        while let current = view {
            // One that scrolls up and down as well is a page, not a strip:
            // the conversation itself, should a row ever be too wide for it.
            if let scroll = current as? UIScrollView, scroll.isScrollEnabled,
               scroll.contentSize.width > scroll.bounds.width + 1,
               scroll.contentSize.height <= scroll.bounds.height + 1 {
                return true
            }
            view = current.superview
        }
        return false
    }
    #elseif os(macOS)
    /// False when the pointer is over a scroll view with more to show
    /// sideways. Asked while a scroll event is being handled.
    static func freeUnderPointer() -> Bool {
        guard let event = NSApp.currentEvent, let content = event.window?.contentView else { return true }
        let point = content.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
        var view = content.hitTest(point)
        while let current = view {
            if let scroll = current as? NSScrollView, let document = scroll.documentView,
               document.frame.width > scroll.contentSize.width + 1,
               document.frame.height <= scroll.contentSize.height + 1 {
                return false
            }
            view = current.superview
        }
        return true
    }
    #endif
}

#if os(macOS)
/// An empty view behind the conversation that says whether the pointer is
/// over it, in its own window and with no sheet in front.
struct PointerProbe: NSViewRepresentable {
    @MainActor
    final class Box {
        weak var view: NSView?

        /// Asked while a scroll event is being handled.
        func underPointer() -> Bool {
            guard let view, let window = view.window, let event = NSApp.currentEvent,
                  event.window === window, window.attachedSheet == nil else { return false }
            return view.bounds.contains(view.convert(event.locationInWindow, from: nil))
        }
    }

    let box: Box

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        box.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        box.view = view
    }
}
#endif
