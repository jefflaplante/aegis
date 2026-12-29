import Foundation
import simd

/// The house from outside: where a device may be out there, what its light
/// reaches, and the ground it falls on.
extension HouseModel {
    /// How far past the outer wall a device has to be put to leave the
    /// house, and how far away from it it may be, in metres.
    public static let leave = 0.25, farthest = 12.0
    /// How far a lamp outside shines.
    public static let reach = 6.0
    /// Where a lamp outside goes over its floor, and how far from the wall
    /// when nobody points at a place.
    public static let porch = 2.4, porchGap = 0.5

    /// The outer edges of a floor.
    func edges(_ floor: Int) -> [[PlanPoint]] {
        let f = floors[floor]
        return f.outline.isEmpty ? f.rooms.map { rooms[$0].ring } : f.outline.map(\.outer)
    }

    /// Not in the house, its walls included.
    func isOutside(_ p: PlanPoint, floor: Int) -> Bool {
        !edges(floor).contains { PlaneMath.contains($0, p) } && room(at: p, floor: floor) == nil
    }

    /// The point of the outer edge nearest to `p`, and which way is out there.
    func nearestEdge(_ p: PlanPoint, floor: Int) -> (point: PlanPoint, out: PlanPoint)? {
        var best: (d: Double, point: PlanPoint, out: PlanPoint)?
        for ring in edges(floor) {
            let turn = PlaneMath.signedArea(ring) > 0 ? 1.0 : -1.0
            for i in ring.indices {
                let a = ring[i], b = ring[(i + 1) % ring.count], l = PlaneMath.length(b - a)
                guard l > 1e-6 else { continue }
                let q = PlaneMath.nearest(p, a, b), d = PlaneMath.length(q - p)
                if d < best?.d ?? .infinity { best = (d, q, PlanPoint(b.y - a.y, a.x - b.x) / l * turn) }
            }
        }
        return best.map { ($0.point, $0.out) }
    }

    /// The point of the outer wall nearest to `p`.
    public func wall(nearest p: PlanPoint, floor: Int) -> PlanPoint? { nearestEdge(p, floor: floor)?.point }

    /// A place outside, held by the nearest room: by the point of it that is
    /// nearest, and from there in metres. When a wall moves, it goes along
    /// and keeps its distance.
    func placeOutside(_ p: PlanPoint, height: Double, floor: Int) -> HousePlacement? {
        guard let edge = nearestEdge(p, floor: floor) else { return nil }
        let far = PlaneMath.length(p - edge.point)
        let p = far > Self.farthest ? edge.point + (p - edge.point) / far * Self.farthest : p
        guard let (r, c) = nearestRoom(p, floor: floor) else { return nil }
        let s = r.size, off = p - c
        return HousePlacement(
            floor: floors[floor].id, x: p.x, y: p.y, z: max(r.z.lowerBound, r.z.lowerBound + height), room: r.name,
            dx: s.x > 0 ? (c.x - r.low.x) / s.x : 0.5, dy: s.y > 0 ? (c.y - r.low.y) / s.y : 0.5, ox: off.x, oy: off.y)
    }

    private func nearestRoom(_ p: PlanPoint, floor: Int) -> (Room, PlanPoint)? {
        var best: (d: Double, room: Room, point: PlanPoint)?
        for r in floors[floor].rooms.map({ rooms[$0] }) {
            for i in r.ring.indices {
                let q = PlaneMath.nearest(p, r.ring[i], r.ring[(i + 1) % r.ring.count]), d = PlaneMath.length(q - p)
                if d < best?.d ?? .infinity { best = (d, r, q) }
            }
        }
        return best.map { ($0.room, $0.point) }
    }

    /// Outside through the wall nearest to where a device is.
    public func placeOutside(from s: Spot) -> HousePlacement? {
        guard let edge = nearestEdge(s.point, floor: s.floor) else { return nil }
        return placeOutside(edge.point + edge.out * Self.porchGap, height: Self.porch, floor: s.floor)
    }

    /// Where a placement outside is now. nil: it is indoors, or its room is
    /// gone and its old place is in the house.
    func spotOutside(_ p: HousePlacement, floor f: Floor) -> Spot? {
        guard let ox = p.ox, let oy = p.oy else { return nil }
        let at = PlanPoint(p.x, p.y), named = f.rooms.map { rooms[$0] }.filter { $0.name == p.room }
        guard let r = named.min(by: { Self.distance(at, $0.ring) < Self.distance(at, $1.ring) }), let dx = p.dx, let dy = p.dy else {
            guard isOutside(at, floor: f.index) else { return nil }
            return Spot(floor: f.index, room: nearestRoom(at, floor: f.index)?.0.id, point: at, z: p.z, outside: true)
        }
        var q = r.low + PlanPoint(dx, dy) * r.size + PlanPoint(ox, oy)
        // Another wall has moved over it.
        if !isOutside(q, floor: f.index), let edge = nearestEdge(q, floor: f.index) { q = edge.point + edge.out * 0.1 }
        return Spot(floor: f.index, room: r.id, point: q, z: p.z, outside: true)
    }

    /// The level a device's height is counted from.
    public func level(of s: Spot) -> Double {
        guard let r = s.room.map({ rooms[$0] }) else { return ground(at: s.point, floor: s.floor) }
        return s.outside ? r.z.lowerBound : r.ground(at: s.point)
    }

