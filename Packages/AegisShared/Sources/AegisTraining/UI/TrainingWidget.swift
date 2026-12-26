import AegisCore
import AegisDesign
import SwiftUI
#if canImport(WidgetKit)
import WidgetKit
#endif

/// The next routine of the rotation and how long ago the last session
/// was. A plain view that is told its size: the widget wraps it, and a
/// test can draw it without one.
public struct TrainingGlanceView: View {
    private let glance: TrainingGlance?
    private let date: Date
    private let family: GlanceFamily

    public init(glance: TrainingGlance?, date: Date, family: GlanceFamily) {
        self.glance = glance
        self.date = date
        self.family = family
    }

    public var body: some View {
        if let glance {
            let days = glance.daysSince(date)
            let since = days.map(TrainingGlance.words(daysSince:)) ?? "No session yet"
            VStack(alignment: .leading, spacing: 5) {
                GlanceLabel("Training")
                GlanceLabel("Next", color: Palette.faint, size: 9)
                Text(glance.next ?? "No routine in the rotation")
                    .font(GlanceStyle.body(glance.next == nil ? 13 : 17)).foregroundStyle(glance.next == nil ? Palette.dim : Palette.text)
                    .lineLimit(2).minimumScaleFactor(0.75)
                if glance.next != nil {
                    Text(glance.exercises == 1 ? "1 exercise" : "\(glance.exercises) exercises")
                        .font(GlanceStyle.mono(10)).foregroundStyle(Palette.dim)
                }
                Spacer(minLength: 0)
                GlanceLabel("Last session", color: Palette.faint, size: 9)
                Text(since).font(GlanceStyle.mono(12)).foregroundStyle(days == 0 ? Palette.ok : Palette.text).lineLimit(1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Training")
            .accessibilityValue("Next: \(glance.next ?? "no routine in the rotation"). Last session: \(since.lowercased()).")
        } else {
            GlanceEmpty("Training", symbol: "dumbbell.fill", hint: "Open Training in \(HostApp.name)", family: family)
        }
    }
}

#if os(iOS) && canImport(WidgetKit)
struct TrainingGlanceEntry: TimelineEntry {
    let date: Date
    let glance: TrainingGlance?
}

struct TrainingGlanceProvider: TimelineProvider {
    private static func sample(at now: Date) -> TrainingGlance {
        TrainingGlance(next: "Upper body", exercises: 6, last: now.addingTimeInterval(-2 * 86400))
    }

    func placeholder(in context: Context) -> TrainingGlanceEntry {
        TrainingGlanceEntry(date: Date(), glance: Self.sample(at: Date()))
    }

    func getSnapshot(in context: Context, completion: @escaping (TrainingGlanceEntry) -> Void) {
        let now = Date()
        let stored = GlanceStore.read(TrainingGlance.self, name: TrainingGlance.file)
        completion(TrainingGlanceEntry(date: now, glance: stored ?? (context.isPreview ? Self.sample(at: now) : nil)))
    }

    /// The count of days moves at midnight: an entry for now and one for
    /// each of the next seven midnights.
    func getTimeline(in context: Context, completion: @escaping (Timeline<TrainingGlanceEntry>) -> Void) {
        let now = Date()
        let glance = GlanceStore.read(TrainingGlance.self, name: TrainingGlance.file)
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let midnights = (1...7).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
        completion(Timeline(entries: ([now] + midnights).map { TrainingGlanceEntry(date: $0, glance: glance) }, policy: .atEnd))
    }
}

/// The Home Screen widget. The widget extension's bundle lists it.
public struct TrainingWidget: Widget {
    public static let kind = "dev.aegis.widget.training"

    public init() {}

    public var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: TrainingGlanceProvider()) { entry in
            TrainingGlanceView(glance: entry.glance, date: entry.date, family: .small)
                .widgetURL(GlanceStore.url("training"))
                .containerBackground(for: .widget) { GlanceStyle.background }
        }
        .configurationDisplayName("Training")
        .description("The next routine in your rotation and how long ago your last session was.")
        .supportedFamilies([.systemSmall])
    }
}
#endif
