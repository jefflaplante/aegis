import Foundation
import simd

/// Counters and islands. The ones that touch are one worktop; what is set
/// into it, or takes the place of the cupboards under it, is left out of it.
struct HouseCounters {
    struct Run { var top: Double, foot: Double, isIsland: Bool, outline: [PlanePolygon], fronts: [PlanPoint] }

    let runs: [Run]
    /// Holes in the worktop for a sink, a little smaller than its rim.
    private let basins: [PlanePolygon]
    /// Where the worktop stops, and where only the cupboards do.
    private let gaps: [PlanePolygon], under: [PlanePolygon]
    private let walls: [PlanePolygon]

    static func isCounter(_ o: HouseModel.Object) -> Bool { o.type == "counter" || o.type == "island" }

    init(_ objects: [HouseModel.Object], walls: [PlanePolygon]) {
        self.walls = walls
        let counters = objects.filter(Self.isCounter)
        func rings(_ kinds: [HouseFurniture.Kind], shrunk: Double = 0) -> [PlanePolygon] {
            PlaneClipper.union(objects.filter { o in
                kinds.contains(HouseFurniture.Kind(o.type, height: 1)) && counters.contains { Self.meets(o, $0) }
            }.map { Self.inset($0.ring) { _, _ in shrunk } })
        }
        basins = rings([.sink], shrunk: 0.012)
        gaps = rings([.stove, .oven, .wallOven, .fridge])
        under = rings([.stove, .oven, .wallOven, .fridge, .dishwasher])
        let groups = Dictionary(grouping: counters) { "\($0.type) \(Int(($0.z.upperBound * 100).rounded())) \(Int(($0.z.lowerBound * 100).rounded()))" }
        runs = groups.sorted { $0.key < $1.key }.flatMap { _, l in
            PlaneClipper.union(l.map(\.ring)).map { shape in
                Run(top: l[0].z.upperBound, foot: l[0].z.lowerBound, isIsland: l[0].type == "island", outline: [shape],
                    fronts: l.filter { o in o.ring.contains { p in shape.outer.contains { PlaneMath.length($0 - p) < 0.01 } } }.compactMap(\.front))
            }
        }
    }

    /// Whether a thing stands in this counter, or is set into it.
    static func meets(_ o: HouseModel.Object, _ counter: HouseModel.Object) -> Bool {
        guard o.z.lowerBound < counter.z.upperBound + 0.05, o.z.upperBound > counter.z.lowerBound else { return false }
        return PlaneClipper.intersection(PlaneClipper.union([o.ring]), PlaneClipper.union([counter.ring])).area > 0.01
    }

    /// The worktop a sink is set into, and its height.
    static func worktop(under o: HouseModel.Object, _ all: [HouseModel.Object]) -> Double? {
        all.first { c in (isCounter(c) || c.type == "cabinet" && c.z.upperBound - c.z.lowerBound < 1.1) && meets(o, c) }?.z.upperBound
    }

    /// Every side moved inwards by its own distance.
    static func inset(_ ring: [PlanPoint], by: (PlanPoint, PlanPoint) -> Double) -> [PlanPoint] {
        let r = PlaneMath.signedArea(ring) > 0 ? ring : ring.reversed(), n = r.count
        let sides = (0..<n).map { i -> (at: PlanPoint, along: PlanPoint) in
            let a = r[i], b = r[(i + 1) % n], d = (b - a) / max(1e-9, PlaneMath.length(b - a))
            return (a + PlanPoint(-d.y, d.x) * by(a, b), d)
        }
        return (0..<n).map { i in
            let p = sides[(i + n - 1) % n], q = sides[i], k = p.along.x * q.along.y - p.along.y * q.along.x
            guard abs(k) > 0.05 else { return q.at }
            let v = q.at - p.at
            return p.at + p.along * ((v.x * q.along.y - v.y * q.along.x) / k)
        }
    }

    private func isFree(_ a: PlanPoint, _ b: PlanPoint) -> Bool {
        let d = (b - a) / max(1e-9, PlaneMath.length(b - a)), out = PlanPoint(d.y, -d.x)
        return ![0.2, 0.5, 0.8].contains { t in
            [0.03, 0.08, 0.13].contains { walls.contains(point: a + (b - a) * t + out * $0) }
        }
    }

    func build(_ mesh: inout HouseMesher, room: (PlanPoint) -> Int?) {
        for run in runs {
            for shape in run.outline {
                let r = shape.outer, at = room(PlaneMath.middle(r)) ?? r.compactMap { room($0 + (PlaneMath.middle(r) - $0) * 0.1) }.first
                let slab = PlaneClipper.subtract(basins + gaps, from: [shape]), z = run.top, foot = run.foot
                mesh.prism(slab, z - 0.04, z, .top, .init(room: at, under: true))
                func body(_ d: Double) -> [PlanPoint] { Self.inset(r) { isFree($0, $1) ? d : 0 } }
                let cupboards = body(0.045), cut = PlaneClipper.subtract(under, from: PlaneClipper.union([cupboards]))
                mesh.prism(PlaneClipper.subtract(basins, from: cut), foot + 0.09, z - 0.04, .object, .init(room: at, edges: false))
                mesh.prism(PlaneClipper.subtract(under, from: PlaneClipper.union([body(0.1)])), foot, foot + 0.09, .dark, .init(room: at, edges: false))
                fronts(&mesh, cupboards, run, room: at)
            }
        }
    }

    /// Doors and drawers on the sides that face the room.
    private func fronts(_ mesh: inout HouseMesher, _ r: [PlanPoint], _ run: Run, room: Int?) {
        let sides = r.indices.map { (r[$0], r[($0 + 1) % r.count]) }
        let longest = sides.map { PlaneMath.length($0.1 - $0.0) }.max() ?? 0
        for (a, b) in sides {
            let l = PlaneMath.length(b - a)
            guard l > 0.25, isFree(a, b) else { continue }
            let out = PlanPoint(b.y - a.y, a.x - b.x) / l, said = run.fronts.contains { simd_dot($0, out) > 0.7 }
            // An end is plain; so is the back of an island.
            guard said || (run.isIsland ? run.fronts.isEmpty && l > longest - 0.05 : l > 0.8) else { continue }
            let stand = HouseStand(middle: (a + b) / 2, front: out, z: run.foot)
            // Between the appliances.
            var from: Double?
            for i in 0...Int(l / 0.02) + 1 {
                let x = min(l / 2, -l / 2 + Double(i) * 0.02)
                let free = i <= Int(l / 0.02) && !under.contains(point: stand.plan(PlanPoint(x, -0.1)))
                if free, from == nil { from = x }
                guard !free, let start = from else { continue }
                from = nil
                let end = x - (x < l / 2 ? 0.02 : 0), wide = end - start
                guard wide > 0.16 else { continue }
                let n = max(1, Int((wide / 0.5).rounded())), h = run.top - run.foot, thing = HouseFurniture(stand: stand)
                var s = HouseSolids()
                thing.fronts(&s, start + 0.004, end - 0.004, h - 0.2, h - 0.05, 0, columns: n, handles: .drawer)
                thing.fronts(&s, start + 0.004, end - 0.004, 0.1, h - 0.208, 0, columns: n, handles: .high)
                mesh.add(s, stand, room: room)
            }
        }
    }
}

extension HouseFurniture {
    /// Only to put fronts on something else.
    init(stand: HouseStand) { (self.stand, w, d, h, kind, round) = (stand, 1, 1, 1, .plain, false) }
}
