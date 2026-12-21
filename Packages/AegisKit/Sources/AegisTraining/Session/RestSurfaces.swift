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
/// The running session's Live Activity: the set in hand, and the rest
/// when one runs. Its state is `LiveSessionState`.
public struct SessionActivityAttributes: ActivityAttributes {
    public typealias ContentState = LiveSessionState

    /// The session, so one activity can be told from another's leftovers.
    public var sessionID: String

    public init(sessionID: String) {
        self.sessionID = sessionID
    }
}

/// Starts, moves and ends the Live Activity: it is up for as long as a
/// session runs. One at a time.
@MainActor
public final class RestActivityController: RestSurface {
    private var activity: Activity<SessionActivityAttributes>?
    private var shown: LiveSessionState?

    public init() {}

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

    // The rest is part of the session's state: nothing to do on its own.
    public func restStarted(_ timer: RestTimer, exercise: String, next: String?) {}
    public func restEnded() {}

    public func sessionChanged(_ state: LiveSessionState?) {
        guard let state else {
            shown = nil
            enqueue { [self] in
                let ending = activity
                activity = nil
                await ending?.end(nil, dismissalPolicy: .immediate)
                for stray in Activity<SessionActivityAttributes>.activities {
                    await stray.end(nil, dismissalPolicy: .immediate)
                }
            }
            return
        }
        guard state != shown, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        shown = state
        // Stale at the end of the rest: the view then shows the set with Log.
        let content = ActivityContent(state: state, staleDate: state.restEnd)
        enqueue { [self] in
            if let activity, activity.activityState == .active || activity.activityState == .stale {
                await activity.update(content)
                return
            }
            // One left by an earlier launch of the app.
            for stray in Activity<SessionActivityAttributes>.activities {
                if activity == nil, stray.activityState == .active || stray.activityState == .stale {
                    activity = stray
                    await stray.update(content)
                    return
                }
                await stray.end(nil, dismissalPolicy: .immediate)
            }
            activity = try? Activity.request(
                attributes: SessionActivityAttributes(sessionID: state.routine), content: content, pushType: nil)
        }
    }
}

/// The pieces the widget extension draws the Live Activity with
/// (`SessionLiveActivity` in Apps/iOSWidgets). The widget itself is there
/// because its buttons' App Intents must be compiled into the app and the
/// extension, which this package cannot do.
public enum LiveSessionLook {
    /// A rest is running: before its end, not paused, not yet stale.
    public static func resting(_ state: LiveSessionState, stale: Bool) -> Bool {
        guard !stale, !state.paused, let end = state.restEnd else { return false }
        return end > Date()
    }
}

/// Counts down by itself: the system redraws the text, not the app.
public struct RestCountdown: View {
    let end: Date?

    public init(end: Date?) { self.end = end }

    public var body: some View {
        if let end, end > Date() {
            Text(timerInterval: Date()...end, countsDown: true)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
        } else {
            Text("0:00").monospacedDigit()
        }
    }
}

public struct RestBar: View {
    let start: Date
    let end: Date

    public init(start: Date, end: Date) {
        self.start = start
        self.end = end
    }

    public var body: some View {
        ProgressView(timerInterval: start...max(end, start.addingTimeInterval(1)), countsDown: true) {
            EmptyView()
        } currentValueLabel: {
            EmptyView()
        }
        .progressViewStyle(.linear)
        .tint(Palette.info)
    }
}

/// The Lock Screen: the exercise and set, the figures, the buttons, and
/// while resting the countdown. At zero (the activity goes stale) the
/// countdown gives way and the set waits for Log.
public struct SessionLockScreenView<Controls: View>: View {
    let state: LiveSessionState
    let resting: Bool
    let controls: () -> Controls

    public init(state: LiveSessionState, resting: Bool, @ViewBuilder controls: @escaping () -> Controls) {
        self.state = state
        self.resting = resting
        self.controls = controls
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(state.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                Spacer(minLength: 6)
                if resting {
                    Text("REST")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .tracking(1.4)
                        .foregroundStyle(Palette.info)
                    RestCountdown(end: state.restEnd)
                        .font(.system(size: 24, weight: .light, design: .rounded))
                        .foregroundStyle(Palette.info)
                        .frame(maxWidth: 90, alignment: .trailing)
                } else if state.paused {
                    Text("PAUSED")
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(Palette.warn)
                }
            }
            if resting, let start = state.restStart, let end = state.restEnd {
                RestBar(start: start, end: end)
            }
            if state.exercise != nil {
                HStack(alignment: .center, spacing: 10) {
                    Text(state.load)
                        .font(.system(size: 28, weight: .light, design: .rounded))
                        .foregroundStyle(Palette.accent)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Spacer(minLength: 4)
                }
                controls()
            }
            HStack {
                Text(state.next.map { "Up next: \($0)" } ?? state.routine)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("\(state.logged)/\(state.planned) sets")
            }
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(Palette.dim)
        }
        .padding(14)
    }
}
#endif
