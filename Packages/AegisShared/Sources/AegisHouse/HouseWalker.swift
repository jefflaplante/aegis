import Foundation
import simd

/// The shortest way on foot, through real doors and up real stairs, clear of
/// walls and, where it can be, of furniture. A grid of 12 cm cells a floor.
///
/// The costs are Double: with Float the sums round, a cell can look better
/// than itself, and the search never ends.
public struct HouseWalker: Sendable {
    static let cell = 0.12

    struct Grid: Sendable {
        var low = PlanPoint.zero
        var width = 0, height = 0
        var cost: [Double] = [] // 0 blocked
        var room: [Int32] = []
        func at(_ i: Int) -> PlanPoint { low + PlanPoint(Double(i % width), Double(i / width)) * cell }
    }

    struct Stair: Sendable {
        var from: Int, to: Int
        var path: [SIMD3<Double>] // bottom first
    }

    let model: HouseModel
    let grids: [Grid]
    let stairs: [Stair]

    public init(_ model: HouseModel) {
        self.model = model
        grids = model.floors.map { Self.grid($0, model) }
        stairs = model.floors.flatMap { Self.stairs($0, model) }
    }

    /// The way from one point to another at floor level (plan frame, a point
    /// every 12 cm, evened out), or nil when there is none.
    public func route(from a: PlanPoint, floor f0: Int, to b: PlanPoint, floor f1: Int) -> [SIMD3<Double>]? {
        guard grids.indices.contains(f0), grids.indices.contains(f1),
              a.x.isFinite, a.y.isFinite, b.x.isFinite, b.y.isFinite else { return nil }
        var floor = f0, at = a, way: [SIMD3<Double>] = []
        while floor != f1 {
            let up = f1 > floor
            var best: (Double, [SIMD3<Double>], [SIMD3<Double>])?
            for s in stairs where (up ? s.from : s.to) == floor {
                let flight = up ? s.path : s.path.reversed()
                guard let l = flat(floor, at, PlanPoint(flight[0].x, flight[0].y)) else { continue }
                if best == nil || l.0 < best!.0 { best = (l.0, l.1, flight) }
            }
            guard let (_, walk, flight) = best, let end = flight.last else { return nil }
            way += walk + flight
            floor += up ? 1 : -1
            at = PlanPoint(end.x, end.y)
        }
        guard let l = flat(floor, at, b) else { return nil }
        return Self.even(way + l.1)
    }

    /// Where someone sent to `p` ends up: the nearest free place, in the same
    /// room if there is one.
    public func standing(near p: PlanPoint, floor: Int) -> PlanPoint? {
        guard grids.indices.contains(floor), let i = free(floor, p) else { return nil }
        return grids[floor].at(i)
    }

    /// One step by hand: where the feet are at `p`, coming from `feet` high
    /// on `floor`; nil when something is in the way. Stairs lead to the
    /// other floor.
    public func step(to p: PlanPoint, floor: Int, feet: Double) -> (floor: Int, z: Double)? {
        guard grids.indices.contains(floor), p.x.isFinite, p.y.isFinite else { return nil }
        for s in stairs where s.from == floor || s.to == floor {
            var best: (d: Double, z: Double)?
            for (a, b) in zip(s.path, s.path.dropFirst()) {
                let u = PlanPoint(a.x, a.y), v = PlanPoint(b.x, b.y) - u, l = simd_length_squared(v)
                let k = l > 0 ? min(1, max(0, simd_dot(p - u, v) / l)) : 0, d = simd_length(u + v * k - p)
                if d < 0.4, best == nil || d < best!.d { best = (d, a.z + (b.z - a.z) * k) }
            }
            if let z = best?.z, abs(z - feet) < 0.7, let low = s.path.first?.z, let high = s.path.last?.z {
                return (z < (low + high) / 2 ? s.from : s.to, z)
            }
        }
        let g = grids[floor]
        guard g.width > 0 else { return nil }
        let q = (p - g.low) / Self.cell, x = Int(q.x.rounded()), y = Int(q.y.rounded())
        guard x >= 0, y >= 0, x < g.width, y < g.height, g.cost[y * g.width + x] > 0 else { return nil }
        let z = model.ground(at: p, floor: floor)
        return abs(z - feet) < 0.7 ? (floor, z) : nil
    }

    // MARK: -

