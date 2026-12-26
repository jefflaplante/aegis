import Foundation

/// What the Training widget draws from: written by the app whenever the
/// programme or the sessions change, read by the widget.
public struct TrainingGlance: Codable, Equatable, Sendable {
    public static let file = "training.json"

    /// The routine that comes up next: the one pinned to the weekday the
    /// glance was written on, else the rotation's. Nil when there is none.
    public var next: String?
    /// How many exercises it has.
    public var exercises: Int
    /// When the last finished session began. Nil before the first.
    public var last: Date?

    public init(next: String? = nil, exercises: Int = 0, last: Date? = nil) {
        self.next = next
        self.exercises = exercises
        self.last = last
    }

    public init(_ snapshot: TrainingSnapshot, now: Date = Date(), calendar: Calendar = .current) {
        let routine = Programme.nextRoutine(in: snapshot, now: now, calendar: calendar)
        self.init(next: routine?.name, exercises: routine?.items.count ?? 0, last: snapshot.finished.first?.started)
    }

    /// Whole calendar days from the last session to `moment`: 0 on the
    /// day it was done. Nil before the first session.
    public func daysSince(_ moment: Date, calendar: Calendar = .current) -> Int? {
        guard let last else { return nil }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: last), to: calendar.startOfDay(for: moment)).day ?? 0
        return max(0, days)
    }

    /// "Today", "Yesterday", "3 days ago".
    public static func words(daysSince days: Int) -> String {
        switch days {
        case 0: return "Today"
        case 1: return "Yesterday"
        default: return "\(days) days ago"
        }
    }
}
