import AegisFood
import SwiftUI
import UserNotifications
#if os(iOS)
import UIKit
#endif

/// Presents the food log sheet over the window when the model asks for it:
/// the Log button on the Nutrition page, the Home Screen quick action, the
/// Mac's File > Log Food, or the demo flag.
struct FoodLogHost: ViewModifier {
    @ObservedObject var model: AppModel

    func body(content: Content) -> some View {
        content.sheet(item: $model.foodLog) { request in
            FoodLogSheet(
                model: model.food(), start: request.start.flatMap(FoodLogTab.init(rawValue:)),
                route: request.route.flatMap(FoodDemoRoute.init(rawValue:)), demo: request.demo.flatMap(FoodLogDemo.init(rawValue:)),
                onClose: { model.foodLog = nil })
            #if os(macOS)
                // A Mac sheet takes the size it is given: a phone's column,
                // taller, and wider for the tiles. It grows with the window.
                .frame(minWidth: 600, idealWidth: 640, maxWidth: 760, minHeight: 700, idealHeight: 860)
            #endif
        }
    }
}

#if os(iOS)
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
    /// The notification delegate is in place before a tap on a push
    /// notification that started the app is delivered.
    public func application(
        _ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = SystemNotifier.shared
        return true
    }

    /// The APNs device token for push notifications (AppModel+Push).
    public func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { @MainActor in PushBridge.shared.registered(token: deviceToken) }
    }

    public func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        Task { @MainActor in PushBridge.shared.failed(error) }
    }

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
