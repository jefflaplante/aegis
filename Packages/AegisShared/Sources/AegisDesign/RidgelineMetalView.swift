#if canImport(Metal) && canImport(QuartzCore) && !os(watchOS)
import Metal
import QuartzCore
import SwiftUI

/// Stacked spectrum lines drawn by the GPU: the Ridgeline tile.
///
/// Each row is one spectrum, the newest at the front (the bottom) and older
/// ones further back and higher up, every line hiding what is behind it.
/// The rows move back a little every frame, so the picture flows rather
/// than steps.
///
/// What the CPU does a frame: ask the source for its rows (a few thousand
/// numbers, copied into a buffer the GPU reads) and encode three draws.
/// Curves, their thickness and what hides what are the GPU's: the lines
/// are smoothed between bands in the vertex shader, and each row's filled
/// shape is written to the depth buffer only, so rows further back are cut
/// where nearer ones stand in front of them, whatever is behind the view.
public struct RidgelineView: View {
    let source: RidgelineSource
    let color: SIMD4<Float>
    let front: SIMD4<Float>
    let amplitude: Float
    let paused: Bool
    let blur: Bool
    let fullBleed: Bool
    let meter: RidgelineMeter?

    /// - Parameters:
    ///   - color: the lines, straight (not premultiplied) RGBA.
    ///   - front: the newest line.
    ///   - amplitude: how tall a full band stands, as a multiple of the
    ///     standard height.
    ///   - blur: a soft Gaussian blur under the lines, for a sense of
    ///     motion.
    ///   - fullBleed: the lines run to both edges, with no side margin.
    ///   - meter: told what each frame cost the CPU and the GPU.
    public init(
        source: RidgelineSource, color: SIMD4<Float>, front: SIMD4<Float>, amplitude: Float = 1, paused: Bool,
        blur: Bool = true, fullBleed: Bool = false, meter: RidgelineMeter? = nil
    ) {
        self.blur = blur
        self.fullBleed = fullBleed
        self.source = source
        self.color = color
        self.front = front
        self.amplitude = amplitude
        self.paused = paused
        self.meter = meter
    }

    /// Whether the GPU can draw it in this run: not under test, where a
    /// picture would be empty, and only where Metal can be set up.
    public static let available: Bool =
        NSClassFromString("XCTestCase") == nil && MTLCreateSystemDefaultDevice() != nil

    public var body: some View {
        RidgelineHost(
            source: source, style: .init(color: color, front: front, amplitude: amplitude, blur: blur, fullBleed: fullBleed), paused: paused, meter: meter)
    }
}

/// Where the rows come from. Asked once a frame, on the render thread:
/// it must be safe to call from there.
public protocol RidgelineSource: AnyObject, Sendable {
    func frame(at time: CFTimeInterval) -> RidgelineFrame
}

/// The rows to draw at one moment.
public struct RidgelineFrame {
    public var rows: Int
    public var bands: Int
    /// `rows * bands` values from 0 to 1: the oldest row first.
    public var values: [Float]
    /// How far, 0 to 1, the rows have moved towards the next one.
    public var scroll: Float

    public init(rows: Int, bands: Int, values: [Float], scroll: Float) {
        self.rows = rows
        self.bands = bands
        self.values = values
        self.scroll = scroll
    }
}

struct RidgelineStyle: Equatable {
    var color: SIMD4<Float>
    var front: SIMD4<Float>
    var amplitude: Float = 1
    var blur = false
    var fullBleed = false
}

// MARK: The view

/// The view: a Metal layer drawn on a thread of its own, paced by the
/// display, so a busy main thread (a long reply streaming in, the home
/// screen redrawing) never holds a frame back. The main thread only passes
/// on the style, the size and whether to draw.
#if os(macOS)
import AppKit
typealias RidgelinePlatformView = NSView
#else
import UIKit
typealias RidgelinePlatformView = UIView
#endif

final class RidgelineLayerView: RidgelinePlatformView {
    let renderer: RidgelineRenderer
    private let loop: RidgelineLoop
    private var metalLayer: CAMetalLayer { layer as! CAMetalLayer }

