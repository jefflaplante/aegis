#if os(macOS) || os(iOS)
import SwiftUI
import simd
#if os(macOS)
import AppKit
public typealias HousePlatformView = NSView
public typealias HouseRepresentable = NSViewRepresentable
#else
import UIKit
public typealias HousePlatformView = UIView
public typealias HouseRepresentable = UIViewRepresentable
#endif

/// What a hand does to the house. Each gets the place and the view's size.
@MainActor
public struct HouseHands {
    public typealias Place = (SIMD2<Float>, SIMD2<Float>) -> Void
    public var tap: Place
    /// A finger rested here, or the right button was clicked.
    public var hold: Place
    /// A drag began here: true to take it (a device being moved), and then
    /// where it goes; `true` at the end.
    public var grab: (SIMD2<Float>, SIMD2<Float>) -> Bool
    public var carry: (SIMD2<Float>, SIMD2<Float>, _ ended: Bool) -> Void
    public init(
        tap: @escaping Place, hold: @escaping Place = { _, _ in }, grab: @escaping (SIMD2<Float>, SIMD2<Float>) -> Bool = { _, _ in false },
        carry: @escaping (SIMD2<Float>, SIMD2<Float>, Bool) -> Void = { _, _, _ in }
    ) {
        (self.tap, self.hold, self.grab, self.carry) = (tap, hold, grab, carry)
    }
}

/// Fingers, mouse and trackpad, the same for both drawings: a drag, a drag
/// with two fingers, a pinch or the wheel, a tap, a hold.
@MainActor
public class HouseTouchView: HousePlatformView {
    /// nil: a picture; touches go to what is behind.
    var hands: HouseHands?
    private var held = false

    /// One finger, or the mouse.
    func slid(by d: SIMD2<Float>) {}
    /// Two fingers, or the trackpad.
    func panned(by d: SIMD2<Float>) {}
    /// Above 1 comes closer; `at` stays where it is.
    func zoomed(by k: Float, at p: SIMD2<Float>) {}
    /// The fingers have left.
    func released() {}
    func touched() {}

    final var size: SIMD2<Float> { SIMD2(Float(bounds.width), Float(bounds.height)) }

    #if os(macOS)
    override init(frame: NSRect) { super.init(frame: frame) }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not from a nib") }

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { hands != nil }
    public override func hitTest(_ point: NSPoint) -> NSView? { hands == nil ? nil : super.hitTest(point) }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// The window is dragged by its bar, never by the house.
    public override var mouseDownCanMoveWindow: Bool { false }

    private var travelled: Float = 0, last = SIMD2<Float>()
    /// How far the pointer went since the last event.
    private func went(_ e: NSEvent) -> SIMD2<Float> {
        let p = point(e)
        defer { last = p }
        return p - last
    }
    private func point(_ e: NSEvent) -> SIMD2<Float> {
        let p = convert(e.locationInWindow, from: nil)
        return SIMD2(Float(p.x), Float(p.y))
    }

