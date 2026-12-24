#if canImport(AegisPlugins)
import AegisCore
import AegisPlugins
import Foundation
import SwiftUI

/// The plugins inside the app, tried from Diagnostics: one vitals view
/// drawn and one fuel search, with how long each took. Nothing here starts
/// the tailnet or asks a gateway.
struct LocalPluginsPanel: View {
    @State private var scene: SceneNode?
    @State private var lines: [String] = []
    @State private var running = false

    var body: some View {
        HUDPanel(title: "Plugins in the app", trailing: "fuel · reps · vitals") {
            Text("Runs vitals and fuel inside this app, without a gateway: draws the vitals Body view and searches the bundled foods.")
                .font(Theme.body(11)).foregroundStyle(Theme.dim)
                .fixedSize(horizontal: false, vertical: true)
            HUDButton(title: running ? "Running" : "Run", tint: Theme.accent) {
                guard !running else { return }
                running = true
                Task {
                    await run()
                    running = false
                }
            }
            .accessibilityHint("Opens the plugins, draws one view and searches the foods")
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line).font(Theme.mono(10)).foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let scene {
                SceneNodeView(node: scene)
            }
        }
    }

    private func run() async {
        var out: [String] = []
        let host = LocalPluginHost.shared
        let clock = ContinuousClock()
        do {
            let opened = try await clock.measure {
                try await host.open(dataRoot: LocalPlugins.dataRoot, foodsDB: LocalPlugins.foodsDB)
            }
            out.append("open: \(Self.ms(opened)) (foods.db \(LocalPlugins.foodsDB == nil ? "not bundled" : "bundled"))")
            var viewAnswer = Data()
            let drew = try await clock.measure {
                let req = try JSONSerialization.data(withJSONObject: [
                    "protocol": 1, "supports": ["surface.sheet.v1", "surface.rich.v1", "surface.bars.v1"]])
                viewAnswer = try await host.view("vitals", "body", request: req)
            }
            let view = try JSONDecoder().decode(JSONValue.self, from: viewAnswer)
            out.append("vitals body: \(Self.ms(drew)), ok \(view.objectValue?["ok"] == .bool(true))")
            scene = SceneNode(view.objectValue?["root"])
            var callAnswer = Data()
            let searched = try await clock.measure {
                let args = try JSONSerialization.data(withJSONObject: ["op": "search", "q": "banana", "limit": 5])
                callAnswer = try await host.call("fuel", "query",
                                                 context: ["origin": "device", "principal": "owner"], args: args)
            }
            let call = try JSONDecoder().decode(JSONValue.self, from: callAnswer)
            let hits = call.objectValue?["data"]?.objectValue?["hits"]?.arrayValue?.count ?? 0
            out.append("fuel search: \(Self.ms(searched)), ok \(call.objectValue?["ok"] == .bool(true)), \(hits) hits")
        } catch {
            out.append("failed: \(error)")
        }
        lines = out
    }

    private static func ms(_ d: Duration) -> String {
        let c = d.components
        return String(format: "%.1f ms", Double(c.seconds) * 1000 + Double(c.attoseconds) / 1e15)
    }
}

/// Where the plugins in the app keep their stores, and the bundled foods.
enum LocalPlugins {
    static var dataRoot: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Plugins", isDirectory: true)
    }

    static var foodsDB: URL? { Bundle.main.url(forResource: "foods", withExtension: "db") }
}
#endif