    init(renderer: RidgelineRenderer) {
        self.renderer = renderer
        loop = RidgelineLoop(renderer: renderer)
        super.init(frame: .zero)
        #if os(macOS)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        #else
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        #endif
        renderer.configure(metalLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    #if os(macOS)
    override func makeBackingLayer() -> CALayer { CAMetalLayer() }
    override var isFlipped: Bool { true }
    override func layout() {
        super.layout()
        resize()
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        resize()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        resize()
        if window == nil { loop.stop() } else { loop.start(from: self) }
    }
    private var scale: CGFloat { window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }
    #else
    override class var layerClass: AnyClass { CAMetalLayer.self }
    override func layoutSubviews() {
        super.layoutSubviews()
        resize()
    }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        resize()
        if window == nil { loop.stop() } else { loop.start(from: self) }
    }
    private var scale: CGFloat { window?.screen.scale ?? traitCollection.displayScale }
    #endif

    private func resize() {
        let scale = max(1, scale)
        metalLayer.contentsScale = scale
        let size = CGSize(width: max(1, bounds.width * scale), height: max(1, bounds.height * scale))
        if metalLayer.drawableSize != size { metalLayer.drawableSize = size }
        renderer.resize(size, scale: Float(scale))
    }

    /// Draws or stops; paused, the layer keeps its last picture.
    func setPaused(_ paused: Bool) { loop.setPaused(paused) }

    /// One frame now, even while paused (an amplitude drag on still lines).
    func drawOnce() { loop.drawOnce() }

    deinit { loop.stop() }
}

/// The render thread: a run loop of its own with the display's link on it.
final class RidgelineLoop: NSObject, @unchecked Sendable {
    private let renderer: RidgelineRenderer
    private var thread: Thread?
    private var runLoop: CFRunLoop?
    private var link: CADisplayLink?
    private var paused = true

    init(renderer: RidgelineRenderer) {
        self.renderer = renderer
    }

    /// Starts the thread and puts the view's display link on it (main thread).
    func start(from view: RidgelinePlatformView) {
        guard thread == nil else { return }
        let ready = DispatchSemaphore(value: 0)
        var loop: CFRunLoop?
        let thread = Thread {
            loop = CFRunLoopGetCurrent()
            // A source keeps the run loop alive until it is stopped.
            var context = CFRunLoopSourceContext()
            let keep = CFRunLoopSourceCreate(nil, 0, &context)
            CFRunLoopAddSource(CFRunLoopGetCurrent(), keep, .defaultMode)
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "aegis.ridgeline.render"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
        self.thread = thread
        runLoop = loop
        let proxy = LinkTarget(loop: self)
        #if os(macOS)
        let link = view.displayLink(target: proxy, selector: #selector(LinkTarget.tick(_:)))
        #else
        let link = CADisplayLink(target: proxy, selector: #selector(LinkTarget.tick(_:)))
        #endif
        let rate = Float(RidgelineRenderer.framesPerSecond)
        link.preferredFrameRateRange = CAFrameRateRange(minimum: rate, maximum: rate, preferred: rate)
        link.isPaused = paused
        self.link = link
        perform { link.add(to: .current, forMode: .default) }
    }

    func stop() {
        guard let runLoop else { return }
        let link = self.link
        self.link = nil
        thread = nil
        self.runLoop = nil
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.defaultMode.rawValue) {
            link?.invalidate()
            CFRunLoopStop(CFRunLoopGetCurrent())
        }
        CFRunLoopWakeUp(runLoop)
    }

    func setPaused(_ value: Bool) {
        guard value != paused else { return }
        paused = value
        let link = self.link
        perform { link?.isPaused = value }
    }

    func drawOnce() {
        let renderer = self.renderer
        perform { renderer.render(at: CACurrentMediaTime()) }
    }

    fileprivate func tick(_ link: CADisplayLink) {
        renderer.render(at: link.targetTimestamp)
    }

    /// Runs `work` on the render thread.
    private func perform(_ work: @escaping () -> Void) {
        guard let runLoop else { return }
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.defaultMode.rawValue, work)
        CFRunLoopWakeUp(runLoop)
    }

    /// The display link keeps its target: this keeps the loop weakly.
    private final class LinkTarget: NSObject {
        weak var loop: RidgelineLoop?
        init(loop: RidgelineLoop) { self.loop = loop }
        @objc func tick(_ link: CADisplayLink) { loop?.tick(link) }
    }
}

#if os(macOS)
private struct RidgelineHost: NSViewRepresentable {
    let source: RidgelineSource
    let style: RidgelineStyle
    let paused: Bool
    let meter: RidgelineMeter?

