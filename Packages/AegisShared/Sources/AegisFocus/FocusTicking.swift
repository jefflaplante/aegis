import Foundation
import SwiftUI

/// Content that is built again as the timer counts down, on the timer's own
/// seconds, so every figure changes when it should. Nothing ticks while it
/// is not running. Not a `TimelineView`, for the reason `Ticking`
/// (AegisScene) gives: what is inside one is walked for every frame anything
/// in the window animates.
public struct FocusTicking<Content: View>: View {
    let endsAt: Date?
    let every: TimeInterval
    let content: (Date) -> Content

    @State private var now = Date()

    /// `every` counts back from the end: 1 for a clock, more for a ring.
    public init(endsAt: Date?, every: TimeInterval = 1, @ViewBuilder content: @escaping (Date) -> Content) {
        self.endsAt = endsAt
        self.every = every
        self.content = content
    }

    public var body: some View {
        content(now)
            .task(id: endsAt) {
                now = Date()
                guard let endsAt else { return }
                while let wait = FocusTick.delay(from: Date(), to: endsAt, every: every) {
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

public enum FocusTick {
    /// Seconds until what is left is the next whole multiple of `every`.
    /// Nil once it is over. A moment before a multiple waits for the one
    /// after, so a tick that came early does not come twice.
    public static func delay(from now: Date, to endsAt: Date, every: TimeInterval) -> TimeInterval? {
        let left = endsAt.timeIntervalSince(now)
        guard left > 0, every > 0 else { return nil }
        let below = (left / every).rounded(.up) * every - every
        let wait = left - max(0, below)
        return wait < 0.005 && below > 0 ? wait + every : wait
    }
}
