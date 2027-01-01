#if canImport(Metal) && !os(watchOS)
import CoreGraphics
import Foundation
import Metal
import simd

/// What every moving figure on screen shares: the body on the graphics
/// chip and the programs that draw it. Made once, away from the main
/// thread, when the first one is shown.
final class FigureEngine: @unchecked Sendable {
    static let shared = Task.detached(priority: .userInitiated) { () throws -> FigureEngine in
        guard let guide = ExerciseGuide.shared else { throw ExerciseGuide.Failure.notAGuide }
        return try FigureEngine(guide)
    }

    static let samples = 4
    static let color = MTLPixelFormat.bgra8Unorm, depth = MTLPixelFormat.depth32Float, light = MTLPixelFormat.r8Unorm

    let guide: ExerciseGuide
    let device: MTLDevice
    let queue: MTLCommandQueue
    fileprivate let vertices: MTLBuffer, indices: MTLBuffer, count: Int
    fileprivate let body: MTLRenderPipelineState, edge: MTLRenderPipelineState, mask: MTLRenderPipelineState
    fileprivate let gear: MTLRenderPipelineState, gearEdge: MTLRenderPipelineState, gearMask: MTLRenderPipelineState
    fileprivate let clear: MTLRenderPipelineState, clearEdge: MTLRenderPipelineState
    fileprivate let blur: MTLRenderPipelineState, add: MTLRenderPipelineState
    fileprivate let near: MTLDepthStencilState, always: MTLDepthStencilState

    init(_ guide: ExerciseGuide) throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { throw ExerciseGuide.Failure.noMetal }
        self.guide = guide
        (self.device, self.queue) = (device, queue)
        let figure = try Figure(guide.block(guide.figure.block), guide.figure)
        let vertices = figure.vertices.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) }
        let indices = figure.indices.withUnsafeBytes { device.makeBuffer(bytes: $0.baseAddress!, length: $0.count) }
        guard let vertices, let indices else { throw ExerciseGuide.Failure.noMetal }
        (self.vertices, self.indices, count) = (vertices, indices, figure.indices.count)

        // Built from its source, as the avatar's is: the package is also
        // built by tools that do not compile `.metal` files.
        let library = try device.makeLibrary(source: FigureShaders.source, options: nil)
        func pipeline(_ vertex: String, _ fragment: String, glow: Bool = false, blend: (MTLBlendFactor, MTLBlendFactor)? = nil, depth: Bool = true) throws
            -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: vertex)
            d.fragmentFunction = library.makeFunction(name: fragment)
            d.rasterSampleCount = glow ? 1 : Self.samples
            d.colorAttachments[0].pixelFormat = glow ? Self.light : Self.color
            if depth { d.depthAttachmentPixelFormat = Self.depth }
            if let blend {
                let c = d.colorAttachments[0]!
                c.isBlendingEnabled = true
                (c.sourceRGBBlendFactor, c.destinationRGBBlendFactor) = blend
                (c.sourceAlphaBlendFactor, c.destinationAlphaBlendFactor) = (.one, .oneMinusSourceAlpha)
            }
            return try device.makeRenderPipelineState(descriptor: d)
        }
        body = try pipeline("figure_body", "figure_skin")
        edge = try pipeline("figure_body", "figure_line")
        mask = try pipeline("figure_body", "figure_mask", glow: true)
        gear = try pipeline("figure_gear", "figure_skin")
        gearEdge = try pipeline("figure_gear", "figure_line")
        gearMask = try pipeline("figure_gear", "figure_mask", glow: true)
        let over = (MTLBlendFactor.sourceAlpha, MTLBlendFactor.oneMinusSourceAlpha)
        clear = try pipeline("figure_gear", "figure_clear", blend: over)
        clearEdge = try pipeline("figure_gear", "figure_clear_line", blend: over)
        blur = try pipeline("figure_sheet", "figure_blur", glow: true, depth: false)
        add = try pipeline("figure_sheet", "figure_add", blend: (.one, .oneMinusSourceColor))
        let d = MTLDepthStencilDescriptor()
        d.depthCompareFunction = .lessEqual
        d.isDepthWriteEnabled = true
        let n = MTLDepthStencilDescriptor()
        n.depthCompareFunction = .always
        guard let near = device.makeDepthStencilState(descriptor: d), let always = device.makeDepthStencilState(descriptor: n) else {
            throw ExerciseGuide.Failure.noMetal
        }
        (self.near, self.always) = (near, always)
    }

    /// Kept between the thumbs: a movement read once is not read again
    /// while it is on screen somewhere.
    private let motions = NSCache<NSString, Held>()
    private final class Held { let value: FigureMotion; init(_ value: FigureMotion) { self.value = value } }

    func motion(_ move: ExerciseGuide.Move) throws -> FigureMotion {
        if let held = motions.object(forKey: move.key as NSString) { return held.value }
        let motion = try FigureMotion(move, in: guide)
        motions.setObject(Held(motion), forKey: move.key as NSString)
        return motion
    }
}

