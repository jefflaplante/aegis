import SwiftUI
#if canImport(Metal) && !os(watchOS)
import Metal
import QuartzCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif
#endif

/// Where a repetition is, for a slider beside the figure. Told of a few
/// times a second, so that only the slider is laid out again.
@MainActor
public final class FigureClock: ObservableObject {
    /// 0 to 1 through the repetition.
    @Published public internal(set) var position: Double = 0
    /// Set by hand, taken up at the next frame.
    var wanted: Double?

    public init() {}

    public func seek(_ position: Double) {
        self.position = position
        wanted = position
    }
}

/// How the figure is shown.
public struct FigurePlay: Equatable {
    /// The repetition runs. Else it stands still where it is.
    public var playing: Bool
    /// 1 is the speed it is done at.
    public var rate: Double
    /// A finger turns it. Up and down still scroll what is round it.
    public var turns: Bool

    public init(playing: Bool = true, rate: Double = 1, turns: Bool = false) {
        (self.playing, self.rate, self.turns) = (playing, rate, turns)
    }
}

/// The figure doing one exercise. Where there is no Metal it shows the
/// muscles on a standing body instead.
public struct FigureView: View {
    private let move: ExerciseGuide.Move
    private let play: FigurePlay
    private let clock: FigureClock?
    @State private var failed = false
    @Environment(\.scenePhase) private var phase

    public init(_ move: ExerciseGuide.Move, play: FigurePlay = FigurePlay(), clock: FigureClock? = nil) {
        self.move = move
        self.play = play
        self.clock = clock
    }

    public var body: some View {
        Group {
            #if canImport(Metal) && !os(watchOS)
            if failed {
                standing
            } else {
                // A system sheet or the lock screen: nobody is looking.
                FigureStage(move: move, play: play, clock: clock, awake: phase != .background) { failed = true }
            }
            #else
            standing
            #endif
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("A figure doing the \(move.name)")
        .accessibilityAddTraits(.isImage)
    }

    private var standing: some View { BodyView(FigureWork(move)) }

    public static let background = Color(red: 8 / 255, green: 14 / 255, blue: 23 / 255)
}

/// The standing body with its muscles lit.
public struct BodyView: View {
    private let work: FigureWork
    private let side: FigureSide.Name?
    private let height: CGFloat?
    private let isCloseUp: Bool
    @State private var made: (key: String, image: CGImage)?
    @Environment(\.displayScale) private var scale

    /// `side` nil: the one that shows more of the main muscles. `height`
    /// is how much of the drawing's height is shown, with those muscles in
    /// the middle; nil is the whole body.
    public init(_ work: FigureWork, side: FigureSide.Name? = nil, height: CGFloat? = nil) {
        (self.work, self.side, self.height, isCloseUp) = (work, side, height, false)
    }

    /// Only the main muscles and what is right round them, for a square.
    public init(closeUp work: FigureWork, side: FigureSide.Name? = nil) {
        (self.work, self.side, height, isCloseUp) = (work, side, nil, true)
    }

    public var body: some View {
        GeometryReader { space in
            let size = space.size
            let key = (isCloseUp ? "close|" : "") + "\(size.width)x\(size.height)@\(scale)|\(side?.rawValue ?? "")|\(height ?? 0)|\(work.main.sorted())|\(work.also.sorted())|\(Self.heats(work))"
            ZStack {
                if let image = made?.key == key ? made?.image : BodyImages.held(key) {
                    Image(decorative: image, scale: scale).resizable()
                }
            }
            .frame(width: size.width, height: size.height)
            .task(id: key) {
                guard made?.key != key, size.width >= 1, size.height >= 1 else { return }
                if let image = await BodyImages.image(key, work, side, height, isCloseUp, size, scale) { made = (key, image) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isImage)
    }

    private static func heats(_ work: FigureWork) -> String {
        (work.heat ?? [:]).sorted { $0.key < $1.key }.map { "\($0.value)" }.joined(separator: ",")
    }

    private var label: String {
        let side = self.side.map { $0 == .front ? "Front" : "Back" } ?? "Body"
        return "\(side), lit: \(ExerciseGuide.words(work.main.sorted()))"
    }
}

/// The drawings made so far. A list shows the same few again and again.
private enum BodyImages {
    private final class Held { let image: CGImage; init(_ image: CGImage) { self.image = image } }
    private nonisolated(unsafe) static let cache: NSCache<NSString, Held> = {
        let cache = NSCache<NSString, Held>()
        cache.totalCostLimit = 24 << 20
        return cache
    }()

    static func held(_ key: String) -> CGImage? { cache.object(forKey: key as NSString)?.image }

    static func image(
        _ key: String, _ work: FigureWork, _ name: FigureSide.Name?, _ height: CGFloat?, _ isCloseUp: Bool, _ size: CGSize,
        _ scale: CGFloat
    ) async -> CGImage? {
        if let image = held(key) { return image }
        return await Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard let guide = ExerciseGuide.shared else { return nil }
            let side = name.map { $0 == .front ? guide.front : guide.back } ?? guide.side(for: work)
            let window = isCloseUp ? side.closeUp(of: work) : height.map { side.window(for: work, height: $0) } ?? .whole
            guard let image = side.image(
                work, window: window, pixels: CGSize(width: size.width * scale, height: size.height * scale), scale: scale)
            else { return nil }
            cache.setObject(Held(image), forKey: key as NSString, cost: image.bytesPerRow * image.height)
            return image
        }.value
    }
}

#if canImport(Metal) && !os(watchOS)
#if os(macOS)
private typealias FigureRepresentable = NSViewRepresentable
class FigureHostView: NSView {}
#else
private typealias FigureRepresentable = UIViewRepresentable
class FigureHostView: UIView {}
#endif

private struct FigureStage: FigureRepresentable {
    let move: ExerciseGuide.Move
    let play: FigurePlay
    let clock: FigureClock?
    let awake: Bool
    let failed: () -> Void

