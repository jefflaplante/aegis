import AegisCore
import AegisFood
import Foundation
import UserNotifications

/// Posts system notifications (Notification Center on the Mac, the lock
/// screen and banners on a phone). The first one asks the user's
/// permission. Notifications are also shown while the app is in front.
final class SystemNotifier: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = SystemNotifier()

    /// Posts one notification. False when the user has not allowed them.
    /// `askPermission` false never shows the permission prompt (for
    /// notifications caused by someone else, such as a relayed message):
    /// without permission already given, nothing is posted.
    func post(title: String, body: String, askPermission: Bool = true) async -> Bool {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        var settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined, askPermission {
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

    // A push notification, the focus timer's, or a button on a food reminder.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        // A notification of the gateway's (AppModel+Push): the gateway says
        // which thread it is about once the app is connected.
        if let push = PushPayload(userInfo: response.notification.request.content.userInfo) {
            Task { @MainActor in
                PushBridge.shared.tapped(push)
                completionHandler()
            }
            return
        }
        // The focus timer's end, or one of its two answers.
        if FocusNotes.handle(response, then: completionHandler) { return }
        FoodReminderTap.handle(response, then: completionHandler)
    }
}
