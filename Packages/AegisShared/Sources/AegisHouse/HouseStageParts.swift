#if canImport(RealityKit) && canImport(Metal) && !os(watchOS) && !os(visionOS) && !os(tvOS)
import CoreGraphics
import Metal
import RealityKit
import simd

/// One floor: walls, floors and things (solid), glass, edge lines, and the
/// doors and blinds that move.
@available(macOS 15, iOS 18, *)
@MainActor
struct HouseFloorEntity {
    let root = Entity()
    private(set) var lift: Float = 0
    private(set) var alpha: Float = 1
    private var cut: Float
    private var goal: (lift: Float, cut: Float?, shown: Float) = (0, nil, 1)
    private let floor: HouseModel.Floor
    private let solid: ModelEntity, glass: ModelEntity?, edges: ModelEntity?
    private let solidMesh: HouseFlatMesh, glassMesh: HouseFlatMesh?, edgeMesh: HouseFlatMesh?
    private let paint: HousePaint
    private var covers: [Cover] = []
    private var doorways: [HouseShow.Doorway: HouseDoorwayEntity] = [:]
    /// The whole height: a cut there takes nothing off.
    private let whole: Float

    private struct Cover {
        var show: HouseShow.Cover
        var open: Float
        var parts: [ModelEntity]
        var root: Entity
        var height: Float, depth: Float
    }

    init(_ f: HouseModel.Floor, model: HouseModel, paint: HousePaint, range: Range<Int>) throws {
        floor = f
        self.paint = paint
        whole = Float(max(f.top, f.peak ?? f.top) - f.base) + 0.5
        cut = whole
        let corners = f.mesh.positions.indices.map { paint.corner(range.lowerBound + $0 / 3, $0 % 3) }
        solidMesh = try HouseFlatMesh(f.mesh.positions, uv: corners, topology: .triangle, cuts: f.mesh.cuts)
        solid = ModelEntity(mesh: try solidMesh.resource(), materials: [paint.material(alpha: 1)])
        root.addChild(solid)
        if f.mesh.lines.isEmpty {
            (edgeMesh, edges) = (nil, nil)
        } else {
            let mesh = try HouseFlatMesh(f.mesh.lines, uv: nil, topology: .line, cuts: f.mesh.lineCuts)
            edgeMesh = mesh
            edges = ModelEntity(mesh: try mesh.resource(), materials: [HouseShapes.glow(SIMD3(0.70, 0.86, 1), 0.55)])
            root.addChild(edges!)
        }
        if f.glass.positions.isEmpty {
            (glassMesh, glass) = (nil, nil)
        } else {
            let mesh = try HouseFlatMesh(f.glass.positions, uv: nil, topology: .triangle, cuts: f.glass.cuts)
            glassMesh = mesh
            glass = ModelEntity(mesh: try mesh.resource(), materials: [HouseShapes.glow(SIMD3(0.36, 0.72, 0.95), 0.34)])
            root.addChild(glass!)
        }
        applyCovers([])
    }

    mutating func apply(_ show: HouseShow, count: Int) {
        goal = show.layout(of: floor.index, count: count)
        applyCovers(show.covers.filter { $0.floor == floor.index })
        let now = Set(show.doorways.filter { $0.floor == floor.index && floor.doors.indices.contains($0.index) })
        for (way, e) in doorways where !now.contains(way) {
            e.root.removeFromParent()
            doorways[way] = nil
        }
        for way in now where doorways[way] == nil {
            let e = HouseDoorwayEntity(way, floor.doors[way.index])
            e.cut(at: Float(floor.base) + cut)
            e.root.isEnabled = alpha > 0.5
            root.addChild(e.root)
            doorways[way] = e
        }
    }

    private mutating func applyCovers(_ wanted: [HouseShow.Cover]) {
        // Every overhead door is drawn, closed when nothing says otherwise.
        var all = wanted
        for (i, p) in floor.panels.enumerated() where p.isOverhead && !wanted.contains(where: { $0.isDoor && $0.index == i }) {
            all.append(.init(floor: floor.index, index: i, isDoor: true, open: 0))
        }
        var next: [Cover] = []
        for c in all {
            if var held = covers.first(where: { $0.show.isDoor == c.isDoor && $0.show.index == c.index && $0.show.faint == c.faint }) {
                held.show = c
                next.append(held)
            } else if let made = cover(c) {
                root.addChild(made.root)
                next.append(made)
            }
        }
        for held in covers where !next.contains(where: { $0.root === held.root }) { held.root.removeFromParent() }
        covers = next
        for i in covers.indices { move(covers[i]) }
    }

