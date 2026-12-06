import SwiftUI

/// The presence at the center of the interface: concentric instrument
/// rings around a luminous core. Its motion is the status display.
///
/// - offline: slow, dim, desaturated
/// - idle: calm rotation, soft breathing
/// - listening: rings open up and follow the microphone level
/// - thinking: fast counter-rotating arcs
/// - speaking: the core pulses outward
struct CoreView: View {
    let phase: CorePhase
    /// Microphone energy, 0...1 (used while listening).
    var level: Double = 0

    private var tint: Color {
        switch phase {
        case .offline: return Theme.faint
        case .idle: return Theme.accent
        case .listening: return Theme.ok
        case .thinking: return Theme.info
        case .speaking: return Theme.warn
        }
    }

    private var speed: Double {
        switch phase {
        case .offline: return 0.12
        case .idle: return 0.35
        case .listening: return 0.6
        case .thinking: return 1.9
        case .speaking: return 0.9
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                draw(in: &context, size: size, time: time)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .animation(.easeInOut(duration: 0.6), value: phase)
        .accessibilityElement()
        .accessibilityLabel("Assistant status")
        .accessibilityValue(statusText)
    }

    private var statusText: String {
        switch phase {
        case .offline: return "Offline"
        case .idle: return "Ready"
        case .listening: return "Listening"
        case .thinking: return "Working"
        case .speaking: return "Speaking"
        }
    }

    private func draw(in context: inout GraphicsContext, size: CGSize, time: Double) {
        // All geometry is computed in Double and converted at the edges.
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let cx = Double(center.x)
        let cy = Double(center.y)
        let radius = Double(min(size.width, size.height)) / 2
        let t = time * speed
        let breath = (sin(time * 1.4) + 1) / 2
        let energy: Double
        switch phase {
        case .listening: energy = 0.25 + 0.75 * level
        case .speaking: energy = 0.35 + 0.45 * abs(sin(time * 6.5)) * (0.6 + 0.4 * sin(time * 2.3))
        case .thinking: energy = 0.45 + 0.2 * breath
        case .idle: energy = 0.18 + 0.12 * breath
        case .offline: energy = 0.05
        }

        // Halo
        let haloRadius = radius * (0.62 + 0.12 * energy)
        context.fill(
            Path(ellipseIn: CGRect(x: cx - radius, y: cy - radius, width: radius * 2, height: radius * 2)),
            with: .radialGradient(
                Gradient(colors: [tint.opacity(0.22 + 0.25 * energy), tint.opacity(0.04), .clear]),
                center: center, startRadius: CGFloat(radius * 0.1), endRadius: CGFloat(haloRadius * 1.5)))

        // Outer tick ring
        var ticks = Path()
        let tickCount = 72
        for index in 0..<tickCount {
            let angle = Double(index) / Double(tickCount) * 2 * .pi + t * 0.15
            let long = index % 6 == 0
            let outer = radius * 0.97
            let inner = radius * (long ? 0.90 : 0.935)
            ticks.move(to: point(center, inner, angle))
            ticks.addLine(to: point(center, outer, angle))
        }
        context.stroke(ticks, with: .color(tint.opacity(0.32)), lineWidth: 1)

        // Segmented rings, alternating direction
        let rings: [(radius: Double, segments: Int, gap: Double, width: Double, direction: Double, alpha: Double)] = [
            (0.84, 3, 0.30, 2.0, 1.0, 0.85),
            (0.74, 5, 0.42, 1.2, -1.6, 0.55),
            (0.64, 2, 0.55, 3.0, 0.7, 0.70),
            (0.54, 8, 0.50, 1.0, -2.3, 0.45),
        ]
        for ring in rings {
            let ringRadius = radius * ring.radius * (1 + 0.035 * energy * sin(time * 3 + ring.radius * 9))
            let sweep = 2 * Double.pi / Double(ring.segments)
            var path = Path()
            for segment in 0..<ring.segments {
                let start = Double(segment) * sweep + t * ring.direction
                let end = start + sweep * (1 - ring.gap)
                path.addArc(
                    center: center, radius: CGFloat(ringRadius),
                    startAngle: .radians(start), endAngle: .radians(end), clockwise: false)
                path.move(to: point(center, ringRadius, end + sweep * ring.gap))
            }
            context.stroke(
                path, with: .color(tint.opacity(ring.alpha * (0.45 + 0.55 * min(1, energy + 0.35)))),
                style: StrokeStyle(lineWidth: CGFloat(ring.width), lineCap: .butt))
        }

        // Level spokes: a radial spectrum that only shows with energy.
        if phase == .listening || phase == .speaking {
            var spokes = Path()
            let count = 48
            for index in 0..<count {
                let angle = Double(index) / Double(count) * 2 * .pi
                let wobble = (sin(time * 7 + Double(index) * 1.7) + sin(time * 11 + Double(index) * 0.6)) / 4 + 0.5
                let length = radius * 0.10 * energy * wobble
                spokes.move(to: point(center, radius * 0.40, angle))
                spokes.addLine(to: point(center, radius * 0.40 + length, angle))
            }
            context.stroke(spokes, with: .color(tint.opacity(0.8)), lineWidth: 1.5)
        }

        // Core
        let coreRadius = radius * (0.24 + 0.07 * energy)
        let coreRect = CGRect(x: cx - coreRadius, y: cy - coreRadius, width: coreRadius * 2, height: coreRadius * 2)
        let glowRect = coreRect.insetBy(dx: CGFloat(-coreRadius * 0.2), dy: CGFloat(-coreRadius * 0.2))
        let glowBlur = CGFloat(coreRadius * 0.35)
        let glowColor = tint.opacity(0.35 + 0.4 * energy)
        context.drawLayer { layer in
            layer.addFilter(.blur(radius: glowBlur))
            layer.fill(Path(ellipseIn: glowRect), with: .color(glowColor))
        }
        context.fill(
            Path(ellipseIn: coreRect),
            with: .radialGradient(
                Gradient(colors: [.white.opacity(0.95), tint.opacity(0.9), tint.opacity(0.15)]),
                center: center, startRadius: 0, endRadius: CGFloat(coreRadius)))
        context.stroke(Path(ellipseIn: coreRect.insetBy(dx: -4, dy: -4)), with: .color(tint.opacity(0.6)), lineWidth: 1)
    }

    private func point(_ center: CGPoint, _ radius: Double, _ angle: Double) -> CGPoint {
        CGPoint(x: center.x + CGFloat(radius * cos(angle)), y: center.y + CGFloat(radius * sin(angle)))
    }
}
