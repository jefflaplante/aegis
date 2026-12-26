#if canImport(Metal) && !os(watchOS)
import Metal
import QuartzCore
import SwiftUI

#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The avatar drawn by the GPU: what the Mac, the iPhone and the iPad show.
/// The canvas avatar (`CoreView`) is what the watch, stills and tests
/// show, what is shown where Metal cannot be set up, and what anyone can
/// go back to: `--canvas-avatar` at launch, or the switch in Config.
///
/// Why. The canvas avatar builds several hundred curves again for every
/// frame, on the main thread, and the system flattens them into lines there
/// or beside it: a fifth of the main thread with the app sitting still.
/// Here the tangle's shape is given to the GPU once. A frame costs the app
/// the cells' positions (a few hundred, a few microseconds) and a handful
/// of numbers, worked out on a thread of the avatar's own at the display's
/// rate, and the main thread takes no part in it.
///
/// It draws what the canvas avatar draws, by the same numbers: the halo
/// and inner glow, fibres, dendrites, cells and their flares, the fibres a
/// firing cell lights and the signals along them, a phase's arcs, ripples
/// or dashed ring, the motes for work elsewhere and an event's ring. What
/// glows is drawn once more into a picture of its own, which is blurred
/// and laid under the sharp drawing.
public struct CoreMetalAvatar: View {
    /// The launch argument that asks for the canvas avatar.
    public static let canvasFlag = "--canvas-avatar"
    /// The stored choice of the canvas avatar (Config's switch).
    public static let canvasKey = "aegis.avatar.canvas"

    /// Whether the GPU draws the avatar in this run, the stored choice
    /// aside: not asked otherwise at launch, not under test (a test's
    /// pictures are the canvas's), and everything it needs could be made.
    public static let available: Bool = available(
        arguments: ProcessInfo.processInfo.arguments,
        underTest: NSClassFromString("XCTestCase") != nil,
        works: { CoreMetalRenderer(layer: nil) != nil })

    static func available(arguments: [String], underTest: Bool, works: () -> Bool) -> Bool {
        if arguments.contains(canvasFlag) || underTest { return false }
        return works()
    }

    let phase: CorePhase
    let level: Double
    var satellites = 0
    var pulse: CorePulse?
    let paused: Bool

    public var body: some View {
        CoreMetalHost(
            shown: CoreMetalRenderer.Shown(phase: phase, level: level, satellites: satellites, pulse: pulse),
            paused: paused)
            .aspectRatio(1, contentMode: .fit)
    }
}

// MARK: The view

#if os(macOS)
private struct CoreMetalHost: NSViewRepresentable {
    let shown: CoreMetalRenderer.Shown
    let paused: Bool

    func makeNSView(context: Context) -> CoreMetalSurface { CoreMetalSurface() }

    func updateNSView(_ view: CoreMetalSurface, context: Context) {
        view.set(shown, paused: paused)
    }

    static func dismantleNSView(_ view: CoreMetalSurface, coordinator: ()) { view.stop() }
}

final class CoreMetalSurface: NSView {
    private var renderer: CoreMetalRenderer?
    private var paused = false

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        if let metal = layer as? CAMetalLayer {
            renderer = CoreMetalRenderer(layer: metal)
            renderer?.start()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func makeBackingLayer() -> CALayer { CAMetalLayer() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func set(_ shown: CoreMetalRenderer.Shown, paused: Bool) {
        self.paused = paused
        renderer?.set(shown)
        sync()
    }

    func stop() { renderer?.stop() }

    override func layout() {
        super.layout()
        sync()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        sync()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        sync()
    }

    private func sync() {
        let scale = window?.backingScaleFactor ?? 2
        renderer?.set(size: bounds.size, scale: scale, paused: paused || window == nil)
    }
}
#else
private struct CoreMetalHost: UIViewRepresentable {
    let shown: CoreMetalRenderer.Shown
    let paused: Bool

    func makeUIView(context: Context) -> CoreMetalSurface { CoreMetalSurface() }

    func updateUIView(_ view: CoreMetalSurface, context: Context) {
        view.set(shown, paused: paused)
    }

    static func dismantleUIView(_ view: CoreMetalSurface, coordinator: ()) { view.stop() }
}

final class CoreMetalSurface: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }
    private var renderer: CoreMetalRenderer?
    private var paused = false

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        if let metal = layer as? CAMetalLayer {
            renderer = CoreMetalRenderer(layer: metal)
            renderer?.start()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func set(_ shown: CoreMetalRenderer.Shown, paused: Bool) {
        self.paused = paused
        renderer?.set(shown)
        sync()
    }

    func stop() { renderer?.stop() }

    override func layoutSubviews() {
        super.layoutSubviews()
        sync()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        sync()
    }

    private func sync() {
        let scale = window?.screen.scale ?? traitCollection.displayScale
        renderer?.set(size: bounds.size, scale: max(1, scale), paused: paused || window == nil)
    }
}
#endif

// MARK: The renderer

/// Draws the avatar with Metal: into a layer, on a thread of its own, when
/// the display asks for a frame; or one moment into a picture (stills).
///
/// What the main thread says (the phase, the microphone level, the size)
/// is kept under a lock and read once a frame. Everything else here is
/// touched by the drawing thread only.
final class CoreMetalRenderer: NSObject, CAMetalDisplayLinkDelegate, @unchecked Sendable {
    /// Straight segments a curve is drawn with.
    static let segments = 16
    /// Frames whose numbers the GPU may still be reading.
    private static let ring = 3
    /// Rings, arcs and motes in one frame, at most.
    private static let ringRoom = 32
    /// Mote tails in one frame, at most.
    private static let tailRoom = 6

    /// What the avatar is asked to show.
    struct Shown: Equatable {
        var phase = CorePhase.offline
        var level = 0.0
        var satellites = 0
        var pulse: CorePulse?
    }

    /// The avatar's motion at one frame (see `CoreView.advance`).
    struct Moment {
        var look: CoreLook
        var time: Double
        var yaw: Double
        var fire: Double
        var signal: Double
        /// The wall clock, for an event's ring.
        var date: Double

