import Foundation

/// A rest between sets. It is kept as the moment it ends, not as a count:
/// nothing has to tick for it to be right after the app was away.
public struct RestTimer: Codable, Equatable, Sendable {
    public var startedAt: Date
    public var endAt: Date

    public init(startedAt: Date, endAt: Date) {
        self.startedAt = startedAt
        self.endAt = endAt
    }

    /// Started when a set is logged. Logging the next set starts another,
    /// which is how this one is cancelled.
    public static func start(seconds: Int, now: Date) -> RestTimer? {
        guard seconds > 0 else { return nil }
        return RestTimer(startedAt: now, endAt: now.addingTimeInterval(TimeInterval(seconds)))
    }

    /// "+30 s". A rest that has run out starts again from now.
    public func adding(_ seconds: Int, now: Date) -> RestTimer {
        let from = max(endAt, now)
        return RestTimer(startedAt: startedAt, endAt: from.addingTimeInterval(TimeInterval(seconds)))
    }

    /// The whole length, extensions included.
    public var total: TimeInterval { max(0, endAt.timeIntervalSince(startedAt)) }

    public func remaining(now: Date) -> TimeInterval { max(0, endAt.timeIntervalSince(now)) }

    /// Whole seconds left, rounded up: 0.2 s left still reads 0:01.
    public func remainingSeconds(now: Date) -> Int { Int(remaining(now: now).rounded(.up)) }

    public func isOver(now: Date) -> Bool { now >= endAt }

    /// 0 at the start, 1 when over.
    public func progress(now: Date) -> Double {
        guard total > 0 else { return 1 }
        return min(1, max(0, now.timeIntervalSince(startedAt) / total))
    }
}