/// One exercise's figure, ready to be drawn at any time of its repetition
/// and from any side. The borders are lines on the skin itself and the
/// outline is a shell round it: nothing is found anew from frame to
/// frame, so nothing trembles.
@MainActor
final class FigureScene {
    private struct Frame {
        var view: simd_float4x4, projection: simd_float4x4
        var res: SIMD2<Float>, dp: Float, mpp: Float
    }
    private struct Draw { var model = matrix_identity_float4x4, wide: Float = 0, back: Float = 0, pad = SIMD2<Float>() }
    private struct Place { var low: SIMD4<Float> }
    private struct Piece { let part: FigureMotion.Part, start: Int, count: Int }
    private struct Targets { let color: MTLTexture, depth: MTLTexture, light: [MTLTexture], lightDepth: MTLTexture, size: SIMD2<Int>, soft: SIMD2<Int> }

    static let background = FigureColor.srgb(0x080E17)
    private static let angle: Float = 25 * .pi / 180

    let engine: FigureEngine
    let motion: FigureMotion
    /// Seconds into the repetition, and how far it is turned by hand.
    var time: Double = 0
    var turn: Float = 0
    private let pieces: [Piece]
    private let points: MTLBuffer?, triangles: MTLBuffer?
    private let bones: [MTLBuffer]
    private var turnBuffer = 0
    private var targets: Targets?
    private let jobs: [UInt8]

    init(_ engine: FigureEngine, _ motion: FigureMotion) throws {
        self.engine = engine
        self.motion = motion
        jobs = FigureWork(motion.move).table(engine.guide.figure)
        var points: [Float] = [], triangles: [UInt32] = [], pieces: [Piece] = []
        for part in motion.parts {
            let shape = FigureShape(part), first = UInt32(points.count / 6)
            pieces.append(Piece(part: part, start: triangles.count * 4, count: shape.triangles.count))
            for (p, n) in zip(shape.points, shape.normals) { points += [p.x, p.y, p.z, n.x, n.y, n.z] }
            triangles += shape.triangles.map { $0 + first }
        }
        self.pieces = pieces
        self.points = points.isEmpty ? nil : engine.device.makeBuffer(bytes: points, length: points.count * 4)
        self.triangles = triangles.isEmpty ? nil : engine.device.makeBuffer(bytes: triangles, length: triangles.count * 4)
        // One more than the frames that can be under way.
        bones = (0..<3).compactMap { _ in engine.device.makeBuffer(length: engine.guide.figure.joints.count * 64, options: .storageModeShared) }
        guard bones.count == 3, pieces.isEmpty || self.points != nil && self.triangles != nil else { throw ExerciseGuide.Failure.noMetal }
    }

