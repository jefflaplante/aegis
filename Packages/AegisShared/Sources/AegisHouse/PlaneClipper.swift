import Foundation

/// Union, difference and intersection of plan outlines.
///
/// A plan's walls overlap along shared edges and meet at hairline angles.
/// Everything is put on a 0.1 mm grid of whole numbers first, and every
/// segment is cut wherever another one meets it (snap rounding), so two
/// segments share an end or nothing. Which side of each piece is solid is
/// then counted exactly, without a tolerance.
public enum PlaneClipper {
    /// Grid steps per metre.
    static let grid = 10_000.0
    /// Rings smaller than this (in grid steps squared, 1 mm²) are dust.
    static let dust: Int64 = 100

    struct Cell: Hashable, Comparable {
        var x: Int64, y: Int64
        static func < (a: Cell, b: Cell) -> Bool { (a.x, a.y) < (b.x, b.y) }
        static func - (a: Cell, b: Cell) -> Cell { Cell(x: a.x - b.x, y: a.y - b.y) }
    }

    static func cell(_ p: PlanPoint) -> Cell {
        Cell(x: Int64((p.x * grid).rounded()), y: Int64((p.y * grid).rounded()))
    }
    static func point(_ c: Cell) -> PlanPoint { PlanPoint(Double(c.x) / grid, Double(c.y) / grid) }
    static func cross(_ a: Cell, _ b: Cell) -> Int64 { a.x * b.y - a.y * b.x }
    static func dot(_ a: Cell, _ b: Cell) -> Int64 { a.x * b.x + a.y * b.y }

    /// The union of plain outlines, whichever way round they run.
    public static func union(_ rings: [[PlanPoint]]) -> [PlanePolygon] {
        combine(rings.map { PlanePolygon(outer: $0) }, []) { a, _ in a }
    }
    public static func union(_ a: [PlanePolygon], _ b: [PlanePolygon] = []) -> [PlanePolygon] {
        combine(a + b, []) { a, _ in a }
    }
    public static func subtract(_ b: [PlanePolygon], from a: [PlanePolygon]) -> [PlanePolygon] {
        a.isEmpty ? [] : combine(a, b) { a, b in a && !b }
    }
    public static func intersection(_ a: [PlanePolygon], _ b: [PlanePolygon]) -> [PlanePolygon] {
        a.isEmpty || b.isEmpty ? [] : combine(a, b) { a, b in a && b }
    }

    // MARK: -

    private struct Piece {
        var a: Cell, b: Cell // a < b
        var wa: Int, wb: Int // how often each side's outlines run a to b
    }

    private struct Pair: Hashable { var a: Cell, b: Cell }

    private static func combine(_ A: [PlanePolygon], _ B: [PlanePolygon],
                                keep: (Bool, Bool) -> Bool) -> [PlanePolygon] {
        var weights: [Pair: (Int, Int)] = [:]
        func add(_ a: Cell, _ b: Cell, _ wa: Int, _ wb: Int) {
            guard a != b else { return }
            let k = a < b ? Pair(a: a, b: b) : Pair(a: b, b: a), s = a < b ? 1 : -1
            let w = weights[k] ?? (0, 0)
            weights[k] = (w.0 + s * wa, w.1 + s * wb)
        }
        for (polygons, wa, wb) in [(A, 1, 0), (B, 0, 1)] {
            for polygon in polygons {
                for (i, ring) in polygon.rings.enumerated() {
                    var cells = ring.map(cell)
                    if (PlaneMath.signedArea(ring) < 0) == (i == 0) { cells.reverse() }
                    guard cells.count > 2, var last = cells.last else { continue }
                    for c in cells {
                        add(last, c, wa, wb)
                        last = c
                    }
                }
            }
        }
        // Cutting moves a piece by up to half a step, which can make it meet
        // another one; again until nothing is cut. Each pass only adds
        // corners, so this ends; the limit is a guard.
        for _ in 0..<40 {
            let old = weights.keys.sorted { (p: Pair, q: Pair) -> Bool in p.a == q.a ? p.b < q.b : p.a < q.a }
            let cuts = cutPoints(old)
            guard cuts.contains(where: { !$0.isEmpty }) else { break }
            let was = weights
            weights = [:]
            for (i, k) in old.enumerated() {
                let w = was[k]!, d = k.b - k.a
                var last = k.a
                let along = cuts[i].sorted { (p: Cell, q: Cell) -> Bool in
                    let t = dot(p - k.a, d), u = dot(q - k.a, d)
                    return t == u ? p < q : t < u
                }
                for c in along + [k.b] {
                    add(last, c, w.0, w.1)
                    last = c
                }
            }
        }
        var pieces: [Piece] = []
        for (k, w) in weights where w.0 != 0 || w.1 != 0 { pieces.append(Piece(a: k.a, b: k.b, wa: w.0, wb: w.1)) }
        pieces.sort { (p: Piece, q: Piece) -> Bool in p.a == q.a ? p.b < q.b : p.a < q.a }
        return stitch(edges(pieces, keep: keep))
    }

