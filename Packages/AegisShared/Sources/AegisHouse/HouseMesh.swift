import Foundation
import simd

/// What a surface is, for its colour. The shader knows the first two by number.
public enum HouseSurface: UInt8, Sendable, CaseIterable {
    case wall, floor, object, door, stair, rail, glass
    /// Cushions and bedding; worktops and table tops; metal and china; what
    /// is black: a hob, a screen, a toe kick.
    case soft, top, bright, dark
}

/// Triangles in the scene's frame, three corners each, grouped so that the
/// faces of one kind that look into one room are one run.
public struct HouseMesh: Sendable {
    public struct Part: Sendable, Equatable {
        /// Index into `HouseModel.rooms`; nil for faces that look outside.
        public var room: Int?
        public var surface: HouseSurface
        /// Into `positions`; a multiple of three.
        public var vertices: Range<Int>
    }

    public var positions: [SIMD3<Float>] = []
    public var normals: [SIMD3<Float>] = []
    public var parts: [Part] = []
    /// Edge lines, two ends each.
    public var lines: [SIMD3<Float>] = []
    /// What becomes of each corner and line end in the cut-away view.
    public var cuts: [Cut] = [], lineCuts: [Cut] = []

    /// How a shape is cut where the walls are.
    public enum Cut: Sendable, Equatable {
        /// What is above comes down to the cut and closes it: a wall.
        case press
        /// A face above the cut is gone.
        case vanish
        /// The lid of a cupboard: it closes the cut, while its foot (metres)
        /// is below it.
        case lid(foot: Float)
    }

    /// The positions with everything above `top` pressed down to it: the
    /// cut-away view.
    public func positions(below top: Float) -> [SIMD3<Float>] {
        positions.indices.map { Self.pressed(positions, cuts, $0, below: top, corners: 3) }
    }

    /// One corner of a shape of `n`; one that is gone shrinks to a point.
    @inline(__always)
    static func pressed(_ p: [SIMD3<Float>], _ cuts: [Cut], _ i: Int, below top: Float, corners n: Int) -> SIMD3<Float> {
        var q = p[i]
        guard q.y > top else { return q }
        let first = i - i % n
        switch cuts.isEmpty ? .press : cuts[i] {
        case .press: break
        case .vanish: if (first..<first + n).allSatisfy({ p[$0].y > top }) { q = p[first] }
        case .lid(let foot): if foot >= top { q = p[first] }
        }
        return SIMD3(q.x, min(q.y, top), q.z)
    }

    /// The edge lines as thin three-sided bars, for a renderer without
    /// lines: positions and normals, three corners a triangle.
    public static func bars(_ lines: [SIMD3<Float>], width: Float) -> (positions: [SIMD3<Float>], normals: [SIMD3<Float>]) {
        var p: [SIMD3<Float>] = [], n: [SIMD3<Float>] = []
        p.reserveCapacity(lines.count * 9)
        n.reserveCapacity(lines.count * 9)
        for i in stride(from: 0, to: lines.count - 1, by: 2) {
            let a = lines[i], b = lines[i + 1], d = b - a, l = simd_length(d)
            guard l > 1e-5 else { continue }
            let u = simd_normalize(simd_cross(d, abs(d.y) > 0.9 * l ? SIMD3(1, 0, 0) : SIMD3(0, 1, 0)))
            let v = simd_cross(d / l, u)
            let r = (0..<3).map { k -> SIMD3<Float> in
                let t = Float(k) * 2 * .pi / 3
                return (u * cos(t) + v * sin(t)) * width / 2
            }
            for k in 0..<3 {
                let s = r[k], t = r[(k + 1) % 3], m = simd_normalize(s + t)
                p += [a + s, b + t, b + s, a + s, a + t, b + t]
                n += Array(repeating: m, count: 6)
            }
        }
        return (p, n)
    }
}

/// Collects faces given in the plan's frame.
struct HouseMesher {
    var roomAt: (PlanPoint) -> Int?
    private struct Key: Hashable { var room: Int; var surface: UInt8 }
    private typealias Faces = (p: [SIMD3<Float>], n: [SIMD3<Float>], cut: [HouseMesh.Cut])
    private var faces: [Key: Faces] = [:]
    private var lines: [SIMD3<Float>] = [], lineCuts: [HouseMesh.Cut] = []
    private var drawn = Set<[Int32]>()

    init(roomAt: @escaping (PlanPoint) -> Int?) { self.roomAt = roomAt }

    /// a, b, c run counter-clockwise seen from where n points.
    mutating func triangle(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ c: SIMD3<Double>,
                           _ n: SIMD3<Double>, _ room: Int?, _ surface: HouseSurface, _ cut: HouseMesh.Cut = .press) {
        let w = HouseFrame.world(n)
        Self.add(&faces[Key(room: room ?? -1, surface: surface.rawValue), default: ([], [], [])],
                 HouseFrame.world(a), HouseFrame.world(b), HouseFrame.world(c), w, cut)
    }

    private static func add(_ f: inout Faces, _ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>,
                            _ n: SIMD3<Float>, _ cut: HouseMesh.Cut) {
        f.p.append(a)
        f.p.append(b)
        f.p.append(c)
        for _ in 0..<3 {
            f.n.append(n)
            f.cut.append(cut)
        }
    }

