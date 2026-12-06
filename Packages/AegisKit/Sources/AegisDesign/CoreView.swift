import SwiftUI

/// The assistant's avatar: a glowing globe of tangled neural filaments.
/// Nodes sit on a sphere, joined to their neighbours by arcing strands and
/// wrapped in a few drifting orbits. The whole thing turns slowly; how it
/// moves is the status display.
///
/// - offline: dim, almost still
/// - idle: slow turn, soft breathing
/// - listening: swells with the microphone level
/// - thinking: spins up, strands shimmer, pulses race between nodes
/// - speaking: the globe beats outward with each phrase
public struct CoreView: View {
    let phase: CorePhase
    /// Microphone energy, 0...1 (used while listening).
    var level: Double

    public init(phase: CorePhase, level: Double = 0) {
        self.phase = phase
        self.level = level
    }

    private var tint: Color {
        switch phase {
        case .offline: return Palette.ghost
        case .idle: return Palette.accent
        case .listening: return Palette.ok
        case .thinking: return Palette.info
        case .speaking: return Palette.warn
        }
    }

    /// Radians per second around the vertical axis.
    private var spin: Double {
        switch phase {
        case .offline: return 0.05
        case .idle: return 0.22
        case .listening: return 0.35
        case .thinking: return 1.15
        case .speaking: return 0.5
        }
    }

