import Foundation

/// A sideways swipe on the conversation: it shows the thread beside the one
/// on screen, in the order of the thread chips. The first and last threads
/// are ends; there is no way round from one to the other.
public enum ThreadSwipe {
    /// Whether a drag starting out by (dx, dy) is a swipe between threads:
    /// clearly sideways, so the conversation still scrolls up and down.
    public static func claims(dx: Double, dy: Double) -> Bool {
        abs(dx) > abs(dy) * 1.5
    }

    /// The thread after (or before) `active` in the list; nil at an end.
    public static func neighbor(of active: String, in ids: [String], forward: Bool) -> String? {
        guard let index = ids.firstIndex(of: active) else { return nil }
        let next = index + (forward ? 1 : -1)
        return ids.indices.contains(next) ? ids[next] : nil
    }

    /// How far the conversation is drawn moved for a drag of `travel`
    /// (negative: to the left, towards the next thread). Towards a side
    /// with no thread it gives a little and no more.
    public static func shown(travel: Double, width: Double, hasPrevious: Bool, hasNext: Bool) -> Double {
        let open = travel < 0 ? hasNext : hasPrevious
        if open { return min(max(travel, -width), width) }
        let most = 28.0
        let eased = most * (1 - 1 / (abs(travel) / (most * 3) + 1))
        return travel < 0 ? -eased : eased
    }

    /// How far a drag has to go to change the thread, for a conversation
    /// this wide.
    public static func threshold(width: Double) -> Double {
        min(max(width * 0.28, 60), 140)
    }

    /// Where a drag that ended at `travel`, moving at `velocity` points a
    /// second, settles: true for the next thread, false for the one
    /// before, nil to stay. A flick counts for where it was heading, but
    /// never against the way the drag went.
    public static func direction(travel: Double, velocity: Double, width: Double) -> Bool? {
        guard width > 0, travel != 0 else { return nil }
        let heading = travel + velocity * 0.15
        guard (heading < 0) == (travel < 0), abs(heading) >= threshold(width: width) else { return nil }
        return heading < 0
    }

    /// The thread a finished drag lands on: the neighbour on that side, or
    /// nil when the drag was short or there is no thread there. One drag
    /// moves one thread, however fast it was.
    public static func target(
        active: String, in ids: [String], travel: Double, velocity: Double, width: Double
    ) -> String? {
        guard let forward = direction(travel: travel, velocity: velocity, width: width) else { return nil }
        return neighbor(of: active, in: ids, forward: forward)
    }
}
