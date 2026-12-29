#if canImport(RealityKit) && canImport(Metal) && !os(watchOS) && !os(visionOS) && !os(tvOS)
import Metal
import RealityKit
import simd

/// The colours of every face, in one texture: a patch of 8 by 8 texels a
/// triangle, shaded and lit by the lamps of its own room. A room without a
/// lamp on stays dark whatever its neighbour does: light never passes a
/// wall, because it is never asked to.
@available(macOS 15, iOS 18, *)
@MainActor
final class HousePaint {
    struct Lamp { var at: SIMD4<Float>, color: SIMD4<Float> }
    private struct Face { var a: SIMD4<Float>, u: SIMD4<Float>, v: SIMD4<Float>, n: SIMD4<Float>, color: SIMD4<Float> }
    private struct Uniforms { var columns: UInt32, faces: UInt32, lamps: UInt32, hot: Int32 }

    static let patch = 8
    /// The faces of each floor, by its index.
    private(set) var floors: [Range<Int>] = []
    private let columns: Int, rows: Int, count: Int
    private let texture: LowLevelTexture, resource: TextureResource
    private let pipeline: MTLComputePipelineState, faces: MTLBuffer

    init(_ model: HouseModel, device: MTLDevice) throws {
        var all: [Face] = []
        for f in model.floors {
            let start = all.count, m = f.mesh
            all.reserveCapacity(start + m.positions.count / 3)
            for part in m.parts {
                let c = Self.color(part.surface)
                for i in stride(from: part.vertices.lowerBound, to: part.vertices.upperBound, by: 3) {
                    let a = m.positions[i]
                    all.append(Face(
                        a: SIMD4(a, Float(part.room ?? -1)), u: SIMD4(m.positions[i + 1] - a, 0), v: SIMD4(m.positions[i + 2] - a, 0),
                        n: SIMD4(m.normals[i], Float(part.surface.rawValue)), color: SIMD4(c, 0)))
                }
            }
            floors.append(start..<all.count)
        }
        count = all.count
        columns = max(1, Int(Double(max(1, count)).squareRoot().rounded(.up)))
        rows = (max(1, count) + columns - 1) / columns
        guard columns * Self.patch <= 8192,
              let faces = device.makeBuffer(bytes: all.isEmpty ? [Face(a: .zero, u: .zero, v: .zero, n: .zero, color: .zero)] : all,
                                            length: max(1, count) * MemoryLayout<Face>.stride),
              let function = try device.makeLibrary(source: Self.source, options: nil).makeFunction(name: "housePaint")
        else { throw HouseStage.Failure.noMetal }
        self.faces = faces
        pipeline = try device.makeComputePipelineState(function: function)
        var d = LowLevelTexture.Descriptor()
        d.pixelFormat = .rgba16Float
        d.width = columns * Self.patch
        d.height = rows * Self.patch
        d.textureUsage = [.shaderRead, .shaderWrite]
        texture = try LowLevelTexture(descriptor: d)
        resource = try TextureResource(from: texture)
    }

    /// Where a corner of a face is in the texture: one texel in from its
    /// patch, so that neighbours never mix, not even along an edge.
    func corner(_ face: Int, _ k: Int) -> SIMD2<Float> {
        let p = Float(Self.patch), at = SIMD2(Float(face % columns), Float(face / columns)) * p + 1.5
        let q = at + (k == 1 ? SIMD2(p - 3, 0) : k == 2 ? SIMD2(0, p - 3) : .zero)
        return SIMD2(q.x / Float(columns * Self.patch), 1 - q.y / Float(rows * Self.patch))
    }

    func material(alpha: Float) -> UnlitMaterial {
        var m = UnlitMaterial(applyPostProcessToneMap: false)
        let sampler = MTLSamplerDescriptor()
        (sampler.minFilter, sampler.magFilter) = (.linear, .linear)
        m.color = .init(tint: .white, texture: .init(resource, sampler: .init(sampler)))
        if alpha < 1 { m.blending = .transparent(opacity: .init(floatLiteral: alpha)) }
        m.faceCulling = .none
        return m
    }

