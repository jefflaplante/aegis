import Foundation
import simd

/// Furniture, made up from what a plan knows of a thing: its type, its
/// outline, its height and which way it looks. Nothing sticks out of the
/// outline. A type not known here, or an outline that is no rectangle, is a
/// plain block.
struct HouseFurniture {
    /// How it stands: as wide as `w` (x), as deep as `d` (y), as high as `h`.
    let stand: HouseStand
    let w: Double, d: Double, h: Double
    let kind: Kind
    /// Its top is an ellipse in the outline.
    let round: Bool
    var traits: Set<HousePlan.Trait> = []
    /// Its sides of fixed glass, never the front.
    var glass: [Side] = []
    enum Side { case left, right, back }

    enum Kind: Equatable {
        case sofa, chaise, chair, stool, task, table, coffee, side, desk, bed, cabinet, hanging, shelves
        case sink, laundry, stove, oven, wallOven, cooktop, hood, fridge, dishwasher, washer, dryer, toilet, tub, shower, fireplace, screen, plain

        init(_ type: String, height: Double) {
            func has(_ s: String) -> Bool { type.contains(s) }
            self = if has("dining chair") { .chair } else if has("stool") { .stool } else if has("task") || has("office chair") { .task }
                else if has("extension") || has("ottoman") { .chaise } else if has("sofa") || has("chair") { .sofa }
                else if has("coffee table") { .coffee } else if has("side table") { height > 1.25 ? .shelves : .side }
                else if has("table") { .table } else if has("desk") { .desk } else if has("bed") { .bed }
                else if has("wall cabinet") { .hanging } else if has("cabinet") { .cabinet } else if has("shel") { .shelves }
                else if has("utility sink") { .laundry } else if has("sink") { .sink } else if has("cooktop") { .cooktop } else if has("stove") { .stove }
                else if has("wall oven") { .wallOven } else if has("oven") { .oven } else if has("hood") { .hood }
                else if has("refrigerator") { .fridge } else if has("dishwasher") { .dishwasher }
                else if has("washer") || has("washing machine") { .washer } else if has("dryer") { .dryer } else if has("toilet") { .toilet }
                else if has("bathtub") { .tub } else if has("shower") { .shower } else if has("fireplace") { .fireplace }
                else if has("tv") || has("television") { .screen } else { .plain }
        }

        /// Someone sits on it and looks at a table.
        var seeksTable: Bool { [.chair, .stool, .task].contains(self) }
    }

    /// nil: no rectangle to build in.
    init?(_ o: HouseModel.Object) {
        guard o.ring.count == 4, let front = o.front else { return nil }
        let r = o.ring, a = r[1] - r[0], b = r[2] - r[1], la = PlaneMath.length(a), lb = PlaneMath.length(b)
        guard la > 0.02, lb > 0.02, abs(simd_dot(a, b)) < 0.05 * la * lb, PlaneMath.length(r[3] - r[0] - b) < 0.05 else { return nil }
        stand = HouseStand(middle: PlaneMath.middle(r), front: front, z: o.z.lowerBound)
        let deep = abs(simd_dot(a / la, front)) > 0.7
        (w, d, h) = (deep ? lb : la, deep ? la : lb, o.z.upperBound - o.z.lowerBound)
        round = o.isRound
        traits = o.traits
        let stand = stand
        for v in o.glass {
            let across = simd_dot(v, stand.side), side: Side? = across > 0.7 ? .right : across < -0.7 ? .left : simd_dot(v, front) < -0.7 ? .back : nil
            if let side, !glass.contains(side) { glass.append(side) }
        }
        // A mirror, a sliding door: too thin for anything.
        kind = min(w, d) < 0.12 && !o.type.contains("tv") ? .plain : Kind(o.type, height: h)
    }

    // MARK: Which way it looks

    /// The side it looks to when the plan does not say: its back to a wall
    /// close by, a chair to its table.
    static func front(of o: HouseModel.Object, among all: [HouseModel.Object], walls: [PlanePolygon], middle room: PlanPoint?) -> PlanPoint? {
        guard o.ring.count == 4 else { return o.front }
        let m = PlaneMath.middle(o.ring), signed: Double = PlaneMath.signedArea(o.ring) > 0 ? 1 : -1
        let sides = o.ring.indices.compactMap { i -> (out: PlanPoint, half: Double, wide: Double)? in
            let a = o.ring[i], b = o.ring[(i + 1) % 4], l = PlaneMath.length(b - a)
            guard l > 1e-3 else { return nil }
            let out = PlanPoint(b.y - a.y, a.x - b.x) / l * signed
            return (out, simd_dot((a + b) / 2 - m, out), l)
        }
        guard sides.count == 4 else { return nil }
        func facing(_ v: PlanPoint) -> PlanPoint? { sides.max { simd_dot($0.out, v) < simd_dot($1.out, v) }?.out }
        if let front = o.front { return facing(front) }
        let kind = Kind(o.type, height: o.z.upperBound - o.z.lowerBound)
        if kind.seeksTable {
            let near = all.filter { $0 != o && ["table", "desk", "island", "counter"].contains(where: $0.type.contains) && $0.type != "side table" }
                .flatMap { t in t.ring.indices.map { PlaneMath.nearest(m, t.ring[$0], t.ring[($0 + 1) % t.ring.count]) } }
                .min { PlaneMath.length($0 - m) < PlaneMath.length($1 - m) }
            if let near, PlaneMath.length(near - m) < 1.6, PlaneMath.length(near - m) > 1e-3 { return facing(near - m) }
        }
        // Along a long side, but a bed stands with a short one to the wall.
        let long = sides.map(\.wide).max()!, short = sides.map(\.wide).min()!
        var best: (score: Double, back: PlanPoint)?
        for s in sides {
            let wrong = kind == .bed ? s.wide > short + 0.15 : s.wide < long - 0.15
            var gap = 0.0
            while gap < 0.6, !walls.contains(point: m + s.out * (s.half + gap)) { gap += 0.03 }
            let score = gap + (wrong ? 0.45 : 0)
            if score < (best?.score ?? 0.6) - 1e-9 { best = (score, s.out) }
        }
        if let best { return -best.back }
        // In the middle of a room: a long side, towards the middle.
        let fit = sides.filter { kind == .bed ? $0.wide <= short + 0.15 : $0.wide >= long - 0.15 }
        let to = room.map { $0 - m } ?? .zero
        return fit.max { simd_dot($0.out, to) < simd_dot($1.out, to) }?.out
    }

    /// What closes it where the walls are cut: only things that are solid,
    /// and high enough. In the plan's frame.
    var lid: [PlanPoint]? {
        let x = w / 2, y = d / 2, f = y - min(0.3, d * 0.3)
        return switch kind {
        case .cabinet, .hanging, .shelves, .oven, .wallOven, .plain: HouseSolids.rect(-x, -y, x, y).map(stand.plan)
        case .fridge: HouseSolids.rect(-x, -y, x, y - 0.03).map(stand.plan)
        case .fireplace: HouseSolids.rect(-x + 0.12, -y, x - 0.12, f - 0.06).map(stand.plan)
        case .screen: HouseSolids.rect(-x, -min(0.05, d) / 2, x, min(0.05, d) / 2).map(stand.plan)
        default: nil
        }
    }

