import AegisCore
import XCTest

@testable import AegisFood

/// Water: the reminder plan, the glasses tapped on a widget, and the
/// records in the store and through sync. Every figure is invented.
@MainActor
final class WaterTests: XCTestCase {
    private let utc = Fixture.utc
    /// fuel's defaults: 100 fl oz, a 16 fl oz glass, 09:00 to 21:00 every
    /// two hours. The day ends at midnight here, to keep the clock plain.
    private var settings: WaterSettings {
        var s = WaterSettings()
        s.dayEnd = DayEnd.midnight
        return s
    }

    private func hours(_ nudges: [WaterNudge]) -> [String] {
        nudges.map { d in
            let c = FoodTime.calendar(utc).dateComponents([.day, .hour, .minute], from: d.at)
            return String(format: "%d %02d:%02d", c.day!, c.hour!, c.minute!)
        }
    }

    // MARK: The plan

    func testWithNothingLoggedEveryGapInTheWindowNudgesUpToSix() {
        let plan = WaterNudgePlan.schedule(now: Fixture.at(4, 8), loggedToday: 0, lastLog: nil, settings: settings, zone: utc)
        XCTAssertEqual(hours(plan), ["4 11:00", "4 13:00", "4 15:00", "4 17:00", "4 19:00", "4 21:00"])
        XCTAssertEqual(plan[0].day, Fixture.day(4))
        XCTAssertEqual(plan[0].body, "0 of 100 oz so far, about 17 oz behind the day's pace.")
        XCTAssertTrue(plan.allSatisfy { $0.id.hasPrefix(WaterNudgePlan.prefix) })
        XCTAssertEqual(Set(plan.map(\.id)).count, plan.count)
    }

    func testTheFirstWaitsAGapAfterTheLastDrinkAndOnlyWhenBehindByHalfAGlass() {
        // 1000 ml in by 11:50. At 13:50 the pace is 1191 ml: 191 behind,
        // under half a glass (236). At 14:20 it is 1314: 314 behind.
        let plan = WaterNudgePlan.schedule(
            now: Fixture.at(4, 12), loggedToday: 1000, lastLog: Fixture.at(4, 11, 50), settings: settings, zone: utc)
        XCTAssertEqual(hours(plan).first, "4 14:20")
        XCTAssertEqual(plan.first?.body, "34 of 100 oz so far, about 11 oz behind the day's pace.")
        for (a, b) in zip(plan, plan.dropFirst()) { XCTAssertGreaterThanOrEqual(b.at.timeIntervalSince(a.at), 7200) }
    }

    func testNoneOnceTheGoalIsMetAndTomorrowStartsAGapIntoItsWindow() {
        let plan = WaterNudgePlan.schedule(now: Fixture.at(4, 15), loggedToday: 3000, lastLog: Fixture.at(4, 14), settings: settings, zone: utc)
        XCTAssertEqual(hours(plan).first, "5 11:00")
        XCTAssertTrue(plan.allSatisfy { $0.day != Fixture.day(4) })
        XCTAssertEqual(plan.count, WaterNudgePlan.budget)
    }

    func testNeverInThePastAndNothingWhenSwitchedOff() {
        // Long behind at 18:30 with the last drink at 09:00: one comes a
        // minute from now, not at 11:00.
        let now = Fixture.at(4, 18, 30)
        let plan = WaterNudgePlan.schedule(now: now, loggedToday: 300, lastLog: Fixture.at(4, 9), settings: settings, zone: utc)
        XCTAssertEqual(hours(plan).prefix(2), ["4 18:31", "4 20:31"])
        XCTAssertTrue(plan.allSatisfy { $0.at > now })
        var off = settings
        off.nudge = false
        XCTAssertEqual(WaterNudgePlan.schedule(now: now, loggedToday: 0, lastLog: nil, settings: off, zone: utc), [])
    }

