import Foundation

/// What a stretch of the focus timer is for.
public enum FocusPhase: String, Codable, CaseIterable, Sendable, Hashable {
    case focus, shortBreak, longBreak

    public var isBreak: Bool { self != .focus }

    /// The phase's name in the interface.
    public var name: String {
        switch self {
        case .focus: return "Focus"
        case .shortBreak: return "Break"
        case .longBreak: return "Long break"
        }
    }

    /// The name where there is room for one short word.
    public var shortName: String { self == .longBreak ? "Long" : name }
}

/// How long each phase is, which the person's devices share, and this
/// device's own two switches.
public struct FocusSettings: Codable, Equatable, Sendable {
    public var focusMinutes = 25
    public var breakMinutes = 5
    public var longBreakMinutes = 15
    public var sound = true
    /// Mac: the timer has an item of its own in the menu bar.
    public var showsInMenuBar = true

    /// What a length can be set to.
    public static let minutes = 1...180

    public init() {}

    // Settings saved by an earlier build may lack a key, and a length from
    // anywhere is held to what the app offers.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func length(_ key: CodingKeys, _ standard: Int) throws -> Int {
            Self.clamped(try values.decodeIfPresent(Int.self, forKey: key) ?? standard)
        }
        focusMinutes = try length(.focusMinutes, 25)
        breakMinutes = try length(.breakMinutes, 5)
        longBreakMinutes = try length(.longBreakMinutes, 15)
        sound = try values.decodeIfPresent(Bool.self, forKey: .sound) ?? true
        showsInMenuBar = try values.decodeIfPresent(Bool.self, forKey: .showsInMenuBar) ?? true
    }

    public static func clamped(_ value: Int) -> Int { min(max(value, minutes.lowerBound), minutes.upperBound) }

    /// The next length a button offers: by one up to ten minutes, by five
    /// from there.
    public static func stepped(_ value: Int, up: Bool) -> Int {
        if up { return clamped(value < 10 ? value + 1 : (value / 5 + 1) * 5) }
        return clamped(value <= 10 ? value - 1 : ((value + 4) / 5 - 1) * 5)
    }

    public subscript(phase: FocusPhase) -> Int {
        get {
            switch phase {
            case .focus: return focusMinutes
            case .shortBreak: return breakMinutes
            case .longBreak: return longBreakMinutes
            }
        }
        set {
            let value = Self.clamped(newValue)
            switch phase {
            case .focus: focusMinutes = value
            case .shortBreak: breakMinutes = value
            case .longBreak: longBreakMinutes = value
            }
        }
    }

    public func length(_ phase: FocusPhase) -> TimeInterval { TimeInterval(self[phase] * 60) }

    /// These switches with the lengths of `other`.
    public func withLengths(of other: FocusSettings) -> FocusSettings {
        var settings = self
        for phase in FocusPhase.allCases { settings[phase] = other[phase] }
        return settings
    }
}

/// What a person did to the timer.
public enum FocusEdit: Codable, Equatable, Sendable {
    case start, pause, reset, skip, next, extend, stop, select(FocusPhase), lengths
}

/// An edit, the phase it was made in and when: enough to do it again on the
/// state another device left meanwhile.
public struct FocusAct: Codable, Equatable, Sendable {
    public var edit: FocusEdit
    public var phase: FocusPhase
    public var at: Date

    public init(_ edit: FocusEdit, in phase: FocusPhase, at: Date) {
        self.edit = edit
        self.phase = phase
        self.at = at
    }
}

/// The focus timer: a phase, its length, how far along it is, and how many
/// focus sessions were completed today.
///
/// A value with no clock in it. What is left follows from the end time and
/// the moment it is asked for, so a device asleep, an app suspended or one
/// started again cannot make it drift. `settle` turns a run whose end has
/// passed into a finished one; every action settles first.
public struct FocusTimer: Codable, Equatable, Sendable {
    public enum State: Codable, Equatable, Sendable {
        case ready
        case running(endsAt: Date)
        case paused(remaining: TimeInterval)
        case done(at: Date)
    }

    /// A long break follows every fourth completed focus.
    public static let cycle = 4
    /// What "+5 min" adds.
    public static let extra: TimeInterval = 300

