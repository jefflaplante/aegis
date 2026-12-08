import Foundation
import UserNotifications

/// Posts system notifications (Notification Center on the Mac, the lock
/// screen and banners on a phone). The first one asks the user's
/// permission. Notifications are also shown while the app is in front.
final class SystemNotifier: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = SystemNotifier()

    /// Posts one notification. False when the user has not allowed them.
    func post(title: String, body: String) async -> Bool {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        var settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
            settings = await center.notificationSettings()
        }
        switch settings.authorizationStatus {
        case .authorized, .provisional: break
        default: return false
        }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        do {
            try await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
            return true
        } catch {
            return false
        }
    }

    // In front or not, show it: the user may be looking at another window.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }
}
