#if os(iOS)
import AegisFitness
import UIKit
import UserNotifications

/// The iPhone app's one app delegate, adopted with
/// `@UIApplicationDelegateAdaptor(AegisAppDelegate.self)`: what a SwiftUI
/// app hears of in no other way. The Home Screen quick action goes to the
/// scene delegate, the push token to `PushBridge`, and a tap on a
/// notification to `SystemNotifier`, in both modes.
public final class AegisAppDelegate: NSObject, UIApplicationDelegate {
    /// The notification delegate is in place before a tap on a
    /// notification that started the app is delivered.
    public func application(
        _ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = SystemNotifier.shared
        // Nothing reaches this iPhone from the server in standalone, also
        // when the server could not be told that the mode was changed: the
        // token it has stops working. Conduit mode registers again.
        if AegisLaunch.mode == .standalone { application.unregisterForRemoteNotifications() }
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
#endif
