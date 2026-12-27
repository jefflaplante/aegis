import AegisDesign
import AegisCore
import SwiftUI

// Data marks drawn directly on a Canvas: sparkline, chart, topology graph
// and free-form vector paths.

private func bounds(of series: [[Double]]) -> (low: Double, high: Double) {
    let all = series.flatMap { $0 }
    guard let low = all.min(), let high = all.max() else { return (0, 1) }
    if low == high { return (low - 1, high + 1) }
    return (low, high)
}

/// Builds a polyline through `values`, scaled to `rect`.
private func linePath(_ values: [Double], in rect: CGRect, low: Double, high: Double) -> Path {
    var path = Path()
    guard values.count > 1 else {
        if let only = values.first {
            let y = rect.maxY - CGFloat((only - low) / (high - low)) * rect.height
            path.move(to: CGPoint(x: rect.minX, y: y))
            path.addLine(to: CGPoint(x: rect.maxX, y: y))
        }
        return path
    }
    let step = rect.width / CGFloat(values.count - 1)
    for (index, value) in values.enumerated() {
        let point = CGPoint(
            x: rect.minX + CGFloat(index) * step,
            y: rect.maxY - CGFloat((value - low) / (high - low)) * rect.height)
        if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
    }
    return path
}

private func areaPath(under line: Path, in rect: CGRect) -> Path {
    var area = line
    area.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
    area.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
    area.closeSubpath()
    return area
}

public struct SparkNodeView: View {
    let node: SceneNode

    public init(node: SceneNode) {
        self.node = node
    }

    public var body: some View {
        let values = node.numbers("values")
        let tint = Theme.mark(node.tone)
        // `sig_digits` rounds the latest value as text; the line is exact.
        let latest = values.last.map { SceneFormat.number($0, sigDigits: SceneFormat.sigDigits(node)) }
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                if let label = node.string("label") { HUDLabel(text: label) }
                Spacer()
                if let latest {
                    Text(latest).font(Theme.mono(11)).foregroundStyle(tint)
                }
            }
            Canvas { context, size in
                let rect = CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 3)
                let range = bounds(of: [values])
                let line = linePath(values, in: rect, low: range.low, high: range.high)
                context.fill(
                    areaPath(under: line, in: rect),
                    with: .linearGradient(
                        Gradient(colors: [tint.opacity(0.28), .clear]),
                        startPoint: CGPoint(x: 0, y: rect.minY), endPoint: CGPoint(x: 0, y: rect.maxY)))
                context.stroke(line, with: .color(tint), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
            }
            .frame(height: 34)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(node.string("label") ?? "Trend")
        .accessibilityValue(latest ?? "No data")
    }
}

struct ChartView: View {
    let node: SceneNode

    private struct Series {
        let name: String?
        let values: [Double]
        let tint: Color
        /// A "range" chart's low to high by point (HealthScene.swift).
        var band = ChartHealth.Band(low: [], high: [], middle: [])
    }

    private var series: [Series] {
        let palette: [Color] = [Theme.accent, Theme.info, Theme.ok, Theme.warn, Theme.crit]
        return node.objects("series").enumerated().map { index, raw -> Series in
            let tone = raw["tone"]?.stringValue.flatMap(Tone.init(rawValue:))
            return Series(
                name: raw["name"]?.stringValue,
                values: raw["values"]?.arrayValue?.compactMap(\.numberValue) ?? [],
                tint: tone == nil ? palette[index % palette.count] : Theme.mark(tone),
                band: ChartHealth.band(raw))
        }
    }

