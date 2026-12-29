#if os(iOS) && canImport(WidgetKit)
import AegisCore
import AegisDesign
import SwiftUI
import WidgetKit

// The food log's Home Screen and Lock Screen widgets. The widget
// extension's bundle lists them and adds nothing. They read the file the
// app leaves (`FoodGlance`) and work the figures out for the moment each
// entry is shown, so they move on without the app.

public struct FoodGlanceEntry: TimelineEntry {
    public let date: Date
    /// The app's file with the coffees tapped since counted in.
    let glance: FoodGlance?
    /// The latest coffee tapped on the widget, while it can be taken
    /// back.
    public let undo: CoffeeTap?
    /// Whether there is anything to draw: with nothing from the app the
    /// widget says to open it, and has no button.
    public var hasFigures: Bool { glance != nil }
}

extension CoffeeTaps {
    public static func stored() -> CoffeeTaps { GlanceStore.read(CoffeeTaps.self, name: file) ?? CoffeeTaps() }

    /// What the widgets count and offer to take back: the taps of the
    /// person whose figures they show, not another's still waiting.
    static func shown() -> CoffeeTaps {
        CoffeeTaps(taps: stored().of(FoodGlance.stored()?.person).taps.map {
            var tap = $0
            tap.person = nil
            return tap
        })
    }

    /// Writes the taps and has the food widgets drawn again.
    public func store() {
        GlanceStore.write(self, name: Self.file)
        for kind in FoodWidgetKind.all { WidgetCenter.shared.reloadTimelines(ofKind: kind) }
    }
}

extension WaterTaps {
    public static func stored() -> WaterTaps { GlanceStore.read(WaterTaps.self, name: file) ?? WaterTaps() }

    /// What the widgets count and offer to take back: the taps of the
    /// person whose figures they show, not another's still waiting.
    static func shown() -> WaterTaps {
        WaterTaps(taps: stored().of(FoodGlance.stored()?.person).taps.map {
            var tap = $0
            tap.person = nil
            return tap
        })
    }

    /// Writes the taps and has the food widgets drawn again.
    public func store() {
        GlanceStore.write(self, name: Self.file)
        for kind in FoodWidgetKind.all { WidgetCenter.shared.reloadTimelines(ofKind: kind) }
    }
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
        glance.water = WaterGlance(byDay: [day: 1420], lastAt: now.addingTimeInterval(-3600))
        return glance
    }

    public static func stored() -> FoodGlance? { GlanceStore.read(FoodGlance.self, name: file) }
}

/// Reads the app's file. What differs between the two widgets is when
/// their entries fall.
public struct FoodGlanceProvider: TimelineProvider {
    /// The moments after now to make entries for.
    let moments: (FoodGlance?, Date) -> [Date]

    public static let caffeine = FoodGlanceProvider(moments: FoodWidgetKind.caffeineMoments)

    public func placeholder(in context: Context) -> FoodGlanceEntry {
        FoodGlanceEntry(date: Date(), glance: .sample(at: Date()), undo: nil)
    }

    public func getSnapshot(in context: Context, completion: @escaping (FoodGlanceEntry) -> Void) {
        let now = Date()
        let taps = CoffeeTaps.shown()
        // The gallery shows something to look at even before the app
        // has written anything.
        let glance = FoodGlance.stored()?.adding(taps.taps) ?? (context.isPreview ? .sample(at: now) : nil)
        completion(FoodGlanceEntry(date: now, glance: glance, undo: taps.undoable(at: now)))
    }

    public func getTimeline(in context: Context, completion: @escaping (Timeline<FoodGlanceEntry>) -> Void) {
        let now = Date()
        let taps = CoffeeTaps.shown()
        let glance = FoodGlance.stored()?.adding(taps.taps)
        // One more entry where the offer to take a coffee back ends.
        let dates = ([now] + moments(glance, now) + [taps.undoEnds(after: now)].compactMap { $0 }).sorted()
        completion(
            Timeline(entries: dates.map { FoodGlanceEntry(date: $0, glance: glance, undo: taps.undoable(at: $0)) }, policy: .atEnd))
    }
}

