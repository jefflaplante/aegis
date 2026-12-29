import Foundation
import simd

/// A railing: posts at its ends and corners, a top rail, a bottom rail off
/// the floor, and upright spindles between them. Along stairs it slopes.
struct HouseRailing {
    static let height = 0.95, apart = 0.1, post = 0.09

    /// Where it goes, and its posts.
    private(set) var paths: [[PlanPoint]] = []
    private(set) var posts: [PlanPoint] = []

    init(_ entities: [HousePlan.Entity], walls: [PlanePolygon]) {
        var open: [[PlanPoint]] = []
        for e in entities {
            // A small closed square is a post.
            let ring = e.ring, small = (PlaneMath.sides(ring).max() ?? 0) < 0.35
            if e.isClosed, small { posts.append(PlaneMath.middle(ring)) } else { open.append(e.points) }
        }
        // Drawn as its two sides, it is still one.
        while let a = open.popLast() {
            if let i = open.firstIndex(where: { Self.isSide($0, of: a) || Self.isSide($0.reversed(), of: a) }) {
                let b = Self.isSide(open[i], of: a) ? open[i] : open[i].reversed()
                open.remove(at: i)
                paths.append(zip(a, b).map { ($0 + $1) / 2 })
            } else {
                paths.append(a)
            }
        }
        paths = paths.filter { p in zip(p, p.dropFirst()).contains { PlaneMath.length($1 - $0) > 0.05 } }.reversed()
        for path in paths {
            for (i, p) in path.enumerated() where !posts.contains(where: { PlaneMath.length($0 - p) < 0.2 }) {
                if i > 0, i < path.count - 1, simd_dot(simd_normalize(p - path[i - 1]), simd_normalize(path[i + 1] - p)) > 0.95 { continue }
                // Against a wall it needs none.
                if walls.contains(point: p) { continue }
                posts.append(p)
            }
        }
    }

    private static func isSide(_ a: [PlanPoint], of b: [PlanPoint]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { PlaneMath.length($0 - $1) < 0.14 }
    }

    private static let topProfile = [PlanPoint(-0.03, -0.045), PlanPoint(0.03, -0.045), PlanPoint(0.034, -0.02), PlanPoint(0.022, 0),
                                     PlanPoint(-0.022, 0), PlanPoint(-0.034, -0.02)]
    private static let lowProfile = HouseSolids.rect(-0.02, 0, 0.02, 0.035)

    func solids(ground: (PlanPoint) -> Double) -> HouseSolids {
        var s = HouseSolids()
        for path in paths {
            for (a, b) in zip(path, path.dropFirst()) {
                let l = PlaneMath.length(b - a)
                guard l > 0.05 else { continue }
                let za = ground(a), zb = ground(b)
                func at(_ t: Double, _ h: Double) -> SIMD3<Double> { SIMD3(a + (b - a) * t, za + (zb - za) * t + h) }
                s.beam(at(0, Self.height), at(1, Self.height), Self.topProfile, .rail)
                s.beam(at(0, 0.08), at(1, 0.08), Self.lowProfile, .rail)
                // Evenly between one post and the next.
                let on = posts.map { simd_dot($0 - a, b - a) / (l * l) }.enumerated()
                    .filter { PlaneMath.length(posts[$0.offset] - (a + (b - a) * min(1, max(0, $0.element)))) < 0.1 }
                    .map { min(1, max(0, $0.element)) }
                let stops = ([0, 1] + on).sorted()
                for (from, to) in zip(stops, stops.dropFirst()) where (to - from) * l > 0.12 {
                    let n = Int(((to - from) * l / Self.apart).rounded(.up))
                    for k in 1..<max(2, n) {
                        let t = from + (to - from) * Double(k) / Double(n)
                        s.bar(at(t, 0.1), at(t, Self.height - 0.03), 0.011, .rail, edge: true)
                    }
                }
            }
        }
        for p in posts {
            let z = ground(p), r = Self.post / 2
            s.loft([(HouseSolids.rect(p.x - r, p.y - r, p.x + r, p.y + r), z), (HouseSolids.rect(p.x - r, p.y - r, p.x + r, p.y + r), z + 1.0)], .rail, edges: .all)
            s.loft([(HouseSolids.rect(p.x - r - 0.012, p.y - r - 0.012, p.x + r + 0.012, p.y + r + 0.012), z + 1.0),
                    (HouseSolids.rect(p.x - r - 0.012, p.y - r - 0.012, p.x + r + 0.012, p.y + r + 0.012), z + 1.02),
                    (HouseSolids.rect(p.x - 0.015, p.y - 0.015, p.x + 0.015, p.y + 0.015), z + 1.045)], .rail, first: true)
        }
        return s
    }
}
