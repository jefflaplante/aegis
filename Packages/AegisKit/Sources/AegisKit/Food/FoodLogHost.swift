#if os(iOS)
import AegisFood
import SwiftUI
import UIKit

/// Presents the food log sheet over the window when the model asks for it:
/// the Log button on the Nutrition page, the Home Screen quick action, or
/// the demo flag.
struct FoodLogHost: ViewModifier {
    @ObservedObject var model: AppModel

    func body(content: Content) -> some View {
        content.sheet(item: $model.foodLog) { request in
            FoodLogSheet(
                model: model.food(), start: request.start.flatMap(FoodLogTab.init(rawValue:)),
                route: request.route.flatMap(FoodDemoRoute.init(rawValue:)), demo: request.demo.flatMap(FoodLogDemo.init(rawValue:)))
        }
    }
}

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

final class AegisSceneDelegate: NSObject, UIWindowSceneDelegate {
    /// The app was started by the quick action.
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        if let item = connectionOptions.shortcutItem { FoodShortcut.handle(item) }
    }

    /// The app was already running.
    func windowScene(
        _ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem,
        completionHandler: @escaping (Bool) -> Void
    ) {
        completionHandler(FoodShortcut.handle(shortcutItem))
    }
}
#endif