public enum FoodWidgetKind {
    public static let caffeine = "dev.aegis.widget.caffeine"
    public static let macros = "dev.aegis.widget.macros"
    public static let water = "dev.aegis.widget.water"
    public static let drinks = "dev.aegis.widget.drinks"
    public static let all = [caffeine, macros, water, drinks]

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

/// What the caffeine widget draws for an entry. The widget itself is in
/// the widget extension, because its button runs an intent that has to
/// be the extension's own; `action` is that button.
public struct CaffeineEntryView<Action: View>: View {
    @Environment(\.widgetFamily) private var family
    private let entry: FoodGlanceEntry
    private let action: Action

    public init(entry: FoodGlanceEntry, @ViewBuilder action: () -> Action) {
        self.entry = entry
        self.action = action()
    }

    public var body: some View {
        CaffeineGlanceView(
            state: entry.glance?.caffeine(at: entry.date), family: GlanceFamily(family), action: AnyView(action)
        )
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

// MARK: Water

public struct WaterGlanceEntry: TimelineEntry {
    public let date: Date
    /// The app's file with the glasses tapped since counted in.
    public let glance: FoodGlance?
    /// The latest glass tapped, while it can be taken back.
    public let undo: WaterTap?
    public var state: WaterState? { glance?.water(at: date) }
    /// One glass, as the button logs it.
    public var glassMl: Double { glance?.water?.settings.glassMl ?? WaterSettings().glassMl }
    public var metric: Bool { glance?.water?.settings.metric ?? false }
}

/// Reads the app's file with the glasses tapped since. The pace moves
/// with the clock: an entry every half hour.
public struct WaterGlanceProvider: TimelineProvider {
    public init() {}

    public func placeholder(in context: Context) -> WaterGlanceEntry {
        WaterGlanceEntry(date: Date(), glance: .sample(at: Date()), undo: nil)
    }

    public func getSnapshot(in context: Context, completion: @escaping (WaterGlanceEntry) -> Void) {
        let now = Date()
        let taps = WaterTaps.shown()
        let stored = FoodGlance.stored().flatMap { $0.water == nil ? nil : $0 }
        let glance = stored?.adding(glasses: taps.taps) ?? (context.isPreview ? .sample(at: now) : nil)
        completion(WaterGlanceEntry(date: now, glance: glance, undo: taps.undoable(at: now)))
    }

    public func getTimeline(in context: Context, completion: @escaping (Timeline<WaterGlanceEntry>) -> Void) {
        let now = Date()
        let taps = WaterTaps.shown()
        let glance = FoodGlance.stored().flatMap { $0.water == nil ? nil : $0 }?.adding(glasses: taps.taps)
        var dates = [now] + (1...24).map { now.addingTimeInterval(Double($0) * 1800) }
        if let end = taps.undoEnds(after: now) { dates.append(end) }
        if let end = glance?.dayEnds(after: now) { dates.append(end.addingTimeInterval(1)) }
        completion(Timeline(
            entries: dates.sorted().map { WaterGlanceEntry(date: $0, glance: glance, undo: taps.undoable(at: $0)) }, policy: .atEnd))
    }
}

/// What the water widget draws for an entry. The widget is in the
/// extension, for its intents; `action` is the Home Screen button, and
/// `button` wraps the whole Lock Screen widget in the button that logs a
/// glass. The URL and the background stay on the outside: inside a
/// button's label they take the tap from it.
public struct WaterEntryView<Action: View>: View {
    @Environment(\.widgetFamily) private var family
    private let entry: WaterGlanceEntry
    private let action: Action
    private let button: ((AnyView) -> AnyView)?

    public init(entry: WaterGlanceEntry, button: ((AnyView) -> AnyView)? = nil, @ViewBuilder action: () -> Action) {
        self.entry = entry
        self.button = button
        self.action = action()
    }

    public var body: some View {
        let glance = GlanceFamily(family)
        let view = AnyView(WaterGlanceView(state: entry.state, family: glance, action: AnyView(action)))
        let tappable = glance.isLockScreen && entry.state != nil ? button : nil
        (tappable?(view) ?? view)
            .widgetURL(tappable == nil ? GlanceStore.url("water") : nil)
            .containerBackground(for: .widget) { GlanceStyle.background }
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
// MARK: Caffeine and water

public struct DrinksGlanceEntry: TimelineEntry {
    public let date: Date
    /// The app's file with the coffees and glasses tapped since counted in.
    let glance: FoodGlance?
    /// The latest coffee tapped, while it can be taken back.
    public let coffeeUndo: CoffeeTap?
    /// The latest glass tapped, while it can be taken back.
    public let waterUndo: WaterTap?
    /// Whether the caffeine half has anything to draw and so a button.
    public var hasCaffeine: Bool { glance != nil }
    public var caffeine: CaffeineState? { glance?.caffeine(at: date) }
    public var water: WaterState? { glance?.water(at: date) }
    /// One glass, as the water half's button logs it.
    public var glassMl: Double { glance?.water?.settings.glassMl ?? WaterSettings().glassMl }
    public var metric: Bool { glance?.water?.settings.metric ?? false }
}

/// Reads the app's file with the coffees and glasses tapped since, for
/// the widget that shows both.
public struct DrinksGlanceProvider: TimelineProvider {
    public init() {}

    public func placeholder(in context: Context) -> DrinksGlanceEntry {
        DrinksGlanceEntry(date: Date(), glance: .sample(at: Date()), coffeeUndo: nil, waterUndo: nil)
    }

    public func getSnapshot(in context: Context, completion: @escaping (DrinksGlanceEntry) -> Void) {
        let now = Date()
        let coffee = CoffeeTaps.shown()
        let water = WaterTaps.shown()
        let glance = DrinksGlance.glance(FoodGlance.stored(), coffee: coffee, water: water)
            ?? (context.isPreview ? .sample(at: now) : nil)
        completion(DrinksGlanceEntry(
            date: now, glance: glance, coffeeUndo: coffee.undoable(at: now), waterUndo: water.undoable(at: now)))
    }

    public func getTimeline(in context: Context, completion: @escaping (Timeline<DrinksGlanceEntry>) -> Void) {
        let now = Date()
        let coffee = CoffeeTaps.shown()
        let water = WaterTaps.shown()
        let glance = DrinksGlance.glance(FoodGlance.stored(), coffee: coffee, water: water)
        let dates = DrinksGlance.moments(now: now, glance: glance, coffee: coffee, water: water)
        completion(Timeline(
            entries: dates.map {
                DrinksGlanceEntry(date: $0, glance: glance, coffeeUndo: coffee.undoable(at: $0), waterUndo: water.undoable(at: $0))
            },
            policy: .atEnd))
    }
}

/// Caffeine on the left and water on the right, each drawn as its own
/// small widget is, with a hairline between. The widget is in the
/// extension, for its intents; `coffee` and `water` are each half's
/// button. A half with nothing to show yet says so on its own.
public struct DrinksEntryView<Coffee: View, Water: View>: View {
    private let entry: DrinksGlanceEntry
    private let coffee: Coffee
    private let water: Water

    public init(entry: DrinksGlanceEntry, @ViewBuilder coffee: () -> Coffee, @ViewBuilder water: () -> Water) {
        self.entry = entry
        self.coffee = coffee()
        self.water = water()
    }

    public var body: some View {
        HStack(spacing: 14) {
            CaffeineGlanceView(state: entry.caffeine, family: .small, action: AnyView(coffee))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Rectangle().fill(Palette.line).frame(width: 1)
            WaterGlanceView(state: entry.water, family: .small, action: AnyView(water))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .widgetURL(GlanceStore.url("food"))
        .containerBackground(for: .widget) { GlanceStyle.background }
    }
}
#endif
