#if os(iOS) && canImport(WidgetKit)
import AegisCore
import AegisDesign
import SwiftUI
import WidgetKit

// The food log's Home Screen and Lock Screen widgets. The widget
// extension's bundle lists them and adds nothing. They read the file the
// app leaves (`FoodGlance`) and work the figures out for the moment each
// entry is shown, so they move on without the app.

struct FoodGlanceEntry: TimelineEntry {
    let date: Date
    let glance: FoodGlance?
}

extension FoodGlance {
    /// Invented figures for the widget gallery and the moment before the
    /// first real entry.
    static func sample(at now: Date) -> FoodGlance {
        var glance = FoodGlance(dayEnd: DayEnd.standard)
        let day = glance.day(at: now)
        glance.doses = [
            CaffeineDose(at: now.addingTimeInterval(-5 * 3600), day: day, mg: 95),
            CaffeineDose(at: now.addingTimeInterval(-1.5 * 3600), day: day, mg: 95),
        ]
        glance.targets[day] = MacroFigures(kcal: 2400, protein: 140, carbs: 300, fat: 70)
        glance.logged[day] = MacroFigures(kcal: 1180, protein: 74, carbs: 138, fat: 36)
        return glance
    }

    static func stored() -> FoodGlance? { GlanceStore.read(FoodGlance.self, name: file) }
}

/// Reads the app's file. What differs between the two widgets is when
/// their entries fall.
struct FoodGlanceProvider: TimelineProvider {
    /// The moments after now to make entries for.
    let moments: (FoodGlance?, Date) -> [Date]

    func placeholder(in context: Context) -> FoodGlanceEntry {
        FoodGlanceEntry(date: Date(), glance: .sample(at: Date()))
    }

    func getSnapshot(in context: Context, completion: @escaping (FoodGlanceEntry) -> Void) {
        let now = Date()
        // The gallery shows something to look at even before the app
        // has written anything.
        completion(FoodGlanceEntry(date: now, glance: FoodGlance.stored() ?? (context.isPreview ? .sample(at: now) : nil)))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<FoodGlanceEntry>) -> Void) {
        let now = Date()
        let glance = FoodGlance.stored()
        let dates = [now] + moments(glance, now)
        completion(Timeline(entries: dates.map { FoodGlanceEntry(date: $0, glance: glance) }, policy: .atEnd))
    }
}

public enum FoodWidgetKind {
    public static let caffeine = "dev.aegis.widget.caffeine"
    public static let macros = "dev.aegis.widget.macros"
    public static let all = [caffeine, macros]

    /// Caffeine decays all the time: an entry every half hour for twelve
    /// hours, then the timeline is made again.
    static func caffeineMoments(_ glance: FoodGlance?, _ now: Date) -> [Date] {
        (1...24).map { now.addingTimeInterval(Double($0) * 1800) }
    }

    /// The day's totals change only when the app logs something (it
    /// tells the widgets) and when the day of the log ends.
    static func macroMoments(_ glance: FoodGlance?, _ now: Date) -> [Date] {
        guard let glance, let end = glance.dayEnds(after: now) else { return [now.addingTimeInterval(6 * 3600)] }
        return [end.addingTimeInterval(1)]
    }
}

private struct CaffeineEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: FoodGlanceEntry

    var body: some View {
        CaffeineGlanceView(state: entry.glance?.caffeine(at: entry.date), family: GlanceFamily(family))
            .widgetURL(GlanceStore.url("caffeine"))
            .containerBackground(for: .widget) { GlanceStyle.background }
    }
}

private struct MacrosEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: FoodGlanceEntry

    var body: some View {
        MacrosGlanceView(state: entry.glance?.macros(at: entry.date), family: GlanceFamily(family))
            .widgetURL(GlanceStore.url("food"))
            .containerBackground(for: .widget) { GlanceStyle.background }
    }
}

/// Caffeine today, what is still in the body and when it clears.
public struct CaffeineWidget: Widget {
    public init() {}

    public var body: some WidgetConfiguration {
        StaticConfiguration(kind: FoodWidgetKind.caffeine, provider: FoodGlanceProvider(moments: FoodWidgetKind.caffeineMoments)) { entry in
            CaffeineEntryView(entry: entry)
        }
        .configurationDisplayName("Caffeine")
        .description("Today's caffeine against 400 mg, an estimate of what is still in your system, and when it falls under 50 mg.")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular])
    }
}

/// Today's energy and macros against the targets.
public struct MacrosWidget: Widget {
    public init() {}

    public var body: some WidgetConfiguration {
        StaticConfiguration(kind: FoodWidgetKind.macros, provider: FoodGlanceProvider(moments: FoodWidgetKind.macroMoments)) { entry in
            MacrosEntryView(entry: entry)
        }
        .configurationDisplayName("Today's food")
        .description("Energy left today, and protein, carbohydrate and fat against your targets.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}
#endif