    func makeNSView(context: Context) -> NSView {
        guard let renderer = RidgelineRenderer() else { return NSView() }
        return RidgelineLayerView(renderer: renderer)
    }

    func updateNSView(_ view: NSView, context: Context) {
        guard let view = view as? RidgelineLayerView else { return }
        let changed = view.renderer.update(source: source, style: style, meter: meter)
        view.setPaused(paused)
        // Paused, the layer keeps its last picture: draw once when the
        // amplitude changes so a drag still shows.
        if paused, changed { view.drawOnce() }
    }

    static func dismantleNSView(_ view: NSView, coordinator: ()) {
        (view as? RidgelineLayerView)?.setPaused(true)
    }
}
#else
private struct RidgelineHost: UIViewRepresentable {
    let source: RidgelineSource
    let style: RidgelineStyle
    let paused: Bool
    let meter: RidgelineMeter?

    func makeUIView(context: Context) -> UIView {
        guard let renderer = RidgelineRenderer() else { return UIView() }
        return RidgelineLayerView(renderer: renderer)
    }

    func updateUIView(_ view: UIView, context: Context) {
        guard let view = view as? RidgelineLayerView else { return }
        let changed = view.renderer.update(source: source, style: style, meter: meter)
        view.setPaused(paused)
        if paused, changed { view.drawOnce() }
    }

    static func dismantleUIView(_ view: UIView, coordinator: ()) {
        (view as? RidgelineLayerView)?.setPaused(true)
    }
}
#endif

// MARK: The renderer

/// What the shaders read besides the rows. Laid out as the shader's `U`.
private struct RidgelineUniforms {
    var size: SIMD2<Float>
    var scroll: Float
    var spacing: Float
    var lift: Float
    var bottomPad: Float
    var sidePad: Float
    var halfWidth: Float
    var rows: UInt32
    var bands: UInt32
    var segments: UInt32
    var topPad: Float
    /// How bright a flat stretch of line is (0.3 normally; 0 hides it).
    var flatLight: Float
    var color: SIMD4<Float>
    var front: SIMD4<Float>
}

final class RidgelineRenderer: @unchecked Sendable {
    /// Frames a second: smooth enough for lines that drift, half the work
    /// of a full-rate display.
    static let framesPerSecond = 30
    /// Straight pieces each line is drawn with, across the whole width.
    static let segments = 192
    /// Points between rows, whatever the height.
    static let rowSpacing: Float = 4.2
    /// Frames whose rows the GPU may still be reading.
    private static let ring = 3

    /// The style of the frame being encoded (render thread, or the
    /// caller of `picture` and `measure`).
    var style = RidgelineStyle(color: SIMD4(0.36, 0.88, 1, 1), front: SIMD4(0.9, 0.98, 1, 1))

    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let fill: MTLRenderPipelineState
    private let line: MTLRenderPipelineState
    private let hides: MTLDepthStencilState
    private let hidden: MTLDepthStencilState
    /// Draws the frame's lines over a blurred copy of them.
    private let soften: MTLRenderPipelineState
    private let sampleCount: Int
    private var buffers: [MTLBuffer] = []
    private var next = 0
    private let inFlight = DispatchSemaphore(value: ring)

    init?(device: MTLDevice? = MTLCreateSystemDefaultDevice()) {
        guard let device, let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: RidgelineShaders.source, options: nil),
              let fillVertex = library.makeFunction(name: "ridgeFill"),
              let lineVertex = library.makeFunction(name: "ridgeLine"),
              let fragment = library.makeFunction(name: "ridgeColour"),
              let wholeVertex = library.makeFunction(name: "ridgeWhole"),
              let softFragment = library.makeFunction(name: "ridgeSoften") else { return nil }
        let samples = device.supportsTextureSampleCount(4) ? 4 : 1