        /// One instant, as the canvas avatar draws it when frozen.
        static func frozen(_ phase: CorePhase, at date: Double) -> Moment {
            let look = CoreLook.of(phase)
            return Moment(
                look: look, time: date, yaw: date * look.spin, fire: date * look.rate,
                signal: date * look.signalSpeed, date: date)
        }
    }

    struct Uniforms {
        /// Width and height of the picture, then the avatar's centre, in pixels.
        var view: SIMD4<Float>
        /// The ball's radius and a hairline's width in pixels; fine detail
        /// drawn (1) or not; how much the lines brighten.
        var geo: SIMD4<Float>
        /// cos and sin of the turn, cos and sin of the tilt.
        var rot: SIMD4<Float>
        /// The phase's colour; 1 while the cells are lit.
        var tint: SIMD4<Float>
        /// Brightness 0...1, and the avatar's half-width in pixels.
        var misc: SIMD4<Float>
    }

    struct CellGPU {
        /// Where the cell has drifted to, and how hard it fires.
        var placeFiring: SIMD4<Float>
        var size: SIMD4<Float>
    }

    struct CurveGPU {
        /// The cells it joins (a dendrite: the cell it grows from, twice),
        /// then 0 for a fibre, 1 for a dendrite, 2 for a curve given in
        /// pixels (a mote's tail).
        var cells: SIMD4<UInt32>
        var c0: SIMD4<Float>
        var c1: SIMD4<Float>
        var c2: SIMD4<Float>
    }

    /// A circle, an arc of one, a dashed one, or (radius 0) a dot.
    struct RingGPU {
        /// Centre, radius, half the line's width: pixels.
        var shape: SIMD4<Float>
        /// Where the arc starts and how far it goes, in radians (0: all
        /// the way round); a dash and the gap after it, in pixels (0: none).
        var arc: SIMD4<Float>
        /// Multiplied by its alpha.
        var color: SIMD4<Float>
        /// How far along the dashes have moved, in pixels.
        var more: SIMD4<Float>
    }

    /// What one draw call is told: a colour (multiplied by its alpha) and
    /// a few numbers its shader knows the meaning of.
    struct DrawGPU {
        var color: SIMD4<Float> = .zero
        var numbers: SIMD4<Float> = .zero
    }

    private let layer: CAMetalLayer?
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let halo: MTLRenderPipelineState
    private let lines: MTLRenderPipelineState
    private let discs: MTLRenderPipelineState
    private let discGlow: MTLRenderPipelineState
    private let dots: MTLRenderPipelineState
    private let rings: MTLRenderPipelineState
    private let blur: MTLRenderPipelineState
    private let lay: MTLRenderPipelineState
    private let curves: MTLBuffer
    private let curveCount: Int
    private let fibreCount: Int
    private let uniformRing: [MTLBuffer]
    private let cellRing: [MTLBuffer]
    private let alongRing: [MTLBuffer]
    private let ringRing: [MTLBuffer]
    private let tailRing: [MTLBuffer]
    private var frame = 0
    /// Where what glows is drawn and blurred: the size of the picture.
    private var glow: (first: MTLTexture, second: MTLTexture)?

    private let lock = NSLock()
    private var shown = Shown()
    private var size = CGSize.zero
    private var scale = 2.0
    private var loop: CFRunLoop?
    private var stopped = false
    private var link: CAMetalDisplayLink?

    // The avatar's own clocks: the drawing thread's.
    private var clock = CoreClock()
    private var look: CoreLook?
    private var yaw = 0.0
    private var fire = 0.0
    private var signal = 0.0
    /// When there was last something to show at the full rate, and the rate
    /// asked for.
    private var stirredAt = -Double.infinity
    private var rate = CoreMetalRenderer.fullRate

    static let fullRate: Float = 60
    /// For an avatar that only turns slowly: every frame costs the avatar's
    /// thread, the GPU and the window server, whether or not it can be told
    /// from the last one.
    static let restingRate: Float = 30
    /// How long the full rate is kept once the avatar is at rest: the look
    /// is still easing into place.
    static let settling: TimeInterval = 1.5

    /// Whether the avatar, shown so, has nothing quick to show.
    static func atRest(_ shown: Shown, date: TimeInterval) -> Bool {
        guard shown.phase == .idle || shown.phase == .offline, shown.satellites == 0 else { return false }
        guard let pulse = shown.pulse else { return true }
        return date - pulse.at >= CorePulse.duration
    }

    /// Nil where there is no GPU, or the shaders do not compile.
    init?(layer: CAMetalLayer?) {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = Self.library(on: device) else { return nil }
        func pipeline(_ vertex: String, _ fragment: String) -> MTLRenderPipelineState? {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: vertex)
            descriptor.fragmentFunction = library.makeFunction(name: fragment)
            let color = descriptor.colorAttachments[0]!
            color.pixelFormat = .bgra8Unorm
            // Colours leave the shaders already multiplied by their alpha.
            color.isBlendingEnabled = true
            color.sourceRGBBlendFactor = .one
            color.sourceAlphaBlendFactor = .one
            color.destinationRGBBlendFactor = .oneMinusSourceAlpha
            color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            return try? device.makeRenderPipelineState(descriptor: descriptor)
        }
        let all = Self.curves()
        guard let halo = pipeline("halo_vertex", "halo_fragment"),
              let lines = pipeline("line_vertex", "line_fragment"),
              let discs = pipeline("disc_vertex", "disc_fragment"),
              let discGlow = pipeline("disc_vertex", "disc_glow_fragment"),
              let dots = pipeline("signal_vertex", "signal_fragment"),
              let rings = pipeline("ring_vertex", "ring_fragment"),
              let blur = pipeline("whole_vertex", "blur_fragment"),
              let lay = pipeline("whole_vertex", "lay_fragment"),
              let curves = device.makeBuffer(
                bytes: all, length: MemoryLayout<CurveGPU>.stride * all.count, options: .storageModeShared)
        else { return nil }
        let fibres = NeuralGeometry.fibres.count
        func buffers(_ length: Int) -> [MTLBuffer]? {
            let made = (0..<Self.ring).compactMap { _ in device.makeBuffer(length: length, options: .storageModeShared) }
            return made.count == Self.ring ? made : nil
        }
        guard let uniformRing = buffers(MemoryLayout<Uniforms>.stride),
              let cellRing = buffers(MemoryLayout<CellGPU>.stride * NeuralGeometry.cells.count),
              let alongRing = buffers(MemoryLayout<Float>.stride * max(1, fibres)),
              let ringRing = buffers(MemoryLayout<RingGPU>.stride * Self.ringRoom),
              let tailRing = buffers(MemoryLayout<CurveGPU>.stride * Self.tailRoom)
        else { return nil }
        self.layer = layer
        self.device = device
        self.queue = queue
        self.halo = halo
        self.lines = lines
        self.discs = discs
        self.discGlow = discGlow
        self.dots = dots
        self.rings = rings
        self.blur = blur
        self.lay = lay
        self.curves = curves
        curveCount = all.count
        fibreCount = fibres
        self.uniformRing = uniformRing
        self.cellRing = cellRing
        self.alongRing = alongRing
        self.ringRing = ringRing
        self.tailRing = tailRing
        super.init()
        layer?.device = device
        layer?.pixelFormat = .bgra8Unorm
        layer?.framebufferOnly = true
        layer?.isOpaque = false
        layer?.backgroundColor = nil
    }