    // MARK: In three dimensions

    /// `floor` is how far below its foot the floor is. `sunk`: it is set
    /// into a worktop.
    func solids(floor: Double = 0, sunk: Bool = false) -> HouseSolids {
        var s = HouseSolids()
        let x = w / 2, y = d / 2
        switch kind {
        case .sofa: sofa(&s)
        case .chaise:
            let seat = min(h, 0.45)
            legs(&s, 0.05, 0.07, 0.022)
            s.box(-x, -y, 0.07, x, y, seat * 0.62, .object, bevel: 0.02)
            s.cushion(-x + 0.01, -y + 0.01, seat * 0.62, x - 0.01, y - 0.01, seat)
        case .chair: chair(&s)
        case .stool: stool(&s)
        case .task: task(&s)
        case .table:
            top(&s, h - 0.035, h, round: 0.05)
            let k = round ? 0.62 : 1, apron = HouseSolids.rect((-x + 0.07) * k, (-y + 0.07) * k, (x - 0.07) * k, (y - 0.07) * k)
            s.loft([(apron, h - 0.12), (apron, h - 0.035)], .object, last: false, edges: .none)
            legs(&s, 0.075, h - 0.035, 0.034, foot: 0.022)
            if max(w, d) < 0.75 { shelf(&s, h * 0.3) }
        case .coffee:
            top(&s, h - 0.04, h, round: 0.06)
            legs(&s, 0.07, h - 0.04, 0.028)
            shelf(&s, h * 0.32)
        case .side: sideTable(&s)
        case .desk: desk(&s)
        case .bed: bed(&s)
        case .cabinet: cabinet(&s)
        case .hanging:
            s.box(-x, -y, 0, x, y - 0.02, h, .object, under: true)
            fronts(&s, -x, x, 0.005, h - 0.005, y - 0.02, columns: columns(w), handles: .low)
        case .shelves: shelves(&s)
        case .sink: sink(&s, floor: floor, sunk: sunk)
        case .laundry: laundry(&s)
        case .stove, .oven: stove(&s, hob: kind == .stove)
        case .wallOven: wallOven(&s)
        case .cooktop: cooktop(&s)
        case .hood:
            let lip = min(0.06, h * 0.2), high = h * 0.45, cx = min(0.16, x * 0.5), cy = min(0.14, y * 0.5)
            let wide = HouseSolids.rect(-x, -y, x, y), flue = HouseSolids.rect(-cx, -y, cx, -y + 2 * cy)
            s.loft([(wide, 0), (wide, lip), (flue, high), (flue, h)], .bright, first: true, edges: .all)
        case .fridge: fridge(&s)
        case .dishwasher:
            let t = h - 0.045
            s.box(-x + 0.004, -y, 0.09, x - 0.004, y - 0.03, t, .bright, edges: .none)
            s.box(-x + 0.004, -y, 0, x - 0.004, y - 0.09, 0.09, .dark, edges: .none)
            panel(&s, -x + 0.008, x - 0.008, 0.1, t - 0.09, y - 0.03, .bright)
            panel(&s, -x + 0.008, x - 0.008, t - 0.085, t - 0.005, y - 0.03, .dark)
            handle(&s, -x * 0.7, x * 0.7, t - 0.13, y - 0.018)
        case .washer, .dryer: loader(&s, dry: kind == .dryer)
        case .toilet: toilet(&s)
        case .tub: tub(&s)
        case .shower:
            tray(&s)
            shower(&s)
        case .fireplace: fireplace(&s)
        case .screen:
            let t = min(0.05, d), lift = min(0.08, h * 0.12)
            s.box(-x, -t / 2, lift, x, t / 2 - 0.006, h, .object, under: true)
            s.box(-x + 0.012, t / 2 - 0.006, lift + 0.012, x - 0.012, t / 2, h - 0.012, .dark)
            s.box(-0.04, -t / 2, 0.015, 0.04, t / 2 - 0.006, lift, .dark, edges: .none)
            s.box(-min(x * 0.5, 0.3), -min(y, 0.12), 0, min(x * 0.5, 0.3), min(y, 0.12), 0.015, .dark)
        case .plain: s.box(-x, -y, 0, x, y, h, .object, edges: .all)
        }
        return s
    }

    // MARK: Parts

    private func top(_ s: inout HouseSolids, _ z0: Double, _ z1: Double, round r: Double) {
        let ring = { (e: Double) in
            round ? HouseSolids.ellipse(0, 0, w / 2 - e, d / 2 - e, 28) : HouseSolids.round(-w / 2 + e, -d / 2 + e, w / 2 - e, d / 2 - e, r)
        }
        s.loft([(ring(0.008), z0), (ring(0), z0 + 0.012), (ring(0), z1 - 0.006), (ring(0.006), z1)], .top, first: true)
    }
    private func legs(_ s: inout HouseSolids, _ inset: Double, _ z: Double, _ r: Double, foot: Double? = nil) {
        // Under a round top the legs stand closer.
        let k = round ? 0.62 : 1, x = (w / 2 - max(inset, r)) * k, y = (d / 2 - max(inset, r)) * k
        guard x > r, y > r else { return }
        for (px, py) in [(-x, -y), (x, -y), (x, y), (-x, y)] {
            let f = foot ?? r * 0.8
            s.loft([(HouseSolids.rect(px - f, py - f, px + f, py + f), 0), (HouseSolids.rect(px - r, py - r, px + r, py + r), z)], .object,
                   last: false, edges: .none)
            s.line(SIMD3(px, py + r, z), SIMD3(px, py + f, 0))
        }
    }
    private func shelf(_ s: inout HouseSolids, _ z: Double) {
        if round {
            let ring = HouseSolids.ellipse(0, 0, w * 0.36, d * 0.36, 24)
            return s.loft([(ring, z), (ring, z + 0.02)], .object, first: true)
        }
        s.box(-w / 2 + 0.06, -d / 2 + 0.06, z, w / 2 - 0.06, d / 2 - 0.06, z + 0.02, .object, under: true)
    }
    private func columns(_ w: Double) -> Int { max(1, Int((w / 0.5).rounded())) }

