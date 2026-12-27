#if os(iOS) && canImport(ActivityKit)
import ActivityKit
import AegisDesign
import Foundation
import SwiftUI
import WidgetKit

/// The focus timer's Live Activity. The system counts the time itself:
/// the app hands over the end once and need not run.
public struct FocusActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable, Sendable {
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
    }

    public init() {}
}

/// Starts, moves and ends the Live Activity. One at a time; one left by an
/// earlier launch is taken over, or ended when the timer is put away.
@MainActor
public final class FocusActivityController: FocusSurface {
    private typealias FocusActivity = Activity<FocusActivityAttributes>
    private var chain: Task<Void, Never>?
    private var shown: FocusActivityAttributes.ContentState?
    private var begun = false

    public init() {}

    public func focusChanged(_ timer: FocusTimer, settings: FocusSettings) {
        let state = FocusActivityAttributes.ContentState(timer)
        guard state != shown || !begun else { return }
        begun = true
        shown = state
        // Each change waits for the one before, so the last one stays.
        let previous = chain
        chain = Task {
            await previous?.value
            await Self.apply(state)
        }
    }

    public func settled() async { await chain?.value }

    private static func apply(_ state: FocusActivityAttributes.ContentState?) async {
        let all = FocusActivity.activities
        let live = all.first { $0.activityState == .active || $0.activityState == .stale }
        for stray in all where stray.id != live?.id || state == nil {
            await stray.end(nil, dismissalPolicy: .immediate)
        }
        guard let state else { return }
        // Stale at the end: the views then say that time is up.
        let content = ActivityContent(state: state, staleDate: state.end)
        if let live {
            await live.update(content)
        } else if state.end != nil || state.isPaused, ActivityAuthorizationInfo().areActivitiesEnabled {
            // Refused in the background: the next change tries again.
            _ = try? FocusActivity.request(attributes: FocusActivityAttributes(), content: content, pushType: nil)
        }
    }
}

// MARK: What the widget extension draws with

/// The ring, emptied by the system while running.
public struct FocusLiveRing: View {
    let state: FocusActivityAttributes.ContentState
    let over: Bool
    let size: CGFloat

    public init(state: FocusActivityAttributes.ContentState, over: Bool, size: CGFloat) {
        self.state = state
        self.over = over
        self.size = size
    }

    public var body: some View {
        if over {
            FocusDoneRing(color: state.phase.tint, size: size)
        } else if let start = state.start, let end = state.end {
            ProgressView(timerInterval: start...max(end, start.addingTimeInterval(1)), countsDown: true) {
                EmptyView()
            } currentValueLabel: {
                EmptyView()
            }
            .progressViewStyle(.circular)
            .tint(state.tint)
            .frame(width: size, height: size)
        } else {
            FocusRing(fraction: state.fraction, color: state.tint, lineWidth: max(2, size / 12))
                .frame(width: size, height: size)
        }
    }
}

/// The time left: counted down by the system, fixed while paused.
public struct FocusLiveClock: View {
    let state: FocusActivityAttributes.ContentState
    let over: Bool

    public init(state: FocusActivityAttributes.ContentState, over: Bool) {
        self.state = state
        self.over = over
    }

    public var body: some View {
        Group {
            if over {
                Text("0:00")
            } else if let end = state.end, end > Date() {
                Text(timerInterval: Date()...end, countsDown: true)
            } else {
                Text(FocusText.clock(state.remaining ?? 0))
            }
        }
        .monospacedDigit()
        .multilineTextAlignment(.trailing)
        .lineLimit(1)
        .foregroundStyle(over ? state.phase.tint : state.tint)
    }
}

/// The phase and where in the four it is, or that time is up.
public struct FocusLiveTitle: View {
    let state: FocusActivityAttributes.ContentState
    let over: Bool

    public init(state: FocusActivityAttributes.ContentState, over: Bool) {
        self.state = state
        self.over = over
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(over ? "TIME IS UP" : state.phase.name)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(over ? state.phase.tint : Palette.text)
            Text(line.uppercased())
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .tracking(1.2)
                .foregroundStyle(state.isPaused ? Palette.warn : Palette.dim)
        }
        .lineLimit(1)
    }

    private var line: String {
        if over { return FocusText.doneTitle(state.phase) }
        if state.isPaused { return state.sessions.isEmpty ? "Paused" : "Paused \u{00B7} \(state.sessions)" }
        return state.sessions.isEmpty ? "Aegis" : state.sessions
    }
}

/// The Lock Screen: the ring, the phase, the large time and the buttons.
public struct FocusLockScreenView<Controls: View>: View {
    let state: FocusActivityAttributes.ContentState
    let over: Bool
    let controls: () -> Controls

    public init(
        state: FocusActivityAttributes.ContentState, over: Bool, @ViewBuilder controls: @escaping () -> Controls
    ) {
        self.state = state
        self.over = over
        self.controls = controls
    }

    public var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                FocusLiveRing(state: state, over: over, size: 34)
                FocusLiveTitle(state: state, over: over)
                Spacer(minLength: 6)
                FocusLiveClock(state: state, over: over)
                    .font(.system(size: 38, weight: .light, design: .rounded))
                    .frame(maxWidth: 130, alignment: .trailing)
            }
            controls()
        }
        .padding(14)
    }
}
#endif
