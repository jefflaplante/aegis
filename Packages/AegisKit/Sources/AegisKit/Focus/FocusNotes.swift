import AegisFocus
import Foundation
import UserNotifications

/// The notification that says time is up, with the two answers on it: on
/// an iPhone or iPad where there is no alarm, on a Mac whose menu bar has
/// no room for the timer.
enum FocusNotes {
    static let identifier = "aegis.focus.end"
    private static let category = "aegis.focus.end."
    private static let nextAction = "aegis.focus.next"
    private static let stopAction = "aegis.focus.stop"

    /// None for a program that is no app (the tests): asking raises there.
    private static var center: UNUserNotificationCenter? {
        Bundle.main.bundleURL.pathExtension == "app" ? .current() : nil
    }

    /// `timer` as it is at its end. After `seconds`, or now. False when
    /// the user has not allowed notifications.
    @MainActor
    static func post(_ timer: FocusTimer, after seconds: TimeInterval?, sound: Bool) async -> Bool {
        guard let center else { return false }
        var status = await center.notificationSettings().authorizationStatus
        if status == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
            status = await center.notificationSettings().authorizationStatus
        }
        guard status == .authorized || status == .provisional else { return false }

        // The button names the phase it starts, so there is a category for
        // each. The other features' categories stay.
        let next = timer.next
        let mine = UNNotificationCategory(
            identifier: category + next.rawValue,
            actions: [
                UNNotificationAction(identifier: nextAction, title: FocusText.startTitle(next)),
                UNNotificationAction(identifier: stopAction, title: "Stop"),
            ], intentIdentifiers: [])
        let others = await center.notificationCategories().filter { $0.identifier != mine.identifier }
        center.setNotificationCategories(others.union([mine]))

        let content = UNMutableNotificationContent()
        content.title = FocusText.doneTitle(timer.phase)
        content.body = FocusText.doneLine(timer)
        content.categoryIdentifier = mine.identifier
        if sound { content.sound = .default }
        content.interruptionLevel = .timeSensitive
        let trigger = seconds.map { UNTimeIntervalNotificationTrigger(timeInterval: max(1, $0), repeats: false) }
        do {
            // The same identifier replaces the one waiting.
            try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
            return true
        } catch {
            return false
        }
    }

    static func remove() {
        guard let center else { return }
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        center.removeDeliveredNotifications(withIdentifiers: [identifier])
    }

    /// Whether a tap was on this notification; if so it is answered.
    static func handle(_ response: UNNotificationResponse, then done: @escaping () -> Void) -> Bool {
        guard response.notification.request.identifier == identifier else { return false }
        let pressed = response.actionIdentifier
        Task { @MainActor in
            switch pressed {
            case nextAction: await FocusLiveControl.perform(.next)
            case stopAction: await FocusLiveControl.perform(.stop)
            // The notification itself: the app shows that time is up.
            default: FocusModel.shared.refresh()
            }
            done()
        }
        return true
    }
}