    /// The shaders, built from their source when the avatar is first
    /// shown: the package is also built by tools that do not compile
    /// `.metal` files.
    static func library(on device: MTLDevice) -> MTLLibrary? {
        try? device.makeLibrary(source: CoreMetalShaders.source, options: nil)
    }

    /// Every fibre, then every dendrite, of the tangle, as the GPU reads them.
    static func curves() -> [CurveGPU] {
        func vector(_ v: NeuralGeometry.Vec3) -> SIMD4<Float> { SIMD4(Float(v.x), Float(v.y), Float(v.z), 0) }
        var out: [CurveGPU] = []
        for fibre in NeuralGeometry.fibres {
            out.append(CurveGPU(
                cells: SIMD4(UInt32(fibre.a), UInt32(fibre.b), 0, 0),
                c0: vector(fibre.bendA), c1: vector(fibre.bendB), c2: .zero))
        }
        for twig in NeuralGeometry.twigs {
            out.append(CurveGPU(
                cells: SIMD4(UInt32(twig.from), UInt32(twig.from), 1, 0),
                c0: vector(twig.base), c1: vector(twig.tip), c2: vector(twig.knee)))
        }
        return out
    }

    // MARK: From the main thread

    func set(_ shown: Shown) {
        lock.lock()
        self.shown = shown
        lock.unlock()
    }

    func set(size: CGSize, scale: Double, paused: Bool) {
        lock.lock()
        self.size = size
        self.scale = scale
        lock.unlock()
        let pixels = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        if let layer, pixels.width > 0, pixels.height > 0, layer.drawableSize != pixels {
            layer.contentsScale = scale
            layer.drawableSize = pixels
        }
        link?.isPaused = paused || pixels.width <= 0 || pixels.height <= 0
    }