    /// For each segment, the grid points inside it that it must pass through:
    /// where it crosses another, and any corner it comes within a step of.
    private static func cutPoints(_ s: [Pair]) -> [[Cell]] {
        var corners = Set<Cell>()
        for k in s {
            corners.insert(k.a)
            corners.insert(k.b)
        }
        for i in s.indices {
            let p = s[i], d = p.b - p.a, y0 = min(p.a.y, p.b.y), y1 = max(p.a.y, p.b.y)
            for j in (i + 1)..<max(i + 1, s.count) {
                let q = s[j]
                if q.a.x > p.b.x { break } // sorted by a.x
                if max(q.a.y, q.b.y) < y0 || min(q.a.y, q.b.y) > y1 { continue }
                let e = q.b - q.a, den = cross(d, e)
                guard den != 0 else { continue }
                let r = q.a - p.a, t = cross(r, e), u = cross(r, d), n = abs(den), g: Int64 = den > 0 ? 1 : -1
                guard t * g > 0, t * g < n, u * g > 0, u * g < n else { continue }
                let f = Double(t) / Double(den)
                corners.insert(Cell(x: p.a.x + Int64((f * Double(d.x)).rounded()),
                                    y: p.a.y + Int64((f * Double(d.y)).rounded())))
            }
        }
        let sorted = corners.sorted()
        return s.map { k in
            var out: [Cell] = []
            let d = k.b - k.a, l = dot(d, d), y0 = min(k.a.y, k.b.y) - 1, y1 = max(k.a.y, k.b.y) + 1
            var lo = 0, hi = sorted.count
            while lo < hi {
                let m = (lo + hi) / 2
                if sorted[m].x < k.a.x - 1 { lo = m + 1 } else { hi = m }
            }
            while lo < sorted.count, sorted[lo].x <= k.b.x + 1 {
                let c = sorted[lo]
                lo += 1
                if c.y < y0 || c.y > y1 || c == k.a || c == k.b { continue }
                let r = c - k.a, t = dot(r, d)
                guard t > 0, t < l else { continue }
                // Within 0.71 of a step, half a cell's diagonal.
                let off = Double(cross(d, r))
                if off * off <= 0.5 * Double(l) { out.append(c) }
            }
            return out
        }
    }

    /// The pieces with solid on exactly one side, turned so it is on the left.
    private static func edges(_ s: [Piece], keep: (Bool, Bool) -> Bool) -> [(Cell, Cell)] {
        var out: [(Cell, Cell)] = []
        for e in s {
            // Everything is doubled, so the middle is a whole number. Look
            // from it to infinity: up, or for an upright piece, along x.
            let mx = e.a.x + e.b.x, my = e.a.y + e.b.y
            var ra = 0, rb = 0
            if e.a.x != e.b.x {
                for o in s {
                    if 2 * o.a.x > mx { break }
                    guard 2 * o.b.x > mx else { continue } // half open: a corner counts once
                    let d = o.b - o.a
                    let side = d.x * (my - 2 * o.a.y) - d.y * (mx - 2 * o.a.x)
                    if side < 0 { // the middle is below o
                        ra -= o.wa
                        rb -= o.wb
                    }
                }
                // Now the count just above e; just below it is e's more to the right.
                let left = keep(ra != 0, rb != 0), right = keep(ra - e.wa != 0, rb - e.wb != 0)
                if left != right { out.append(left ? (e.a, e.b) : (e.b, e.a)) }
            } else {
                for o in s where (2 * o.a.y > my) != (2 * o.b.y > my) {
                    if o.a == e.a && o.b == e.b { continue }
                    let up = o.b.y > o.a.y, lo = up ? o.a : o.b, hi = up ? o.b : o.a, d = hi - lo
                    let side = d.x * (my - 2 * lo.y) - d.y * (mx - 2 * lo.x)
                    if side > 0 { // the middle is left of o
                        ra += up ? o.wa : -o.wa
                        rb += up ? o.wb : -o.wb
                    }
                }
                let left = keep(ra + e.wa != 0, rb + e.wb != 0), right = keep(ra != 0, rb != 0)
                if left != right { out.append(left ? (e.a, e.b) : (e.b, e.a)) }
            }
        }
        return out
    }

