import AegisCore
import AegisFitness
import AegisFood
import SwiftUI

/// Standalone's Settings: units, Apple Health, the food log's own settings
/// (diet among them), export, the sample data, About, and the one entry
/// that leads to a server.
struct StandaloneSettings: View {
    @ObservedObject var standalone: Standalone
    @ObservedObject var health: HealthSync = .shared
    @ObservedObject var foodHealth: FoodHealthLink = .shared
    @State private var metric = Locale.current.measurementSystem != .us
    @State private var foodSettings = false
    @State private var exported: ExportedFile?
    @State private var exporting: String?
    @State private var note: String?
    @State private var askServer = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                HUDPanel(title: "Units", trailing: metric ? "metric" : "US") {
                    HUDSegments(options: [(true, "kg, cm"), (false, "lb, in")], selection: $metric, verbatim: true)
                        .onChange(of: metric) { _, on in Task { await setUnits(on) } }
                    HUDButton(title: "Food log settings, diet and goal", symbol: "slider.horizontal.3", tint: Theme.dim) {
                        foodSettings = true
                    }
                }
                healthPanel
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
                HUDPanel(title: "Sample data", trailing: AppMode.sample() ? "on" : "off") {
                    HUDSwitch(title: "Show the sample data", isOn: Binding(get: { AppMode.sample() }, set: { on in
                        AppMode.setSample(on)
                        note = "Open Aegis again to see \(on ? "the sample data" : "your own data")."
                    }))
                    self.note("Invented, and kept apart from your own.")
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
                // The sample is invented: it is never merged.
                if !standalone.sample, AegisLaunch.hasServer {
                    MergePanel(mode: .standalone) { MergeSetup.standalone(standalone) }
                }
                HUDPanel(title: "Conduit server") {
                    self.note("Aegis then works with your own Conduit server instead. What is on this iPhone stays here, until you merge it there yourself under Data between modes.")
                    HUDButton(title: "Connect to a Conduit server", tint: Theme.dim) { askServer = true }
                }
            }
            .padding(.vertical, 12)
            .environment(\.pressesLetScroll, true)
        }
        .sheet(isPresented: $foodSettings) {
            FoodLogSheet(model: FoodBridge.shared.model, route: .foodSettings, onClose: { foodSettings = false })
        }
        .decision(askServer ? Decision(
            id: "standalone.connect", label: "Conduit server", title: "Connect to a Conduit server?",
            message: "The next time Aegis opens, it asks for your server. Your data on this iPhone is kept for when you come back.",
            confirmTitle: "Connect",
            confirm: { _ in
                askServer = false
                AppMode.choose(.conduit)
                note = "Open Aegis again to set up the connection."
            },
            cancel: { askServer = false }) : nil)
    }

    /// Apple Health, as Config > Health sync has it in conduit mode:
    /// the switch, then each category with what it reads.
    private var healthPanel: some View {
        let state = health.status.state
        let on = HealthCategory.allCases.filter { state.isOn($0) }.count
        return HUDPanel(title: "Apple Health", trailing: state.enabled ? "\(on) of \(HealthCategory.allCases.count) on" : "off") {
            HUDSwitch(title: "Read Apple Health", isOn: Binding(
                get: { health.status.state.enabled }, set: { health.setEnabled($0) }))
            note("Read only, and kept on this iPhone.")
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
                get: { foodHealth.enabled }, set: { foodHealth.setEnabled($0, demo: standalone.sample) }))
            note("Also reads the vitamins and minerals other apps write there, and body weight and waist.")
            note("Turning one on opens the iOS permission sheet for just those types.")
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(Theme.body(11)).foregroundStyle(Theme.dim)
            .fixedSize(horizontal: false, vertical: true)
    }

    static var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }

    private func setUnits(_ metric: Bool) async {
        let units = JSONValue.string(metric ? "metric" : "us")
        _ = await standalone.health.call("vitals", "units_set", args: ["units": units])
        _ = await standalone.health.call("fuel", "settings_set", args: ["units": units])
        await standalone.changed("vitals", views: Standalone.healthTiles.map(\.view))
        await standalone.changed("fuel", views: Standalone.nutritionTiles.map(\.view))
    }

    /// Each plugin's own export tool, as the owner's device: the file is
    /// written to the temporary folder and handed to the share sheet.
    private func export(_ plugin: String, file: String) async {
        exporting = plugin
        defer { exporting = nil }
        note = nil
        let endpoint = LocalEndpoint(plugins: standalone.plugins)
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