    private func texture(_ format: MTLPixelFormat, _ size: SIMD2<Int>, samples: Int = 1, read: Bool = false) -> MTLTexture? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: size.x, height: size.y, mipmapped: false)
        if samples > 1 {
            d.textureType = .type2DMultisample
            d.sampleCount = samples
        }
        d.usage = read ? [.renderTarget, .shaderRead] : .renderTarget
        // What only lives within a frame needs no memory of its own.
        #if os(iOS) && !targetEnvironment(simulator)
        d.storageMode = read ? .private : .memoryless
        #else
        d.storageMode = .private
        #endif
        return engine.device.makeTexture(descriptor: d)
    }

    private func targets(_ size: SIMD2<Int>, _ soft: SIMD2<Int>) -> Targets? {
        if let targets, targets.size == size, targets.soft == soft { return targets }
        guard let color = texture(FigureEngine.color, size, samples: FigureEngine.samples),
              let depth = texture(FigureEngine.depth, size, samples: FigureEngine.samples),
              let a = texture(FigureEngine.light, soft, read: true), let b = texture(FigureEngine.light, soft, read: true),
              let lightDepth = texture(FigureEngine.depth, soft)
        else { return nil }
        targets = Targets(color: color, depth: depth, light: [a, b], lightDepth: lightDepth, size: size, soft: soft)
        return targets
    }

    /// Draws into `target`, which stands for a view `size` points large.
    /// `done` is called on any thread.
    func draw(into target: MTLTexture, points size: SIMD2<Float>, present: MTLDrawable? = nil, done: (@Sendable () -> Void)? = nil) -> Bool {
        let pixels = SIMD2(target.width, target.height)
        let soft = SIMD2(max(8, Int(size.x / 1.5)), max(8, Int(size.y / 1.5)))
        guard let targets = targets(pixels, soft), let commands = engine.queue.makeCommandBuffer() else { return false }

        // The camera looks at the middle of the movement from its side.
        let move = motion.move, aspect = size.x / max(1, size.y)
        let middle = SIMD3(move.mid[0], move.mid[1], move.mid[2])
        let far = max(move.size[0], move.size[1] / aspect) / 2 / tan(Self.angle / 2)
        let lift = move.tilt == 0 ? 0.06 : move.tilt, yaw = move.turn + turn
        let eye = middle + far * SIMD3(sin(yaw) * cos(lift), sin(lift), cos(yaw) * cos(lift))
        var frame = Frame(
            view: Self.look(from: eye, at: middle), projection: Self.lens(Self.angle, aspect),
            res: SIMD2(Float(pixels.x), Float(pixels.y)), dp: Float(pixels.y) / max(1, size.y),
            mpp: 2 * tan(Self.angle / 2) / Float(pixels.y))

        let pose = motion.pose(at: time)
        turnBuffer = (turnBuffer + 1) % bones.count
        let bone = bones[turnBuffer]
        pose.bones.withUnsafeBytes { bone.contents().copyMemory(from: $0.baseAddress!, byteCount: min($0.count, bone.length)) }

        // What stands before the body is clear, so it hides nothing.
        let clear = zip(pieces, pose.parts).map { piece, matrix -> Bool in
            let p = piece.part
            guard p.glass != nil || (p.t != "ball" && (p.t == "link" ? p.s[0] > 0.01 : FigureShape.extent(p) > 0.12)) else { return false }
            let c = matrix.columns.3
            return simd_distance(SIMD3(c.x, c.y, c.z), eye) < far - (p.glass != nil ? 0 : 0.12)
        }

        func draw(_ e: MTLRenderCommandEncoder, _ state: MTLRenderPipelineState, wide: Float = 0, back: Float = 0) {
            e.setRenderPipelineState(state)
            e.setCullMode(wide > 0 ? .front : .back)
            var draw = Draw(wide: wide, back: back)
            e.setVertexBytes(&draw, length: MemoryLayout<Draw>.stride, index: 2)
            e.drawIndexedPrimitives(type: .triangle, indexCount: engine.count, indexType: .uint32, indexBuffer: engine.indices, indexBufferOffset: 0)
        }
        func gear(_ e: MTLRenderCommandEncoder, _ state: MTLRenderPipelineState, wide: Float = 0, back: Float = 0, where take: (Int) -> Bool) {
            guard let points, let triangles else { return }
            e.setRenderPipelineState(state)
            e.setCullMode(wide > 0 ? .front : .back)
            e.setVertexBuffer(points, offset: 0, index: 0)
            for (i, piece) in pieces.enumerated() where take(i) {
                var draw = Draw(model: pose.parts[i], wide: wide, back: back)
                e.setVertexBytes(&draw, length: MemoryLayout<Draw>.stride, index: 2)
                e.drawIndexedPrimitives(
                    type: .triangle, indexCount: piece.count, indexType: .uint32, indexBuffer: triangles, indexBufferOffset: piece.start)
            }
        }
        func skin(_ e: MTLRenderCommandEncoder) {
            e.setVertexBuffer(engine.vertices, offset: 0, index: 0)
            e.setVertexBuffer(bone, offset: 0, index: 3)
            e.setVertexBytes(jobs, length: 256, index: 4)
            let figure = engine.guide.figure
            var place = Place(low: SIMD4(figure.low[0], figure.low[1], figure.low[2], figure.step))
            e.setVertexBytes(&place, length: MemoryLayout<Place>.stride, index: 5)
        }
        func begin(_ pass: MTLRenderPassDescriptor) -> MTLRenderCommandEncoder? {
            let e = commands.makeRenderCommandEncoder(descriptor: pass)
            e?.setFrontFacing(.counterClockwise)
            e?.setDepthStencilState(engine.near)
            e?.setVertexBytes(&frame, length: MemoryLayout<Frame>.stride, index: 1)
            e?.setFragmentBytes(&frame, length: MemoryLayout<Frame>.stride, index: 1)
            return e
        }
        func pass(_ color: MTLTexture, depth: MTLTexture?) -> MTLRenderPassDescriptor {
            let p = MTLRenderPassDescriptor()
            p.colorAttachments[0].texture = color
            p.colorAttachments[0].loadAction = .clear
            p.colorAttachments[0].storeAction = .store
            if let depth {
                p.depthAttachment.texture = depth
                p.depthAttachment.loadAction = .clear
                p.depthAttachment.clearDepth = 1
                p.depthAttachment.storeAction = .dontCare
            }
            return p
        }

        // The glow: the working muscles that can be seen, alone, small and
        // blurred, to be added round them.
        guard let light = begin(pass(targets.light[0], depth: targets.lightDepth)) else { return false }
        skin(light)
        draw(light, engine.mask)
        gear(light, engine.gearMask) { _ in true }
        light.endEncoding()
        for (from, to, step) in [(0, 1, SIMD2(1 / Float(soft.x), 0)), (1, 0, SIMD2(0, 1 / Float(soft.y)))] {
            guard let e = commands.makeRenderCommandEncoder(descriptor: pass(targets.light[to], depth: nil)) else { return false }
            var step = step
            e.setRenderPipelineState(engine.blur)
            e.setFragmentTexture(targets.light[from], index: 0)
            e.setFragmentBytes(&step, length: 8, index: 0)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            e.endEncoding()
        }

        let main = pass(targets.color, depth: targets.depth)
        main.colorAttachments[0].resolveTexture = target
        main.colorAttachments[0].storeAction = .multisampleResolve
        let c = Self.background.components ?? [0, 0, 0, 1]
        main.colorAttachments[0].clearColor = MTLClearColor(red: Double(c[0]), green: Double(c[1]), blue: Double(c[2]), alpha: 1)
        guard let e = begin(main) else { return false }
        skin(e)
        draw(e, engine.body)
        gear(e, engine.gear) { !clear[$0] }
        skin(e)
        draw(e, engine.edge, wide: 1.6, back: 0.022)
        gear(e, engine.gearEdge, wide: 1.6, back: 0.022) { !clear[$0] }
        gear(e, engine.clear) { clear[$0] }
        gear(e, engine.clearEdge, wide: 1.6) { clear[$0] }
        e.setRenderPipelineState(engine.add)
        e.setDepthStencilState(engine.always)
        e.setCullMode(.none)
        e.setFragmentTexture(targets.light[0], index: 0)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.endEncoding()
        if let present { commands.present(present) }
        if let done { commands.addCompletedHandler { _ in done() } }
        commands.commit()
        return true
    }

    static func look(from eye: SIMD3<Float>, at middle: SIMD3<Float>) -> simd_float4x4 {
        let z = simd_normalize(eye - middle), x = simd_normalize(simd_cross(SIMD3(0, 1, 0), z)), y = simd_cross(z, x)
        return simd_float4x4(columns: (
            SIMD4(x.x, y.x, z.x, 0), SIMD4(x.y, y.y, z.y, 0), SIMD4(x.z, y.z, z.z, 0),
            SIMD4(-simd_dot(x, eye), -simd_dot(y, eye), -simd_dot(z, eye), 1)))
    }

    /// Depth runs from 0 to 1, as Metal has it.
    static func lens(_ angle: Float, _ aspect: Float, near: Float = 0.1, far: Float = 50) -> simd_float4x4 {
        let f = 1 / tan(angle / 2)
        return simd_float4x4(columns: (
            SIMD4(f / aspect, 0, 0, 0), SIMD4(0, f, 0, 0), SIMD4(0, 0, far / (near - far), -1), SIMD4(0, 0, near * far / (near - far), 0)))
    }
}