    public private(set) var phase: FocusPhase = .focus
    public private(set) var state: State = .ready
    /// All of this phase, with what was added to it.
    public private(set) var length: TimeInterval
    /// What the ring is full at: the length, or the five minutes added
    /// after the end.
    public private(set) var span: TimeInterval
    /// Focus sessions completed on `day`.
    public private(set) var completed = 0
    public private(set) var day: Date?
    /// This phase is a focus that was counted already: five minutes more
    /// do not count it again.
    public private(set) var counted = false

    public init(settings: FocusSettings = FocusSettings()) {
        length = settings.length(.focus)
        span = length
    }

    /// The timer as another device, or an earlier launch, left it.
    public init(
        phase: FocusPhase, state: State, length: TimeInterval, span: TimeInterval, completed: Int, day: Date?, counted: Bool
    ) {
        self.phase = phase
        self.state = state
        self.length = length
        self.span = span
        self.completed = completed
        self.day = day
        self.counted = counted
    }

    // MARK: Reading

    public func remaining(at now: Date) -> TimeInterval {
        switch state {
        case .ready: return length
        case .running(let endsAt): return min(max(0, endsAt.timeIntervalSince(now)), span)
        case .paused(let remaining): return max(0, remaining)
        case .done: return 0
        }
    }

    /// How much of the ring is left, 0 to 1.
    public func fractionLeft(at now: Date) -> Double {
        guard span > 0 else { return 0 }
        return min(1, max(0, remaining(at: now) / span))
    }

    public var isRunning: Bool { if case .running = state { return true } else { return false } }
    public var isPaused: Bool { if case .paused = state { return true } else { return false } }
    public var isDone: Bool { if case .done = state { return true } else { return false } }
    /// Running, paused or finished and not answered.
    public var isActive: Bool { state != .ready }

    public var endsAt: Date? { if case .running(let end) = state { return end } else { return nil } }

    /// What comes after this phase.
    public var next: FocusPhase {
        guard phase == .focus else { return .focus }
        return counted && completed > 0 && completed % Self.cycle == 0 ? .longBreak : .shortBreak
    }

    /// Where in the cycle of four this is, 1 to 4: the focus under way, or
    /// the one completed last. 0 when none was.
    public var session: Int {
        if phase == .focus, !counted { return completed % Self.cycle + 1 }
        return completed == 0 ? 0 : (completed - 1) % Self.cycle + 1
    }

    /// How many of the four sessions are completed.
    public var sessionsLit: Int { phase == .focus && !counted ? session - 1 : session }

    /// The timer as it will be when the run in hand is over: what the
    /// alarm says is settled when it is set.
    public func finished(calendar: Calendar = .current) -> FocusTimer {
        guard let endsAt else { return self }
        var timer = self
        timer.settle(at: endsAt, calendar: calendar)
        return timer
    }

    // MARK: Moving on

    /// Brings the timer up to `now`: a run whose end has passed is done
    /// (since its end, not since it was looked at), and a new day starts
    /// the count again.
    public mutating func settle(at now: Date, calendar: Calendar = .current) {
        if case .running(let endsAt) = state, endsAt <= now {
            if phase == .focus, !counted {
                turnDay(to: endsAt, calendar)
                completed += 1
                counted = true
            }
            state = .done(at: endsAt)
        }
        turnDay(to: now, calendar)
    }

    private mutating func turnDay(to now: Date, _ calendar: Calendar) {
        // A day ahead is another device's, in a time zone further east: the
        // count is not begun again here and there in turn.
        if let day, calendar.isDate(day, inSameDayAs: now) || (day > now && day.timeIntervalSince(now) < 90_000) { return }
        if day != nil { completed = 0 }
        day = calendar.startOfDay(for: now)
    }

    /// Starts from ready, or goes on from a pause.
    public mutating func start(at now: Date, calendar: Calendar = .current) {
        settle(at: now, calendar: calendar)
        guard state == .ready || isPaused else { return }
        state = .running(endsAt: now.addingTimeInterval(remaining(at: now)))
    }

    public mutating func pause(at now: Date, calendar: Calendar = .current) {
        settle(at: now, calendar: calendar)
        guard isRunning else { return }
        state = .paused(remaining: remaining(at: now))
    }

