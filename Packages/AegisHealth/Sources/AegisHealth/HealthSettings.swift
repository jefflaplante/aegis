import AegisCore
import AegisFitness
import AegisFood
import AegisScene
import AegisSettings
import SwiftUI

/// Settings: units, Apple Health, the food log's own settings
/// (diet among them), export, the sample data and About.
struct HealthSettings: View {
    @ObservedObject var home: HealthHome
    @ObservedObject var health: HealthSync = .shared
    @ObservedObject var foodHealth: FoodHealthLink = .shared
    @State private var metric = Locale.current.measurementSystem != .us
    @State private var foodSettings = false
    @State private var exported: ExportedFile?
    @State private var exporting: String?
    @State private var note: String?
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                HUDPanel(title: "Units", trailing: metric ? "metric" : "US") {
                    HUDSegments(options: [(true, "kg, cm"), (false, "lb, in")], selection: Binding(get: { metric }, set: { on in
                        metric = on
                        Task { await setUnits(on) }
                    }), verbatim: true)
                    HUDButton(title: "Food log settings, diet and goal", symbol: "slider.horizontal.3", tint: Theme.dim) {
                        foodSettings = true
                    }
                }
                TrainingSettingsPanel(training: home.trainingModel())
                TrainerSettingsPanel() { ClientCoachSwitch(coach: home.coach) }
                healthPanel
                if health.status.state.enabled {
                    HealthHistoryPanel(health: health)
                    HealthLastSeenPanel(health: health)
                }
                CoachPanel(coach: home.coach)
                BackupPanel(home: home)
                HUDPanel(title: "Export") {
                    note("Each as a CSV file, to save or send from the share sheet.")
                    HStack(spacing: 8) {
                        HUDButton(title: exporting == "fuel" ? "Exporting" : "Food log", symbol: "square.and.arrow.up", tint: Theme.dim) {
                            Task { await export("fuel", file: "food-log.csv") }
                        }
                        HUDButton(title: exporting == "reps" ? "Exporting" : "Training", symbol: "square.and.arrow.up", tint: Theme.dim) {
                            Task { await export("reps", file: "training.csv") }
                        }
                    }
                    if let exported {
                        ShareLink(item: exported.url) {
                            HStack(spacing: 7) {
                                Image(systemName: "square.and.arrow.up").font(.system(size: Theme.scaled(11), weight: .semibold))
                                Text("Share \(exported.url.lastPathComponent)".capitals).font(Theme.label(11)).tracking(1.8)
                            }
                            .foregroundStyle(Theme.void)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .frame(minHeight: Theme.minTarget)
                            .background(ChamferedRect(cut: 7).fill(Theme.accent))
                        }
                        .buttonStyle(.plain)
                    }
                }
                HUDPanel(title: "Sample data", trailing: SampleData.isOn() ? "on" : "off") {
                    HUDSwitch(title: "Show the sample data", isOn: Binding(get: { SampleData.isOn() }, set: { on in
                        SampleData.set(on)
                        note = "Close \(HostApp.name) and open it again to see \(on ? "the sample data" : "your own data")."
                    }))
                    self.note("Invented, and kept apart from your own.")
                }
                HUDPanel(title: "Privacy") {
                    self.note("Everything you log is kept on this \(HostApp.device). There is no account and no server. Looking up a barcode asks Open Food Facts, and a supplement's also the NIH label database: they get the barcode, nothing else about you. The coach, if you turn it on, sends Anthropic your questions, the label photos you send with them and the records it reads to answer, under your own account. With Coach for clients on, that is also a client's training when you ask about them, without their name. Speech in the food log is turned to text on this \(HostApp.device), and the sound is not kept.")
                    HUDButton(title: "Privacy policy", symbol: "arrow.up.right", tint: Theme.dim) { openURL(Self.policy) }
                }
                if let note {
                    Text(note).font(Theme.body(12)).foregroundStyle(Theme.warn)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HUDPanel(title: "About", trailing: Self.version) {
                    ForEach(Attributions.all) { credit in
                        VStack(alignment: .leading, spacing: 4) {
                            HUDLabel(text: credit.name, color: Theme.text, size: 11)
                            self.note(credit.text)
                            HUDButton(title: "Open", symbol: "arrow.up.right", tint: Theme.dim) { openURL(credit.link) }
                        }
                    }
                }
            }
            .padding(.vertical, 12)
            .onAppear { metric = FoodBridge.shared.model.snapshot.settings.units == "metric" }
            .environment(\.pressesLetScroll, true)
        }
        .sheet(isPresented: $foodSettings) {
            FoodLogSheet(model: FoodBridge.shared.model, route: .foodSettings, onClose: { foodSettings = false })
        }
    }

    /// Apple Health:
    /// the switch, then each category with what it reads.
    private var healthPanel: some View {
        let state = health.status.state
        let on = HealthCategory.allCases.filter { state.isOn($0) }.count
        return HUDPanel(title: "Apple Health", trailing: state.enabled ? "\(on) of \(HealthCategory.allCases.count) on" : "off") {
            HUDSwitch(title: "Read Apple Health", isOn: Binding(
                get: { health.status.state.enabled }, set: { health.setEnabled($0) }))
            if !health.available {
                note("Apple Health is not available on this \(HostApp.device). You can still log training, food and weight here.")
            } else if HostApp.device == "iPad" {
                note("An iPad has the readings your iPhone and Apple Watch put in iCloud: on the iPhone, Health has to be on in Settings, your name, iCloud.")
            }
            note(home.coach.isOn ? "Read only, and kept on this \(HostApp.device). The coach reads the categories you open to it." : "Read only, and kept on this \(HostApp.device).")
            ForEach(HealthCategory.allCases, id: \.self) { category in
                VStack(alignment: .leading, spacing: 3) {
                    HUDSwitch(title: category.title, isOn: Binding(
                        get: { health.status.state.isOn(category) },
                        set: { health.setCategory(category, on: $0) }))
                    note(category.summary)
                }
                .disabled(!state.enabled)
                .opacity(state.enabled ? 1 : 0.45)
            }
            HUDSwitch(title: "Write what I eat to Apple Health", isOn: Binding(
                get: { foodHealth.enabled }, set: { foodHealth.setEnabled($0, demo: home.sample) }))
            note("Also reads the vitamins and minerals other apps write there, and body weight and waist.")
            note("Turning one on opens the iOS permission sheet for just those types.")
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(Theme.body(11)).foregroundStyle(Theme.dim)
            .fixedSize(horizontal: false, vertical: true)
    }

    static let policy = URL(string: "https://code.jefflaplante.com/aegis/privacy.html#aegis-health")!

    static var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }

    private func setUnits(_ metric: Bool) async {
        let units = JSONValue.string(metric ? "metric" : "us")
        _ = await home.health.call("vitals", "units_set", args: ["units": units])
        _ = await home.health.call("fuel", "settings_set", args: ["units": units])
        await home.changed("vitals", views: HealthHome.healthTiles.map(\.view))
        await home.changed("fuel", views: HealthHome.nutritionTiles.map(\.view))
    }

    /// Each plugin's own export tool, as the owner's device: the file is
    /// written to the temporary folder and handed to the share sheet.
    private func export(_ plugin: String, file: String) async {
        exporting = plugin
        defer { exporting = nil }
        note = nil
        let endpoint = LocalEndpoint(plugins: home.plugins)
        do {
            let args = try JSONEncoder().encode(JSONValue.object(["format": .string("csv")]))
            let raw = try await endpoint.call(plugin, "export", args: args)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(file)
            try Data(raw.utf8).write(to: url, options: .atomic)
            exported = ExportedFile(url: url)
        } catch {
            note = "The export did not work: \(error)"
        }
    }
}

struct ExportedFile: Identifiable {
    let url: URL
    var id: String { url.path }
}
