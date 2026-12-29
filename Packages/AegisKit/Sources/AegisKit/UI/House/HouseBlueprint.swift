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
    /// Whether names and marks can be touched; false in a tile.
    let active: Bool
    let editing: Bool
    /// Kept free at the bottom, for the buttons that lie there.
    var below: CGFloat = 0
    let tapDevice: (String) -> Void
    let tapPlace: (PlanPoint, Int?) -> Void
    let move: (String, PlanPoint, Bool) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let fit = Fit(model: model, floor: floor, room: room, size: geo.size, tight: !active, below: below)
            Drawing(model: model, scene: scene, floor: floor, room: room, automation: automation, active: active, picked: picked, fit: fit)
                .contentShape(Rectangle())
                .gesture(active ? tapping(fit) : nil)
                .simultaneousGesture(active && editing ? dragging(fit) : nil)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: fit)
        }
        .background(Theme.void)
        .clipped()
        .accessibilityHidden(true) // the list beside it says all of this
    }

    private func device(at p: CGPoint, _ fit: Fit, reach: CGFloat = 24) -> String? {
        scene.devices.filter { $0.spot.floor == floor }
            .map { ($0.id, hypot(fit.point($0.spot.point).x - p.x, fit.point($0.spot.point).y - p.y)) }
            .filter { $0.1 <= reach }.min { $0.1 < $1.1 }?.0
    }

    private func tapping(_ fit: Fit) -> some Gesture {
        SpatialTapGesture().onEnded { tap in
            if let id = device(at: tap.location, fit) { return tapDevice(id) }
            let at = fit.plan(tap.location)
            tapPlace(at, model.room(at: at, floor: floor)?.id)
        }
    }

    @State private var held: String?
    private func dragging(_ fit: Fit) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { drag in
                if held == nil { held = device(at: drag.startLocation, fit) }
                if let held { move(held, fit.plan(drag.location), false) }
            }
            .onEnded { drag in
                if let held { move(held, fit.plan(drag.location), true) }
                held = nil
            }
    }

    /// From the plan's frame to the view's: north up, so x (north) goes up
    /// and y (west) to the left.
    struct Fit: Equatable, Animatable {
        var scale: CGFloat, middle: CGPoint, size: CGSize, below: CGFloat

        init(model: HouseModel, floor: Int, room: Int?, size: CGSize, tight: Bool, below: CGFloat = 0) {
            let rooms = model.floors[floor].rooms.map { model.rooms[$0] }
            let shown = room.flatMap { r in rooms.first { $0.id == r } }.map { [$0] } ?? rooms
            var low = PlanPoint(repeating: .infinity), high = -low
            for r in shown { (low, high) = (simd_min(low, r.low), simd_max(high, r.high)) }
            if !low.x.isFinite { (low, high) = (PlanPoint(0, 0), PlanPoint(1, 1)) }
            let margin: CGFloat = tight ? 14 : 36, extra = room == nil ? 0.3 : 0.8
            let across = CGFloat(high.y - low.y + extra), up = CGFloat(high.x - low.x + extra)
            scale = max(1, min((size.width - 2 * margin) / across, (size.height - below - 2 * margin) / up))
            middle = CGPoint(x: (low.x + high.x) / 2, y: (low.y + high.y) / 2)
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
        let picked: String?
        var fit: Fit

        nonisolated var animatableData: Fit.AnimatableData {
            get { fit.animatableData }
            set { fit.animatableData = newValue }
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
            for r in f.rooms.map({ model.rooms[$0] }) {
                let shape = path(r.ring), dim = room != nil && room != r.id ? 0.35 : 1
                c.fill(shape, with: .color(Color(hex: 0x122434).opacity(0.45 * dim)))
                for lamp in devices where lamp.spot.room == r.id && lamp.brightness > 0 {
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
            for o in f.objects { c.stroke(path(o.ring), with: line(0x2F536C), lineWidth: 1.2) }
            for s in f.steps { c.stroke(path(s.ring), with: line(0x2F536C), lineWidth: 1) }
            for w in f.well { c.stroke(path(w), with: line(0x2F536C), style: .init(lineWidth: 1, dash: [4, 4])) }
            for s in f.solid { c.fill(path(s), with: line(0xBFE9FA), style: .init(eoFill: true)) }
            for (i, w) in f.windows.enumerated() { window(&c, w, blind: blind(i, devices)) }
            for (i, p) in f.panels.enumerated() { door(&c, p, open: door(i, devices)) }
            links(&c)
            if active || fit.scale > 14 { names(&c, f) }
            let l = scene.links(automation), linked = Set((l.from + l.to).map(\.id))
            for d in devices where room == nil || d.spot.room == room || linked.contains(d.id) { badge(&c, d) }
        }

        private func blind(_ i: Int, _ devices: [HouseDevice]) -> Double? {
            devices.first { d in d.domain == "cover" && HouseScene.cover(d, in: model).map { !$0.isDoor && $0.index == i } == true }?.openness
        }
        private func door(_ i: Int, _ devices: [HouseDevice]) -> Double {
            devices.first { d in d.domain == "cover" && HouseScene.cover(d, in: model).map { $0.isDoor && $0.index == i } == true }?.openness ?? 0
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

        private func door(_ c: inout GraphicsContext, _ p: HouseModel.Panel, open: Double) {
            c.fill(path(p.ring), with: .color(Theme.void))
            let along = PlanPoint(-p.normal.y, p.normal.x) * p.width / 2, a = p.middle - along, b = p.middle + along
            if p.isOverhead {
                c.stroke(path([a, b], closed: false), with: .color(Theme.warn), style: .init(lineWidth: 2.5, dash: open > 0.02 ? [3, 9] : [10, 5]))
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

        private func links(_ c: inout GraphicsContext) {
            let l = scene.links(automation)
            for a in l.from where a.spot.floor == floor {
                for b in l.to where b.spot.floor == floor {
                    c.stroke(path([a.spot.point, b.spot.point], closed: false), with: .color(Theme.warn), style: .init(lineWidth: 2.5, dash: [7, 5]))
                }
            }
        }

        private func names(_ c: inout GraphicsContext, _ f: HouseModel.Floor) {
            for r in f.rooms.map({ model.rooms[$0] }) where !r.quiet || r.id == room {
                let text = c.resolve(Text(verbatim: r.name.uppercased()).font(Theme.mono(active ? 12 : 9))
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
                    c.draw(text, at: CGPoint(x: at.x, y: at.y + (active ? 28 : 13)), anchor: .center)
                }
            }
        }

        private func badge(_ c: inout GraphicsContext, _ d: HouseDevice) {
            var look = d.look
            let l = scene.links(automation)
            if (l.from + l.to).contains(where: { $0.id == d.id }) { (look.border, look.heavy, look.opacity) = (0xFFB85C, true, 1) }
            if d.id == picked { (look.border, look.heavy, look.opacity) = (0xFFFFFF, true, 1) }
            let at = fit.point(d.spot.point), size: CGFloat = active ? 34 : 18
            var c = c
            c.opacity = look.opacity * (room != nil && d.spot.room != room && !look.heavy ? 0.35 : 1)
            let circle = Path(ellipseIn: CGRect(x: at.x - size / 2, y: at.y - size / 2, width: size, height: size))
            c.fill(circle, with: .color(Color(hex: look.fill)))
            c.stroke(circle, with: .color(Color(hex: look.border)), lineWidth: look.heavy ? 2.5 : 1.5)
            var glyph = c.resolve(Image(systemName: look.symbol))
            glyph.shading = .color(Color(hex: look.glyph))
            let g = glyph.size, k = size * 0.5 / max(g.width, g.height, 1)
            c.draw(glyph, in: CGRect(x: at.x - g.width * k / 2, y: at.y - g.height * k / 2, width: g.width * k, height: g.height * k))
        }
    }
}
