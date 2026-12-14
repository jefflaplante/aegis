#if canImport(Metal) && !os(watchOS)
import Metal
import QuartzCore
import SwiftUI

#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The avatar drawn by the GPU: a trial, asked for at launch with
/// `--metal-avatar`. The canvas avatar (`CoreView`) is what the app shows
/// without it, and what the watch, stills and tests always show.
///
/// Why. The canvas avatar builds several hundred curves again for every
/// frame, on the main thread, and the system flattens them into lines there
/// or beside it: a fifth of the main thread with the app sitting still.
/// Here the tangle's shape is given to the GPU once. A frame costs the app
/// the cells' positions (a few hundred, a few microseconds) and a handful
/// of numbers, worked out on a thread of the avatar's own at the display's
/// rate, and the main thread takes no part in it.
///
/// What it draws so far: the halo and inner glow, fibres, dendrites, cells
/// and their flares, turning, drifting and firing as the canvas avatar
/// does, in each phase's colour and pace. Not yet: fibres lit by a firing
/// cell and the signals along them, the rings, arcs and ripples of a
/// phase, the motes for work elsewhere, an event's ring.
struct CoreMetalAvatar: View {
    /// Asked for at launch, and there is a GPU to ask.
    static let enabled = ProcessInfo.processInfo.arguments.contains("--metal-avatar")
        && MTLCreateSystemDefaultDevice() != nil

    let phase: CorePhase
    let level: Double
    let paused: Bool

    var body: some View {
        CoreMetalHost(phase: phase, level: level, paused: paused)
            .aspectRatio(1, contentMode: .fit)
    }
}

// MARK: The view

#if os(macOS)
private struct CoreMetalHost: NSViewRepresentable {
    let phase: CorePhase
    let level: Double
    let paused: Bool

    func makeNSView(context: Context) -> CoreMetalSurface { CoreMetalSurface() }

