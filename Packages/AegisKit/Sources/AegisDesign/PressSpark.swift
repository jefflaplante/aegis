import SwiftUI

// What a press looks like: a small particle event at the fingertip, drawn in
// amber whatever the control's own tint.
//
// - Touch down: a collision. Charged tracks leave the point of contact and
//   curl as they slow, as in a bubble chamber; a few neutral ones fly
//   straight.
// - Held: electrons orbit the contact point. On a control with a long-press
//   action the orbits fall inward as the hold charges, and when it fires
//   they are thrown out in a second, larger burst.
//
// Every position is a function of the time since the press and a seed, so
// nothing is stored per particle and the drawing stops when the press is
// over. Nothing is drawn with Reduce Motion on.

/// One press, as the effect needs it.
public struct PressSpark: Equatable {
    /// How long a press is held before a long-press action fires.
    public static let holdDuration: TimeInterval = 0.45
    /// How far past the control's edge the particles may travel.
    public static let reach: CGFloat = 64
    /// How long after release the last particle is gone.
    public static let afterglow: TimeInterval = 0.9

    /// Where the control was touched, in its own coordinates.
    public var origin: CGPoint = .zero
    public var seed: UInt64 = 0
    public var began: Date?
    public var ended: Date?
    /// When the long-press action fired, if it did.
    public var fired: Date?
    /// The control has a long-press action, so a hold charges.
    public var charges = false

    public var isActive: Bool { began != nil }

    public init(origin: CGPoint = .zero, seed: UInt64 = 0, began: Date? = nil, charges: Bool = false) {
        self.origin = origin
        self.seed = seed
        self.began = began
        self.charges = charges
    }
}

/// A small repeatable generator (SplitMix64): the same seed draws the same
/// event on every frame.
struct SparkRandom {
    private var state: UInt64

    init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// Uniform in 0..<1.
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }

    mutating func range(_ low: Double, _ high: Double) -> Double { low + (high - low) * unit() }
}

/// One track of a burst.
struct SparkTrack: Equatable {
    /// Direction it leaves in, radians.
    var heading: Double
    /// Speed it leaves at, points per second.
    var speed: Double
    /// How fast it turns, radians per second: signed by charge, 0 when
    /// neutral. Constant as it slows, so the track spirals inward.
    var turn: Double
    /// How quickly it loses speed, per second.
    var drag: Double
    var life: Double
    var size: Double

    /// The points along the track from `from` to `until` seconds after the
    /// burst, oldest first. Integrated in small steps: a turning track with
    /// drag has no tidy closed form worth the trouble.
    func points(from: Double, until: Double, step: Double = 1.0 / 120) -> [CGPoint] {
        let end = min(until, life)
        guard end > 0 else { return [.zero] }
        var x = 0.0, y = 0.0, t = 0.0
        var out: [CGPoint] = from <= 0 ? [.zero] : []
        while t < end {
            let dt = min(step, end - t)
            let v = speed * exp(-drag * t)
            let a = heading + turn * t
            x += cos(a) * v * dt
            y += sin(a) * v * dt
            t += dt
            if t >= from { out.append(CGPoint(x: x, y: y)) }
        }
        return out
    }

    /// The tracks of one burst. `strength` 1 is a tap; the burst a fired
    /// long press throws is larger.
    static func burst(seed: UInt64, strength: Double = 1) -> [SparkTrack] {
        var random = SparkRandom(seed: seed)
        let count = Int((14 * strength).rounded())
        return (0..<count).map { index in
            // Spread round the circle with some jitter, so no burst is
            // lopsided.
            let slot = (Double(index) + random.range(-0.4, 0.4)) / Double(count)
            let neutral = index % 5 == 4
            let charge: Double = random.unit() < 0.5 ? -1 : 1
            var track = SparkTrack(
                heading: slot * 2 * .pi,
                speed: random.range(90, 190) * (neutral ? 1.5 : 1) * (0.8 + 0.2 * strength),
                turn: neutral ? 0 : charge * random.range(3, 11),
                drag: random.range(3.2, 5.5),
                life: random.range(0.38, 0.72) * (neutral ? 0.6 : 1),
                size: random.range(1.1, 2.1))
            // Nothing may outrun the canvas, which ends `reach` past the
            // control: a track that would is slowed to end inside it.
            let limit = Double(PressSpark.reach) - 8
            let travel = track.speed / track.drag * (1 - exp(-track.drag * track.life))
            if travel > limit { track.speed *= limit / travel }
            return track
        }
    }
}