    func start() {
        guard let layer else { return }
        let link = CAMetalDisplayLink(metalLayer: layer)
        link.delegate = self
        // As often as the canvas avatar: on a display of 120 Hz twice that
        // was drawn, and was most of what an idle app cost.
        link.preferredFrameRateRange = Self.range(Self.fullRate)
        link.isPaused = true
        self.link = link
        let thread = Thread { [self] in
            link.add(to: .current, forMode: .default)
            lock.lock()
            loop = CFRunLoopGetCurrent()
            let over = stopped
            lock.unlock()
            if over {
                link.invalidate()
                return
            }
            CFRunLoopRun()
        }
        thread.name = "aegis.avatar"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    private static func range(_ rate: Float) -> CAFrameRateRange {
        CAFrameRateRange(minimum: 30, maximum: rate, preferred: rate)
    }

    func stop() {
        lock.lock()
        stopped = true
        let loop = loop
        lock.unlock()
        guard let loop, let link else { return }
        CFRunLoopPerformBlock(loop, CFRunLoopMode.defaultMode.rawValue) {
            link.invalidate()
            CFRunLoopStop(loop)
        }
        CFRunLoopWakeUp(loop)
    }

    // MARK: On the drawing thread

    func metalDisplayLink(_ link: CAMetalDisplayLink, needsUpdate update: CAMetalDisplayLink.Update) {
        lock.lock()
        let shown = shown
        let size = size
        let scale = scale
        lock.unlock()
        guard size.width > 0, size.height > 0 else { return }
        // The frame's moment on the wall clock, as the canvas avatar has it.
        let date = Date().timeIntervalSinceReferenceDate + (update.targetPresentationTimestamp - CACurrentMediaTime())
        if !Self.atRest(shown, date: date) { stirredAt = date }
        let wanted = abs(date - stirredAt) < Self.settling ? Self.fullRate : Self.restingRate
        if wanted != rate {
            rate = wanted
            link.preferredFrameRateRange = Self.range(wanted)
        }
        let target = CoreLook.of(shown.phase)
        let step = clock.advance(to: date)
        let before = clock.gap > 1 ? target : (look ?? target)
        let look = before.eased(toward: target, by: 1 - exp(-step * 6))
        self.look = look
        yaw = (yaw + step * look.spin).truncatingRemainder(dividingBy: 2 * .pi)
        fire += step * look.rate
        signal += step * look.signalSpeed
        let moment = Moment(look: look, time: clock.time, yaw: yaw, fire: fire, signal: signal, date: date)
        guard let commands = queue.makeCommandBuffer() else { return }
        let drawable = update.drawable
        encode(shown, at: moment, points: Double(min(size.width, size.height)), scale: scale,
               into: drawable.texture, with: commands)
        commands.present(drawable)
        commands.commit()
    }

    /// One moment of the avatar as a picture, `points` wide and high.
    func still(_ shown: Shown, at moment: Moment, points: Double, scale: Double) -> CGImage? {
        let side = Int((points * scale).rounded())
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: side, height: side, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        guard side > 0, let texture = device.makeTexture(descriptor: descriptor),
              let commands = queue.makeCommandBuffer() else { return nil }
        encode(shown, at: moment, points: points, scale: scale, into: texture, with: commands)
        commands.commit()
        commands.waitUntilCompleted()
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        texture.getBytes(
            &bytes, bytesPerRow: side * 4, from: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0)
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(
            width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider, decode: nil, shouldInterpolate: false,
            intent: .defaultIntent)
    }

    private func glowTextures(width: Int, height: Int) -> (first: MTLTexture, second: MTLTexture)? {
        if let glow, glow.first.width == width, glow.first.height == height { return glow }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        guard let first = device.makeTexture(descriptor: descriptor),
              let second = device.makeTexture(descriptor: descriptor) else { return nil }
        glow = (first, second)
        return glow
    }

    private static func pass(_ texture: MTLTexture) -> MTLRenderPassDescriptor {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        return pass
    }

    private static func ink(_ red: Double, _ green: Double, _ blue: Double, _ alpha: Double) -> SIMD4<Float> {
        SIMD4(Float(red * alpha), Float(green * alpha), Float(blue * alpha), Float(alpha))
    }

    /// The colour of an event's ring, as numbers.
    static func rgb(_ kind: CorePulse.Kind) -> (Double, Double, Double) {
        let hex: UInt32
        switch kind {
        case .done: hex = 0x4FF2B8
        case .fault: hex = 0xFF5A78
        case .tool: hex = 0xFFB85C
        case .draw: hex = 0x5BE1FF
        case .note: hex = 0xB58CFF
        }
        return (Double((hex >> 16) & 0xFF) / 255, Double((hex >> 8) & 0xFF) / 255, Double(hex & 0xFF) / 255)
    }

    /// Everything round the mass at `moment`: first what is drawn before
    /// the motes' tails (arcs, ripples, the dashed ring), then the motes
    /// and an event's ring; and of those, what glows, in the colour it
    /// glows in. All in pixels.
    static func surroundings(
        _ shown: Shown, at moment: Moment, cx: Double, cy: Double, extent: Double, globe: Double, stroke: Double
    ) -> (under: [RingGPU], over: [RingGPU], glowing: [RingGPU], tails: [CurveGPU]) {
        let look = moment.look
        let time = moment.time
        var under: [RingGPU] = []
        var over: [RingGPU] = []
        var glowing: [RingGPU] = []
        var tails: [CurveGPU] = []
        func ring(
            _ x: Double, _ y: Double, radius: Double, width: Double, color: SIMD4<Float>, from: Double = 0,
            sweep: Double = 0, dash: Double = 0, gap: Double = 0, moved: Double = 0
        ) -> RingGPU {
            RingGPU(
                shape: SIMD4(Float(x), Float(y), Float(radius), Float(width / 2)),
                arc: SIMD4(Float(from.truncatingRemainder(dividingBy: 2 * .pi)), Float(sweep), Float(dash), Float(gap)),
                color: color, more: SIMD4(Float(moved), 0, 0, 0))
        }
        if look.sweep > 0.02 {
            let color = ink(look.red, look.green, look.blue, 0.85 * look.sweep)
            for index in 0..<2 {
                let arc = ring(
                    cx, cy, radius: extent * 0.9, width: 1.6 * stroke, color: color,
                    from: time * 2.4 + Double(index) * .pi, sweep: 1.25)
                under.append(arc)
                glowing.append(arc)
            }
        }
        if look.ripple > 0.02 {
            for index in 0..<3 {
                let raw = time * 0.75 + Double(index) / 3
                let along = raw - raw.rounded(.down)
                under.append(ring(
                    cx, cy, radius: globe * 0.72 + (extent * 0.97 - globe * 0.72) * along, width: 1.1 * stroke,
                    color: ink(look.red, look.green, look.blue, 0.5 * (1 - along) * look.ripple)))
            }
        }
        if look.dash > 0.02 {
            let radius = extent * 0.88
            let period = radius * 0.38
            under.append(ring(
                cx, cy, radius: radius, width: 1.1 * stroke,
                color: ink(look.red, look.green, look.blue, 0.7 * look.dash), dash: radius * 0.16,
                gap: radius * 0.22, moved: (time * radius * 0.35).truncatingRemainder(dividingBy: period)))
        }
        let mote = (red: 201.0 / 255, green: 212.0 / 255, blue: 1.0)
        let orbit = extent * 0.9
        for index in 0..<min(max(0, shown.satellites), tailRoom) {
            let speed = 0.85 + 0.17 * Double(index)
            let tilt = 0.45 + 1.05 * Double(index)
            func point(_ angle: Double) -> SIMD4<Float> {
                let x = cos(angle) * orbit
                let y = sin(angle) * orbit * 0.36
                return SIMD4(Float(cx + x * cos(tilt) - y * sin(tilt)), Float(cy + x * sin(tilt) + y * cos(tilt)), 0, 0)
            }
            let angle = time * speed + Double(index) * 2.1
            let at = point(angle)
            // A dot is a ring of no radius, as wide as the dot.
            let dot = 2.3 * stroke
            over.append(ring(Double(at.x), Double(at.y), radius: 0, width: dot * 2, color: ink(1, 1, 1, 0.95)))
            glowing.append(ring(
                Double(at.x), Double(at.y), radius: 0, width: dot * 2, color: ink(mote.red, mote.green, mote.blue, 1)))
            tails.append(CurveGPU(cells: SIMD4(0, 0, 2, 0), c0: point(angle - 0.55), c1: at, c2: point(angle - 0.27)))
        }
        if let pulse = shown.pulse {
            let age = moment.date - pulse.at
            if age >= 0, age < CorePulse.duration {
                let along = age / CorePulse.duration
                let eased = 1 - (1 - along) * (1 - along)
                let (red, green, blue) = rgb(pulse.kind)
                let event = ring(
                    cx, cy, radius: globe * 0.6 + (extent * 0.99 - globe * 0.6) * eased,
                    width: (0.6 + 2.2 * (1 - along)) * stroke, color: ink(red, green, blue, 0.95 * (1 - along)))
                over.append(event)
                glowing.append(event)
            }
        }
        return (under, over, glowing, tails)
    }

    private func encode(
        _ shown: Shown, at moment: Moment, points: Double, scale: Double, into target: MTLTexture,
        with commands: MTLCommandBuffer
    ) {
        let width = Double(target.width)
        let height = Double(target.height)
        guard width > 0, height > 0, let glow = glowTextures(width: target.width, height: target.height) else { return }
        let look = moment.look
        let time = moment.time
        let extentPoints = points / 2
        let extent = extentPoints * scale
        let energy = look.energy(at: time, level: shown.level)
        let pitch = 0.38 + 0.2 * sin(time * 0.27)
        let globe = extent * (0.66 + 0.06 * energy)
        let stroke = max(0.55, min(1.4, extentPoints / 95)) * scale
        let cx = width / 2 + sin(time * 41) * extent * 0.014 * look.shake
        let cy = height / 2
        let live = look.live > 0.5
        let uniforms = Uniforms(
            view: SIMD4(Float(width), Float(height), Float(cx), Float(cy)),
            geo: SIMD4(Float(globe), Float(stroke), extentPoints > 56 ? 1 : 0, Float(0.25 * energy)),
            rot: SIMD4(Float(cos(moment.yaw)), Float(sin(moment.yaw)), Float(cos(pitch)), Float(sin(pitch))),
            tint: SIMD4(Float(look.red), Float(look.green), Float(look.blue), live ? 1 : 0),
            misc: SIMD4(Float(energy), Float(extent), 0, 0))

        frame = (frame + 1) % Self.ring
        let uniformBuffer = uniformRing[frame]
        uniformBuffer.contents().storeBytes(of: uniforms, as: Uniforms.self)

        // The cells drift and fire by their own rhythms, and each fibre's
        // signal runs at its own pace: worked out here, where the time is
        // a Double. In a shader it would be a Float, which after a day
        // cannot tell one frame's time from the next.
        let cells = NeuralGeometry.cells
        let cellBuffer = cellRing[frame]
        let placed = cellBuffer.contents().bindMemory(to: CellGPU.self, capacity: cells.count)
        let drift = 0.03 + 0.05 * energy
        for (index, cell) in cells.enumerated() {
            let spike = sin(moment.fire * cell.rate + cell.phase * 7)
            let burst = spike > 0 ? pow(spike, 14) * look.gain : 0
            placed[index] = CellGPU(
                placeFiring: SIMD4(
                    Float(cell.position.x + drift * sin(time * cell.rate + cell.phase)),
                    Float(cell.position.y + drift * cos(time * cell.rate * 0.8 + cell.phase * 1.7)),
                    Float(cell.position.z + drift * sin(time * cell.rate * 1.3 + cell.phase * 0.6)),
                    Float(burst)),
                size: SIMD4(Float(cell.size), 0, 0, 0))
        }
        let alongBuffer = alongRing[frame]
        let alongs = alongBuffer.contents().bindMemory(to: Float.self, capacity: max(1, fibreCount))
        for (index, fibre) in NeuralGeometry.fibres.enumerated() {
            let raw = moment.signal * (0.7 + fibre.weight) + Double(index) * 0.61
            alongs[index] = Float(raw - raw.rounded(.down))
        }
        let around = Self.surroundings(
            shown, at: moment, cx: cx, cy: cy, extent: extent, globe: globe, stroke: stroke)
        let allRings = Array((around.under + around.over + around.glowing).prefix(Self.ringRoom))
        let ringBuffer = ringRing[frame]
        if !allRings.isEmpty {
            ringBuffer.contents().copyMemory(from: allRings, byteCount: MemoryLayout<RingGPU>.stride * allRings.count)
        }
        let tailBuffer = tailRing[frame]
        if !around.tails.isEmpty {
            tailBuffer.contents().copyMemory(
                from: around.tails, byteCount: MemoryLayout<CurveGPU>.stride * around.tails.count)
        }

        let ribbon = (Self.segments + 3) * 2
        func bind(_ encoder: MTLRenderCommandEncoder) {
            encoder.setVertexBuffer(uniformBuffer, offset: 0, index: 0)
            encoder.setVertexBuffer(cellBuffer, offset: 0, index: 1)
            encoder.setVertexBuffer(curves, offset: 0, index: 2)
            encoder.setVertexBuffer(alongBuffer, offset: 0, index: 3)
            encoder.setVertexBuffer(ringBuffer, offset: 0, index: 5)
            encoder.setFragmentBuffer(uniformBuffer, offset: 0, index: 0)
        }
        func tell(_ encoder: MTLRenderCommandEncoder, _ draw: DrawGPU) {
            var draw = draw
            encoder.setVertexBytes(&draw, length: MemoryLayout<DrawGPU>.stride, index: 4)
            encoder.setFragmentBytes(&draw, length: MemoryLayout<DrawGPU>.stride, index: 4)
        }
        /// Fibres a firing cell lights, then the signals along them.
        func hot(_ encoder: MTLRenderCommandEncoder, line: SIMD4<Float>, dot: SIMD4<Float>) {
            guard fibreCount > 0 else { return }
            encoder.setRenderPipelineState(lines)
            tell(encoder, DrawGPU(color: line, numbers: SIMD4(1, 1.3, 0, 0)))
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: ribbon, instanceCount: fibreCount)
            encoder.setRenderPipelineState(dots)
            tell(encoder, DrawGPU(color: dot))
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: fibreCount)
        }
        func circles(_ encoder: MTLRenderCommandEncoder, from: Int, count: Int) {
            guard count > 0, from + count <= allRings.count else { return }
            encoder.setRenderPipelineState(rings)
            encoder.drawPrimitives(
                type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: count, baseInstance: from)
        }
        let spark = Self.ink(look.red, look.green, look.blue, 0.95)