    /// One door or drawer front, seen from the front.
    private func panel(_ s: inout HouseSolids, _ x0: Double, _ x1: Double, _ z0: Double, _ z1: Double, _ y: Double,
                       _ surface: HouseSurface = .object) {
        guard x1 - x0 > 0.03, z1 - z0 > 0.03 else { return }
        s.loft([(HouseSolids.rect(z0, x0, z1, x1), y), (HouseSolids.rect(z0 + 0.004, x0 + 0.004, z1 - 0.004, x1 - 0.004), y + 0.012)], surface, axis: .y)
    }
    private func handle(_ s: inout HouseSolids, _ x0: Double, _ x1: Double, _ z: Double, _ y: Double) {
        s.box(x0, y, z - 0.006, x1, y + 0.018, z + 0.006, .bright, under: true, edges: .none)
        s.line(SIMD3(x0, y + 0.018, z), SIMD3(x1, y + 0.018, z))
    }
    private func upright(_ s: inout HouseSolids, _ x: Double, _ z0: Double, _ z1: Double, _ y: Double) {
        s.box(x - 0.006, y, z0, x + 0.006, y + 0.018, z1, .bright, under: true, edges: .none)
        s.line(SIMD3(x, y + 0.018, z0), SIMD3(x, y + 0.018, z1))
    }

    enum Handles { case low, high, middle, drawer }
    /// A row of fronts, 2 cm in front of `y`, with their handles.
    func fronts(_ s: inout HouseSolids, _ x0: Double, _ x1: Double, _ z0: Double, _ z1: Double, _ y: Double, columns n: Int, handles: Handles) {
        let step = (x1 - x0) / Double(n)
        for k in 0..<n {
            let a = x0 + step * Double(k) + 0.004, b = a + step - 0.008
            // Doors in pairs open from their middle.
            let hinge = n > 1 && k % 2 == 0 ? b - 0.045 : a + 0.045, l = min(0.16, (z1 - z0) * 0.4)
            panel(&s, a, b, z0, z1, y - 0.004)
            switch handles {
            case .low: upright(&s, hinge, z0 + 0.05, z0 + 0.05 + l, y + 0.002)
            case .high: upright(&s, hinge, z1 - 0.05 - l, z1 - 0.05, y + 0.002)
            case .middle: upright(&s, hinge, (z0 + z1) / 2 - 0.1, (z0 + z1) / 2 + 0.1, y + 0.002)
            case .drawer: handle(&s, (a + b) / 2 - min(0.08, step * 0.25), (a + b) / 2 + min(0.08, step * 0.25), z1 - min(0.05, (z1 - z0) / 2), y + 0.002)
            }
        }
    }

    // MARK: Things to sit and lie on

    private func sofa(_ s: inout HouseSolids) {
        let x = w / 2, y = d / 2, seat = min(0.43, h * 0.5), arm = min(0.2, w * 0.17), back = min(0.24, d * 0.26)
        let armTop = min(h * 0.92, seat + 0.2), n = w > 2.3 ? 3 : w > 1.35 ? 2 : 1
        legs(&s, 0.05, 0.07, 0.022)
        s.box(-x + 0.01, -y + 0.01, 0.07, x - 0.01, y - 0.02, seat - 0.13, .object)
        s.leaning(-x + 0.01, x - 0.01, foot: -y...(-y + back), head: -y...(-y + back * 0.7), 0.07, h, .object)
        for side in [-1.0, 1] {
            let a = side < 0 ? -x : x - arm
            s.cushion(a, -y + 0.02, 0.07, a + arm, y - 0.01, armTop, .object, round: 0.05)
        }
        let inside = w - 2 * arm, each = inside / Double(n)
        for k in 0..<n {
            let a = -x + arm + each * Double(k)
            s.cushion(a + 0.005, -y + back * 0.8, seat - 0.13, a + each - 0.005, y, seat, round: 0.05)
            s.leaning(a + 0.01, a + each - 0.01, foot: (-y + back)...(-y + back + 0.16), head: (-y + back * 0.7)...(-y + back * 0.7 + 0.12),
                      seat, max(seat + 0.12, h - 0.05))
        }
        guard n > 1 else { return }
        // A pillow in each corner.
        for side in [-1.0, 1] {
            let a = side * (x - arm - 0.2)
            s.leaning(a - 0.17, a + 0.17, foot: (-y + back + 0.17)...(-y + back + 0.28), head: (-y + back + 0.11)...(-y + back + 0.18),
                      seat, min(h - 0.02, seat + 0.33), .top, round: 0.04)
        }
    }

    private func chair(_ s: inout HouseSolids) {
        let x = min(w / 2, 0.26), y = min(d / 2, 0.27), seat = min(0.46, h * 0.55), r = 0.018
        for side in [-1.0, 1] {
            let px = side * (x - 0.03)
            s.loft([(HouseSolids.rect(px - r * 0.7, y - 0.05, px + r * 0.7, y - 0.05 + 1.4 * r), 0), (HouseSolids.rect(px - r, y - 0.055, px + r, y - 0.055 + 2 * r), seat - 0.03)],
                   .object, last: false, edges: .none)
            s.line(SIMD3(px, y - 0.02, 0), SIMD3(px, y - 0.02, seat - 0.03))
            // The back legs go on up as its back, leaning a little.
            s.loft([(HouseSolids.rect(px - r, -y + 0.03, px + r, -y + 0.03 + 2 * r), 0), (HouseSolids.rect(px - r, -y + 0.05, px + r, -y + 0.05 + 2 * r), seat),
                    (HouseSolids.rect(px - r, -y, px + r, -y + 1.6 * r), h)], .object, edges: .none)
            s.line(SIMD3(px, -y, h), SIMD3(px, -y + 0.05, seat))
            s.bar(SIMD3(px, -y + 0.06, seat * 0.35), SIMD3(px, y - 0.04, seat * 0.35), 0.01, .object)
        }
        s.box(-x + 0.03, -y + 0.05, seat - 0.075, x - 0.03, y - 0.03, seat - 0.03, .object, edges: .none)
        s.cushion(-x, -y + 0.045, seat - 0.035, x, y, seat, round: 0.05)
        let rise = h - seat
        // Its slats, between the posts.
        for (from, to) in [(0.74, 1.0), (0.44, 0.58), (0.18, 0.32)] {
            let a = -y + 0.05 - 0.05 * from, b = -y + 0.05 - 0.05 * to
            s.loft([(HouseSolids.round(-x + 0.03, a, x - 0.03, a + 0.022, 0.008, 1), seat + rise * from),
                    (HouseSolids.round(-x + 0.03, b, x - 0.03, b + 0.022, 0.008, 1), seat + rise * to)], .object, first: true)
        }
    }

