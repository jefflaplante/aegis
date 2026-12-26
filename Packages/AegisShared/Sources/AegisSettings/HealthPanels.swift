import AegisCore
import AegisFitness
import AegisScene
import SwiftUI

// The parts of the Apple Health settings that both apps show.

private func note(_ text: String) -> some View {
    Text(text)
        .font(Theme.body(11)).foregroundStyle(Theme.dim)
        .fixedSize(horizontal: false, vertical: true)
}

/// How far back the first read of a category goes.
public struct HealthHistoryPanel: View {
    @ObservedObject var health: HealthSync

    public init(health: HealthSync) { self.health = health }

    public var body: some View {
        HUDPanel(title: "History") {
            HUDLabel(text: HostApp.isLocal ? "How far back" : "First upload")
            HUDSegments(
                options: HealthHistory.allCases.map { (value: $0, label: $0.title) },
                selection: Binding(get: { health.status.state.history }, set: { health.setHistory($0) }))
            note("Daily figures for the range, hourly for the last \(HealthCatalog.hourlyDays) days.")
        }
    }
}

/// When each type that is on last had something. No reading is shown.
public struct HealthLastSeenPanel: View {
    @ObservedObject var health: HealthSync

    public init(health: HealthSync) { self.health = health }

    public var body: some View {
        let state = health.status.state
        let types = HealthCatalog.types.filter { state.isOn($0.category) }
        HUDPanel(title: "Last sample seen", trailing: "By type") {
            if types.isEmpty {
                note("No category is on.")
            }
            ForEach(types, id: \.name) { type in
                let seen = state.lastSeen[type.name]
                HStack {
                    Text(type.label).font(Theme.body(12)).foregroundStyle(Theme.text)
                    Spacer()
                    Text(seen.map { HealthSyncText.time($0) } ?? "Nothing received")
                        .font(Theme.mono(11)).foregroundStyle(seen == nil ? Theme.faint : Theme.dim)
                }
                .accessibilityElement(children: .combine)
            }
            note("iOS does not tell an app when access was denied. A type that is on but shows nothing was probably not allowed in the Health app.")
        }
    }
}

/// How the screen words times and durations.
public enum HealthSyncText {
    public static func time(_ date: Date?, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let date else { return "Never" }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        if calendar.isDate(date, inSameDayAs: now) {
            formatter.setLocalizedDateFormatFromTemplate("jmm")
        } else if now.timeIntervalSince(date) < 6 * 86_400, date < now {
            formatter.setLocalizedDateFormatFromTemplate("EEE jmm")
        } else {
            formatter.setLocalizedDateFormatFromTemplate("MMM d")
        }
        // The narrow space iOS puts before AM and PM is lost in the
        // fixed-width face: a plain one is drawn.
        return formatter.string(from: date).replacingOccurrences(of: "\u{202F}", with: " ")
    }

    public static func seconds(_ value: Double) -> String {
        String(format: "%.1f s", value)
    }

    public static func run(_ run: HealthSyncRun?) -> String {
        guard let run else { return "Nothing sent yet" }
        return "\(run.records) \(run.records == 1 ? "record" : "records"), \(seconds(run.uploadSeconds))"
    }
}
