import Foundation

/// The swipe that brings the conversation in over the home screen on a
/// phone, from a thin zone at the screen's left edge, and takes it away
/// again. The drawing and the touches are the app's (`ChatEdgePill`); the
/// arithmetic is here.
public enum ChatEdgeSwipe {
    /// The zone a swipe starts in, from the screen's edge: wide enough to
    /// reach past a phone case's lip.
    public static let zoneWidth: Double = 30
    /// Movement before a touch is decided: less is still a tap.
    public static let slop: Double = 10
    /// How much more sideways than up or down a drag must be to be the
    /// swipe's. Anything steeper is a scroll and is let go.
    public static let steepness: Double = 1.5
    /// Past this share of the width, letting go finishes the swipe.
    public static let commitFraction: Double = 1.0 / 3.0
    /// A flick at least this fast (points a second) finishes the swipe, or
    /// puts the conversation back when it is the other way.
    public static let flickSpeed: Double = 500

    public enum Decision: Equatable, Sendable {
        /// Not far enough yet to say.
        case undecided
        /// The swipe's: the conversation follows the finger from now on.
        case claim
        /// A scroll, a tap that slid, or the wrong way: let go, and the
        /// tiles under it have the touch.
        case release
    }

    /// What a touch that has moved by (dx, dy) is. `opening` is a swipe to
    /// the right that brings the conversation in; otherwise it is one to
    /// the left that puts it away.
    public static func decide(dx: Double, dy: Double, opening: Bool) -> Decision {
        guard (dx * dx + dy * dy).squareRoot() >= slop else { return .undecided }
        let along = opening ? dx : -dx
        return along > 0 && along > abs(dy) * steepness ? .claim : .release
    }

    /// How much of the conversation is in view, 0 to 1, for a drag of
    /// `travel` (to the right: positive) that started with it out of view
    /// (`opening`) or in view.
    public static func reveal(travel: Double, width: Double, opening: Bool) -> Double {
        guard width > 0 else { return opening ? 0 : 1 }
        let shown = (opening ? 0 : 1) + travel / width
        return min(max(shown, 0), 1)
    }

    /// Whether letting go of a drag of `travel` at `velocity` (both to the
    /// right: positive) finishes the swipe.
    public static func commits(travel: Double, velocity: Double, width: Double, opening: Bool) -> Bool {
        let along = opening ? travel : -travel
        let speed = opening ? velocity : -velocity
        if speed >= flickSpeed { return along > 0 }
        if speed <= -flickSpeed { return false }
        return along >= width * commitFraction
    }
}

/// What the pill at the left edge says about the assistant while the
/// conversation is out of view: a ripple when work starts or changes, and
/// "reply waiting" once a turn has ended away from the conversation.
public struct ChatPillCue: Equatable, Sendable {
    /// The avatar's phase, as far as the pill cares.
    public enum Activity: Equatable, Sendable {
        /// Offline, connecting, a failure.
        case quiet
        /// Connected, nothing running.
        case idle
        /// The microphone is open.
        case listening
        /// A turn: thinking, a tool, writing, speaking.
        case turn
    }

    /// Seconds the ripple runs for after a change.
    public static let burstSeconds: Double = 3

    /// When the ripple last started (seconds, any clock), nil before.
    public private(set) var burstStart: Double?
    /// Goes up by one for every ripple: each one is drawn afresh.
    public private(set) var burstCount = 0
    /// A turn ended while the conversation was out of view, and it has not
    /// been opened since.
    public private(set) var replyWaiting = false

    public init() {}

    /// The phase went from `old` to `new` (named by `oldKey` and `newKey`,
    /// which tell a change within a turn, thinking to writing, apart).
    /// `inChat`: the conversation is the pane in view.
    public mutating func phaseChanged(
        from old: Activity, oldKey: String, to new: Activity, newKey: String, inChat: Bool, now: Double
    ) {
        guard oldKey != newKey else { return }
        if new == .turn || new == .listening {
            burst(at: now)
        } else if old == .turn, new == .idle, !inChat {
            // The reply is in: one last ripple, then the pill waits.
            replyWaiting = true
            burst(at: now)
        }
    }

    /// The conversation was opened: nothing is waiting any more.
    public mutating func chatOpened() {
        replyWaiting = false
    }