    private func free(_ floor: Int, _ p: PlanPoint) -> Int? {
        let g = grids[floor], room = model.room(at: p, floor: floor).map { Int32($0.id) }
        var best: Int?, inside: Int?, d0 = Double.infinity, d1 = Double.infinity
        for i in g.cost.indices where g.cost[i] > 0 {
            let d = PlaneMath.length(g.at(i) - p) + g.cost[i] * 0.15
            if d < d0 { (d0, best) = (d, i) }
            if d < d1, g.room[i] == room { (d1, inside) = (d, i) }
        }
        return inside ?? best
    }

    private func flat(_ floor: Int, _ a: PlanPoint, _ b: PlanPoint) -> (Double, [SIMD3<Double>])? {
        guard let s = free(floor, a), let t = free(floor, b) else { return nil }
        let g = grids[floor], w = g.width
        var dist = [Double](repeating: .infinity, count: g.cost.count)
        var from = [Int32](repeating: -1, count: g.cost.count)
        var heap = Heap()
        dist[s] = 0
        heap.push(0, s)
        while let (d, n) = heap.pop() {
            if n == t { break }
            if d > dist[n] { continue }
            let x = n % w, y = n / w
            for dy in -1...1 {
                for dx in -1...1 where dx != 0 || dy != 0 {
                    let u = x + dx, v = y + dy
                    guard u >= 0, v >= 0, u < w, v < g.height else { continue }
                    let k = v * w + u
                    guard g.cost[k] > 0 else { continue }
                    // Not between two blocked corners.
                    if dx != 0, dy != 0, g.cost[y * w + u] == 0 || g.cost[v * w + x] == 0 { continue }
                    let e = d + (dx != 0 && dy != 0 ? 2.0.squareRoot() : 1) * g.cost[k]
                    if e < dist[k] {
                        dist[k] = e
                        from[k] = Int32(n)
                        heap.push(e, k)
                    }
                }
            }
        }
        guard dist[t].isFinite else { return nil }
        var out: [SIMD3<Double>] = [], n = t
        while n >= 0 {
            let p = g.at(n)
            out.append(SIMD3(p, model.ground(at: p, floor: floor)))
            n = Int(from[n])
        }
        return (dist[t], out.reversed())
    }

    /// A point every 12 cm, then the corners rounded off.
    private static func even(_ way: [SIMD3<Double>]) -> [SIMD3<Double>] {
        guard var at = way.first, let last = way.last else { return way }
        var out = [at], i = 1
        while i < way.count {
            let d = simd_length(way[i] - at)
            if d < cell {
                i += 1
                continue
            }
            at += (way[i] - at) * (cell / d)
            out.append(at)
        }
        if simd_length(last - at) > 1e-6 { out.append(last) }
        guard out.count > 2 else { return out }
        for _ in 0..<14 {
            let was = out
            for k in 1..<(was.count - 1) { out[k] = (was[k - 1] + 2 * was[k] + was[k + 1]) / 4 }
        }
        return out
    }

    private static func grid(_ f: HouseModel.Floor, _ model: HouseModel) -> Grid {
        let corners = f.outline.flatMap(\.outer) + f.rooms.flatMap { model.rooms[$0].ring }
        guard var low = corners.first else { return Grid() }
        var high = low
        for p in corners {
            low = simd_min(low, p)
            high = simd_max(high, p)
        }
        let w = Int(((high.x - low.x) / cell).rounded(.up)) + 1, h = Int(((high.y - low.y) / cell).rounded(.up)) + 1
        // A kilometre-wide plan passes the limits; its grid would not fit.
        guard w * h <= 4_000_000 else { return Grid() }
        // Walls are looked at every 6 cm: a 10 cm wall falls between the
        // cells of the walking grid, and the way would lead through it.
        let fine = cell / 2, fw = 2 * w + 1, fh = 2 * h + 1, corner = low - PlanPoint(fine, fine)
        var stop = [Bool](repeating: false, count: fw * fh)
        for p in f.solid + f.shut + f.well + f.run { fill(p.rings, corner, fine, fw, fh) { stop[$0] = true } }
        var room = [Int32](repeating: -1, count: w * h), inside = [Bool](repeating: false, count: w * h)
        var thing = inside
        for p in f.outline { fill(p.rings, low, cell, w, h) { inside[$0] = true } }
        for r in f.rooms.reversed() {
            fill([model.rooms[r].ring], low, cell, w, h) {
                room[$0] = Int32(r)
                inside[$0] = true
            }
        }
        for o in f.objects { fill([o.ring], low, cell, w, h) { thing[$0] = true } }
        var open = [Double](repeating: 0, count: w * h)
        for y in 0..<h {
            for x in 0..<w where inside[y * w + x] {
                let m = (2 * y + 1) * fw + 2 * x + 1
                if (-1...1).contains(where: { j in stop[m + j * fw - 1] || stop[m + j * fw] || stop[m + j * fw + 1] }) { continue }
                open[y * w + x] = thing[y * w + x] ? 9 : 1
            }
        }
        var cost = open
        for y in 0..<h {
            for x in 0..<w where open[y * w + x] > 0 {
                var n = 0.0
                for a in -3...3 {
                    for b in -3...3 {
                        let u = x + a, v = y + b
                        if u < 0 || v < 0 || u >= w || v >= h || open[v * w + u] == 0 {
                            let r = a * a + b * b
                            n += r <= 2 ? 6 : r <= 5 ? 2 : 0.3
                        }
                    }
                }
                cost[y * w + x] += n
            }
        }
        return Grid(low: low, width: w, height: h, cost: cost, room: room)
    }

