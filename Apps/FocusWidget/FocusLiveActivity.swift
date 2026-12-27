import AegisDesign
import AegisFocus
import AppIntents
import SwiftUI
import WidgetKit

/// The focus timer's Live Activity: the ring and the time left around the
/// camera, the phase and its buttons when it is opened, and on the Lock
/// Screen. Drawn with AegisFocus's pieces; here because the buttons'
/// intents are compiled here. Aegis only, not Aegis Health.
struct FocusLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FocusActivityAttributes.self) { context in
            let over = context.state.isOver(stale: context.isStale)
            FocusLockScreenView(state: context.state, over: over) {
                FocusLiveControls(state: context.state, over: over)
            }
            .activityBackgroundTint(Palette.void.opacity(0.88))
            .activitySystemActionForegroundColor(Palette.accent)
            .widgetURL(Self.url)
        } dynamicIsland: { context in
            let state = context.state
            let over = state.isOver(stale: context.isStale)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 10) {
                        FocusLiveRing(state: state, over: over, size: 30)
                        FocusLiveTitle(state: state, over: over)
                    }
                    .padding(.leading, 4)
                    .frame(maxHeight: .infinity)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    FocusLiveClock(state: state, over: over)
                        .font(.system(size: 34, weight: .light, design: .rounded))
                        .frame(maxWidth: 116, maxHeight: .infinity, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    FocusLiveControls(state: state, over: over).padding(.top, 6)
                }
            } compactLeading: {
                FocusCompactRing(state: state, over: over)
            } compactTrailing: {
                FocusCompactClock(state: state, over: over)
            } minimal: {
                FocusLiveRing(state: state, over: over, size: 20)
            }
            .keylineTint(state.tint)
            .widgetURL(Self.url)
        }
    }

    /// Opens the timer's face.
    private static let url = URL(string: "aegis://widget/focus")
}

/// The ring beside the camera, which is also the ring in the menu bar of a
/// paired Mac. The Mac draws the island at about 0.6 of its size, but the
/// system's ring larger than that, from the slot's left edge: a slot no wider
/// than the ring cuts its right side off there.
struct FocusCompactRing: View {
    let state: FocusActivityAttributes.ContentState
    let over: Bool

    var body: some View {
        FocusIslandRoom { limited in
            FocusLiveRing(state: state, over: over, size: 20)
                .frame(width: limited ? nil : 29, alignment: .leading)
        }
    }
}

/// The time left beside the camera, and in a paired Mac's menu bar. 22 pt
/// here is 13 pt there, the size of the Mac's clock. Nothing tells the view
/// which of the two it is drawn for.
struct FocusCompactClock: View {
    let state: FocusActivityAttributes.ContentState
    let over: Bool

    var body: some View {
        FocusIslandRoom { limited in
            // Nothing where there is no room for a time: the ring then
            // stands alone.
            if !limited {
                FocusLiveClock(state: state, over: over)
                    .font(.system(size: 22, weight: .medium))
                    .minimumScaleFactor(0.7)
                    // A fixed width: the system would give a counting text
                    // all the room there is.
                    .frame(width: 63, alignment: .trailing)
            }
        }
    }
}

/// Tells its content whether the island is short of width, as on an iPhone
/// held sideways. Before iOS 27 it never is.
private struct FocusIslandRoom<Content: View>: View {
    @ViewBuilder let content: (Bool) -> Content

    var body: some View {
        if #available(iOS 27.0, *) { Reader(content: content) } else { content(false) }
    }

    @available(iOS 27.0, *)
    private struct Reader: View {
        @Environment(\.isDynamicIslandLimitedInWidth) private var limited
        let content: (Bool) -> Content

        var body: some View { content(limited) }
    }
}

/// Pause or Resume, and Stop; once time is up, the next phase and Stop.
/// Each runs in the app and changes the timer there.
struct FocusLiveControls: View {
    let state: FocusActivityAttributes.ContentState
    let over: Bool

    var body: some View {
        HStack(spacing: 8) {
            if over {
                Button(intent: FocusNextIntent()) {
                    Self.label(FocusText.startTitle(state.next), filled: state.next.tint)
                }
            } else {
                Button(intent: FocusToggleIntent()) {
                    if state.isPaused {
                        Self.label("Resume", filled: state.phase.tint)
                    } else {
                        Self.label("Pause", outlined: state.tint)
                    }
                }
            }
            Button(intent: FocusStopIntent()) { Self.label("Stop", outlined: Palette.dim) }
        }
        .buttonStyle(.plain)
    }

    private static func label(_ text: String, filled: Color? = nil, outlined: Color = .clear) -> some View {
        Text(text.uppercased())
            .font(.system(size: 13, weight: .semibold, design: .monospaced))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(filled == nil ? outlined : Palette.void)
            .frame(maxWidth: .infinity, minHeight: 36)
            .background {
                if let filled {
                    RoundedRectangle(cornerRadius: 8).fill(filled)
                } else {
                    RoundedRectangle(cornerRadius: 8).strokeBorder(outlined.opacity(0.6), lineWidth: 1)
                }
            }
            .contentShape(Rectangle())
    }
}
