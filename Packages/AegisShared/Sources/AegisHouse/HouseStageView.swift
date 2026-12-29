#if canImport(RealityKit) && canImport(Metal) && !os(watchOS) && !os(visionOS) && !os(tvOS)
import Metal
import QuartzCore
import SwiftUI
import simd
#if os(macOS)
import AppKit
#else
import UIKit
#endif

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
public final class HouseLayerView: HouseTouchView {
    private let stage: HouseStage
    private let metal = CAMetalLayer()
    private var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var busy = 0
    var running = false
    var idle: Float = 0
    var rate = 30 {
        didSet { if rate != oldValue { applyRate() } }
    }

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
        #endif
    }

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
        if idle != 0 {
            stage.camera.turn(idle * Float(dt))
            stage.touch()
            moving = true
        }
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

    // MARK: Hands

    override func slid(by d: SIMD2<Float>) { move { $0.orbit(by: d) } }
    override func panned(by d: SIMD2<Float>) { move { $0.pan(by: d, height: size.y) } }
    override func zoomed(by k: Float, at p: SIMD2<Float>) { move { $0.zoom(by: k) } }
    override func touched() { wake() }

    private func move(_ change: (inout HouseCamera) -> Void) {
        stage.fitted = nil
        change(&stage.camera)
        stage.touch()
    }

    // MARK: The window

    #if os(macOS)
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
    #else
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
    #endif
}
#endif
