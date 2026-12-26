#if os(iOS)
import UIKit

/// The Home Screen quick action "Log food" (`UIApplicationShortcutItems`
/// in project.yml).
public enum FoodShortcut {
    public static let type = "dev.aegis.ios.logfood"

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