    @MainActor private func update(_ view: FigureLayerView) {
        view.failed = failed
        view.clock = clock
        view.play = play
        view.awake = awake
        view.show(move)
        view.wake()
    }

    #if os(macOS)
    func makeNSView(context: Context) -> FigureLayerView { FigureLayerView() }
    func updateNSView(_ view: FigureLayerView, context: Context) { update(view) }
    static func dismantleNSView(_ view: FigureLayerView, coordinator: ()) { view.end() }
    #else
    func makeUIView(context: Context) -> FigureLayerView { FigureLayerView() }
    func updateUIView(_ view: FigureLayerView, context: Context) { update(view) }
    static func dismantleUIView(_ view: FigureLayerView, coordinator: ()) { view.end() }
    #endif
}

/// The figure on screen. It runs only while it is seen and something moves.
final class FigureLayerView: FigureHostView {
    private let metal = CAMetalLayer()
    private(set) var link: CADisplayLink?
    private var last: CFTimeInterval = 0
    private var told: CFTimeInterval = 0
    private var busy = 0
    private var dirty = true
    private var seen = true
    private var move: ExerciseGuide.Move?
    private(set) var scene: FigureScene?
    private var loading: Task<Void, Never>?
    var clock: FigureClock?
    var awake = true
    var failed: () -> Void = {}
    var play = FigurePlay() {
        didSet { if play != oldValue { dirty = true } }
    }

    /// Where a repetition that does not run stands: well into the work.
    static let pose = 0.3
    /// Looks a second while it is out of sight.
    static let looking: Float = 8

