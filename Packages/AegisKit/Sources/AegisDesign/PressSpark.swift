import SwiftUI

// What a press looks like: the fingertip gives off embers, drawn in amber
// whatever the control's own tint.
//
// - Touch down: a puff of embers leaves from just outside the fingertip, so
//   they are seen round the finger and not under it, with a soft halo and a
//   slow wavefront.
// - Held: embers keep coming, like a source radiating. They drift outward,
//   slow, rise a little, flicker and cool from near white through amber to
//   a dull red before they go out.
// - On a control with a long-press action a ring round the finger fills as
//   the hold charges; when it fires the halo flares, a wider wave leaves
//   and a thicker flurry of embers is given off.
//
// Every position is a function of the time since the press and a seed, so
// nothing is stored per particle and the drawing stops when the last ember
// is out. Nothing is drawn with Reduce Motion on.

/// One press, as the effect needs it.
public struct PressSpark: Equatable {
    /// How long a press is held before a long-press action fires.
    public static let holdDuration: TimeInterval = 0.45
    /// How far past the control's edge the embers may travel.
    public static let reach: CGFloat = 130
    /// How long after release the last ember is out.
    public static let afterglow: TimeInterval = Ember.longestLife + 0.4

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
/// ember on every frame.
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

/// One ember: where it starts, how it drifts and how long it glows.
struct Ember: Equatable {
    static let longestLife = 2.6
    /// How far from the touch the embers start: about the edge of a
    /// fingertip, so they appear round it.
    static let fingertip = 16.0...30.0
    /// Embers given off per second while a press is held.
    static let rate = 34.0
    /// The puff a touch gives off at once, over `puffSpan` seconds.
    static let puff = 26
    static let puffSpan = 0.22
    /// The flurry a fired long press gives off, over `flurrySpan` seconds.
    static let flurry = 44
    static let flurrySpan = 0.4

    /// Seconds after the press began that it leaves.
    var born: Double
    /// Direction it leaves in, radians.
    var heading: Double
    /// Distance from the touch it starts at.
    var start: Double
    /// Speed it leaves at, points per second.
    var speed: Double
    /// How quickly it loses that speed, per second.
    var drag: Double
    /// How fast it rises once it is drifting, points per second.
    var lift: Double
    /// Sideways wander: how far, how fast and where in the cycle it starts.
    var sway: Double
    var swayRate: Double
    var swayPhase: Double
    var flickerRate: Double
    var life: Double
    var size: Double

    /// Where it is `age` seconds after it left, from the touch.
    func position(age: Double) -> CGPoint {
        let t = min(max(age, 0), life)
        let out = start + speed / drag * (1 - exp(-drag * t))
        let wander = sway * sin(swayRate * t + swayPhase) * min(1, t * 2)
        // Rises more the longer it has drifted, as hot air carries it.
        let rise = lift * t * t / life
        return CGPoint(
            x: cos(heading) * out - sin(heading) * wander,
            y: sin(heading) * out + cos(heading) * wander - rise)
    }

    /// 0 to 1: in quickly, a long glow, a slow death, flickering throughout.
    func brightness(age: Double) -> Double {
        guard age >= 0, age < life else { return 0 }
        let p = age / life
        let envelope = min(1, age / 0.12) * pow(1 - p, 1.4)
        let flicker = 0.72 + 0.28 * sin(flickerRate * age + swayPhase * 3)
        return envelope * flicker
    }

    /// The farthest it can get from the touch, for keeping it on the canvas.
    var farthest: Double {
        start + speed / drag * (1 - exp(-drag * life)) + sway + lift * life
    }

