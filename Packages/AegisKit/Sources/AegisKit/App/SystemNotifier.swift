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

    // "Taken" on a supplement reminder records the doses, and a water
    // reminder's button the water, also when the tap is what started the
    // app; they are sent when it can be.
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
        if let water = WaterNudges.handle(action: response.actionIdentifier) {
            // "+8 oz" or "+16 oz" on a water reminder: logged on disk at
            // once, then the model takes it (Apple Health, the next
            // reminders) and sends it on. The widgets are told before the
            // system is: the app may be suspended as soon as it is, before
            // the widgets' own watch on the log gets its turn.
            Task { @MainActor in
                let model = FoodBridge.shared.model
                model.took(water)
                #if os(iOS)
                if !FoodBridge.launchedAsDemo { GlanceWriter.shared.write(food: model) }
                #endif
                FoodBridge.shared.app?.refreshFood()
                completionHandler()
            }
            return
        } else if response.actionIdentifier == ReminderPlan.takenAction {
            SupplementReminders.handle(
                action: response.actionIdentifier, userInfo: response.notification.request.content.userInfo,
                delivered: response.notification.date)
            Task { @MainActor in FoodBridge.shared.app?.refreshFood() }
        }
        completionHandler()
    }
}