        // What glows, in the colour it glows in.
        if let encoder = commands.makeRenderCommandEncoder(descriptor: Self.pass(glow.first)) {
            bind(encoder)
            hot(encoder, line: spark, dot: spark)
            encoder.setRenderPipelineState(discGlow)
            tell(encoder, DrawGPU(color: live ? spark : Self.ink(look.red, look.green, look.blue, 0.3)))
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: cells.count)
            circles(encoder, from: around.under.count + around.over.count, count: around.glowing.count)
            encoder.endEncoding()
        }
        // Blurred across, then down. A shadow's radius is about two of
        // the blur's standard deviations.
        let deviation = Float(3.5 * stroke / 2)
        for (source, destination, across) in [(glow.first, glow.second, true), (glow.second, glow.first, false)] {
            guard let encoder = commands.makeRenderCommandEncoder(descriptor: Self.pass(destination)) else { continue }
            encoder.setRenderPipelineState(blur)
            encoder.setFragmentTexture(source, index: 0)
            tell(encoder, DrawGPU(numbers: SIMD4(across ? 1 : 0, across ? 0 : 1, deviation, 0)))
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            encoder.endEncoding()
        }

        guard let encoder = commands.makeRenderCommandEncoder(descriptor: Self.pass(target)) else { return }
        bind(encoder)
        encoder.setRenderPipelineState(halo)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.setRenderPipelineState(lines)
        tell(encoder, DrawGPU())
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: ribbon, instanceCount: curveCount)
        encoder.setRenderPipelineState(lay)
        encoder.setFragmentTexture(glow.first, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        hot(encoder, line: Self.ink(1, 1, 1, 0.75), dot: Self.ink(1, 1, 1, 1))
        encoder.setRenderPipelineState(discs)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: cells.count)
        circles(encoder, from: 0, count: around.under.count)
        if !around.tails.isEmpty {
            encoder.setRenderPipelineState(lines)
            encoder.setVertexBuffer(tailBuffer, offset: 0, index: 2)
            tell(encoder, DrawGPU(
                color: Self.ink(201.0 / 255, 212.0 / 255, 1, 0.4), numbers: SIMD4(2, 1, 0, 0)))
            encoder.drawPrimitives(
                type: .triangleStrip, vertexStart: 0, vertexCount: ribbon, instanceCount: around.tails.count)
            encoder.setVertexBuffer(curves, offset: 0, index: 2)
        }
        circles(encoder, from: around.under.count, count: around.over.count)
        encoder.endEncoding()
    }
}

