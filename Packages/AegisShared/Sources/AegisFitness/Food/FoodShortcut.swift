#if os(iOS)
import AegisCore
import UIKit

/// The Home Screen quick action "Log food". Aegis sets it while it runs
/// (`offer`), so that it can take it away on a household member's
/// connection; Aegis Health has it in Info.plist
/// (`UIApplicationShortcutItems` in project.yml).
public enum FoodShortcut {
    public static let type = "dev.aegis.ios.logfood"

    /// Shows or removes the quick action. The system keeps it between
    /// launches.
    @MainActor
    static func offer(_ on: Bool) {
        guard !HostApp.isLocal else { return }
        let others = (UIApplication.shared.shortcutItems ?? []).filter { $0.type != type }
        let ours = UIApplicationShortcutItem(
            type: type, localizedTitle: "Log food", localizedSubtitle: nil,
            icon: UIApplicationShortcutIcon(systemImageName: "fork.knife"), userInfo: nil)
        UIApplication.shared.shortcutItems = on ? others + [ours] : others
    }

    @MainActor
    @discardableResult
    public static func handle(_ item: UIApplicationShortcutItem) -> Bool {
        guard item.type == type else { return false }
        FoodBridge.shared.requestLog()
        return true
    }
}

/// Hears the quick action. A SwiftUI app gets a scene delegate only through
/// an app delegate, which is AegisKit's `AegisAppDelegate`.
public final class AegisSceneDelegate: NSObject, UIWindowSceneDelegate {
    /// The app was started by the quick action.
    public func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        if let item = connectionOptions.shortcutItem { FoodShortcut.handle(item) }
    }

    /// The app was already running.
    public func windowScene(
        _ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem,
        completionHandler: @escaping (Bool) -> Void
    ) {
        completionHandler(FoodShortcut.handle(shortcutItem))
    }
}
#endif
