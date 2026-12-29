import Foundation
import UserNotifications

/// The system side of the water reminders: the phone keeps the plan's
/// reminders pending, and their "+8 oz" and "+16 oz" buttons log water
/// without opening the app. The app's notification delegate hands those
/// to `handle`. iPhone only: the Mac neither plans nor shows them.
public enum WaterNudges {
    /// Registers the reminder's two buttons, named in the owner's units,
    /// when they are not already. Other categories are kept. At launch
    /// they go with the supplements' (`SupplementReminders.register(also:)`);
    /// this follows a change of units.
    public static func register(_ settings: WaterSettings) async {
        let center = UNUserNotificationCenter.current()
        let category = category(settings)
        let existing = await center.notificationCategories()
        if let had = existing.first(where: { $0.identifier == WaterNudgePlan.category }),
            had.actions.map(\.title) == category.actions.map(\.title)
        {
            return
        }
        center.setNotificationCategories(existing.filter { $0.identifier != WaterNudgePlan.category }.union([category]))
    }

    /// The reminder's category: its "+8 oz" and "+16 oz" buttons (250 ml
    /// and 500 ml in metric). Neither opens the app.
    public static func category(_ settings: WaterSettings) -> UNNotificationCategory {
        let small = UNNotificationAction(
            identifier: WaterNudgePlan.smallAction, title: WaterFormat.add(settings.smallMl, metric: settings.metric), options: [])
        let large = UNNotificationAction(
            identifier: WaterNudgePlan.largeAction, title: WaterFormat.add(settings.largeMl, metric: settings.metric), options: [])
        return UNNotificationCategory(identifier: WaterNudgePlan.category, actions: [small, large], intentIdentifiers: [])
    }

    /// Replaces every pending water reminder with the plan. Nothing is
    /// added without permission; permission is never asked here.
    public static func reschedule(_ plan: [WaterNudge], settings: WaterSettings, person: String? = nil) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(WaterNudgePlan.prefix) }
        center.removePendingNotificationRequests(withIdentifiers: pending)
        let status = await center.notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional, !plan.isEmpty else { return }
        await register(settings)
        let calendar = Calendar.current
        for nudge in plan.prefix(WaterNudgePlan.budget) {
            let content = UNMutableNotificationContent()
            content.title = "Water"
            content.body = nudge.body
            content.sound = .default
            content.categoryIdentifier = WaterNudgePlan.category
            content.threadIdentifier = "food.water"
            var info = ["food_water_day": nudge.day]
            info[SupplementReminders.personInfo] = person
            content.userInfo = info
            let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: nudge.at)
            let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: nudge.id, content: content, trigger: trigger))
        }
    }

    /// Logs the water a reminder's button names, now, into the store on
    /// disk (so it works when the button is what started the app). Nil
    /// when the response is not one of these.
    @discardableResult
    public static func handle(action: String, userInfo: [AnyHashable: Any] = [:], store: FoodStore? = nil, now: Date = Date(), zone: TimeZone = .current) -> Water? {
        guard action == WaterNudgePlan.smallAction || action == WaterNudgePlan.largeAction else { return nil }
        guard let store = store ?? SupplementReminders.store(for: userInfo), let snapshot = try? store.snapshot() else { return nil }
        let settings = snapshot.settings.water
        let ml = action == WaterNudgePlan.smallAction ? settings.smallMl : settings.largeMl
        let water = Water(
            day: FoodTime.logDay(now, dayEnd: snapshot.settings.dayEndMinutes, zone: zone), at: FoodTime.stamp(now, zone: zone),
            ml: FoodMath.round2(ml))
        guard (try? store.save([water], now: now)) != nil else { return nil }
        NotificationCenter.default.post(name: .foodStoreChanged, object: nil)
        return water
    }
}