    init() {
        super.init(frame: .zero)
        metal.pixelFormat = FigureEngine.color
        metal.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metal.isOpaque = true
        metal.maximumDrawableCount = 3
        metal.backgroundColor = FigureScene.background
        #if os(macOS)
        wantsLayer = true
        layer?.addSublayer(metal)
        addGestureRecognizer(NSPanGestureRecognizer(target: self, action: #selector(dragged(_:))))
        #else
        layer.addSublayer(metal)
        isOpaque = true
        let pan = UIPanGestureRecognizer(target: self, action: #selector(dragged(_:)))
        pan.delegate = self
        pan.maximumNumberOfTouches = 1
        addGestureRecognizer(pan)
        #endif
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ move: ExerciseGuide.Move) {
        guard move != self.move else { return }
        self.move = move
        loading?.cancel()
        loading = Task { [weak self] in
            do {
                let engine = try await FigureEngine.shared.value
                let motion = try await Task.detached(priority: .userInitiated) { try engine.motion(move) }.value
                guard let self, !Task.isCancelled else { return }
                let scene = try FigureScene(engine, motion)
                scene.time = self.play.playing ? 0 : Self.pose * move.secs
                self.metal.device = engine.device
                self.scene = scene
                self.clock?.position = scene.time / move.secs
                self.dirty = true
                self.wake()
            } catch {
                if let self, !Task.isCancelled { self.failed() }
            }
        }
    }

    // MARK: Time

    private final class Target: NSObject {
        weak var view: FigureLayerView?
        init(_ view: FigureLayerView) { self.view = view }
        @MainActor @objc func tick(_ link: CADisplayLink) {
            if let view { view.tick(at: link.timestamp) } else { link.invalidate() }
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
    }

    func end() {
        link?.invalidate()
        link = nil
        loading?.cancel()
    }

    /// Something may have changed: run until nothing moves.
    func wake() {
        start()
        guard let link, link.isPaused, awake, scene != nil else { return }
        last = 0
        pace(link, seen: true)
        link.isPaused = false
    }

    /// Out of sight it only looks, a few times a second, whether it has
    /// been scrolled back: nothing tells a view of that.
    private func pace(_ link: CADisplayLink, seen: Bool) {
        self.seen = seen
        let rate: Float = !seen ? Self.looking : ProcessInfo.processInfo.isLowPowerModeEnabled ? 30 : 60
        link.preferredFrameRateRange = CAFrameRateRange(minimum: min(30, rate), maximum: rate, preferred: rate)
    }

    /// One turn of the link. The tests call it too: a Mac whose screen
    /// sleeps has no link that turns.
    func tick(at now: CFTimeInterval) {
        guard let link, !link.isPaused else { return }
        guard let scene, let move, awake, window != nil, bounds.width > 1, bounds.height > 1 else {
            link.isPaused = true
            return
        }
        let dt = last == 0 ? 0 : min(0.1, now - last)
        last = now
        // Scrolled out of sight: time stands still, nothing is drawn.
        let seen = isSeen
        if seen != self.seen { pace(link, seen: seen) }
        guard seen else { return }
        if let wanted = clock?.wanted {
            clock?.wanted = nil
            scene.time = min(max(wanted, 0), 0.9999) * move.secs
            dirty = true
        } else if play.playing {
            scene.time = (scene.time + dt * play.rate).truncatingRemainder(dividingBy: move.secs)
            dirty = true
            if let clock, now - told > 0.05 {
                told = now
                clock.position = scene.time / move.secs
            }
        }
        if dirty {
            guard busy < 2, let drawable = metal.nextDrawable() else { return }
            busy += 1
            let drawn = scene.draw(
                into: drawable.texture, points: SIMD2(Float(bounds.width), Float(bounds.height)), present: drawable,
                done: { [weak self] in Task { @MainActor in self?.busy -= 1 } })
            if drawn { dirty = false } else { busy -= 1 }
        }
        if !play.playing, !dirty { link.isPaused = true }
    }

    private var isSeen: Bool {
        #if os(macOS)
        // A view that does not clip has a visible part beyond its own edges.
        return visibleRect.intersects(bounds)
        #else
        guard let window else { return false }
        return window.bounds.intersects(convert(bounds, to: window))
        #endif
    }

    private func fit(_ scale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metal.frame = bounds
        // Finer than a screen of two pixels a point, so that slow lines
        // glide instead of stepping.
        let scale = max(2, min(3, scale * 1.5))
        metal.contentsScale = scale
        let size = CGSize(width: max(1, (bounds.width * scale).rounded()), height: max(1, (bounds.height * scale).rounded()))
        if metal.drawableSize != size {
            metal.drawableSize = size
            dirty = true
        }
        CATransaction.commit()
        wake()
    }

    // MARK: Hands

    private func turn(by x: CGFloat) {
        guard play.turns, let scene else { return }
        scene.turn -= Float(x) * 0.01
        dirty = true
        wake()
    }

    #if os(macOS)
    override var isFlipped: Bool { true }

    @objc private func dragged(_ pan: NSPanGestureRecognizer) {
        turn(by: pan.translation(in: self).x)
        pan.setTranslation(.zero, in: self)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { play.turns ? super.hitTest(point) : nil }

    override func layout() {
        super.layout()
        fit(window?.backingScaleFactor ?? 2)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        moved()
    }
    #else
    @objc private func dragged(_ pan: UIPanGestureRecognizer) {
        turn(by: pan.translation(in: self).x)
        pan.setTranslation(.zero, in: self)
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { play.turns && super.point(inside: point, with: event) }

    override func layoutSubviews() {
        super.layoutSubviews()
        fit(traitCollection.displayScale)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        moved()
    }
    #endif

    private func moved() {
        link?.invalidate()
        link = nil
        dirty = true
        if window != nil { wake() }
    }
}

#if !os(macOS)
extension FigureLayerView: UIGestureRecognizerDelegate {
    /// Sideways turns the figure; up and down is the screen's own scroll.
    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        // A view is asked about the recognizers of the views round it too:
        // the screen's scroll is not this one's to refuse.
        guard let pan = recognizer as? UIPanGestureRecognizer, pan.view === self else {
            return super.gestureRecognizerShouldBegin(recognizer)
        }
        let way = pan.velocity(in: self)
        return play.turns && abs(way.x) > abs(way.y)
    }

    /// The scroll waits for that answer, so a drag is one or the other.
    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        other is UIPanGestureRecognizer && other.view is UIScrollView
    }
}
#endif
#endif
