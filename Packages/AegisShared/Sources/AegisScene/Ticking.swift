import SwiftUI

/// Content that is built again on a schedule, with the moment it was built
/// for: a clock, "3 min ago", a countdown.
///
/// This stands in for `TimelineView` with a periodic schedule. Everything
/// inside a `TimelineView` depends on the frame clock, whatever its
/// schedule: while anything in the window animates (the avatar does, sixty
/// times a second), the system walks all of it again for every frame, and
/// the walk grows with what is inside. A home screen of tiles inside one
/// kept the main thread busy all the time. Here the date is the view's own
/// state, set by a timer, so nothing is looked at between ticks.
public struct Ticking<Content: View>: View {
    /// Seconds between ticks, which fall on whole multiples of it: 60 ticks
    /// at the top of every minute. Nil never ticks (the content is built
    /// once, for the moment the view appeared).
    let every: TimeInterval?
    @ViewBuilder let content: (Date) -> Content

    @State private var now = Date()

    public init(every: TimeInterval?, @ViewBuilder content: @escaping (Date) -> Content) {
        self.every = every
        self.content = content
    }

    public var body: some View {
        content(now)
            .task(id: every) {
                guard let every, every > 0 else { return }
                // Back on screen after a while: current before the first
                // wait.
                now = Date()
                while !Task.isCancelled {
                    // The continuous clock counts the time the device was
                    // asleep, so a tick that fell due then fires on waking.
                    let wait = TickSchedule.delay(from: Date(), every: every)
                    do {
                        try await Task.sleep(
                            until: .now + .milliseconds(Int64((wait * 1000).rounded(.up))),
                            tolerance: .milliseconds(20), clock: .continuous)
                    } catch { return }
                    now = Date()
                }
            }
    }
}

enum TickSchedule {
    /// Seconds from `date` to the next whole multiple of `every`. A date
    /// that is on (or within a few milliseconds of) a multiple waits for
    /// the one after, so a timer that fired a moment early does not fire
    /// twice.
    static func delay(from date: Date, every: TimeInterval) -> TimeInterval {
        guard every > 0 else { return .infinity }
        let since = date.timeIntervalSinceReferenceDate
        let next = (since / every).rounded(.down) * every + every
        let wait = next - since
        return wait < 0.005 ? wait + every : wait
    }
}
