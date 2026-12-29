import AegisCore
import AegisHouse
import AegisScene
import SwiftUI
import simd

/// One floor as an architect draws it: its own drawing, not the 3D view
/// from above.
struct HouseBlueprint: View {
    let model: HouseModel
    let scene: HouseScene
    let floor: Int
    let room: Int?
    let automation: String?
    let picked: String?
    var watched: String?
    /// Whether names and marks can be touched; false in a tile.
    let active: Bool
    let editing: Bool
    /// Every device an icon one can click, at any zoom.
    var pointer = false
    /// Kept free at the bottom, for the buttons that lie there.
    var below: CGFloat = 0
    /// Where fingers have moved the paper; nil: the floor or the room fits.
    @Binding var lens: Lens?
    var touch = HouseTouch()
    var anchor: HouseAnchor?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let fit = fit(geo.size), whole = whole(geo.size).scale
            let _ = anchor?.find = { id in
                Self.marks(scene, model, floor: floor, fit, whole: whole, room: room, focus: 1, editing: editing, pointer: pointer)
                    .first { $0.device.id == id }.map { ($0.at, $0.size) }
            }
            Drawing(
                model: model, scene: scene, floor: floor, room: room, automation: automation, active: active, editing: editing, pointer: pointer,
                picked: picked, watched: watched,
                whole: whole, fit: fit, focus: room == nil ? 0 : 1)
                // By hand it follows the fingers at once.
                .animation(reduceMotion || lens != nil ? nil : .easeInOut(duration: 0.45), value: fit)
                .overlay { if active { HouseTouchArea(hands: hands, move: slide, zoom: zoom, release: release).onAppear { size = geo.size } } }
                .onChange(of: geo.size) { _, now in size = now }
        }
        .background(Theme.void)
        .clipped()
        .accessibilityHidden(true) // the list beside it says all of this
    }

    // MARK: Hands

    /// How the paper lies under the fingers: how much larger than when the
    /// whole floor fits, and what is in the middle.
    struct Lens: Equatable {
        var zoom: CGFloat, middle: CGPoint
    }

    @State private var size = CGSize.zero
    @State private var held: String?
    /// The last zoom was outwards: near the end, it ends at the whole floor.
    @State private var closing = false

    /// The devices outside the walls while one is carried: the paper does not
    /// move under the hand.
    @State private var kept: [PlanPoint]?

    /// What else there is to see, besides the floor or the room.
    private func outside(_ room: Int?) -> [PlanPoint] {
        kept ?? scene.devices.filter { $0.spot.outside && $0.spot.floor == floor && (room == nil || $0.spot.room == room) }.map(\.spot.point)
    }

    private func whole(_ size: CGSize) -> Fit {
        Fit(model: model, floor: floor, room: nil, size: size, tight: !active, below: below, outside: outside(nil), yard: editing ? 2 : 0)
    }

    private func fit(_ size: CGSize) -> Fit {
        guard let lens else { return Fit(model: model, floor: floor, room: room, size: size, tight: !active, below: below, outside: outside(room), yard: editing ? 2 : 0) }
        var fit = whole(size)
        (fit.scale, fit.middle) = (fit.scale * lens.zoom, lens.middle)
        return fit
    }

    /// Points a metre: closer than this there is nothing more to see.
    static let closest: CGFloat = 320

    /// The paper moved on: `p` stays under the fingers. Never smaller than
    /// the floor, and never so far aside that it is lost; it goes along a
    /// little even when all of it shows, or a drag would seem to do nothing.
    static func moved(_ fit: Fit, whole: Fit, by d: CGSize, zoom k: CGFloat, at p: CGPoint) -> Lens {
        let under = fit.plan(p), scale = min(max(closest, whole.scale), max(whole.scale, fit.scale * k)), zoom = scale / whole.scale
        var x = CGFloat(under.x) + (p.y - (fit.size.height - fit.below) / 2 + d.height) / scale
        var y = CGFloat(under.y) + (p.x - fit.size.width / 2 + d.width) / scale
        let slack = min(1, 0.35 + (zoom - 1) * 3), up = whole.half.height * slack, across = whole.half.width * slack
        x = min(whole.middle.x + up, max(whole.middle.x - up, x))
        y = min(whole.middle.y + across, max(whole.middle.y - across, y))
        return Lens(zoom: zoom, middle: CGPoint(x: x, y: y))
    }

    private func slide(_ d: SIMD2<Float>) {
        guard d != .zero else { return }
        closing = false
        lens = Self.moved(fit(size), whole: whole(size), by: CGSize(width: CGFloat(d.x), height: CGFloat(d.y)), zoom: 1, at: .zero)
    }
    private func zoom(_ k: Float, _ p: SIMD2<Float>) {
        guard k != 1 else { return }
        closing = k < 1
        lens = Self.moved(fit(size), whole: whole(size), by: .zero, zoom: CGFloat(k), at: CGPoint(x: CGFloat(p.x), y: CGFloat(p.y)))
    }
    /// All the way out is the whole floor again, with no room picked. Only
    /// on the way out: each notch of a wheel ends with this too.
    private func release() {
        guard closing, let lens, lens.zoom < 1.04 else { return }
        self.lens = nil
        touch.out()
    }

    private func device(at p: SIMD2<Float>, icons: Bool) -> HouseDevice? {
        Self.marks(scene, model, floor: floor, fit(size), whole: whole(size).scale, room: room, focus: 1, editing: editing, pointer: pointer)
            .filter { (pointer || HouseMarks.isIcon($0.growth)) == icons }
            .map { ($0, simd_distance($0.at, p)) }
            .filter { $0.1 <= HouseMarks.reach($0.0.size, icon: icons, pointer: pointer) }.min { $0.1 < $1.1 }?.0.device
    }

    /// Where the devices of a floor are drawn, and how large.
    struct Mark { var device: HouseDevice, at: SIMD2<Float>, size: Float, growth: Float }

    static func marks(
        _ scene: HouseScene, _ model: HouseModel, floor: Int, _ fit: Fit, whole: CGFloat, room: Int?, focus: CGFloat, editing: Bool,
        pointer: Bool = false
    ) -> [Mark] {
        let icon = icon(fit)
        var all = scene.devices.filter { $0.spot.floor == floor }.map { d -> Mark in
            let p = fit.point(d.spot.point), g = growth(d, model, fit, whole: whole, room: room, focus: focus, editing: editing && !pointer)
            let size = pointer ? HouseMarks.pointed(g, icon: icon) : HouseMarks.size(g, dot: d.dot.size, icon: icon)
            return Mark(device: d, at: SIMD2(Float(p.x), Float(p.y)), size: size, growth: g)
        }
        let at = all.map(\.at)
        var apart = HouseMarks.spread(at: at, size: all.map(\.size), growth: all.map { pointer ? 1 : $0.growth }, move: !editing && !pointer)
        // Paper does not turn: worked out afresh, they end in the same places.
        if pointer, !editing { apart.offset = HouseMarks.settle(at: at, size: apart.size, from: at.map { _ in nil }, pull: 0) }
        for i in all.indices {
            all[i].at += apart.offset[i]
            all[i].size = apart.size[i]
        }
        return all
    }

    static func icon(_ fit: Fit) -> Float {
        HouseMarks.icon(scale: Float(fit.scale), view: Float(max(fit.size.width, fit.size.height - fit.below)))
    }

    static func growth(
        _ d: HouseDevice, _ model: HouseModel, _ fit: Fit, whole: CGFloat, room: Int?, focus: CGFloat, editing: Bool
    ) -> Float {
        if editing { return 1 }
        let g = HouseMarks.growth(
            room: HouseScene.side(d, in: model) * Float(fit.scale), view: Float(max(fit.size.width, fit.size.height - fit.below)),
            zoom: Float(fit.scale / max(0.001, whole)))
        return room != nil && d.spot.room == room ? max(g, Float(focus)) : g
    }

    private var hands: HouseHands {
        func plan(_ p: SIMD2<Float>) -> PlanPoint { fit(size).plan(CGPoint(x: CGFloat(p.x), y: CGFloat(p.y))) }
        return HouseHands(
            tap: { p, _ in
                if let d = device(at: p, icons: true) { return touch.device(d.id) }
                // A point stands for its room: too small to mean one device.
                if let d = device(at: p, icons: false), d.spot.room != nil {
                    return touch.place(d.spot.point, floor, d.spot.room)
                }
                touch.place(plan(p), floor, model.room(at: plan(p), floor: floor)?.id)
            },
            hold: { p, _ in if let d = device(at: p, icons: true) { touch.hold(d.id) } },
            grab: { p, _ in
                held = editing ? device(at: p, icons: true)?.id : nil
                if held != nil { kept = outside(room) }
                return held != nil
            },
            carry: { p, _, ended in
                if let held { touch.move(held, plan(p), floor, ended) }
                if ended { (held, kept) = (nil, nil) }
            })
    }

    /// From the plan's frame to the view's: north up, so x (north) goes up
    /// and y (west) to the left.
    struct Fit: Equatable, Animatable {
        var scale: CGFloat, middle: CGPoint, size: CGSize, below: CGFloat
        /// Half of what is shown, in metres: across the view, and up it.
        var half: CGSize

        init(model: HouseModel, floor: Int, room: Int?, size: CGSize, tight: Bool, below: CGFloat = 0, outside: [PlanPoint] = [], yard: Double = 0) {
            let rooms = model.floors[floor].rooms.map { model.rooms[$0] }
            let shown = room.flatMap { r in rooms.first { $0.id == r } }.map { [$0] } ?? rooms
            var low = PlanPoint(repeating: .infinity), high = -low
            for r in shown { (low, high) = (simd_min(low, r.low), simd_max(high, r.high)) }
            for p in outside { (low, high) = (simd_min(low, p - 0.5), simd_max(high, p + 0.5)) }
            (low, high) = (low - yard, high + yard)
            if !low.x.isFinite { (low, high) = (PlanPoint(0, 0), PlanPoint(1, 1)) }
            let margin: CGFloat = tight ? 14 : 36, extra = room == nil ? 0.3 : 0.8
            let across = CGFloat(high.y - low.y + extra), up = CGFloat(high.x - low.x + extra)
            scale = max(1, min((size.width - 2 * margin) / across, (size.height - below - 2 * margin) / up))
            middle = CGPoint(x: (low.x + high.x) / 2, y: (low.y + high.y) / 2)
            half = CGSize(width: (high.y - low.y) / 2, height: (high.x - low.x) / 2)
            self.size = size
            self.below = below
        }

        func point(_ p: PlanPoint) -> CGPoint {
            CGPoint(x: size.width / 2 - (p.y - middle.y) * scale, y: (size.height - below) / 2 - (p.x - middle.x) * scale)
        }
        func plan(_ p: CGPoint) -> PlanPoint {
            PlanPoint(middle.x - (p.y - (size.height - below) / 2) / scale, middle.y - (p.x - size.width / 2) / scale)
        }
        var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
            get { .init(scale, .init(middle.x, middle.y)) }
            set { (scale, middle) = (newValue.first, CGPoint(x: newValue.second.first, y: newValue.second.second)) }
        }
    }

    /// The canvas itself, animated by its `fit`.
    private struct Drawing: View, Animatable {
        let model: HouseModel
        let scene: HouseScene
        let floor: Int
        let room: Int?
        let automation: String?
        let active: Bool
        let editing: Bool
        let pointer: Bool
        let picked: String?
        let watched: String?
        /// The scale at which the whole floor fits.
        let whole: CGFloat
        var fit: Fit
        /// 1 when a room is picked: its points have grown into icons.
        var focus: CGFloat

        nonisolated var animatableData: AnimatablePair<Fit.AnimatableData, CGFloat> {
            get { .init(fit.animatableData, focus) }
            set { (fit.animatableData, focus) = (newValue.first, newValue.second) }
        }

        var body: some View {
            Canvas { c, size in draw(&c, size) }
        }

        private func path(_ ring: [PlanPoint], closed: Bool = true) -> Path {
            Path { p in
                guard let first = ring.first else { return }
                p.move(to: fit.point(first))
                ring.dropFirst().forEach { p.addLine(to: fit.point($0)) }
                if closed { p.closeSubpath() }
            }
        }
        private func path(_ polygon: PlanePolygon) -> Path {
            var p = path(polygon.outer)
            polygon.holes.forEach { p.addPath(path($0)) }
            return p
        }

        private func draw(_ c: inout GraphicsContext, _ size: CGSize) {
            let f = model.floors[floor], line = { (hex: UInt32) in GraphicsContext.Shading.color(Color(hex: hex)) }
            var grid = Path()
            for x in stride(from: size.width.truncatingRemainder(dividingBy: 25) / 2, to: size.width, by: 25) {
                grid.move(to: CGPoint(x: x, y: 0))
                grid.addLine(to: CGPoint(x: x, y: size.height))
            }
            for y in stride(from: size.height.truncatingRemainder(dividingBy: 25) / 2, to: size.height, by: 25) {
                grid.move(to: CGPoint(x: 0, y: y))
                grid.addLine(to: CGPoint(x: size.width, y: y))
            }
            c.stroke(grid, with: line(0x0F1D2B), lineWidth: 1)

            let devices = scene.devices.filter { $0.spot.floor == floor }
            // Outside, as far as the walls let it.
            for lamp in devices where lamp.spot.outside && lamp.brightness > 0 {
                let rgb = HouseScene.color(kelvin: lamp.state?.number("color_temp_k")), at = fit.point(lamp.spot.point)
                let color = Color(red: Double(rgb.x), green: Double(rgb.y), blue: Double(rgb.z))
                let b = 0.6 * lamp.brightness * (room != nil && room != lamp.spot.room ? 0.35 : 1)
                let stops = (0...12).map { i -> Gradient.Stop in
                    let t = Double(i) / 12
                    return .init(color: color.opacity(b * HouseModel.fade(t * HouseModel.reach)), location: t)
                }
                c.fill(path(model.seen(from: lamp.spot.point, floor: floor)), with: .radialGradient(
                    Gradient(stops: stops), center: at, startRadius: 0, endRadius: HouseModel.reach * fit.scale))
            }
            for r in f.rooms.map({ model.rooms[$0] }) {
                let shape = path(r.ring), dim = room != nil && room != r.id ? 0.35 : 1
                c.fill(shape, with: .color(Color(hex: 0x122434).opacity(0.45 * dim)))
                for lamp in devices where lamp.spot.room == r.id && !lamp.spot.outside && lamp.brightness > 0 {
                    // A light fills its own room and stops at its walls.
                    let reach = max(CGFloat(simd_length(r.size)) * fit.scale * 0.7, 30), b = lamp.brightness * dim
                    var inside = c
                    inside.clip(to: shape)
                    inside.fill(shape, with: .radialGradient(
                        Gradient(colors: [Color(hex: 0xFFB85C).opacity(0.5 * b), Color(hex: 0xFFB85C).opacity(0.07 * b)]),
                        center: fit.point(lamp.spot.point), startRadius: 0, endRadius: reach))
                }
                if r.id == room { c.stroke(shape, with: .color(Theme.accent.opacity(0.6)), lineWidth: 1.5) }
            }
            for s in f.steps { c.stroke(path(s.ring), with: line(0x2F536C), lineWidth: 1) }
            // Far away the small lines would only be a blur.
            for o in f.symbols where !o.faint || fit.scale > 45 {
                c.stroke(path(o.points, closed: o.closed), with: line(o.faint ? 0x284860 : 0x3F6F8F), lineWidth: o.faint ? 0.8 : 1.2)
            }
            for w in f.well { c.stroke(path(w), with: line(0x2F536C), style: .init(lineWidth: 1, dash: [4, 4])) }
            for s in f.solid { c.fill(path(s), with: line(0xBFE9FA), style: .init(eoFill: true)) }
            for (i, w) in f.windows.enumerated() { window(&c, w, blind: blind(i, devices)) }
            let ways = scene.doorways(in: model).filter { $0.floor == floor }
            for (i, p) in f.panels.enumerated() {
                let moves = overhead(i, devices)
                let open = ways.contains { $0.open && f.doors[$0.index].panel == i }
                door(&c, p, open: moves?.openness ?? (open ? 1 : 0), faint: moves.map { !$0.knowsPosition } ?? false)
            }
            for w in ways { doorway(&c, w, f.doors[w.index]) }
            links(&c)
            if active || fit.scale > 14 { names(&c, f) }
            if editing { tethers(&c, devices) }
            let l = scene.links(automation), linked = Set((l.from + l.to).map(\.id))
            guard active else {
                for d in devices {
                    let p = fit.point(d.spot.point)
                    mark(&c, .init(device: d, at: SIMD2(Float(p.x), Float(p.y)), size: d.dot.size * 0.75, growth: 0), linked: linked.contains(d.id))
                }
                return
            }
            for m in HouseBlueprint.marks(scene, model, floor: floor, fit, whole: whole, room: room, focus: focus, editing: editing, pointer: pointer) {
                mark(&c, m, linked: linked.contains(m.device.id))
            }
        }

        private func blind(_ i: Int, _ devices: [HouseDevice]) -> Double? {
            devices.first { d in d.domain == "cover" && HouseScene.cover(d, in: model).map { !$0.isDoor && $0.index == i } == true }?.openness
        }
        /// The device that moves the overhead door.
        private func overhead(_ i: Int, _ devices: [HouseDevice]) -> HouseDevice? {
            devices.first { d in d.domain == "cover" && HouseScene.cover(d, in: model).map { $0.isDoor && $0.index == i } == true }
        }

        private func window(_ c: inout GraphicsContext, _ w: HouseModel.Window, blind: Double?) {
            guard w.ring.count == 4 else { return c.stroke(path(w.ring), with: .color(Theme.accent), lineWidth: 1) }
            c.fill(path(w.ring), with: .color(Theme.void))
            // Three thin lines along the longer sides.
            let r = simd_distance(w.ring[0], w.ring[1]) >= simd_distance(w.ring[1], w.ring[2]) ? w.ring : Array(w.ring[1...] + w.ring[..<1])
            for t in [0.0, 0.5, 1] {
                let a = r[0] + (r[3] - r[0]) * t, b = r[1] + (r[2] - r[1]) * t
                c.stroke(path([a, b], closed: false), with: .color(Theme.accent), lineWidth: 1)
            }
            if let blind, blind < 0.97 {
                let a = (r[0] + r[3]) / 2, b = (r[1] + r[2]) / 2
                c.stroke(path([a, a + (b - a) * (1 - blind)], closed: false), with: .color(Color(hex: 0x9EB8D1)), lineWidth: 4)
            }
        }

        private func door(_ c: inout GraphicsContext, _ p: HouseModel.Panel, open: Double, faint: Bool) {
            c.fill(path(p.ring), with: .color(Theme.void))
            let along = PlanPoint(-p.normal.y, p.normal.x) * p.width / 2, a = p.middle - along, b = p.middle + along
            if p.isOverhead {
                c.stroke(path([a, b], closed: false), with: .color(Theme.warn.opacity(faint ? 0.35 : 1)), style: .init(lineWidth: 2.5, dash: open > 0.02 ? [3, 9] : [10, 5]))
                guard open > 0.02 else { return }
                // Where the open door hangs, inside.
                let back = -p.normal * (p.z.upperBound - p.z.lowerBound) * open
                c.stroke(path([a, a + back, b + back, b], closed: false), with: .color(Theme.warn.opacity(0.7)), style: .init(lineWidth: 1.2, dash: [10, 5]))
            } else {
                // The leaf open, inwards, and its swing.
                let shade = GraphicsContext.Shading.color(Color(hex: 0x3E6C8A)), leaf = -p.normal * p.width
                c.stroke(path([a, a + leaf], closed: false), with: shade, lineWidth: 1.2)
                let arc = (0...12).map { i -> PlanPoint in
                    let t = Double(i) / 12 * .pi / 2
                    return a + leaf * cos(t) + (b - a) * sin(t)
                }
                c.stroke(path(arc, closed: false), with: shade, lineWidth: 1.2)
            }
        }

        /// A door that is not locked, or stands open, over what is drawn of it.
        private func doorway(_ c: inout GraphicsContext, _ w: HouseShow.Doorway, _ d: HouseModel.Door) {
            let color = Color(hex: w.color), across = path([d.from, d.to], closed: false)
            if w.open {
                c.stroke(across, with: .color(color.opacity(0.35)), style: .init(lineWidth: 13, lineCap: .round))
                if d.kind == .hinged {
                    if d.stands {
                        c.fill(path(d.ring), with: .color(color))
                        c.stroke(path(d.ring), with: .color(color), lineWidth: 2.5)
                    } else {
                        c.fill(path([d.from] + d.swing), with: .color(color.opacity(0.3)))
                        c.stroke(path([d.from, d.swing[0]], closed: false), with: .color(color), lineWidth: 3.5)
                    }
                }
            } else if d.panel != nil {
                c.stroke(path([d.from] + d.swing, closed: false), with: .color(color), lineWidth: 2)
            }
            c.stroke(across, with: .color(color), lineWidth: 4)
        }

        private func links(_ c: inout GraphicsContext) {
            let l = scene.links(automation)
            for a in l.from where a.spot.floor == floor {
                for b in l.to where b.spot.floor == floor {
                    c.stroke(path([a.spot.point, b.spot.point], closed: false), with: .color(Theme.warn), style: .init(lineWidth: 2.5, dash: [7, 5]))
                }
            }
        }

        /// A device outside says so, and hangs on the wall it goes with.
        private func tethers(_ c: inout GraphicsContext, _ devices: [HouseDevice]) {
            for d in devices where d.spot.outside {
                guard let wall = model.wall(nearest: d.spot.point, floor: floor) else { continue }
                c.stroke(path([d.spot.point, wall], closed: false), with: .color(Theme.warn), style: .init(lineWidth: 2, dash: [3, 3]))
                let at = fit.point(d.spot.point)
                c.draw(Text("OUTSIDE").font(Theme.mono(9)).foregroundColor(Theme.warn), at: CGPoint(x: at.x, y: at.y + CGFloat(HouseBlueprint.icon(fit)) / 2 + 9))
            }
        }

        private func names(_ c: inout GraphicsContext, _ f: HouseModel.Floor) {
            // The names grow with the icons.
            let icon = CGFloat(HouseBlueprint.icon(fit)), letters = active ? 12 * max(1, icon / 40) : 9
            for r in f.rooms.map({ model.rooms[$0] }) where !r.quiet || r.id == room {
                let text = c.resolve(Text(verbatim: r.name.uppercased()).font(Theme.mono(letters))
                    .foregroundColor(r.id == room ? Theme.accent : Color(hex: 0xA9C6D8).opacity(room == nil ? 1 : 0.35)))
                let size = text.measure(in: CGSize(width: 400, height: 40))
                // Left out where it would run over the walls.
                guard size.width < r.size.y * fit.scale * 0.96 else { continue }
                // In the lower left corner, or in the middle of a room that
                // has none.
                if r.contains(PlanPoint(r.low.x + 0.25, r.high.y - 0.25)) {
                    let at = fit.point(PlanPoint(r.low.x, r.high.y))
                    c.draw(text, at: CGPoint(x: at.x + 9, y: at.y - 9), anchor: .bottomLeading)
                } else {
                    let at = fit.point(r.label)
                    c.draw(text, at: CGPoint(x: at.x, y: at.y + (active ? icon / 2 + 11 : 13)), anchor: .center)
                }
            }
        }

        private func mark(_ c: inout GraphicsContext, _ m: Mark, linked: Bool) {
            let d = m.device, growth = m.growth
            var look = d.look, dot = d.dot, size = CGFloat(m.size)
            if linked {
                (look.border, look.heavy, look.opacity) = (0xFFB85C, true, 1)
                if !pointer { size *= 1 + CGFloat(HouseScene.linkedDot.size / max(1, dot.size) - 1) * CGFloat(1 - growth) }
                dot = HouseScene.linkedDot
                if d.isUnlocked { dot.look.glyph = HouseShow.Doorway.red }
            }
            if d.id == watched { (look.border, look.glyph, look.heavy, look.opacity) = (0x5BE1FF, 0x5BE1FF, true, 1) }
            if d.id == picked { (look.border, look.heavy, look.opacity) = (0xFFFFFF, true, 1) }
            if !pointer, !HouseMarks.isIcon(growth) { look = dot.look }
            let at = CGPoint(x: CGFloat(m.at.x), y: CGFloat(m.at.y)), stroke = max(1, size / CGFloat(HouseMarks.icon))
            func circle(_ size: CGFloat) -> Path { Path(ellipseIn: CGRect(x: at.x - size / 2, y: at.y - size / 2, width: size, height: size)) }
            var c = c
            c.opacity = look.opacity * (room != nil && d.spot.room != room && !look.heavy ? 0.45 : 1)
            // Off the lines under it.
            if look.symbol.isEmpty { c.fill(circle(size + 3), with: .color(Theme.void.opacity(0.75))) }
            c.fill(circle(size), with: .color(Color(hex: look.fill)))
            guard !look.symbol.isEmpty else {
                c.stroke(circle(size - 1.5), with: .color(Color(hex: look.border)), lineWidth: 1.5)
                if look.heavy { c.fill(circle(size * 0.45), with: .color(Color(hex: look.glyph))) }
                return
            }
            c.stroke(circle(size), with: .color(Color(hex: look.border)), lineWidth: (look.heavy ? 2.5 : 1.5) * stroke)
            var glyph = c.resolve(Image(systemName: look.symbol))
            glyph.shading = .color(Color(hex: look.glyph))
            let g = glyph.size, k = size * 0.5 / max(g.width, g.height, 1)
            c.draw(glyph, in: CGRect(x: at.x - g.width * k / 2, y: at.y - g.height * k / 2, width: g.width * k, height: g.height * k))
        }
    }
}