        func pipeline(_ vertex: MTLFunction, writesColour: Bool) -> MTLRenderPipelineState? {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = vertex
            d.fragmentFunction = fragment
            d.rasterSampleCount = samples
            d.depthAttachmentPixelFormat = .depth32Float
            let c = d.colorAttachments[0]!
            c.pixelFormat = .bgra8Unorm
            if writesColour {
                // Premultiplied: the glow adds light, the line lies over it.
                c.isBlendingEnabled = true
                c.sourceRGBBlendFactor = .one
                c.sourceAlphaBlendFactor = .one
                c.destinationRGBBlendFactor = .oneMinusSourceAlpha
                c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            } else {
                c.writeMask = []
            }
            return try? device.makeRenderPipelineState(descriptor: d)
        }
        guard let fill = pipeline(fillVertex, writesColour: false),
              let line = pipeline(lineVertex, writesColour: true) else { return nil }
        let soft = MTLRenderPipelineDescriptor()
        soft.vertexFunction = wholeVertex
        soft.fragmentFunction = softFragment
        soft.colorAttachments[0].pixelFormat = .bgra8Unorm
        guard let soften = try? device.makeRenderPipelineState(descriptor: soft) else { return nil }

        let write = MTLDepthStencilDescriptor()
        write.depthCompareFunction = .less
        write.isDepthWriteEnabled = true
        let test = MTLDepthStencilDescriptor()
        test.depthCompareFunction = .lessEqual
        test.isDepthWriteEnabled = false
        guard let hides = device.makeDepthStencilState(descriptor: write),
              let hidden = device.makeDepthStencilState(descriptor: test) else { return nil }

        self.device = device
        self.queue = queue
        self.fill = fill
        self.line = line
        self.hides = hides
        self.hidden = hidden
        self.soften = soften
        sampleCount = samples
    }

    // What the main thread sets and the render thread reads.
    private let stateLock = NSLock()
    private var currentSource: RidgelineSource?
    private var currentStyle = RidgelineStyle(color: SIMD4(0.36, 0.88, 1, 1), front: SIMD4(0.9, 0.98, 1, 1))
    private var currentMeter: RidgelineMeter?
    private var drawableSize = CGSize.zero
    private var scale: Float = 2
    private weak var layer: CAMetalLayer?
    // Render thread only: the multisampled colour and the depth, kept
    // while the size stays.
    // The lines before the blur, when there is one.
    private var targets: (size: CGSize, colour: MTLTexture?, depth: MTLTexture, scene: MTLTexture)?

    func configure(_ layer: CAMetalLayer) {
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.framebufferOnly = true
        layer.isOpaque = false
        layer.maximumDrawableCount = 3
        layer.allowsNextDrawableTimeout = true
        stateLock.lock()
        self.layer = layer
        stateLock.unlock()
    }

    /// Main thread. True when the style changed.
    @discardableResult
    func update(source: RidgelineSource, style: RidgelineStyle, meter: RidgelineMeter?) -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        let changed = style != currentStyle
        currentSource = source
        currentStyle = style
        currentMeter = meter
        return changed
    }

    func resize(_ size: CGSize, scale: Float) {
        stateLock.lock()
        drawableSize = size
        self.scale = scale
        stateLock.unlock()
    }

    /// One frame for display time `time`, on the render thread.
    func render(at time: CFTimeInterval) {
        stateLock.lock()
        let source = currentSource, style = currentStyle, meter = currentMeter
        let size = drawableSize, scale = self.scale, layer = self.layer
        stateLock.unlock()
        guard let source, let layer, size.width > 1, size.height > 1 else { return }
        self.style = style
        // CPU time on this thread only: waiting for a drawable or for the
        // GPU to free a buffer costs no CPU and is not counted.
        let started = meter == nil ? 0 : RidgelineMeter.threadCPUMs()
        let frame = source.frame(at: time)
        guard frame.values.count >= max(1, frame.rows) * max(2, frame.bands) else { return }

        inFlight.wait()
        guard let drawable = layer.nextDrawable(),
              let pass = pass(for: drawable.texture),
              let commands = queue.makeCommandBuffer(),
              let encoder = commands.makeRenderCommandEncoder(descriptor: pass),
              encode(frame, into: encoder, size: CGSize(width: drawable.texture.width, height: drawable.texture.height), scale: scale),
              !style.blur || soften(targets!.scene, into: drawable.texture, commands: commands, scale: scale)
        else {
            inFlight.signal()
            return
        }
        commands.present(drawable)
        let semaphore = inFlight
        commands.addCompletedHandler { done in
            semaphore.signal()
            if let meter, done.gpuEndTime > done.gpuStartTime {
                meter.gpu(ms: (done.gpuEndTime - done.gpuStartTime) * 1000)
            }
        }
        commands.commit()
        if let meter { meter.frame(cpuMs: RidgelineMeter.threadCPUMs() - started) }
    }

