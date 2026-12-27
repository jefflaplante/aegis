#if os(iOS) && canImport(ActivityKit)
import ActivityKit
import AegisDesign
import Foundation
import SwiftUI
import WidgetKit

/// The focus timer's Live Activity. The system counts the time itself:
/// the app hands over the end once and need not run.
public struct FocusActivityAttributes: ActivityAttributes {
    public typealias ContentState = FocusLiveState

    public init() {}
}

/// Starts, moves and ends the Live Activity. One at a time; one left by an
/// earlier launch, or started by a push of the gateway's, is taken over, or
/// ended when the timer is put away.
@MainActor
public final class FocusActivityController: FocusSurface {
    private typealias FocusActivity = Activity<FocusActivityAttributes>
    private var chain: Task<Void, Never>?
    private var shown: FocusLiveState?
    private var begun = false

    /// What the app itself put up last. Anything else on the screen came in
    /// a push.
    private var put: [FocusLiveState]
    private let defaults: UserDefaults?
    private static let putKey = "aegis.focus.activity.v1"

    /// The gateway changed the activity by a push: the timer moved on
    /// another device. True when the timer now follows it.
    public var onPushed: ((FocusLiveState) -> Bool)?
    /// The token that starts an activity, or moves the one shown (nil once
    /// it is gone), in hex.
    public var onToken: ((_ starts: Bool, _ token: String?) -> Void)?
    private var watched: Set<String> = []
    private var showing: String?

    public init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        put = defaults?.data(forKey: Self.putKey).flatMap { try? JSONDecoder().decode([FocusLiveState].self, from: $0) } ?? []
    }

    /// Looks at what is on the screen, and from then on at what pushes make
    /// of it. Before the first `focusChanged`, which would write over it.
    public func follow() {
        for activity in FocusActivity.activities where activity.activityState == .active || activity.activityState == .stale {
            consider(activity.content.state)
            watch(activity)
        }
        Task { [weak self] in
            for await activity in FocusActivity.activityUpdates {
                self?.consider(activity.content.state)
                self?.watch(activity)
            }
        }
        if #available(iOS 17.2, *) {
            // The stream tells of changes; an unchanged token is here.
            if let token = FocusActivity.pushToStartToken { onToken?(true, Self.hex(token)) }
            Task { [weak self] in
                for await token in FocusActivity.pushToStartTokenUpdates { self?.onToken?(true, Self.hex(token)) }
            }
        }
    }

    private static func hex(_ token: Data) -> String { token.map { String(format: "%02x", $0) }.joined() }

    private func watch(_ activity: Activity<FocusActivityAttributes>) {
        guard watched.insert(activity.id).inserted else { return }
        let id = activity.id
        showing = id
        if let token = activity.pushToken { onToken?(false, Self.hex(token)) }
        Task { [weak self] in
            for await token in activity.pushTokenUpdates where self?.showing == id { self?.onToken?(false, Self.hex(token)) }
        }
        Task { [weak self] in
            for await content in activity.contentUpdates { self?.consider(content.state) }
        }
        Task { [weak self] in
            for await state in activity.activityStateUpdates where state == .ended || state == .dismissed {
                self?.gone(id)
                return
            }
        }
    }

    private func gone(_ id: String) {
        watched.remove(id)
        guard showing == id else { return }
        showing = nil
        onToken?(false, nil)
    }

    private func consider(_ state: FocusLiveState) {
        guard !put.contains(where: { $0.matches(state) }), onPushed?(state) == false else { return }
        // The app knows better: the push was late.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self, self.begun else { return }
            self.show(self.shown)
        }
    }

    public func focusChanged(_ timer: FocusTimer, settings: FocusSettings, rings: Bool) {
        let state = FocusLiveState(timer)
        guard state != shown || !begun else { return }
        begun = true
        shown = state
        if let state {
            put = put.suffix(19) + [state]
            defaults?.set(try? JSONEncoder().encode(put), forKey: Self.putKey)
        }
        show(state)
    }

    private func show(_ state: FocusLiveState?) {
        // Each change waits for the one before, so the last one stays.
        let previous = chain
        chain = Task {
            await previous?.value
            await Self.apply(state)
        }
    }

    public func settled() async { await chain?.value }

    private static func apply(_ state: FocusLiveState?) async {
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
            let attributes = FocusActivityAttributes()
            // A build that cannot have push tokens still has an activity.
            if (try? FocusActivity.request(attributes: attributes, content: content, pushType: .token)) == nil {
                _ = try? FocusActivity.request(attributes: attributes, content: content, pushType: nil)
            }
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
