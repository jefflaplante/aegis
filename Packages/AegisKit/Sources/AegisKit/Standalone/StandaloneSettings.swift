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

    var body: some View {
        NavigationStack {
            Form {
                Section("Units") {
                    Picker("Units", selection: $metric) {
                        Text("kg, cm").tag(true)
                        Text("lb, in").tag(false)
                    }
                    .onChange(of: metric) { _, on in Task { await setUnits(on) } }
                    Button("Food log settings, diet and goal") { foodSettings = true }
                }
                Section {
                    Toggle("Read Apple Health", isOn: Binding(get: { health.status.state.enabled }, set: { health.setEnabled($0) }))
                    ForEach(HealthCategory.allCases, id: \.self) { category in
                        Toggle(isOn: Binding(
                            get: { health.status.state.isOn(category) },
                            set: { health.setCategory(category, on: $0) })) {
                            VStack(alignment: .leading) {
                                Text(category.title)
                                Text(category.summary).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .disabled(!health.status.state.enabled)
                    }
                    Toggle("Write what I eat to Apple Health", isOn: Binding(
                        get: { foodHealth.enabled }, set: { foodHealth.setEnabled($0, demo: standalone.sample) }))
                } header: {
                    Text("Apple Health")
                } footer: {
                    Text("Read only, and kept on this iPhone.")
                }
                Section("Export") {
                    Button(exporting == "fuel" ? "Exporting…" : "Food log (CSV)") { Task { await export("fuel", file: "food-log.csv") } }
                    Button(exporting == "reps" ? "Exporting…" : "Training (CSV)") { Task { await export("reps", file: "training.csv") } }
                    if let note { Text(note).font(.caption).foregroundStyle(.secondary) }
                }
                Section {
                    Toggle("Sample data", isOn: Binding(get: { AppMode.sample() }, set: { on in
                        AppMode.setSample(on)
                        note = "Open Aegis again to see \(on ? "the sample data" : "your own data")."
                    }))
                } footer: {
                    Text("Invented, and kept apart from your own.")
                }
                Section("About") {
                    LabeledContent("Version", value: Self.version)
                    ForEach(Attributions.all) { credit in
                        VStack(alignment: .leading, spacing: 4) {
                            Link(credit.name, destination: credit.link)
                            Text(credit.text).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Section {
                    Button("Connect to a Conduit server") { askServer = true }
                } footer: {
                    Text("Aegis then works with your own Conduit server instead. What is on this iPhone stays here.")
                }
            }
            .navigationTitle("Settings")
        }
        .sheet(isPresented: $foodSettings) {
            FoodLogSheet(model: FoodBridge.shared.model, route: .foodSettings, onClose: { foodSettings = false })
        }
        .sheet(item: $exported) { file in
            ShareLink(item: file.url) { Label("Share \(file.url.lastPathComponent)", systemImage: "square.and.arrow.up") }
                .padding()
                .presentationDetents([.height(160)])
        }
        .alert("Connect to a Conduit server?", isPresented: $askServer) {
            Button("Connect") {
                AppMode.choose(.conduit)
                note = "Open Aegis again to set up the connection."
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The next time Aegis opens, it asks for your server. Your data on this iPhone is kept for when you come back.")
        }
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