// MARK: The shaders

enum CoreMetalShaders {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Uniforms { float4 view; float4 geo; float4 rot; float4 tint; float4 misc; };
    struct Cell { float4 placeFiring; float4 size; };
    struct Curve { uint4 cells; float4 c0; float4 c1; float4 c2; };
    struct Ring { float4 shape; float4 arc; float4 color; float4 more; };
    struct Draw { float4 color; float4 numbers; };

    // A point of the tangle turned and put on the screen with a little
    // perspective: x and y in pixels, z its depth (-1 far ... 1 near).
    static float3 place(float3 p, constant Uniforms &u) {
        float x1 = p.x * u.rot.x + p.z * u.rot.y;
        float z1 = p.z * u.rot.x - p.x * u.rot.y;
        float y2 = p.y * u.rot.z - z1 * u.rot.w;
        float z2 = p.y * u.rot.w + z1 * u.rot.z;
        float zoom = 1.0 / (1.0 - z2 * 0.22);
        return float3(u.view.zw + float2(x1, y2) * u.geo.x * zoom, z2);
    }

    static float4 screen(float2 pixel, constant Uniforms &u) {
        return float4(pixel.x / u.view.x * 2.0 - 1.0, 1.0 - pixel.y / u.view.y * 2.0, 0.0, 1.0);
    }

    static float4 nowhere() { return float4(-2.0, -2.0, 0.0, 1.0); }

    // The halo and the light inside the ball.

    struct HaloOut { float4 position [[position]]; float2 pixel; };

    vertex HaloOut halo_vertex(uint vid [[vertex_id]], constant Uniforms &u [[buffer(0)]]) {
        float2 corner = float2(float(vid & 1), float(vid >> 1));
        HaloOut out;
        out.pixel = corner * u.view.xy;
        out.position = screen(out.pixel, u);
        return out;
    }

    fragment float4 halo_fragment(HaloOut in [[stage_in]], constant Uniforms &u [[buffer(0)]]) {
        float energy = u.misc.x;
        float extent = u.misc.y;
        float d = distance(in.pixel, u.view.zw);
        float along = clamp((d - 0.05 * extent) / (0.95 * extent), 0.0, 1.0);
        float bright = 0.24 + 0.22 * energy;
        float alpha = along < 0.5 ? mix(bright, 0.05, along * 2.0) : mix(0.05, 0.0, (along - 0.5) * 2.0);
        float radius = u.geo.x * (0.5 + 0.18 * energy);
        float blur = radius * 0.6;
        float glow = (0.16 + 0.3 * energy) * (1.0 - smoothstep(radius - 1.3 * blur, radius + 1.3 * blur, d));
        float total = glow + alpha * (1.0 - glow);
        return float4(u.tint.rgb * total, total);
    }

    // Fibres, dendrites and tails: each a ribbon along its curve, a pixel
    // wider than the line on either side so its edge can fade, and longer
    // at both ends for the round caps.

    struct LineOut {
        float4 position [[position]];
        float across;
        float beyond;
        float half_width [[flat]];
        float4 color [[flat]];
    };