    private func stool(_ s: inout HouseSolids) {
        let r = min(w, d) / 2, backed = h > 0.95, seat = backed ? h - 0.28 : h
        for (a, b) in [(-1.0, -1.0), (1, -1), (1, 1), (-1, 1)] {
            s.bar(SIMD3(a * r * 0.66, b * r * 0.66, 0), SIMD3(a * r * 0.42, b * r * 0.42, seat - 0.05), 0.012, 0.016, .object, edge: true)
        }
        let z = seat * 0.3, k = r * 0.59
        for (a, b) in [((-k, -k), (k, -k)), ((k, -k), (k, k)), ((k, k), (-k, k)), ((-k, k), (-k, -k))] {
            s.bar(SIMD3(a.0, a.1, z), SIMD3(b.0, b.1, z), 0.009, .bright)
        }
        let ring = { (e: Double) in HouseSolids.ellipse(0, 0, r * e, r * e, 20) }
        s.loft([(ring(0.86), seat - 0.06), (ring(1), seat - 0.045), (ring(1), seat - 0.018), (ring(0.88), seat)], .soft, first: true)
        guard backed else { return }
        for a in [-0.5, 0.5] { s.bar(SIMD3(a * r, -r * 0.75, seat - 0.03), SIMD3(a * r, -r * 0.9, h - 0.05), 0.01, .object) }
        s.leaning(-r * 0.75, r * 0.75, foot: (-r * 0.95)...(-r * 0.95 + 0.04), head: (-r)...(-r + 0.035), h - 0.17, h, round: 0.015)
    }

    private func task(_ s: inout HouseSolids) {
        let r = min(w, d) / 2 - 0.03, seat = min(0.48, h * 0.5), x = min(w / 2, 0.27), y = min(d / 2, 0.27)
        for k in 0..<5 {
            let t = (90 + 72 * Double(k)) * .pi / 180, at = PlanPoint(cos(t), sin(t)) * r
            s.bar(SIMD3(0, 0, 0.1), SIMD3(at.x, at.y, 0.065), 0.022, 0.014, .bright, edge: true)
            s.bar(SIMD3(at.x - 0.012, at.y, 0.028), SIMD3(at.x + 0.012, at.y, 0.028), 0.028, .dark, sides: 8, lids: true)
        }
        s.bar(SIMD3(0, 0, 0.08), SIMD3(0, 0, seat - 0.08), 0.03, 0.022, .bright, sides: 8)
        s.box(-0.11, -0.11, seat - 0.1, 0.11, 0.11, seat - 0.07, .dark, under: true, edges: .none)
        s.cushion(-x + 0.03, -y + 0.05, seat - 0.075, x - 0.03, y, seat, round: 0.09)
        s.bar(SIMD3(0, -y + 0.08, seat - 0.08), SIMD3(0, -y + 0.02, seat + 0.12), 0.02, .dark)
        s.leaning(-x + 0.05, x - 0.05, foot: (-y + 0.03)...(-y + 0.09), head: (-y)...(-y + 0.05), seat + 0.08, h, round: 0.025)
        guard w > 0.42 else { return }
        for side in [-1.0, 1] {
            let px = side * (x - 0.025)
            s.bar(SIMD3(px, 0, seat - 0.05), SIMD3(px, 0, seat + 0.17), 0.011, .bright)
            s.box(px - 0.024, -0.13, seat + 0.17, px + 0.024, 0.13, seat + 0.2, .dark, bevel: 0.006, under: true)
        }
    }

    private func bed(_ s: inout HouseSolids) {
        let x = w / 2, y = d / 2, m = min(0.6, max(0.35, h * 0.75)), n = w > 1.3 ? 2 : 1
        legs(&s, 0.06, 0.12, 0.03)
        s.box(-x, -y + 0.05, 0.12, x, y, 0.3, .object, bevel: 0.012)
        // Its head is higher than the scan's box: that ends at the bedding.
        s.leaning(-x, x, foot: -y...(-y + 0.07), head: -y...(-y + 0.05), 0.12, max(h, min(1.1, m + 0.45)), .object, round: 0.02)
        s.cushion(-x + 0.03, -y + 0.07, 0.29, x - 0.03, y - 0.03, m - 0.02, .top, round: 0.07)
        let fold = -y + min(0.75, d * 0.36), e = 0.04
        let sheet = { (i: Double, end: Double) in HouseSolids.round(-x + i, fold + i * 0.3, x - i, y - end, 0.06) }
        s.loft([(sheet(0.012, 0.012), 0.24), (sheet(0.004, 0.004), m - 0.05), (sheet(0.03, 0.03), m + 0.012), (sheet(0.09, 0.09), m + 0.03)], .soft)
        // The cover turned back at the top.
        s.cushion(-x + 0.012, fold - 0.06, m - 0.005, x - 0.012, fold + 0.2, m + e + 0.01, .top, round: 0.03)
        let each = (w - 0.12) / Double(n)
        for k in 0..<n {
            let a = -x + 0.06 + each * Double(k), wide = min(each - 0.06, 0.72), c = a + each / 2
            s.cushion(c - wide / 2, -y + 0.1, m - 0.02, c + wide / 2, min(fold - 0.09, -y + 0.52), m + 0.11, .bright, round: 0.09)
        }
    }

    // MARK: Things to put things in

    private func sideTable(_ s: inout HouseSolids) {
        let x = w / 2, y = d / 2, drawer = min(0.15, h * 0.3), n = columns(w * 0.75)
        top(&s, h - 0.03, h, round: 0.02)
        s.box(-x + 0.03, -y + 0.02, h - 0.03 - drawer, x - 0.03, y - 0.045, h - 0.03, .object, under: true, edges: .none)
        fronts(&s, -x + 0.04, x - 0.04, h - 0.025 - drawer, h - 0.04, y - 0.045, columns: n, handles: .drawer)
        legs(&s, 0.045, h - 0.03, 0.02, foot: 0.014)
        shelf(&s, h * 0.22)
    }

    private func desk(_ s: inout HouseSolids) {
        let x = w / 2, y = d / 2, box = min(0.42, w * 0.34)
        top(&s, h - 0.03, h, round: 0.02)
        // Drawers on one side, legs on the other, a panel along the back.
        s.box(x - box, -y + 0.03, 0.05, x - 0.03, y - 0.05, h - 0.03, .object, edges: .none)
        for k in 0..<3 {
            let z = 0.055 + (h - 0.09) / 3 * Double(k)
            fronts(&s, x - box, x - 0.03, z, z + (h - 0.09) / 3 - 0.008, y - 0.05, columns: 1, handles: .drawer)
        }
        for py in [-y + 0.05, y - 0.05] {
            s.box(-x + 0.03, py - 0.02, 0, -x + 0.07, py + 0.02, h - 0.03, .object, edges: .none)
            s.line(SIMD3(-x + 0.03, py, 0), SIMD3(-x + 0.03, py, h - 0.03))
        }
        s.box(-x + 0.07, -y + 0.04, h * 0.45, x - box, -y + 0.06, h - 0.03, .object, under: true)
    }

