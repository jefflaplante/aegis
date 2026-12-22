import AegisDesign
import AegisFood
import SwiftUI
import WidgetKit

/// Caffeine and water side by side, two squares wide: each half as its
/// small widget draws it, with its own button (the coffee, a glass, or
/// Undo for two minutes after). Here and not in the package for those
/// buttons' intents.
struct DrinksWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: FoodWidgetKind.drinks, provider: DrinksGlanceProvider()) { entry in
            DrinksEntryView(entry: entry) {
                if entry.hasCaffeine { CoffeeButton(undo: entry.coffeeUndo != nil) }
            } water: {
                if entry.water != nil {
                    WaterGlassButton(undo: entry.waterUndo != nil, glass: WaterFormat.add(entry.glassMl, metric: entry.metric))
                }
            }
        }
        .configurationDisplayName("Caffeine and Water")
        .description("Today's caffeine and what is still in your system, beside today's water against your goal. A button on each logs a coffee or a glass.")
        .supportedFamilies([.systemMedium])
    }
}
