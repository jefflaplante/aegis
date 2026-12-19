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

    /// Seconds one ring takes to run out: slowly, so the ripple reads as
    /// calm water rather than an alarm.
    public static let ringSeconds: Double = 2.8
    /// When each ring of a ripple starts, in seconds from its start: two
    /// at a time at most, for as long as the ripple runs.
    public static let ringStarts: [Double] = [0, 1.4, 2.8]
    /// The brightest a ring is, as an opacity.
    public static let ringPeak: Double = 0.45

    /// Seconds from a ripple's start until its last ring has run out.
    public static var tailSeconds: Double { (ringStarts.last ?? 0) + ringSeconds }

    /// How bright one ring is, 0 to `ringPeak`, `age` seconds after it
    /// started: a gentle fade in over its first fifth, then a long, soft
    /// fade out to nothing at the end of its run.
    public static func ringOpacity(age: Double) -> Double {
        guard age > 0, age < ringSeconds else { return 0 }
        let t = age / ringSeconds
        if t < 0.2 {
            let rise = t / 0.2
            return ringPeak * rise * rise * (3 - 2 * rise)
        }
        let fall = (t - 0.2) / 0.8
        return ringPeak * (1 - fall) * (1 - fall)
    }

    /// How far out one ring is, 0 (at the pill) to 1 (full size), `age`
    /// seconds after it started: easing out, quick at first and slowing.
    public static func ringReach(age: Double) -> Double {
        let t = min(max(age / ringSeconds, 0), 1)
        return 1 - (1 - t) * (1 - t)
    }

    /// The rings drawn `elapsed` seconds into a ripple.
    public static func ringsRunning(elapsed: Double) -> Int {
        ringStarts.filter { elapsed - $0 > 0 && elapsed - $0 < ringSeconds }.count
    }
}