    func draw(_ lamps: [Lamp], hot: Int?, queue: MTLCommandQueue) {
        guard let buffer = queue.makeCommandBuffer() else { return }
        let target = texture.replace(using: buffer)
        guard let e = buffer.makeComputeCommandEncoder() else { return }
        var u = Uniforms(columns: UInt32(columns), faces: UInt32(count), lamps: UInt32(lamps.count), hot: Int32(hot ?? -2))
        e.setComputePipelineState(pipeline)
        e.setTexture(target, index: 0)
        e.setBuffer(faces, offset: 0, index: 0)
        e.setBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 1)
        let list = lamps.isEmpty ? [Lamp(at: .zero, color: .zero)] : lamps
        if let b = queue.device.makeBuffer(bytes: list, length: list.count * MemoryLayout<Lamp>.stride) { e.setBuffer(b, offset: 0, index: 2) }
        e.dispatchThreadgroups(
            MTLSize(width: columns, height: rows, depth: 1),
            threadsPerThreadgroup: MTLSize(width: Self.patch, height: Self.patch, depth: 1))
        e.endEncoding()
        buffer.commit()
    }

    static func color(_ s: HouseSurface) -> SIMD3<Float> {
        switch s {
        case .wall: SIMD3(0.20, 0.40, 0.71)
        case .floor: SIMD3(0.085, 0.245, 0.50)
        case .object: SIMD3(0.24, 0.45, 0.76)
        case .door: SIMD3(0.80, 0.62, 0.30)
        case .stair: SIMD3(0.27, 0.49, 0.80)
        case .rail: SIMD3(0.55, 0.72, 0.95)
        case .glass: SIMD3(0.36, 0.72, 0.95)
        case .soft: SIMD3(0.36, 0.58, 0.88)
        case .top: SIMD3(0.46, 0.66, 0.90)
        case .bright: SIMD3(0.66, 0.80, 0.95)
        case .dark: SIMD3(0.07, 0.15, 0.29)
        }
    }

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Face { float4 a, u, v, n, color; };
    struct Lamp { float4 at, color; };
    struct U { uint columns, faces, lamps; int hot; };
    kernel void housePaint(texture2d<float, access::write> out [[texture(0)]],
                           const device Face *faces [[buffer(0)]], constant U &u [[buffer(1)]],
                           const device Lamp *lamps [[buffer(2)]], uint2 at [[thread_position_in_grid]]) {
        uint i = at.y / 8 * u.columns + at.x / 8;
        if (i >= u.faces) { out.write(float4(0), at); return; }
        const device Face &f = faces[i];
        float2 k = (float2(at % 8) - 1) / 5;
        float3 p = f.a.xyz + f.u.xyz * k.x + f.v.xyz * k.y, n = f.n.xyz;
        int surface = int(f.n.w), room = int(f.a.w);
        float3 c = f.color.rgb * (0.62 + 0.20 * n.y + 0.13 * n.x + 0.10 * n.z);
        if (surface == 0 && n.y > 0.9) { c = float3(0.62, 0.80, 0.94); }
        else if (room >= 0) {
            float3 light = float3(0);
            for (uint l = 0; l < u.lamps; l++) {
                if (int(lamps[l].at.w) != room) { continue; }
                float3 d = lamps[l].at.xyz - p;
                float r2 = dot(d, d);
                float face = 0.55 + 0.45 * max(0.0, dot(n, d) / sqrt(max(r2, 1e-4)));
                light += lamps[l].color.rgb * face / (1 + 0.13 * r2);
            }
            float most = max(light.r, max(light.g, light.b));
            if (most > 0) {
                // Towards the lamp's own colour, as far as it reaches.
                float shade = 0.72 + 0.28 * dot(f.color.rgb, float3(0.33));
                c = mix(c, light / most * shade, 0.92 * most / (most + 0.22));
            }
            if (room == u.hot && surface == 1) { c += float3(0.05, 0.17, 0.22); }
        }
        c = saturate(c);
        c = select(pow((c + 0.055) / 1.055, 2.4), c / 12.92, c <= 0.04045);
        out.write(float4(c, 1), at);
    }
    """
}
#endif
