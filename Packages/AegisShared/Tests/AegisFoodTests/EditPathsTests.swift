import XCTest
@testable import AegisFood

/// The ways to change and take back what was logged or set. Every figure
/// is invented.
@MainActor
final class EditPathsTests: XCTestCase {
    private func make() throws -> (FoodModel, FoodStore) {
        let store = try Fixture.store()
        return (FoodModel(store: store, gateway: nil, now: { Fixture.at(4, 20) }), store)
    }

    private func args(_ store: FoodStore, _ tool: String) throws -> [[String: Any]] {
        try store.actions().filter { $0.tool == tool }.map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.args.utf8)) as? [String: Any])
        }
    }

    func testARemovedEntryComesBackAsItWas() throws {
        let (model, _) = try make()
        let entry = Fixture.entry(Fixture.id(9, 1), day: 4)
        model.log([entry])
        XCTAssertEqual(model.snapshot.entries(on: Fixture.day(4)).count, 1)

        model.remove(entry)
        XCTAssertTrue(model.snapshot.entries(on: Fixture.day(4)).isEmpty)
        XCTAssertEqual(model.lastRemoved?.id, entry.id)

        model.undoRemove()
        let back = try XCTUnwrap(model.snapshot.entries(on: Fixture.day(4)).first)
        XCTAssertEqual(back.id, entry.id)
        XCTAssertEqual(back.name, entry.name)
        assertNutrients(back.nutrients, entry.nutrients)
        XCTAssertNil(model.lastRemoved, "there is one undo, not two")
    }

    func testAnEntryMovedToAnotherTimeFollowsItsDay() throws {
        let (model, _) = try make()
        let entry = Fixture.entry(Fixture.id(9, 2), day: 4, hour: 12)
        model.log([entry])

        model.setTime(entry, at: Fixture.at(3, 19, 30))

        XCTAssertTrue(model.snapshot.entries(on: Fixture.day(4)).isEmpty)
        let moved = try XCTUnwrap(model.snapshot.entries(on: Fixture.day(3)).first)
        XCTAssertEqual(moved.id, entry.id)
        XCTAssertEqual(FoodTime.date(stamp: moved.at), Fixture.at(3, 19, 30))
    }

    func testRenamingKeepsTheFigures() throws {
        let (model, _) = try make()
        let entry = Fixture.entry(Fixture.id(9, 3), day: 4)
        model.log([entry])

        model.rename(entry, to: "  Acme nut bar ")
        model.rename(entry, to: "   ")

        let renamed = try XCTUnwrap(model.snapshot.entries(on: Fixture.day(4)).first)
        XCTAssertEqual(renamed.name, "Acme nut bar")
        assertNutrients(renamed.nutrients, entry.nutrients)
    }

    func testAnArchivedFoodIsKeptAndCanComeBack() throws {
        let (model, store) = try make()
        model.archive(Fixture.rice)
        XCTAssertEqual(model.snapshot.foods[Fixture.rice.id]?.archived, true)
        XCTAssertTrue(try store.outbox().contains { $0.type == .food && $0.recordID == Fixture.rice.id })

        model.restore(try XCTUnwrap(model.snapshot.foods[Fixture.rice.id]))
        XCTAssertNotEqual(model.snapshot.foods[Fixture.rice.id]?.archived, true)
    }

    func testSaveAndLogRecordsOneServingAndCountsTheUse() throws {
        let (model, _) = try make()
        XCTAssertEqual(model.uses(of: Fixture.bowl), 0)

        model.saveAndLog(Fixture.bowl)

        let logged = model.snapshot.entries.filter { $0.mealID == Fixture.bowl.id }
        XCTAssertEqual(logged.count, 1)
        assertNutrients(logged[0].nutrients, Plate.nutrients(of: Fixture.bowl, foods: Fixture.foods))
        XCTAssertEqual(model.uses(of: Fixture.bowl), 1)
    }

    func testAWeightTypedInGoesToFuelAndCanBeChangedAndTakenBack() throws {
        let (model, store) = try make()
        let reading = HandReading(id: Fixture.id(8, 1), kind: .weight, at: FoodTime.stamp(Fixture.at(4, 7)), value: 80.4)

        XCTAssertTrue(model.save(reading))
        XCTAssertEqual(model.handReadings.map(\.value), [80.4])
        var json = try Fixture.object(try XCTUnwrap(store.json(.weight, id: reading.id)))
        XCTAssertEqual(json["kg"] as? Double, 80.4)
        XCTAssertEqual(json["source"] as? String, "manual")

        var changed = reading
        changed.value = 80.1
        XCTAssertTrue(model.save(changed))
        XCTAssertEqual(model.handReadings.map(\.value), [80.1], "the same id replaces the reading")

        model.remove(changed)
        XCTAssertTrue(model.handReadings.isEmpty)
        json = try Fixture.object(try XCTUnwrap(store.json(.weight, id: reading.id)))
        XCTAssertEqual(json["deleted"] as? Bool, true)
    }

    func testAReadingFuelWouldRefuseIsNotQueued() throws {
        let (model, store) = try make()
        XCTAssertFalse(model.save(HandReading(kind: .weight, at: FoodTime.stamp(Fixture.at(4, 7)), value: 12)))
        XCTAssertFalse(model.save(HandReading(kind: .waist, at: FoodTime.stamp(Fixture.at(4, 7)), value: 400)))
        XCTAssertTrue(model.handReadings.isEmpty)
        XCTAssertTrue(try store.outbox().isEmpty)
    }

    func testAWaistKeepsItsOwnRecordType() throws {
        let (model, store) = try make()
        let reading = HandReading(id: Fixture.id(8, 2), kind: .waist, at: FoodTime.stamp(Fixture.at(4, 7)), value: 85)
        XCTAssertTrue(model.save(reading))
        XCTAssertEqual(try Fixture.object(try XCTUnwrap(store.json(.waist, id: reading.id)))["cm"] as? Double, 85)
    }

    func testTheTargetByHandSendsOnlyWhatWasGiven() throws {
        let (model, store) = try make()
        model.setTarget(avgKcal: 2400.4, proteinG: 150, fatG: nil, trainingKcal: 2550, restKcal: 0)
        model.setTarget(avgKcal: 0)

        let sent = try args(store, "target_set")
        XCTAssertEqual(sent.count, 1, "no energy, no target")
        XCTAssertEqual(sent[0]["avg_kcal"] as? Double, 2400)
        XCTAssertEqual(sent[0]["protein_g"] as? Double, 150)
        XCTAssertEqual(sent[0]["training_kcal"] as? Double, 2550)
        XCTAssertNil(sent[0]["fat_g"])
        XCTAssertNil(sent[0]["rest_kcal"])
    }

    func testThePhaseCarriesItsProgrammeAndCanBeEnded() throws {
        let (model, store) = try make()
        model.setPhase(kind: "cut", goalKg: 76, ratePctWeek: 0.5, shiftTraining: true, proteinG: 150, style: "manual")
        model.endPhase()

        let set = try XCTUnwrap(args(store, "phase_set").first)
        XCTAssertEqual(set["style"] as? String, "manual")
        XCTAssertEqual(set["rate_pct_week"] as? Double, 0.5)
        XCTAssertEqual(try args(store, "phase_end").count, 1)
    }

    func testTheAssistantSwitchesGoAsAccessSet() throws {
        let (model, store) = try make()
        model.setAgentRead(true)
        model.setAgentLog(false)
        model.setUnattended(true)

        let sent = try args(store, "access_set")
        XCTAssertEqual(sent.count, 3)
        XCTAssertEqual(sent[0]["agent_read"] as? Bool, true)
        XCTAssertEqual(sent[1]["agent_log"] as? Bool, false)
        XCTAssertEqual(sent[2]["unattended"] as? Bool, true)
        XCTAssertEqual(model.snapshot.settings.agentRead, true)
        XCTAssertEqual(model.snapshot.settings.agentLog, false)
    }

    func testCopyingDrinksIsThisPhonesChoiceAndIsKept() throws {
        let (model, store) = try make()
        XCTAssertFalse(model.copyIncludesDrinks)
        model.setCopyIncludesDrinks(true)
        XCTAssertTrue(FoodModel(store: store, gateway: nil, now: { Fixture.at(4, 20) }).copyIncludesDrinks)
        XCTAssertTrue(try store.actions().isEmpty, "nothing for fuel in it")
    }

    // MARK: The Goal screen's figures

    /// 82.0 down to 80.5 is 1.5 kg lost with 4.5 to go to 76. At 0.5 % a
    /// week of 80.5 kg that is 0.4025 kg a week: 11.18 weeks, 79 days.
    func testTheOutlookOfACut() {
        let phase = Phase(
            id: "p1", kind: "cut", startDay: Fixture.day(1), endDay: nil, startTrendKg: 82, goalKg: 76, ratePctWeek: 0.5,
            style: "coached", shiftTraining: false, proteinG: 150, fatFloorG: 50)
        let target = Target(avgKcal: 2100, proteinG: 150, fatG: 70)
        let now = ExpenditureNow(day: Fixture.day(4), kcal: 2540, known: true, provisional: false, held: nil, trendKg: 80.5)

        let out = GoalMath.outlook(phase: phase, target: target, expenditure: now, today: Fixture.day(4))

        XCTAssertEqual(try XCTUnwrap(out.changedKg), -1.5, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(out.toGoKg), 4.5, accuracy: 0.0001)
        XCTAssertEqual(out.balanceKcal, -440)
        XCTAssertEqual(try XCTUnwrap(out.weeksToGo), 11.18, accuracy: 0.01)
        XCTAssertEqual(out.goalDay, FoodTime.addDays(Fixture.day(4), 79))
    }

    func testNoGoalDateWithoutAGoalAheadOrARate() {
        var phase = Phase(
            id: "p1", kind: "cut", startDay: Fixture.day(1), endDay: nil, startTrendKg: 82, goalKg: 81, ratePctWeek: 0.5,
            style: "coached", shiftTraining: false, proteinG: 150, fatFloorG: 50)
        let now = ExpenditureNow(day: Fixture.day(4), kcal: nil, known: false, provisional: true, held: nil, trendKg: 80.5)
        XCTAssertNil(GoalMath.outlook(phase: phase, target: nil, expenditure: now, today: Fixture.day(4)).goalDay, "already past it")
        phase.kind = "maintain"
        phase.goalKg = 76
        XCTAssertNil(GoalMath.outlook(phase: phase, target: nil, expenditure: now, today: Fixture.day(4)).goalDay)
        XCTAssertNil(GoalMath.outlook(phase: nil, target: nil, expenditure: nil, today: Fixture.day(4)).balanceKcal)
    }

    /// 0.5 % of 80 kg is 0.4 kg a week; at 7700 kcal a kg that is 440 a day.
    func testThePreviewOfAPhase() throws {
        let cut = try XCTUnwrap(GoalMath.preview(kind: "cut", ratePctWeek: 0.5, trendKg: 80, expenditure: 2500, proteinG: 150))
        XCTAssertEqual(cut.kcal, 2500 - (0.4 * FoodMath.kcalPerKg / 7).rounded())
        let recomp = try XCTUnwrap(GoalMath.preview(kind: "recomp", ratePctWeek: 0.5, trendKg: 80, expenditure: 2500, proteinG: 150))
        XCTAssertEqual(recomp.kcal, 2500)
        XCTAssertEqual(recomp.proteinG, 150)
        XCTAssertNil(GoalMath.preview(kind: "cut", ratePctWeek: 0.5, trendKg: nil, expenditure: 2500, proteinG: nil))
    }
}
