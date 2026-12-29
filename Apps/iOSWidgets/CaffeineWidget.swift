import AegisDesign
import AegisFood
import AppIntents
import SwiftUI
import WidgetKit

// The caffeine widget and its coffee button. The widget is here and not
// in the package because the button runs an App Intent, which the system
// finds only in the extension's own code.

/// Logs the standard coffee order from the Home Screen. The food log is
/// in the app's container, out of this extension's reach, so the tap is
/// left in the shared container: the widgets count it at once, and the
/// app logs it (and sends it on) the next time it runs.
struct LogStandardCoffeeIntent: AppIntent {
    static let title: LocalizedStringResource = "Log my standard coffee"
    static let description = IntentDescription("Logs your standard coffee order now.")
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        guard let glance = FoodGlance.stored() else { throw GlanceIntentError.noLog }
        var taps = CoffeeTaps.stored()
        taps.add(Coffee.standard, at: Date(), person: glance.person)
        taps.store()
        return .result()
    }
}

/// Takes back the coffee just logged from the widget.
struct UndoStandardCoffeeIntent: AppIntent {
    static let title: LocalizedStringResource = "Undo the coffee just logged"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        var taps = CoffeeTaps.stored()
        if taps.undo(at: Date(), person: FoodGlance.stored()?.person) { taps.store() }
        return .result()
    }
}

/// Caffeine today, what is still in the body and when it clears. On the
/// Home Screen its corner has a button that logs the standard coffee,
/// and for two minutes after that takes it back.
struct CaffeineWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: FoodWidgetKind.caffeine, provider: FoodGlanceProvider.caffeine) { entry in
            CaffeineEntryView(entry: entry) {
                if entry.hasFigures { CoffeeButton(undo: entry.undo != nil) }
            }
        }
        .configurationDisplayName("Caffeine")
        .description("Today's caffeine against 400 mg, an estimate of what is still in your system, and when it falls under 50 mg.")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular])
    }
}

/// The caffeine widgets' corner button: the standard coffee, or for two
/// minutes after one is tapped, Undo.
struct CoffeeButton: View {
    let undo: Bool

    var body: some View {
        if undo {
            Button(intent: UndoStandardCoffeeIntent()) { GlanceChip("Undo", tint: Palette.warn) }
                .buttonStyle(.plain)
                .accessibilityLabel("Undo the coffee just logged")
        } else {
            Button(intent: LogStandardCoffeeIntent()) { GlanceChip("+ Latte") }
                .buttonStyle(.plain)
                .accessibilityLabel("Log \(Coffee.standard.name)")
        }
    }
}