    vertex LineOut line_vertex(
        uint vid [[vertex_id]], uint iid [[instance_id]], constant Uniforms &u [[buffer(0)]],
        const device Cell *cells [[buffer(1)]], const device Curve *curves [[buffer(2)]],
        constant Draw &draw [[buffer(4)]]
    ) {
        Curve curve = curves[iid];
        int pair = int(vid / 2);
        int last = \(CoreMetalRenderer.segments) + 2;
        float t = clamp(float(pair - 1) / \(CoreMetalRenderer.segments).0, 0.0, 1.0);
        float s = 1.0 - t;
        float side = (vid & 1) == 0 ? -1.0 : 1.0;
        float lift = u.geo.w;
        bool detailed = u.geo.z > 0.5;
        int mode = int(draw.numbers.x);
        float2 point;
        float2 tangent;
        float width = draw.numbers.y;
        float4 color = draw.color;
        bool shown = true;
        if (curve.cells.z == 2) {
            // Given in pixels: from c0 to c1, bent toward c2.
            point = s * s * curve.c0.xy + 2.0 * s * t * curve.c2.xy + t * t * curve.c1.xy;
            tangent = 2.0 * s * (curve.c2.xy - curve.c0.xy) + 2.0 * t * (curve.c1.xy - curve.c2.xy);
            shown = mode == 2;
        } else if (curve.cells.z == 0) {
            // A fibre: an S between two cells, its two bends its own.
            Cell from = cells[curve.cells.x];
            Cell to = cells[curve.cells.y];
            float3 a = from.placeFiring.xyz;
            float3 b = to.placeFiring.xyz;
            float3 span = b - a;
            float3 p0 = place(a, u);
            float3 p1 = place(a + span / 3.0 + curve.c0.xyz, u);
            float3 p2 = place(a + span * (2.0 / 3.0) + curve.c1.xyz, u);
            float3 p3 = place(b, u);
            point = s * s * s * p0.xy + 3.0 * s * s * t * p1.xy + 3.0 * s * t * t * p2.xy + t * t * t * p3.xy;
            tangent = 3.0 * s * s * (p1.xy - p0.xy) + 6.0 * s * t * (p2.xy - p1.xy) + 3.0 * t * t * (p3.xy - p2.xy);
            float depth = (clamp(p0.z, -1.0, 1.0) + clamp(p3.z, -1.0, 1.0)) * 0.5;
            if (mode == 1) {
                // Only the ones touching a firing cell.
                shown = max(from.placeFiring.w, to.placeFiring.w) > 0.3 && depth > -0.45;
            } else if (mode == 0) {
                float alpha;
                if (depth < -0.3) {
                    width = 0.5; alpha = 0.13 + lift * 0.4; shown = detailed;
                } else if (depth < 0.25) {
                    width = 0.75; alpha = 0.26 + lift;
                } else {
                    width = 1.0; alpha = 0.5 + lift;
                }
                color = float4(u.tint.rgb * alpha, alpha);
            } else {
                shown = false;
            }
        } else {
            // A dendrite: a crooked stub from its cell.
            float3 a = cells[curve.cells.x].placeFiring.xyz;
            float3 p0 = place(a + curve.c0.xyz, u);
            float3 p1 = place(a + curve.c2.xyz, u);
            float3 p2 = place(a + curve.c1.xyz, u);
            point = s * s * p0.xy + 2.0 * s * t * p1.xy + t * t * p2.xy;
            tangent = 2.0 * s * (p1.xy - p0.xy) + 2.0 * t * (p2.xy - p1.xy);
            shown = detailed && mode == 0;
            float alpha;
            if (clamp(place(a, u).z, -1.0, 1.0) < 0.0) {
                width = 0.5; alpha = 0.12;
            } else {
                width = 0.6; alpha = 0.34 + lift;
            }
            color = float4(u.tint.rgb * alpha, alpha);
        }
        float reach = length(tangent);
        float2 along = reach > 0.00001 ? tangent / reach : float2(1.0, 0.0);
        float2 normal = float2(-along.y, along.x);
        LineOut out;
        out.half_width = 0.5 * width * u.geo.y;
        float margin = out.half_width + 1.0;
        out.across = side * margin;
        out.beyond = (pair == 0 || pair == last) ? margin : 0.0;
        float2 end = pair == 0 ? -along * margin : (pair == last ? along * margin : float2(0.0));
        out.color = color;
        out.position = shown ? screen(point + normal * out.across + end, u) : nowhere();
        return out;
    }

    fragment float4 line_fragment(LineOut in [[stage_in]]) {
        // How much of the pixel the line covers: a hairline never all of it.
        float away = length(float2(in.across, in.beyond));
        float cover = clamp(in.half_width + 0.5 - away, 0.0, min(1.0, 2.0 * in.half_width));
        return in.color * cover;
    }

    // A signal: a dot running down a fibre from the cell that fired.

    struct DotOut { float4 position [[position]]; float2 local; float radius [[flat]]; };

    vertex DotOut signal_vertex(
        uint vid [[vertex_id]], uint iid [[instance_id]], constant Uniforms &u [[buffer(0)]],
        const device Cell *cells [[buffer(1)]], const device Curve *curves [[buffer(2)]],
        const device float *alongs [[buffer(3)]]
    ) {
        Curve curve = curves[iid];
        Cell from = cells[curve.cells.x];
        Cell to = cells[curve.cells.y];
        float3 a = from.placeFiring.xyz;
        float3 b = to.placeFiring.xyz;
        float3 span = b - a;
        float3 p0 = place(a, u);
        float3 p1 = place(a + span / 3.0 + curve.c0.xyz, u);
        float3 p2 = place(a + span * (2.0 / 3.0) + curve.c1.xyz, u);
        float3 p3 = place(b, u);
        float depth = (clamp(p0.z, -1.0, 1.0) + clamp(p3.z, -1.0, 1.0)) * 0.5;
        bool shown = curve.cells.z == 0 && max(from.placeFiring.w, to.placeFiring.w) > 0.3 && depth > -0.45;
        float t = from.placeFiring.w >= to.placeFiring.w ? alongs[iid] : 1.0 - alongs[iid];
        float s = 1.0 - t;
        float2 point = s * s * s * p0.xy + 3.0 * s * s * t * p1.xy + 3.0 * s * t * t * p2.xy + t * t * t * p3.xy;
        DotOut out;
        out.radius = 1.5 * u.geo.y;
        float2 corner = float2(float(vid & 1), float(vid >> 1)) * 2.0 - 1.0;
        out.local = corner * (out.radius + 1.0);
        out.position = shown ? screen(point + out.local, u) : nowhere();
        return out;
    }

    fragment float4 signal_fragment(DotOut in [[stage_in]], constant Draw &draw [[buffer(4)]]) {
        return draw.color * clamp(in.radius + 0.5 - length(in.local), 0.0, 1.0);
    }