    private func cover(_ c: HouseShow.Cover) -> Cover? {
        let e = Entity(), alpha: Float = c.faint ? 0.35 : 1
        var width: Float, z: ClosedRange<Double>, middle: PlanPoint, normal: PlanPoint
        if c.isDoor {
            guard floor.panels.indices.contains(c.index) else { return nil }
            let p = floor.panels[c.index]
            (width, z, middle, normal) = (Float(p.width), p.z, p.middle, p.normal)
        } else {
            guard floor.windows.indices.contains(c.index) else { return nil }
            let w = floor.windows[c.index]
            guard w.ring.count > 2 else { return nil }
            // Along the window's longest side, on the room's side of it.
            let sides = w.ring.indices.map { w.ring[($0 + 1) % w.ring.count] - w.ring[$0] }
            let long = sides.max { simd_length($0) < simd_length($1) } ?? PlanPoint(1, 0)
            (width, z, middle) = (Float(simd_length(long)), w.z, w.middle)
            normal = simd_normalize(PlanPoint(long.y, -long.x))
            if let center = floor.rooms.isEmpty ? nil : inside, simd_dot(center - w.middle, normal) > 0 { normal = -normal }
        }
        // The entity's own frame: x along, y up, z inwards.
        let out = SIMD3<Float>(Float(normal.x), 0, Float(-normal.y))
        e.orientation = simd_quatf(from: SIMD3(0, 0, -1), to: out)
        if out.z > 0.999 { e.orientation = simd_quatf(angle: .pi, axis: SIMD3(0, 1, 0)) }
        e.position = HouseFrame.world(middle, z.lowerBound)
        let height = Float(z.upperBound - z.lowerBound), n = c.isDoor ? 5 : 1
        let parts = (0..<n).map { i -> ModelEntity in
            let color = c.isDoor ? SIMD3<Float>(0.76, 0.60, 0.30) * (i % 2 == 0 ? 1 : 0.9) : SIMD3<Float>(0.62, 0.72, 0.82)
            let box = MeshResource.generateBox(size: SIMD3(width, height / Float(n) * (c.isDoor ? 0.96 : 1), 0.05))
            let part = ModelEntity(mesh: box, materials: [HouseShapes.glow(color, alpha)])
            e.addChild(part)
            return part
        }
        return Cover(show: c, open: c.open, parts: parts, root: e, height: height, depth: 0.12)
    }

    private var inside: PlanPoint? {
        let rings = floor.outline.first?.outer ?? []
        return rings.isEmpty ? nil : rings.reduce(.zero, +) / Double(rings.count)
    }

    private func move(_ c: Cover) {
        let n = Float(c.parts.count), piece = c.height / n
        // Cut with the walls.
        let top = Float(floor.base) + cut - c.root.position.y
        defer {
            for part in c.parts {
                let half = c.show.isDoor ? piece / 2 : c.height * part.scale.y / 2
                part.isEnabled = part.position.y + (part.orientation.angle > 1 ? 0 : half) <= top + 0.02
            }
        }
        for (i, part) in c.parts.enumerated() {
            if c.show.isDoor {
                // Up its rails, then in under the ceiling.
                let s = (Float(i) + 0.5) * piece + c.open * c.height
                if s <= c.height {
                    part.position = SIMD3(0, s, 0)
                    part.orientation = simd_quatf(angle: 0, axis: SIMD3(1, 0, 0))
                } else {
                    part.position = SIMD3(0, c.height, s - c.height)
                    part.orientation = simd_quatf(angle: .pi / 2, axis: SIMD3(1, 0, 0))
                }
            } else {
                let down = max(0.04, 1 - c.open)
                part.scale = SIMD3(1, down, 1)
                part.position = SIMD3(0, c.height * (1 - down / 2), c.depth)
            }
        }
    }

