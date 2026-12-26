import XCTest
@testable import AegisFood

/// Sync against `FakeFuel`, which answers as fuel does.
final class SyncTests: XCTestCase {
    /// 04:00 on Wednesday 4 March in Los Angeles.
    private let now = Fixture.at(4, 12)
    private let saved = Fixture.at(3, 18)

    private func syncer(_ store: FoodStore, _ fake: FakeFuel) -> FoodSync {
        FoodSync(store: store, gateway: fake, device: "Test phone", zone: Fixture.la)
    }

    private func theirFood(_ food: Food, name: String, kcal: Double = 118) -> String {
        """
        {"id":"\(food.id)","name":"\(name)","source":"mine","serving":[],"per_100g":{"kcal":\(kcal)},"flags":[],"confirmed":true,
         "updated_at":"2026-03-03T09:00:00-08:00"}
        """
    }

    func testTheRequestCarriesWhatIsQueued() async throws {
        let store = try FoodStore()
        let fake = FakeFuel()
        try store.settle(sent: [], actions: [], seq: 3, at: saved)
        try store.save(Fixture.lentils, now: saved)
        try store.save(Fixture.bowl, now: saved)
        try store.save(Fixture.d3, now: saved)
        try store.save([Fixture.entry("e1", day: 3)], now: saved)
        try store.save([Dose(id: "d1", supplementID: Fixture.d3.id, day: "2026-03-03", slot: "morning", at: "2026-03-03T08:05:00-08:00")], now: saved)
        try store.save(DayMark(day: "2026-03-03", complete: true), now: saved)
        try store.send(.weight, id: "w-1", WeightReading(id: "w-1", at: "2026-03-03T07:00:00-08:00", kg: 81.8), now: saved)
        try store.queue(action: "checkin_decide", args: ["id": "c-1", "decision": "accept"], now: saved)
        let action = try XCTUnwrap(try store.actions().first)

        let outcome = try await syncer(store, fake).run(now: now)
        XCTAssertEqual(outcome.sent, 7)
        XCTAssertEqual(outcome.refused, [])

        XCTAssertEqual(fake.requests.count, 1)
        let request = fake.requests[0]
        XCTAssertEqual(request["device"] as? String, "Test phone")
        XCTAssertEqual(request["tz"] as? String, "America/Los_Angeles")
        XCTAssertEqual(fake.haveSeq(in: 0), 3)

        let records = fake.records(in: 0)
        XCTAssertEqual(records.count, 7)
        XCTAssertEqual(
            Set(records.compactMap { $0["type"] as? String }), ["food", "meal", "supplement", "entry", "dose", "day", "weight"])
        func record(_ type: String) throws -> [String: Any] { try XCTUnwrap(records.first { $0["type"] as? String == type }) }

        let food = try record("food")
        XCTAssertEqual(food["id"] as? String, Fixture.lentils.id)
        XCTAssertEqual(food["name"] as? String, "Acme lentils")
        XCTAssertEqual((food["per_100g"] as? [String: Any])?["kcal"] as? Double, 120)
        XCTAssertNil(food["base_rev"])

        // A new meal is revision 1, made from 0.
        let meal = try record("meal")
        XCTAssertEqual(meal["id"] as? String, Fixture.bowl.id)
        XCTAssertEqual(meal["base_rev"] as? Int, 0)
        XCTAssertEqual(meal["rev"] as? Int, 1)
        XCTAssertEqual((meal["items"] as? [[String: Any]])?.first?["food_id"] as? String, Fixture.lentils.id)

        // A day mark has no id of its own: its day stands for it.
        let day = try record("day")
        XCTAssertEqual(day["id"] as? String, "2026-03-03")
        XCTAssertEqual(day["day"] as? String, "2026-03-03")
        XCTAssertEqual(day["complete"] as? Bool, true)

        XCTAssertEqual(try record("entry")["id"] as? String, "e1")
        XCTAssertEqual(try record("dose")["supplement_id"] as? String, Fixture.d3.id)
        XCTAssertEqual(try record("supplement")["dose_label"] as? String, "1 softgel")
        XCTAssertEqual(try record("weight")["kg"] as? Double, 81.8)

        let actions = try XCTUnwrap(request["actions"] as? [[String: Any]])
        XCTAssertEqual(actions.count, 1)
        XCTAssertEqual(actions[0]["id"] as? String, action.id)
        XCTAssertEqual(actions[0]["tool"] as? String, "checkin_decide")
        XCTAssertEqual(actions[0]["args"] as? [String: String], ["id": "c-1", "decision": "accept"])

        // fuel has them.
        XCTAssertEqual(fake.record("food", Fixture.lentils.id)?["name"] as? String, "Acme lentils")
        XCTAssertEqual(fake.record("day", "2026-03-03")?["complete"] as? Bool, true)
        XCTAssertEqual(fake.actions.count, 1)
    }

    func testAfterARunNothingWaitsAndASecondRunSendsNothing() async throws {
        let store = try FoodStore()
        let fake = FakeFuel()
        try store.save(Fixture.lentils, now: saved)
        try store.save(Fixture.bowl, now: saved)
        try store.save([Fixture.entry("e1", day: 3)], now: saved)
        try store.send(.weight, id: "w-1", WeightReading(id: "w-1", at: "2026-03-03T07:00:00-08:00", kg: 81.8), now: saved)
        try store.queue(action: "settings_set", args: ["diet": "pescatarian"], now: saved)
        XCTAssertEqual(try store.snapshot().outboxCount, 5)
        XCTAssertNil(try store.snapshot().lastSync)

        let first = try await syncer(store, fake).run(now: now)
        XCTAssertEqual(first.sent, 4)
        XCTAssertEqual(first.pulled, 0)
        XCTAssertEqual(try store.outbox(), [])
        XCTAssertEqual(try store.actions(), [])
        // Four records stored: fuel's seq is 4, and the phone has seen it.
        XCTAssertEqual(fake.seq, 4)
        XCTAssertEqual(try store.seq(), 4)
        let s = try store.snapshot()
        XCTAssertEqual(s.outboxCount, 0)
        XCTAssertEqual(s.lastSync.flatMap { FoodTime.date(stamp: $0) }, now)
        // What the phone keeps is still here; the reading is not.
        XCTAssertEqual(s.foods.count, 1)
        XCTAssertEqual(s.meals.count, 1)
        XCTAssertEqual(s.entries.count, 1)
        XCTAssertNil(try store.json(.weight, id: "w-1"))

        let second = try await syncer(store, fake).run(now: now.addingTimeInterval(60))
        XCTAssertEqual(second, FoodSyncOutcome())
        XCTAssertEqual(fake.requests.count, 2)
        XCTAssertEqual(fake.records(in: 1).count, 0)
        XCTAssertNil(fake.requests[1]["actions"])
        XCTAssertEqual(fake.haveSeq(in: 1), 4)
        XCTAssertEqual(fake.seq, 4)
        XCTAssertEqual(try store.snapshot().foods, s.foods)
    }