    private mutating func burst(at now: Double) {
        burstStart = now
        burstCount += 1
    }

    /// Whether the ripple is running at `now`.
    public func bursting(at now: Double) -> Bool {
        guard let burstStart else { return false }
        return now >= burstStart && now - burstStart < Self.burstSeconds
    }

    /// When each drop of a ripple falls, in seconds from its start: three
    /// drops on the same spot while the ripple runs, each sending its own
    /// wave out over the home screen.
    public static let dropStarts: [Double] = [0, 1.1, 2.2]
    /// Seconds one drop's wave takes to die away.
    public static let dropSeconds: Double = 1.6
    /// Seconds a drop's wave takes to rise to full height.
    public static let dropRise: Double = 0.08

    /// Seconds from a ripple's start until its last wave has died away.
    public static var tailSeconds: Double { (dropStarts.last ?? 0) + dropSeconds }

    /// How tall one drop's wave stands, 0 to 1, `age` seconds after it
    /// fell: a quick rise, then a decay like a drop's on water, reaching
    /// nothing exactly at the end of its life.
    public static func dropAmplitude(age: Double) -> Double {
        guard age > 0, age < dropSeconds else { return 0 }
        if age < dropRise { return age / dropRise }
        let decay = exp(-(age - dropRise) * 2.2)
        let end = 1 - (age - dropRise) / (dropSeconds - dropRise)
        return decay * end
    }

    /// How far one drop's front has run, in points, `age` seconds after it
    /// fell: quickly at first, then slower, as a drop's does.
    public static func dropFront(age: Double) -> Double {
        age <= 0 ? 0 : 380 * age / (1 + age * 0.9)
    }

    /// The water's surface `r` points from the pill, in the direction
    /// `angle` (radians), `elapsed` seconds into a ripple: its height and
    /// its slope along the radius, each about -1 to 1. A short train of
    /// crests behind each drop's front, smaller further out and as the
    /// drop dies away; the rings are never quite round (`seed` makes each
    /// ripple's wobble its own).
    public static func surface(r: Double, angle: Double, elapsed: Double, seed: Double) -> (height: Double, slope: Double) {
        var height = 0.0, slope = 0.0
        for (index, drop) in drops(elapsed: elapsed).enumerated() where drop.amplitude > 0 {
            let s = seed + Double(index) * 1.7
            let wobble = smoothNoise(angle * 2.2 + s * 7, drop.age * 0.9 + s) - 0.5
            let rr = r + wobble * 18
            let behind = dropFront(age: drop.age) - rr
            guard behind >= 0 else { continue }
            let wavelength = 34 + rr * 0.05 + (smoothNoise(rr * 0.015, s * 3) - 0.5) * 10
            let phase = behind * 2 * .pi / wavelength
            let size = drop.amplitude * exp(-behind / (wavelength * 1.8)) / (1 + rr / 140)
            height += sin(phase) * size
            slope += cos(phase) * size
        }
        return (height, slope)
    }

    /// The noise the rings wobble by, for drawing them where `surface`
    /// puts them.
    public static func smoothNoiseForDrawing(_ x: Double, _ y: Double) -> Double { smoothNoise(x, y) }

    /// Smooth value noise, 0 to 1.
    static func smoothNoise(_ x: Double, _ y: Double) -> Double {
        func hash(_ x: Double, _ y: Double) -> Double {
            let v = sin(x * 127.1 + y * 311.7) * 43758.5453
            return v - v.rounded(.down)
        }
        let ix = x.rounded(.down), iy = y.rounded(.down)
        let fx = x - ix, fy = y - iy
        let ux = fx * fx * (3 - 2 * fx), uy = fy * fy * (3 - 2 * fy)
        let a = hash(ix, iy), b = hash(ix + 1, iy), c = hash(ix, iy + 1), d = hash(ix + 1, iy + 1)
        return (a + (b - a) * ux) + ((c + (d - c) * ux) - (a + (b - a) * ux)) * uy
    }

    /// Each drop's age (negative before it falls) and height, `elapsed`
    /// seconds into a ripple.
    public static func drops(elapsed: Double) -> [(age: Double, amplitude: Double)] {
        dropStarts.map { start in
            let age = elapsed - start
            return (age, dropAmplitude(age: age))
        }
    }
}