    var body: some View {
        let all = series
        // Dots, a kind per series, one point brought out, the axis and the
        // legend left out (`surface.rich.v1`, AegisCore/RichScene.swift).
        let rich = RichChart(node)
        let labels = rich.axis ? node.strings("x_labels") : []
        let ranged = rich.ranged
        let reference = ChartHealth.reference(node)
        // Bars on top of each other, and a second line drawn as a warning
        // (`surface.bars.v1`, AegisCore/BarsScene.swift).
        let stacked = BarsScene.stacked(node)
        let pieces = stacked ? BarsScene.stack(all.map(\.values)) : []
        let limit = BarsScene.limit(node)
        let range = ChartHealth.scale(
            bands: ranged ? all.map(\.band) : [],
            lines: (ranged ? [] : stacked ? [BarsScene.totals(all.map(\.values))] : all.map(\.values)) + (limit.map { [[$0.value]] } ?? []),
            reference: reference)
        // Bars read from zero; lines read from their own range.
        let low = rich.hasBars ? min(0, range.low) : range.low
        let high = range.high
        // Where the axis labels stand, and what lines up under them.
        let gutter: CGFloat = rich.axis ? Theme.scaled(34) + 6 : 0

        VStack(alignment: .leading, spacing: 8) {
            if rich.legend || node.string("title") != nil {
                HStack(spacing: 14) {
                    if let title = node.string("title") { HUDLabel(text: title, color: Theme.text.opacity(0.85)) }
                    Spacer()
                    if rich.legend {
                        ForEach(Array(all.enumerated()), id: \.offset) { _, item in
                            if let name = item.name {
                                HStack(spacing: 5) {
                                    Rectangle().fill(item.tint).frame(width: 8, height: 2)
                                    HUDLabel(text: name, size: 9)
                                }
                            }
                        }
                    }
                }
            }
            HStack(alignment: .top, spacing: 6) {
                if rich.axis {
                    VStack(alignment: .trailing) {
                        Text(sceneNumber(high)).font(Theme.mono(9)).foregroundStyle(Theme.faint)
                        Spacer()
                        Text(sceneNumber(low)).font(Theme.mono(9)).foregroundStyle(Theme.faint)
                    }
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(width: gutter - 6)
                }
                Canvas { context, size in
                    let rect = CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 4)
                    if rich.axis {
                        var rules = Path()
                        for index in 0...4 {
                            let y = rect.minY + rect.height * CGFloat(index) / 4
                            rules.move(to: CGPoint(x: rect.minX, y: y))
                            rules.addLine(to: CGPoint(x: rect.maxX, y: y))
                        }
                        context.stroke(rules, with: .color(Theme.line.opacity(0.7)), style: StrokeStyle(lineWidth: 0.5, dash: [2, 4]))
                    }

                    // The reference line, over the marks whichever way they
                    // were drawn: dashed, edge to edge.
                    defer {
                        for (line, color) in [(reference, Theme.text.opacity(0.7)), (limit, Theme.warn)] {
                            guard let line, high > low else { continue }
                            let y = rect.maxY - CGFloat((line.value - low) / (high - low)) * rect.height
                            var rule = Path()
                            rule.move(to: CGPoint(x: rect.minX, y: y))
                            rule.addLine(to: CGPoint(x: rect.maxX, y: y))
                            context.stroke(rule, with: .color(color), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                        }
                    }

                    if ranged {
                        // One bar per point from its low to its high, and
                        // a dot at the middle.
                        let points = all.map(\.band.low.count).max() ?? 0
                        guard points > 0, high > low else { return }
                        let slot = rect.width / CGFloat(points)
                        let width = max(2, min(8, slot * 0.5 / CGFloat(max(1, all.count))))
                        func y(_ value: Double) -> CGFloat { rect.maxY - CGFloat((value - low) / (high - low)) * rect.height }
                        for (seriesIndex, item) in all.enumerated() {
                            for index in item.band.low.indices {
                                let x = rect.minX + (CGFloat(index) + 0.5) * slot
                                    + (CGFloat(seriesIndex) - CGFloat(all.count - 1) / 2) * (width + 1)
                                let top = y(item.band.high[index]), bottom = y(item.band.low[index])
                                // A point whose low is its high still shows.
                                let bar = CGRect(x: x - width / 2, y: top, width: width, height: max(2, bottom - top))
                                let strength = rich.strength(index)
                                context.fill(Path(roundedRect: bar, cornerRadius: width / 2), with: .color(item.tint.opacity(0.45 * strength)))
                                if index < item.band.middle.count {
                                    let dot = CGRect(x: x - width / 2 - 0.5, y: y(item.band.middle[index]) - width / 2 - 0.5, width: width + 1, height: width + 1)
                                    context.fill(Path(ellipseIn: dot), with: .color(item.tint.opacity(strength)))
                                }
                            }
                        }
                    } else {
                        // Each series its own way: bars first, so lines
                        // and dots lie over them.
                        let slots = all.map(\.values.count).max() ?? 0
                        guard slots > 0, high > low else { return }
                        func y(_ value: Double) -> CGFloat { rect.maxY - CGFloat((value - low) / (high - low)) * rect.height }
                        func x(_ index: Int, of count: Int) -> CGFloat {
                            rect.minX + CGFloat(rich.position(index, count: count, slots: slots)) * rect.width
                        }
                        let groupWidth = rect.width / CGFloat(slots)
                        let zeroY = y(0)
                        for (seriesIndex, item) in all.enumerated() where rich.marks[seriesIndex] == .bar {
                            let (place, count) = stacked ? (0, 1) : rich.barPlace(seriesIndex)
                            let barWidth = max(1, (groupWidth * 0.7) / CGFloat(count))
                            for (index, value) in item.values.enumerated() {
                                let left = rect.minX + CGFloat(index) * groupWidth + groupWidth * 0.15 + CGFloat(place) * barWidth
                                let top = stacked ? y(pieces[seriesIndex][index].to) : y(value)
                                let foot = stacked ? y(pieces[seriesIndex][index].from) : zeroY
                                let bar = CGRect(x: left, y: min(top, foot), width: max(1, barWidth - 1), height: abs(foot - top))
                                let strength = rich.highlight == nil ? 0.85 : rich.strength(index)
                                context.fill(Path(bar), with: .color(item.tint.opacity(strength)))
                            }
                        }
                        for (seriesIndex, item) in all.enumerated() {
                            let mark = rich.marks[seriesIndex]
                            guard mark == .line || mark == .area else { continue }
                            // With bars on the chart a line runs through
                            // the middles of their slots.
                            let line = rich.hasBars
                                ? Path { path in
                                    for (index, value) in item.values.enumerated() {
                                        let point = CGPoint(x: x(index, of: item.values.count), y: y(value))
                                        if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                                    }
                                }
                                : linePath(item.values, in: rect, low: low, high: high)
                            // A line is one mark: with a point brought out
                            // it steps back whole, and that point is dotted.
                            let strength = rich.highlight == nil ? 1 : RichChart.quiet + 0.2
                            if mark == .area {
                                context.fill(
                                    areaPath(under: line, in: rect),
                                    with: .linearGradient(
                                        Gradient(colors: [item.tint.opacity(0.25 * strength), .clear]),
                                        startPoint: CGPoint(x: 0, y: rect.minY), endPoint: CGPoint(x: 0, y: rect.maxY)))
                            }
                            context.drawLayer { layer in
                                layer.addFilter(.shadow(color: item.tint.opacity(0.6 * strength), radius: 4))
                                layer.stroke(line, with: .color(item.tint.opacity(strength)), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
                            }
                            if let index = rich.highlight, index < item.values.count, item.values.count > 1 {
                                let point = CGPoint(x: x(index, of: item.values.count), y: y(item.values[index]))
                                context.fill(Path(ellipseIn: CGRect(x: point.x - 3.5, y: point.y - 3.5, width: 7, height: 7)), with: .color(item.tint))
                            }
                        }
                        for (seriesIndex, item) in all.enumerated() where rich.marks[seriesIndex] == .dots {
                            for (index, value) in item.values.enumerated() {
                                // Kept inside the chart at its two ends.
                                let center = CGPoint(
                                    x: min(rect.maxX - 3, max(rect.minX + 3, x(index, of: item.values.count))),
                                    y: min(rect.maxY - 3, max(rect.minY + 3, y(value))))
                                let dot = Path(ellipseIn: CGRect(x: center.x - 3, y: center.y - 3, width: 6, height: 6))
                                // On a bar of its own colour a dot would be lost.
                                context.stroke(dot, with: .color(Theme.void.opacity(0.9)), lineWidth: 1.5)
                                context.fill(dot, with: .color(item.tint.opacity(rich.strength(index))))
                            }
                        }
                    }
                }
                // Without its axis a chart is a small one, in a row of a tile.
                .frame(minHeight: rich.axis ? 120 : 56, idealHeight: rich.axis ? 160 : 84, maxHeight: 220)
            }
            if reference?.label != nil || limit?.label != nil {
                HStack(spacing: 14) {
                    if let label = reference?.label {
                        HStack(spacing: 5) {
                            Rectangle().fill(Theme.text.opacity(0.55)).frame(width: 10, height: 1)
                            HUDLabel(text: label, size: 9)
                        }
                    }
                    if let label = limit?.label {
                        HStack(spacing: 5) {
                            Rectangle().fill(Theme.warn).frame(width: 10, height: 1)
                            HUDLabel(text: label, size: 9)
                        }
                    }
                }
                .padding(.leading, gutter)
            }
            if !labels.isEmpty {
                HStack {
                    ForEach(Array(thinned(labels).enumerated()), id: \.offset) { index, label in
                        if index > 0 { Spacer(minLength: 2) }
                        Text(label).font(Theme.mono(9)).foregroundStyle(Theme.faint).lineLimit(TextSize.lines)
                    }
                }
                .padding(.leading, Theme.scaled(34) + 6)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(node.string("title") ?? "Chart")
        .accessibilityValue(
            "\(all.count) series, from \(sceneNumber(low)) to \(sceneNumber(high))"
                + (reference.map { ". \($0.label ?? "Reference") at \(sceneNumber($0.value))" } ?? "")
                + (limit.map { ". \($0.label ?? "Limit") at \(sceneNumber($0.value))" } ?? ""))
    }

    /// Keeps at most seven evenly spaced axis labels.
    private func thinned(_ labels: [String]) -> [String] {
        guard labels.count > 7 else { return labels }
        return (0..<7).map { labels[$0 * (labels.count - 1) / 6] }
    }
}

/// Topology: nodes on a ring, edges as chords. Simple and stable, which
/// matters more than optimal layout when the picture updates live.
struct GraphView: View {
    let node: SceneNode

    var body: some View {
        let nodes = node.objects("nodes")
        let edges = node.objects("edges")
        Canvas { context, size in
            guard !nodes.isEmpty else { return }
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = max(10, min(size.width, size.height) / 2 - 46)
            var positions: [String: CGPoint] = [:]
            for (index, item) in nodes.enumerated() {
                guard let id = item["id"]?.stringValue else { continue }
                if nodes.count == 1 {
                    positions[id] = center
                } else {
                    let angle = Double(index) / Double(nodes.count) * 2 * .pi - .pi / 2
                    positions[id] = CGPoint(x: center.x + radius * CGFloat(cos(angle)), y: center.y + radius * CGFloat(sin(angle)))
                }
            }
            for edge in edges {
                guard let from = edge["from"]?.stringValue, let to = edge["to"]?.stringValue,
                      let a = positions[from], let b = positions[to] else { continue }
                let tint = Theme.mark(edge["tone"]?.stringValue.flatMap(Tone.init(rawValue:)))
                var path = Path()
                path.move(to: a)
                // Bend toward the center so chords do not pile up on the rim.
                path.addQuadCurve(to: b, control: CGPoint(x: (a.x + b.x + center.x) / 3, y: (a.y + b.y + center.y) / 3))
                context.stroke(path, with: .color(tint.opacity(0.45)), lineWidth: 1)
                if let label = edge["label"]?.stringValue {
                    let x: CGFloat = (a.x + b.x) * 0.4 + center.x * 0.2
                    let y: CGFloat = (a.y + b.y) * 0.4 + center.y * 0.2
                    let mid = CGPoint(x: x, y: y)
                    context.draw(Text(label).font(Theme.mono(9)).foregroundColor(Theme.dim), at: mid)
                }
            }
            for item in nodes {
                guard let id = item["id"]?.stringValue, let point = positions[id] else { continue }
                let tint = Theme.mark(item["tone"]?.stringValue.flatMap(Tone.init(rawValue:)))
                let box = CGRect(x: point.x - 6, y: point.y - 6, width: 12, height: 12)
                let diamond = Path(box).applying(
                    CGAffineTransform(translationX: point.x, y: point.y)
                        .rotated(by: .pi / 4)
                        .translatedBy(x: -point.x, y: -point.y))
                context.drawLayer { layer in
                    layer.addFilter(.shadow(color: tint.opacity(0.8), radius: 6))
                    layer.fill(diamond, with: .color(Theme.void))
                    layer.stroke(diamond, with: .color(tint), lineWidth: 1.5)
                }
                let title = item["label"]?.stringValue ?? id
                let below = point.y >= center.y
                context.draw(
                    Text(title).font(Theme.label(10)).foregroundColor(Theme.text),
                    at: CGPoint(x: point.x, y: point.y + (below ? 18 : -18)))
            }
        }
        .frame(minHeight: 220, idealHeight: 300, maxHeight: 420)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Graph with \(nodes.count) nodes and \(edges.count) connections")
    }
}

/// Free-form vector drawing from SVG-style path data, fitted to the view.
struct PathNodeView: View {
    let node: SceneNode

    var body: some View {
        let width = max(1, node.number("width") ?? 100)
        let height = max(1, node.number("height") ?? 100)
        let shapes = node.objects("shapes")
        Canvas { context, size in
            let scale = min(size.width / CGFloat(width), size.height / CGFloat(height))
            let offsetX = (size.width - CGFloat(width) * scale) / 2
            let offsetY = (size.height - CGFloat(height) * scale) / 2
            let transform = CGAffineTransform(translationX: offsetX, y: offsetY).scaledBy(x: scale, y: scale)
            for shape in shapes {
                guard let d = shape["d"]?.stringValue else { continue }
                let path = Self.path(from: PathParser.parse(d)).applying(transform)
                let opacity = shape["opacity"]?.numberValue ?? 1
                if let fill = shape["fill"]?.stringValue.flatMap(Tone.init(rawValue:)) {
                    context.fill(path, with: .color(Theme.mark(fill).opacity(0.25 * opacity)))
                }
                let stroke = shape["stroke"]?.stringValue.flatMap(Tone.init(rawValue:))
                if stroke != nil || shape["fill"] == nil {
                    let lineWidth = CGFloat(shape["line_width"]?.numberValue ?? 1.5)
                    context.stroke(
                        path, with: .color(Theme.mark(stroke).opacity(opacity)),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
                }
            }
        }
        .aspectRatio(CGFloat(width / height), contentMode: .fit)
        .frame(maxHeight: 420)
        .accessibilityHidden(true)
    }

    private static func path(from commands: [PathCommand]) -> Path {
        var path = Path()
        for command in commands {
            switch command {
            case .move(let x, let y):
                path.move(to: CGPoint(x: x, y: y))
            case .line(let x, let y):
                path.addLine(to: CGPoint(x: x, y: y))
            case .quad(let cx, let cy, let x, let y):
                path.addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: cx, y: cy))
            case .cubic(let c1x, let c1y, let c2x, let c2y, let x, let y):
                path.addCurve(
                    to: CGPoint(x: x, y: y),
                    control1: CGPoint(x: c1x, y: c1y), control2: CGPoint(x: c2x, y: c2y))
            case .close:
                path.closeSubpath()
            }
        }
        return path
    }
}

/// The thin bar under a list row's text: its parts one after the other on
/// a quiet track, and ticks across it. Spoken with its row.
struct ListBarView: View {
    let bar: ListBar

    var body: some View {
        Canvas { context, size in
            let track = CGRect(x: 0, y: 2, width: size.width, height: size.height - 4)
            context.fill(Path(roundedRect: track, cornerRadius: track.height / 2), with: .color(Theme.line.opacity(0.7)))
            context.drawLayer { layer in
                layer.clip(to: Path(roundedRect: track, cornerRadius: track.height / 2))
                var x: CGFloat = 0
                for part in bar.parts {
                    let width = CGFloat(part.value) * size.width
                    layer.fill(Path(CGRect(x: x, y: track.minY, width: width, height: track.height)), with: .color(Theme.mark(part.tone)))
                    x += width
                }
            }
            for mark in bar.marks {
                // Kept inside the bar at its two ends.
                let x = min(size.width - 1.5, max(0, CGFloat(mark.at) * size.width - 0.75))
                context.fill(
                    Path(CGRect(x: x, y: 0, width: 1.5, height: size.height)),
                    with: .color(mark.tone == nil ? Theme.text : Theme.mark(mark.tone)))
            }
        }
        .frame(height: 9)
        .accessibilityHidden(true)
    }
}
