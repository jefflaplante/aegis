import CoreGraphics
import Foundation

/// The standing body from the front or the back, as shapes: every border
/// between two muscle areas is one smooth curve, and neighbours share it.
/// One half is kept and the other is its mirror image. All lengths are in
/// heights of the whole drawing, from its top left.
public final class FigureSide: @unchecked Sendable {
    public enum Name: String, Sendable { case front, back }

    struct Source: Decodable {
        struct Curve: Decodable {
            /// The areas to the left and right of it, 0 for none.
            let l: Int
            let r: Int
            /// Where it begins and ends: curves with an end in common meet.
            let a: Int
            let b: Int
            let loop: Int
            /// Pairs: from which knot to which one side stands well before
            /// the other.
            let front: [Int]
            let p: [Int]
        }
        let width: Int
        let curves: [Curve]
    }

    private struct Border {
        let l: Int, r: Int
        let whole: CGPath
        let near: [CGPath]
    }

    /// The part of the drawing to show: the middle of its top edge is at
    /// `top` heights, and it is `height` heights high.
    public struct Window: Hashable, Sendable {
        public var top: CGFloat
        public var height: CGFloat
        public init(top: CGFloat, height: CGFloat) { (self.top, self.height) = (top, height) }
        /// The figure with a little air.
        public static let whole = Window(top: 0.075, height: 0.88)
    }

    /// The area number of the mirrored half.
    private static let mirror = 126
    public let name: Name
    let width: CGFloat
    let index: Figure.Index
    private let borders: [Border]
    private let areas: [(id: Int, path: CGPath)]
    /// How much there is of an area, and how far down its middle is.
    private let extent: [Int: (size: CGFloat, middle: CGFloat)]
    /// Where an area is, on the half that is kept.
    private let bounds: [Int: CGRect]

    init(_ source: Source, name: Name, areas index: Figure.Index) {
        self.name = name
        self.index = index
        width = CGFloat(source.width) / 10000
        let curves = source.curves.map { c in
            (curve: c, points: stride(from: 0, to: c.p.count - 1, by: 2).map { CGPoint(x: CGFloat(c.p[$0]) / 10000, y: CGFloat(c.p[$0 + 1]) / 10000) })
        }
        borders = curves.map { c, points in
            let whole = CGMutablePath()
            Self.run(whole, points, loop: c.loop != 0, back: false, move: true)
            let near = stride(from: 0, to: c.front.count - 1, by: 2).compactMap { i -> CGPath? in
                let from = c.front[i], to = c.front[i + 1]
                guard from >= 0, to < points.count, from < to else { return nil }
                let path = CGMutablePath()
                Self.run(path, Array(points[from...to]), loop: false, back: false, move: true)
                return path
            }
            return Border(l: c.l, r: c.r, whole: whole, near: near)
        }

        // Every area is closed from the curves round it.
        struct Leg { let curve: Int, from: Int, to: Int, back: Bool }
        var legs: [Int: [Leg]] = [:]
        for (i, c) in source.curves.enumerated() {
            if c.l != 0 { legs[c.l, default: []].append(Leg(curve: i, from: c.a, to: c.b, back: false)) }
            if c.r != 0 { legs[c.r, default: []].append(Leg(curve: i, from: c.b, to: c.a, back: true)) }
        }
        var areas: [(id: Int, path: CGPath)] = []
        var extent: [Int: (size: CGFloat, middle: CGFloat)] = [:]
        var bounds: [Int: CGRect] = [:]
        for (id, list) in legs.sorted(by: { $0.key < $1.key }) where id != Self.mirror {
            let path = CGMutablePath()
            var used = Set<Int>()
            var size: CGFloat = 0, sum: CGFloat = 0
            for first in list.indices where !used.contains(first) {
                var next: Int? = first
                var outline: [CGPoint] = []
                while let i = next {
                    used.insert(i)
                    let leg = list[i], c = curves[leg.curve]
                    Self.run(path, c.points, loop: c.curve.loop != 0, back: leg.back, move: outline.isEmpty)
                    outline += leg.back ? c.points.reversed() : c.points
                    next = list.indices.first { !used.contains($0) && list[$0].from == leg.to }
                }
                path.closeSubpath()
                let (area, middle) = Self.measure(outline)
                size += area
                sum += area * middle
            }
            areas.append((id, path))
            bounds[id] = path.boundingBoxOfPath
            extent[id] = (abs(size), size == 0 ? 0 : sum / size)
        }
        self.areas = areas
        self.extent = extent
        self.bounds = bounds
    }