enum FigureShaders {
    private static func vector(_ hex: UInt32) -> String {
        let v = [16, 8, 0].map { String(format: "%.4f", Double(hex >> UInt32($0) & 255) / 255) }
        return "float3(\(v.joined(separator: ", ")))"
    }

    /// One of three colours, by what the area does.
    private static func pick(_ c: [UInt32]) -> String { "(job > 1.5 ? \(vector(c[2])) : job > .5 ? \(vector(c[1])) : \(vector(c[0])))" }

    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Skin { packed_ushort3 p; ushort far; packed_char3 n; uchar area; packed_uchar4 j; packed_uchar4 w; };
    struct Solid { packed_float3 p; packed_float3 n; };
    struct Frame { float4x4 view; float4x4 projection; float2 res; float dp; float mpp; };
    struct Draw { float4x4 model; float wide; float back; float2 pad; };
    struct Out { float4 at [[position]]; float job [[flat]]; float far; float z; };

    static Out place(float3 p, float3 n, float job, float far, constant Frame& f, constant Draw& d) {
        float4 eye = f.view * float4(p, 1);
        Out o;
        o.at = f.projection * eye;
        o.job = job;
        o.far = far;
        o.z = -eye.z;
        if (d.wide > 0) {
            // The shell: out by so many points, and a little further back.
            float2 way = (f.projection * (f.view * float4(n, 0))).xy * f.res;
            way /= max(length(way), 1e-6);
            float4 deep = f.projection * (eye - float4(0, 0, d.back, 0));
            o.at.z = deep.z / deep.w * o.at.w;
            o.at.xy += way * d.wide * f.dp * 2 / f.res * o.at.w;
        }
        return o;
    }