    // Cell bodies: far ones small and dim, near ones white, firing ones
    // under a flare.

    struct DiscOut {
        float4 position [[position]];
        float2 local;
        float radius [[flat]];
        float flare [[flat]];
        float depth [[flat]];
    };

    vertex DiscOut disc_vertex(
        uint vid [[vertex_id]], uint iid [[instance_id]], constant Uniforms &u [[buffer(0)]],
        const device Cell *cells [[buffer(1)]]
    ) {
        Cell cell = cells[iid];
        float3 p = place(cell.placeFiring.xyz, u);
        float zoom = 1.0 / (1.0 - p.z * 0.22);
        float depth = clamp(p.z, -1.0, 1.0);
        float firing = cell.placeFiring.w;
        float stroke = u.geo.y;
        DiscOut out;
        out.depth = depth;
        out.radius = (0.55 + 1.5 * (depth + 1.0) * 0.5) * cell.size.x * stroke * zoom;
        out.flare = (firing > 0.25 && depth > -0.5) ? out.radius * (1.6 + 2.2 * firing) : 0.0;
        float reach = max(out.radius, out.flare + 4.0 * stroke) + 1.0;
        float2 corner = float2(float(vid & 1), float(vid >> 1)) * 2.0 - 1.0;
        out.local = corner * reach;
        out.position = screen(p.xy + out.local, u);
        return out;
    }

    fragment float4 disc_fragment(DiscOut in [[stage_in]], constant Uniforms &u [[buffer(0)]]) {
        float d = length(in.local);
        float cover = clamp(in.radius + 0.5 - d, 0.0, 1.0);
        float4 tint = float4(u.tint.rgb, 1.0);
        float4 color;
        if (in.depth < -0.1) {
            color = tint * (0.32 * cover);
        } else if (u.tint.a > 0.5) {
            color = float4(0.88 * cover);
        } else {
            color = tint * (0.85 * cover);
        }
        if (in.flare > 0.0) {
            float blur = 2.5 * u.geo.y;
            float lit = 0.55 * (1.0 - smoothstep(in.flare - 1.2 * blur, in.flare + 1.2 * blur, d));
            color = tint * lit + color * (1.0 - lit);
        }
        return color;
    }

    // The near cells again, in the colour of their glow.
    fragment float4 disc_glow_fragment(DiscOut in [[stage_in]], constant Draw &draw [[buffer(4)]]) {
        if (in.depth < -0.1) { discard_fragment(); }
        return draw.color * clamp(in.radius + 0.5 - length(in.local), 0.0, 1.0);
    }

    // A circle, an arc, a dashed circle or a dot: how far the pixel is from
    // the line, and from the nearest stretch of it that is drawn, which
    // rounds the ends.

    struct RingOut {
        float4 position [[position]];
        float2 local;
        float4 shape [[flat]];
        float4 arc [[flat]];
        float4 color [[flat]];
        float moved [[flat]];
    };

    vertex RingOut ring_vertex(
        uint vid [[vertex_id]], uint iid [[instance_id]], constant Uniforms &u [[buffer(0)]],
        const device Ring *rings [[buffer(5)]]
    ) {
        Ring ring = rings[iid];
        float2 corner = float2(float(vid & 1), float(vid >> 1)) * 2.0 - 1.0;
        RingOut out;
        out.local = corner * (ring.shape.z + ring.shape.w + 2.0);
        out.position = screen(ring.shape.xy + out.local, u);
        out.shape = ring.shape;
        out.arc = ring.arc;
        out.color = ring.color;
        out.moved = ring.more.x;
        return out;
    }

    fragment float4 ring_fragment(RingOut in [[stage_in]]) {
        const float turn = 6.283185307;
        float radius = in.shape.z;
        float off = abs(length(in.local) - radius);
        float past = 0.0;
        if (radius > 0.0 && (in.arc.y > 0.0 || in.arc.z > 0.0)) {
            float angle = atan2(in.local.y, in.local.x);
            float round = turn * radius;
            if (in.arc.y > 0.0) {
                float along = fmod(fmod(angle - in.arc.x, turn) + turn, turn) * radius;
                float length = in.arc.y * radius;
                past = along > length ? min(along - length, round - along) : 0.0;
            } else {
                float period = in.arc.z + in.arc.w;
                float along = fmod(fmod(angle, turn) + turn, turn) * radius + in.moved;
                float within = fmod(along, period);
                past = within > in.arc.z ? min(within - in.arc.z, period - within) : 0.0;
            }
        }
        float away = length(float2(off, past));
        return in.color * clamp(in.shape.w + 0.5 - away, 0.0, 1.0);
    }

    // The whole picture: blurring what glows, and laying it down.

    struct WholeOut { float4 position [[position]]; float2 at; };

    vertex WholeOut whole_vertex(uint vid [[vertex_id]]) {
        float2 corner = float2(float(vid & 1), float(vid >> 1));
        WholeOut out;
        out.at = corner;
        out.position = float4(corner.x * 2.0 - 1.0, 1.0 - corner.y * 2.0, 0.0, 1.0);
        return out;
    }

    fragment float4 blur_fragment(
        WholeOut in [[stage_in]], texture2d<float> source [[texture(0)]], constant Draw &draw [[buffer(4)]]
    ) {
        constexpr sampler nearest(filter::linear, address::clamp_to_edge);
        float2 step = draw.numbers.xy / float2(source.get_width(), source.get_height());
        float deviation = max(draw.numbers.z, 0.5);
        int reach = min(int(ceil(deviation * 2.5)), 24);
        float4 sum = float4(0.0);
        float weights = 0.0;
        for (int offset = -reach; offset <= reach; offset++) {
            float weight = exp(-0.5 * float(offset * offset) / (deviation * deviation));
            sum += source.sample(nearest, in.at + step * float(offset)) * weight;
            weights += weight;
        }
        return sum / weights;
    }

    fragment float4 lay_fragment(WholeOut in [[stage_in]], texture2d<float> source [[texture(0)]]) {
        constexpr sampler nearest(filter::nearest, address::clamp_to_edge);
        return source.sample(nearest, in.at);
    }
    """
}
#endif
