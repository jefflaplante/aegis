import SwiftUI

/// The assistant's avatar: a glowing ball of tangled neurons.
///
/// Several hundred crooked fibres join clustered cell bodies of different
/// sizes, with long fibres wandering across the mass and forking dendrites
/// on every cell, so nothing about it is evenly spaced. The whole mass turns
/// and writhes slowly, and cells fire at their own rhythms. Its color and
/// the way it moves are the status display:
///
/// - offline: grey, almost still, nothing fires
/// - connecting: dim, a dashed ring turning round it
/// - idle: cyan, slow turn, an occasional cell fires
/// - listening: green, swells with the microphone level
/// - thinking: violet, spins up, cells fire in bursts
/// - working (a tool is running): amber, fastest, two arcs sweep round it
///   and signals race along the fibres
/// - writing (the reply is arriving): blue, rings ripple outward
/// - speaking: pink, the mass beats outward with each phrase
/// - fault: red, it shudders
///
/// One state changes into the next over about half a second. Around it,
/// one mote orbits for each piece of work going on elsewhere (a sub-agent,
/// another thread), and a ring runs outward when something happens (a tool
/// starts, a turn ends, the agent draws, something fails).
public struct CoreView: View {
    let phase: CorePhase
    /// Microphone energy, 0...1 (used while listening).
    var level: Double
    /// Work going on elsewhere: one orbiting mote each, up to six.
    var satellites: Int
    /// The last thing that happened, drawn as a ring running outward.
    var pulse: CorePulse?
    /// When set, draws that single instant instead of animating (snapshots).
    var frozenTime: Double?

    /// Set by the view that hosts the avatar when nobody can see it.
    @Environment(\.coreViewPaused) private var paused
    /// Config's switch back to the canvas avatar. The key is
    /// `CoreMetalAvatar.canvasKey`, spelled out for the watch, which has
    /// no such type.
    @AppStorage("aegis.avatar.canvas") private var canvasChosen = false
    @State private var motion = CoreMotion()

    public init(
        phase: CorePhase, level: Double = 0, satellites: Int = 0, pulse: CorePulse? = nil,
        frozenAt frozenTime: Double? = nil
    ) {
        self.phase = phase
        self.level = level
        self.satellites = max(0, min(6, satellites))
        self.pulse = pulse
        self.frozenTime = frozenTime
    }