/// Draws a press. Laid over the control and larger than it by
/// `PressSpark.reach` on every side; never takes a touch.
public struct PressSparkView: View {
    let spark: PressSpark
    /// Draws this moment instead of the present one (snapshots).
    let frozenAt: Date?

    public init(spark: PressSpark, frozenAt: Date? = nil) {
        self.spark = spark
        self.frozenAt = frozenAt
    }

    public var body: some View {
        if let began = spark.began {
            Group {
                if let frozenAt {
                    canvas(now: frozenAt, began: began)
                } else {
                    TimelineView(.animation) { timeline in canvas(now: timeline.date, began: began) }
                }
            }
            .padding(-PressSpark.reach)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func canvas(now: Date, began: Date) -> some View {
        Canvas { context, _ in
            var context = context
            context.translateBy(x: spark.origin.x + PressSpark.reach, y: spark.origin.y + PressSpark.reach)
            context.blendMode = .plusLighter
            draw(&context, now: now, began: began)
        }
    }

    private static let amber = Palette.warn
    private static let hot = Color(hex: 0xFFE9C4)

    private func draw(_ context: inout GraphicsContext, now: Date, began: Date) {
        let age = now.timeIntervalSince(began)
        burst(&context, age: age, seed: spark.seed, strength: 1)
        orbits(&context, now: now, age: age)
        if let fired = spark.fired {
            burst(&context, age: now.timeIntervalSince(fired), seed: spark.seed ^ 0xA5A5_5A5A, strength: 2)
        }
    }

    /// The collision: a ring leaving the vertex and the tracks behind it.
    private func burst(_ context: inout GraphicsContext, age: Double, seed: UInt64, strength: Double) {
        guard age >= 0 else { return }
        let ringLife = 0.32 * strength
        if age < ringLife {
            let p = age / ringLife
            let radius = (5 + 24 * strength * (1 - pow(1 - p, 3)))
            let ring = Path(ellipseIn: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2))
            context.stroke(ring, with: .color(Self.amber.opacity(0.75 * (1 - p))), lineWidth: 1 + (1 - p) * strength)
        }
        if age < 0.12 {
            // The vertex flashes.
            let r = 3 + 5 * strength
            context.fill(
                Path(ellipseIn: CGRect(x: -r, y: -r, width: r * 2, height: r * 2)),
                with: .radialGradient(
                    Gradient(colors: [Self.hot.opacity(0.9 * (1 - age / 0.12)), .clear]),
                    center: .zero, startRadius: 0, endRadius: r))
        }
        for track in SparkTrack.burst(seed: seed, strength: strength) where age < track.life {
            let fade = 1 - age / track.life
            let tail = track.points(from: age - 0.14, until: age)
            guard let head = tail.last else { continue }
            // The tail in a few pieces, fainter the older they are.
            let pieces = 4
            let per = max(1, tail.count / pieces)
            var start = 0
            while start < tail.count - 1 {
                let stop = min(tail.count - 1, start + per)
                var path = Path()
                path.move(to: tail[start])
                for point in tail[(start + 1)...stop] { path.addLine(to: point) }
                let along = Double(stop) / Double(tail.count - 1)
                context.stroke(
                    path, with: .color(Self.amber.opacity(0.85 * fade * along * along)),
                    style: StrokeStyle(lineWidth: track.size * 0.8, lineCap: .round))
                start = stop
            }
            dot(&context, at: head, size: track.size, opacity: fade)
        }
    }

    /// The held press: three tilted orbits with an electron on each.
    private func orbits(_ context: inout GraphicsContext, now: Date, age: Double) {
        let delay = 0.12
        guard age > delay else { return }
        // Gone a moment after release, or thrown out when the hold fires.
        var presence = min(1, (age - delay) / 0.2)
        if let fired = spark.fired {
            presence *= max(0, 1 - now.timeIntervalSince(fired) / 0.1)
        } else if let ended = spark.ended {
            presence *= max(0, 1 - now.timeIntervalSince(ended) / 0.18)
        }
        guard presence > 0 else { return }

        // 0 to 1 over the hold, on a control that charges.
        let charge = spark.charges ? min(1, max(0, (age - delay) / (PressSpark.holdDuration - delay))) : 0
        let collapse = charge * charge
        var random = SparkRandom(seed: spark.seed ^ 0x0B17)
        for index in 0..<3 {
            let tilt = Double(index) * .pi / 3 + random.range(-0.2, 0.2)
            let major = (26 - Double(index) * 3) * (1 - 0.72 * collapse)
            let minor = major * (0.38 + 0.5 * collapse)
            let rate = random.range(5.5, 7.5) * (index == 1 ? -1 : 1)
            // Faster as it falls in.
            let phase = random.range(0, 2 * .pi) + rate * (age + 0.9 * charge * age)

            var orbit = Path()
            orbit.addEllipse(in: CGRect(x: -major, y: -minor, width: major * 2, height: minor * 2))
            let turned = orbit.applying(CGAffineTransform(rotationAngle: tilt))
            context.stroke(turned, with: .color(Self.amber.opacity((0.16 + 0.3 * charge) * presence)), lineWidth: 0.7)

            // The electron and the arc it has just covered.
            let steps = 7
            for step in 0...steps {
                let back = Double(steps - step) * 0.09 * (rate < 0 ? -1 : 1)
                let angle = phase - back
                let local = CGPoint(x: cos(angle) * major, y: sin(angle) * minor)
                let point = local.applying(CGAffineTransform(rotationAngle: tilt))
                let along = Double(step) / Double(steps)
                if step == steps {
                    dot(&context, at: point, size: 1.7 + charge, opacity: presence)
                } else {
                    let r = 0.9 * along + 0.3
                    context.fill(
                        Path(ellipseIn: CGRect(x: point.x - r, y: point.y - r, width: r * 2, height: r * 2)),
                        with: .color(Self.amber.opacity(0.6 * along * presence)))
                }
            }
        }
        if charge > 0 {
            // The nucleus heats up as the hold nears its end.
            let r = 4 + 9 * charge
            context.fill(
                Path(ellipseIn: CGRect(x: -r, y: -r, width: r * 2, height: r * 2)),
                with: .radialGradient(
                    Gradient(colors: [Self.hot.opacity(0.75 * charge * presence), Self.amber.opacity(0.25 * charge * presence), .clear]),
                    center: .zero, startRadius: 0, endRadius: r))
        }
    }

    /// A particle: a hot point in a soft amber halo.
    private func dot(_ context: inout GraphicsContext, at point: CGPoint, size: Double, opacity: Double) {
        let halo = size * 3.2
        context.fill(
            Path(ellipseIn: CGRect(x: point.x - halo, y: point.y - halo, width: halo * 2, height: halo * 2)),
            with: .radialGradient(
                Gradient(colors: [Self.amber.opacity(0.55 * opacity), .clear]),
                center: point, startRadius: 0, endRadius: halo))
        context.fill(
            Path(ellipseIn: CGRect(x: point.x - size, y: point.y - size, width: size * 2, height: size * 2)),
            with: .color(Self.hot.opacity(opacity)))
    }
}