    /// How far above its floor every device is drawn in 3D: just under where
    /// the walls of a floor looked at by itself are cut. The stored height is
    /// how high a device hangs, which differs from one to the next, and is
    /// not drawn.
    public static let markHeight = 1.2
    /// At least this far under the ceiling, where a sloping floor climbs up
    /// to it.
    static let markClear = 0.1

    /// Where a device is drawn in 3D, in the plan's frame.
    public func mark(_ s: Spot) -> SIMD3<Double> {
        let ground = level(of: s), z = ground + Self.markHeight
        guard !s.outside, let r = s.room.map({ rooms[$0] }) else { return SIMD3(s.point.x, s.point.y, z) }
        return SIMD3(s.point.x, s.point.y, max(ground, min(z, r.z.upperBound - Self.markClear)))
    }

    /// Where a lamp shines from: under its room's ceiling; outside, as high
    /// as one by a door.
    public func lamp(_ s: Spot) -> SIMD3<Double> {
        let ground = level(of: s)
        guard !s.outside, let r = s.room.map({ rooms[$0] }) else { return SIMD3(s.point.x, s.point.y, ground + Self.porch) }
        return SIMD3(s.point.x, s.point.y, max(ground, r.z.upperBound - 0.15))
    }

    // MARK: The ground

    /// The floor one walks into: heights are counted from it.
    public var entrance: Int { floors.min { abs($0.base) < abs($1.base) }?.index ?? 0 }

    /// How high the ground is beside the house: at the entrance's floor. A
    /// plan with a sloping floor below it stands on a slope: there the
    /// ground goes down to that floor's low end.
    public func earth(at p: PlanPoint) -> Double {
        guard floors.indices.contains(entrance) else { return 0 }
        let top = floors[entrance].base
        guard let r = rooms.filter({ $0.slope != nil && $0.floor < entrance }).max(by: { $0.area < $1.area }), let s = r.slope,
              r.high.y > r.low.y, abs(s.x - s.y) > 0.01 else { return top }
        var t = min(1, max(0, (p.y - r.low.y) / (r.high.y - r.low.y)))
        if s.x > s.y { t = 1 - t }
        return min(top, min(s.x, s.y) * (1 - t) + top * t)
    }

    /// The ground round the house, as far as a lamp out there can light it:
    /// triangles in the scene's frame, a hair under the floors.
    func land(cell: Double = 1.5) -> [SIMD3<Float>] {
        var low = PlanPoint(repeating: .infinity), high = -low
        for p in floors.indices.flatMap({ edges($0) }).joined() { (low, high) = (simd_min(low, p), simd_max(high, p)) }
        guard low.x.isFinite else { return [] }
        let margin = Self.farthest + Self.reach
        (low, high) = (low - margin, high + margin)
        let nx = Int(((high.x - low.x) / cell).rounded(.up)), ny = Int(((high.y - low.y) / cell).rounded(.up))
        guard nx * ny <= 20_000 else { return [] }
        func at(_ i: Int, _ j: Int) -> SIMD3<Float> {
            let p = low + PlanPoint(Double(i), Double(j)) * cell
            return HouseFrame.world(p, earth(at: p) - 0.03)
        }
        var out: [SIMD3<Float>] = []
        out.reserveCapacity(nx * ny * 6)
        for i in 0..<nx {
            for j in 0..<ny {
                let a = at(i, j), b = at(i + 1, j), c = at(i + 1, j + 1), d = at(i, j + 1)
                out += [a, b, c, a, c, d]
            }
        }
        return out
    }

    // MARK: Light

    /// What the walls of one floor leave to see from a point outside, as far
    /// as `reach`: the blueprint's pool of light.
    public func seen(from p: PlanPoint, floor: Int, reach: Double = reach) -> [PlanPoint] {
        let rings = edges(floor)
        var sides: [(a: PlanPoint, b: PlanPoint)] = [], angles = (0..<120).map { Double($0) / 60 * .pi }
        for r in rings {
            for i in r.indices {
                let a = r[i], b = r[(i + 1) % r.count]
                guard PlaneMath.length(PlaneMath.nearest(p, a, b) - p) < reach else { continue }
                sides.append((a - p, b - p))
                // Just before and just behind each corner.
                let t = atan2(a.y - p.y, a.x - p.x), u = atan2(b.y - p.y, b.x - p.x)
                angles += [t - 1e-4, t + 1e-4, u - 1e-4, u + 1e-4]
            }
        }
        let turn = 2 * Double.pi
        return angles.map { ($0 + turn).truncatingRemainder(dividingBy: turn) }.sorted().map { t in
            let d = PlanPoint(cos(t), sin(t))
            var far = reach
            for s in sides {
                let e = s.b - s.a, k = d.x * e.y - d.y * e.x
                guard abs(k) > 1e-12 else { continue }
                let along = (s.a.x * e.y - s.a.y * e.x) / k, on = (s.a.x * d.y - s.a.y * d.x) / k
                if along > 0, on >= 0, on <= 1 { far = min(far, along) }
            }
            return p + d * far
        }
    }

    /// How bright a lamp outside is `r` metres away, 0 to 1: less with the
    /// square of the distance, and gently nothing at its reach. The shader
    /// has the same.
    public static func fade(_ r: Double) -> Double {
        let k = max(0, 1 - r * r / (reach * reach))
        return k * k / (1 + 0.13 * r * r)
    }
}