    /// True while something moves.
    mutating func step(_ dt: Float, still: Bool) -> Bool {
        let k = still ? 1 : dt * 4.2
        var moving = false
        let nextLift = HouseStage.near(lift, goal.lift, k)
        if nextLift != lift {
            lift = nextLift
            moving = true
        }
        root.position.y = lift
        let nextCut = HouseStage.near(cut, min(whole, goal.cut ?? whole), k)
        if nextCut != cut {
            cut = nextCut
            moving = true
            let top = Float(floor.base) + cut
            solidMesh.press(below: top)
            glassMesh?.press(below: top)
            edgeMesh?.press(below: top)
            covers.forEach(move)
            doorways.values.forEach { $0.cut(at: top) }
        }
        let nextAlpha = HouseStage.near(alpha, goal.shown, still ? 1 : dt * 6)
        if nextAlpha != alpha {
            alpha = nextAlpha
            moving = true
            root.isEnabled = alpha > 0.01
            solid.model?.materials = [paint.material(alpha: alpha)]
            edges?.model?.materials = [HouseShapes.glow(SIMD3(0.70, 0.86, 1), 0.55 * alpha)]
            glass?.isEnabled = alpha > 0.5
            covers.forEach { $0.root.isEnabled = alpha > 0.5 }
            doorways.values.forEach { $0.root.isEnabled = alpha > 0.5 }
        }
        for i in covers.indices {
            let next = still ? covers[i].show.open : HouseStage.near(covers[i].open, covers[i].show.open, dt * 1.6)
            if next != covers[i].open {
                covers[i].open = next
                move(covers[i])
                moving = true
            }
        }
        return moving
    }
}

/// Triangles or lines without shared corners.
@available(macOS 15, iOS 18, *)
@MainActor
final class HouseFlatMesh {
    private let positions: [SIMD3<Float>]
    private let mesh: LowLevelMesh
    private let cuts: [HouseMesh.Cut], corners: Int

    init(_ positions: [SIMD3<Float>], uv: [SIMD2<Float>]?, topology: MTLPrimitiveType, cuts: [HouseMesh.Cut] = []) throws {
        self.positions = positions
        self.cuts = cuts
        corners = topology == .line ? 2 : 3
        var d = LowLevelMesh.Descriptor()
        d.vertexCapacity = positions.count
        d.indexCapacity = positions.count
        d.indexType = .uint32
        d.vertexAttributes = [
            .init(semantic: .position, format: .float3, layoutIndex: 0, offset: 0),
            .init(semantic: .uv0, format: .float2, layoutIndex: 1, offset: 0),
        ]
        d.vertexLayouts = [.init(bufferIndex: 0, bufferStride: 12), .init(bufferIndex: 1, bufferStride: 8)]
        mesh = try LowLevelMesh(descriptor: d)
        mesh.withUnsafeMutableBytes(bufferIndex: 1) { raw in
            let out = raw.bindMemory(to: SIMD2<Float>.self)
            for i in positions.indices { out[i] = uv?[i] ?? .zero }
        }
        mesh.withUnsafeMutableIndices { raw in
            let out = raw.bindMemory(to: UInt32.self)
            for i in positions.indices { out[i] = UInt32(i) }
        }
        press(below: .infinity)
        var low = SIMD3<Float>(repeating: .infinity), high = -low
        for p in positions { (low, high) = (simd_min(low, p), simd_max(high, p)) }
        mesh.parts.replaceAll([.init(indexCount: positions.count, topology: topology, bounds: BoundingBox(min: low, max: high))])
    }

    func resource() throws -> MeshResource { try MeshResource(from: mesh) }

    /// Everything above `top` comes down to it: the cut-away view.
    func press(below top: Float) {
        mesh.replaceUnsafeMutableBytes(bufferIndex: 0) { raw in
            let out = raw.bindMemory(to: Float.self)
            for i in positions.indices {
                let p = HouseMesh.pressed(positions, cuts, i, below: top, corners: corners)
                (out[3 * i], out[3 * i + 1], out[3 * i + 2]) = (p.x, p.y, p.z)
            }
        }
    }
}

/// An automation's link, with dots that run along it.
@available(macOS 15, iOS 18, *)
@MainActor
final class HouseArcEntity {
    let arc: HouseShow.Arc
    let root = Entity()
    private let line: ModelEntity, mesh: LowLevelMesh
    private var dots: [ModelEntity] = []
    private var ends: (SIMD3<Float>, SIMD3<Float>)?
    private static let pieces = 28