    mutating func line(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ cut: HouseMesh.Cut = .press) {
        let p = HouseFrame.world(a), q = HouseFrame.world(b)
        // Neighbouring pieces share edges; once each is enough.
        let k = { (v: SIMD3<Float>) in [Int32((v.x * 1000).rounded()), Int32((v.y * 1000).rounded()), Int32((v.z * 1000).rounded())] }
        let s = k(p), t = k(q)
        guard s != t, drawn.insert(s.lexicographicallyPrecedes(t) ? s + t : t + s).inserted else { return }
        lines += [p, q]
        lineCuts += [cut, cut]
    }

    /// A flat or sloping face, seen from above or from below.
    mutating func cap(_ polygon: PlanePolygon, up: Bool, _ surface: HouseSurface, room: Int? = nil,
                      z: (PlanPoint) -> Double) {
        for (a, b, c) in PlaneTriangulator.triangles(polygon) {
            let p = SIMD3(a, z(a)), q = SIMD3(b, z(b)), r = SIMD3(c, z(c))
            var n = simd_cross(q - p, r - p)
            let l = simd_length(n)
            guard l > 0 else { continue }
            n /= up ? l : -l
            let at = room ?? roomAt((a + b + c) / 3)
            if up { triangle(p, q, r, n, at, surface) } else { triangle(p, r, q, n, at, surface) }
        }
    }

    struct Style {
        var room: Int?
        var under = false // the bottom shows too
        var edges = true
        var foot = true // edge lines along the bottom
    }

    mutating func prism(_ polygons: [PlanePolygon], _ z0: Double, _ z1: Double,
                        _ surface: HouseSurface, _ style: Style = Style()) {
        guard z1 > z0 else { return }
        for polygon in polygons {
            for (k, r) in polygon.rings.enumerated() {
                let ring = (PlaneMath.signedArea(r) > 0) == (k == 0) ? r : r.reversed()
                let n = ring.count
                for i in 0..<n {
                    let a = ring[i], b = ring[(i + 1) % n], d = b - a, l = PlaneMath.length(d)
                    guard l > 1e-4 else { continue }
                    let out = PlanPoint(d.y, -d.x) / l
                    let room = style.room ?? roomAt((a + b) / 2 + out * 0.12)
                    let A = SIMD3(a, z0), B = SIMD3(b, z0), C = SIMD3(b, z1), D = SIMD3(a, z1), N = SIMD3(out, 0)
                    if room == nil, surface == .wall {
                        // Lamps outside light it: in pieces, or a long wall
                        // would have too few colours for a soft pool.
                        pieces(A, B, D, N, surface)
                    } else {
                        triangle(A, B, C, N, room, surface)
                        triangle(A, C, D, N, room, surface)
                    }
                    guard style.edges else { continue }
                    line(D, C)
                    if style.foot { line(A, B) }
                    let e = a - ring[(i + n - 1) % n]
                    if abs(atan2(e.x * d.y - e.y * d.x, e.x * d.x + e.y * d.y)) > 0.3 { line(A, D) }
                }
            }
            cap(polygon, up: true, surface, room: style.room) { _ in z1 }
            if style.under { cap(polygon, up: false, surface, room: style.room) { _ in z0 } }
        }
    }

    /// The upright face from `a` along to `b` and up to `d`, in pieces of
    /// about a metre.
    private mutating func pieces(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ d: SIMD3<Double>, _ n: SIMD3<Double>, _ surface: HouseSurface) {
        let u = b - a, v = d - a
        let nu = max(1, Int((simd_length(u) / 1.2).rounded(.up))), nv = max(1, Int((simd_length(v) / 1.4).rounded(.up)))
        func at(_ i: Int, _ j: Int) -> SIMD3<Double> { a + u * (Double(i) / Double(nu)) + v * (Double(j) / Double(nv)) }
        for i in 0..<nu {
            for j in 0..<nv {
                let p = at(i, j), q = at(i + 1, j), r = at(i + 1, j + 1), s = at(i, j + 1)
                triangle(p, q, r, n, nil, surface)
                triangle(p, r, s, n, nil, surface)
            }
        }
    }

    /// Closes a cupboard where the walls are cut. Whole, it is just inside.
    mutating func lid(_ ring: [PlanPoint], at z: Double, foot: Double, room: Int?) {
        let cut = HouseMesh.Cut.lid(foot: Float(foot)), up = SIMD3<Double>(0, 0, 1)
        for (a, b, c) in PlaneTriangulator.triangles(PlaneClipper.union([ring])[0]) {
            triangle(SIMD3(a, z), SIMD3(b, z), SIMD3(c, z), up, room, .top, cut)
        }
        for i in ring.indices { line(SIMD3(ring[i], z), SIMD3(ring[(i + 1) % ring.count], z), cut) }
    }

    func mesh() -> HouseMesh {
        var m = HouseMesh()
        (m.lines, m.lineCuts) = (lines, lineCuts)
        for (k, f) in faces.sorted(by: { ($0.key.room, $0.key.surface) < ($1.key.room, $1.key.surface) }) {
            let start = m.positions.count
            m.positions += f.p
            m.normals += f.n
            m.cuts += f.cut
            m.parts.append(.init(room: k.room < 0 ? nil : k.room, surface: HouseSurface(rawValue: k.surface)!,
                                 vertices: start..<m.positions.count))
        }
        return m
    }
}