    public var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                draw(in: &context, size: size, time: time)
            }
        }
        .aspectRatio(1, contentMode: .fit)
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

    private func energyLevel(at time: Double) -> Double {
        let breath = (sin(time * 1.4) + 1) / 2
        switch phase {
        case .offline: return 0.05
        case .idle: return 0.18 + 0.12 * breath
        case .listening: return 0.25 + 0.75 * level
        case .thinking: return 0.55 + 0.25 * breath
        case .speaking:
            let beat = abs(sin(time * 6.5))
            let phrase = 0.6 + 0.4 * sin(time * 2.3)
            return 0.35 + 0.45 * beat * phrase
        }
    }

    private func draw(in context: inout GraphicsContext, size: CGSize, time: Double) {
        // Geometry is computed in Double and converted at the edges.
        let cx = Double(size.width) / 2
        let cy = Double(size.height) / 2
        let center = CGPoint(x: cx, y: cy)
        let extent = Double(min(size.width, size.height)) / 2
        let energy = energyLevel(at: time)
        let thinking = phase == .thinking

        let yaw = time * spin
        let pitch = 0.42 + 0.16 * sin(time * 0.31)
        let globe = extent * (0.58 + 0.07 * energy)

        // Halo
        let haloRect = CGRect(x: cx - extent, y: cy - extent, width: extent * 2, height: extent * 2)
        context.fill(
            Path(ellipseIn: haloRect),
            with: .radialGradient(
                Gradient(colors: [tint.opacity(0.26 + 0.24 * energy), tint.opacity(0.05), .clear]),
                center: center, startRadius: CGFloat(extent * 0.08), endRadius: CGFloat(extent)))

        // Project every node once. A little per-node wobble keeps the
        // surface alive; it grows with energy so thinking looks restless.
        let nodes = NeuralGeometry.nodes
        var projected: [NeuralGeometry.Projected] = []
        projected.reserveCapacity(nodes.count)
        for (index, node) in nodes.enumerated() {
            let wobble = 1 + (0.03 + 0.07 * energy) * sin(time * 1.7 + Double(index) * 2.3)
            let turned = NeuralGeometry.rotate(node, yaw: yaw, pitch: pitch)
            projected.append(
                NeuralGeometry.Projected(
                    x: cx + turned.x * globe * wobble,
                    y: cy + turned.y * globe * wobble,
                    depth: turned.z))
        }

        // Orbits: tilted loops that drift at their own pace around the globe.
        var orbits = Path()
        for orbit in NeuralGeometry.orbits {
            let steps = 56
            for step in 0...steps {
                let angle = Double(step) / Double(steps) * 2 * Double.pi
                let ring = NeuralGeometry.Vec3(x: cos(angle) * orbit.radius, y: 0, z: sin(angle) * orbit.radius)
                let tilted = NeuralGeometry.rotate(ring, yaw: 0, pitch: orbit.tilt)
                let turned = NeuralGeometry.rotate(tilted, yaw: yaw * orbit.speed + orbit.offset, pitch: pitch)
                let point = CGPoint(x: cx + turned.x * globe, y: cy + turned.y * globe)
                if step == 0 { orbits.move(to: point) } else { orbits.addLine(to: point) }
            }
        }
        context.stroke(orbits, with: .color(tint.opacity(0.16 + 0.22 * energy)), lineWidth: 0.8)

        // Strands, split by depth so the far side reads as behind the near.
        var far = Path()
        var near = Path()
        for edge in NeuralGeometry.edges {
            let a = projected[edge.a]
            let b = projected[edge.b]
            // Bow each strand away from the center so it hugs the sphere.
            let midX = (a.x + b.x) / 2
            let midY = (a.y + b.y) / 2
            let control = CGPoint(x: cx + (midX - cx) * 1.16, y: cy + (midY - cy) * 1.16)
            let start = CGPoint(x: a.x, y: a.y)
            let end = CGPoint(x: b.x, y: b.y)
            if (a.depth + b.depth) / 2 < 0 {
                far.move(to: start)
                far.addQuadCurve(to: end, control: control)
            } else {
                near.move(to: start)
                near.addQuadCurve(to: end, control: control)
            }
        }
        context.stroke(far, with: .color(tint.opacity(0.14 + 0.12 * energy)), lineWidth: 0.7)
        let shimmer = thinking ? 0.12 * sin(time * 9) : 0
        context.stroke(near, with: .color(tint.opacity(0.42 + 0.3 * energy + shimmer)), lineWidth: 1.1)

        // Inner glow: the light the strands are wrapped around.
        let glowRadius = globe * (0.42 + 0.2 * energy)
        let glowRect = CGRect(x: cx - glowRadius, y: cy - glowRadius, width: glowRadius * 2, height: glowRadius * 2)
        let glowColor = tint.opacity(0.22 + 0.38 * energy)
        let glowBlur = CGFloat(glowRadius * 0.55)
        context.drawLayer { layer in
            layer.addFilter(.blur(radius: glowBlur))
            layer.fill(Path(ellipseIn: glowRect), with: .color(glowColor))
        }
        let nucleus = globe * (0.10 + 0.05 * energy)
        context.fill(
            Path(ellipseIn: CGRect(x: cx - nucleus, y: cy - nucleus, width: nucleus * 2, height: nucleus * 2)),
            with: .radialGradient(
                Gradient(colors: [.white.opacity(0.9), tint.opacity(0.7), tint.opacity(0)]),
                center: center, startRadius: 0, endRadius: CGFloat(nucleus)))

        // Nodes: far ones small and dim, near ones bright with a glow.
        var farNodes = Path()
        var nearNodes = Path()
        for point in projected {
            let nearness = (point.depth + 1) / 2
            let radius = 1.1 + 2.1 * nearness
            let rect = CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
            if point.depth < 0 {
                farNodes.addEllipse(in: rect)
            } else {
                nearNodes.addEllipse(in: rect)
            }
        }
        context.fill(farNodes, with: .color(tint.opacity(0.35)))
        let nodeGlow = tint.opacity(0.9)
        context.drawLayer { layer in
            layer.addFilter(.shadow(color: nodeGlow, radius: 5))
            layer.fill(nearNodes, with: .color(.white.opacity(0.92)))
        }

        // Pulses: signals travelling along strands. Many while thinking, a
        // few while speaking or listening, none at rest.
        let pulseStep: Int
        switch phase {
        case .thinking: pulseStep = 2
        case .speaking, .listening: pulseStep = 5
        case .idle, .offline: pulseStep = 0
        }
        if pulseStep > 0 {
            var pulses = Path()
            for (index, edge) in NeuralGeometry.edges.enumerated() where index % pulseStep == 0 {
                let a = projected[edge.a]
                let b = projected[edge.b]
                guard (a.depth + b.depth) / 2 >= -0.2 else { continue }
                let raw = time * (thinking ? 1.6 : 0.8) + Double(index) * 0.37
                let t = raw - raw.rounded(.down)
                let x = a.x + (b.x - a.x) * t
                let y = a.y + (b.y - a.y) * t
                pulses.addEllipse(in: CGRect(x: x - 1.8, y: y - 1.8, width: 3.6, height: 3.6))
            }
            context.drawLayer { layer in
                layer.addFilter(.shadow(color: nodeGlow, radius: 6))
                layer.fill(pulses, with: .color(.white))
            }
        }
    }
}