    public override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        (travelled, last) = (0, point(event))
        held = hands?.grab(point(event), size) ?? false
    }
    public override func mouseDragged(with event: NSEvent) {
        let d = went(event)
        travelled += simd_length(d)
        if held {
            if travelled > 3 { hands?.carry(point(event), size, false) }
        } else if event.modifierFlags.contains(.shift) || event.modifierFlags.contains(.option) {
            panned(by: d)
        } else {
            slid(by: d)
        }
        touched()
    }
    public override func mouseUp(with event: NSEvent) {
        let at = point(event)
        if held, travelled > 3 {
            hands?.carry(at, size, true)
        } else if travelled <= 4 {
            if event.modifierFlags.contains(.control) { hands?.hold(at, size) } else { hands?.tap(at, size) }
        }
        held = false
        released()
        touched()
    }
    public override func rightMouseDown(with event: NSEvent) { (travelled, last) = (0, point(event)) }
    public override func rightMouseDragged(with event: NSEvent) {
        let d = went(event)
        travelled += simd_length(d)
        panned(by: d)
    }
    public override func rightMouseUp(with event: NSEvent) {
        if travelled <= 4 { hands?.hold(point(event), size) }
        released()
        touched()
    }
    public override func scrollWheel(with event: NSEvent) {
        if event.hasPreciseScrollingDeltas, !event.modifierFlags.contains(.command) {
            panned(by: SIMD2(Float(event.scrollingDeltaX), Float(event.scrollingDeltaY)))
        } else {
            zoomed(by: exp(Float(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 0.006 : 0.06)), at: point(event))
        }
        if event.phase == .ended || event.phase == [] { released() }
    }
    public override func magnify(with event: NSEvent) {
        zoomed(by: 1 + Float(event.magnification), at: point(event))
        if event.phase == .ended || event.phase == .cancelled { released() }
    }
    #else
    override init(frame: CGRect) {
        super.init(frame: frame)
        let one = UIPanGestureRecognizer(target: self, action: #selector(slide(_:)))
        one.maximumNumberOfTouches = 1
        let two = UIPanGestureRecognizer(target: self, action: #selector(shift(_:)))
        two.minimumNumberOfTouches = 2
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinch(_:)))
        two.delegate = both
        pinch.delegate = both
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        let rest = UILongPressGestureRecognizer(target: self, action: #selector(rested(_:)))
        rest.minimumPressDuration = 0.4
        [one, two, pinch, tap, rest].forEach(addGestureRecognizer)
    }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not from a nib") }

    public override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { hands == nil ? nil : super.hitTest(point, with: event) }

    private let both = Both()
    private final class Both: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ a: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith b: UIGestureRecognizer) -> Bool {
            func moves(_ g: UIGestureRecognizer) -> Bool { g is UIPanGestureRecognizer || g is UIPinchGestureRecognizer }
            return a.view === b.view && moves(a) && moves(b)
        }
    }
    private func point(_ g: UIGestureRecognizer) -> SIMD2<Float> {
        let p = g.location(in: self)
        return SIMD2(Float(p.x), Float(p.y))
    }
    private func moved(_ g: UIPanGestureRecognizer) -> SIMD2<Float> {
        let t = g.translation(in: self)
        g.setTranslation(.zero, in: self)
        return SIMD2(Float(t.x), Float(t.y))
    }
    private func ended(_ g: UIGestureRecognizer) -> Bool { [.ended, .cancelled, .failed].contains(g.state) }

    @objc private func slide(_ g: UIPanGestureRecognizer) {
        let at = point(g)
        switch g.state {
        case .began:
            let t = g.translation(in: self)
            held = hands?.grab(at - SIMD2(Float(t.x), Float(t.y)), size) ?? false
            if held { hands?.carry(at, size, false) }
        case .changed: if held { hands?.carry(at, size, false) } else { slid(by: moved(g)) }
        default:
            if held { hands?.carry(at, size, true) }
            held = false
            released()
        }
        touched()
    }
    @objc private func shift(_ g: UIPanGestureRecognizer) {
        panned(by: moved(g))
        if ended(g) { released() }
    }
    @objc private func pinch(_ g: UIPinchGestureRecognizer) {
        zoomed(by: Float(g.scale), at: point(g))
        g.scale = 1
        if ended(g) { released() }
    }
    @objc private func tapped(_ g: UITapGestureRecognizer) {
        hands?.tap(point(g), size)
        touched()
    }
    @objc private func rested(_ g: UILongPressGestureRecognizer) {
        guard g.state == .began else { return }
        hands?.hold(point(g), size)
        touched()
    }
    #endif
}

/// The hands alone, over a drawing that SwiftUI makes.
public struct HouseTouchArea: HouseRepresentable {
    let hands: HouseHands
    /// By how much the drawing goes along.
    let move: (SIMD2<Float>) -> Void
    /// How much larger, and what stays where it is.
    let zoom: (Float, SIMD2<Float>) -> Void
    let release: () -> Void

    public init(
        hands: HouseHands, move: @escaping (SIMD2<Float>) -> Void, zoom: @escaping (Float, SIMD2<Float>) -> Void, release: @escaping () -> Void
    ) {
        (self.hands, self.move, self.zoom, self.release) = (hands, move, zoom, release)
    }

    public final class Area: HouseTouchView {
        var area: HouseTouchArea?
        override func slid(by d: SIMD2<Float>) { area?.move(d) }
        override func panned(by d: SIMD2<Float>) { area?.move(d) }
        override func zoomed(by k: Float, at p: SIMD2<Float>) { if k > 0, k.isFinite { area?.zoom(k, p) } }
        override func released() { area?.release() }
    }

    @MainActor private func update(_ view: Area) { (view.hands, view.area) = (hands, self) }

    #if os(macOS)
    public func makeNSView(context: Context) -> Area { Area(frame: .zero) }
    public func updateNSView(_ view: Area, context: Context) { update(view) }
    #else
    public func makeUIView(context: Context) -> Area { Area(frame: .zero) }
    public func updateUIView(_ view: Area, context: Context) { update(view) }
    #endif
}
#endif
