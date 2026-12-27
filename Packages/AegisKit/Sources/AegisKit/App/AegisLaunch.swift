import AegisCore
import AegisFitness
import Foundation
import SwiftUI

/// What the iPhone app does first, before anything else: the app model,
/// then Health sync's uploads to the server, in the order the app always
/// started them (the watch may have woken the app in the background to ask
/// something, a button of the focus timer's Live Activity or alarm wants the
/// timer, and a HealthKit wake is delivered only to observers that are
/// in place).
@MainActor
public enum AegisLaunch {
    private static var model: AppModel?

    public static func start() {
        RetiredStandalone.remove()
        _ = appModel()
        FocusSetup.start()
        HealthSync.shared.start()
    }

    /// The one app model of the process.
    static func appModel() -> AppModel {
        if let model { return model }
        let made = AppModel()
        model = made
        #if os(iOS)
        // A button of the focus timer's Live Activity or alarm, or a push,
        // may have started the app in the background.
        FocusSync.shared.bring = { [weak made] in await made?.wakeConnection(timeout: 25) ?? false }
        #endif
        return made
    }
}

/// The window's root on the iPhone.
public struct AegisRoot: View {
    public init() {}

    public var body: some View {
        RootView(model: AegisLaunch.appModel())
    }
}

/// What is left of standalone mode, which this app had in test builds and
/// Aegis Health is now: its folders beside the app's own stores, the notes
/// of a merge between the two, and the chosen mode. Taken away once, at
/// launch. Nothing of the server's side is in any of them: the training,
/// food and health stores, their queues and their sync positions are other
/// folders and are not touched, and neither are the server's settings.
enum RetiredStandalone {
    /// Under Application Support.
    static let folders = ["Standalone", "Standalone-Sample", "Plugins", "Aegis/merge"]
    static let keys = ["aegis.mode", "aegis.mode.sample"]

    static func remove(
        in support: URL? = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
        defaults: UserDefaults = .standard
    ) {
        for key in keys where defaults.object(forKey: key) != nil { defaults.removeObject(forKey: key) }
        guard let support else { return }
        for folder in folders {
            let url = support.appendingPathComponent(folder, isDirectory: true)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }
}