    /// Where the depth and the samples are kept. Neither outlives the pass
    /// that draws them (cleared, then resolved or dropped), so on Apple's
    /// own graphics they need no memory: at four samples they were most of
    /// what a band of Ridgeline held, drawn or not.
    private var passOnly: MTLStorageMode {
        #if targetEnvironment(simulator)
        // The simulator's Metal is not sure to have such textures.
        return .private
        #else
        return device.supportsFamily(.apple2) ? .memoryless : .private
        #endif
    }

    /// A pass that draws multisampled and resolves into `texture`.
    private func pass(for texture: MTLTexture) -> MTLRenderPassDescriptor? {
        let size = CGSize(width: texture.width, height: texture.height)
        if targets?.size != size {
            let depth = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .depth32Float, width: texture.width, height: texture.height, mipmapped: false)
            depth.usage = [.renderTarget]
            depth.storageMode = passOnly
            var colour: MTLTexture?
            if sampleCount > 1 {
                let c = MTLTextureDescriptor.texture2DDescriptor(
                    pixelFormat: .bgra8Unorm, width: texture.width, height: texture.height, mipmapped: false)
                c.usage = [.renderTarget]
                c.storageMode = passOnly
                c.textureType = .type2DMultisample
                c.sampleCount = sampleCount
                colour = device.makeTexture(descriptor: c)
                depth.textureType = .type2DMultisample
                depth.sampleCount = sampleCount
                guard colour != nil else { return nil }
            }
            let scene = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .bgra8Unorm, width: texture.width, height: texture.height, mipmapped: false)
            scene.usage = [.renderTarget, .shaderRead]
            scene.storageMode = .private
            guard let depthTexture = device.makeTexture(descriptor: depth),
                  let sceneTexture = device.makeTexture(descriptor: scene) else { return nil }
            targets = (size, colour, depthTexture, sceneTexture)
        }
        guard let targets else { return nil }
        let texture = style.blur ? targets.scene : texture
        let pass = MTLRenderPassDescriptor()
        if let colour = targets.colour {
            pass.colorAttachments[0].texture = colour
            pass.colorAttachments[0].resolveTexture = texture
            pass.colorAttachments[0].storeAction = .multisampleResolve
        } else {
            pass.colorAttachments[0].texture = texture
            pass.colorAttachments[0].storeAction = .store
        }
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.depthAttachment.texture = targets.depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare
        return pass
    }

    /// What drawing `count` frames off screen costs, `width` by `height`
    /// pixels at 4x MSAA like the view: the CPU to encode each (on this
    /// thread) and the GPU to draw it. For the cost test; nothing is read
    /// back.
    func measure(_ frames: (Int) -> RidgelineFrame, width: Int, height: Int, count: Int, scale: Float = 2) -> RidgelineMeter.Reading? {
        guard let (pass, scene) = offscreen(width: width, height: height),
              let out = blank(width: width, height: height) else { return nil }
        let meter = RidgelineMeter()
        _ = meter.take()
        let semaphore = inFlight
        var last: MTLCommandBuffer?
        for i in 0..<count {
            let frame = frames(i)
            semaphore.wait()
            let started = RidgelineMeter.threadCPUMs()
            guard let commands = queue.makeCommandBuffer(),
                  let encoder = commands.makeRenderCommandEncoder(descriptor: pass),
                  encode(frame, into: encoder, size: CGSize(width: width, height: height), scale: scale),
                  !style.blur || soften(scene, into: out, commands: commands, scale: scale) else {
                semaphore.signal()
                return nil
            }
            commands.addCompletedHandler { done in
                if done.gpuEndTime > done.gpuStartTime { meter.gpu(ms: (done.gpuEndTime - done.gpuStartTime) * 1000) }
                semaphore.signal()
            }
            commands.commit()
            meter.frame(cpuMs: RidgelineMeter.threadCPUMs() - started)
            last = commands
        }
        last?.waitUntilCompleted()
        // The last completion handler may still be running.
        for _ in 0..<Self.ring { semaphore.wait() }
        for _ in 0..<Self.ring { semaphore.signal() }
        return meter.take()
    }

    /// One frame as a picture `width` by `height` pixels, on a clear
    /// background: for stills and tests.
    func picture(_ frame: RidgelineFrame, width: Int, height: Int, scale: Float = 2) -> CGImage? {
        guard let (pass, scene) = offscreen(width: width, height: height),
              let blurred = blank(width: width, height: height),
              let commands = queue.makeCommandBuffer(),
              let encoder = commands.makeRenderCommandEncoder(descriptor: pass),
              encode(frame, into: encoder, size: CGSize(width: width, height: height), scale: scale),
              !style.blur || soften(scene, into: blurred, commands: commands, scale: scale) else { return nil }
        let out = style.blur ? blurred : scene
        commands.commit()
        commands.waitUntilCompleted()

        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        out.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    private func blank(width: Int, height: Int) -> MTLTexture? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .shared
        return device.makeTexture(descriptor: d)
    }

    /// Draws `scene` into `target` over a Gaussian-blurred copy of itself:
    /// a soft halo, stretched a little up and down, the way the rows move.
    private func soften(_ scene: MTLTexture, into target: MTLTexture, commands: MTLCommandBuffer, scale: Float) -> Bool {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return false }
        encoder.setRenderPipelineState(soften)
        encoder.setFragmentTexture(scene, index: 0)
        // Sigma in pixels: a point across, two up and down.
        var sigma = SIMD2<Float>(0.9 * scale, 1.8 * scale)
        encoder.setFragmentBytes(&sigma, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        return true
    }

    /// A pass drawing off screen like the view does, and the texture the
    /// picture ends up in.
    private func offscreen(width: Int, height: Int) -> (MTLRenderPassDescriptor, MTLTexture)? {
        let colour = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        colour.usage = [.renderTarget]
        colour.storageMode = passOnly
        colour.textureType = sampleCount > 1 ? .type2DMultisample : .type2D
        colour.sampleCount = sampleCount
        let resolved = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        resolved.usage = [.renderTarget, .shaderRead]
        resolved.storageMode = .shared
        let depth = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .depth32Float, width: width, height: height, mipmapped: false)
        depth.usage = [.renderTarget]
        depth.storageMode = passOnly
        depth.textureType = colour.textureType
        depth.sampleCount = sampleCount
        guard let target = device.makeTexture(descriptor: colour),
              let out = device.makeTexture(descriptor: resolved),
              let depthTexture = device.makeTexture(descriptor: depth) else { return nil }
        let pass = MTLRenderPassDescriptor()
        if sampleCount > 1 {
            pass.colorAttachments[0].texture = target
            pass.colorAttachments[0].resolveTexture = out
            pass.colorAttachments[0].storeAction = .multisampleResolve
        } else {
            pass.colorAttachments[0].texture = out
            pass.colorAttachments[0].storeAction = .store
        }
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.depthAttachment.texture = depthTexture
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare
        return (pass, out)
    }

    /// Encodes the three draws of a frame and ends the encoder. False when
    /// there is nothing to draw (the encoder is ended all the same).
    private func encode(_ frame: RidgelineFrame, into encoder: MTLRenderCommandEncoder, size: CGSize, scale: Float) -> Bool {
        let rows = max(1, frame.rows), bands = max(2, frame.bands)
        let bytes = rows * bands * MemoryLayout<Float>.stride
        guard frame.values.count >= rows * bands, let buffer = buffer(bytes: bytes) else {
            encoder.endEncoding()
            return false
        }
        frame.values.withUnsafeBytes { raw in
            buffer.contents().copyMemory(from: raw.baseAddress!, byteCount: bytes)
        }

        let w = Float(size.width), h = Float(size.height)
        // A full-scale band stands this many rows tall.
        let reach: Float = 6
        let top = h * 0.06, bottom = h * 0.07
        // Rows keep their spacing: a taller view shows more of them (as
        // far back as the history goes) rather than spreading them out.
        let spacing = Self.rowSpacing * scale
        let fits = Int(((h - top - bottom) / spacing - reach).rounded(.down)) + 1
        let drawn = min(rows, max(8, fits))
        let skip = rows - drawn
        var u = RidgelineUniforms(
            size: SIMD2(w, h), scroll: min(1, max(0, frame.scroll)), spacing: spacing,
            lift: spacing * reach * max(0.05, style.amplitude),
            bottomPad: bottom, sidePad: style.fullBleed ? 0 : w * 0.06, halfWidth: max(0.6, 0.75 * scale),
            rows: UInt32(drawn), bands: UInt32(bands), segments: UInt32(Self.segments),
            topPad: top, flatLight: style.fullBleed ? 0.14 : 0.3,
            color: style.color, front: style.front)
        let vertices = (Self.segments + 1) * 2

        // The newest `drawn` rows: the oldest are first in the buffer.
        encoder.setVertexBuffer(buffer, offset: skip * bands * MemoryLayout<Float>.stride, index: 0)
        encoder.setVertexBytes(&u, length: MemoryLayout<RidgelineUniforms>.stride, index: 1)

        // Each row's shape, into the depth buffer only.
        encoder.setRenderPipelineState(fill)
        encoder.setDepthStencilState(hides)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: vertices, instanceCount: rows)

        // A wide faint glow, then the line, where no nearer shape covers it.
        encoder.setRenderPipelineState(line)
        encoder.setDepthStencilState(hidden)
        var glow = SIMD2<Float>(4, 0.14)
        encoder.setVertexBytes(&glow, length: MemoryLayout<SIMD2<Float>>.stride, index: 2)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: vertices, instanceCount: drawn)
        var sharp = SIMD2<Float>(1, 1)
        encoder.setVertexBytes(&sharp, length: MemoryLayout<SIMD2<Float>>.stride, index: 2)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: vertices, instanceCount: rows)
        encoder.endEncoding()
        return true
    }

    private func buffer(bytes: Int) -> MTLBuffer? {
        if buffers.count < Self.ring || buffers[next].length < bytes {
            guard let made = device.makeBuffer(length: bytes, options: .storageModeShared) else { return nil }
            if buffers.count < Self.ring { buffers.append(made) } else { buffers[next] = made }
        }
        let index = min(next, buffers.count - 1)
        next = (next + 1) % Self.ring
        return buffers[index]
    }
}

