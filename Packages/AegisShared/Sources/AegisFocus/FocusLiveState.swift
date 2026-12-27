import AegisDesign
import Foundation
import SwiftUI

/// What the Live Activity shows. The app hands it over, and so does the
/// gateway in a push while the app is not running; the system decodes it
/// with a plain JSONDecoder, so a date is a number of seconds since 2001.
/// Conduit writes the same (internal/push/testdata/focus_activity.json; the
/// copy in this package's tests must match it).
public struct FocusLiveState: Codable, Hashable, Sendable {
    public var phase: FocusPhase
    /// Running: from and to when the ring empties.
    public var start: Date?
    public var end: Date?
    /// Paused: what is left, and how much of the ring.
    public var remaining: TimeInterval?
    public var fraction: Double
    /// "2 of 4"; empty before the first completed focus.
    public var sessions: String
    public var next: FocusPhase

    /// Nil while the timer is ready: nothing to show.
    public init?(_ timer: FocusTimer) {
        phase = timer.phase
        next = timer.finished().next
        sessions = timer.session > 0 ? "\(timer.session) of \(FocusTimer.cycle)" : ""
        fraction = 0
        switch timer.state {
        case .ready: return nil
        case .running(let endsAt):
            end = endsAt
            start = endsAt.addingTimeInterval(-timer.span)
            fraction = 1
        case .paused(let left):
            remaining = left
            fraction = timer.span > 0 ? min(1, left / timer.span) : 0
        case .done: break
        }
    }

    /// Time is up: the app said so, or the end passed and the system
    /// marked the activity stale.
    public func isOver(stale: Bool) -> Bool { remaining == nil && (stale || end.map { $0 <= Date() } ?? true) }
    public var isPaused: Bool { remaining != nil }
    public var tint: Color { isPaused ? Palette.warn : phase.tint }

    /// The timer this shows, as far as it says: what an app that was away
    /// goes by until the gateway tells it the whole state. `local` is what
    /// the app thought.
    public func timer(over local: FocusTimer, at now: Date) -> FocusTimer {
        let state: FocusTimer.State, span: TimeInterval
        if let end {
            state = .running(endsAt: end)
            span = max(1, start.map { end.timeIntervalSince($0) } ?? local.span)
        } else if let remaining {
            state = .paused(remaining: remaining)
            span = fraction > 0 ? max(remaining, remaining / fraction) : max(remaining, 1)
        } else {
            state = .done(at: local.endsAt.map { min($0, now) } ?? now)
            span = local.span
        }
        func made(_ completed: Int, _ counted: Bool) -> FocusTimer {
            FocusTimer(
                phase: phase, state: state, length: span, span: span, completed: completed, day: local.day ?? now,
                counted: counted)
        }
        // "2 of 4" is the count but for whole rounds of four.
        for completed in local.completed...local.completed + FocusTimer.cycle {
            for counted in [end == nil && remaining == nil && phase == .focus, true, false] {
                let timer = made(completed, counted && phase == .focus)
                if let shown = FocusLiveState(timer), shown.sessions == sessions, shown.next == next { return timer }
            }
        }
        return made(local.completed, false)
    }

    /// The same to look at. Times that went over the wire are rounded, and
    /// two clocks differ a little.
    public func matches(_ other: FocusLiveState) -> Bool {
        func close(_ a: TimeInterval?, _ b: TimeInterval?) -> Bool {
            switch (a, b) {
            case (nil, nil): return true
            case (let a?, let b?): return abs(a - b) < 2.5
            default: return false
            }
        }
        return phase == other.phase && sessions == other.sessions
            && close(end?.timeIntervalSinceReferenceDate, other.end?.timeIntervalSinceReferenceDate)
            && close(start?.timeIntervalSinceReferenceDate, other.start?.timeIntervalSinceReferenceDate)
            && close(remaining, other.remaining)
    }
}
