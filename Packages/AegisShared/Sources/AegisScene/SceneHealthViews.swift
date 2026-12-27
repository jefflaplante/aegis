import AegisDesign
import AegisCore
import SwiftUI

// The nodes a health page adds (HealthScene.swift): goal rings, and
// stretches of time on lanes. Range charts and the reference line are in
// ChartView (SceneCharts.swift).

/// One to three concentric rings, outermost first, with what each one
/// stands for beside them, or under them where the tile is too narrow.
struct RingsView: View {
    let node: SceneNode

    var body: some View {
        let _ = HangTrail.shared.drawn("RingsView")
        let spec = RingsSpec(node)
        Group {
            if spec.small {
                dial(spec, side: Theme.scaled(64), stroke: 6)
            } else {
                // The legend beside the rings where there is room for both.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 20) {
                        dial(spec, side: Theme.scaled(Self.side), stroke: Self.stroke)
                        legend(spec).fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 0)
                    }
                    VStack(alignment: .center, spacing: 14) {
                        dial(spec, side: Theme.scaled(Self.side), stroke: Self.stroke)
                        legend(spec).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: spec.small ? .center : .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Rings")
        .accessibilityValue(spec.spoken)
    }

    /// The full-size dial: the tile's main feature.
    private static let side: CGFloat = 156
    private static let stroke: CGFloat = 15

    private func dial(_ spec: RingsSpec, side: CGFloat, stroke: CGFloat) -> some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let gap: CGFloat = stroke > 8 ? 4 : 3
            for (index, ring) in spec.rings.enumerated() {
                let radius = min(size.width, size.height) / 2 - stroke / 2 - 3 - CGFloat(index) * (stroke + gap)
                guard radius > stroke / 2 else { continue }
                let tint = Theme.mark(ring.tone)
                var track = Path()
                track.addArc(center: center, radius: radius, startAngle: .degrees(0), endAngle: .degrees(360), clockwise: false)
                context.stroke(track, with: .color(tint.opacity(0.16)), lineWidth: stroke)
                guard ring.turns > 0 else { continue }
                let end = -90 + 360 * min(1, ring.turns)
                var arc = Path()
                arc.addArc(center: center, radius: radius, startAngle: .degrees(-90), endAngle: .degrees(end), clockwise: false)
                // Deeper where it starts, full where it ends: the ring
                // reads as going round.
                let shade = Gradient(colors: [tint.opacity(0.55), tint])
                // Turned back by the round cap, so the cap at the start is
                // not painted with the colour of the end.
                let lead = Double(stroke / 2 / radius) * 180 / .pi + 1
                context.drawLayer { layer in
                    layer.addFilter(.shadow(color: tint.opacity(0.55), radius: stroke > 8 ? 6 : 4))
                    layer.stroke(
                        arc,
                        with: .conicGradient(shade, center: center, angle: .degrees(-90 - lead)),
                        style: StrokeStyle(lineWidth: stroke, lineCap: .round))
                }
                // Past the goal: the second time round, brighter and thinner.
                if ring.turns > 1 {
                    var again = Path()
                    again.addArc(
                        center: center, radius: radius, startAngle: .degrees(-90),
                        endAngle: .degrees(-90 + 360 * (ring.turns - 1)), clockwise: false)
                    context.stroke(again, with: .color(Theme.text.opacity(0.85)), style: StrokeStyle(lineWidth: stroke * 0.35, lineCap: .round))
                }
            }
        }
        // A fixed square, as for a gauge: a flexible one drifts.
        .frame(width: side, height: side)
    }

    /// One row for each ring: its icon in its colour, its name, then the
    /// value large with the goal after it.
    private func legend(_ spec: RingsSpec) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(spec.rings.enumerated()), id: \.offset) { _, ring in
                let tint = Theme.mark(ring.tone)
                HStack(alignment: .center, spacing: 10) {
                    Group {
                        if let symbol = ring.symbol {
                            Image(systemName: symbol).font(.system(size: Theme.scaled(15), weight: .semibold)).foregroundStyle(tint)
                        } else {
                            Circle().fill(tint).frame(width: 8, height: 8)
                        }
                    }
                    .frame(width: Theme.scaled(30), height: Theme.scaled(30))
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(tint.opacity(0.14)))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(tint.opacity(0.35), lineWidth: 1))
                    VStack(alignment: .leading, spacing: 1) {
                        HUDLabel(text: ring.label, size: 9)
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text(SceneFormat.number(ring.value)).font(Theme.display(22)).foregroundStyle(tint).monospacedDigit()
                            Text(ring.against).font(Theme.mono(11)).foregroundStyle(Theme.dim)
                        }
                        .lineLimit(TextSize.lines)
                    }
                }
            }
        }
    }
}

/// Stretches of time on labelled lanes, with tick labels spread under the
/// axis. Display only.
struct SpansView: View {
    let node: SceneNode

    var body: some View {
        let _ = HangTrail.shared.drawn("SpansView")
        let spec = SpansSpec(node)
        let laneHeight = Theme.scaled(16)
        let labelWidth = Theme.scaled(52)
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(spec.lanes.enumerated()), id: \.offset) { _, lane in
                HStack(spacing: 8) {
                    HUDLabel(text: lane.label, size: 9).frame(width: labelWidth, alignment: .leading)
                    Canvas { context, size in
                        let tint = Theme.mark(lane.tone)
                        var rule = Path()
                        rule.move(to: CGPoint(x: 0, y: size.height / 2))
                        rule.addLine(to: CGPoint(x: size.width, y: size.height / 2))
                        context.stroke(rule, with: .color(Theme.line.opacity(0.7)), style: StrokeStyle(lineWidth: 0.5, dash: [2, 4]))
                        for bar in lane.bars {
                            // A stretch too short to see still gets a sliver.
                            let width = max(1.5, CGFloat(bar.upperBound - bar.lowerBound) * size.width)
                            let rect = CGRect(x: CGFloat(bar.lowerBound) * size.width, y: 2, width: width, height: size.height - 4)
                            context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(tint.opacity(0.85)))
                        }
                    }
                    .frame(height: laneHeight)
                }
            }
            if !spec.ticks.isEmpty {
                // The first label sits at the start of the axis and the
                // last at its end.
                HStack(spacing: 0) {
                    ForEach(Array(spec.ticks.enumerated()), id: \.offset) { index, tick in
                        if index > 0 { Spacer(minLength: 2) }
                        Text(tick).font(Theme.mono(9)).foregroundStyle(Theme.faint).lineLimit(TextSize.lines)
                    }
                    if spec.ticks.count == 1 { Spacer(minLength: 0) }
                }
                .padding(.leading, labelWidth + 8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Time by lane")
        .accessibilityValue(spec.spoken)
    }
}
