import AegisDesign
import Foundation
import SwiftUI

#if canImport(UserNotifications)
import UserNotifications
#endif

#if os(iOS) && canImport(ActivityKit)
import ActivityKit
import WidgetKit
#endif

// The rest timer outside the app. Both surfaces are handed the end time
// once; neither needs the app to keep running to stay right.

#if canImport(UserNotifications)
/// A notification when the rest is over. Permission is asked the first
/// time a rest starts; without it nothing is shown and nothing fails.
@MainActor
public final class RestNotifier: RestSurface {
    static let identifier = "aegis.training.rest"
    private var asked = false

    public init() {}

    public func restStarted(_ timer: RestTimer, exercise: String, next: String?) {
        let center = UNUserNotificationCenter.current()
        let seconds = timer.endAt.timeIntervalSinceNow
        guard seconds > 1 else { return }
        let content = UNMutableNotificationContent()
        content.title = "Rest over"
        content.body = next ?? exercise
        content.sound = .default
        #if os(iOS)
        content.interruptionLevel = .timeSensitive
        #endif
        let request = UNNotificationRequest(
            identifier: Self.identifier, content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false))
        let ask = !asked
        asked = true
        Task {
            if ask { _ = try? await center.requestAuthorization(options: [.alert, .sound]) }
            // Adding under the same identifier replaces the one waiting.
            try? await center.add(request)
        }
    }

    public func restEnded() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.identifier])
    }
}
#endif

#if os(iOS) && canImport(ActivityKit)
/// The rest timer's Live Activity: the end time and what comes next.
public struct RestActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        public var startedAt: Date
        public var endAt: Date
        public var exercise: String
        /// "Row, set 2 of 3: 135 lb x 8".
        public var next: String?
    }

    /// The session, so one activity can be told from another's leftovers.
    public var sessionID: String

    public init(sessionID: String) {
        self.sessionID = sessionID
    }
}

/// Starts, moves and ends the Live Activity. One at a time.
@MainActor
public final class RestActivityController: RestSurface {
    private var activity: Activity<RestActivityAttributes>?
    private let sessionID: () -> String

    public init(sessionID: @escaping () -> String) {
        self.sessionID = sessionID
    }

    /// The work in hand. Each change waits for the one before it, so
    /// two sets logged close together leave the later one showing.
    private var chain: Task<Void, Never>?

    private func enqueue(_ work: @escaping @MainActor () async -> Void) {
        let previous = chain
        chain = Task { @MainActor in
            await previous?.value
            await work()
        }
    }

    public func restStarted(_ timer: RestTimer, exercise: String, next: String?) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let state = RestActivityAttributes.ContentState(
            startedAt: timer.startedAt, endAt: timer.endAt, exercise: exercise, next: next)
        // Past the end it is stale: the view then says the rest is over.
        let content = ActivityContent(state: state, staleDate: timer.endAt)
        let attributes = RestActivityAttributes(sessionID: sessionID())
        enqueue { [self] in
            if let activity, activity.activityState == .active || activity.activityState == .stale {
                await activity.update(content)
                return
            }
            // One left by an earlier launch of the app.
            for stray in Activity<RestActivityAttributes>.activities {
                await stray.end(nil, dismissalPolicy: .immediate)
            }
            activity = try? Activity.request(attributes: attributes, content: content, pushType: nil)
        }
    }

    public func restEnded() {
        enqueue { [self] in
            let ending = activity
            activity = nil
            await ending?.end(nil, dismissalPolicy: .immediate)
            for stray in Activity<RestActivityAttributes>.activities {
                await stray.end(nil, dismissalPolicy: .immediate)
            }
        }
    }
}

/// The Live Activity as the Lock Screen and the Dynamic Island draw it.
/// The widget extension's bundle lists this and adds nothing.
public struct RestLiveActivity: Widget {
    public init() {}

    public var body: some WidgetConfiguration {
        ActivityConfiguration(for: RestActivityAttributes.self) { context in
            RestLockScreenView(state: context.state, over: context.isStale)
                .activityBackgroundTint(Palette.void.opacity(0.85))
                .activitySystemActionForegroundColor(Palette.accent)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Text("REST")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(Palette.accent)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    RestCountdown(state: context.state, over: context.isStale)
                        .font(.system(size: 22, weight: .light, design: .rounded))
                        .foregroundStyle(Palette.text)
                        .frame(maxWidth: 80, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        RestBar(state: context.state)
                        Text(context.state.next ?? context.state.exercise)
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.dim)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            } compactLeading: {
                Image(systemName: "timer").foregroundStyle(Palette.accent)
            } compactTrailing: {
                RestCountdown(state: context.state, over: context.isStale)
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .foregroundStyle(Palette.accent)
                    .frame(maxWidth: 44)
            } minimal: {
                Image(systemName: "timer").foregroundStyle(Palette.accent)
            }
        }
    }
}

/// Counts down by itself: the system redraws the text, not the app.
struct RestCountdown: View {
    let state: RestActivityAttributes.ContentState
    let over: Bool

    var body: some View {
        if over || state.endAt <= Date() {
            Text("0:00").monospacedDigit()
        } else {
            Text(timerInterval: Date()...state.endAt, countsDown: true)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
        }
    }
}

struct RestBar: View {
    let state: RestActivityAttributes.ContentState

    var body: some View {
        ProgressView(timerInterval: state.startedAt...max(state.endAt, state.startedAt.addingTimeInterval(1)), countsDown: true) {
            EmptyView()
        } currentValueLabel: {
            EmptyView()
        }
        .progressViewStyle(.linear)
        .tint(Palette.accent)
    }
}

struct RestLockScreenView: View {
    let state: RestActivityAttributes.ContentState
    let over: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(over ? "REST OVER" : "REST")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .tracking(1.6)
                    .foregroundStyle(over ? Palette.ok : Palette.accent)
                Spacer()
                RestCountdown(state: state, over: over)
                    .font(.system(size: 30, weight: .light, design: .rounded))
                    .foregroundStyle(Palette.text)
                    .frame(maxWidth: 120, alignment: .trailing)
            }
            RestBar(state: state)
            Text(state.next.map { "Next: \($0)" } ?? state.exercise)
                .font(.system(size: 13))
                .foregroundStyle(Palette.dim)
                .lineLimit(1)
        }
        .padding(16)
    }
}
#endif