    private func cabinet(_ s: inout HouseSolids) {
        let x = w / 2, y = d / 2, n = columns(w), kick = min(0.08, h * 0.12)
        s.box(-x + 0.01, -y, 0, x - 0.01, y - 0.07, kick, .dark, edges: .none)
        if h > 1.3 {
            s.box(-x, -y, kick, x, y - 0.03, h - 0.05, .object, edges: .none)
            s.box(-x, -y, h - 0.05, x, y, h, .top, bevel: 0.012, under: true)
            fronts(&s, -x, x, kick + 0.005, h - 0.055, y - 0.03, columns: n, handles: .middle)
            return
        }
        s.box(-x + 0.012, -y, kick, x - 0.012, y - 0.045, h - 0.03, .object, edges: .none)
        s.box(-x, -y, h - 0.03, x, y, h, .top, bevel: 0.006, under: true)
        let z0 = kick + 0.005, z1 = h - 0.035
        if h > 0.75 {
            fronts(&s, -x + 0.012, x - 0.012, z1 - 0.15, z1, y - 0.045, columns: n, handles: .drawer)
            fronts(&s, -x + 0.012, x - 0.012, z0, z1 - 0.158, y - 0.045, columns: n, handles: .high)
        } else {
            let rows = h > 0.45 ? 2 : 1, step = (z1 - z0) / Double(rows)
            for k in 0..<rows {
                fronts(&s, -x + 0.012, x - 0.012, z0 + step * Double(k), z0 + step * Double(k + 1) - 0.008, y - 0.045,
                       columns: max(1, Int((w / 0.8).rounded())), handles: .drawer)
            }
        }
    }

    private func shelves(_ s: inout HouseSolids) {
        let x = w / 2, y = d / 2, t = 0.025, n = max(1, Int((h / 0.36).rounded())), bays = max(1, Int((w / 1.0).rounded()))
        s.box(-x, -y, 0, x, -y + 0.012, h, .dark, edges: .none)
        for k in 0...bays {
            let a = min(x - t, max(-x, -x + w * Double(k) / Double(bays) - t / 2))
            s.box(a, -y, 0, a + t, y, h, .object, edges: .all)
        }
        for k in 0...n {
            let z = k == 0 ? 0.04 : (h - t) * Double(k) / Double(n)
            s.box(-x + 0.002, -y, z, x - 0.002, y - 0.004, z + t, .object, under: true)
        }
        // Books, the same ones every time.
        var seed: UInt32 = 7
        func next() -> Double {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            return Double(seed >> 16) / 65_535
        }
        for k in 0..<n {
            let z = (k == 0 ? 0.04 : (h - t) * Double(k) / Double(n)) + t, room = (h - t) * Double(k + 1) / Double(n) - z
            var at = -x + 0.05
            while at < x - 0.15 {
                let wide = 0.08 + 0.2 * next(), high = room * (0.55 + 0.33 * next())
                if next() > 0.3, at + wide < x - 0.04 {
                    s.box(at, -y + 0.03, z, at + wide, min(y - 0.03, -y + 0.26), z + high, [.soft, .top, .object][Int(next() * 2.99)])
                }
                at += wide + 0.02 + 0.08 * next()
            }
        }
    }

    // MARK: Kitchen and bath

    private func sink(_ s: inout HouseSolids, floor: Double, sunk: Bool) {
        let x = w / 2, y = d / 2, deep = sunk ? 0.18 : max(0.08, h - 0.04), back = min(0.09, d * 0.2)
        let halves = w > 0.68 ? [(-x, 0.0), (0.0, x)] : [(-x, x)]
        for (a, b) in halves {
            let out = HouseSolids.round(a, -y, b, y, 0.03)
            let rim = HouseSolids.round(a + 0.03, -y + back, b - 0.03, y - 0.03, 0.07)
            let low = HouseSolids.round(a + 0.05, -y + back + 0.02, b - 0.05, y - 0.05, 0.05)
            if sunk {
                s.loft([(out, h - 0.002), (out, h + 0.006), (rim, h + 0.006), (rim, h - 0.03), (low, h - deep)], .bright)
            } else {
                let foot = HouseSolids.round(a + w * 0.12, -y, b - w * 0.12, y - d * 0.2, 0.05)
                s.loft([(foot, 0), (out, h * 0.45), (out, h), (rim, h), (low, h - deep)], .bright)
            }
            for i in rim.indices { s.line(SIMD3(rim[i].x, rim[i].y, h + (sunk ? 0.006 : 0)), SIMD3(rim[(i + 1) % rim.count].x, rim[(i + 1) % rim.count].y, h + (sunk ? 0.006 : 0))) }
        }
        // A foot for a basin that stands by itself.
        if !sunk, floor > 0.2 {
            s.loft([(HouseSolids.ellipse(0, -y * 0.35, 0.12, 0.11, 12), -floor), (HouseSolids.ellipse(0, -y * 0.35, 0.075, 0.075, 12), -floor * 0.6),
                    (HouseSolids.ellipse(0, -y * 0.35, 0.095, 0.095, 12), 0.01)], .bright, last: false, edges: .none)
        }
        let py = -y + back * 0.5, tall = sunk ? 0.24 : 0.13, far = min(0.17, d * 0.35)
        s.bar(SIMD3(0, py, h), SIMD3(0, py, h + tall), 0.012, .bright, sides: 8, edge: true)
        s.bar(SIMD3(0, py, h + tall), SIMD3(0, py + far, h + tall), 0.011, .bright, sides: 8, lids: true, edge: true)
        s.bar(SIMD3(0, py + far - 0.01, h + tall), SIMD3(0, py + far - 0.01, h + tall - 0.05), 0.01, .bright, sides: 8, lids: true)
        for a in [-0.07, 0.07] { s.bar(SIMD3(a, py, h), SIMD3(a, py, h + 0.04), 0.014, .bright, sides: 8, lids: true) }
    }

    /// A deep tub on four legs, its tap at the back.
    private func laundry(_ s: inout HouseSolids) {
        let x = w / 2, y = d / 2, deep = min(0.35, h * 0.45), foot = h - deep - 0.03, back = min(0.1, d * 0.2)
        for (a, b) in [(-1.0, -1.0), (1, -1), (1, 1), (-1, 1)] {
            let px = a * (x - 0.07), py = b * (y - 0.07)
            s.bar(SIMD3(px, py, 0), SIMD3(px, py, foot + 0.02), 0.014, 0.02, .bright, sides: 8, edge: true)
        }
        let ring = { (e: Double, r: Double) in HouseSolids.round(-x + e, -y + e, x - e, y - e, r) }
        let basin = { (e: Double) in HouseSolids.round(-x + e, -y + back + e * 0.5, x - e, y - e, 0.06) }
        s.loft([(ring(0.05, 0.06), foot), (ring(0.02, 0.05), h - 0.05), (ring(0, 0.04), h - 0.04), (ring(0, 0.04), h),
                (basin(0.035), h), (basin(0.065), h - deep)], .bright, first: true, edges: .none)
        for r in [ring(0, 0.04), basin(0.035)] {
            for i in r.indices { s.line(SIMD3(r[i], h), SIMD3(r[(i + 1) % r.count], h)) }
        }
        let py = -y + back * 0.5, far = min(0.2, d * 0.35)
        s.bar(SIMD3(0, py, h), SIMD3(0, py, h + 0.2), 0.012, .bright, sides: 8, edge: true)
        s.bar(SIMD3(0, py, h + 0.2), SIMD3(0, py + far, h + 0.17), 0.011, .bright, sides: 8, lids: true, edge: true)
        for a in [-0.08, 0.08] { s.bar(SIMD3(a, py, h), SIMD3(a, py, h + 0.045), 0.015, .bright, sides: 8, lids: true) }
    }

