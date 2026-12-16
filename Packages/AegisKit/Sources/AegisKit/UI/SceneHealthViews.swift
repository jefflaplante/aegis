import AegisCore
import SwiftUI

// The nodes a health page adds (HealthScene.swift): goal rings, and
// stretches of time on lanes. Range charts and the reference line are in
// ChartView (SceneCharts.swift).

/// One to three concentric rings, outermost first, with what each one
/// stands for beside them.
struct RingsView: View {
    let node: SceneNode

    var body: some View {
        let spec = RingsSpec(node)
        let side = Theme.scaled(spec.small ? 64 : 112)
        let stroke: CGFloat = spec.small ? 6 : 10
        HStack(alignment: .center, spacing: 16) {
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                for (index, ring) in spec.rings.enumerated() {
                    let radius = min(size.width, size.height) / 2 - stroke / 2 - 2 - CGFloat(index) * (stroke + 3)
                    guard radius > stroke / 2 else { continue }
                    let tint = Theme.mark(ring.tone)
                    var track = Path()
                    track.addArc(center: center, radius: radius, startAngle: .degrees(0), endAngle: .degrees(360), clockwise: false)
                    context.stroke(track, with: .color(tint.opacity(0.18)), lineWidth: stroke)
                    guard ring.turns > 0 else { continue }
                    var arc = Path()
                    arc.addArc(
                        center: center, radius: radius, startAngle: .degrees(-90),
                        endAngle: .degrees(-90 + 360 * min(1, ring.turns)), clockwise: false)
                    context.drawLayer { layer in
                        layer.addFilter(.shadow(color: tint.opacity(0.6), radius: 4))
                        layer.stroke(arc, with: .color(tint), style: StrokeStyle(lineWidth: stroke, lineCap: .round))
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
            if !spec.small {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(spec.rings.enumerated()), id: \.offset) { _, ring in
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 6) {
                                Circle().fill(Theme.mark(ring.tone)).frame(width: 7, height: 7)
                                HUDLabel(text: ring.label)
                            }
                            Text(ring.figure).font(Theme.mono(13)).foregroundStyle(Theme.text)
                                .lineLimit(1).minimumScaleFactor(0.8)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: spec.small ? .center : .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Rings")
        .accessibilityValue(spec.spoken)
    }
}

/// Stretches of time on labelled lanes, with tick labels spread under the
/// axis. Display only.
struct SpansView: View {
    let node: SceneNode

    var body: some View {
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
                        Text(tick).font(Theme.mono(9)).foregroundStyle(Theme.faint).lineLimit(1)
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
