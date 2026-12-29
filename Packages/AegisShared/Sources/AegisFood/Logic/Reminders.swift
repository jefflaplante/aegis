import AegisCore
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

/// One reminder as the system keeps it pending.
public struct ScheduledReminder: Equatable, Sendable {
    public enum When: Hashable, Sendable {
        /// Every week on a weekday (1 is Sunday).
        case weekly(weekday: Int)
        /// Every month on the nth of a weekday.
        case monthly(weekday: Int, ordinal: Int)
        /// Once, on a day.
        case once(day: String)
    }

    public var id: String
    public var slot: String
    public var hour: Int
    public var minute: Int
    public var when: When
    public var names: [String]

    public var title: String { "\(Slot.label(slot)) supplements" }
    public var body: String { names.joined(separator: ", ") }

    /// What the system matches to fire it. No time zone is set: the
    /// reminder follows the phone's.
    public var matching: DateComponents {
        var parts = DateComponents()
        parts.hour = hour
        parts.minute = minute
        switch when {
        case .weekly(let weekday):
            parts.weekday = weekday
        case .monthly(let weekday, let ordinal):
            parts.weekday = weekday
            parts.weekdayOrdinal = ordinal
        case .once(let day):
            let numbers = day.split(separator: "-").compactMap { Int($0) }
            if numbers.count == 3 {
                parts.year = numbers[0]
                parts.month = numbers[1]
                parts.day = numbers[2]
            }
        }
        return parts
    }

    public var repeats: Bool {
        if case .once = when { return false }
        return true
    }
}

public enum ReminderPlan {
    public static let category = "FOOD_SUPPLEMENTS"
    public static let takenAction = "FOOD_SUPPLEMENTS_TAKEN"
    static let prefix = "food.supplements."

    public static func id(day: String, slot: String) -> String { prefix + day + "." + slot }

    /// The most reminders kept pending. iOS keeps 64 for the whole app.
    public static let budget = 56