enum RidgelineShaders {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct U {
        float2 size;
        float scroll;
        float spacing;
        float lift;
        float bottomPad;
        float sidePad;
        float halfWidth;
        uint rows;
        uint bands;
        uint segments;
        float topPad;
        float flatLight;
        float4 color;
        float4 front;
    };

    struct VOut {
        float4 position [[position]];
        float4 colour;
    };

    static float band(device const float* v, constant U& u, uint row, int i) {
        i = clamp(i, 0, int(u.bands) - 1);
        return v[row * u.bands + uint(i)];
    }

    // The row's height at x (0 to 1 across), smoothed between bands
    // (Catmull-Rom) and laid down flat towards both sides.
    static float height(device const float* v, constant U& u, uint row, float x) {
        float f = x * float(u.bands - 1);
        int i = int(floor(f));
        float t = f - float(i);
        float p0 = band(v, u, row, i - 1), p1 = band(v, u, row, i);
        float p2 = band(v, u, row, i + 1), p3 = band(v, u, row, i + 2);
        float t2 = t * t, t3 = t2 * t;
        float c = 0.5 * (2.0 * p1 + (p2 - p0) * t + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2
                         + (3.0 * p1 - p0 - 3.0 * p2 + p3) * t3);
        float taper = smoothstep(0.0, 0.12, x) * smoothstep(1.0, 0.88, x);
        return max(c, 0.0) * taper;
    }