    func testMetricSpeaksMillilitres() {
        var s = settings
        s.metric = true
        let plan = WaterNudgePlan.schedule(now: Fixture.at(4, 8), loggedToday: 250, lastLog: nil, settings: s, zone: utc)
        XCTAssertEqual(plan.first?.body, "250 of 2,957 ml so far, about 243 ml behind the day's pace.")
        XCTAssertEqual(WaterFormat.add(s.smallMl, metric: true), "+250 ml")
        XCTAssertEqual(WaterFormat.add(s.largeMl, metric: true), "+500 ml")
        XCTAssertEqual(WaterFormat.add(settings.smallMl, metric: false), "+8 oz")
        XCTAssertEqual(WaterFormat.add(settings.largeMl, metric: false), "+16 oz")
    }

    func testThePaceMatchesFuels() {
        let s = settings
        XCTAssertEqual(s.pace(at: Fixture.at(4, 8), zone: utc), 0)
        XCTAssertEqual(s.pace(at: Fixture.at(4, 15), zone: utc), 2957 / 2, accuracy: 0.01)
        XCTAssertEqual(s.pace(at: Fixture.at(4, 22), zone: utc), 2957)
        var late = s
        late.dayEnd = DayEnd.standard
        // 02:00 still belongs to the day before, whose window is over.
        XCTAssertEqual(late.pace(at: Fixture.at(5, 2), zone: utc), 2957)
    }

    // MARK: Settings

