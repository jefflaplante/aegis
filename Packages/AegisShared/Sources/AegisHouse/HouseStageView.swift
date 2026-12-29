#if canImport(RealityKit) && canImport(Metal) && !os(watchOS) && !os(visionOS) && !os(tvOS)
import Metal
import QuartzCore
import SwiftUI
import simd
#if os(macOS)
import AppKit
public typealias HousePlatformView = NSView
#else
import UIKit
public typealias HousePlatformView = UIView
#endif

/// What a hand does to the house.
@available(macOS 15, iOS 18, *)
@MainActor
public struct HouseHands {
    public var tap: (SIMD2<Float>, SIMD2<Float>) -> Void
    /// A drag began here: true to take it (a device being moved), and then
    /// where it goes; nil at the end when it was let go, with `false`.
    public var grab: (SIMD2<Float>, SIMD2<Float>) -> Bool
    public var carry: (SIMD2<Float>, SIMD2<Float>, _ ended: Bool) -> Void
    public init(
        tap: @escaping (SIMD2<Float>, SIMD2<Float>) -> Void, grab: @escaping (SIMD2<Float>, SIMD2<Float>) -> Bool = { _, _ in false },
        carry: @escaping (SIMD2<Float>, SIMD2<Float>, Bool) -> Void = { _, _, _ in }
    ) {
        (self.tap, self.grab, self.carry) = (tap, grab, carry)
    }
}

/// The stage on screen. Runs only while something moves.
@available(macOS 15, iOS 18, *)
public struct HouseStageView {
    let stage: HouseStage
    let show: HouseShow
    /// False: hidden, scrolled away or in the background. Nothing is drawn.
    let running: Bool
    let framesPerSecond: Int
    /// Radians a second around the house by itself.
    let idle: Float
    /// nil: a picture; touches go to what is behind.
    let hands: HouseHands?

    public init(stage: HouseStage, show: HouseShow, running: Bool, framesPerSecond: Int, idle: Float = 0, hands: HouseHands? = nil) {
        self.stage = stage
        self.show = show
        self.running = running
        self.framesPerSecond = framesPerSecond
        self.idle = idle
        self.hands = hands
    }

    @MainActor private func update(_ view: HouseLayerView) {
        view.hands = hands
        view.idle = idle
        stage.turns = idle != 0
        view.rate = framesPerSecond
        if running { stage.apply(show) }
        view.running = running
        view.wake()
    }
}

@available(macOS 15, iOS 18, *)
extension HouseStageView: HouseRepresentable {
    #if os(macOS)
    public func makeNSView(context: Context) -> HouseLayerView { HouseLayerView(stage) }
    public func updateNSView(_ view: HouseLayerView, context: Context) { update(view) }
    public static func dismantleNSView(_ view: HouseLayerView, coordinator: ()) { view.end() }
    #else
    public func makeUIView(context: Context) -> HouseLayerView { HouseLayerView(stage) }
    public func updateUIView(_ view: HouseLayerView, context: Context) { update(view) }
    public static func dismantleUIView(_ view: HouseLayerView, coordinator: ()) { view.end() }
    #endif
}

#if os(macOS)
public typealias HouseRepresentable = NSViewRepresentable
#else
public typealias HouseRepresentable = UIViewRepresentable
#endif

/// Frames drawn and what they cost, for measuring.
@MainActor
public enum HouseMeter {
    public private(set) static var frames = 0
    public private(set) static var seconds = 0.0
    public private(set) static var worst = 0.0
    static func note(_ s: Double) {
        frames += 1
        seconds += s
        worst = max(worst, s)
    }
    public static func reset() { (frames, seconds, worst) = (0, 0, 0) }
}

@available(macOS 15, iOS 18, *)
public final class HouseLayerView: HousePlatformView {
    private let stage: HouseStage
    private let metal = CAMetalLayer()
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var busy = 0
    var hands: HouseHands?
    var running = false
    var idle: Float = 0
    var rate = 30 {
        didSet { if rate != oldValue { applyRate() } }
    }
    private var held = false
    private var keys: Set<String> = []

