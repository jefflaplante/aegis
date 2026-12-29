import Foundation

/// Cuts an outline with holes into triangles, counter-clockwise. Works on the
/// clipper's whole-number grid, so every test is exact.
public enum PlaneTriangulator {
    typealias Cell = PlaneClipper.Cell

    public static func triangles(_ polygon: PlanePolygon) -> [(PlanPoint, PlanPoint, PlanPoint)] {
        func ring(_ r: [PlanPoint], hole: Bool) -> [Cell] {
            var out: [Cell] = []
            for c in r.map(PlaneClipper.cell) where out.last != c { out.append(c) }
            while out.count > 1, out.first == out.last { out.removeLast() }
            if (PlaneMath.signedArea(r) < 0) != hole { out.reverse() }
            return out
        }
        var outline = ring(polygon.outer, hole: false)
        guard outline.count > 2 else { return [] }
        var holes = polygon.holes.map { ring($0, hole: true) }.filter { $0.count > 2 }
        holes.sort { ($0.max() ?? $0[0]) > ($1.max() ?? $1[0]) }
        while !holes.isEmpty {
            // Join the first hole that can see the outline.
            guard let k = holes.indices.first(where: { join(holes[$0], to: &outline, others: holes) }) else { break }
            holes.remove(at: k)
        }
        return clip(outline).map { (PlaneClipper.point($0.0), PlaneClipper.point($0.1), PlaneClipper.point($0.2)) }
    }

    private static func turn(_ a: Cell, _ b: Cell, _ c: Cell) -> Int64 { PlaneClipper.cross(b - a, c - a) }

    /// Whether going from corner b towards c starts inside the solid.
    private static func opens(_ a: Cell, _ b: Cell, _ next: Cell, towards c: Cell) -> Bool {
        let l = turn(a, b, c) > 0, r = turn(b, next, c) > 0, bend = turn(a, b, next)
        if bend > 0 { return l && r }
        if bend == 0, PlaneClipper.dot(b - a, next - b) < 0 { return true } // the tip of a cut
        return l || r
    }

    private static func onOpen(_ p: Cell, _ a: Cell, _ b: Cell) -> Bool {
        guard p != a, p != b, turn(a, b, p) == 0 else { return false }
        return PlaneClipper.dot(p - a, b - a) > 0 && PlaneClipper.dot(p - b, a - b) > 0
    }

    private static func blocked(_ p: Cell, _ q: Cell, by r: [Cell]) -> Bool {
        var a = r[r.count - 1]
        for b in r {
            if onOpen(b, p, q) { return true }
            let s = turn(p, q, a), t = turn(p, q, b)
            if (s > 0 && t < 0) || (s < 0 && t > 0) {
                let u = turn(a, b, p), v = turn(a, b, q)
                if (u > 0 && v < 0) || (u < 0 && v > 0) { return true }
            }
            if onOpen(p, a, b) || onOpen(q, a, b), s != 0 || t != 0 {
                // p or q lies on a side it is not a corner of: rings that
                // touch. Going along it is fine, through it is not.
                let end = onOpen(p, a, b) ? q : p
                if turn(a, b, end) < 0 { return true }
            }
            a = b
        }
        return false
    }

    private static func join(_ hole: [Cell], to outline: inout [Cell], others: [[Cell]]) -> Bool {
        var pairs: [(Int64, Int, Int)] = []
        pairs.reserveCapacity(hole.count * outline.count)
        for (i, h) in hole.enumerated() {
            for (j, o) in outline.enumerated() {
                let d = h - o
                pairs.append((PlaneClipper.dot(d, d), i, j))
            }
        }
        pairs.sort { $0 < $1 }
        let n = outline.count, m = hole.count
        for (d, i, j) in pairs {
            let h = hole[i], o = outline[j], before = outline[(j + n - 1) % n], after = outline[(j + 1) % n]
            if d == 0 {
                guard opens(before, o, after, towards: hole[(i + 1) % m]) else { continue }
            } else {
                guard opens(before, o, after, towards: h), !blocked(o, h, by: outline),
                      !others.contains(where: { blocked(o, h, by: $0) }) else { continue }
            }
            var way = Array(hole[i...]) + Array(hole[..<i])
            if d != 0 { way += [h, o] } else { way = Array(way.dropFirst()) + [h] }
            outline.insert(contentsOf: way, at: j + 1)
            return true
        }
        return false
    }

    private static func clip(_ outline: [Cell]) -> [(Cell, Cell, Cell)] {
        var r = outline, out: [(Cell, Cell, Cell)] = []
        out.reserveCapacity(r.count)
        // How strict: a clean ear; then corners on its rim allowed; then any
        // convex corner, so that this ends whatever it is given.
        func ear(_ i: Int, _ level: Int) -> Bool {
            let n = r.count, a = r[(i + n - 1) % n], b = r[i], c = r[(i + 1) % n]
            guard turn(a, b, c) > 0 else { return false }
            if level == 2 || n == 3 { return true }
            guard opens(r[(i + n - 2) % n], a, b, towards: c) || turn(r[(i + n - 2) % n], a, c) == 0,
                  opens(b, c, r[(i + 2) % n], towards: a) || turn(c, r[(i + 2) % n], a) == 0 else { return false }
            for v in r where v != a && v != b && v != c {
                let s = turn(a, b, v), t = turn(b, c, v), u = turn(c, a, v)
                if level == 0 ? (s >= 0 && t >= 0 && u >= 0) : (s > 0 && t > 0 && u > 0) { return false }
            }
            return true
        }
        var i = 0, idle = 0, level = 0
        while r.count > 2 {
            i %= r.count
            let n = r.count, a = r[(i + n - 1) % n], b = r[i], c = r[(i + 1) % n]
            if a == b || b == c || a == c || (level > 0 && turn(a, b, c) == 0) {
                r.remove(at: i)
                idle = 0
                level = 0
            } else if ear(i, level) {
                out.append((a, b, c))
                r.remove(at: i)
                i += 1 // skip one, for fewer slivers
                idle = 0
                level = 0
            } else {
                i += 1
                idle += 1
                if idle > r.count {
                    if level == 2 { break }
                    level += 1
                    idle = 0
                }
            }
        }
        return out
    }
}