    func testSettingsTakeFuelsDefaultsWhenAbsent() throws {
        let bare: FoodSettings = try Fixture.decode(#"{"units":"us","diet":"none"}"#)
        XCTAssertEqual(bare.water.goalMl, 2957)
        XCTAssertEqual(bare.water.glassMl, 473)
        XCTAssertTrue(bare.water.nudge)
        XCTAssertEqual(bare.water.fromMinutes, 9 * 60)
        XCTAssertEqual(bare.water.toMinutes, 21 * 60)
        XCTAssertEqual(bare.water.everyMinutes, 120)
        let set: FoodSettings = try Fixture.decode("""
            {"units":"metric","diet":"none","water_goal_ml":2500,"water_glass_ml":330,"water_nudge":false,
             "water_nudge_from":"08:30","water_nudge_to":"20:00","water_nudge_every_min":90}
            """)
        XCTAssertEqual(
            set.water,
            WaterSettings(goalMl: 2500, glassMl: 330, nudge: false, fromMinutes: 510, toMinutes: 1200, everyMinutes: 90, metric: true, dayEnd: DayEnd.standard))
    }

    // MARK: Widget taps

    func testATapCanBeTakenBackForTwoMinutes() {
        var taps = WaterTaps()
        let at = Fixture.at(4, 10)
        taps.add(ml: 473, at: at, id: "t1")
        XCTAssertEqual(taps.undoable(at: at.addingTimeInterval(119))?.id, "t1")
        XCTAssertNil(taps.undoable(at: at.addingTimeInterval(120)))
        XCTAssertEqual(taps.undoEnds(after: at.addingTimeInterval(10)), at.addingTimeInterval(120))
        XCTAssertFalse(taps.undo(at: at.addingTimeInterval(121)))
        XCTAssertTrue(taps.undo(at: at.addingTimeInterval(30)))
        XCTAssertEqual(taps.taps, [])
    }

    func testTheGlanceCountsTapsOnTheirDayAndPlansFromThem() {
        var glance = FoodGlance(dayEnd: DayEnd.midnight)
        glance.water = WaterGlance(byDay: [Fixture.day(4): 1000], lastAt: Fixture.at(4, 9), settings: settings)
        let taps = [WaterTap(ml: 473, at: Fixture.at(4, 12), id: "a"), WaterTap(ml: 500, at: Fixture.at(3, 20), id: "b")]
        let added = glance.adding(glasses: taps, zone: utc)
        XCTAssertEqual(added.water?.byDay[Fixture.day(4)], 1473)
        XCTAssertEqual(added.water?.byDay[Fixture.day(3)], 500)
        XCTAssertEqual(added.water?.lastAt, Fixture.at(4, 12))
        let state = try? XCTUnwrap(added.water(at: Fixture.at(4, 12), zone: utc))
        XCTAssertEqual(state?.ml, 1473)
        XCTAssertEqual(state?.goalMl, 2957)
        // The next reminder waits a gap after the glass just tapped, and
        // until 1473 ml is half a glass behind the pace: 16:00 (1725 ml).
        XCTAssertEqual(hours(added.waterNudges(now: Fixture.at(4, 12, 1), zone: utc)).first, "4 16:00")
        // Without the tap, 1000 ml is half a glass behind at 14:02.
        XCTAssertEqual(hours(glance.waterNudges(now: Fixture.at(4, 12, 1), zone: utc)).first, "4 14:02")
        // A file from before water has none, and taps leave it so.
        XCTAssertNil(FoodGlance(dayEnd: 0).adding(glasses: taps).water)
        let old: FoodGlance = try! Fixture.decode(#"{"dayEnd":240,"doses":[],"targets":{},"logged":{}}"#)
        XCTAssertNil(old.water)
    }

    // MARK: Store and sync

    func testWaterIsKeptByDayAndARemovalIsKept() throws {
        let store = try FoodStore()
        let a = Water(id: "w1", day: Fixture.day(4), at: "2026-03-04T09:00:00+00:00", ml: 473)
        let b = Water(id: "w2", day: Fixture.day(4), at: "2026-03-04T11:00:00+00:00", ml: 236.59)
        try store.save([a, b], now: Fixture.at(4, 11))
        var snap = try store.snapshot()
        XCTAssertEqual(snap.water(on: Fixture.day(4)), 709.59, accuracy: 0.001)
        XCTAssertEqual(snap.waters(on: Fixture.day(4)).map(\.id), ["w1", "w2"])
        XCTAssertEqual(try store.outbox().map(\.type), [.water, .water])
        var gone = b
        gone.deleted = true
        try store.save([gone], now: Fixture.at(4, 12))
        snap = try store.snapshot()
        XCTAssertEqual(snap.water(on: Fixture.day(4)), 473)
        XCTAssertTrue(snap.loggedDays.isEmpty, "water alone is not a logged day")
        // Pruned with entries once past the days the phone keeps.
        try store.settle(sent: try store.outbox(), actions: [], seq: nil)
        try store.prune(today: FoodTime.addDays(Fixture.day(4), FoodStore.keepDays + 1))
        XCTAssertEqual(try store.snapshot().waters, [])
    }

    func testWaterGoesToFuelAndComesBack() async throws {
        let store = try FoodStore()
        let fake = FakeFuel()
        try store.save([Water(id: "w1", day: Fixture.day(4), at: "2026-03-04T09:00:00-08:00", ml: 473)], now: Fixture.at(4, 17))
        try fake.put("water", id: "w9", #"{"id":"w9","day":"2026-03-04","at":"2026-03-04T08:00:00-08:00","ml":250,"source":"tile"}"#)
        let sync = FoodSync(store: store, gateway: fake, device: "Test phone", zone: Fixture.la)
        let outcome = try await sync.run(now: Fixture.at(4, 20))
        XCTAssertEqual(outcome.refused, [])
        let sent = try XCTUnwrap(fake.records(in: 0).first)
        XCTAssertEqual(sent["type"] as? String, "water")
        XCTAssertEqual(sent["id"] as? String, "w1")
        XCTAssertEqual(sent["day"] as? String, "2026-03-04")
        XCTAssertEqual(sent["at"] as? String, "2026-03-04T09:00:00-08:00")
        XCTAssertEqual(sent["ml"] as? Double, 473)
        XCTAssertEqual(sent["source"] as? String, "device")
        XCTAssertNil(sent["deleted"])
        let snap = try store.snapshot()
        XCTAssertEqual(snap.water(on: "2026-03-04"), 723)
        XCTAssertEqual(try store.outbox(), [])
    }

    func testAnOlderFuelThatRefusesWaterLeavesItQueuedAndQuiet() async throws {
        let store = try FoodStore()
        let fake = FakeFuel()
        fake.known.remove("water")
        try store.save(Fixture.lentils, now: Fixture.at(4, 17))
        try store.save([Water(id: "w1", day: Fixture.day(4), at: "2026-03-04T09:00:00-08:00", ml: 473)], now: Fixture.at(4, 17))
        let sync = FoodSync(store: store, gateway: fake, device: "Test phone", zone: Fixture.la)
        let outcome = try await sync.run(now: Fixture.at(4, 20))
        XCTAssertEqual(outcome.refused, [])
        XCTAssertEqual(outcome.held, 1)
        XCTAssertEqual(try store.outbox().map(\.recordID), ["w1"])
        // The food was taken, and the phone does not ask for everything again.
        XCTAssertEqual(try store.seq(), 1)
        // fuel is updated: the water goes.
        fake.known.insert("water")
        let next = try await sync.run(now: Fixture.at(4, 21))
        XCTAssertEqual(next.held, 0)
        XCTAssertEqual(try store.outbox(), [])
        XCTAssertNotNil(fake.record("water", "w1"))
    }

    // MARK: The model

    private final class Health: FoodHealth, @unchecked Sendable {
        let lock = NSLock()
        var wrote: [String: Nutrients] = [:]
        var removed: [String] = []
        func write(id: String, at: Date, nutrients: Nutrients, drinks: Double?) async { lock.withLock { wrote[id] = nutrients } }
        func remove(id: String) async { lock.withLock { removed.append(id) } }
    }

    func testTheModelLogsTakesTapsOnceAndUndoesTodaysLatest() async throws {
        let store = try FoodStore()
        let health = Health()
        let now = Fixture.at(4, 20)
        let model = FoodModel(store: store, health: health, now: { now })
        model.logWater(ml: 473)
        XCTAssertEqual(model.todayWater, 473)
        let tap = WaterTap(ml: 236.59, at: now.addingTimeInterval(-60), id: "tap-1")
        model.take([tap])
        model.take([tap])
        XCTAssertEqual(model.todayWater, 709.59, accuracy: 0.001)
        XCTAssertEqual(model.glance(at: now).water?.byDay[model.today] ?? 0, 709.59, accuracy: 0.001)
        model.undoWater()
        XCTAssertEqual(model.todayWater, 236.59, accuracy: 0.001)
        let removed = try XCTUnwrap(model.snapshot.waters.first { $0.isDeleted })
        XCTAssertEqual(try store.outbox().filter { $0.type == .water }.count, 2)
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(health.lock.withLock { health.wrote["tap-1"] }, ["water": 236.59])
        XCTAssertEqual(health.lock.withLock { health.removed }, [removed.id])
    }

    func testAReminderButtonLogsIntoTheStore() throws {
        let store = try FoodStore()
        let water = try XCTUnwrap(WaterNudges.handle(action: WaterNudgePlan.largeAction, store: store, now: Fixture.at(4, 20), zone: Fixture.la))
        XCTAssertEqual(water.ml, 473.18, accuracy: 0.001)
        XCTAssertEqual(water.day, "2026-03-04")
        XCTAssertEqual(try store.snapshot().water(on: "2026-03-04"), 473.18, accuracy: 0.001)
        XCTAssertNil(WaterNudges.handle(action: "other", store: store))
    }

    func testSettingTheWindowSendsBothEndsInOneChange() throws {
        let store = try FoodStore()
        let model = FoodModel(store: store, now: { Fixture.at(4, 20) })
        model.setWaterWindow(from: 20 * 60 + 30, to: 21 * 60)
        XCTAssertEqual(model.waterSettings.fromMinutes, 20 * 60 + 30)
        XCTAssertEqual(model.waterSettings.toMinutes, 21 * 60 + 30, "kept an hour long")
        let actions = try store.actions()
        XCTAssertEqual(actions.count, 1)
        XCTAssertEqual(try Fixture.object(actions[0].args) as NSDictionary, ["water_nudge_from": "20:30", "water_nudge_to": "21:30"])
    }
}
