import AegisCore
import AegisFitness
import Foundation
import SwiftUI

/// What the iPhone app does first, before anything else: read the mode
/// and start what it needs. In conduit mode that is the app model and
/// Health sync's uploads to the server, as before standalone existed; in
/// standalone the plugins inside the app and Health sync's uploads to
/// vitals there. No app model is made in standalone, and nothing in it
/// reaches a server or starts the tailnet.
@MainActor
public enum AegisLaunch {
    /// The mode of this launch; nil until the first-run choice is made.
    public private(set) static var mode: AppMode?
    private static var model: AppModel?

    /// Whether a server is set up on this device: an app from before
    /// standalone, which stays in conduit mode without being asked.
    static var hasServer: Bool {
        let settings = SettingsStore.shared.load()
        return settings.endpoint.apiURL("api") != nil && !(Keychain.read(.gatewayToken) ?? "").isEmpty
    }

    public static func start() {
        mode = AppMode.current(hasServer: hasServer)
        begin()
    }

    /// The first-run choice: kept, and started at once.
    static func choose(_ chosen: AppMode, sample: Bool = false) {
        AppMode.choose(chosen)
        AppMode.setSample(sample)
        mode = chosen
        begin()
    }

    private static func begin() {
        switch mode {
        case .conduit:
            // The model first, then Health sync, in the order the app
            // always started them: the watch may have woken the app in the
            // background to ask something.
            _ = conduitModel()
            HealthSync.shared.start()
        case .standalone:
            Standalone.launch(sample: AppMode.sample()).startHealth()
            #if os(iOS)
            StandaloneWatchLink.shared.start()
            #endif
        case nil:
            break
        }
        // A merge wrote this mode's store while the app was in the other.
        if let mode, !(mode == .standalone && AppMode.sample()), MergeNotesFile.standard().takeReread(mode == .conduit ? .conduit : .standalone) {
            HealthSync.shared.readAgain()
        }
    }

    /// The one app model of the process (conduit mode).
    static func conduitModel() -> AppModel {
        if let model { return model }
        let made = AppModel()
        model = made
        return made
    }
}

/// The window's root: the conduit app, standalone, or the first-run choice.
/// Picked by the mode only.
public struct AegisRoot: View {
    @State private var mode: AppMode? = AegisLaunch.mode

    public init() {}

    public var body: some View {
        switch mode {
        case .conduit:
            RootView(model: AegisLaunch.conduitModel())
        case .standalone:
            if let standalone = Standalone.shared {
                StandaloneRoot(standalone: standalone)
            }
        case nil:
            ModeChooser { chosen, sample in
                AegisLaunch.choose(chosen, sample: sample)
                mode = chosen
            }
        }
    }
}

/// The first-run choice: this iPhone alone, or the owner's own server.
struct ModeChooser: View {
    let choose: (AppMode, Bool) -> Void

    var body: some View {
        ZStack {
            Backdrop()
            VStack(alignment: .leading, spacing: 14) {
                HUDLabel(text: "Aegis", color: Theme.accent, size: 12)
                Text("Training, nutrition and health, kept on this iPhone.")
                    .font(Theme.heading(20)).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
                Spacer().frame(height: 6)
                HUDPanel(title: "On this iPhone") {
                    Text("Your training, food and health stay on this iPhone. Nothing is sent anywhere.")
                        .font(Theme.body(11)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                    HUDButton(title: "Start on this iPhone", prominent: true) { choose(.standalone, false) }
                    HUDButton(title: "Try with sample data", tint: Theme.accent) { choose(.standalone, true) }
                    Text("Sample data is invented and kept apart from your own. Switch to your own in Settings.")
                        .font(Theme.body(11)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                }
                HUDPanel(title: "Your own server", tint: Theme.dim) {
                    Text("Aegis with your Conduit server: the assistant, your home and every plugin on it.")
                        .font(Theme.body(11)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                    HUDButton(title: "Connect to my own server", tint: Theme.dim) { choose(.conduit, false) }
                }
            }
            .padding(20)
            .frame(maxWidth: 480)
        }
        .preferredColorScheme(.dark)
    }
}