    /// A smooth curve through the knots.
    private static func run(_ path: CGMutablePath, _ p: [CGPoint], loop: Bool, back: Bool, move: Bool) {
        let n = p.count - 1
        guard n > 0 else { return }
        func knot(_ i: Int) -> CGPoint {
            let i = back ? n - i : i
            return loop ? p[((i % n) + n) % n] : p[max(0, min(n, i))]
        }
        if move { path.move(to: knot(0)) }
        for i in 0..<n {
            let a = knot(i - 1), b = knot(i), c = knot(i + 1), d = knot(i + 2)
            path.addCurve(
                to: c, control1: CGPoint(x: b.x + (c.x - a.x) / 6, y: b.y + (c.y - a.y) / 6),
                control2: CGPoint(x: c.x - (d.x - b.x) / 6, y: c.y - (d.y - b.y) / 6))
        }
    }

    private static func measure(_ p: [CGPoint]) -> (area: CGFloat, middle: CGFloat) {
        var area: CGFloat = 0, sum: CGFloat = 0
        for i in p.indices {
            let a = p[i], b = p[(i + 1) % p.count], cross = a.x * b.y - b.x * a.y
            area += cross / 2
            sum += cross * (a.y + b.y) / 6
        }
        return (area, area == 0 ? 0 : sum / area)
    }

    // MARK: What to show

    /// How much of the lit muscles this side has, and their middle.
    func lit(_ work: FigureWork) -> (size: CGFloat, middle: CGFloat) {
        func measure(_ names: Set<String>) -> (size: CGFloat, middle: CGFloat) {
            var size: CGFloat = 0, sum: CGFloat = 0
            for id in Set(names.flatMap(index.numbers)) {
                guard let e = extent[id] else { continue }
                size += e.size
                sum += e.size * e.middle
            }
            return (size, size == 0 ? 0 : sum / size)
        }
        let main = measure(work.main)
        return main.size > 0 ? main : (0, measure(work.also).middle)
    }

    /// A part as high as this with the main muscles in its middle, kept on
    /// the body.
    public func window(for work: FigureWork, height: CGFloat) -> Window {
        let middle = lit(work).middle
        let top = Window.whole.top, bottom = top + Window.whole.height
        guard height < bottom - top, middle > 0 else { return Window(top: top, height: min(height, bottom - top)) }
        return Window(top: min(max(middle - height / 2, top), bottom - height), height: height)
    }

    /// A square close around the main muscles, both sides of the body in
    /// it: they fill it but for a margin, and a small one keeps enough of
    /// what is round it to be known by. For a square drawing.
    public func closeUp(of work: FigureWork) -> Window {
        let all = Set(work.main.flatMap(index.numbers)).compactMap { bounds[$0] }
        guard let first = all.first else { return .whole }
        let box = all.dropFirst().reduce(first) { $0.union($1) }
        let across = 2 * max(width / 2 - box.minX, box.maxX - width / 2)
        let side = max(max(across, box.height) * 1.25, 0.2)
        return Window(top: box.midY - side / 2, height: side)
    }

    // MARK: Drawing