    init?(_ arc: HouseShow.Arc) {
        self.arc = arc
        var d = LowLevelMesh.Descriptor()
        d.vertexCapacity = Self.pieces * 18
        d.indexCapacity = Self.pieces * 18
        d.indexType = .uint32
        d.vertexAttributes = [.init(semantic: .position, format: .float3, layoutIndex: 0, offset: 0)]
        d.vertexLayouts = [.init(bufferIndex: 0, bufferStride: 12)]
        guard let mesh = try? LowLevelMesh(descriptor: d), let resource = try? MeshResource(from: mesh) else { return nil }
        self.mesh = mesh
        mesh.withUnsafeMutableIndices { raw in
            let out = raw.bindMemory(to: UInt32.self)
            for i in 0..<d.indexCapacity { out[i] = UInt32(i) }
        }
        line = ModelEntity(mesh: resource, materials: [HouseShapes.glow(SIMD3(1, 0.82, 0.40), 0.9)])
        root.addChild(line)
        for _ in 0..<3 {
            let dot = ModelEntity(mesh: .generateSphere(radius: 0.09), materials: [HouseShapes.glow(SIMD3(1, 0.90, 0.64), 1)])
            dot.isEnabled = false
            root.addChild(dot)
            dots.append(dot)
        }
    }

    private func point(_ t: Float) -> SIMD3<Float> {
        guard let (a, b) = ends else { return .zero }
        let high = 1.2 + 0.22 * simd_length(b - a)
        return a + (b - a) * t + SIMD3(0, 4 * t * (1 - t) * high, 0)
    }

    /// `dots`: seconds since the run began.
    func place(from a: SIMD3<Float>, to b: SIMD3<Float>, dots time: Float?) {
        let p = arc.from + a, q = arc.to + b
        if ends == nil || ends! != (p, q) {
            ends = (p, q)
            var lines: [SIMD3<Float>] = []
            for i in 0..<Self.pieces { lines += [point(Float(i) / Float(Self.pieces)), point(Float(i + 1) / Float(Self.pieces))] }
            let bars = HouseMesh.bars(lines, width: 0.05).positions, n = min(bars.count, Self.pieces * 18)
            mesh.replaceUnsafeMutableBytes(bufferIndex: 0) { raw in
                let out = raw.bindMemory(to: Float.self)
                for i in 0..<n { (out[3 * i], out[3 * i + 1], out[3 * i + 2]) = (bars[i].x, bars[i].y, bars[i].z) }
            }
            let top = SIMD3<Float>(0, 100, 0)
            mesh.parts.replaceAll([.init(indexCount: n, topology: .triangle, bounds: BoundingBox(min: simd_min(p, q) - 1, max: simd_max(p, q) + top))])
        }
        for (i, dot) in dots.enumerated() {
            let t = time.map { ($0 - Float(i) * 0.25) / 1.1 } ?? -1
            dot.isEnabled = t >= 0 && t <= 2.5
            if dot.isEnabled { dot.position = point(t.truncatingRemainder(dividingBy: 1)) }
        }
    }
}

@available(macOS 15, iOS 18, *)
@MainActor
enum HouseShapes {
    /// One colour, given as the prototype's (gamma) values.
    static func glow(_ c: SIMD3<Float>, _ alpha: Float) -> UnlitMaterial {
        var m = UnlitMaterial(applyPostProcessToneMap: false)
        m.color = .init(tint: .init(red: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1))
        if alpha < 1 { m.blending = .transparent(opacity: .init(floatLiteral: alpha)) }
        m.faceCulling = .none
        return m
    }

    /// A flat ring, one metre in radius.
    static let ring: MeshResource? = {
        var d = MeshDescriptor(), p: [SIMD3<Float>] = [], idx: [UInt32] = []
        let n = 48
        for i in 0..<n {
            let a = Float(i) / Float(n) * 2 * .pi, v = SIMD3<Float>(cos(a), 0, sin(a))
            p += [v, v * 0.95]
            let k = UInt32(2 * i), m = UInt32(2 * ((i + 1) % n))
            idx += [k, k + 1, m, m, k + 1, m + 1]
        }
        d.positions = .init(p)
        d.primitives = .triangles(idx)
        return try? MeshResource.generate(from: [d])
    }()
}
#endif
