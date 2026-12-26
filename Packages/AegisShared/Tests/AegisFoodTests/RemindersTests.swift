import UserNotifications
import XCTest
@testable import AegisFood

/// Monday 2 March 2026 (a training day) and Tuesday (a rest day) in Los
/// Angeles. D3 and omega-3 in the morning every day, creatine at midday
/// on training days, zinc in the evening on rest days, magnesium at bed.
final class RemindersTests: XCTestCase {
    private let zone = Fixture.la

    private func snapshot(doses: [Dose] = []) -> FoodSnapshot {
        var s = FoodSnapshot()
        s.supplements = [Fixture.d3, Fixture.omega, Fixture.creatine, Fixture.magnesium, Fixture.zinc]
        s.settings = FoodSettings(trainingDays: "mon,wed,fri")
        s.doses = doses
        return s
    }

    private func dose(_ supplement: Supplement, day: Int, slot: String) -> Dose {
        Dose(id: "\(supplement.id)-\(day)-\(slot)", supplementID: supplement.id, day: Fixture.day(day), slot: slot, at: "2026-03-0\(day)T08:00:00-08:00")
    }

    func testDefaultTimes() {
        let settings = ReminderSettings()
        XCTAssertEqual(settings.time("morning"), .init(on: true, hour: 8, minute: 0))
        XCTAssertEqual(settings.time("midday"), .init(on: true, hour: 12, minute: 30))
        XCTAssertEqual(settings.time("evening"), .init(on: true, hour: 18, minute: 0))
        XCTAssertEqual(settings.time("bed"), .init(on: true, hour: 21, minute: 30))
        // A slot it does not know is off.
        XCTAssertFalse(settings.time("teatime").on)
    }

    private func schedule(_ now: Date, doses: [Dose] = [], settings: ReminderSettings = ReminderSettings()) -> [ScheduledReminder] {
        ReminderPlan.schedule(from: now, snapshot: snapshot(doses: doses), settings: settings, zone: zone)
    }

    func testEverySlotRepeatsWeeklyOnItsWeekdays() {
        // 07:00 on Monday. Weekday 2 is Monday.
        let plan = schedule(Fixture.at(2, 7, 0, zone: zone))
        // Training days (Mon, Wed, Fri) have morning, midday and bed;
        // rest days have morning, evening and bed: 7 x 3.
        XCTAssertEqual(plan.count, 21)
        XCTAssertTrue(plan.allSatisfy(\.repeats))
        XCTAssertEqual(
            plan.prefix(6).map(\.id),
            [
                "food.supplements.w2.morning", "food.supplements.w2.midday", "food.supplements.w2.bed",
                "food.supplements.w3.morning", "food.supplements.w3.evening", "food.supplements.w3.bed",
            ])
        XCTAssertEqual(plan[0].when, .weekly(weekday: 2))
        XCTAssertEqual(plan[0].names, ["Acme algae omega-3", "Acme vitamin D3"])
        XCTAssertEqual(plan[0].title, "Morning supplements")
        XCTAssertEqual(plan[0].body, "Acme algae omega-3, Acme vitamin D3")
        XCTAssertEqual(plan[1].names, ["Acme creatine"])
        XCTAssertEqual(plan[4].names, ["Acme zinc"])
        XCTAssertEqual(plan[0].matching, DateComponents(hour: 8, minute: 0, weekday: 2))
        XCTAssertEqual(plan[2].matching, DateComponents(hour: 21, minute: 30, weekday: 2))
        // Midday only on the training days, evening only on the others.
        XCTAssertEqual(Set(plan.filter { $0.slot == "midday" }.map(\.when)), [.weekly(weekday: 2), .weekly(weekday: 4), .weekly(weekday: 6)])
        XCTAssertEqual(
            Set(plan.filter { $0.slot == "evening" }.map(\.when)),
            [.weekly(weekday: 1), .weekly(weekday: 3), .weekly(weekday: 5), .weekly(weekday: 7)])
        XCTAssertEqual(Set(plan.map(\.id)).count, plan.count)
    }

    func testATimeAlreadyPastTodayChangesNothing() {
        // 09:00 on Monday: the morning's 08:00 has gone. Its weekly
        // reminder is still kept, and fires next Monday first.
        XCTAssertEqual(schedule(Fixture.at(2, 9, 0, zone: zone)), schedule(Fixture.at(2, 7, 0, zone: zone)))
        // The plan is the same from any day of the week but for its order.
        XCTAssertEqual(
            Set(schedule(Fixture.at(5, 13, 0, zone: zone)).map(\.id)), Set(schedule(Fixture.at(2, 7, 0, zone: zone)).map(\.id)))
    }