    /// Ember `index` of a stream: the same for the same seed and index.
    static func make(seed: UInt64, index: Int, born: Double, vigor: Double = 1) -> Ember {
        var random = SparkRandom(seed: seed ^ (UInt64(truncatingIfNeeded: index) &* 0xD6E8_FEB8_6659_FD93))
        var ember = Ember(
            born: born,
            heading: random.range(0, 2 * .pi),
            start: random.range(fingertip.lowerBound, fingertip.upperBound),
            speed: random.range(26, 78) * vigor,
            drag: random.range(0.9, 1.7),
            lift: random.range(4, 16),
            sway: random.range(2, 9),
            swayRate: random.range(1.2, 3.4),
            swayPhase: random.range(0, 2 * .pi),
            flickerRate: random.range(9, 22),
            life: random.range(1.3, longestLife),
            size: random.range(0.9, 2.3))
        // Nothing may outrun the canvas, which ends `reach` past the
        // control: an ember that would is slowed to die inside it, halo
        // and all.
        let limit = Double(PressSpark.reach) - ember.size * Ember.haloScale - 2
        let fixed = ember.start + ember.sway + ember.lift * ember.life
        let travel = ember.farthest - fixed
        if ember.farthest > limit, travel > 0 { ember.speed *= max(0, limit - fixed) / travel }
        return ember
    }

    /// How many times its size an ember's halo reaches.
    static let haloScale = 6.0

    /// The embers that have left and are not yet out, `age` seconds into a
    /// press: the puff of the touch, the stream while it is held (until
    /// `released`), and the flurry of a long press that fired at `fired`.
    static func alive(seed: UInt64, age: Double, released: Double?, fired: Double?) -> [Ember] {
        var out: [Ember] = []
        func keep(_ ember: Ember) {
            if ember.born <= age, age - ember.born < ember.life { out.append(ember) }
        }
        for index in 0..<puff {
            keep(make(seed: seed, index: index, born: puffSpan * Double(index) / Double(puff)))
        }
        // The stream: one ember every 1/rate seconds while the finger is
        // down, counted from the end of the puff.
        let until = min(age, released ?? age)
        if until > puffSpan {
            let first = max(0, Int(((age - longestLife - puffSpan) * rate).rounded(.up)))
            let last = Int(((until - puffSpan) * rate).rounded(.down))
            if first <= last {
                for n in first...last {
                    keep(make(seed: seed ^ 0x57EA, index: n, born: puffSpan + Double(n) / rate))
                }
            }
        }
        if let fired {
            for index in 0..<flurry {
                keep(make(
                    seed: seed ^ 0xF1AE, index: index,
                    born: fired + flurrySpan * Double(index) / Double(flurry), vigor: 1.35))
            }
        }
        return out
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
    private static let hot = Color(hex: 0xFFF1D6)
    private static let cooling = Color(hex: 0xFF7A2E)

    private func draw(_ context: inout GraphicsContext, now: Date, began: Date) {
        let age = now.timeIntervalSince(began)
        guard age >= 0 else { return }
        let released = spark.ended.map { $0.timeIntervalSince(began) }
        let fired = spark.fired.map { $0.timeIntervalSince(began) }

        // How much the source itself glows: up as the finger lands, down
        // slowly once it lifts.
        var presence = min(1, age / 0.25)
        if let released { presence *= max(0, 1 - (age - released) / 0.9) }

        halo(&context, age: age, presence: presence, fired: fired)
        // The rings are light in a haze, not drawn lines: blurred until
        // they have no edge.
        context.drawLayer { layer in
            layer.addFilter(.blur(radius: 7))
            waves(&layer, age: age, released: released, fired: fired)
        }
        if spark.charges {
            context.drawLayer { layer in
                layer.addFilter(.blur(radius: 3.5))
                dose(&layer, age: age, presence: presence, fired: fired)
            }
        }
        for ember in Ember.alive(seed: spark.seed, age: age, released: released, fired: fired) {
            draw(&context, ember: ember, age: age - ember.born)
        }
    }

    /// The glow round the fingertip, breathing slowly.
    private func halo(_ context: inout GraphicsContext, age: Double, presence: Double, fired: Double?) {
        var strength = presence * (0.8 + 0.2 * sin(age * 2.6))
        var radius = 62.0
        if let fired, age >= fired {
            // The flare of a long press, fading over a second.
            let flare = max(0, 1 - (age - fired) / 1.0)
            strength = max(strength, flare) + 0.6 * flare
            radius += 34 * flare
        }
        guard strength > 0 else { return }
        context.fill(
            Path(ellipseIn: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2)),
            with: .radialGradient(
                Gradient(stops: [
                    .init(color: Self.amber.opacity(0.05 * strength), location: 0),
                    .init(color: Self.amber.opacity(0.30 * strength), location: 0.34),
                    .init(color: Self.cooling.opacity(0.10 * strength), location: 0.66),
                    .init(color: .clear, location: 1),
                ]),
                center: .zero, startRadius: 0, endRadius: radius))
    }