    /// What to keep pending with the system so that reminders go on
    /// without the app being opened.
    ///
    /// Each slot with something due on a weekday gets one reminder that
    /// repeats every week on that weekday. The next seven days decide
    /// which weekdays those are, so training-day and rest-day supplements
    /// fall on their own days.
    ///
    /// A slot of the coming week that is still ahead and already has a
    /// dose recorded must not fire that day, and a weekly reminder cannot
    /// skip one day. That slot's weekday gets monthly reminders instead,
    /// one for each "nth weekday of the month" except the day's own, and,
    /// when part of the slot is still open, a single reminder that day
    /// naming what is open. The next plan (app opened, "Taken", a wake in
    /// the background) puts the weekly one back. Until then that weekday
    /// has no reminder for the slot on one day a month.
    ///
    /// A reminder set earlier on the clock than the day's end (fuel's
    /// `day_end`) fires in the last hours of the day of the log before:
    /// what is due and what is recorded are that day's.
    public static func schedule(
        from now: Date, snapshot: FoodSnapshot, settings: ReminderSettings, zone: TimeZone = .current
    ) -> [ScheduledReminder] {
        struct Pair {
            var day: String
            var slot: String
            var weekday: Int
            var ordinal: Int
            var time: ReminderSettings.SlotTime
            var all: [String]
            var open: [String]
            var ahead: Bool
        }
        let calendar = FoodTime.calendar(zone)
        let dayEnd = snapshot.settings.dayEndMinutes
        func lines(_ day: String) -> [Due.Line] {
            Due.lines(on: day, supplements: snapshot.supplements, doses: snapshot.doses, settings: snapshot.settings, zone: zone)
        }
        var pairs: [Pair] = []
        for offset in 0..<7 {
            let day = FoodTime.addDays(FoodTime.day(now, zone: zone), offset, zone: zone)
            guard let midnight = FoodTime.date(day: day, zone: zone) else { continue }
            let own = lines(day)
            let before = lines(FoodTime.addDays(day, -1, zone: zone))
            for slot in Slot.all {
                let time = settings.time(slot)
                let due = (time.hour * 60 + time.minute < dayEnd ? before : own).filter { $0.slot == slot }
                guard time.on, !due.isEmpty,
                    let fire = calendar.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: midnight)
                else { continue }
                pairs.append(Pair(
                    day: day, slot: slot, weekday: calendar.component(.weekday, from: midnight),
                    ordinal: calendar.component(.weekdayOrdinal, from: midnight), time: time,
                    all: due.map(\.supplement.name), open: due.filter { !$0.taken }.map(\.supplement.name), ahead: fire > now))
            }
        }
        var spare = budget - pairs.count
        var out: [ScheduledReminder] = []
        for pair in pairs {
            func item(_ id: String, _ when: ScheduledReminder.When, _ names: [String]) -> ScheduledReminder {
                ScheduledReminder(id: id, slot: pair.slot, hour: pair.time.hour, minute: pair.time.minute, when: when, names: names)
            }
            let recorded = pair.ahead && pair.open.count < pair.all.count
            let extra = (pair.open.isEmpty ? 4 : 5) - 1
            guard recorded, spare >= extra else {
                // A weekly reminder whose time today has passed fires
                // next week first.
                out.append(item("\(prefix)w\(pair.weekday).\(pair.slot)", .weekly(weekday: pair.weekday), pair.all))
                continue
            }
            spare -= extra
            if !pair.open.isEmpty {
                out.append(item(id(day: pair.day, slot: pair.slot), .once(day: pair.day), pair.open))
            }
            for ordinal in 1...5 where ordinal != pair.ordinal {
                out.append(item(
                    "\(prefix)w\(pair.weekday)o\(ordinal).\(pair.slot)", .monthly(weekday: pair.weekday, ordinal: ordinal), pair.all))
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
    /// Registers the "Taken" action, and `also` (the water reminder's) in
    /// the same change, so neither is lost to the other. Other categories
    /// the app has are kept.
    public static func register(also: [UNNotificationCategory] = []) {
        let center = UNUserNotificationCenter.current()
        let taken = UNNotificationAction(identifier: ReminderPlan.takenAction, title: "Taken", options: [])
        let category = UNNotificationCategory(identifier: ReminderPlan.category, actions: [taken], intentIdentifiers: [])
        let ours = Set([category] + also)
        let ids = Set(ours.map(\.identifier))
        center.getNotificationCategories { existing in
            center.setNotificationCategories(existing.filter { !ids.contains($0.identifier) }.union(ours))
        }
    }

    /// Asks to send notifications. Called when the first supplement is
    /// saved, never at launch.
    public static func askPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    /// Replaces every pending supplement reminder with the plan.
    /// Each carries whose it is (`RecordsPerson.tag`), for its "Taken".
    public static func reschedule(_ plan: [ScheduledReminder], person: String? = nil) async {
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
            // The day is the one it is delivered on: a repeating
            // reminder cannot carry it.
            var info = ["food_slot": item.slot]
            info[personInfo] = person
            content.userInfo = info
            let trigger = UNCalendarNotificationTrigger(dateMatching: item.matching, repeats: item.repeats)
            try? await center.add(UNNotificationRequest(identifier: item.id, content: content, trigger: trigger))
        }
    }

    /// In a food reminder's `userInfo`: the person it was made for. Absent
    /// for the owner whose records this device has always kept.
    static let personInfo = "food_person"

    /// Whose reminder it is. Its `principal` is not known here.
    public static func person(of userInfo: [AnyHashable: Any]) -> RecordsPerson? {
        RecordsPerson.tagged(userInfo[personInfo] as? String)
    }

    /// The store a reminder's button writes to: that of the person it was
    /// made for, whoever is signed in now. Nil when there is none.
    static func store(for userInfo: [AnyHashable: Any]) -> FoodStore? {
        guard let person = person(of: userInfo) else { return nil }
        return try? FoodStore(url: FoodStore.defaultURL(for: person))
    }

    /// Takes the food reminders already on the Lock Screen away: someone
    /// else is signed in.
    public static func clearDelivered() async {
        let center = UNUserNotificationCenter.current()
        let ids = await center.deliveredNotifications().map(\.request.identifier).filter {
            $0.hasPrefix(ReminderPlan.prefix) || $0.hasPrefix(WaterNudgePlan.prefix)
        }
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    /// Records the doses for a reminder's "Taken", on the day of the log
    /// the reminder was delivered on (the day before, for one delivered
    /// earlier on the clock than the day's end). Returns false when the response is not one
    /// of these. The store is the one on disk, so it works when the app
    /// was not running.
    @discardableResult
    public static func handle(
        action: String, userInfo: [AnyHashable: Any], delivered: Date? = nil, store: FoodStore? = nil, now: Date = Date(),
        zone: TimeZone = .current
    ) -> Bool {
        guard action == ReminderPlan.takenAction, let slot = userInfo["food_slot"] as? String else { return false }
        guard let store = store ?? self.store(for: userInfo), let snapshot = try? store.snapshot() else { return true }
        let day = userInfo["food_day"] as? String
            ?? FoodTime.logDay(delivered ?? now, dayEnd: snapshot.settings.dayEndMinutes, zone: zone)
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