    private func stove(_ s: inout HouseSolids, hob: Bool) {
        let x = w / 2 - 0.003, y = d / 2, f = y - 0.035
        s.box(-x, -y, 0.05, x, f, h - 0.012, .bright, edges: .none)
        s.box(-x + 0.02, -y, 0, x - 0.02, f - 0.05, 0.05, .dark, edges: .none)
        s.box(-x, -y, h - 0.012, x, y - 0.01, h, hob ? .dark : .bright, under: true)
        let band = h > 0.7 ? h - 0.12 : h - 0.08
        panel(&s, -x, x, band, h - 0.015, f, .bright)
        for k in 0..<(hob ? 5 : 2) {
            let a = (Double(k) + 0.5) / (hob ? 5 : 2) * 2 * x * 0.86 - x * 0.86
            s.bar(SIMD3(a, f + 0.01, (band + h - 0.015) / 2), SIMD3(a, f + 0.032, (band + h - 0.015) / 2), 0.02, 0.016, .dark, sides: 8, lids: true)
        }
        let low = h > 0.6 ? 0.22 : 0.06
        panel(&s, -x, x, low, band - 0.008, f, .bright)
        s.loft([(HouseSolids.rect(low + 0.06, -x + 0.07, band - 0.12, x - 0.07), f + 0.012), (HouseSolids.rect(low + 0.06, -x + 0.07, band - 0.12, x - 0.07), f + 0.015)], .dark, axis: .y)
        handle(&s, -x + 0.05, x - 0.05, band - 0.055, f + 0.014)
        if low > 0.1 { panel(&s, -x, x, 0.06, low - 0.008, f, .bright) }
        guard hob else { return }
        for (a, b, r) in Self.zones {
            let cx = a * x, cy = b * (y - 0.05), q = min(r, x * 0.4, y * 0.36)
            // The flame's ring, and the grate over it.
            s.loft([(HouseSolids.ellipse(cx, cy, q, q, 14), h), (HouseSolids.ellipse(cx, cy, q, q, 14), h + 0.008), (HouseSolids.ellipse(cx, cy, q * 0.6, q * 0.6, 14), h + 0.008),
                    (HouseSolids.ellipse(cx, cy, q * 0.55, q * 0.55, 14), h + 0.002)], .bright)
            s.box(cx - q * 1.25, cy - 0.006, h + 0.012, cx + q * 1.25, cy + 0.006, h + 0.022, .object, under: true, edges: .none)
            s.box(cx - 0.006, cy - q * 1.25, h + 0.012, cx + 0.006, cy + q * 1.25, h + 0.022, .object, under: true, edges: .none)
        }
    }

    /// Burners or cooking zones: where, in halves of the hob, and how large.
    static let zones = [(-0.5, -0.42, 0.075), (0.5, -0.42, 0.095), (-0.5, 0.42, 0.095), (0.5, 0.42, 0.075)]

    /// A cabinet up to its full height, with an oven in it.
    private func wallOven(_ s: inout HouseSolids) {
        let x = w / 2 - 0.003, y = d / 2, f = y - 0.035, k = min(1, h / 2.1)
        s.box(-w / 2, -y, 0.08, w / 2, f, h, .object, under: true)
        s.box(-x + 0.02, -y, 0, x - 0.02, f - 0.05, 0.08, .dark, edges: .none)
        let low = 0.75 * k, high = 1.45 * k, over = traits.contains(.microwave) ? 1.88 * k : high
        fronts(&s, -x, x, 0.09, low - 0.012, f, columns: 1, handles: .drawer)
        // The oven: its controls, its door with a window, a bar to open it.
        panel(&s, -x + 0.02, x - 0.02, high - 0.1, high - 0.004, f, .dark)
        panel(&s, -x + 0.02, x - 0.02, low, high - 0.106, f, .bright)
        window(&s, -x + 0.09, x - 0.09, low + 0.08, high - 0.24, f + 0.012)
        handle(&s, -x + 0.07, x - 0.07, high - 0.165, f + 0.014)
        if over > high {
            let side = x - 0.02 - (w - 0.04) * 0.24
            panel(&s, -x + 0.02, side - 0.003, high + 0.01, over - 0.01, f, .bright)
            window(&s, -x + 0.07, side - 0.08, high + 0.06, over - 0.06, f + 0.012)
            upright(&s, side - 0.035, high + 0.05, over - 0.05, f + 0.014)
            panel(&s, side + 0.003, x - 0.02, high + 0.01, over - 0.01, f, .dark)
        }
        fronts(&s, -x, x, over + 0.012, h - 0.008, f, columns: columns(w), handles: .low)
    }
    private func window(_ s: inout HouseSolids, _ x0: Double, _ x1: Double, _ z0: Double, _ z1: Double, _ y: Double) {
        guard x1 - x0 > 0.03, z1 - z0 > 0.03 else { return }
        let ring = HouseSolids.rect(z0, x0, z1, x1)
        s.loft([(ring, y), (ring, y + 0.004)], .dark, axis: .y)
    }

    /// A sheet of glass on a worktop: thin rings for induction, else burners.
    private func cooktop(_ s: inout HouseSolids) {
        let x = w / 2, y = d / 2, t = max(h, 0.006)
        s.loft([(HouseSolids.round(-x, -y, x, y, 0.02), 0), (HouseSolids.round(-x, -y, x, y, 0.02), t)], .dark)
        for (a, b, r) in Self.zones {
            let q = min(r, x * 0.4, y * 0.36), ring = { (e: Double) in HouseSolids.ellipse(a * x, b * (y - 0.03), q * e, q * e, 24) }
            if traits.contains(.induction) {
                s.loft([(ring(1), t + 0.002), (ring(0.9), t + 0.002)], .object, last: false, edges: .none)
            } else {
                s.loft([(ring(0.6), t), (ring(0.6), t + 0.012)], .bright)
                for (u, v) in [(q, 0.006), (0.006, q)] {
                    s.box(a * x - u, b * (y - 0.03) - v, t + 0.014, a * x + u, b * (y - 0.03) + v, t + 0.024, .object, under: true, edges: .none)
                }
            }
        }
    }

    /// Where a single head comes out: of a wall, not of glass.
    var headSide: (at: PlanPoint, inward: PlanPoint, reach: Double) {
        if !glass.contains(.back) || (glass.contains(.left) && glass.contains(.right)) { return (PlanPoint(0, -d / 2), PlanPoint(0, 1), min(0.28, d * 0.3)) }
        return glass.contains(.left) ? (PlanPoint(w / 2, 0), PlanPoint(-1, 0), min(0.28, w * 0.3)) : (PlanPoint(-w / 2, 0), PlanPoint(1, 0), min(0.28, w * 0.3))
    }

