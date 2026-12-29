#if canImport(RealityKit) && canImport(Metal) && !os(watchOS) && !os(visionOS) && !os(tvOS)
import RealityKit
import simd

/// A doorway that is lit up: red round a door that is not locked; round one
/// that stands open a frame, and its leaf swung in.
@available(macOS 15, iOS 18, *)
@MainActor
struct HouseDoorwayEntity {
    let root = Entity()
    private var parts: [(entity: ModelEntity, low: Float, high: Float)] = []

    init(_ way: HouseShow.Doorway, _ d: HouseModel.Door) {
        let color = Self.color(way.color), low = d.z.lowerBound, high = d.z.upperBound
        guard way.open else {
            slab(d.ring, d.z, color)
            return
        }
        let along = d.to - d.from, l = simd_length(along)
        guard l > 0.1 else { return }
        let u = along / l, deep = 0.22, thick = 0.08
        bar(d.from - u * 0.01, d.from + u * thick, low...high, deep, color)
        bar(d.to - u * thick, d.to + u * 0.01, low...high, deep, color)
        bar(d.from, d.to, high - thick...high + 0.005, deep, color)
        // Seen from above when the walls are cut.
        bar(d.from, d.to, low...low + 0.03, deep, color)
        guard d.kind == .hinged else { return }
        if d.stands {
            slab(d.ring, d.z, color)
        } else {
            // The closed door is part of the walls' mesh: the dark covers it.
            if d.panel != nil { bar(d.from, d.to, low...high, 0.09, Self.color(0x05080D)) }
            bar(d.leaf.from, d.leaf.to, low...high - 0.02, 0.06, color)
        }
    }

    private static func color(_ c: UInt32) -> SIMD3<Float> {
        SIMD3(Float((c >> 16) & 255), Float((c >> 8) & 255), Float(c & 255)) / 255
    }

    private mutating func slab(_ r: [PlanPoint], _ z: ClosedRange<Double>, _ color: SIMD3<Float>) {
        guard r.count == 4 else { return }
        let a = r[1] - r[0], b = r[2] - r[1]
        let long = simd_length(a) >= simd_length(b) ? a : b, middle = (r[0] + r[2]) / 2
        bar(middle - long / 2, middle + long / 2, z, min(simd_length(a), simd_length(b)) + 0.03, color)
    }

    private mutating func bar(_ a: PlanPoint, _ b: PlanPoint, _ z: ClosedRange<Double>, _ thick: Double, _ color: SIMD3<Float>) {
        let long = b - a, high = Float(z.upperBound - z.lowerBound)
        let e = ModelEntity(
            mesh: .generateBox(size: SIMD3(Float(simd_length(long)), high, Float(thick))), materials: [HouseShapes.glow(color, 1)])
        e.orientation = simd_quatf(angle: Float(atan2(long.y, long.x)), axis: SIMD3(0, 1, 0))
        e.position = HouseFrame.world((a + b) / 2, (z.lowerBound + z.upperBound) / 2)
        root.addChild(e)
        parts.append((e, Float(z.lowerBound), Float(z.upperBound)))
    }

    /// Cut with the walls, a little over them.
    func cut(at top: Float) {
        for p in parts {
            let height = min(p.high, top + 0.01) - p.low
            p.entity.isEnabled = height > 0.005
            guard height > 0.005 else { continue }
            p.entity.scale.y = height / (p.high - p.low)
            p.entity.position.y = p.low + height / 2
        }
    }
}
#endif