/// Fixed geometry for the avatar, computed once.
private enum NeuralGeometry {
    struct Vec3 {
        var x: Double
        var y: Double
        var z: Double
    }

    struct Projected {
        var x: Double
        var y: Double
        /// -1 (far side) ... 1 (near side)
        var depth: Double
    }

    struct Orbit {
        var radius: Double
        var tilt: Double
        var speed: Double
        var offset: Double
    }

    static let orbits: [Orbit] = [
        Orbit(radius: 1.18, tilt: 0.5, speed: -0.6, offset: 0.0),
        Orbit(radius: 1.26, tilt: -0.9, speed: 0.45, offset: 1.9),
        Orbit(radius: 1.12, tilt: 1.35, speed: 0.8, offset: 4.1),
    ]

    /// Points spread evenly over a unit sphere (Fibonacci lattice).
    static let nodes: [Vec3] = makeNodes(count: 46)

    /// Each node joined to its three nearest neighbours, without duplicates.
    static let edges: [(a: Int, b: Int)] = makeEdges(for: nodes, neighbours: 3)

    private static func makeNodes(count: Int) -> [Vec3] {
        let golden = Double.pi * (3 - 5.0.squareRoot())
        var out: [Vec3] = []
        out.reserveCapacity(count)
        for index in 0..<count {
            let y = 1 - 2 * (Double(index) + 0.5) / Double(count)
            let ring = (1 - y * y).squareRoot()
            let angle = golden * Double(index)
            out.append(Vec3(x: cos(angle) * ring, y: y, z: sin(angle) * ring))
        }
        return out
    }

    private static func squaredDistance(_ p: Vec3, _ q: Vec3) -> Double {
        let dx = p.x - q.x
        let dy = p.y - q.y
        let dz = p.z - q.z
        return dx * dx + dy * dy + dz * dz
    }

    private static func makeEdges(for points: [Vec3], neighbours: Int) -> [(a: Int, b: Int)] {
        var seen = Set<Int>()
        var out: [(a: Int, b: Int)] = []
        for index in points.indices {
            var others: [(index: Int, distance: Double)] = []
            for other in points.indices where other != index {
                others.append((index: other, distance: squaredDistance(points[index], points[other])))
            }
            others.sort { $0.distance < $1.distance }
            for candidate in others.prefix(neighbours) {
                let low = min(index, candidate.index)
                let high = max(index, candidate.index)
                if seen.insert(low * 10_000 + high).inserted {
                    out.append((a: low, b: high))
                }
            }
        }
        return out
    }

    /// Turns a point about the vertical axis, then tips it toward the viewer.
    static func rotate(_ p: Vec3, yaw: Double, pitch: Double) -> Vec3 {
        let cosYaw = cos(yaw)
        let sinYaw = sin(yaw)
        let x1 = p.x * cosYaw + p.z * sinYaw
        let z1 = p.z * cosYaw - p.x * sinYaw
        let cosPitch = cos(pitch)
        let sinPitch = sin(pitch)
        let y2 = p.y * cosPitch - z1 * sinPitch
        let z2 = p.y * sinPitch + z1 * cosPitch
        return Vec3(x: x1, y: y2, z: z2)
    }
}
