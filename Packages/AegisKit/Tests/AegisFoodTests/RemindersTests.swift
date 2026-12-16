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

    func testThePlanForTwoDays() {
        // 07:00 on Monday: nothing has passed yet.
        let now = Fixture.at(2, 7, 0, zone: zone)
        let plan = ReminderPlan.planned(from: now, days: 2, snapshot: snapshot(), settings: ReminderSettings(), zone: zone)
        XCTAssertEqual(
            plan.map(\.id),
            [
                // Monday: no evening, zinc is for rest days.
                "food.supplements.2026-03-02.morning", "food.supplements.2026-03-02.midday", "food.supplements.2026-03-02.bed",
                // Tuesday: no midday, creatine is for training days.
                "food.supplements.2026-03-03.morning", "food.supplements.2026-03-03.evening", "food.supplements.2026-03-03.bed",
            ])
        XCTAssertEqual(
            plan.map(\.fire),
            [
                Fixture.at(2, 8, 0, zone: zone), Fixture.at(2, 12, 30, zone: zone), Fixture.at(2, 21, 30, zone: zone),
                Fixture.at(3, 8, 0, zone: zone), Fixture.at(3, 18, 0, zone: zone), Fixture.at(3, 21, 30, zone: zone),
            ])
        XCTAssertEqual(plan.map(\.day), ["2026-03-02", "2026-03-02", "2026-03-02", "2026-03-03", "2026-03-03", "2026-03-03"])
        XCTAssertEqual(plan.map(\.slot), ["morning", "midday", "bed", "morning", "evening", "bed"])
        XCTAssertEqual(plan[0].names, ["Acme algae omega-3", "Acme vitamin D3"])
        XCTAssertEqual(plan[0].title, "Morning supplements")
        XCTAssertEqual(plan[0].body, "Acme algae omega-3, Acme vitamin D3")
        XCTAssertEqual(plan[1].names, ["Acme creatine"])
        XCTAssertEqual(plan[4].names, ["Acme zinc"])
        XCTAssertEqual(ReminderPlan.id(day: "2026-03-02", slot: "bed"), "food.supplements.2026-03-02.bed")
        // The default is a week.
        XCTAssertEqual(Set(ReminderPlan.planned(from: now, snapshot: snapshot(), settings: ReminderSettings(), zone: zone).map(\.day)).count, 7)
    }

    func testATimeAlreadyPastTodayIsSkippedButTomorrowsIsThere() {
        // 09:00 on Monday: the morning's 08:00 has gone.
        let now = Fixture.at(2, 9, 0, zone: zone)
        let plan = ReminderPlan.planned(from: now, days: 2, snapshot: snapshot(), settings: ReminderSettings(), zone: zone)
        XCTAssertEqual(
            plan.map(\.id),
            [
                "food.supplements.2026-03-02.midday", "food.supplements.2026-03-02.bed",
                "food.supplements.2026-03-03.morning", "food.supplements.2026-03-03.evening", "food.supplements.2026-03-03.bed",
            ])
        XCTAssertTrue(plan.allSatisfy { $0.fire > now })
        // On the minute is past too.
        let onTheMinute = ReminderPlan.planned(
            from: Fixture.at(2, 12, 30, zone: zone), days: 1, snapshot: snapshot(), settings: ReminderSettings(), zone: zone)
        XCTAssertEqual(onTheMinute.map(\.slot), ["bed"])
        // The same moment read in UTC is 17:00 on Monday: only the bed
        // slot is left that day.
        let utc = ReminderPlan.planned(from: now, days: 1, snapshot: snapshot(), settings: ReminderSettings(), zone: Fixture.utc)
        XCTAssertEqual(utc.map(\.id), ["food.supplements.2026-03-02.bed"])
        XCTAssertEqual(utc.map(\.fire), [Fixture.at(2, 21, 30, zone: Fixture.utc)])
    }

    func testASlotWithNothingDueGetsNone() {
        var s = snapshot()
        s.supplements = [Fixture.magnesium]
        let plan = ReminderPlan.planned(from: Fixture.at(2, 7, 0, zone: zone), days: 1, snapshot: s, settings: ReminderSettings(), zone: zone)
        XCTAssertEqual(plan.map(\.slot), ["bed"])
        s.supplements = []
        XCTAssertEqual(ReminderPlan.planned(from: Fixture.at(2, 7, 0, zone: zone), snapshot: s, settings: ReminderSettings(), zone: zone), [])
    }

    func testASlotAlreadyRecordedGetsNone() {
        let now = Fixture.at(2, 7, 0, zone: zone)
        // Magnesium recorded for Monday's bed slot; D3 alone of the two
        // morning ones.
        let doses = [dose(Fixture.magnesium, day: 2, slot: "bed"), dose(Fixture.d3, day: 2, slot: "morning")]
        let plan = ReminderPlan.planned(from: now, days: 2, snapshot: snapshot(doses: doses), settings: ReminderSettings(), zone: zone)
        XCTAssertEqual(
            plan.map(\.id),
            [
                "food.supplements.2026-03-02.morning", "food.supplements.2026-03-02.midday",
                "food.supplements.2026-03-03.morning", "food.supplements.2026-03-03.evening", "food.supplements.2026-03-03.bed",
            ])
        // The morning reminder names only what is still open.
        XCTAssertEqual(plan[0].names, ["Acme algae omega-3"])
        XCTAssertEqual(plan[2].names, ["Acme algae omega-3", "Acme vitamin D3"])

        // A dose that was undone leaves the slot open.
        var undone = dose(Fixture.magnesium, day: 2, slot: "bed")
        undone.deleted = true
        let again = ReminderPlan.planned(from: now, days: 1, snapshot: snapshot(doses: [undone]), settings: ReminderSettings(), zone: zone)
        XCTAssertEqual(again.map(\.slot), ["morning", "midday", "bed"])
    }

    func testASlotSwitchedOffGetsNone() {
        var settings = ReminderSettings()
        settings.slots["bed"]?.on = false
        let plan = ReminderPlan.planned(from: Fixture.at(2, 7, 0, zone: zone), days: 2, snapshot: snapshot(), settings: settings, zone: zone)
        XCTAssertEqual(plan.map(\.slot), ["morning", "midday", "morning", "evening"])

        // A changed time is the one used.
        settings.slots["morning"] = .init(hour: 6, minute: 45)
        let moved = ReminderPlan.planned(from: Fixture.at(2, 6, 0, zone: zone), days: 1, snapshot: snapshot(), settings: settings, zone: zone)
        XCTAssertEqual(moved.first?.fire, Fixture.at(2, 6, 45, zone: zone))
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