    /// Calls `mark` for each grid point inside the rings.
    private static func fill(_ rings: [[PlanPoint]], _ low: PlanPoint, _ step: Double, _ w: Int, _ h: Int, _ mark: (Int) -> Void) {
        let ys = rings.joined().map(\.y)
        guard let y0 = ys.min(), let y1 = ys.max() else { return }
        let first = max(0, Int(((y0 - low.y) / step).rounded(.up))), last = min(h - 1, Int(((y1 - low.y) / step).rounded(.down)))
        guard first <= last else { return }
        for j in first...last {
            let y = low.y + Double(j) * step
            var xs: [Double] = []
            for r in rings {
                var b = r[r.count - 1]
                for a in r {
                    if (a.y > y) != (b.y > y) { xs.append((b.x - a.x) * (y - a.y) / (b.y - a.y) + a.x) }
                    b = a
                }
            }
            xs.sort()
            for k in stride(from: 0, to: xs.count - 1, by: 2) {
                let s = max(0, Int(((xs[k] - low.x) / step).rounded(.up))), e = min(w - 1, Int(((xs[k + 1] - low.x) / step).rounded(.down)))
                if s <= e { for i in s...e { mark(j * w + i) } }
            }
        }
    }

    /// The flights that start on a floor. A step lower than the one before
    /// starts another flight.
    private static func stairs(_ f: HouseModel.Floor, _ model: HouseModel) -> [Stair] {
        guard model.floors.indices.contains(f.index + 1) else { return [] }
        var flights: [[SIMD3<Double>]] = []
        for s in f.steps {
            let p = SIMD3(PlaneMath.middle(s.ring), s.z.upperBound)
            if let last = flights.last?.last, p.z > last.z { flights[flights.count - 1].append(p) } else { flights.append([p]) }
        }
        return flights.filter { $0.count > 1 }.map { p in
            func beyond(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ k: Double, _ floor: Int) -> SIMD3<Double> {
                let q = PlanPoint(a.x, a.y) + (PlanPoint(a.x, a.y) - PlanPoint(b.x, b.y)) * k
                return SIMD3(q, model.ground(at: q, floor: floor))
            }
            let n = p.count
            return Stair(from: f.index, to: f.index + 1,
                         path: [beyond(p[0], p[1], 1.6, f.index)] + p + [beyond(p[n - 1], p[n - 2], 1.8, f.index + 1)])
        }
    }

    private struct Heap {
        private var items: [(Double, Int)] = []
        mutating func push(_ d: Double, _ n: Int) {
            items.append((d, n))
            var i = items.count - 1
            while i > 0, items[(i - 1) / 2].0 > items[i].0 {
                items.swapAt(i, (i - 1) / 2)
                i = (i - 1) / 2
            }
        }
        mutating func pop() -> (Double, Int)? {
            guard let top = items.first, let last = items.popLast() else { return nil }
            guard !items.isEmpty else { return top }
            items[0] = last
            var i = 0
            while true {
                var k = 2 * i + 1
                if k >= items.count { break }
                if k + 1 < items.count, items[k + 1].0 < items[k].0 { k += 1 }
                if items[i].0 <= items[k].0 { break }
                items.swapAt(i, k)
                i = k
            }
            return top
        }
    }
}
