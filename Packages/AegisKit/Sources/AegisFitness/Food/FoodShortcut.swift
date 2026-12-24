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

/// A SwiftUI app hears a quick action only through a scene delegate, and
/// gets one only through an app delegate. The app adopts this with
/// `@UIApplicationDelegateAdaptor(AegisAppDelegate.self)`; it does nothing
/// else.
public final class AegisAppDelegate: NSObject, UIApplicationDelegate {
    public func application(
        _ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = AegisSceneDelegate.self
        return configuration
    }
}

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