    public var body: some View {
        // Read here, where the view's state is valid, and handed to the
        // drawing code: the clocks must be the same object every frame.
        let clocks = motion
        return Group {
            if frozenTime == nil, let metal = metalAvatar {
                metal
            } else if let frozenTime {
                Canvas { context, size in
                    draw(in: &context, size: size, date: frozenTime, clocks: clocks)
                }
            } else {
                // Nothing is drawn while nobody can see it. Idle is drawn at
                // the full rate like every other phase: signals run along
                // the fibres at over a hundred points a second on a large
                // avatar, and motes and event rings pass over an idle one
                // faster still, which half the frames would show as steps.
                TimelineView(.animation(minimumInterval: Self.frameInterval, paused: paused)) { timeline in
                    let date = timeline.date.timeIntervalSinceReferenceDate
                    // Its lines are turned into pixels off the main
                    // thread: a few hundred stroked curves a frame took
                    // about a third of the main thread, all the time.
                    Canvas(rendersAsynchronously: true) { context, size in
                        draw(in: &context, size: size, date: date, clocks: clocks)
                    }
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel("Assistant status")
        .accessibilityValue(phase.statusText)
    }

    /// The avatar drawn by the GPU, where the device can and nobody asked
    /// for the canvas (`CoreMetalAvatar.available`, Config's switch). Nil
    /// draws the canvas.
    private var metalAvatar: AnyView? {
        #if canImport(Metal) && !os(watchOS)
        guard !canvasChosen, CoreMetalAvatar.available else { return nil }
        return AnyView(CoreMetalAvatar(phase: phase, level: level, satellites: satellites, pulse: pulse, paused: paused))
        #else
        return nil
        #endif
    }

    /// The watch draws the same tangle at half the frame rate.
    private static var frameInterval: Double {
        #if os(watchOS)
        return 1.0 / 30
        #else
        return 1.0 / 60
        #endif
    }

    /// Moves the avatar's own clocks on to the frame drawn at `date` and
    /// returns the look to draw and the time its motion has reached. The
    /// look eases toward the current phase's, and the turn and the firing
    /// run on clocks that advance at the look's rates, so a change of phase
    /// speeds the mass up or slows it down without a jump.
    private func advance(
        _ state: CoreMotion, to date: Double
    ) -> (look: CoreLook, time: Double, yaw: Double, fire: Double, signal: Double) {
        let target = CoreLook.of(phase)
        guard frozenTime == nil else {
            return (target, date, date * target.spin, date * target.rate, date * target.signalSpeed)
        }
        let step = state.clock.advance(to: date)
        let time = state.clock.time
        // Back in view after a while: the look is the phase's now, not an
        // ease out of whatever it was doing when it was last seen.
        let before = state.clock.gap > 1 ? target : (state.look ?? target)
        let look = before.eased(toward: target, by: 1 - exp(-step * 6))
        state.look = look
        state.yaw += step * look.spin
        state.fire += step * look.rate
        state.signal += step * look.signalSpeed
        return (look, time, state.yaw, state.fire, state.signal)
    }

    /// `date` is the frame's moment on the wall clock. Everything that
    /// moves is drawn at the avatar's own time, which does not count the
    /// time it was not drawn; only an event's ring goes by the date,
    /// because the event carries the date it happened.
    private func draw(in context: inout GraphicsContext, size: CGSize, date: Double, clocks: CoreMotion) {
        let (look, time, yaw, fireClock, signalClock) = advance(clocks, to: date)
        let tint = look.color
        // Geometry is computed in Double and converted at the edges.
        let extent = Double(min(size.width, size.height)) / 2
        let cx = Double(size.width) / 2 + sin(time * 41) * extent * 0.014 * look.shake
        let cy = Double(size.height) / 2
        let center = CGPoint(x: cx, y: cy)
        let energy = look.energy(at: time, level: level)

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
            let spike = sin(fireClock * cell.rate + cell.phase * 7)
            let burst = spike > 0 ? pow(spike, 14) * look.gain : 0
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
                let raw = signalClock * (0.7 + fibre.weight) + Double(index) * 0.61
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
        let live = look.live > 0.5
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

        drawSurroundings(
            in: &context, look: look, center: center, extent: extent, globe: globe, stroke: stroke, time: time,
            date: date)
    }

    /// What goes on around the mass: the sweep of a running tool, the
    /// ripples of a reply being written, the dashed ring of a connection
    /// being made, motes for work elsewhere, and the ring of an event.
    private func drawSurroundings(
        in context: inout GraphicsContext, look: CoreLook, center: CGPoint, extent: Double, globe: Double,
        stroke: Double, time: Double, date: Double
    ) {
        let cx = Double(center.x)
        let cy = Double(center.y)
        let tint = look.color

        // A tool is running: two arcs sweep round the mass.
        if look.sweep > 0.02 {
            let radius = extent * 0.9
            var arcs = Path()
            for index in 0..<2 {
                let from = time * 2.4 + Double(index) * Double.pi
                // Start each arc afresh, or a straight line joins the two.
                arcs.move(to: CGPoint(x: cx + cos(from) * radius, y: cy + sin(from) * radius))
                arcs.addArc(
                    center: center, radius: CGFloat(radius),
                    startAngle: .radians(from), endAngle: .radians(from + 1.25), clockwise: false)
            }
            let glow = CGFloat(3 * stroke)
            let color = tint.opacity(0.85 * look.sweep)
            context.drawLayer { layer in
                layer.addFilter(.shadow(color: color, radius: glow))
                layer.stroke(arcs, with: .color(color), style: StrokeStyle(lineWidth: CGFloat(1.6 * stroke), lineCap: .round))
            }
        }

        // The reply is arriving: rings run outward, one after another.
        if look.ripple > 0.02 {
            for index in 0..<3 {
                let raw = time * 0.75 + Double(index) / 3
                let along = raw - raw.rounded(.down)
                let radius = globe * 0.72 + (extent * 0.97 - globe * 0.72) * along
                let rect = CGRect(x: cx - radius, y: cy - radius, width: radius * 2, height: radius * 2)
                context.stroke(
                    Path(ellipseIn: rect), with: .color(tint.opacity(0.5 * (1 - along) * look.ripple)),
                    lineWidth: CGFloat(1.1 * stroke))
            }
        }

        // Connecting: a dashed ring turns slowly.
        if look.dash > 0.02 {
            let radius = extent * 0.88
            let rect = CGRect(x: cx - radius, y: cy - radius, width: radius * 2, height: radius * 2)
            let ring = Path(ellipseIn: rect)
            context.stroke(
                ring, with: .color(tint.opacity(0.7 * look.dash)),
                style: StrokeStyle(
                    lineWidth: CGFloat(1.1 * stroke), lineCap: .round,
                    dash: [CGFloat(radius * 0.16), CGFloat(radius * 0.22)], dashPhase: CGFloat(time * radius * 0.35)))
        }

        // Work going on elsewhere: one mote each, on its own tilted orbit.
        if satellites > 0 {
            var motes = Path()
            var tails = Path()
            let orbit = extent * 0.9
            for index in 0..<satellites {
                let speed = 0.85 + 0.17 * Double(index)
                let tilt = 0.45 + 1.05 * Double(index)
                func point(_ angle: Double) -> CGPoint {
                    let x = cos(angle) * orbit
                    let y = sin(angle) * orbit * 0.36
                    return CGPoint(x: cx + x * cos(tilt) - y * sin(tilt), y: cy + x * sin(tilt) + y * cos(tilt))
                }
                let angle = time * speed + Double(index) * 2.1
                let at = point(angle)
                let dot = 2.3 * stroke
                motes.addEllipse(in: CGRect(x: Double(at.x) - dot, y: Double(at.y) - dot, width: dot * 2, height: dot * 2))
                tails.move(to: point(angle - 0.55))
                tails.addQuadCurve(to: at, control: point(angle - 0.27))
            }
            let moteColor = CoreLook.satellite
            context.stroke(tails, with: .color(moteColor.opacity(0.4)), style: StrokeStyle(lineWidth: CGFloat(1.0 * stroke), lineCap: .round))
            let glow = CGFloat(3.5 * stroke)
            context.drawLayer { layer in
                layer.addFilter(.shadow(color: moteColor, radius: glow))
                layer.fill(motes, with: .color(.white.opacity(0.95)))
            }
        }

        // Something just happened: one ring runs outward and fades.
        if let pulse, frozenTime == nil || pulse.at <= date {
            let age = date - pulse.at
            if age >= 0, age < CorePulse.duration {
                let along = age / CorePulse.duration
                let eased = 1 - (1 - along) * (1 - along)
                let radius = globe * 0.6 + (extent * 0.99 - globe * 0.6) * eased
                let rect = CGRect(x: cx - radius, y: cy - radius, width: radius * 2, height: radius * 2)
                let color = pulse.kind.color.opacity(0.95 * (1 - along))
                let glow = CGFloat(4 * stroke)
                let width = CGFloat((0.6 + 2.2 * (1 - along)) * stroke)
                context.drawLayer { layer in
                    layer.addFilter(.shadow(color: color, radius: glow))
                    layer.stroke(Path(ellipseIn: rect), with: .color(color), lineWidth: width)
                }
            }
        }
    }
}

/// The avatar's clocks, kept between frames.
private final class CoreMotion {
    var clock = CoreClock()
    var look: CoreLook?
    var yaw = 0.0
    var fire = 0.0
    var signal = 0.0
}

/// The time the avatar's motion has reached. It follows the dates of the
/// frames drawn, but a gap between two frames counts for at most
/// `longestStep`: the avatar is not drawn while nobody can see it (and a
/// busy app may drop frames), and what it shows next must be where it
/// stopped, not where the wall clock says it would have got to.
struct CoreClock: Equatable {
    /// The most one frame moves the motion on, in seconds.
    static let longestStep = 0.1

    /// The motion's time, in seconds. It starts at the first frame's date,
    /// so an avatar that was never out of view runs on the wall clock.
    private(set) var time = 0.0
    /// The date of the last frame drawn.
    private var last: Double?
    /// The wall-clock seconds between the last two frames, however long.
    private(set) var gap = 0.0

    /// Moves on to the frame drawn at `date` (seconds on the wall clock)
    /// and returns how far the motion moved. A date before the last one
    /// (the system's clock was set back) moves nothing.
    mutating func advance(to date: Double) -> Double {
        guard let last else {
            self.last = date
            time = date
            return 0
        }
        gap = max(0, date - last)
        let step = min(Self.longestStep, gap)
        self.last = date
        time += step
        return step
    }
}

private struct CoreViewPausedKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True while nobody can see the avatar (the app is in the background,
    /// its window is covered or in the Dock): it stops drawing, and goes on
    /// from where it stopped when this is false again. The view that hosts
    /// the avatar sets it; nothing set means it is in view.
    public var coreViewPaused: Bool {
        get { self[CoreViewPausedKey.self] }
        set { self[CoreViewPausedKey.self] = newValue }
    }
}

/// Everything about how the avatar looks in one phase, as numbers, so one
/// phase can be eased into the next.
struct CoreLook: Equatable {
    var red: Double
    var green: Double
    var blue: Double
    /// Radians per second around the vertical axis.
    var spin: Double
    /// How often cells fire, and how hard.
    var rate: Double
    var gain: Double
    /// How fast signals run along the fibres.
    var signalSpeed: Double
    /// Resting brightness, and how much it breathes.
    var base: Double
    var breath: Double
    /// 0...1 each: follows the microphone, beats like speech, shudders,
    /// shows the tool sweep, the writing ripples, the connecting ring.
    var mic = 0.0
    var beat = 0.0
    var shake = 0.0
    var sweep = 0.0
    var ripple = 0.0
    var dash = 0.0
    /// 0 when the cells are dark (offline).
    var live = 1.0

    var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: 1) }

    /// The motes that stand for work elsewhere keep one color whatever the
    /// phase, so they read as something separate.
    static let satellite = Color(hex: 0xC9D4FF)

    init(
        hex: UInt32, spin: Double, rate: Double, gain: Double, signalSpeed: Double = 0.7, base: Double,
        breath: Double = 0
    ) {
        red = Double((hex >> 16) & 0xFF) / 255
        green = Double((hex >> 8) & 0xFF) / 255
        blue = Double(hex & 0xFF) / 255
        self.spin = spin
        self.rate = rate
        self.gain = gain
        self.signalSpeed = signalSpeed
        self.base = base
        self.breath = breath
    }

    func with(_ change: (inout CoreLook) -> Void) -> CoreLook {
        var copy = self
        change(&copy)
        return copy
    }

    static func of(_ phase: CorePhase) -> CoreLook {
        switch phase {
        case .offline:
            return CoreLook(hex: 0x3A4E5F, spin: 0.04, rate: 0.2, gain: 0, base: 0.05).with { $0.live = 0 }
        case .connecting:
            return CoreLook(hex: 0x4A93AD, spin: 0.1, rate: 0.4, gain: 0.35, base: 0.1, breath: 0.2).with { $0.dash = 1 }
        case .idle:
            return CoreLook(hex: 0x5BE1FF, spin: 0.16, rate: 0.5, gain: 0.55, base: 0.18, breath: 0.12)
        case .listening:
            return CoreLook(hex: 0x4FF2B8, spin: 0.28, rate: 1.1, gain: 0.8, base: 0.25).with { $0.mic = 1 }
        case .thinking:
            return CoreLook(hex: 0xB58CFF, spin: 0.85, rate: 3.2, gain: 1, signalSpeed: 1.5, base: 0.55, breath: 0.25)
        case .working:
            return CoreLook(hex: 0xFFB85C, spin: 1.3, rate: 4.4, gain: 1, signalSpeed: 2.4, base: 0.6, breath: 0.2)
                .with { $0.sweep = 1 }
        case .writing:
            return CoreLook(hex: 0x6FA8FF, spin: 0.5, rate: 2.2, gain: 0.9, signalSpeed: 1.1, base: 0.45, breath: 0.15)
                .with { $0.ripple = 1 }
        case .speaking:
            return CoreLook(hex: 0xFF8FD0, spin: 0.4, rate: 1.8, gain: 0.9, base: 0.35).with { $0.beat = 1 }
        case .fault:
            return CoreLook(hex: 0xFF5A78, spin: 0.1, rate: 0.9, gain: 0.7, base: 0.3, breath: 0.3).with { $0.shake = 1 }
        }
    }

    /// This look moved `amount` (0...1) of the way toward `target`.
    func eased(toward target: CoreLook, by amount: Double) -> CoreLook {
        let k = min(1, max(0, amount))
        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * k }
        var out = self
        out.red = mix(red, target.red)
        out.green = mix(green, target.green)
        out.blue = mix(blue, target.blue)
        out.spin = mix(spin, target.spin)
        out.rate = mix(rate, target.rate)
        out.gain = mix(gain, target.gain)
        out.signalSpeed = mix(signalSpeed, target.signalSpeed)
        out.base = mix(base, target.base)
        out.breath = mix(breath, target.breath)
        out.mic = mix(mic, target.mic)
        out.beat = mix(beat, target.beat)
        out.shake = mix(shake, target.shake)
        out.sweep = mix(sweep, target.sweep)
        out.ripple = mix(ripple, target.ripple)
        out.dash = mix(dash, target.dash)
        out.live = mix(live, target.live)
        return out
    }

    /// Brightness at a moment, 0...1.
    func energy(at time: Double, level: Double) -> Double {
        let breathing = (sin(time * 1.4) + 1) / 2
        let speech = abs(sin(time * 6.5)) * (0.6 + 0.4 * sin(time * 2.3))
        let value = base + breath * breathing + mic * 0.75 * level + beat * 0.45 * speech
        return min(1, max(0, value))
    }
}

/// Fixed geometry for the avatar, grown once from a fixed seed so every
/// device shows the same tangle.
enum NeuralGeometry {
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