    func testASlotWithNothingDueGetsNone() {
        var s = snapshot()
        s.supplements = [Fixture.magnesium]
        let plan = ReminderPlan.schedule(from: Fixture.at(2, 7, 0, zone: zone), snapshot: s, settings: ReminderSettings(), zone: zone)
        XCTAssertEqual(plan.count, 7)
        XCTAssertEqual(Set(plan.map(\.slot)), ["bed"])
        s.supplements = []
        XCTAssertEqual(ReminderPlan.schedule(from: Fixture.at(2, 7, 0, zone: zone), snapshot: s, settings: ReminderSettings(), zone: zone), [])
    }

    func testASlotRecordedAheadOfItsTimeDoesNotFireThatDay() {
        let now = Fixture.at(2, 7, 0, zone: zone)
        // Magnesium recorded for Monday's bed slot; D3 alone of the two
        // morning ones. 2 March is the first Monday of the month.
        let doses = [dose(Fixture.magnesium, day: 2, slot: "bed"), dose(Fixture.d3, day: 2, slot: "morning")]
        let plan = schedule(now, doses: doses)
        let monday = plan.filter { $0.id.contains(".w2") || $0.id.contains("2026-03-02") }
        XCTAssertEqual(
            monday.map(\.id),
            [
                // Morning: once today for what is open, then every Monday
                // but the first of a month.
                "food.supplements.2026-03-02.morning",
                "food.supplements.w2o2.morning", "food.supplements.w2o3.morning", "food.supplements.w2o4.morning",
                "food.supplements.w2o5.morning",
                "food.supplements.w2.midday",
                // Bed: nothing today.
                "food.supplements.w2o2.bed", "food.supplements.w2o3.bed", "food.supplements.w2o4.bed", "food.supplements.w2o5.bed",
            ])
        XCTAssertEqual(monday[0].when, .once(day: "2026-03-02"))
        XCTAssertFalse(monday[0].repeats)
        XCTAssertEqual(monday[0].names, ["Acme algae omega-3"])
        XCTAssertEqual(monday[0].matching, DateComponents(year: 2026, month: 3, day: 2, hour: 8, minute: 0))
        XCTAssertEqual(monday[1].when, .monthly(weekday: 2, ordinal: 2))
        XCTAssertEqual(monday[1].names, ["Acme algae omega-3", "Acme vitamin D3"])
        XCTAssertEqual(monday[1].matching, DateComponents(hour: 8, minute: 0, weekday: 2, weekdayOrdinal: 2))
        // Nothing that can fire on Monday 2 March names the bed slot.
        XCTAssertFalse(monday.contains { $0.slot == "bed" && ($0.when == .weekly(weekday: 2) || $0.when == .monthly(weekday: 2, ordinal: 1)) })
        // The other days are weekly as before.
        XCTAssertEqual(plan.count, 21 - 2 + 5 + 4)

        // A dose that was undone leaves the slot weekly.
        var undone = dose(Fixture.magnesium, day: 2, slot: "bed")
        undone.deleted = true
        XCTAssertEqual(schedule(now, doses: [undone]), schedule(now))

        // Recorded, and its time has passed: weekly again.
        let both = [dose(Fixture.d3, day: 2, slot: "morning"), dose(Fixture.omega, day: 2, slot: "morning")]
        XCTAssertEqual(schedule(Fixture.at(2, 9, 0, zone: zone), doses: both), schedule(Fixture.at(2, 9, 0, zone: zone)))
    }

    func testThePlanStaysWithinTheBudgetAndCoversEveryWeekday() {
        // Every slot of the coming week recorded ahead of time.
        var doses: [Dose] = []
        for day in 2...8 {
            for supplement in [Fixture.d3, Fixture.omega, Fixture.creatine, Fixture.magnesium, Fixture.zinc] {
                for slot in ["morning", "midday", "evening", "bed"] { doses.append(dose(supplement, day: day, slot: slot)) }
            }
        }
        let plan = schedule(Fixture.at(2, 0, 30, zone: zone), doses: doses)
        XCTAssertLessThanOrEqual(plan.count, ReminderPlan.budget)
        XCTAssertEqual(Set(plan.map(\.id)).count, plan.count)
        // Whatever was left out of the budget is weekly: no weekday and
        // slot is without a reminder.
        func weekday(_ item: ScheduledReminder) -> Int? {
            switch item.when {
            case .weekly(let weekday), .monthly(let weekday, _): return weekday
            case .once: return nil
            }
        }
        let covered = Set(plan.compactMap { item in weekday(item).map { "\($0).\(item.slot)" } })
        XCTAssertEqual(covered.count, 21)
        XCTAssertTrue(plan.contains { $0.when == .weekly(weekday: 1) })
    }

