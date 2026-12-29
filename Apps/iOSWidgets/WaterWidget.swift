import AegisDesign
import AegisFood
import AppIntents
import SwiftUI
import WidgetKit

// The water widget, the Log water control and their intents. Here and
// not in the package because the system finds an App Intent only in the
// extension's own code.

/// Logs one glass of water now. The food log is in the app's container,
/// out of this extension's reach, so the glass is left in the shared
/// container: the widgets count it at once, and the app logs it (and
/// sends it on) the next time it runs. The reminders are planned again
/// here, from the widgets' file, so one does not come for water just drunk.
struct LogWaterGlassIntent: AppIntent {
    static let title: LocalizedStringResource = "Log a glass of water"
    static let description = IntentDescription("Logs one glass of water now, the size set in the app.")

    func perform() async throws -> some IntentResult {
        // Without the app's file nobody's log is on show (no one with a
        // food log is signed in): the glass would be no one's.
        guard let glance = FoodGlance.stored() else { throw GlanceIntentError.noLog }
        var taps = WaterTaps.stored()
        taps.add(ml: glance.water?.settings.glassMl ?? WaterSettings().glassMl, at: Date(), person: glance.person)
        taps.store()
        await WaterIntents.replan(glance, taps)
        return .result()
    }
}

/// Takes back the glass just logged from the widget.
struct UndoWaterGlassIntent: AppIntent {
    static let title: LocalizedStringResource = "Undo the glass of water just logged"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        var taps = WaterTaps.stored()
        let glance = FoodGlance.stored()
        if taps.undo(at: Date(), person: glance?.person) {
            taps.store()
            await WaterIntents.replan(glance, taps)
        }
        return .result()
    }
}

enum GlanceIntentError: Error, CustomLocalizedStringResourceConvertible {
    case noLog

    var localizedStringResource: LocalizedStringResource { "Open Aegis first." }
}

enum WaterIntents {
    /// The water reminders again, with the glasses tapped counted in.
    static func replan(_ glance: FoodGlance?, _ taps: WaterTaps) async {
        guard let glance = glance?.adding(glasses: taps.of(glance?.person).taps), let water = glance.water else { return }
        await WaterNudges.reschedule(glance.waterNudges(now: Date()), settings: water.settings, person: glance.person)
    }
}

/// Today's water against the goal. On the Home Screen a button logs a
/// glass and, for two minutes after, takes it back; on the Lock Screen
/// the whole widget logs a glass.
struct WaterWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: FoodWidgetKind.water, provider: WaterGlanceProvider()) { entry in
            WaterWidgetView(entry: entry)
        }
        .configurationDisplayName("Water")
        .description("Today's water against your goal and the day's pace. Tap to log a glass.")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular])
    }
}

struct WaterWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: WaterGlanceEntry

    var body: some View {
        let glass = WaterFormat.add(entry.glassMl, metric: entry.metric)
        switch family {
        case .accessoryCircular, .accessoryRectangular:
            WaterEntryView(entry: entry, button: { view in
                AnyView(Button(intent: LogWaterGlassIntent()) { view }
                    .buttonStyle(.plain)
                    .accessibilityHint("Logs \(glass) of water"))
            }) { EmptyView() }
        default:
            WaterEntryView(entry: entry) {
                if entry.state != nil { WaterGlassButton(undo: entry.undo != nil, glass: glass) }
            }
        }
    }
}

/// The water widgets' corner button: a glass, or for two minutes after
/// one is tapped, Undo. `glass` is the amount as written, "+16 oz".
struct WaterGlassButton: View {
    let undo: Bool
    let glass: String

    var body: some View {
        if undo {
            Button(intent: UndoWaterGlassIntent()) { GlanceChip("Undo", tint: Palette.warn) }
                .buttonStyle(.plain)
                .accessibilityLabel("Undo the glass of water just logged")
        } else {
            Button(intent: LogWaterGlassIntent()) { GlanceChip("+ " + glass.dropFirst()) }
                .buttonStyle(.plain)
                .accessibilityLabel("Log \(glass) of water")
        }
    }
}

/// "Log water" for Control Center, the Lock Screen's controls and the
/// Action button: one glass, as the widget logs it.
struct LogWaterControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "dev.aegis.control.water") {
            ControlWidgetButton(action: LogWaterGlassIntent()) {
                Label("Log water", systemImage: "drop.fill")
            }
        }
        .displayName("Log water")
        .description("Logs one glass of water in your food log.")
    }
}