    /// Wavefronts leaving the source: one as the finger lands, then one
    /// every so often while it stays, and a wider one when a hold fires.
    private func waves(_ context: inout GraphicsContext, age: Double, released: Double?, fired: Double?) {
        let period = 0.85
        let life = 1.7
        let until = min(age, released ?? age)
        let last = Int((until / period).rounded(.down))
        let first = max(0, Int(((age - life) / period).rounded(.up)))
        if first <= last {
            for n in first...last { wave(&context, age: age - Double(n) * period, life: life, to: 96, strength: 0.5) }
        }
        if let fired { wave(&context, age: age - fired, life: 2.0, to: Double(PressSpark.reach) - 6, strength: 0.9) }
    }

    private func wave(_ context: inout GraphicsContext, age: Double, life: Double, to: Double, strength: Double) {
        guard age >= 0, age < life else { return }
        let p = age / life
        // Leaves quickly and slows, like the embers.
        let radius = 20 + (to - 20) * (1 - pow(1 - p, 2.2))
        let ring = Path(ellipseIn: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2))
        let fade = pow(1 - p, 1.6) * strength
        // A wide band that widens as it goes; the blur takes its edges.
        context.stroke(ring, with: .color(Self.amber.opacity(0.26 * fade)), lineWidth: 10 + 10 * p)
    }

    /// The ring that fills while a hold charges.
    private func dose(_ context: inout GraphicsContext, age: Double, presence: Double, fired: Double?) {
        guard fired == nil, presence > 0 else { return }
        let delay = 0.1
        let charge = min(1, max(0, (age - delay) / (PressSpark.holdDuration - delay)))
        guard charge > 0 else { return }
        let radius = 36.0
        var arc = Path()
        arc.addArc(
            center: .zero, radius: radius, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * charge),
            clockwise: false)
        context.stroke(
            arc, with: .color(Self.amber.opacity(0.4 * presence)), style: StrokeStyle(lineWidth: 9, lineCap: .round))
        context.stroke(
            arc, with: .color(Self.hot.opacity(0.5 * presence)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
    }

    /// An ember: a hot point in a wide soft halo, cooling as it dies.
    private func draw(_ context: inout GraphicsContext, ember: Ember, age: Double) {
        let glow = ember.brightness(age: age)
        guard glow > 0.01 else { return }
        let point = ember.position(age: age)
        let p = age / ember.life
        let halo = ember.size * Ember.haloScale
        // Amber while it is young, a duller red by the end.
        let outer = p < 0.55 ? Self.amber : Self.cooling
        context.fill(
            Path(ellipseIn: CGRect(x: point.x - halo, y: point.y - halo, width: halo * 2, height: halo * 2)),
            with: .radialGradient(
                Gradient(colors: [outer.opacity(0.5 * glow), outer.opacity(0.14 * glow), .clear]),
                center: point, startRadius: 0, endRadius: halo))
        let core = ember.size * (0.55 + 0.45 * (1 - p))
        context.fill(
            Path(ellipseIn: CGRect(x: point.x - core, y: point.y - core, width: core * 2, height: core * 2)),
            with: .color((p < 0.35 ? Self.hot : Self.amber).opacity(min(1, glow * 1.3))))
    }
}
