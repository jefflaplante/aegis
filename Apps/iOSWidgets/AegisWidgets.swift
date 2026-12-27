import AegisDesign
import AegisFood
import AegisTraining
import AppIntents
import SwiftUI
import WidgetKit

/// The iPhone app's widget extension. Everything it lists is drawn by the
/// package: the Training session's Live Activity and the Training widget by
/// AegisTraining, the focus timer's (Apps/FocusWidget) by AegisFocus,
/// the caffeine, food and water widgets by AegisFood. The
/// caffeine and water widgets themselves are here (CaffeineWidget.swift,
/// WaterWidget.swift with the Log water control, DrinksWidget.swift with
/// both), for their buttons, and so are
/// the Live Activity's buttons (their intents are in Apps/Shared). The
/// widgets read small files the app leaves in the container the two share
/// (`GlanceStore` in AegisCore).
@main
struct AegisWidgets: WidgetBundle {
    var body: some Widget {
        SessionLiveActivity()
        // Aegis only: Aegis Health builds this file too (project.yml).
        #if AEGIS_FOCUS
        FocusLiveActivity()
        #endif
        CaffeineWidget()
        WaterWidget()
        DrinksWidget()
        MacrosWidget()
        LogWaterControl()
        TrainingWidget()
    }
}

/// The Training session's Live Activity: the set in hand with Log, −weight
/// and −1 rep, and the rest counting down. Drawn with AegisTraining's
/// pieces; here because the buttons' intents are compiled here.
struct SessionLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SessionActivityAttributes.self) { context in
            SessionLockScreenView(state: context.state, resting: LiveSessionLook.resting(context.state, stale: context.isStale)) {
                LiveSessionControls(state: context.state, compact: false)
            }
            .activityBackgroundTint(Palette.void.opacity(0.88))
            .activitySystemActionForegroundColor(Palette.accent)
        } dynamicIsland: { context in
            let state = context.state
            let resting = LiveSessionLook.resting(state, stale: context.isStale)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(state.exercise ?? "Done")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Palette.text)
                            .lineLimit(1)
                        Text(state.setLine.uppercased())
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(Palette.dim)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if resting {
                        RestCountdown(end: state.restEnd)
                            .font(.system(size: 22, weight: .light, design: .rounded))
                            .foregroundStyle(Palette.info)
                            .frame(maxWidth: 80, alignment: .trailing)
                    } else {
                        Text(state.load)
                            .font(.system(size: 17, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Palette.accent)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        if resting, let start = state.restStart, let end = state.restEnd {
                            RestBar(start: start, end: end)
                        }
                        if state.exercise != nil { LiveSessionControls(state: state, compact: true) }
                    }
                }
            } compactLeading: {
                Image(systemName: resting ? "timer" : "dumbbell.fill").foregroundStyle(resting ? Palette.info : Palette.accent)
            } compactTrailing: {
                if resting {
                    RestCountdown(end: state.restEnd)
                        .font(.system(size: 13, weight: .medium, design: .monospaced))
                        .foregroundStyle(Palette.info)
                        .frame(maxWidth: 44)
                } else {
                    Text(state.timed ? state.load : "\(Fmt.number(state.weight))×\(state.reps)")
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(Palette.accent)
                        .frame(maxWidth: 64)
                }
            } minimal: {
                Image(systemName: resting ? "timer" : "dumbbell.fill").foregroundStyle(Palette.accent)
            }
        }
    }
}

/// Log, less weight, one rep fewer: each runs in the app and changes the
/// session there, which moves the activity on.
struct LiveSessionControls: View {
    let state: LiveSessionState
    let compact: Bool

    var body: some View {
        HStack(spacing: 8) {
            if !state.timed, state.weight > 0 {
                Button(intent: LiveWeightDownIntent()) {
                    chip("−\(Fmt.number(state.step))", tint: Palette.accent)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(Fmt.number(state.step)) \(state.unit.rawValue) less")
            }
            Button(intent: LiveRepsDownIntent()) {
                chip(state.timed ? "−5 s" : "−1 rep", tint: Palette.accent)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(state.timed ? "Five seconds less" : "One rep fewer")
            Button(intent: LiveLogSetIntent()) {
                Text(compact ? "LOG" : "LOG \(state.load)")
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(Palette.void)
                    .frame(maxWidth: .infinity, minHeight: 36)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Palette.ok))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Log \(state.load)")
        }
    }

    private func chip(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .medium, design: .monospaced))
            .foregroundStyle(tint)
            .padding(.horizontal, 10)
            .frame(minHeight: 36)
            .background(RoundedRectangle(cornerRadius: 8).strokeBorder(tint.opacity(0.6), lineWidth: 1))
    }
}
