import SwiftUI

/// The assistant's avatar: a glowing ball of tangled neurons.
///
/// Several hundred crooked fibres join clustered cell bodies of different
/// sizes, with long fibres wandering across the mass and forking dendrites
/// on every cell, so nothing about it is evenly spaced. The whole mass turns and writhes slowly, and
/// cells fire at their own rhythms. How it moves is the status display.
///
/// - offline: dim, almost still, nothing fires
/// - idle: slow turn, an occasional cell fires
/// - listening: swells with the microphone level
/// - thinking: spins up, cells fire in bursts, signals race along fibres
/// - speaking: the mass beats outward with each phrase
public struct CoreView: View {
    let phase: CorePhase
    /// Microphone energy, 0...1 (used while listening).
    var level: Double
    /// When set, draws that single instant instead of animating (snapshots).
    var frozenTime: Double?

    public init(phase: CorePhase, level: Double = 0, frozenAt frozenTime: Double? = nil) {
        self.phase = phase
        self.level = level
        self.frozenTime = frozenTime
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
        case .offline: return 0.04
        case .idle: return 0.16
        case .listening: return 0.28
        case .thinking: return 0.85
        case .speaking: return 0.4
        }
    }

    /// How often and how hard cells fire.
    private var firing: (rate: Double, gain: Double) {
        switch phase {
        case .offline: return (0.2, 0)
        case .idle: return (0.5, 0.55)
        case .listening: return (1.1, 0.8)
        case .thinking: return (3.2, 1)
        case .speaking: return (1.8, 0.9)
        }
    }

    public var body: some View {
        Group {
            if let frozenTime {
                Canvas { context, size in
                    draw(in: &context, size: size, time: frozenTime)
                }
            } else {
                TimelineView(.animation(minimumInterval: Self.frameInterval)) { timeline in
                    let time = timeline.date.timeIntervalSinceReferenceDate
                    Canvas { context, size in
                        draw(in: &context, size: size, time: time)
                    }
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel("Assistant status")
        .accessibilityValue(statusText)
    }

    /// The watch draws the same tangle at half the frame rate.
    private static var frameInterval: Double {
        #if os(watchOS)
        return 1.0 / 30
        #else
        return 1.0 / 60
        #endif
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
        let fire = firing

        let yaw = time * spin
        let pitch = 0.38 + 0.2 * sin(time * 0.27)
        let globe = extent * (0.66 + 0.06 * energy)
        // Thin lines look heavy on a small avatar; scale strokes with size.
        let stroke = max(0.55, min(1.4, extent / 95))

        // Halo
        let haloRect = CGRect(x: cx - extent, y: cy - extent, width: extent * 2, height: extent * 2)
        context.fill(
            Path(ellipseIn: haloRect),
            with: .radialGradient(
                Gradient(colors: [tint.opacity(0.24 + 0.22 * energy), tint.opacity(0.05), .clear]),
                center: center, startRadius: CGFloat(extent * 0.05), endRadius: CGFloat(extent)))

        // Inner glow, drawn first so the tangle sits in front of its light.
        let glowRadius = globe * (0.5 + 0.18 * energy)
        let glowRect = CGRect(x: cx - glowRadius, y: cy - glowRadius, width: glowRadius * 2, height: glowRadius * 2)
        let glowColor = tint.opacity(0.16 + 0.3 * energy)
        let glowBlur = CGFloat(glowRadius * 0.6)
        context.drawLayer { layer in
            layer.addFilter(.blur(radius: glowBlur))
            layer.fill(Path(ellipseIn: glowRect), with: .color(glowColor))
        }

        // Place every cell: drift it a little (the mass writhes), turn it,
        // project it, and work out how strongly it is firing right now.
        let cells = NeuralGeometry.cells
        let drift = 0.03 + 0.05 * energy
        var placed: [NeuralGeometry.Placed] = []
        placed.reserveCapacity(cells.count)
        for cell in cells {
            let wobbleX = sin(time * cell.rate + cell.phase)
            let wobbleY = cos(time * cell.rate * 0.8 + cell.phase * 1.7)
            let wobbleZ = sin(time * cell.rate * 1.3 + cell.phase * 0.6)
            let moved = NeuralGeometry.Vec3(
                x: cell.position.x + drift * wobbleX,
                y: cell.position.y + drift * wobbleY,
                z: cell.position.z + drift * wobbleZ)
            let turned = NeuralGeometry.rotate(moved, yaw: yaw, pitch: pitch)
            let spike = sin(time * fire.rate * cell.rate + cell.phase * 7)
            let burst = spike > 0 ? pow(spike, 14) * fire.gain : 0
            placed.append(NeuralGeometry.project(turned, cx: cx, cy: cy, scale: globe, firing: burst, moved: moved))
        }

        // A small avatar cannot show fine detail; drawing it anyway turns
        // the tangle into a smudge.
        let detailed = extent > 56

        // Fibres, sorted into far / middle / near so depth reads, with the
        // ones touching a firing cell drawn again brightly on top. Each is
        // an S-curve with two bends of its own, which live in 3D and turn
        // with the mass, so a fibre keeps its crooked shape from every angle.
        var farFibres = Path()
        var midFibres = Path()
        var nearFibres = Path()
        var hotFibres = Path()
        var pulses = Path()
        let pulseSpeed = phase == .thinking ? 1.5 : 0.7
        for (index, fibre) in NeuralGeometry.fibres.enumerated() {
            let a = placed[fibre.a]
            let b = placed[fibre.b]
            let depth = (a.depth + b.depth) / 2
            if !detailed, depth < -0.3 { continue }

            let dx = b.source.x - a.source.x
            let dy = b.source.y - a.source.y
            let dz = b.source.z - a.source.z
            let first = NeuralGeometry.Vec3(
                x: a.source.x + dx / 3 + fibre.bendA.x,
                y: a.source.y + dy / 3 + fibre.bendA.y,
                z: a.source.z + dz / 3 + fibre.bendA.z)
            let second = NeuralGeometry.Vec3(
                x: a.source.x + dx * 2 / 3 + fibre.bendB.x,
                y: a.source.y + dy * 2 / 3 + fibre.bendB.y,
                z: a.source.z + dz * 2 / 3 + fibre.bendB.z)
            let c1 = NeuralGeometry.project(
                NeuralGeometry.rotate(first, yaw: yaw, pitch: pitch), cx: cx, cy: cy, scale: globe, firing: 0, moved: first)
            let c2 = NeuralGeometry.project(
                NeuralGeometry.rotate(second, yaw: yaw, pitch: pitch), cx: cx, cy: cy, scale: globe, firing: 0, moved: second)
            let start = CGPoint(x: a.x, y: a.y)
            let end = CGPoint(x: b.x, y: b.y)
            let control1 = CGPoint(x: c1.x, y: c1.y)
            let control2 = CGPoint(x: c2.x, y: c2.y)

            if depth < -0.3 {
                farFibres.move(to: start)
                farFibres.addCurve(to: end, control1: control1, control2: control2)
            } else if depth < 0.25 {
                midFibres.move(to: start)
                midFibres.addCurve(to: end, control1: control1, control2: control2)
            } else {
                nearFibres.move(to: start)
                nearFibres.addCurve(to: end, control1: control1, control2: control2)
            }

            let heat = max(a.firing, b.firing)
            if heat > 0.3, depth > -0.45 {
                hotFibres.move(to: start)
                hotFibres.addCurve(to: end, control1: control1, control2: control2)
                // A signal leaves the firing cell and runs down the fibre.
                let raw = time * pulseSpeed * (0.7 + fibre.weight) + Double(index) * 0.61
                let t = raw - raw.rounded(.down)
                let along = a.firing >= b.firing ? t : 1 - t
                let u = 1 - along
                let w0 = u * u * u
                let w1 = 3 * u * u * along
                let w2 = 3 * u * along * along
                let w3 = along * along * along
                let px = w0 * a.x + w1 * c1.x + w2 * c2.x + w3 * b.x
                let py = w0 * a.y + w1 * c1.y + w2 * c2.y + w3 * b.y
                let dot = 1.5 * stroke
                pulses.addEllipse(in: CGRect(x: px - dot, y: py - dot, width: dot * 2, height: dot * 2))
            }
        }

        // Dendrites: crooked stubs that fork, which is what makes a cell
        // look grown instead of drawn.
        var farTwigs = Path()
        var nearTwigs = Path()
        if detailed {
            for twig in NeuralGeometry.twigs {
                let root = placed[twig.from]
                let basePoint = NeuralGeometry.Vec3(
                    x: root.source.x + twig.base.x, y: root.source.y + twig.base.y, z: root.source.z + twig.base.z)
                let tipPoint = NeuralGeometry.Vec3(
                    x: root.source.x + twig.tip.x, y: root.source.y + twig.tip.y, z: root.source.z + twig.tip.z)
                let kneePoint = NeuralGeometry.Vec3(
                    x: root.source.x + twig.knee.x, y: root.source.y + twig.knee.y, z: root.source.z + twig.knee.z)
                let base = NeuralGeometry.project(
                    NeuralGeometry.rotate(basePoint, yaw: yaw, pitch: pitch), cx: cx, cy: cy, scale: globe, firing: 0, moved: basePoint)
                let tip = NeuralGeometry.project(
                    NeuralGeometry.rotate(tipPoint, yaw: yaw, pitch: pitch), cx: cx, cy: cy, scale: globe, firing: 0, moved: tipPoint)
                let knee = NeuralGeometry.project(
                    NeuralGeometry.rotate(kneePoint, yaw: yaw, pitch: pitch), cx: cx, cy: cy, scale: globe, firing: 0, moved: kneePoint)
                if root.depth < 0 {
                    farTwigs.move(to: CGPoint(x: base.x, y: base.y))
                    farTwigs.addQuadCurve(to: CGPoint(x: tip.x, y: tip.y), control: CGPoint(x: knee.x, y: knee.y))
                } else {
                    nearTwigs.move(to: CGPoint(x: base.x, y: base.y))
                    nearTwigs.addQuadCurve(to: CGPoint(x: tip.x, y: tip.y), control: CGPoint(x: knee.x, y: knee.y))
                }
            }
        }

        let lift = 0.25 * energy
        let thin = StrokeStyle(lineWidth: CGFloat(0.5 * stroke), lineCap: .round)
        context.stroke(farFibres, with: .color(tint.opacity(0.13 + lift * 0.4)), style: thin)
        context.stroke(farTwigs, with: .color(tint.opacity(0.12)), style: thin)
        context.stroke(
            midFibres, with: .color(tint.opacity(0.26 + lift)),
            style: StrokeStyle(lineWidth: CGFloat(0.75 * stroke), lineCap: .round))
        context.stroke(
            nearTwigs, with: .color(tint.opacity(0.34 + lift)),
            style: StrokeStyle(lineWidth: CGFloat(0.6 * stroke), lineCap: .round))
        context.stroke(
            nearFibres, with: .color(tint.opacity(0.5 + lift)),
            style: StrokeStyle(lineWidth: CGFloat(1.0 * stroke), lineCap: .round))

        let spark = tint.opacity(0.95)
        let hotStyle = StrokeStyle(lineWidth: CGFloat(1.3 * stroke), lineCap: .round)
        let hotRadius = CGFloat(4 * stroke)
        context.drawLayer { layer in
            layer.addFilter(.shadow(color: spark, radius: hotRadius))
            layer.stroke(hotFibres, with: .color(.white.opacity(0.75)), style: hotStyle)
            layer.fill(pulses, with: .color(.white))
        }

        // Cell bodies: far ones small and dim, near ones bright, firing ones
        // flare. Sizes differ so a few read as large somas.
        var farCells = Path()
        var nearCells = Path()
        var flares = Path()
        for (index, point) in placed.enumerated() {
            let cell = cells[index]
            let nearness = (point.depth + 1) / 2
            let radius = (0.55 + 1.5 * nearness) * cell.size * stroke * point.zoom
            let rect = CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
            if point.depth < -0.1 {
                farCells.addEllipse(in: rect)
            } else {
                nearCells.addEllipse(in: rect)
            }
            if point.firing > 0.25, point.depth > -0.5 {
                let flare = radius * (1.6 + 2.2 * point.firing)
                flares.addEllipse(in: CGRect(x: point.x - flare, y: point.y - flare, width: flare * 2, height: flare * 2))
            }
        }
        context.fill(farCells, with: .color(tint.opacity(0.32)))
        // Offline, the cells go dark with everything else.
        let live = phase != .offline
        let cellGlow = CGFloat(live ? 3.5 * stroke : 0.5)
        let cellColor = live ? Color.white.opacity(0.88) : tint.opacity(0.85)
        let cellHalo = live ? spark : tint.opacity(0.3)
        context.drawLayer { layer in
            layer.addFilter(.shadow(color: cellHalo, radius: cellGlow))
            layer.fill(nearCells, with: .color(cellColor))
        }
        let flareBlur = CGFloat(2.5 * stroke)
        let flareColor = tint.opacity(0.55)
        context.drawLayer { layer in
            layer.addFilter(.blur(radius: flareBlur))
            layer.fill(flares, with: .color(flareColor))
        }
    }
}

/// Fixed geometry for the avatar, grown once from a fixed seed so every
/// device shows the same tangle.
private enum NeuralGeometry {
    struct Vec3 {
        var x: Double
        var y: Double
        var z: Double
    }

    /// One neuron's cell body.
    struct Cell {
        var position: Vec3
        /// Relative size; a few are several times larger than the rest.
        var size: Double
        var phase: Double
        var rate: Double
    }

    /// A fibre between two cells, with two crooked bends of its own.
    struct Fibre {
        var a: Int
        var b: Int
        var bendA: Vec3
        var bendB: Vec3
        var weight: Double
    }

    /// A dendrite segment. Offsets are from the cell; `base` is zero for a
    /// stub growing from the cell body and a parent's tip for a fork.
    struct Twig {
        var from: Int
        var base: Vec3
        var tip: Vec3
        var knee: Vec3
    }

    /// A cell after animation and projection.
    struct Placed {
        var x: Double
        var y: Double
        /// -1 (far side) ... 1 (near side)
        var depth: Double
        /// Perspective magnification.
        var zoom: Double
        var firing: Double
        /// Position before turning, for building fibres in 3D.
        var source: Vec3
    }

    /// SplitMix64: small, fast, and identical everywhere.
    struct Seeded {
        var state: UInt64

        mutating func next() -> Double {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            z = z ^ (z >> 31)
            return Double(z >> 11) / 9_007_199_254_740_992.0 // 2^53
        }

        mutating func range(_ low: Double, _ high: Double) -> Double {
            low + (high - low) * next()
        }

        /// A random direction, uniform over the sphere.
        mutating func direction() -> Vec3 {
            let y = range(-1, 1)
            let ring = (1 - y * y).squareRoot()
            let angle = range(0, 2 * Double.pi)
            return Vec3(x: cos(angle) * ring, y: y, z: sin(angle) * ring)
        }
    }

    private static let grown = grow()
    static var cells: [Cell] { grown.cells }
    static var fibres: [Fibre] { grown.fibres }
    static var twigs: [Twig] { grown.twigs }

    private static func scaled(_ v: Vec3, _ k: Double) -> Vec3 {
        Vec3(x: v.x * k, y: v.y * k, z: v.z * k)
    }

    private static func length(_ v: Vec3) -> Double {
        (v.x * v.x + v.y * v.y + v.z * v.z).squareRoot()
    }

    private static func squaredDistance(_ p: Vec3, _ q: Vec3) -> Double {
        let dx = p.x - q.x
        let dy = p.y - q.y
        let dz = p.z - q.z
        return dx * dx + dy * dy + dz * dz
    }

    private static func grow() -> (cells: [Cell], fibres: [Fibre], twigs: [Twig]) {
        var random = Seeded(state: 0xA3615)

        // Cells gather in clumps, the way real tissue does, with the rest
        // scattered through the whole volume so the mass still reads as a
        // ball. Most sit toward the outside.
        var clumps: [Vec3] = []
        for _ in 0..<18 {
            clumps.append(scaled(random.direction(), random.range(0.4, 0.95)))
        }
        var cells: [Cell] = []
        let count = 250
        for _ in 0..<count {
            var position: Vec3
            if random.next() < 0.5 {
                let home = clumps[Int(random.next() * Double(clumps.count)) % clumps.count]
                let offset = scaled(random.direction(), random.range(0.04, 0.34))
                position = Vec3(x: home.x + offset.x, y: home.y + offset.y, z: home.z + offset.z)
            } else {
                position = scaled(random.direction(), 0.2 + 0.8 * random.next().squareRoot())
            }
            let reach = length(position)
            if reach > 1 { position = scaled(position, 1 / reach) }
            let large = random.next() < 0.08
            cells.append(Cell(
                position: position,
                size: large ? random.range(1.9, 2.9) : random.range(0.5, 1.2),
                phase: random.range(0, 2 * Double.pi),
                rate: random.range(0.45, 1.6)))
        }

        // Each cell reaches for a few close neighbours (an uneven number),
        // and some long fibres wander across the whole mass.
        var fibres: [Fibre] = []
        var seen = Set<Int>()
        func link(_ i: Int, _ j: Int, sag: Double) {
            let low = min(i, j)
            let high = max(i, j)
            guard low != high, seen.insert(low * 10_000 + high).inserted else { return }
            let span = squaredDistance(cells[low].position, cells[high].position).squareRoot()
            let bendA = scaled(random.direction(), span * sag * random.range(0.5, 1.3))
            let bendB = scaled(random.direction(), span * sag * random.range(0.5, 1.3))
            fibres.append(Fibre(a: low, b: high, bendA: bendA, bendB: bendB, weight: random.next()))
        }
        for index in cells.indices {
            var others: [(index: Int, distance: Double)] = []
            for other in cells.indices where other != index {
                others.append((index: other, distance: squaredDistance(cells[index].position, cells[other].position)))
            }
            others.sort { $0.distance < $1.distance }
            let reach = 2 + Int(random.next() * 3)
            // Skipping the occasional nearest neighbour keeps it from
            // looking like a tidy mesh.
            let skip = random.next() < 0.3 ? 1 : 0
            for candidate in others.dropFirst(skip).prefix(reach) {
                link(index, candidate.index, sag: 0.4)
            }
        }
        for _ in 0..<60 {
            let i = Int(random.next() * Double(count)) % count
            let j = Int(random.next() * Double(count)) % count
            link(i, j, sag: 0.55)
        }

        // Dendrites: every cell grows a few, large cells grow a crown, and
        // most of them fork once.
        var twigs: [Twig] = []
        for index in cells.indices {
            let stubs = cells[index].size > 1.5 ? 6 : 1 + Int(random.next() * 2.4)
            for _ in 0..<stubs {
                let direction = random.direction()
                let tip = scaled(direction, random.range(0.07, 0.19))
                let wander = scaled(random.direction(), 0.05)
                let knee = Vec3(x: tip.x * 0.5 + wander.x, y: tip.y * 0.5 + wander.y, z: tip.z * 0.5 + wander.z)
                twigs.append(Twig(from: index, base: Vec3(x: 0, y: 0, z: 0), tip: tip, knee: knee))
                if random.next() < 0.6 {
                    let turn = random.direction()
                    let grow = random.range(0.05, 0.12)
                    let forkTip = Vec3(
                        x: tip.x + (direction.x * 0.5 + turn.x) * grow,
                        y: tip.y + (direction.y * 0.5 + turn.y) * grow,
                        z: tip.z + (direction.z * 0.5 + turn.z) * grow)
                    let drift = scaled(random.direction(), 0.03)
                    let forkKnee = Vec3(
                        x: (tip.x + forkTip.x) / 2 + drift.x,
                        y: (tip.y + forkTip.y) / 2 + drift.y,
                        z: (tip.z + forkTip.z) / 2 + drift.z)
                    twigs.append(Twig(from: index, base: tip, tip: forkTip, knee: forkKnee))
                }
            }
        }
        return (cells, fibres, twigs)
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

    /// Projects a turned point to the screen with a little perspective, so
    /// the near side looms and the far side recedes.
    static func project(_ p: Vec3, cx: Double, cy: Double, scale: Double, firing: Double, moved: Vec3) -> Placed {
        let zoom = 1 / (1 - p.z * 0.22)
        return Placed(
            x: cx + p.x * scale * zoom,
            y: cy + p.y * scale * zoom,
            depth: max(-1, min(1, p.z)),
            zoom: zoom,
            firing: firing,
            source: moved)
    }
}