    func testASlotSwitchedOffGetsNone() {
        var settings = ReminderSettings()
        settings.slots["bed"]?.on = false
        let plan = schedule(Fixture.at(2, 7, 0, zone: zone), settings: settings)
        XCTAssertEqual(plan.count, 14)
        XCTAssertFalse(plan.contains { $0.slot == "bed" })

        // A changed time is the one used.
        settings.slots["morning"] = .init(hour: 6, minute: 45)
        let moved = schedule(Fixture.at(2, 6, 0, zone: zone), settings: settings)
        XCTAssertEqual(moved.first?.matching, DateComponents(hour: 6, minute: 45, weekday: 2))
    }

    func testTheSystemReadsTheTriggersAsMeant() throws {
        // What iOS will do with them, asked of the trigger itself.
        let calendar = Calendar.current
        let weekly = ScheduledReminder(id: "a", slot: "morning", hour: 8, minute: 0, when: .weekly(weekday: 2), names: [])
        let next = try XCTUnwrap(UNCalendarNotificationTrigger(dateMatching: weekly.matching, repeats: true).nextTriggerDate())
        XCTAssertEqual(calendar.component(.weekday, from: next), 2)
        XCTAssertEqual(calendar.component(.hour, from: next), 8)
        XCTAssertLessThanOrEqual(next.timeIntervalSinceNow, 7 * 86_400 + 3_700)
        let monthly = ScheduledReminder(id: "b", slot: "bed", hour: 21, minute: 30, when: .monthly(weekday: 5, ordinal: 3), names: [])
        let third = try XCTUnwrap(UNCalendarNotificationTrigger(dateMatching: monthly.matching, repeats: true).nextTriggerDate())
        XCTAssertEqual(calendar.component(.weekday, from: third), 5)
        XCTAssertEqual(calendar.component(.weekdayOrdinal, from: third), 3)
        XCTAssertEqual(calendar.component(.minute, from: third), 30)
    }

    func testTakenWithoutADayIsForTheDayTheReminderCame() throws {
        let store = try FoodStore()
        try store.save(Fixture.magnesium, now: Fixture.at(1, 9, 0, zone: zone))
        // Delivered on Monday night, answered after midnight.
        XCTAssertTrue(SupplementReminders.handle(
            action: ReminderPlan.takenAction, userInfo: ["food_slot": "bed"], delivered: Fixture.at(2, 21, 30, zone: zone),
            store: store, now: Fixture.at(3, 0, 20, zone: zone), zone: zone))
        XCTAssertEqual(try store.snapshot().doses.map(\.day), ["2026-03-02"])
    }

    func testTakenMakesOneDoseForEachOpenSupplementInTheSlot() {
        let at = Fixture.at(2, 8, 10, zone: zone)
        let doses = ReminderPlan.doses(takenOn: "2026-03-02", slot: "morning", snapshot: snapshot(), at: at, zone: zone)
        XCTAssertEqual(doses.map(\.supplementID), [Fixture.omega.id, Fixture.d3.id])
        XCTAssertEqual(Set(doses.map(\.day)), ["2026-03-02"])
        XCTAssertEqual(Set(doses.map(\.slot)), ["morning"])
        XCTAssertEqual(Set(doses.map(\.at)), ["2026-03-02T08:10:00-08:00"])
        XCTAssertEqual(doses.map(\.count), [1, 1])
        XCTAssertEqual(Set(doses.map(\.id)).count, 2)

        // D3 already recorded: only the omega-3.
        let one = ReminderPlan.doses(
            takenOn: "2026-03-02", slot: "morning", snapshot: snapshot(doses: [dose(Fixture.d3, day: 2, slot: "morning")]), at: at, zone: zone)
        XCTAssertEqual(one.map(\.supplementID), [Fixture.omega.id])
        // Both recorded: none.
        let none = ReminderPlan.doses(
            takenOn: "2026-03-02", slot: "morning",
            snapshot: snapshot(doses: [dose(Fixture.d3, day: 2, slot: "morning"), dose(Fixture.omega, day: 2, slot: "morning")]), at: at, zone: zone)
        XCTAssertEqual(none, [])
        // Nothing is due at midday on a rest day, or in the evening on a
        // training day.
        XCTAssertEqual(ReminderPlan.doses(takenOn: "2026-03-03", slot: "midday", snapshot: snapshot(), at: at, zone: zone), [])
        XCTAssertEqual(ReminderPlan.doses(takenOn: "2026-03-02", slot: "evening", snapshot: snapshot(), at: at, zone: zone), [])
    }

