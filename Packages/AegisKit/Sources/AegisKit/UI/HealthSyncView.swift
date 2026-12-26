import AegisCore
import AegisDesign
import AegisScene
import SwiftUI

/// Config > Health sync (iPhone). What is sent, when it last went, and
/// what each type last had. Laid over the window like Config. No reading
/// is shown here: only switches, times, counts and seconds.
struct HealthSyncView: View {
    let model: AppModel
    @ObservedObject var health: HealthSync
    @ObservedObject var foodHealth: FoodHealthLink = .shared
    /// Set once the user has read where health data goes and agreed
    /// (App Store Review Guidelines 5.1.2(i) and 5.1.3): asked the first
    /// time sync is switched on, never again.
    @AppStorage(HealthSyncView.consentKey) private var consented = false
    @State private var askingConsent = false

    static let consentKey = "aegis.health.sendConsent"
    static let consentTitle = "Before health data leaves this iPhone"
    static let consentMessage = "Aegis sends the categories you switch on to your own Conduit server, and to nobody else. The assistant on that server may pass them to the AI service you set it up with, to answer you and to draw your Health page. You can switch any category off, or all of sync, at any time here."

    var body: some View {
        ZStack {
            Theme.void.ignoresSafeArea()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        HUDLabel(text: "Health sync", color: Theme.accent, size: 12)
                        Spacer()
                        HUDButton(title: "Close", tint: Theme.dim) { model.showHealthSync = false }
                    }
                    if health.demo {
                        note("This is the demo: the times and counts are invented, nothing is read from Health and nothing is sent.")
                    }
                    master
                    categories
                    food
                    history
                    lastSeen
                    recent
                    HUDButton(title: "Open Config", tint: Theme.dim) {
                        model.showHealthSync = false
                        model.showSettings = true
                    }
                }
                .padding(20)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
                .environment(\.pressesLetScroll, true)
            }
        }
        .transition(.opacity)
        .alert(Self.consentTitle, isPresented: $askingConsent) {
            Button("Send to my server") {
                consented = true
                health.setEnabled(true)
            }
            Button("Not now", role: .cancel) {}
        } message: {
            Text(Self.consentMessage)
        }
    }

    /// Switching sync on asks first, once; switching off never asks.
    private func setSync(_ on: Bool) {
        if on, !consented, !health.demo {
            askingConsent = true
        } else {
            health.setEnabled(on)
        }
    }

    private var state: HealthSyncState { health.status.state }

    private func note(_ text: String, color: Color = Theme.dim) -> some View {
        Text(text)
            .font(Theme.body(11)).foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Panels

    private var master: some View {
        HUDPanel(title: "iPhone", trailing: health.status.syncing ? "uploading" : nil) {
            HUDSwitch(title: "Send health data to Conduit", isOn: Binding(
                get: { state.enabled }, set: { setSync($0) }))
            note("From this iPhone only. These categories are read, never written. They go to your Conduit server, whose assistant may pass them to the AI service it uses.")
            HStack(alignment: .top, spacing: 12) {
                figure("Last upload", HealthSyncText.time(state.lastUpload?.at), detail: HealthSyncText.run(state.lastUpload))
                figure("Waiting", "\(health.status.waiting)", detail: health.status.waiting == 1 ? "type to catch up" : "types to catch up")
            }
            HUDButton(title: "Upload now", prominent: true) { health.uploadNow() }
                .disabled(!state.enabled || health.status.syncing || health.demo)
                .opacity(state.enabled ? 1 : 0.5)
            if let error = state.lastError {
                note(error, color: Theme.warn)
            }
            note("Health data cannot be read while the phone is locked. Uploads catch up after you unlock it.")
        }
    }

    private func figure(_ label: String, _ value: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HUDLabel(text: label)
            Text(value).font(Theme.mono(17)).foregroundStyle(Theme.text)
            Text(detail).font(Theme.body(11)).foregroundStyle(Theme.dim)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var categories: some View {
        let on = HealthCategory.allCases.filter { state.isOn($0) }.count
        return HUDPanel(title: "Categories", trailing: "\(on) of \(HealthCategory.allCases.count) on") {
            ForEach(HealthCategory.allCases, id: \.self) { category in
                VStack(alignment: .leading, spacing: 3) {
                    HUDSwitch(title: category.title, isOn: Binding(
                        get: { state.isOn(category) }, set: { health.setCategory(category, on: $0) }))
                    note(category.summary)
                    if state.isOn(category), state.serverOff.contains(category.rawValue) {
                        note("Switched off on the server (the Sync and privacy tile), so it is not read here.", color: Theme.warn)
                    }
                }
            }
            note("Turning one on opens the iOS permission sheet for just those types.")
        }
    }

    private var food: some View {
        HUDPanel(title: "Food log", trailing: foodHealth.enabled ? "on" : "off") {
            HUDSwitch(title: "Food and supplements", isOn: Binding(
                get: { foodHealth.enabled }, set: { foodHealth.setEnabled($0, demo: health.demo) }))
            note("Writes the nutrients of the food, drinks and supplements you log here to Health, and each drink as a number of standard drinks. Reads the vitamin and mineral amounts other apps wrote there, so your totals count them. Medications are never read or written.")
            note("Turning it on opens the iOS permission sheet for the nutrition types. With Body on, the waist is read too.")
        }
    }

    private var history: some View {
        HUDPanel(title: "History") {
            HUDLabel(text: "First upload")
            HUDSegments(
                options: HealthHistory.allCases.map { (value: $0, label: $0.title) },
                selection: Binding(get: { state.history }, set: { health.setHistory($0) }))
            note("Daily figures for the range, hourly for the last \(HealthCatalog.hourlyDays) days.")
        }
    }

    private var lastSeen: some View {
        let types = HealthCatalog.types.filter { state.isOn($0.category) }
        return HUDPanel(title: "Last sample seen", trailing: "By type") {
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

    @ViewBuilder
    private var recent: some View {
        if !state.recent.isEmpty {
            HUDPanel(title: "Last uploads", trailing: "tailnet · upload") {
                ForEach(Array(state.recent.enumerated()), id: \.offset) { _, run in
                    HStack {
                        Text("\(HealthSyncText.time(run.at))\(run.background ? " · background" : "")")
                            .font(Theme.body(12)).foregroundStyle(Theme.text)
                        Spacer()
                        Text("\(HealthSyncText.seconds(run.connectSeconds)) · \(HealthSyncText.seconds(run.uploadSeconds))")
                            .font(Theme.mono(11)).foregroundStyle(Theme.dim)
                    }
                    .accessibilityElement(children: .combine)
                }
                note("How long the tailnet connection took to come up, and how long the upload took. A background wake has about 20 seconds for both.")
            }
        }
    }
}

/// How the screen words times and durations.
enum HealthSyncText {
    static func time(_ date: Date?, now: Date = Date(), calendar: Calendar = .current) -> String {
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

    static func seconds(_ value: Double) -> String {
        String(format: "%.1f s", value)
    }

    static func run(_ run: HealthSyncRun?) -> String {
        guard let run else { return "Nothing sent yet" }
        return "\(run.records) \(run.records == 1 ? "record" : "records"), \(seconds(run.uploadSeconds))"
    }
}