    /// Its doors along the front, and its heads. The walls are the plan's.
    private func shower(_ s: inout HouseSolids) {
        let x = w / 2, y = d / 2, top = min(h - 0.03, 2)
        func head(_ from: SIMD3<Double>, _ to: SIMD3<Double>) {
            s.bar(from, to, 0.011, .bright, edge: true)
            s.loft([(HouseSolids.ellipse(to.x, to.y, 0.085, 0.085, 14), to.z - 0.035), (HouseSolids.ellipse(to.x, to.y, 0.085, 0.085, 14), to.z - 0.022),
                    (HouseSolids.ellipse(to.x, to.y, 0.025, 0.025, 14), to.z)], .bright, first: true)
        }
        let high = min(h - 0.06, 2.02), reach = min(0.28, x * 0.6)
        if traits.contains(.twoHeads) {
            for side in [-1.0, 1] {
                head(SIMD3(side * (x - 0.005), 0, high), SIMD3(side * (x - reach), 0, high - 0.03))
                // The tap under it.
                s.bar(SIMD3(side * (x - 0.002), 0, 1.1), SIMD3(side * (x - 0.03), 0, 1.1), 0.05, .bright, sides: 12, lids: true)
            }
        } else {
            let side = headSide, at = side.at, n = side.inward, reach = side.reach
            head(SIMD3(at + n * 0.005, high), SIMD3(at + n * reach, high - 0.03))
            s.bar(SIMD3(at + n * 0.002, 1.1), SIMD3(at + n * 0.03, 1.1), 0.05, .bright, sides: 12, lids: true)
        }
        for side in glass {
            switch side {
            case .left: s.pane(PlanPoint(-x + 0.012, -y + 0.01), PlanPoint(-x + 0.012, y - 0.03), 0.065, top)
            case .right: s.pane(PlanPoint(x - 0.012, -y + 0.01), PlanPoint(x - 0.012, y - 0.03), 0.065, top)
            case .back: s.pane(PlanPoint(-x + 0.01, -y + 0.012), PlanPoint(x - 0.01, -y + 0.012), 0.065, top)
            }
        }
        if traits.contains(.slidingDoors) {
            let lap = min(0.05, w * 0.05)
            for (a, b, py, grip) in [(-x + 0.01, lap, y - 0.045, -x + 0.09), (-lap, x - 0.01, y - 0.02, x - 0.09)] {
                s.pane(PlanPoint(a, py), PlanPoint(b, py), 0.065, top)
                s.box(grip - 0.008, py - 0.02, 0.85, grip + 0.008, py + 0.02, 1.25, .bright, under: true)
            }
            s.box(-x, y - 0.055, top, x, y - 0.008, top + 0.03, .bright, under: true, edges: .all)
        } else {
            // One door on hinges, and a fixed sheet beside it when it is wide.
            let door = w > 1 ? -x + w - 0.7 : -x + 0.01
            s.pane(PlanPoint(-x + 0.01, y - 0.02), PlanPoint(door - 0.005, y - 0.02), 0.065, top)
            s.pane(PlanPoint(door, y - 0.02), PlanPoint(x - 0.01, y - 0.02), 0.065, top)
            for z in [0.3, top - 0.25] { s.box(x - 0.06, y - 0.03, z, x, y - 0.01, z + 0.07, .bright, under: true) }
            s.box(door + 0.06, y - 0.04, 0.9, door + 0.076, y, 1.2, .bright, under: true)
        }
    }

    private func fridge(_ s: inout HouseSolids) {
        let x = w / 2 - 0.003, y = d / 2, f = y - 0.06, split = h * (w > 0.75 ? 0.36 : 0.66)
        s.box(-x, -y, 0.03, x, f, h, .bright, bevel: 0.008, edges: .all)
        s.box(-x + 0.02, -y, 0, x - 0.02, f - 0.03, 0.03, .dark, edges: .none)
        func door(_ a: Double, _ b: Double, _ z0: Double, _ z1: Double) {
            s.loft([(HouseSolids.round(z0, a, z1, b, 0.012, 1), f), (HouseSolids.round(z0, a, z1, b, 0.012, 1), f + 0.03),
                    (HouseSolids.round(z0 + 0.008, a + 0.008, z1 - 0.008, b - 0.008, 0.012, 1), f + 0.038)], .bright, axis: .y)
        }
        if w > 0.75 {
            door(-x, -0.003, split + 0.004, h - 0.004)
            door(0.003, x, split + 0.004, h - 0.004)
            door(-x, x, 0.04, split - 0.004)
            for a in [-0.045, 0.045] { upright(&s, a, split + 0.12, min(h - 0.12, split + 0.75), f + 0.038) }
            handle(&s, -x * 0.7, x * 0.7, split - 0.08, f + 0.038)
        } else {
            door(-x, x, split + 0.004, h - 0.004)
            door(-x, x, 0.04, split - 0.004)
            upright(&s, -x + 0.05, split + 0.06, h - 0.08, f + 0.038)
            upright(&s, -x + 0.05, split - 0.5, split - 0.06, f + 0.038)
        }
    }

    /// A front loader. The washer has a glass porthole and a drawer for the
    /// soap, the dryer a wider, solid door.
    private func loader(_ s: inout HouseSolids, dry: Bool) {
        let x = w / 2 - 0.003, y = d / 2, f = y - 0.05, strip = h - min(0.13, h * 0.14)
        s.box(-x, -y, 0.03, x, f, h, .bright, bevel: 0.01, edges: .all)
        s.box(-x + 0.03, -y + 0.02, 0, x - 0.03, f - 0.03, 0.03, .dark, edges: .none)
        panel(&s, -x + 0.01, x - 0.01, strip, h - 0.015, f, .dark)
        let mid = (strip + 0.05) / 2 + 0.02, r = min(x * (dry ? 0.82 : 0.7), (strip - 0.06) / 2 - 0.02)
        let ring = { (e: Double) in HouseSolids.ellipse(mid, 0, r * e, r * e, 28) }
        if dry {
            s.loft([(ring(1), f), (ring(1), f + 0.02), (ring(0.93), f + 0.032), (ring(0.8), f + 0.032), (ring(0.76), f + 0.024)], .top, axis: .y)
        } else {
            s.loft([(ring(1), f), (ring(1), f + 0.022), (ring(0.94), f + 0.034), (ring(0.76), f + 0.034), (ring(0.72), f + 0.02)], .top, axis: .y, last: false, edges: .none)
            s.loft([(ring(0.72), f + 0.01), (ring(0.72), f + 0.02), (ring(0.45), f + 0.03)], .dark, axis: .y)
        }
        for e in [1, 0.76] {
            let c = ring(e), out = f + (e == 1 ? 0.022 : 0.034)
            for i in c.indices { s.line(SIMD3(c[i].y, out, c[i].x), SIMD3(c[(i + 1) % c.count].y, out, c[(i + 1) % c.count].x)) }
        }
        upright(&s, (dry ? -1 : 1) * r * 0.87, mid - 0.06, mid + 0.06, f + 0.031)
        // Its knob, and the washer's drawer.
        let z = (strip + h - 0.015) / 2
        s.bar(SIMD3(dry ? 0 : x * 0.2, f + 0.01, z), SIMD3(dry ? 0 : x * 0.2, f + 0.036, z), 0.03, 0.026, .bright, sides: 12, lids: true)
        if !dry { panel(&s, -x + 0.02, -x * 0.35, strip + 0.012, h - 0.027, f + 0.012, .bright) }
    }

