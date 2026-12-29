import Foundation
import simd

/// The same things from above, as a plan draws them.
extension HouseFurniture {
    /// Open and closed paths in the plan's frame.
    var symbol: [HouseModel.Symbol] {
        let x = w / 2, y = d / 2
        var out: [HouseModel.Symbol] = []
        func add(_ p: [PlanPoint], closed: Bool = true, faint: Bool = false) { out.append(.init(points: p.map(stand.plan), closed: closed, faint: faint)) }
        func line(_ a: Double, _ b: Double, _ c: Double, _ e: Double, faint: Bool = true) { add([PlanPoint(a, b), PlanPoint(c, e)], closed: false, faint: faint) }
        func outline(_ r: Double) { add(round ? HouseSolids.ellipse(0, 0, x, y, 24) : HouseSolids.round(-x, -y, x, y, r)) }
        switch kind {
        case .sofa:
            let arm = min(0.2, w * 0.17), back = min(0.24, d * 0.26), n = w > 2.3 ? 3 : w > 1.35 ? 2 : 1
            outline(0.07)
            line(-x + arm, -y + back, x - arm, -y + back)
            for a in [-x + arm, x - arm] { line(a, -y + back, a, y) }
            for k in 1..<max(2, n) where n > 1 { line(-x + arm + (w - 2 * arm) * Double(k) / Double(n), -y + back, -x + arm + (w - 2 * arm) * Double(k) / Double(n), y) }
        case .chaise: outline(0.07)
        case .chair:
            let cx = min(x, 0.26), cy = min(y, 0.27)
            add(HouseSolids.round(-cx, -cy + 0.05, cx, cy, 0.05))
            add(HouseSolids.round(-cx, -cy, cx, -cy + 0.05, 0.02))
        case .stool:
            let r = min(x, y)
            add(HouseSolids.ellipse(0, 0, r, r, 20))
            add(HouseSolids.ellipse(0, 0, r * 0.7, r * 0.7, 20), faint: true)
        case .task:
            let r = min(x, y), cx = min(x, 0.27), cy = min(y, 0.27)
            for k in 0..<5 {
                let t = (90 + 72 * Double(k)) * .pi / 180
                line(0, 0, r * cos(t), r * sin(t))
            }
            add(HouseSolids.round(-cx + 0.03, -cy + 0.06, cx - 0.03, cy, 0.09))
            add(HouseSolids.round(-cx + 0.05, -cy, cx - 0.05, -cy + 0.06, 0.025))
        case .table, .coffee, .side: outline(0.05)
        case .desk:
            outline(0.02)
            line(x - min(0.42, w * 0.34), y - 0.05, x - 0.03, y - 0.05)
        case .bed:
            let n = w > 1.3 ? 2 : 1, fold = -y + min(0.75, d * 0.36), each = (w - 0.12) / Double(n)
            outline(0.05)
            line(-x, -y + 0.07, x, -y + 0.07)
            line(-x, fold, x, fold)
            line(-x, fold + 0.2, x, fold + 0.2)
            for k in 0..<n {
                let c = -x + 0.06 + each * (Double(k) + 0.5), wide = min(each - 0.06, 0.72)
                add(HouseSolids.round(c - wide / 2, -y + 0.1, c + wide / 2, min(fold - 0.09, -y + 0.52), 0.09), faint: true)
            }
        case .cabinet:
            outline(0.005)
            line(-x, y - 0.045, x, y - 0.045)
        case .hanging, .hood:
            // Overhead: only its edge, faint.
            add(HouseSolids.rect(-x, -y, x, y), faint: true)
        case .shelves:
            outline(0.005)
            for k in 1..<max(2, Int(w / 0.5)) { line(-x + w * Double(k) / Double(max(2, Int(w / 0.5))), -y, -x + w * Double(k) / Double(max(2, Int(w / 0.5))), y) }
        case .sink:
            let back = min(0.09, d * 0.2)
            outline(0.03)
            for (a, b) in w > 0.68 ? [(-x, 0.0), (0.0, x)] : [(-x, x)] { add(HouseSolids.round(a + 0.03, -y + back, b - 0.03, y - 0.03, 0.07)) }
            line(0, -y + back * 0.5, 0, -y + back * 0.5 + min(0.17, d * 0.35), faint: false)
        case .laundry:
            let back = min(0.1, d * 0.2)
            outline(0.04)
            add(HouseSolids.round(-x + 0.035, -y + back + 0.018, x - 0.035, y - 0.035, 0.06))
            line(0, -y + back * 0.5, 0, -y + back * 0.5 + min(0.2, d * 0.35), faint: false)
        case .stove, .oven:
            outline(0.005)
            line(-x, y - 0.045, x, y - 0.045)
            guard kind == .stove else { break }
            for (a, b, r) in Self.zones {
                let q = min(r, x * 0.4, y * 0.36)
                add(HouseSolids.ellipse(a * x, b * (y - 0.05), q, q, 14))
            }
        case .wallOven:
            outline(0.005)
            line(-x, y - 0.045, x, y - 0.045)
            add(HouseSolids.rect(-x + 0.07, -y + 0.07, x - 0.07, y - 0.1), faint: true)
        case .cooktop:
            outline(0.02)
            for (a, b, r) in Self.zones {
                let q = min(r, x * 0.4, y * 0.36)
                add(HouseSolids.ellipse(a * x, b * (y - 0.03), q, q, 18), faint: true)
            }
        case .fridge, .dishwasher:
            outline(0.005)
            line(-x, y - 0.06, x, y - 0.06)
            if kind == .fridge { line(-x, -y, x, y - 0.06); line(x, -y, -x, y - 0.06) } else { line(-x, -y, x, y - 0.06) }
        case .washer, .dryer:
            outline(0.01)
            line(-x, y - 0.05, x, y - 0.05)
            // The drum behind its door.
            add(HouseSolids.ellipse(0, -0.03, x * 0.7, y * 0.7, 20), faint: kind == .washer)
            if kind == .dryer { add(HouseSolids.ellipse(0, -0.03, x * 0.45, y * 0.45, 16), faint: true) }
        case .toilet:
            let tank = min(0.2, d * 0.28), c = (-y + tank + y) / 2, r = (d - tank) / 2, rx = min(x, 0.2)
            add(HouseSolids.round(-x, -y, x, -y + tank, 0.03))
            add(HouseSolids.ellipse(0, c, rx, r, 20))
            add(HouseSolids.ellipse(0, c, rx * 0.62, r * 0.64, 20), faint: true)
        case .tub:
            outline(0.05)
            add(HouseSolids.round(-x + 0.07, -y + 0.07, x - 0.07, y - 0.07, 0.16, 5))
            add(HouseSolids.ellipse(w >= d ? -x + 0.25 : 0, w >= d ? 0 : -y + 0.25, 0.03, 0.03, 10), faint: true)
        case .shower:
            outline(0.03)
            if traits.contains(.slidingDoors) {
                line(-x, y - 0.06, w * 0.05, y - 0.06, faint: false)
                line(-w * 0.05, y - 0.03, x, y - 0.03, faint: false)
            } else {
                line(-x, y - 0.04, x, y - 0.04, faint: false)
            }
            let reach = min(0.28, x * 0.6)
            let one = headSide, ends = [(at: PlanPoint(-x, 0), inward: PlanPoint(1, 0), reach: reach), (at: PlanPoint(x, 0), inward: PlanPoint(-1, 0), reach: reach)]
            for h in traits.contains(.twoHeads) ? ends : [one] {
                let p = h.at + h.inward * h.reach
                add(HouseSolids.ellipse(p.x, p.y, 0.085, 0.085, 14), faint: true)
                line(p.x, p.y, h.at.x, h.at.y)
            }
            for side in glass {
                switch side {
                case .left: line(-x + 0.03, -y, -x + 0.03, y - 0.04, faint: false)
                case .right: line(x - 0.03, -y, x - 0.03, y - 0.04, faint: false)
                case .back: line(-x, -y + 0.03, x, -y + 0.03, faint: false)
                }
            }
            add(HouseSolids.ellipse(0, 0, 0.04, 0.04, 10), faint: true)
        case .fireplace:
            let f = y - min(0.3, d * 0.3), open = min(0.5, x * 0.5), deep = max(-y + 0.05, f - 0.45)
            outline(0.005)
            line(-x, f, x, f)
            add([PlanPoint(-open, f), PlanPoint(-open * 0.8, deep), PlanPoint(open * 0.8, deep), PlanPoint(open, f)], closed: false)
        case .screen: add(HouseSolids.rect(-x, -min(0.05, d) / 2, x, min(0.05, d) / 2))
        case .plain: outline(0.001)
        }
        return out
    }
}