    vertex Out figure_body(uint i [[vertex_id]], const device Skin* v [[buffer(0)]], constant Frame& f [[buffer(1)]],
                           constant Draw& d [[buffer(2)]], const device float4x4* bones [[buffer(3)]],
                           constant uchar* jobs [[buffer(4)]], constant float4& low [[buffer(5)]]) {
        const device Skin& s = v[i];
        float4 w = float4(uchar4(s.w)) / 255;
        uchar4 j = uchar4(s.j);
        float4 p = float4(float3(ushort3(s.p)) * low.w + low.xyz, 1), n = float4(float3(char3(s.n)) / 127, 0);
        float3 at = 0, out = 0;
        for (int k = 0; k < 4; k++) {
            at += w[k] * (bones[j[k]] * p).xyz;
            out += w[k] * (bones[j[k]] * n).xyz;
        }
        return place(at, out, float(jobs[s.area]), float(s.far) / 65535 * .05, f, d);
    }

    vertex Out figure_gear(uint i [[vertex_id]], const device Solid* v [[buffer(0)]], constant Frame& f [[buffer(1)]],
                           constant Draw& d [[buffer(2)]]) {
        return place((d.model * float4(float3(v[i].p), 1)).xyz, (d.model * float4(float3(v[i].n), 0)).xyz, 0, 1, f, d);
    }

    fragment float4 figure_skin(Out in [[stage_in]], constant Frame& f [[buffer(1)]]) {
        float job = in.job, g = clamp(in.at.y / f.res.y * .8 + in.at.x / f.res.x * .2, 0., 1.);
        float3 c = mix(\(pick(FigureColor.fills.map(\.0))), \(pick(FigureColor.fills.map(\.1))), g);
        // The border of the area, as wide in points wherever it is.
        float aa = fwidth(in.far) * .5 + 1e-6, w = (job > .5 ? 1.7 : .8) * f.dp * f.mpp * in.z;
        float a = (1 - smoothstep(w - aa, w + aa, in.far)) * (job > .5 ? 1. : .42);
        return float4(mix(c, \(pick(FigureColor.lines)), a), 1);
    }

    fragment float4 figure_line(Out in [[stage_in]]) { float job = in.job; return float4(\(pick(FigureColor.lines)), 1); }
    fragment float4 figure_mask(Out in [[stage_in]]) { return float4(in.job > 1.5 ? 1. : 0., 0, 0, 1); }
    fragment float4 figure_clear(Out in [[stage_in]]) { return float4(.357, .541, .659, .08); }
    fragment float4 figure_clear_line(Out in [[stage_in]]) { return float4(\(vector(FigureColor.lines[0])), .75); }

    struct Sheet { float4 at [[position]]; float2 uv; };
    vertex Sheet figure_sheet(uint i [[vertex_id]]) {
        float2 p = float2(i == 1 ? 3. : -1., i == 2 ? 3. : -1.);
        return { float4(p, 0, 1), float2(p.x + 1, 1 - p.y) / 2 };
    }
    constexpr sampler soft(filter::linear, address::clamp_to_edge);
    fragment float4 figure_blur(Sheet in [[stage_in]], texture2d<float> t [[texture(0)]], constant float2& by [[buffer(0)]]) {
        float s = 0, n = 0;
        for (int i = -9; i <= 9; i++) {
            float w = exp(-float(i * i) / 32);
            s += w * t.sample(soft, in.uv + by * float(i)).r;
            n += w;
        }
        return float4(s / n, 0, 0, 1);
    }
    fragment float4 figure_add(Sheet in [[stage_in]], texture2d<float> t [[texture(0)]]) {
        float g = t.sample(soft, in.uv).r * .42;
        return float4(float3(.357, .882, 1) * g, g);
    }
    """
}
#endif