    /// Whether `v` lies ahead of `w` when turning clockwise from `r`.
    static func clockwiseBefore(from r: Cell, _ v: Cell, _ w: Cell) -> Bool {
        func half(_ q: Cell) -> Int { // 0: clockwise within half a turn of r, 1: the rest
            let c = cross(r, q)
            return c < 0 || (c == 0 && dot(r, q) < 0) ? 0 : 1
        }
        let a = half(v), b = half(w)
        return a != b ? a < b : cross(v, w) < 0
    }

    private static func stitch(_ edges: [(Cell, Cell)]) -> [PlanePolygon] {
        var from: [Cell: [Int]] = [:]
        for (i, e) in edges.enumerated() { from[e.0, default: []].append(i) }
        var used = [Bool](repeating: false, count: edges.count)
        var outers: [[Cell]] = [], holes: [[Cell]] = []
        func close(_ ring: [Cell]) {
            guard ring.count > 2 else { return }
            var s: Int64 = 0, a = ring[ring.count - 1]
            for b in ring {
                s += cross(a, b)
                a = b
            }
            if abs(s) < 2 * dust { return }
            // Corners on a straight run go, except where rings touch.
            var slim: [Cell] = []
            for (i, c) in ring.enumerated() {
                let p = ring[(i + ring.count - 1) % ring.count], n = ring[(i + 1) % ring.count]
                if (from[c]?.count ?? 0) > 1 || cross(c - p, n - c) != 0 { slim.append(c) }
            }
            if s > 0 { outers.append(slim) } else { holes.append(slim) }
        }
        for start in edges.indices where !used[start] {
            var path = [edges[start].0], at: [Cell: Int] = [edges[start].0: 0]
            var i = start
            while true {
                used[i] = true
                let (a, b) = edges[i]
                if let k = at[b] { // back where the path has been: a ring
                    let ring = Array(path[k...])
                    close(ring)
                    for c in ring.dropFirst() { at[c] = nil }
                    path.removeSubrange((k + 1)...)
                } else {
                    at[b] = path.count
                    path.append(b)
                }
                let back = a - b
                var next: Int?
                for j in from[b] ?? [] where !used[j] {
                    if let n = next, !clockwiseBefore(from: back, edges[j].1 - b, edges[n].1 - b) { continue }
                    next = j
                }
                guard let n = next else { break }
                i = n
            }
        }
        let sized = outers.map { ($0, PlanePolygon(outer: $0.map(point))) }
            .sorted { $0.1.area < $1.1.area }
        var result = sized.map(\.1)
        for h in holes {
            // The middle of a side is on no other ring; the smallest outline around it.
            let p = Cell(x: h[0].x + h[1].x, y: h[0].y + h[1].y)
            if let k = sized.firstIndex(where: { containsDoubled($0.0, p) }) { result[k].holes.append(h.map(point)) }
        }
        return result.reversed()
    }

    private static func containsDoubled(_ r: [Cell], _ p: Cell) -> Bool {
        var inside = false, b = r[r.count - 1]
        for a in r {
            if (2 * a.y > p.y) != (2 * b.y > p.y) {
                let lo = a.y < b.y ? a : b, hi = a.y < b.y ? b : a, d = hi - lo
                if d.x * (p.y - 2 * lo.y) - d.y * (p.x - 2 * lo.x) > 0 { inside.toggle() }
            }
            b = a
        }
        return inside
    }
}