    // How many rows back from the front: the newest row is between 0 and 1.
    static float age(constant U& u, uint row) { return float(u.rows - 1 - row) + u.scroll; }

    static float baseline(constant U& u, uint row) { return u.size.y - u.bottomPad - age(u, row) * u.spacing; }

    // How high the line stands above its baseline: the band's height
    // times the lift, eased into the room above the row so a tall peak
    // bends over below the top instead of being cut off there.
    static float rise(device const float* v, constant U& u, uint row, float x) {
        float room = max(1.0, baseline(u, row) - u.topPad);
        float want = height(v, u, row, x) * u.lift;
        return room * (1.0 - exp(-want / room));
    }

    static float2 at(device const float* v, constant U& u, uint row, float x) {
        float px = u.sidePad + x * (u.size.x - 2.0 * u.sidePad);
        return float2(px, baseline(u, row) - rise(v, u, row, x));
    }

    static float depth(constant U& u, uint row) { return clamp(age(u, row) / float(u.rows + 2), 0.0, 1.0); }

    static float4 clip(constant U& u, float2 p, float z) {
        return float4(p.x / u.size.x * 2.0 - 1.0, 1.0 - p.y / u.size.y * 2.0, z, 1.0);
    }

    // The shape under a row's line, down to a little under its baseline:
    // what hides the rows behind it.
    vertex VOut ridgeFill(uint vid [[vertex_id]], uint row [[instance_id]],
                          device const float* v [[buffer(0)]], constant U& u [[buffer(1)]]) {
        float x = float(vid / 2) / float(u.segments);
        float2 p = at(v, u, row, x);
        if (vid % 2 == 1) { p.y = baseline(u, row) + u.spacing * 0.6; }
        VOut o;
        o.position = clip(u, p, depth(u, row));
        o.colour = float4(0.0);
        return o;
    }