    func updateNSView(_ view: CoreMetalSurface, context: Context) {
        view.set(phase: phase, level: level, paused: paused)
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

    func set(phase: CorePhase, level: Double, paused: Bool) {
        self.paused = paused
        renderer?.set(phase: phase, level: level)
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
    let phase: CorePhase
    let level: Double
    let paused: Bool

    func makeUIView(context: Context) -> CoreMetalSurface { CoreMetalSurface() }

    func updateUIView(_ view: CoreMetalSurface, context: Context) {
        view.set(phase: phase, level: level, paused: paused)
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

    func set(phase: CorePhase, level: Double, paused: Bool) {
        self.paused = paused
        renderer?.set(phase: phase, level: level)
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

/// Draws the avatar into a Metal layer, on a thread of its own, when the
/// display asks for a frame.
///
/// What the main thread says (the phase, the microphone level, the size)
/// is kept under a lock and read once a frame. Everything else here is
/// touched by the drawing thread only.
final class CoreMetalRenderer: NSObject, CAMetalDisplayLinkDelegate, @unchecked Sendable {
    /// Straight segments a curve is drawn with.
    static let segments = 16
    /// Frames whose numbers the GPU may still be reading.
    private static let ring = 3

    struct Uniforms {
        /// Width and height of the layer, then the avatar's centre, in pixels.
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
        /// then 0 for a fibre and 1 for a dendrite.
        var cells: SIMD4<UInt32>
        var c0: SIMD4<Float>
        var c1: SIMD4<Float>
        var c2: SIMD4<Float>
    }

    private struct Said {
        var phase = CorePhase.offline
        var level = 0.0
        var size = CGSize.zero
        var scale = 2.0
    }

    private let layer: CAMetalLayer
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let halo: MTLRenderPipelineState
    private let lines: MTLRenderPipelineState
    private let discs: MTLRenderPipelineState
    private let curves: MTLBuffer
    private let curveCount: Int
    private let uniformRing: [MTLBuffer]
    private let cellRing: [MTLBuffer]
    private var frame = 0

    private let lock = NSLock()
    private var said = Said()
    private var loop: CFRunLoop?
    private var stopped = false
    private var link: CAMetalDisplayLink?

    // The avatar's own clocks: the drawing thread's.
    private var clock = CoreClock()
    private var look: CoreLook?
    private var yaw = 0.0
    private var fire = 0.0

    init?(layer: CAMetalLayer) {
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
              let curves = device.makeBuffer(
                bytes: all, length: MemoryLayout<CurveGPU>.stride * all.count, options: .storageModeShared)
        else { return nil }
        var uniformRing: [MTLBuffer] = []
        var cellRing: [MTLBuffer] = []
        for _ in 0..<Self.ring {
            guard let uniforms = device.makeBuffer(length: MemoryLayout<Uniforms>.stride, options: .storageModeShared),
                  let cells = device.makeBuffer(
                    length: MemoryLayout<CellGPU>.stride * NeuralGeometry.cells.count, options: .storageModeShared)
            else { return nil }
            uniformRing.append(uniforms)
            cellRing.append(cells)
        }
        self.layer = layer
        self.device = device
        self.queue = queue
        self.halo = halo
        self.lines = lines
        self.discs = discs
        self.curves = curves
        curveCount = all.count
        self.uniformRing = uniformRing
        self.cellRing = cellRing
        super.init()
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.framebufferOnly = true
        layer.isOpaque = false
        layer.backgroundColor = nil
    }

    /// The shaders, built from their source when the avatar is first
    /// shown: the package is also built by tools that do not compile
    /// `.metal` files.
    static func library(on device: MTLDevice) -> MTLLibrary? {
        try? device.makeLibrary(source: CoreMetalShaders.source, options: nil)
    }

    /// Every fibre and dendrite of the tangle, as the GPU reads them.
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

    func set(phase: CorePhase, level: Double) {
        lock.lock()
        said.phase = phase
        said.level = level
        lock.unlock()
    }

    func set(size: CGSize, scale: Double, paused: Bool) {
        lock.lock()
        said.size = size
        said.scale = scale
        lock.unlock()
        let pixels = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        if pixels.width > 0, pixels.height > 0, layer.drawableSize != pixels {
            layer.contentsScale = scale
            layer.drawableSize = pixels
        }
        link?.isPaused = paused || pixels.width <= 0 || pixels.height <= 0
    }

    func start() {
        let link = CAMetalDisplayLink(metalLayer: layer)
        link.delegate = self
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
        draw(into: update.drawable, at: update.targetPresentationTimestamp)
    }

    private func draw(into drawable: CAMetalDrawable, at date: Double) {
        lock.lock()
        let said = said
        lock.unlock()
        let width = Double(drawable.texture.width)
        let height = Double(drawable.texture.height)
        guard width > 0, height > 0, said.size.width > 0, said.size.height > 0 else { return }

        // The same clocks as the canvas avatar's (CoreView.advance).
        let target = CoreLook.of(said.phase)
        let step = clock.advance(to: date)
        let time = clock.time
        let before = clock.gap > 1 ? target : (look ?? target)
        let look = before.eased(toward: target, by: 1 - exp(-step * 6))
        self.look = look
        yaw = (yaw + step * look.spin).truncatingRemainder(dividingBy: 2 * .pi)
        fire += step * look.rate

        let scale = said.scale
        let extentPoints = Double(min(said.size.width, said.size.height)) / 2
        let extent = extentPoints * scale
        let energy = look.energy(at: time, level: said.level)
        let pitch = 0.38 + 0.2 * sin(time * 0.27)
        let globe = extent * (0.66 + 0.06 * energy)
        let stroke = max(0.55, min(1.4, extentPoints / 95)) * scale
        let cx = width / 2 + sin(time * 41) * extent * 0.014 * look.shake
        let uniforms = Uniforms(
            view: SIMD4(Float(width), Float(height), Float(cx), Float(height / 2)),
            geo: SIMD4(Float(globe), Float(stroke), extentPoints > 56 ? 1 : 0, Float(0.25 * energy)),
            rot: SIMD4(Float(cos(yaw)), Float(sin(yaw)), Float(cos(pitch)), Float(sin(pitch))),
            tint: SIMD4(Float(look.red), Float(look.green), Float(look.blue), look.live > 0.5 ? 1 : 0),
            misc: SIMD4(Float(energy), Float(extent), 0, 0))

        frame = (frame + 1) % Self.ring
        let uniformBuffer = uniformRing[frame]
        uniformBuffer.contents().storeBytes(of: uniforms, as: Uniforms.self)

        // The cells drift and fire by their own rhythms: worked out here,
        // where the time is a Double. In the shader it would be a Float,
        // which after a day cannot tell one frame's time from the next.
        let cells = NeuralGeometry.cells
        let cellBuffer = cellRing[frame]
        let placed = cellBuffer.contents().bindMemory(to: CellGPU.self, capacity: cells.count)
        let drift = 0.03 + 0.05 * energy
        for (index, cell) in cells.enumerated() {
            let spike = sin(fire * cell.rate + cell.phase * 7)
            let burst = spike > 0 ? pow(spike, 14) * look.gain : 0
            placed[index] = CellGPU(
                placeFiring: SIMD4(
                    Float(cell.position.x + drift * sin(time * cell.rate + cell.phase)),
                    Float(cell.position.y + drift * cos(time * cell.rate * 0.8 + cell.phase * 1.7)),
                    Float(cell.position.z + drift * sin(time * cell.rate * 1.3 + cell.phase * 0.6)),
                    Float(burst)),
                size: SIMD4(Float(cell.size), 0, 0, 0))
        }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        guard let commands = queue.makeCommandBuffer(),
              let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        for index in 0...2 {
            let buffer = [uniformBuffer, cellBuffer, curves][index]
            encoder.setVertexBuffer(buffer, offset: 0, index: index)
        }
        encoder.setFragmentBuffer(uniformBuffer, offset: 0, index: 0)
        encoder.setRenderPipelineState(halo)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.setRenderPipelineState(lines)
        encoder.drawPrimitives(
            type: .triangleStrip, vertexStart: 0, vertexCount: (Self.segments + 1) * 2, instanceCount: curveCount)
        encoder.setRenderPipelineState(discs)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: cells.count)
        encoder.endEncoding()
        commands.present(drawable)
        commands.commit()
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

    // Fibres and dendrites: each a ribbon along its curve, one pixel wider
    // than the line on either side so its edge can fade.

    struct LineOut { float4 position [[position]]; float across; float half_width [[flat]]; float alpha [[flat]]; };

    vertex LineOut line_vertex(
        uint vid [[vertex_id]], uint iid [[instance_id]], constant Uniforms &u [[buffer(0)]],
        const device Cell *cells [[buffer(1)]], const device Curve *curves [[buffer(2)]]
    ) {
        Curve curve = curves[iid];
        float t = float(vid / 2) / \(CoreMetalRenderer.segments).0;
        float s = 1.0 - t;
        float side = (vid & 1) == 0 ? -1.0 : 1.0;
        float lift = u.geo.w;
        bool detailed = u.geo.z > 0.5;
        float3 a = cells[curve.cells.x].placeFiring.xyz;
        float2 point;
        float2 tangent;
        float width;
        float alpha;
        bool shown = true;
        if (curve.cells.z == 0) {
            // A fibre: an S between two cells, its two bends its own.
            float3 b = cells[curve.cells.y].placeFiring.xyz;
            float3 span = b - a;
            float3 p0 = place(a, u);
            float3 p1 = place(a + span / 3.0 + curve.c0.xyz, u);
            float3 p2 = place(a + span * (2.0 / 3.0) + curve.c1.xyz, u);
            float3 p3 = place(b, u);
            point = s * s * s * p0.xy + 3.0 * s * s * t * p1.xy + 3.0 * s * t * t * p2.xy + t * t * t * p3.xy;
            tangent = 3.0 * s * s * (p1.xy - p0.xy) + 6.0 * s * t * (p2.xy - p1.xy) + 3.0 * t * t * (p3.xy - p2.xy);
            float depth = (clamp(p0.z, -1.0, 1.0) + clamp(p3.z, -1.0, 1.0)) * 0.5;
            if (depth < -0.3) {
                width = 0.5; alpha = 0.13 + lift * 0.4; shown = detailed;
            } else if (depth < 0.25) {
                width = 0.75; alpha = 0.26 + lift;
            } else {
                width = 1.0; alpha = 0.5 + lift;
            }
        } else {
            // A dendrite: a crooked stub from its cell.
            float3 p0 = place(a + curve.c0.xyz, u);
            float3 p1 = place(a + curve.c2.xyz, u);
            float3 p2 = place(a + curve.c1.xyz, u);
            point = s * s * p0.xy + 2.0 * s * t * p1.xy + t * t * p2.xy;
            tangent = 2.0 * s * (p1.xy - p0.xy) + 2.0 * t * (p2.xy - p1.xy);
            shown = detailed;
            if (clamp(place(a, u).z, -1.0, 1.0) < 0.0) {
                width = 0.5; alpha = 0.12;
            } else {
                width = 0.6; alpha = 0.34 + lift;
            }
        }
        float reach = length(tangent);
        float2 normal = reach > 0.00001 ? float2(-tangent.y, tangent.x) / reach : float2(0.0, 1.0);
        LineOut out;
        out.half_width = 0.5 * width * u.geo.y;
        out.across = side * (out.half_width + 1.0);
        out.alpha = alpha;
        out.position = shown ? screen(point + normal * out.across, u) : float4(-2.0, -2.0, 0.0, 1.0);
        return out;
    }

    fragment float4 line_fragment(LineOut in [[stage_in]], constant Uniforms &u [[buffer(0)]]) {
        // How much of the pixel the line covers: a hairline never all of it.
        float cover = clamp(in.half_width + 0.5 - abs(in.across), 0.0, min(1.0, 2.0 * in.half_width));
        float alpha = in.alpha * cover;
        return float4(u.tint.rgb * alpha, alpha);
    }

    // Cell bodies: far ones small and dim, near ones white in a halo of the
    // phase's colour, firing ones under a flare.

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
        float glow = u.tint.a > 0.5 ? 3.5 * stroke : 0.5;
        float reach = max(out.radius + 2.5 * glow, out.flare + 4.0 * stroke) + 1.0;
        float2 corner = float2(float(vid & 1), float(vid >> 1)) * 2.0 - 1.0;
        out.local = corner * reach;
        out.position = screen(p.xy + out.local, u);
        return out;
    }

    fragment float4 disc_fragment(DiscOut in [[stage_in]], constant Uniforms &u [[buffer(0)]]) {
        float d = length(in.local);
        float stroke = u.geo.y;
        float cover = clamp(in.radius + 0.5 - d, 0.0, 1.0);
        bool live = u.tint.a > 0.5;
        float3 tint = u.tint.rgb;
        float4 color = float4(0.0);
        if (in.depth < -0.1) {
            color = float4(tint, 1.0) * (0.32 * cover);
        } else if (live) {
            float spread = 3.5 * stroke * 0.55;
            float away = max(d - in.radius, 0.0) / spread;
            float halo = 0.5 * exp(-away * away);
            color = float4(tint, 1.0) * halo;
            float body = 0.88 * cover;
            color = float4(body) + color * (1.0 - body);
        } else {
            color = float4(tint, 1.0) * (0.85 * cover);
        }
        if (in.flare > 0.0) {
            float blur = 2.5 * stroke;
            float lit = 0.55 * (1.0 - smoothstep(in.flare - 1.2 * blur, in.flare + 1.2 * blur, d));
            color = float4(tint, 1.0) * lit + color * (1.0 - lit);
        }
        return color;
    }
    """
}
#endif