    /// The same phase again, ready at its full length.
    public mutating func reset(at now: Date, settings: FocusSettings, calendar: Calendar = .current) {
        settle(at: now, calendar: calendar)
        enter(phase, settings)
    }

    /// The next phase, ready. A focus skipped before its end is not
    /// counted.
    public mutating func skip(at now: Date, settings: FocusSettings, calendar: Calendar = .current) {
        settle(at: now, calendar: calendar)
        enter(next, settings)
    }

    /// The next phase, under way: the answer to "time is up".
    public mutating func startNext(at now: Date, settings: FocusSettings, calendar: Calendar = .current) {
        skip(at: now, settings: settings, calendar: calendar)
        start(at: now, calendar: calendar)
    }

    /// Five minutes more: on top of what is left, or, once it is over,
    /// five more minutes of the same phase.
    public mutating func extend(at now: Date, calendar: Calendar = .current) {
        settle(at: now, calendar: calendar)
        switch state {
        case .ready: return
        case .running(let endsAt):
            state = .running(endsAt: endsAt.addingTimeInterval(Self.extra))
            span += Self.extra
        case .paused(let remaining):
            state = .paused(remaining: remaining + Self.extra)
            span += Self.extra
        case .done:
            state = .running(endsAt: now.addingTimeInterval(Self.extra))
            span = Self.extra
        }
        length += Self.extra
    }

    /// Puts the timer away: a focus, ready. The count of the day stays.
    public mutating func stop(at now: Date, settings: FocusSettings, calendar: Calendar = .current) {
        settle(at: now, calendar: calendar)
        enter(.focus, settings)
    }

    /// Picks the phase to start next. Only while nothing is under way.
    public mutating func select(_ phase: FocusPhase, settings: FocusSettings) {
        guard state == .ready else { return }
        enter(phase, settings)
    }

    /// New lengths: at once while ready, else from the next phase on.
    public mutating func apply(_ settings: FocusSettings) {
        guard state == .ready else { return }
        enter(phase, settings)
    }

    /// Does again what was done on another state of the timer. False, and
    /// nothing changed, where it makes no sense here: the break was started
    /// already, or the phase it was about is over.
    public mutating func replay(_ act: FocusAct, settings: FocusSettings, calendar: Calendar = .current) -> Bool {
        var timer = self
        timer.settle(at: act.at, calendar: calendar)
        let before = timer
        switch act.edit {
        case .start: if !timer.isDone { timer.start(at: act.at, calendar: calendar) }
        case .pause: timer.pause(at: act.at, calendar: calendar)
        case .extend where timer.phase == act.phase: timer.extend(at: act.at, calendar: calendar)
        case .reset where timer.phase == act.phase: timer.reset(at: act.at, settings: settings, calendar: calendar)
        case .skip where timer.phase == act.phase: timer.skip(at: act.at, settings: settings, calendar: calendar)
        case .next where timer.phase == act.phase && timer.isDone:
            timer.startNext(at: act.at, settings: settings, calendar: calendar)
        case .next where timer.phase != act.phase && timer.state == .ready: timer.start(at: act.at, calendar: calendar)
        case .extend, .reset, .skip, .next: return false
        case .stop: timer.stop(at: act.at, settings: settings, calendar: calendar)
        case .select(let phase):
            guard timer.state == .ready else { return false }
            timer.select(phase, settings: settings)
        case .lengths: timer.apply(settings)
        }
        switch act.edit {
        // Done already, or nothing to pause.
        case .start, .pause, .extend: guard timer != before else { return false }
        default: break
        }
        self = timer
        return true
    }

    /// The larger count of the same day, or the later day's.
    public mutating func keepCount(of other: FocusTimer, calendar: Calendar = .current) {
        guard let theirs = other.day else { return }
        guard let day, calendar.isDate(day, inSameDayAs: theirs) else {
            if day.map({ $0 < theirs }) ?? true { (day, completed) = (theirs, other.completed) }
            return
        }
        completed = max(completed, other.completed)
    }

    private mutating func enter(_ phase: FocusPhase, _ settings: FocusSettings) {
        self.phase = phase
        state = .ready
        length = settings.length(phase)
        span = length
        counted = false
    }
}
