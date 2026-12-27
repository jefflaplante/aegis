#if os(iOS)
import AegisFitness
import UIKit
import UserNotifications

/// The iPhone app's one app delegate, adopted with
/// `@UIApplicationDelegateAdaptor(AegisAppDelegate.self)`: what a SwiftUI
/// app hears of in no other way. The Home Screen quick action goes to the
/// scene delegate, the push token to `PushBridge`, and a tap on a
/// notification to `SystemNotifier`.
public final class AegisAppDelegate: NSObject, UIApplicationDelegate {
    /// The notification delegate is in place before a tap on a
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

    /// A background push: the focus timer moved on another device, and an
    /// alarm set here may have to go (FocusSync).
    public func application(
        _ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        guard let rev = FocusWake.revision(userInfo) else {
            completionHandler(.noData)
            return
        }
        Task { @MainActor in
            AegisLaunch.start()
            let news = await FocusSync.shared.woken(rev: rev)
            completionHandler(news ? .newData : .noData)
        }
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