    // The line: a strip a few pixels wide along the curve. look.x widens
    // it, look.y scales its light (the glow is wide and faint).
    vertex VOut ridgeLine(uint vid [[vertex_id]], uint row [[instance_id]],
                          device const float* v [[buffer(0)]], constant U& u [[buffer(1)]],
                          constant float2& look [[buffer(2)]]) {
        float dx = 1.0 / float(u.segments);
        float x = float(vid / 2) * dx;
        float side = (vid % 2 == 0) ? -1.0 : 1.0;
        float2 p = at(v, u, row, x);
        float2 a = at(v, u, row, max(0.0, x - dx));
        float2 b = at(v, u, row, min(1.0, x + dx));
        float2 d = b - a;
        float2 t = length(d) > 0.0001 ? normalize(d) : float2(1.0, 0.0);
        float2 n = float2(-t.y, t.x);
        p += n * side * u.halfWidth * look.x;

        float ag = age(u, row);
        // Fainter further back, faded out at the very back and in at the front.
        float light = (1.0 - 0.7 * ag / float(u.rows))
                    * smoothstep(float(u.rows), float(u.rows) - 2.5, ag)
                    * smoothstep(0.0, 1.0, ag);
        // Faint where the line lies flat, brighter where it stands up,
        // and fading out again as a peak nears the top.
        float up = rise(v, u, row, x) / max(1.0, u.lift);
        light *= u.flatLight + (1.0 - u.flatLight) * smoothstep(0.0, 0.25, up);
        float topFade = max(1.0, u.size.y * 0.18);
        light *= smoothstep(u.topPad * 0.5, u.topPad * 0.5 + topFade, p.y);
        float4 c = mix(u.color, u.front, clamp(1.6 - ag, 0.0, 1.0));
        float alpha = clamp(light * look.y, 0.0, 1.0) * c.a;

        VOut o;
        o.position = clip(u, p, max(0.0, depth(u, row) - 0.0005));
        o.colour = float4(c.rgb * alpha, alpha);
        return o;
    }

    fragment float4 ridgeColour(VOut in [[stage_in]]) { return in.colour; }

    // One triangle over the whole target, for the blur.
    struct Whole { float4 position [[position]]; };
    vertex Whole ridgeWhole(uint vid [[vertex_id]]) {
        float2 p = float2((vid << 1) & 2, vid & 2);
        Whole o;
        o.position = float4(p * 2.0 - 1.0, 0.0, 1.0);
        return o;
    }

    // The lines over a Gaussian blur of themselves (premultiplied).
    fragment float4 ridgeSoften(Whole in [[stage_in]], texture2d<float> scene [[texture(0)]],
                                constant float2& sigma [[buffer(0)]]) {
        constexpr sampler s(address::clamp_to_zero, filter::linear);
        float2 size = float2(scene.get_width(), scene.get_height());
        float2 uv = in.position.xy / size;
        float4 sharp = scene.sample(s, uv);
        float4 sum = float4(0.0);
        float total = 0.0;
        for (int j = -3; j <= 3; j++) {
            for (int i = -2; i <= 2; i++) {
                float2 o = float2(i, j) * sigma * 0.75;
                float wgt = exp(-0.5 * (float(i * i) * 0.5625 + float(j * j) * 0.5625));
                sum += scene.sample(s, uv + o / size) * wgt;
                total += wgt;
            }
        }
        float4 blurred = sum / total;
        // The sharp lines, with a soft glow of the blur under them.
        return clamp(sharp * 0.8 + blurred * 0.55, 0.0, 1.0);
    }
    """
}
#endif