    func testWhatFuelHasAndThePhoneDoesNotComesDown() async throws {
        let store = try FoodStore()
        let fake = FakeFuel()
        try fake.put("food", id: Fixture.lentils.id, theirFood(Fixture.lentils, name: "Acme lentils", kcal: 120))
        try fake.put("meal", id: Fixture.bowl.id, """
            {"id":"\(Fixture.bowl.id)","name":"Acme lentil bowl","rev":2,"items":[{"food_id":"\(Fixture.lentils.id)","grams":300}],
             "servings":2,"updated_at":"2026-03-03T09:00:00-08:00","updated_by":"agent"}
            """)
        try fake.put("supplement", id: Fixture.d3.id, """
            {"id":"\(Fixture.d3.id)","name":"Acme vitamin D3","dose_label":"1 softgel","per_dose":{"vitamin_d":50},
             "schedule":{"slots":["morning"],"days":"all"},"confirmed":true,"updated_at":"2026-03-03T09:00:00-08:00"}
            """)
        try fake.put("entry", id: "e-agent", """
            {"id":"e-agent","day":"2026-03-03","at":"2026-03-03T10:05:00-08:00","kind":"quick","name":"Acme trail mix",
             "nutrients":{"kcal":180,"protein":5},"estimate":true,"source":"agent","updated_at":"2026-03-03T10:05:00-08:00"}
            """)
        try fake.put("entry", id: "e-gone", """
            {"id":"e-gone","day":"2026-03-03","at":"2026-03-03T11:00:00-08:00","kind":"quick","name":"Acme oat bar",
             "nutrients":{"kcal":210},"source":"cli","deleted":true,"updated_at":"2026-03-03T11:30:00-08:00"}
            """)
        try fake.put("dose", id: "d-tap", """
            {"id":"d-tap","supplement_id":"\(Fixture.d3.id)","day":"2026-03-03","slot":"morning","at":"2026-03-03T08:05:00-08:00",
             "count":1,"source":"tap"}
            """)
        // A day mark comes with no id.
        try fake.put("day", id: "2026-03-03", #"{"day":"2026-03-03","complete":true,"completed_by":"auto"}"#)

        let outcome = try await syncer(store, fake).run(now: now)
        XCTAssertEqual(outcome.sent, 0)
        XCTAssertEqual(outcome.pulled, 7)
        XCTAssertEqual(fake.haveSeq(in: 0), 0)

        let s = try store.snapshot()
        XCTAssertEqual(s.foods[Fixture.lentils.id]?.name, "Acme lentils")
        XCTAssertEqual(s.foods[Fixture.lentils.id]?.per100g, ["kcal": 120])
        XCTAssertEqual(s.meals.map(\.rev), [2])
        XCTAssertEqual(s.meals.first?.updatedBy, "agent")
        XCTAssertEqual(s.supplements.map(\.name), ["Acme vitamin D3"])
        XCTAssertEqual(s.entries(on: "2026-03-03").map(\.id), ["e-agent"])
        XCTAssertEqual(s.entries(on: "2026-03-03").first?.isEstimate, true)
        XCTAssertEqual(s.entries.count, 2)
        // 180 kcal from the trail mix, 50 vitamin D from the softgel.
        XCTAssertEqual(s.totals(on: "2026-03-03").totals, ["kcal": 180, "protein": 5, "vitamin_d": 50])
        XCTAssertEqual(s.doses.map(\.id), ["d-tap"])
        XCTAssertEqual(s.days["2026-03-03"], DayMark(day: "2026-03-03", complete: true, completedBy: "auto"))
        // Nothing that came down is queued to go back up.
        XCTAssertEqual(s.outboxCount, 0)
        XCTAssertEqual(try store.seq(), 7)

        // A later change comes down alone.
        try fake.put("food", id: Fixture.rice.id, theirFood(Fixture.rice, name: "Acme brown rice", kcal: 130))
        let later = try await syncer(store, fake).run(now: now)
        XCTAssertEqual(later.pulled, 1)
        XCTAssertEqual(fake.haveSeq(in: 1), 7)
        XCTAssertEqual(try store.snapshot().foods.count, 2)
    }

    func testAPulledRecordDoesNotOverwriteOneEditedHereAndStillQueued() async throws {
        let store = try FoodStore()
        let fake = FakeFuel()
        try store.save(Fixture.lentils, now: saved)
        try store.save(Fixture.rice, now: saved)
        _ = try await syncer(store, fake).run(now: now)
        XCTAssertEqual(try store.outbox(), [])

        // Elsewhere both foods change. While the phone's next request is
        // in flight, the owner edits the lentils here.
        try fake.put("food", id: Fixture.lentils.id, theirFood(Fixture.lentils, name: "Acme lentils, theirs"))
        try fake.put("food", id: Fixture.rice.id, theirFood(Fixture.rice, name: "Acme brown rice, theirs"))
        var mine = Fixture.lentils
        mine.name = "Acme lentils, mine"
        let editAt = now.addingTimeInterval(30)
        fake.during = { try store.save(mine, now: editAt) }
        let outcome = try await syncer(store, fake).run(now: now.addingTimeInterval(60))
        fake.during = nil
        XCTAssertEqual(outcome.sent, 0)

        var s = try store.snapshot()
        XCTAssertEqual(s.foods[Fixture.lentils.id]?.name, "Acme lentils, mine")
        XCTAssertEqual(s.foods[Fixture.rice.id]?.name, "Acme brown rice, theirs")
        // The phone's change is still waiting, and goes up next.
        XCTAssertEqual(try store.outbox().map(\.recordID), [Fixture.lentils.id])
        _ = try await syncer(store, fake).run(now: now.addingTimeInterval(120))
        XCTAssertEqual(fake.records(in: 2).map { $0["name"] as? String }, ["Acme lentils, mine"])
        XCTAssertEqual(fake.record("food", Fixture.lentils.id)?["name"] as? String, "Acme lentils, mine")
        s = try store.snapshot()
        XCTAssertEqual(s.foods[Fixture.lentils.id]?.name, "Acme lentils, mine")
        XCTAssertEqual(s.outboxCount, 0)
    }

    func testARecordChangedAgainWhileItIsBeingSentStaysQueued() async throws {
        let store = try FoodStore()
        let fake = FakeFuel()
        try store.save(Fixture.lentils, now: saved)
        var again = Fixture.lentils
        again.name = "Acme lentils, cooked"
        fake.during = { try store.save(again, now: self.saved) }
        let outcome = try await syncer(store, fake).run(now: now)
        fake.during = nil
        XCTAssertEqual(outcome.sent, 1)
        XCTAssertEqual(fake.record("food", Fixture.lentils.id)?["name"] as? String, "Acme lentils")
        XCTAssertEqual(try store.outbox().map(\.recordID), [Fixture.lentils.id])

        _ = try await syncer(store, fake).run(now: now)
        XCTAssertEqual(fake.record("food", Fixture.lentils.id)?["name"] as? String, "Acme lentils, cooked")
        XCTAssertEqual(try store.outbox(), [])
    }

    func testAFailedRunLeavesTheQueueAndALaterRunSendsIt() async throws {
        let store = try FoodStore()
        let fake = FakeFuel()
        try store.save(Fixture.lentils, now: saved)
        try store.save([Fixture.entry("e1", day: 3)], now: saved)
        try store.queue(action: "settings_set", args: ["diet": "pescatarian"], now: saved)
        let outbox = try store.outbox()
        let actions = try store.actions()

        fake.offline = true
        do {
            _ = try await syncer(store, fake).run(now: now)
            XCTFail("the run did not fail")
        } catch {
            XCTAssertEqual(error as? FoodSyncError, .offline)
        }
        XCTAssertEqual(try store.outbox(), outbox)
        XCTAssertEqual(try store.actions(), actions)
        XCTAssertEqual(try store.seq(), 0)
        XCTAssertNil(try store.snapshot().lastSync)
        XCTAssertEqual(try store.snapshot().outboxCount, 3)
        XCTAssertEqual(fake.requests.count, 0)
        XCTAssertEqual(try store.snapshot().entries(on: "2026-03-03").count, 1)

        fake.offline = false
        let outcome = try await syncer(store, fake).run(now: now.addingTimeInterval(600))
        XCTAssertEqual(outcome.sent, 2)
        XCTAssertEqual(Set(fake.records(in: 0).compactMap { $0["id"] as? String }), [Fixture.lentils.id, "e1"])
        XCTAssertEqual((fake.requests[0]["actions"] as? [[String: Any]])?.first?["id"] as? String, actions[0].id)
        XCTAssertEqual(try store.snapshot().outboxCount, 0)
        XCTAssertEqual(try store.seq(), 2)
    }

    func testAnAnswerThatCannotBeReadIsRefusedAndTheQueueStays() async throws {
        struct Garbled: FoodGateway {
            func sync(_ body: Data) async throws -> Data { Data("<html>502</html>".utf8) }
            func query(_ body: Data) async throws -> Data { Data() }
        }
        let store = try FoodStore()
        try store.save(Fixture.lentils, now: saved)
        do {
            _ = try await FoodSync(store: store, gateway: Garbled(), zone: Fixture.la).run(now: now)
            XCTFail("the run did not fail")
        } catch let FoodSyncError.refused(reason) {
            XCTAssertFalse(reason.isEmpty)
        }
        XCTAssertEqual(try store.outbox().count, 1)
    }

    func testARefusedRecordLeavesTheQueueWithItsReasonAndTheNextRequestAsksForEverything() async throws {
        let store = try FoodStore()
        let fake = FakeFuel()
        // This fuel is older: it does not know a waist reading.
        fake.known.remove("waist")
        try store.save(Fixture.lentils, now: saved)
        try store.send(.waist, id: "t-1", WaistReading(id: "t-1", at: "2026-03-03T07:00:00-08:00", cm: 88.5), now: saved)

        let outcome = try await syncer(store, fake).run(now: now)
        XCTAssertEqual(outcome.sent, 2)
        XCTAssertEqual(outcome.refused, [#"t-1: unknown record type "waist""#])
        XCTAssertEqual(try store.outbox(), [])
        XCTAssertNil(fake.record("waist", "t-1"))
        XCTAssertNotNil(fake.record("food", Fixture.lentils.id))
        // fuel is at seq 1, but the phone asks from the start next time.
        XCTAssertEqual(fake.seq, 1)
        XCTAssertEqual(try store.seq(), 0)

        try store.save(Fixture.rice, now: saved)
        let next = try await syncer(store, fake).run(now: now.addingTimeInterval(60))
        XCTAssertEqual(fake.haveSeq(in: 1), 0)
        XCTAssertEqual(next.refused, [])
        // Everything fuel has that was not just sent comes back: the lentils.
        XCTAssertEqual(next.pulled, 1)
        XCTAssertEqual(try store.seq(), 2)
        XCTAssertEqual(try store.snapshot().foods.count, 2)
    }

    func testAMealChangedElsewhereIsRefusedAndFuelsCopyComesBack() async throws {
        let store = try FoodStore()
        let fake = FakeFuel()
        try fake.put("food", id: Fixture.lentils.id, theirFood(Fixture.lentils, name: "Acme lentils", kcal: 120))
        try fake.put("meal", id: Fixture.bowl.id, """
            {"id":"\(Fixture.bowl.id)","name":"Acme lentil bowl, theirs","rev":2,
             "items":[{"food_id":"\(Fixture.lentils.id)","grams":250}],"servings":1,"updated_at":"2026-03-03T09:00:00-08:00",
             "updated_by":"agent"}
            """)
        // The phone never saw that meal and makes its own under the same id.
        let mine = try store.save(Fixture.bowl, now: saved)
        XCTAssertEqual(mine.rev, 1)

        let outcome = try await syncer(store, fake).run(now: now)
        XCTAssertEqual(outcome.refused.count, 1)
        XCTAssertTrue(outcome.refused[0].hasPrefix(Fixture.bowl.id + ": "), outcome.refused[0])
        XCTAssertTrue(outcome.refused[0].contains("rev 2"), outcome.refused[0])
        XCTAssertEqual(fake.records(in: 0).first?["base_rev"] as? Int, 0)
        XCTAssertEqual(fake.record("meal", Fixture.bowl.id)?["name"] as? String, "Acme lentil bowl, theirs")
        XCTAssertEqual(try store.outbox(), [])
        XCTAssertEqual(try store.seq(), 0)

        // The next sync asks for everything, and fuel's meal replaces the
        // phone's.
        _ = try await syncer(store, fake).run(now: now.addingTimeInterval(60))
        XCTAssertEqual(fake.haveSeq(in: 1), 0)
        let theirs = try XCTUnwrap(try store.meal(id: Fixture.bowl.id))
        XCTAssertEqual(theirs.name, "Acme lentil bowl, theirs")
        XCTAssertEqual(theirs.rev, 2)
        XCTAssertEqual(theirs.items, [MealItem(foodID: Fixture.lentils.id, grams: 250)])

        // An edit made from that revision is taken: 3, from 2.
        var edit = theirs
        edit.name = "Acme lentil bowl, ours"
        XCTAssertEqual(try store.save(edit, now: saved).rev, 3)
        let third = try await syncer(store, fake).run(now: now.addingTimeInterval(120))
        XCTAssertEqual(third.refused, [])
        XCTAssertEqual(fake.records(in: 2).first?["base_rev"] as? Int, 2)
        XCTAssertEqual(fake.record("meal", Fixture.bowl.id)?["name"] as? String, "Acme lentil bowl, ours")
        XCTAssertEqual(fake.record("meal", Fixture.bowl.id)?["rev"] as? Int, 3)
    }

    func testSettingsTargetPhaseCheckinAndExpenditureComeFromTheAnswer() async throws {
        let store = try FoodStore()
        let fake = FakeFuel()
        fake.settings["units"] = "metric"
        fake.settings["training_days"] = "tue,thu,sat"
        fake.settings["tz"] = "America/Los_Angeles"
        let was = #"{"id":"g-1","from_day":"2026-02-23","avg_kcal":2350,"training_kcal":2500,"rest_kcal":2238,"protein_g":140,"fat_g":65,"carbs_training_g":339,"carbs_rest_g":273,"expenditure":2710,"source":"checkin"}"#
        let proposed = #"{"id":"","from_day":"2026-03-02","avg_kcal":2360,"training_kcal":2510,"rest_kcal":2248,"protein_g":140,"fat_g":65,"carbs_training_g":341,"carbs_rest_g":276,"expenditure":2723,"source":"checkin"}"#
        fake.targets = try Fixture.object(was)
        fake.phase = try Fixture.object("""
            {"id":"p-1","kind":"cut","start_day":"2026-01-26","start_trend_kg":83.6,"goal_kg":78,"rate_pct_week":0.4,
             "style":"coached","shift_training":true,"protein_g":140,"fat_floor_g":47}
            """)
        fake.checkin = try Fixture.object("""
            {"id":"c-1","week_start":"2026-03-02","proposed":{"was":\(was),"now":\(proposed),"expenditure":2723,"provisional":false,
             "trend_kg":81.8,"phase_kind":"cut","predicted_delta_kg":-0.33,"predicted_keep_kg":-0.34},"state":"offered"}
            """)
        fake.expenditure = try Fixture.object(#"{"day":"2026-03-04","kcal":2723,"known":true,"provisional":false,"trend_kg":81.8}"#)

        _ = try await syncer(store, fake).run(now: now)
        var s = try store.snapshot()
        XCTAssertEqual(s.settings.units, "metric")
        XCTAssertEqual(s.settings.diet, "pescatarian")
        XCTAssertEqual(s.settings.trainingDays, "tue,thu,sat")
        XCTAssertEqual(s.settings.tz, "America/Los_Angeles")
        XCTAssertEqual(s.settings.checkinWeekday, "mon")
        XCTAssertEqual(s.settings.proteinGPerKg, 1.8)
        XCTAssertEqual(s.settings.activity, 1.4)
        XCTAssertEqual(s.target?.id, "g-1")
        XCTAssertEqual(s.target?.avgKcal, 2350)
        XCTAssertEqual(s.target?.trainingKcal, 2500)
        XCTAssertEqual(s.target?.restKcal, 2238)
        XCTAssertEqual(s.target?.carbsTrainingG, 339)
        XCTAssertEqual(s.target?.source, "checkin")
        XCTAssertEqual(s.phase?.kind, "cut")
        XCTAssertEqual(s.phase?.goalKg, 78)
        XCTAssertEqual(s.phase?.ratePctWeek, 0.4)
        XCTAssertNil(s.phase?.endDay)
        XCTAssertEqual(s.checkin?.id, "c-1")
        XCTAssertEqual(s.checkin?.state, "offered")
        XCTAssertEqual(s.checkin?.proposed.was.avgKcal, 2350)
        XCTAssertEqual(s.checkin?.proposed.now.avgKcal, 2360)
        XCTAssertEqual(s.checkin?.proposed.trendKg, 81.8)
        XCTAssertEqual(s.expenditure, ExpenditureNow(day: "2026-03-04", kcal: 2723, known: true, provisional: false, held: nil, trendKg: 81.8))

        // fuel no longer offers a check-in and has no phase: they clear.
        // The settings and target stay as fuel still sends them.
        fake.checkin = nil
        fake.phase = nil
        _ = try await syncer(store, fake).run(now: now.addingTimeInterval(60))
        s = try store.snapshot()
        XCTAssertNil(s.checkin)
        XCTAssertNil(s.phase)
        XCTAssertEqual(s.target?.avgKcal, 2350)
        XCTAssertEqual(s.settings.units, "metric")
    }

    func testSearchAndBarcodeGoToFuelsQuery() async throws {
        let store = try FoodStore()
        let fake = FakeFuel()
        fake.hits = [try Fixture.object(#"{"kind":"ref","id":"usda:0000001","name":"Acme lentils, dry","nutrients":{"kcal":350},"grams":100}"#)]
        let hits = try await syncer(store, fake).search("lentil")
        XCTAssertEqual(hits.map(\.id), ["usda:0000001"])
        XCTAssertEqual(hits.first?.kind, "ref")
        XCTAssertEqual(hits.first?.nutrients, ["kcal": 350])
        let found = try await syncer(store, fake).barcode("0000000000017")
        XCTAssertNil(found)
    }
}

/// The phone pointed at another server, or at one put back from a backup.
final class ServerChangeTests: XCTestCase {
    private let now = Fixture.at(4, 12)
    private let saved = Fixture.at(3, 18)

    private func syncer(_ store: FoodStore, _ fake: FakeFuel) -> FoodSync {
        FoodSync(store: store, gateway: fake, device: "Test phone", zone: Fixture.la)
    }

    private func fuel(_ id: String?) -> FakeFuel {
        let fake = FakeFuel()
        fake.storeID = id
        fake.strict = true
        return fake
    }

    private func dose(_ id: String) -> Dose {
        Dose(id: id, supplementID: Fixture.d3.id, day: "2026-03-03", slot: "morning", at: "2026-03-03T08:05:00-08:00")
    }

    private func types(_ fake: FakeFuel, _ request: Int) -> [String] { fake.records(in: request).compactMap { $0["type"] as? String } }

    /// One of each kind, on the phone and on the server it is synced with.
    private func filled(_ fake: FakeFuel) async throws -> FoodStore {
        let store = try FoodStore()
        for food in [Fixture.lentils, Fixture.rice, Fixture.oil] { try store.save(food, now: saved) }
        try store.save(Fixture.bowl, now: saved)
        try store.save(Fixture.d3, now: saved, today: "2026-03-03")
        try store.save([Fixture.entry("e1", day: 3)], now: saved)
        try store.save([dose("d1")], now: saved)
        try store.save([Water(id: "w1", day: "2026-03-03", at: "2026-03-03T09:00:00-08:00", ml: 300)], now: saved)
        try store.save(DayMark(day: "2026-03-03", complete: true), now: saved)
        let outcome = try await syncer(store, fake).run(now: now)
        XCTAssertEqual(outcome.refused, [])
        XCTAssertEqual(try store.outbox(), [])
        return store
    }

    private func assertHoldsEverything(_ fake: FakeFuel, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(fake.ids("food").isSuperset(of: [Fixture.lentils.id, Fixture.rice.id, Fixture.oil.id]), file: file, line: line)
        XCTAssertTrue(fake.ids("meal").contains(Fixture.bowl.id), file: file, line: line)
        XCTAssertTrue(fake.ids("supplement").contains(Fixture.d3.id), file: file, line: line)
        XCTAssertTrue(fake.ids("entry").contains("e1"), file: file, line: line)
        XCTAssertTrue(fake.ids("dose").contains("d1"), file: file, line: line)
        XCTAssertTrue(fake.ids("water").contains("w1"), file: file, line: line)
        XCTAssertTrue(fake.ids("day").contains("2026-03-03"), file: file, line: line)
    }

    func testAnEmptyServerIsSentEverything() async throws {
        let store = try await filled(fuel("a"))
        let b = fuel("b")
        let outcome = try await syncer(store, b).run(now: now.addingTimeInterval(60))
        assertHoldsEverything(b)
        XCTAssertEqual(outcome.refused, [])
        XCTAssertEqual(try store.outbox(), [])
        XCTAssertEqual(try store.seq(), b.seq)
        XCTAssertEqual(try store.text("fuel_store"), "b")

        // Nothing more to say the next time.
        let before = b.requests.count
        let next = try await syncer(store, b).run(now: now.addingTimeInterval(120))
        XCTAssertEqual(next, FoodSyncOutcome())
        XCTAssertEqual(b.requests.count, before + 1)
    }

    func testAServerWithRecordsOfItsOwnSendsThemAndTakesOurs() async throws {
        let store = try await filled(fuel("a"))
        let b = fuel("b")
        try b.put("food", id: Fixture.salmon.id, #"{"id":"\#(Fixture.salmon.id)","name":"Acme salmon fillet","source":"mine","serving":[],"per_100g":{"kcal":200},"flags":[],"confirmed":true,"updated_at":"2026-03-03T09:00:00-08:00"}"#)
        // The same entry, changed on that server after this phone's copy.
        try b.put("entry", id: "e1", """
            {"id":"e1","day":"2026-03-03","at":"2026-03-03T12:00:00+00:00","kind":"quick","name":"Acme soup, theirs",
             "nutrients":{"kcal":310},"source":"device","updated_at":"2026-03-04T10:00:00+00:00"}
            """)
        // Both seqs are below the one the phone had seen of the old server.
        XCTAssertLessThan(b.seq, try store.seq())
        let outcome = try await syncer(store, b).run(now: now.addingTimeInterval(60))
        XCTAssertEqual(outcome.refused, [])
        assertHoldsEverything(b)
        let s = try store.snapshot()
        XCTAssertEqual(s.foods[Fixture.salmon.id]?.name, "Acme salmon fillet")
        XCTAssertEqual(s.entries.first { $0.id == "e1" }?.name, "Acme soup, theirs")
        XCTAssertEqual(s.outboxCount, 0)
    }

    func testAMealGoesAsNewAndCanBeEditedAfterwards() async throws {
        let a = fuel("a")
        let store = try await filled(a)
        for name in ["Acme bowl 2", "Acme bowl 3"] {
            var meal = try XCTUnwrap(try store.meal(id: Fixture.bowl.id))
            meal.name = name
            try store.save(meal, now: saved)
            _ = try await syncer(store, a).run(now: now)
        }
        XCTAssertEqual(try store.meal(id: Fixture.bowl.id)?.rev, 3)

        let b = fuel("b")
        _ = try await syncer(store, b).run(now: now.addingTimeInterval(60))
        XCTAssertEqual(b.record("meal", Fixture.bowl.id)?["name"] as? String, "Acme bowl 3")
        // It is that server's first revision, here too, so an edit made
        // from it is taken.
        var meal = try XCTUnwrap(try store.meal(id: Fixture.bowl.id))
        XCTAssertEqual(meal.rev, 1)
        meal.name = "Acme bowl 4"
        try store.save(meal, now: now)
        let edit = try await syncer(store, b).run(now: now.addingTimeInterval(120))
        XCTAssertEqual(edit.refused, [])
        XCTAssertEqual(b.record("meal", Fixture.bowl.id)?["name"] as? String, "Acme bowl 4")
    }

    func testAMealThatDiffersOnTheNewServerIsRefusedAndTheirsComesDownInTheSameRun() async throws {
        let store = try await filled(fuel("a"))
        let b = fuel("b")
        try b.put("meal", id: Fixture.bowl.id, """
            {"id":"\(Fixture.bowl.id)","name":"Acme bowl, theirs","rev":2,"items":[],"servings":1,
             "updated_at":"2026-03-01T09:00:00+00:00","updated_by":"device"}
            """)
        let outcome = try await syncer(store, b).run(now: now.addingTimeInterval(60))
        XCTAssertEqual(outcome.refused.count, 1)
        XCTAssertEqual(try store.meal(id: Fixture.bowl.id)?.name, "Acme bowl, theirs")
        XCTAssertEqual(try store.meal(id: Fixture.bowl.id)?.rev, 2)
        XCTAssertEqual(try store.outbox(), [])
    }

    func testASupplementKeepsTheDayItsAmountsCountFrom() async throws {
        let a = fuel("a")
        let store = try await filled(a)
        // As fuel gives it back: a second revision, from 1 March.
        var theirs = try XCTUnwrap(a.record("supplement", Fixture.d3.id))
        theirs["rev"] = 2
        theirs["effective_from"] = "2026-03-01"
        theirs["applies_from"] = nil
        try a.put("supplement", id: Fixture.d3.id, String(decoding: JSONSerialization.data(withJSONObject: theirs), as: UTF8.self))
        _ = try await syncer(store, a).run(now: now)
        XCTAssertNil(try store.supplement(id: Fixture.d3.id)?.appliesFrom)

        let b = fuel("b")
        _ = try await syncer(store, b).run(now: now.addingTimeInterval(60))
        let sent = try XCTUnwrap(b.record("supplement", Fixture.d3.id))
        XCTAssertEqual(sent["applies_from"] as? String, "2026-03-01")
        for key in Supplement.readOnlyKeys { XCTAssertNil(sent[key], key) }
    }

    func testTheFirstSyncAfterTheUpdateRecordsTheServerAndSendsNothingAgain() async throws {
        let a = fuel(nil)
        let store = try await filled(a)
        XCTAssertNil(try store.text("fuel_store"))
        a.storeID = "a"
        let outcome = try await syncer(store, a).run(now: now.addingTimeInterval(60))
        XCTAssertEqual(outcome, FoodSyncOutcome())
        XCTAssertEqual(a.requests.count, 2)
        XCTAssertEqual(try store.text("fuel_store"), "a")
        XCTAssertEqual(try store.outbox(), [])
    }

    func testAServerThatDoesNotNameItsStoreChangesNothing() async throws {
        let store = try await filled(fuel("a"))
        try store.setText("hk_anchor_weight", "w")
        for id in [nil, ""] as [String?] {
            let old = fuel(id)
            let outcome = try await syncer(store, old).run(now: now.addingTimeInterval(60))
            XCTAssertEqual(outcome, FoodSyncOutcome())
            XCTAssertEqual(old.requests.count, 1)
            XCTAssertEqual(try store.text("fuel_store"), "a")
            XCTAssertEqual(try store.text("hk_anchor_weight"), "w")
        }
    }

    func testWhatIsQueuedWhileSwitchingArrivesWithNoRefusalShown() async throws {
        let a = fuel("a")
        let store = try await filled(a)
        // Logged offline: a meal, a dose and an entry whose food and
        // supplement only the old server has.
        try store.save(Meal(id: Fixture.id(2, 7), name: "Acme rice", items: [MealItem(foodID: Fixture.rice.id, grams: 100)]), now: now)
        try store.save([dose("d2")], now: now)
        try store.save([Entry(
            id: "e2", day: "2026-03-04", at: "2026-03-04T12:00:00+00:00", kind: "food", foodID: Fixture.rice.id, name: "Acme brown rice",
            nutrients: ["kcal": 130])], now: now)
        try store.queue(action: "settings_set", args: ["diet": "vegetarian"], now: now)
        let b = fuel("b")
        // One more while the first request is on its way.
        var once = true
        b.during = {
            if once { try store.save([Fixture.entry("e3", day: 4)], now: self.now) }
            once = false
        }
        let outcome = try await syncer(store, b).run(now: now.addingTimeInterval(60))
        XCTAssertEqual(outcome.refused, [])
        XCTAssertEqual(b.ids("entry"), ["e1", "e2", "e3"])
        XCTAssertEqual(b.ids("dose"), ["d1", "d2"])
        XCTAssertEqual(b.ids("meal"), [Fixture.bowl.id, Fixture.id(2, 7)])
        // The decision ran once.
        XCTAssertEqual(b.actions.count, 1)
        XCTAssertEqual(try store.snapshot().outboxCount, 0)
        XCTAssertEqual(try store.snapshot().entries.count, 3)
    }

    func testFoodsGoBeforeWhatUsesThemOverSeveralRequests() async throws {
        let a = fuel("a")
        let store = try await filled(a)
        try store.save((0..<700).map { Fixture.entry("n\($0)", day: 3) }, now: saved)
        _ = try await syncer(store, a).run(now: now)
        // Saved last, so nothing but the order they are queued in puts it first.
        for n in 0..<450 { try store.save(Food(id: Fixture.id(1, 100 + n), name: "Acme \(n)", per100g: ["kcal": 1]), now: saved) }
        try store.save(Meal(id: Fixture.id(2, 7), name: "Acme last", items: [MealItem(foodID: Fixture.id(1, 549), grams: 1)]), now: saved)
        _ = try await syncer(store, a).run(now: now)

        let b = fuel("b")
        let outcome = try await syncer(store, b).run(now: now.addingTimeInterval(60))
        XCTAssertEqual(outcome.refused, [])
        let order = (1..<b.requests.count).flatMap { types(b, $0) }
        XCTAssertEqual(order.count, 1160)
        XCTAssertEqual(Set(order.prefix(453)), ["food"])
        XCTAssertEqual(Set(order[453..<456]), ["meal", "supplement"])
        XCTAssertEqual(order.last, "water")
        XCTAssertEqual(b.ids("entry").count, 701)
        XCTAssertEqual(try store.outbox(), [])
    }

    func testARestoredServerIsFilledAgain() async throws {
        let a = fuel("a")
        let store = try await filled(a)
        let restore = a.backup()
        var meal = try XCTUnwrap(try store.meal(id: Fixture.bowl.id))
        meal.name = "Acme bowl, after the backup"
        try store.save(meal, now: now)
        try store.save(Fixture.salmon, now: now)
        try store.save([Fixture.entry("e2", day: 4)], now: now)
        _ = try await syncer(store, a).run(now: now)
        restore()
        XCTAssertLessThan(a.seq, try store.seq())

        let outcome = try await syncer(store, a).run(now: now.addingTimeInterval(60))
        XCTAssertEqual(outcome.refused, [])
        assertHoldsEverything(a)
        XCTAssertTrue(a.ids("food").contains(Fixture.salmon.id))
        XCTAssertTrue(a.ids("entry").contains("e2"))
        // The backup's older meal does not replace the newer one here.
        XCTAssertEqual(a.record("meal", Fixture.bowl.id)?["name"] as? String, "Acme bowl, after the backup")
        XCTAssertEqual(a.record("meal", Fixture.bowl.id)?["rev"] as? Int, 2)
        XCTAssertEqual(try store.meal(id: Fixture.bowl.id)?.name, "Acme bowl, after the backup")
        XCTAssertEqual(try store.meal(id: Fixture.bowl.id)?.rev, 2)
        XCTAssertEqual(try store.outbox(), [])
        XCTAssertEqual(try store.seq(), a.seq)
    }

    func testAMealChangedOnARestoredServerSinceIsNotReplaced() async throws {
        let a = fuel("a")
        let store = try await filled(a)
        let restore = a.backup()
        var meal = try XCTUnwrap(try store.meal(id: Fixture.bowl.id))
        meal.name = "Acme bowl, after the backup"
        try store.save(meal, now: saved.addingTimeInterval(60))
        for n in 0..<5 { try store.save([Fixture.entry("x\(n)", day: 4)], now: saved) }
        _ = try await syncer(store, a).run(now: now)
        restore()
        try a.put("meal", id: Fixture.bowl.id, """
            {"id":"\(Fixture.bowl.id)","name":"Acme bowl, newest","rev":2,"items":[],"servings":1,
             "updated_at":"2026-03-04T11:00:00+00:00","updated_by":"device"}
            """)
        _ = try await syncer(store, a).run(now: now.addingTimeInterval(60))
        XCTAssertEqual(a.record("meal", Fixture.bowl.id)?["name"] as? String, "Acme bowl, newest")
        XCTAssertEqual(try store.meal(id: Fixture.bowl.id)?.name, "Acme bowl, newest")
    }

    func testReadingsGoAgain() async throws {
        let a = fuel("a")
        let store = try await filled(a)
        try store.setText("hk_anchor_weight", "w")
        try store.setText("hk_anchor_vitamin_d", "d")
        try HandReading.save([
            HandReading(id: "h1", kind: .weight, at: "2026-03-02T07:00:00-08:00", value: 81.5),
            HandReading(id: "h2", kind: .waist, at: "2026-03-02T07:01:00-08:00", value: 88),
        ], store)
        _ = try await syncer(store, a).run(now: now)
        XCTAssertEqual(try store.text("hk_anchor_weight"), "w")
        XCTAssertEqual(try store.text("hk_anchor_vitamin_d"), "d")
        // One from Health still waiting when the server changes.
        try store.send(.weight, id: "w-1", WeightReading(id: "w-1", at: "2026-03-03T07:00:00-08:00", kg: 81.8), now: now)

        let b = fuel("b")
        let outcome = try await syncer(store, b).run(now: now.addingTimeInterval(60))
        XCTAssertEqual(outcome.refused, [])
        // Health is read from the start again; the typed ones went by themselves.
        XCTAssertNil(try store.text("hk_anchor_weight"))
        XCTAssertNil(try store.text("hk_anchor_vitamin_d"))
        XCTAssertEqual(b.ids("weight"), ["w-1", "h1"])
        XCTAssertEqual(b.record("weight", "h1")?["source"] as? String, "manual")
        XCTAssertEqual(b.record("weight", "h1")?["kg"] as? Double, 81.5)
        XCTAssertEqual(b.record("waist", "h2")?["cm"] as? Double, 88)
        XCTAssertEqual(HandReading.load(store).count, 2)
        XCTAssertEqual(try store.outbox(), [])
    }

    func testAServerThatKeepsChangingIsFollowedOnceInARun() async throws {
        let store = try await filled(fuel("a"))
        let b = fuel("b")
        var n = 0
        b.during = {
            n += 1
            b.storeID = "b\(n)"
        }
        _ = try await syncer(store, b).run(now: now.addingTimeInterval(60))
        XCTAssertEqual(b.requests.count, 2)
        // Nothing is taken as settled: all of it waits for the next run.
        XCTAssertEqual(try store.outbox().count, 9)
        b.during = nil
        b.storeID = "b"
        _ = try await syncer(store, b).run(now: now.addingTimeInterval(120))
        assertHoldsEverything(b)
        XCTAssertEqual(try store.outbox(), [])
    }

    func testAChangeCutShortIsFinishedByTheNextRun() async throws {
        let store = try await filled(fuel("a"))
        let b = fuel("b")
        try b.put("entry", id: "e1", """
            {"id":"e1","day":"2026-03-03","at":"2026-03-03T12:00:00+00:00","kind":"quick","name":"Acme soup, theirs",
             "nutrients":{"kcal":310},"source":"device","updated_at":"2026-03-04T10:00:00+00:00"}
            """)
        // The third request, the one that takes everything, does not get through.
        b.during = { if b.count == 3 { throw FoodSyncError.offline } }
        do {
            _ = try await syncer(store, b).run(now: now.addingTimeInterval(60))
            XCTFail("the run did not fail")
        } catch { XCTAssertEqual(error as? FoodSyncError, .offline) }
        XCTAssertEqual(try store.seq(), 0)
        b.during = nil
        _ = try await syncer(store, b).run(now: now.addingTimeInterval(120))
        XCTAssertEqual(try store.entry(id: "e1")?.name, "Acme soup, theirs")
        XCTAssertEqual(try store.seq(), b.seq)
    }
}

final class LocalSearchTests: XCTestCase {
    private let soup = Meal(id: Fixture.id(2, 2), name: "Acme lentil soup", rev: 1, items: [MealItem(foodID: Fixture.lentils.id, grams: 200)])
    /// Not something a pescatarian eats: here to be flagged.
    private let cup = Food(id: Fixture.id(1, 9), name: "Acme lentil jelly cup", per100g: ["kcal": 80], flags: ["gelatin"])

    private func snapshot() -> FoodSnapshot {
        var s = FoodSnapshot()
        s.foods = Fixture.foods
        s.foods[cup.id] = cup
        s.meals = [Fixture.bowl, soup]
        // The soup was logged twice and the lentils once.
        s.entries = [
            Entry(id: "a", day: "2026-03-02", at: "2026-03-02T12:00:00+00:00", kind: "meal", mealID: soup.id, name: soup.name, nutrients: ["kcal": 240]),
            Entry(id: "b", day: "2026-03-03", at: "2026-03-03T12:00:00+00:00", kind: "meal", mealID: soup.id, name: soup.name, nutrients: ["kcal": 240]),
            Entry(id: "c", day: "2026-03-03", at: "2026-03-03T18:00:00+00:00", kind: "food", foodID: Fixture.lentils.id, name: "Acme lentils", nutrients: ["kcal": 120]),
            Entry(id: "d", day: "2026-03-03", at: "2026-03-03T19:00:00+00:00", kind: "meal", mealID: Fixture.bowl.id, name: "Acme lentil bowl", nutrients: ["kcal": 355], deleted: true),
        ]
        return s
    }

    func testMealsComeBeforeFoodsMostUsedFirst() {
        let hits = LocalSearch.hits("lentil", in: snapshot())
        XCTAssertEqual(hits.map(\.id), [soup.id, Fixture.bowl.id, Fixture.lentils.id, cup.id])
        XCTAssertEqual(hits.map(\.kind), ["meal", "meal", "food", "food"])
        XCTAssertEqual(hits.map(\.uses), [2, nil, 1, nil])
        // A meal is offered as one serving: the soup is 200 g of lentils,
        // 240 kcal; the bowl makes two, so half of it, 355 kcal.
        XCTAssertEqual(hits[0].servings, 1)
        XCTAssertEqual(hits[0].nutrients?.kcal, 240)
        XCTAssertEqual(hits[1].nutrients?.kcal, 355)
        XCTAssertEqual(hits[1].meal, Fixture.bowl)
        // A food is offered as its first serving (a 200 g cup of lentils
        // is 240 kcal), or 100 g when it has none.
        XCTAssertEqual(hits[2].grams, 200)
        XCTAssertEqual(hits[2].nutrients?.kcal, 240)
        XCTAssertEqual(hits[2].food, Fixture.lentils)
        XCTAssertEqual(hits[3].grams, 100)
        XCTAssertEqual(hits[3].nutrients?.kcal, 80)
    }

    func testDietConflictsAreMarked() {
        var s = snapshot()
        let hits = LocalSearch.hits("lentil", in: s)
        XCTAssertNil(hits[0].conflicts)
        XCTAssertEqual(hits[2].conflicts, [])
        XCTAssertEqual(hits[3].conflicts, ["gelatin"])
        // Fish is fine for a pescatarian and not for a vegetarian.
        XCTAssertEqual(LocalSearch.hits("salmon", in: s).first?.conflicts, [])
        s.settings.diet = "vegetarian"
        XCTAssertEqual(LocalSearch.hits("salmon", in: s).first?.conflicts, ["fish"])
        s.settings.diet = "none"
        XCTAssertEqual(LocalSearch.hits("jelly", in: s).first?.conflicts, [])
    }

    func testMatching() {
        var s = snapshot()
        XCTAssertEqual(LocalSearch.hits("", in: s), [])
        XCTAssertEqual(LocalSearch.hits("   ", in: s), [])
        XCTAssertEqual(LocalSearch.hits("tofu", in: s), [])
        // Every word must be there, in any case and order.
        XCTAssertEqual(LocalSearch.hits("BOWL lentil", in: s).map(\.id), [Fixture.bowl.id])
        XCTAssertEqual(LocalSearch.hits("rice", in: s).map(\.name), ["Acme brown rice"])
        // The brand counts for a food.
        s.foods[Fixture.rice.id]?.brand = "Northfield"
        XCTAssertEqual(LocalSearch.hits("northfield", in: s).map(\.id), [Fixture.rice.id])
        // Unused ones are by name; the limit cuts the list.
        XCTAssertEqual(
            LocalSearch.hits("acme", in: s).map(\.name),
            [
                "Acme lentil soup", "Acme lentil bowl", "Acme lentils", "Acme brown rice", "Acme lentil jelly cup", "Acme olive oil",
                "Acme salmon fillet",
            ])
        XCTAssertEqual(LocalSearch.hits("acme", in: s, limit: 3).map(\.kind), ["meal", "meal", "food"])
        // An archived food is not offered.
        s.foods[cup.id]?.archived = true
        XCTAssertEqual(LocalSearch.hits("jelly", in: s), [])
    }

    func testMergeDropsWhatThePhoneAlreadyShows() throws {
        let local = LocalSearch.hits("lentil", in: snapshot())
        let remote: [Hit] = [
            try Fixture.decode(#"{"kind":"food","id":"\#(Fixture.lentils.id)","name":"Acme lentils"}"#),
            try Fixture.decode(#"{"kind":"ref","id":"usda:0000001","name":"Acme lentils, dry"}"#),
            try Fixture.decode(#"{"kind":"meal","id":"\#(Fixture.bowl.id)","name":"Acme lentil bowl"}"#),
            try Fixture.decode(#"{"kind":"ref","id":"usda:0000002","name":"Acme lentil pasta"}"#),
        ]
        let merged = LocalSearch.merge(local: local, remote: remote)
        XCTAssertEqual(merged.map(\.id), [soup.id, Fixture.bowl.id, Fixture.lentils.id, cup.id, "usda:0000001", "usda:0000002"])
        // The phone's own copy is the one kept.
        XCTAssertEqual(merged[2].food, Fixture.lentils)
        XCTAssertEqual(LocalSearch.merge(local: [], remote: remote).count, 4)
        XCTAssertEqual(LocalSearch.merge(local: local, remote: []), local)
    }
}