    /// The drawing at a size in pixels. `scale` is how many pixels a point
    /// has: lines keep their width on every screen.
    public func image(_ work: FigureWork, window: Window, pixels: CGSize, scale: CGFloat) -> CGImage? {
        let w = Int(pixels.width.rounded()), h = Int(pixels.height.rounded())
        guard w > 0, h > 0, w <= 4096, h <= 4096, window.height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let c = CGContext(
                data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        // One height of the drawing, in pixels.
        let k = CGFloat(h) / window.height
        // Thinner on a small drawing, but never lost.
        let pen = max(0.7, 1.6 * (k / scale / 560).squareRoot()) * scale / k
        let jobs = work.table(index)
        c.translateBy(x: CGFloat(w) / 2, y: CGFloat(h))
        c.scaleBy(x: k, y: -k)
        c.translateBy(x: -width / 2, y: -window.top)
        c.setLineJoin(.round)
        c.setLineCap(.round)
        for flip in [false, true] {
            c.saveGState()
            if flip {
                c.translateBy(x: width, y: 0)
                c.scaleBy(x: -1, y: 1)
            }
            // A hair over the middle, so the halves leave no seam.
            c.clip(to: CGRect(x: -width, y: -1, width: width * 1.5 + 0.5 / k, height: 3))
            ink(c, jobs, work.heats(index), pen: pen, glow: k * 14 / 560)
            c.restoreGState()
        }
        return c.makeImage()
    }

    private func ink(_ c: CGContext, _ jobs: [UInt8], _ heats: [CGFloat]?, pen: CGFloat, glow: CGFloat) {
        for job in 0..<3 {
            for area in areas where jobs[area.id] == UInt8(job) {
                let heat = job > 0 ? heats?[area.id] : nil
                let (top, bottom) = heat.map { FigureColor.fill(heat: $0, main: job == 2) } ?? FigureColor.fill[job]
                if job == 2 {
                    c.saveGState()
                    c.setShadow(offset: .zero, blur: glow, color: heat.map(FigureColor.glow(heat:)) ?? FigureColor.glow)
                    c.setFillColor(top)
                    c.addPath(area.path)
                    c.fillPath(using: .evenOdd)
                    c.restoreGState()
                }
                c.saveGState()
                c.addPath(area.path)
                c.clip(using: .evenOdd)
                if let shade = CGGradient(colorsSpace: nil, colors: [top, bottom] as CFArray, locations: [0, 1]) {
                    c.drawLinearGradient(
                        shade, start: CGPoint(x: 0, y: 0.1), end: CGPoint(x: width * 0.35, y: 0.9),
                        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                }
                c.restoreGState()
            }
        }
        // Faint borders first, then the outlines, then the working muscles.
        var lines: [[CGPath]] = [[], [], [], []]
        var warm: [(heat: CGFloat, main: Bool, path: CGPath)] = []
        for border in borders {
            if border.l == Self.mirror || border.r == Self.mirror {
                let other = border.l + border.r - Self.mirror
                if other <= 0 || other >= 90 || index.whole.contains(other) { continue }
            }
            let job = Int(max(jobs[border.l], jobs[border.r]))
            if let heats, job > 0 {
                let side = heats[border.l] > heats[border.r] ? border.l : border.r
                warm.append((heats[side], jobs[side] == 2, border.whole))
            } else if job > 0 {
                lines[job + 1].append(border.whole)
            } else if border.l == 0 || border.r == 0 {
                lines[1].append(border.whole)
            } else {
                lines[0].append(border.whole)
                lines[1] += border.near
            }
        }
        for (i, paths) in lines.enumerated() where !paths.isEmpty {
            c.saveGState()
            c.setAlpha(i == 0 ? 0.38 : 1)
            c.setStrokeColor(FigureColor.line[max(0, i - 1)])
            c.setLineWidth(i == 0 ? pen * 0.75 : pen)
            for path in paths { c.addPath(path) }
            c.strokePath()
            c.restoreGState()
        }
        // The brightest last: a border is the more worked side's.
        c.setLineWidth(pen)
        for line in warm.sorted(by: { $0.heat < $1.heat }) {
            c.setStrokeColor(FigureColor.line(heat: line.heat, main: line.main))
            c.addPath(line.path)
            c.strokePath()
        }
    }
}

extension ExerciseGuide {
    /// The side that shows more of the main muscles.
    public func side(for work: FigureWork) -> FigureSide {
        back.lit(work).size > front.lit(work).size ? back : front
    }
}

/// The colours of the figure: not at work, working beside, at work. And a
/// ramp of each from little to much, for a routine.
public enum FigureColor {
    static func srgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }

    static let fills: [(UInt32, UInt32)] = [(0x122230, 0x0A1520), (0x3D4877, 0x2B3358), (0x3A9FB8, 0x23707F)]
    static let lines: [UInt32] = [0x4D7690, 0x93A9FF, 0xB4F3FF]
    static let fill = fills.map { (srgb($0.0), srgb($0.1)) }
    static let line = lines.map { srgb($0) }
    static let glow = srgb(0x5BE1FF, 0.53)

    /// From a muscle with hardly a set to the one with the most. Even the
    /// first is plainly lit beside one that is not worked.
    private static let main: [UInt32] = [0x17465A, 0x2A8BA6, 0x74E8FF]
    private static let also: [UInt32] = [0x2A3260, 0x5563A8, 0xA3B5FF]

    private static func mix(_ colors: [UInt32], _ t: CGFloat, alpha: CGFloat = 1, shade: CGFloat = 1) -> CGColor {
        let at = min(max(t, 0), 1) * CGFloat(colors.count - 1), i = min(Int(at), colors.count - 2), part = at - CGFloat(i)
        func channel(_ shift: UInt32) -> CGFloat {
            let a = CGFloat(colors[i] >> shift & 255), b = CGFloat(colors[i + 1] >> shift & 255)
            return (a + (b - a) * part) / 255 * shade
        }
        return CGColor(srgbRed: channel(16), green: channel(8), blue: channel(0), alpha: alpha)
    }

    /// The colour of a muscle on the ramp, for a key beside the drawing.
    public static func heat(_ t: Double, main isMain: Bool) -> CGColor { mix(isMain ? main : also, CGFloat(t)) }
    static func fill(heat t: CGFloat, main isMain: Bool) -> (CGColor, CGColor) {
        let ramp = isMain ? main : also
        return (mix(ramp, t), mix(ramp, t, shade: 0.72))
    }
    static func line(heat t: CGFloat, main isMain: Bool) -> CGColor {
        mix(isMain ? [0x5C9DB5, 0x9CE6F7, 0xE6FBFF] : [0x6C7BBD, 0x9DAEF5, 0xDCE3FF], t)
    }
    static func glow(heat t: CGFloat) -> CGColor { srgb(0x5BE1FF, 0.7 * t * t) }
}
