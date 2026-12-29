import Foundation
import simd

/// Small solids in a frame of their own, to build furniture from: x to the
/// right of someone sitting on it, y to the front, z up from its floor.
struct HouseSolids {
    typealias Point = SIMD3<Double>
    struct Face { var a: Point, b: Point, c: Point, n: Point, surface: HouseSurface }

    private(set) var faces: [Face] = []
    private(set) var lines: [(Point, Point)] = []
    /// See-through, and drawn apart from the rest. The edges come down to
    /// where the walls are cut.
    private(set) var glass: [Face] = [], rims: [(Point, Point)] = []

    /// Which way a loft goes.
    enum Axis { case x, y, z }
    enum Edges { case none, top, all }

    // MARK: Outlines, counter-clockwise

    static func rect(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> [PlanPoint] {
        [PlanPoint(x0, y0), PlanPoint(x1, y0), PlanPoint(x1, y1), PlanPoint(x0, y1)]
    }

    static func round(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double, _ radius: Double, _ n: Int = 3) -> [PlanPoint] {
        let r = max(1e-3, min(radius, (x1 - x0) / 2 - 1e-3, (y1 - y0) / 2 - 1e-3))
        return [(x1 - r, y0 + r, -90.0), (x1 - r, y1 - r, 0), (x0 + r, y1 - r, 90), (x0 + r, y0 + r, 180)].flatMap { x, y, from in
            (0...n).map { k in
                let t = (from + 90 * Double(k) / Double(n)) * .pi / 180
                return PlanPoint(x + r * cos(t), y + r * sin(t))
            }
        }
    }

    static func ellipse(_ x: Double, _ y: Double, _ rx: Double, _ ry: Double, _ n: Int = 16) -> [PlanPoint] {
        (0..<n).map { k in
            let t = (Double(k) + 0.5) / Double(n) * 2 * .pi
            return PlanPoint(x + rx * cos(t), y + ry * sin(t))
        }
    }

    // MARK: Solids

    /// A skin over outlines with as many points each, and lids.
    mutating func skin(_ rings: [[Point]], _ surface: HouseSurface, first: Bool, last: Bool, edges: Edges = .top) {
        for (r, s) in zip(rings, rings.dropFirst()) {
            for i in r.indices {
                let j = (i + 1) % r.count
                face(r[j], s[j], r[i], surface)
                face(s[i], r[i], s[j], surface)
            }
        }
        if last, let r = rings.last { lid(r, surface) }
        if first, let r = rings.first { lid(r.reversed(), surface) }
        guard edges != .none, let r = rings.last, let foot = rings.first else { return }
        for i in r.indices { line(r[i], r[(i + 1) % r.count]) }
        guard edges == .all else { return }
        for i in r.indices {
            line(foot[i], foot[(i + 1) % r.count])
            let a = foot[i] - foot[(i + r.count - 1) % r.count], b = foot[(i + 1) % r.count] - foot[i]
            if simd_dot(simd_normalize(a), simd_normalize(b)) < 0.8 { for (p, q) in zip(rings, rings.dropFirst()) { line(p[i], q[i]) } }
        }
    }

    /// Outlines one over the other along an axis. They may turn inwards and
    /// go down again: a basin.
    mutating func loft(_ layers: [(ring: [PlanPoint], at: Double)], _ surface: HouseSurface, axis: Axis = .z,
                       first: Bool = false, last: Bool = true, edges: Edges = .top) {
        skin(layers.map { l in
            l.ring.map { p in
                switch axis {
                case .x: Point(l.at, p.x, p.y)
                case .y: Point(p.y, l.at, p.x)
                case .z: Point(p.x, p.y, l.at)
                }
            }
        }, surface, first: first, last: last, edges: edges)
    }

    /// A box with its upper edges taken off.
    mutating func box(_ x0: Double, _ y0: Double, _ z0: Double, _ x1: Double, _ y1: Double, _ z1: Double,
                      _ surface: HouseSurface, bevel: Double = 0, under: Bool = false, edges: Edges = .top) {
        guard x1 - x0 > 2.1 * bevel, y1 - y0 > 2.1 * bevel, z1 - z0 > bevel, x1 > x0, y1 > y0 else { return }
        let whole = Self.rect(x0, y0, x1, y1)
        if bevel > 0 {
            loft([(whole, z0), (whole, z1 - bevel), (Self.rect(x0 + bevel, y0 + bevel, x1 - bevel, y1 - bevel), z1)], surface,
                 first: under, edges: edges)
        } else {
            loft([(whole, z0), (whole, z1)], surface, first: under, edges: edges)
        }
    }

    /// Soft: round corners, and thinner at its rim.
    mutating func cushion(_ x0: Double, _ y0: Double, _ z0: Double, _ x1: Double, _ y1: Double, _ z1: Double,
                          _ surface: HouseSurface = .soft, axis: Axis = .z, round r: Double = 0.06) {
        guard x1 - x0 > 0.01, y1 - y0 > 0.01, z1 > z0 else { return }
        let e = min(0.035, (z1 - z0) * 0.35, (x1 - x0) * 0.2, (y1 - y0) * 0.2)
        func ring(_ d: Double) -> [PlanPoint] { Self.round(x0 + d, y0 + d, x1 - d, y1 - d, r) }
        loft([(ring(e * 0.6), z0), (ring(0), z0 + e), (ring(0), z1 - e), (ring(e * 0.45), z1 - e * 0.3), (ring(e * 1.5), z1)], surface,
             axis: axis, first: axis != .z)
    }

    /// Standing on its end, leaning back.
    mutating func leaning(_ x0: Double, _ x1: Double, foot: ClosedRange<Double>, head: ClosedRange<Double>, _ z0: Double, _ z1: Double,
                          _ surface: HouseSurface = .soft, round r: Double = 0.05) {
        func ring(_ y: ClosedRange<Double>, _ d: Double) -> [PlanPoint] {
            Self.round(x0 + d, y.lowerBound + d, x1 - d, y.upperBound - d, r)
        }
        let e = min(0.03, (head.upperBound - head.lowerBound) * 0.25)
        guard x1 - x0 > 4 * e, z1 - z0 > 2 * e else { return }
        loft([(ring(foot, 0), z0), (ring(head, 0), z1 - e), (ring(head, e), z1)], surface)
    }

    /// A round bar, as thick at both ends.
    mutating func bar(_ a: Point, _ b: Point, _ r: Double, _ surface: HouseSurface, sides: Int = 6, lids: Bool = false, edge: Bool = false) {
        bar(a, b, r, r, surface, sides: sides, lids: lids, edge: edge)
    }
    /// A round bar.
    mutating func bar(_ a: Point, _ b: Point, _ r: Double, _ s: Double, _ surface: HouseSurface, sides: Int = 6,
                      lids: Bool = false, edge: Bool = false) {
        let d = b - a, l = simd_length(d)
        guard l > 1e-4 else { return }
        let w = d / l, u = simd_normalize(simd_cross(abs(w.z) > 0.9 ? Point(1, 0, 0) : Point(0, 0, 1), w)), v = simd_cross(w, u)
        func ring(_ at: Point, _ r: Double) -> [Point] {
            (0..<sides).map { k in
                let t = (Double(k) + 0.5) / Double(sides) * 2 * .pi
                return at + (u * cos(t) + v * sin(t)) * r
            }
        }
        skin([ring(a, r), ring(b, s)], surface, first: lids, last: lids, edges: .none)
        if edge { line(a, b) }
    }

    /// A rail that may slope: its ends stand upright. `profile` is seen
    /// along it, x to the left of the way it goes.
    mutating func beam(_ a: Point, _ b: Point, _ profile: [PlanPoint], _ surface: HouseSurface, edges: Edges = .top) {
        let d = PlanPoint(b.x - a.x, b.y - a.y), l = PlaneMath.length(d)
        guard l > 1e-3 else { return }
        let left = Point(-d.y / l, d.x / l, 0)
        let ring = { (at: Point) in profile.map { at + left * $0.x + Point(0, 0, $0.y) } }
        skin([ring(a), ring(b)], surface, first: true, last: true, edges: .none)
        guard edges != .none, let top = profile.map(\.y).max() else { return }
        for p in profile where p.y > top - 1e-6 { line(a + left * p.x + Point(0, 0, p.y), b + left * p.x + Point(0, 0, p.y)) }
    }

    private mutating func lid(_ r: [Point], _ surface: HouseSurface) {
        for i in 1..<max(2, r.count - 1) where i + 1 < r.count { face(r[0], r[i], r[i + 1], surface) }
    }

    private mutating func face(_ a: Point, _ b: Point, _ c: Point, _ surface: HouseSurface) {
        let n = simd_cross(b - a, c - a), l = simd_length(n)
        guard l > 1e-9 else { return }
        faces.append(Face(a: a, b: b, c: c, n: n / l, surface: surface))
    }

    /// A sheet of glass, standing along x or along y.
    mutating func pane(_ a: PlanPoint, _ b: PlanPoint, _ z0: Double, _ z1: Double) {
        guard PlaneMath.length(b - a) > 0.02, z1 > z0 else { return }
        var s = HouseSolids()
        let t = b.x - a.x > b.y - a.y ? PlanPoint(0, 0.004) : PlanPoint(0.004, 0), low = a - t, high = b + t
        s.box(low.x, low.y, z0, high.x, high.y, z1, .glass, edges: .none)
        glass += s.faces
        let p = [Point(a, z0), Point(b, z0), Point(b, z1), Point(a, z1)]
        for i in p.indices { rims.append((p[i], p[(i + 1) % 4])) }
    }

    mutating func line(_ a: Point, _ b: Point) { lines.append((a, b)) }
}

/// Where a thing stands and which way it looks.
struct HouseStand {
    var middle: PlanPoint
    /// A unit vector.
    var front: PlanPoint
    /// Its floor.
    var z = 0.0
    var side: PlanPoint { PlanPoint(front.y, -front.x) }

    func plan(_ p: PlanPoint) -> PlanPoint { middle + side * p.x + front * p.y }
    func place(_ p: SIMD3<Double>) -> SIMD3<Double> { SIMD3(plan(PlanPoint(p.x, p.y)), p.z + z) }
    func turn(_ n: SIMD3<Double>) -> SIMD3<Double> { SIMD3(side * n.x + front * n.y, n.z) }

    /// The plan as it is.
    static let plan = HouseStand(middle: .zero, front: PlanPoint(0, 1))
}

extension HouseMesher {
    mutating func add(_ s: HouseSolids, _ at: HouseStand, room: Int?, cut: HouseMesh.Cut = .press) {
        for f in s.faces { triangle(at.place(f.a), at.place(f.b), at.place(f.c), at.turn(f.n), room, f.surface, cut) }
        for l in s.lines { line(at.place(l.0), at.place(l.1), cut) }
        for l in s.rims { line(at.place(l.0), at.place(l.1)) }
    }
    /// Only its glass.
    mutating func add(glass s: HouseSolids, _ at: HouseStand, room: Int?) {
        for f in s.glass { triangle(at.place(f.a), at.place(f.b), at.place(f.c), at.turn(f.n), room, .glass) }
    }
}
