import Foundation
import UserNotifications

/// When each slot's reminder fires, and whether it does. On by default.
public struct ReminderSettings: Codable, Equatable, Sendable {
    public struct SlotTime: Codable, Equatable, Sendable {
        public var on: Bool
        public var hour: Int
        public var minute: Int
        public init(on: Bool = true, hour: Int, minute: Int) {
            self.on = on
            self.hour = hour
            self.minute = minute
        }
    }

    public var slots: [String: SlotTime]

    public init() {
        slots = [
            "morning": SlotTime(hour: 8, minute: 0), "midday": SlotTime(hour: 12, minute: 30),
            "evening": SlotTime(hour: 18, minute: 0), "bed": SlotTime(hour: 21, minute: 30),
        ]
    }

    public func time(_ slot: String) -> SlotTime { slots[slot] ?? SlotTime(on: false, hour: 9, minute: 0) }

    static let key = "reminders"

    public static func load(_ store: FoodStore) -> ReminderSettings {
        guard let text = try? store.text(key), let value = try? JSONDecoder().decode(ReminderSettings.self, from: Data(text.utf8))
        else { return ReminderSettings() }
        return value
    }

    public func save(_ store: FoodStore) throws {
        try store.setText(Self.key, String(decoding: try JSONEncoder().encode(self), as: UTF8.self))
    }
}

/// One reminder to schedule: a slot on a day that has supplements due
/// and none recorded.
public struct PlannedReminder: Equatable, Sendable {
    public var id: String
    public var day: String
    public var slot: String
    public var fire: Date
    public var names: [String]

    public var title: String { "\(Slot.label(slot)) supplements" }
    public var body: String { names.joined(separator: ", ") }
}

public enum ReminderPlan {
    public static let category = "FOOD_SUPPLEMENTS"
    public static let takenAction = "FOOD_SUPPLEMENTS_TAKEN"
    static let prefix = "food.supplements."

    public static func id(day: String, slot: String) -> String { prefix + day + "." + slot }

    /// The reminders for the next `days` days. A slot is left out when it
    /// is switched off, has nothing due, its time has passed, or every
    /// supplement due in it already has a dose recorded.
    public static func planned(
        from now: Date, days: Int = 7, snapshot: FoodSnapshot, settings: ReminderSettings, zone: TimeZone = .current
    ) -> [PlannedReminder] {
        let calendar = FoodTime.calendar(zone)
        var out: [PlannedReminder] = []
        for offset in 0..<days {
            let day = FoodTime.addDays(FoodTime.day(now, zone: zone), offset, zone: zone)
            let lines = Due.lines(on: day, supplements: snapshot.supplements, doses: snapshot.doses, settings: snapshot.settings, zone: zone)
            for slot in Slot.all {
                let time = settings.time(slot)
                let open = lines.filter { $0.slot == slot && !$0.taken }
                guard time.on, !open.isEmpty, let midnight = FoodTime.date(day: day, zone: zone),
                    let fire = calendar.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: midnight), fire > now
                else { continue }
                out.append(PlannedReminder(id: id(day: day, slot: slot), day: day, slot: slot, fire: fire, names: open.map(\.supplement.name)))
            }
        }
        return out
    }

    /// The doses a "Taken" on a reminder records: one for each supplement
    /// due in the slot that has none yet.
    public static func doses(
        takenOn day: String, slot: String, snapshot: FoodSnapshot, at: Date = Date(), zone: TimeZone = .current
    ) -> [Dose] {
        Due.lines(on: day, supplements: snapshot.supplements, doses: snapshot.doses, settings: snapshot.settings, zone: zone)
            .filter { $0.slot == slot && !$0.taken }
            .map { Dose(supplementID: $0.supplement.id, day: day, slot: slot, at: FoodTime.stamp(at, zone: zone)) }
    }
}

/// The system side of the reminders. The app's notification delegate
/// hands "Taken" to `handle`.
public enum SupplementReminders {
    /// Registers the "Taken" action. Other categories the app has are kept.
    public static func register() {
        let center = UNUserNotificationCenter.current()
        let taken = UNNotificationAction(identifier: ReminderPlan.takenAction, title: "Taken", options: [])
        let category = UNNotificationCategory(identifier: ReminderPlan.category, actions: [taken], intentIdentifiers: [])
        center.getNotificationCategories { existing in
            center.setNotificationCategories(existing.filter { $0.identifier != ReminderPlan.category }.union([category]))
        }
    }

    /// Asks to send notifications. Called when the first supplement is
    /// saved, never at launch.
    public static func askPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    /// Replaces every pending supplement reminder with the plan.
    public static func reschedule(_ plan: [PlannedReminder], zone: TimeZone = .current) async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(ReminderPlan.prefix) }
        center.removePendingNotificationRequests(withIdentifiers: pending)
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
        for item in plan {
            let content = UNMutableNotificationContent()
            content.title = item.title
            content.body = item.body
            content.sound = .default
            content.categoryIdentifier = ReminderPlan.category
            content.userInfo = ["food_day": item.day, "food_slot": item.slot]
            let parts = FoodTime.calendar(zone).dateComponents([.year, .month, .day, .hour, .minute], from: item.fire)
            let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: item.id, content: content, trigger: trigger))
        }
    }

    /// Records the doses for a reminder's "Taken". Returns false when the
    /// response is not one of these. The store is the one on disk, so it
    /// works when the app was not running.
    @discardableResult
    public static func handle(action: String, userInfo: [AnyHashable: Any], store: FoodStore? = nil, now: Date = Date()) -> Bool {
        guard action == ReminderPlan.takenAction, let day = userInfo["food_day"] as? String, let slot = userInfo["food_slot"] as? String
        else { return false }
        guard let store = store ?? (try? FoodStore(url: FoodStore.defaultURL())), let snapshot = try? store.snapshot() else { return true }
        let doses = ReminderPlan.doses(takenOn: day, slot: slot, snapshot: snapshot, at: now)
        try? store.save(doses, now: now)
        NotificationCenter.default.post(name: .foodStoreChanged, object: nil)
        return true
    }
}

public extension Notification.Name {
    /// The food store changed outside the model (a reminder's "Taken").
    static let foodStoreChanged = Notification.Name("AegisFood.storeChanged")
}