    init(_ stage: HouseStage) {
        self.stage = stage
        super.init(frame: .zero)
        stage.wake = { [weak self] in self?.wake() }
        metal.device = MTLCreateSystemDefaultDevice()
        metal.pixelFormat = .bgra8Unorm_srgb
        metal.isOpaque = true
        metal.maximumDrawableCount = 3
        metal.backgroundColor = CGColor(srgbRed: 4 / 255, green: 7 / 255, blue: 12 / 255, alpha: 1)
        #if os(macOS)
        wantsLayer = true
        layer?.addSublayer(metal)
        #else
        layer.addSublayer(metal)
        addHands()
        #endif
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not from a nib") }

    private final class Target: NSObject {
        weak var view: HouseLayerView?
        init(_ view: HouseLayerView) { self.view = view }
        @MainActor @objc func tick(_ link: CADisplayLink) {
            if let view { view.tick(link) } else { link.invalidate() }
        }
    }

    private func start() {
        guard link == nil, window != nil else { return }
        #if os(macOS)
        let link = displayLink(target: Target(self), selector: #selector(Target.tick(_:)))
        #else
        let link = CADisplayLink(target: Target(self), selector: #selector(Target.tick(_:)))
        #endif
        link.isPaused = true
        link.add(to: .main, forMode: .common)
        self.link = link
        applyRate()
    }

    private func applyRate() {
        let r = Float(rate)
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: min(15, r), maximum: r, preferred: r)
    }

    func end() {
        link?.invalidate()
        link = nil
    }

    /// Something may have changed: draw until nothing moves.
    func wake() {
        start()
        guard let link else { return }
        if running, link.isPaused {
            last = 0
            link.isPaused = false
        } else if !running {
            link.isPaused = true
        }
    }

    private func tick(_ link: CADisplayLink) {
        let began = CACurrentMediaTime()
        let dt = last == 0 ? 1 / Double(max(1, rate)) : min(0.1, link.timestamp - last)
        last = link.timestamp
        guard running, window != nil, bounds.width > 1, bounds.height > 1 else {
            link.isPaused = true
            return
        }
        var moving = stage.step(Float(dt))
        if idle != 0, !stage.camera.isWalking {
            stage.camera.turn(idle * Float(dt))
            stage.touch()
            moving = true
        }
        if !keys.isEmpty { moving = true }
        if stage.needsFrame {
            guard busy < 2, let drawable = metal.nextDrawable() else { return }
            busy += 1
            let held = Drawable(value: drawable)
            do {
                try stage.draw(
                    into: drawable.texture, points: SIMD2(Float(bounds.width), Float(bounds.height)), dt: Float(dt),
                    scheduled: { held.value.present() },
                    done: { [weak self] in Task { @MainActor in self?.busy -= 1 } })
            } catch {
                busy -= 1
            }
            HouseMeter.note(CACurrentMediaTime() - began)
        }
        if !moving, !stage.needsFrame { link.isPaused = true }
    }

    private struct Drawable: @unchecked Sendable { let value: CAMetalDrawable }

    private func fit(_ scale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metal.frame = bounds
        metal.contentsScale = scale
        let size = CGSize(width: max(1, bounds.width * scale), height: max(1, bounds.height * scale))
        if metal.drawableSize != size {
            metal.drawableSize = size
            stage.reshape(Float(bounds.width / max(1, bounds.height)))
            stage.touch()
        }
        CATransaction.commit()
        wake()
    }

    private var size: SIMD2<Float> { SIMD2(Float(bounds.width), Float(bounds.height)) }

    private func drag(by d: SIMD2<Float>) {
        stage.fitted = nil
        if stage.camera.isWalking { stage.camera.look(by: d) } else { stage.camera.orbit(by: d) }
        stage.touch()
        wake()
    }

    private func pan(by d: SIMD2<Float>) {
        guard !stage.camera.isWalking else { return drag(by: d) }
        stage.fitted = nil
        stage.camera.pan(by: d, height: size.y)
        stage.touch()
        wake()
    }

    private func zoom(by k: Float) {
        guard !stage.camera.isWalking else { return }
        stage.fitted = nil
        stage.camera.zoom(by: k)
        stage.touch()
        wake()
    }

    #if os(macOS)
    // MARK: Mouse and keys

    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { hands != nil }
    public override func hitTest(_ point: NSPoint) -> NSView? { hands == nil ? nil : super.hitTest(point) }
    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    public override func layout() {
        super.layout()
        fit(window?.backingScaleFactor ?? 2)
    }
    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        fit(window?.backingScaleFactor ?? 2)
    }
    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        end()
        if window != nil {
            stage.touch()
            wake()
            if hands != nil { window?.makeFirstResponder(self) }
        }
    }

    private var pressed: SIMD2<Float>?
    private var travelled: Float = 0
    private func point(_ e: NSEvent) -> SIMD2<Float> {
        let p = convert(e.locationInWindow, from: nil)
        return SIMD2(Float(p.x), Float(p.y))
    }