    private func toilet(_ s: inout HouseSolids) {
        let y = d / 2, x = min(w / 2, 0.2), tank = min(0.2, d * 0.28), rim = min(0.41, h * 0.55), c = (-y + tank + y) / 2, r = (d - tank) / 2
        s.loft([(HouseSolids.round(-w / 2 + 0.01, -y, w / 2 - 0.01, -y + tank, 0.03), rim - 0.03), (HouseSolids.round(-w / 2, -y, w / 2, -y + tank, 0.03), h - 0.035)], .bright, first: true)
        s.loft([(HouseSolids.round(-w / 2, -y, w / 2, -y + tank + 0.01, 0.03), h - 0.033), (HouseSolids.round(-w / 2, -y, w / 2, -y + tank + 0.01, 0.03), h - 0.008),
                (HouseSolids.round(-w / 2 + 0.01, -y, w / 2 - 0.01, -y + tank, 0.03), h)], .top, first: true)
        let e = { (cy: Double, rx: Double, ry: Double) in HouseSolids.ellipse(0, cy, rx, ry, 20) }
        s.loft([(e(c - r * 0.25, x * 0.6, r * 0.68), 0), (e(c - r * 0.2, x * 0.55, r * 0.62), rim * 0.4), (e(c, x * 0.95, r * 0.96), rim - 0.05), (e(c, x, r), rim - 0.02)], .bright, edges: .none)
        s.loft([(e(c, x, r), rim - 0.02), (e(c, x, r), rim), (e(c, x * 0.62, r * 0.64), rim), (e(c, x * 0.5, r * 0.5), rim - 0.12)], .top, edges: .none)
        for (ring, z) in [(e(c, x, r), rim), (e(c, x * 0.62, r * 0.64), rim)] {
            for i in ring.indices { s.line(SIMD3(ring[i].x, ring[i].y, z), SIMD3(ring[(i + 1) % ring.count].x, ring[(i + 1) % ring.count].y, z)) }
        }
        s.box(-w / 2 + 0.05, -y + tank, h - 0.1, -w / 2 + 0.11, -y + tank + 0.015, h - 0.08, .dark, edges: .none)
    }

    private func tub(_ s: inout HouseSolids) {
        let x = w / 2, y = d / 2, along = w >= d
        let r = { (e: Double, k: Double) in HouseSolids.round(-x + e, -y + e, x - e, y - e, k, 5) }
        s.loft([(r(0.015, 0.05), 0), (r(0, 0.05), h - 0.05), (r(0, 0.05), h), (r(0.07, 0.16), h), (r(0.13, 0.16), 0.14), (r(0.18, 0.14), 0.1)], .bright, edges: .none)
        for ring in [r(0, 0.05), r(0.07, 0.16)] {
            for i in ring.indices { s.line(SIMD3(ring[i].x, ring[i].y, h), SIMD3(ring[(i + 1) % ring.count].x, ring[(i + 1) % ring.count].y, h)) }
        }
        // The tap at one end.
        let end = along ? SIMD3(-x + 0.035, 0, h) : SIMD3(0, -y + 0.035, h), to = along ? SIMD3(0.16, 0, 0) : SIMD3(0, 0.16, 0)
        s.bar(end, end + SIMD3(0, 0, 0.14), 0.014, .bright, sides: 8, edge: true)
        s.bar(end + SIMD3(0, 0, 0.14), end + to + SIMD3(0, 0, 0.12), 0.013, .bright, sides: 8, lids: true, edge: true)
    }

    private func tray(_ s: inout HouseSolids) {
        let x = w / 2, y = d / 2
        let r = { (e: Double) in HouseSolids.round(-x + e, -y + e, x - e, y - e, 0.03) }
        s.loft([(r(0), 0), (r(0), 0.06), (r(0.05), 0.06), (r(0.06), 0.02)], .bright)
        s.loft([(HouseSolids.ellipse(0, 0, 0.05, 0.05, 10), 0.021), (HouseSolids.ellipse(0, 0, 0.05, 0.05, 10), 0.024)], .dark)
    }

    private func fireplace(_ s: inout HouseSolids) {
        let x = w / 2, y = d / 2, f = y - min(0.3, d * 0.3), mantel = min(1.25, h * 0.8), high = min(0.75, mantel * 0.62)
        let open = min(0.5, x * 0.5), deep = max(-y + 0.05, f - 0.45)
        s.box(-x, -y, 0, x, y, 0.05, .top, bevel: 0.01) // the hearth
        s.box(-x + 0.05, -y, 0.05, -open, f, mantel - 0.07, .object, edges: .all)
        s.box(open, -y, 0.05, x - 0.05, f, mantel - 0.07, .object, edges: .all)
        s.box(-open, -y, high, open, f, mantel - 0.07, .object, under: true)
        s.box(-open, -y, 0.05, open, deep, high, .dark, edges: .none)
        s.box(-open, deep, 0.05, open, f, 0.06, .dark, edges: .none)
        for a in [-1.0, 1] {
            let c = a * (open + 0.09)
            s.box(c - 0.06, f, 0.05, c + 0.06, min(y - 0.02, f + 0.03), mantel - 0.07, .top, edges: .all)
        }
        s.box(-x, -y, mantel - 0.07, x, min(y, f + 0.12), mantel, .top, bevel: 0.015, under: true, edges: .all)
        if h > mantel + 0.1 { s.box(-x + 0.12, -y, mantel, x - 0.12, f - 0.06, h, .object, edges: .all) }
        // Logs on two irons.
        for (a, b, z) in [(-0.02, 0.0, 0.13), (0.03, 0.12, 0.13), (0.0, 0.06, 0.21)] {
            let l = open * 0.62
            s.bar(SIMD3(-l + a, deep + 0.12 + b, z), SIMD3(l + a, deep + 0.15 + b, z), 0.045, .door, sides: 8, lids: true, edge: true)
        }
        for a in [-0.55, 0.55] { s.box(a * open - 0.01, deep + 0.06, 0.06, a * open + 0.01, min(f - 0.02, deep + 0.34), 0.085, .bright, edges: .none) }
    }
}