    func testTheTakenActionRecordsTheDosesInTheStore() throws {
        let store = try FoodStore()
        let now = Fixture.at(2, 16, 10)
        for supplement in [Fixture.d3, Fixture.omega, Fixture.magnesium] { try store.save(supplement, now: now) }
        try store.settle(sent: try store.outbox(), actions: [], seq: nil, at: now)
        let info: [AnyHashable: Any] = ["food_day": "2026-03-02", "food_slot": "morning"]

        // Another action, or a notification that is not one of these.
        XCTAssertFalse(SupplementReminders.handle(action: "com.apple.UNNotificationDefaultActionIdentifier", userInfo: info, store: store, now: now))
        XCTAssertFalse(SupplementReminders.handle(action: ReminderPlan.takenAction, userInfo: [:], store: store, now: now))
        XCTAssertFalse(SupplementReminders.handle(action: ReminderPlan.takenAction, userInfo: ["food_day": "2026-03-02"], store: store, now: now))
        XCTAssertEqual(try store.snapshot().doses, [])
        XCTAssertEqual(try store.outbox().count, 0)

        XCTAssertTrue(SupplementReminders.handle(action: ReminderPlan.takenAction, userInfo: info, store: store, now: now))
        var s = try store.snapshot()
        XCTAssertEqual(Set(s.doses.map(\.supplementID)), [Fixture.d3.id, Fixture.omega.id])
        XCTAssertEqual(Set(s.doses.map(\.day)), ["2026-03-02"])
        XCTAssertEqual(Set(s.doses.map(\.slot)), ["morning"])
        XCTAssertEqual(s.doses.compactMap { FoodTime.date(stamp: $0.at) }, [now, now])
        // Queued for fuel, one row each.
        XCTAssertEqual(try store.outbox().map(\.type), [.dose, .dose])
        XCTAssertEqual(Set(try store.outbox().map(\.recordID)), Set(s.doses.map(\.id)))
        let lines = Due.lines(on: "2026-03-02", supplements: s.supplements, doses: s.doses, settings: s.settings, zone: Fixture.utc)
        XCTAssertEqual(lines.map(\.taken), [true, true, false])

        // Taken a second time: nothing more is recorded.
        XCTAssertTrue(SupplementReminders.handle(action: ReminderPlan.takenAction, userInfo: info, store: store, now: now.addingTimeInterval(60)))
        s = try store.snapshot()
        XCTAssertEqual(s.doses.count, 2)

        // The bed slot's reminder records the magnesium.
        XCTAssertTrue(SupplementReminders.handle(
            action: ReminderPlan.takenAction, userInfo: ["food_day": "2026-03-02", "food_slot": "bed"], store: store, now: now))
        XCTAssertEqual(try store.snapshot().doses.count, 3)
    }

    func testTheTakenActionTellsTheModelTheStoreChanged() throws {
        let store = try FoodStore()
        try store.save(Fixture.d3, now: Fixture.at(2, 8))
        let told = expectation(forNotification: .foodStoreChanged, object: nil)
        XCTAssertTrue(SupplementReminders.handle(
            action: ReminderPlan.takenAction, userInfo: ["food_day": "2026-03-02", "food_slot": "morning"], store: store, now: Fixture.at(2, 8, 10)))
        wait(for: [told], timeout: 2)
    }

    func testReminderSettingsAreKeptInTheStore() throws {
        let store = try FoodStore()
        // Nothing saved: the defaults.
        XCTAssertEqual(ReminderSettings.load(store), ReminderSettings())

        var settings = ReminderSettings()
        settings.slots["morning"] = .init(hour: 6, minute: 45)
        settings.slots["evening"] = .init(on: false, hour: 19, minute: 15)
        try settings.save(store)
        let loaded = ReminderSettings.load(store)
        XCTAssertEqual(loaded, settings)
        XCTAssertEqual(loaded.time("morning"), .init(on: true, hour: 6, minute: 45))
        XCTAssertEqual(loaded.time("evening"), .init(on: false, hour: 19, minute: 15))
        XCTAssertEqual(loaded.time("bed"), .init(on: true, hour: 21, minute: 30))
        // Saving them queues nothing for fuel.
        XCTAssertEqual(try store.snapshot().outboxCount, 0)

        // Text that is not settings falls back to the defaults.
        try store.setText("reminders", "not json")
        XCTAssertEqual(ReminderSettings.load(store), ReminderSettings())
    }
}