    public override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        pressed = point(event)
        travelled = 0
        held = hands?.grab(pressed!, size) ?? false
    }
    public override func mouseDragged(with event: NSEvent) {
        let d = SIMD2(Float(event.deltaX), Float(event.deltaY))
        travelled += simd_length(d)
        if held {
            if travelled > 3 { hands?.carry(point(event), size, false) }
        } else if event.modifierFlags.contains(.shift) || event.modifierFlags.contains(.option) {
            pan(by: d)
        } else {
            drag(by: d)
        }
        wake()
    }
    public override func mouseUp(with event: NSEvent) {
        let at = point(event)
        if held, travelled > 3 { hands?.carry(at, size, true) } else if travelled <= 4 { hands?.tap(at, size) }
        held = false
        pressed = nil
        wake()
    }
    public override func rightMouseDragged(with event: NSEvent) { pan(by: SIMD2(Float(event.deltaX), Float(event.deltaY))) }
    public override func scrollWheel(with event: NSEvent) {
        if event.hasPreciseScrollingDeltas, !event.modifierFlags.contains(.command) {
            pan(by: SIMD2(Float(event.scrollingDeltaX), Float(event.scrollingDeltaY)))
        } else {
            zoom(by: exp(Float(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 0.006 : 0.06)))
        }
    }
    public override func magnify(with event: NSEvent) { zoom(by: 1 + Float(event.magnification)) }

    public override func keyDown(with event: NSEvent) {
        guard stage.camera.isWalking, let key = Self.walk(event) else { return super.keyDown(with: event) }
        keys.insert(key)
        step(event)
    }
    public override func keyUp(with event: NSEvent) {
        guard let key = Self.walk(event) else { return super.keyUp(with: event) }
        keys.remove(key)
        step(event)
    }
    public override func flagsChanged(with event: NSEvent) { stage.camera.hurry = event.modifierFlags.contains(.shift) }
    public override func resignFirstResponder() -> Bool {
        if !keys.isEmpty {
            keys = []
            stage.camera.push = .zero
        }
        return super.resignFirstResponder()
    }
    private static func walk(_ e: NSEvent) -> String? {
        guard e.modifierFlags.isDisjoint(with: [.command, .control]) else { return nil }
        switch e.keyCode {
        case 13, 126: return "w"
        case 0, 123: return "a"
        case 1, 125: return "s"
        case 2, 124: return "d"
        default: return nil
        }
    }
    private func step(_ e: NSEvent) {
        let x: Float = (keys.contains("d") ? 1 : 0) - (keys.contains("a") ? 1 : 0)
        let y: Float = (keys.contains("w") ? 1 : 0) - (keys.contains("s") ? 1 : 0)
        stage.camera.push = SIMD2(x, y)
        wake()
    }
    #else
    // MARK: Fingers

    public override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { hands == nil ? nil : super.hitTest(point, with: event) }
    public override func layoutSubviews() {
        super.layoutSubviews()
        fit(window?.screen.scale ?? traitCollection.displayScale)
    }
    public override func didMoveToWindow() {
        super.didMoveToWindow()
        end()
        if window != nil {
            stage.touch()
            wake()
        }
    }

    private func addHands() {
        let one = UIPanGestureRecognizer(target: self, action: #selector(slide(_:)))
        one.maximumNumberOfTouches = 1
        let two = UIPanGestureRecognizer(target: self, action: #selector(shift(_:)))
        two.minimumNumberOfTouches = 2
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinch(_:)))
        two.delegate = both
        pinch.delegate = both
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        [one, two, pinch, tap].forEach(addGestureRecognizer)
    }
    private let both = Both()
    private final class Both: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ a: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith b: UIGestureRecognizer) -> Bool {
            a.view === b.view && !(a is UITapGestureRecognizer) && !(b is UITapGestureRecognizer)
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
    @objc private func slide(_ g: UIPanGestureRecognizer) {
        let at = point(g)
        switch g.state {
        case .began:
            let t = g.translation(in: self)
            held = hands?.grab(at - SIMD2(Float(t.x), Float(t.y)), size) ?? false
            if held { hands?.carry(at, size, false) }
        case .changed: if held { hands?.carry(at, size, false) } else { drag(by: moved(g)) }
        default:
            if held { hands?.carry(at, size, true) }
            held = false
        }
        wake()
    }
    @objc private func shift(_ g: UIPanGestureRecognizer) { pan(by: moved(g)) }
    @objc private func pinch(_ g: UIPinchGestureRecognizer) {
        zoom(by: Float(g.scale))
        g.scale = 1
    }
    @objc private func tapped(_ g: UITapGestureRecognizer) {
        hands?.tap(point(g), size)
        wake()
    }
    #endif
}
#endif
