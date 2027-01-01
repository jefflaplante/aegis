import AegisCore
import XCTest
@testable import AegisTraining

private final class TestClock: @unchecked Sendable {
    var now = Fixture.at(9, 18, 0)
    func advance(_ seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }
}

/// A workout whose end waits until the test lets it go.
@MainActor
private final class SlowWorkout: WorkoutSession {
    var events: [String] = []
    var begun: [Date] = []
    var results: [WorkoutMeasurements] = []
    var waits = false
    var heartRate: Double? { nil }
    var changed: (() -> Void)?
    var commanded: ((WorkoutCommand) -> Void)?
    func begin(sessionID: String, at: Date) { events.append("begin"); begun.append(at) }
    func pause(at: Date) { events.append("pause") }
    func resume(at: Date) { events.append("resume") }
    func setLogged(id: String, at: Date) { events.append("set") }
    func end(at: Date) async -> WorkoutMeasurements? {
        events.append("end")
        while waits { await Task.yield() }
        events.append("ended")
        return results.isEmpty ? nil : results.removeFirst()
    }
    func discard() { events.append("discard") }
    func show(_ status: WorkoutStatus) {}
    var removed: [String] = []
    func removeSaved(workoutUUID: String) { removed.append(workoutUUID) }
}

/// Going on with a session that was finished. Invented figures.
@MainActor
final class ContinueTests: XCTestCase {
    private let clock = TestClock()
    private let workout = SlowWorkout()
    private var store: TrainingStore!

    private func model() throws -> TrainingModel {
        store = try TrainingStore()
        try store.load(
            exercises: [Fixture.squat, Fixture.press, Fixture.curl], routines: [
                Routine(id: "r1", name: "Day one", rev: 1, items: [
                    RoutineItem(exerciseID: Fixture.squat.id, sets: [SetTarget(reps: 5), SetTarget(reps: 5)], restS: 60),
                    RoutineItem(exerciseID: Fixture.press.id, sets: [SetTarget(reps: 5), SetTarget(reps: 5)], restS: 60),
                    RoutineItem(exerciseID: Fixture.curl.id, sets: [SetTarget(reps: 10)], restS: 60),
                ]),
                Routine(id: "r2", name: "Day two", rev: 1),
            ],
            schedule: Schedule(rotation: ["r1", "r2"], rev: 1), sessions: [], sets: [])
        return again()
    }

    private func again() -> TrainingModel {
        let clock = self.clock
        return TrainingModel(store: store, workout: workout, now: { clock.now })
    }

    private func settle(_ until: @escaping @MainActor () -> Bool) async {
        for _ in 0..<10_000 where !until() { await Task.yield() }
        XCTAssertTrue(until())
    }

    private func ends(_ count: Int) -> Bool { workout.events.filter { $0 == "ended" }.count == count }

    /// Two sets at 135 lb logged over 20 minutes, the press skipped, finished and left.
    private func finishedEarly(_ model: TrainingModel) throws -> String {
        model.start(model.nextRoutine)
        let plan = try XCTUnwrap(model.plan)
        model.setWeight(135)
        model.logSet()
        model.logSet()
        model.skip(plan.items[1].id)
        clock.advance(1200)
        model.finish()
        model.closeSummary()
        return plan.sessionID
    }

    func testAFinishedSessionGoesOnWhereItWas() async throws {
        let model = try model()
        let id = try finishedEarly(model)
        await settle { self.ends(1) }
        XCTAssertNil(model.plan)
        XCTAssertEqual(model.continuable?.id, id)

        clock.advance(3600)
        model.continueSession(id)
        let plan = try XCTUnwrap(model.plan)
        XCTAssertEqual(plan.sessionID, id)
        XCTAssertEqual(model.route, .session)
        XCTAssertNil(model.snapshot.session(id)?.endedAt)
        XCTAssertEqual(plan.loggedCount, 2)
        XCTAssertTrue(plan.items[1].skipped, "what was skipped today stays skipped")
        XCTAssertEqual(plan.current?.item, 2)
        XCTAssertEqual(plan.elapsed(now: clock.now), 1200, "the time in between is a pause")
        XCTAssertEqual(workout.begun.last, clock.now, "the second workout does not cover the break")
        XCTAssertFalse(model.canContinue(id), "it runs")

        clock.advance(60)
        model.logSet()
        XCTAssertNil(model.lastLogged?.restBeforeS, "a break is not a rest")
        model.finish()
        XCTAssertEqual(model.snapshot.session(id)?.ended, clock.now)
        XCTAssertEqual(model.snapshot.sets(in: id).count, 3)
        XCTAssertEqual(model.snapshot.finished.count, 1, "one session, not two")
    }

    func testThePlanHoldsAcrossARestart() async throws {
        let first = try model()
        let id = try finishedEarly(first)
        await settle { self.ends(1) }
        clock.advance(600)
        let second = again()
        second.continueSession(id)
        XCTAssertEqual(second.plan?.items[1].skipped, true)
        XCTAssertEqual(second.plan?.loggedCount, 2)
        let taken = clock.now
        clock.advance(300)
        let third = again()
        XCTAssertEqual(third.plan?.continued?.at, taken)
        XCTAssertEqual(workout.begun.last, taken, "picked up from where it was continued, not from the start")
    }

    func testSetsChangedSinceAreAsTheyWereLeft() async throws {
        let model = try model()
        let id = try finishedEarly(model)
        await settle { self.ends(1) }
        let sets = model.snapshot.sets(in: id)
        var corrected = sets[0]
        corrected.weight = 140
        model.update(corrected)
        model.remove(sets[1])
        let added = try XCTUnwrap(model.addSet(toSession: id, exerciseID: Fixture.curl.id))

        model.continueSession(id)
        let plan = try XCTUnwrap(model.plan)
        XCTAssertEqual(plan.items[0].sets.map(\.id), [sets[0].id])
        XCTAssertEqual(plan.items[0].sets[0].weight, 140)
        XCTAssertEqual(plan.items[2].sets.map(\.id), [added.id], "it takes the planned set's place")
        XCTAssertTrue(plan.items[2].isDone)
    }

    func testWithoutItsPlanTheRoutineIsUsed() async throws {
        let model = try model()
        let id = try finishedEarly(model)
        await settle { self.ends(1) }
        let snapshot = model.snapshot
        let session = try XCTUnwrap(snapshot.session(id))
        let sets = snapshot.sets(in: id)

        // Everything of the squat, and an exercise the routine lacks.
        var other = snapshot
        other.sets = sets + [Fixture.set("x", session: id, day: 9, exercise: Fixture.pushdown, weight: 50, reps: 12)]
        let whole = SessionPlan.again(session, kept: nil, in: other, now: clock.now)
        XCTAssertEqual(whole.items.map(\.exerciseID), [Fixture.squat.id, Fixture.press.id, Fixture.curl.id, Fixture.pushdown.id])
        XCTAssertEqual(whole.loggedCount, 3)
        XCTAssertEqual(whole.current?.item, 1)

        // One squat of two: the other goes on from its weight.
        other.sets = [sets[0]]
        let part = SessionPlan.again(session, kept: nil, in: other, now: clock.now)
        XCTAssertEqual(part.items[0].sets.map(\.isLogged), [true, false])
        XCTAssertEqual(part.items[0].sets[1].weight, 135)
        XCTAssertEqual(part.current?.item, 0)
    }

    func testFinishingWithNothingMoreKeepsTheOldEnd() async throws {
        let model = try model()
        let id = try finishedEarly(model)
        await settle { self.ends(1) }
        let before = try XCTUnwrap(model.snapshot.session(id))
        clock.advance(1800)
        model.continueSession(id)
        clock.advance(30)
        model.finish()
        XCTAssertNil(model.plan)
        XCTAssertEqual(model.snapshot.session(id), before)
        XCTAssertEqual(model.route, .summary(sessionID: id))
        XCTAssertEqual(workout.events.last, "discard")
        XCTAssertTrue(model.canContinue(id))
    }

    func testDiscardingTakesBackOnlyWhatWasAdded() async throws {
        let model = try model()
        let id = try finishedEarly(model)
        await settle { self.ends(1) }
        let before = try XCTUnwrap(model.snapshot.session(id))
        let sets = model.snapshot.sets(in: id)
        clock.advance(1800)
        model.continueSession(id)
        clock.advance(30)
        model.logSet()
        XCTAssertEqual(model.plan?.setsSinceContinued.count, 1)
        model.abandon()
        XCTAssertNil(model.plan)
        XCTAssertEqual(model.snapshot.session(id), before)
        XCTAssertEqual(model.snapshot.sets(in: id), sets)
    }

    func testHealthFiguresOfBothPartsAreJoined() async throws {
        var first = WorkoutMeasurements()
        (first.hkWorkoutUUID, first.energyKcal, first.hrAvg, first.hrMin, first.hrMax) = ("W-1", 100, 120, 80, 150)
        var second = WorkoutMeasurements()
        (second.hkWorkoutUUID, second.energyKcal, second.hrAvg, second.hrMin, second.hrMax) = ("W-2", 50, 140, 90, 160)
        workout.results = [first, second]
        let model = try model()
        let id = try finishedEarly(model)
        await settle { model.snapshot.session(id)?.hkWorkoutUUID == "W-1" }
        clock.advance(3600)
        model.continueSession(id)
        clock.advance(400)
        model.logSet()
        model.finish()
        model.closeSummary()
        await settle { model.snapshot.session(id)?.hkWorkoutUUID == "W-2" }
        let session = try XCTUnwrap(model.snapshot.session(id))
        XCTAssertEqual(session.energyKcal, 150)
        XCTAssertEqual(session.hrAvg, 125, "20 minutes at 120, 6:40 at 140")
        XCTAssertEqual(session.hrMin, 80)
        XCTAssertEqual(session.hrMax, 160)

        model.removeSession(id)
        XCTAssertEqual(workout.removed, ["W-1", "W-2"])
    }

    func testContinuingWhileTheWorkoutIsStillBeingSaved() async throws {
        workout.waits = true
        let model = try model()
        let id = try finishedEarly(model)
        await settle { self.workout.events.contains("end") }
        model.continueSession(id)
        clock.advance(60)
        model.logSet()
        XCTAssertEqual(workout.events.last, "end", "nothing is asked of the workout that is ending")
        workout.waits = false
        await settle { self.workout.events.last == "set" }
        XCTAssertEqual(workout.events.suffix(4), ["end", "ended", "begin", "set"])
        XCTAssertEqual(model.plan?.sessionID, id)
        XCTAssertNil(model.snapshot.session(id)?.endedAt)
    }

    func testNotLongAfterwardsNorBesideAnother() async throws {
        let model = try model()
        let id = try finishedEarly(model)
        await settle { self.ends(1) }
        model.start(nil)
        let running = try XCTUnwrap(model.plan).sessionID
        XCTAssertFalse(model.canContinue(id))
        model.continueSession(id)
        XCTAssertEqual(model.plan?.sessionID, running)
        model.finish()
        XCTAssertTrue(model.canContinue(id))
        clock.advance(TrainingModel.continueWindow)
        XCTAssertFalse(model.canContinue(id))
        XCTAssertNil(model.continuable)
    }

    func testReopeningIsSentWithoutAnEnd() async throws {
        let model = try model()
        let id = try finishedEarly(model)
        await settle { self.ends(1) }
        model.continueSession(id)
        let batch = try store.syncBatch(device: "phone", limit: 50)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: batch.body) as? [String: Any])
        let records = try XCTUnwrap(body["records"] as? [[String: Any]])
        let session = try XCTUnwrap(records.first { $0["id"] as? String == id })
        XCTAssertEqual(session["ended_at"] as? String ?? "", "")
    }

    /// The session's screen, fading out with no session in it, must not
    /// close the summary (and its Undo) that came in its place.
    func testTheSummaryStaysWhenTheSessionsScreenLeaves() throws {
        let model = try model()
        model.start(model.nextRoutine)
        model.logSet()
        let id = try XCTUnwrap(model.plan).sessionID
        model.leaveEndedSession()
        XCTAssertEqual(model.route, .session, "a session that runs stays")
        model.finish()
        model.leaveEndedSession()
        XCTAssertEqual(model.route, .summary(sessionID: id))
        model.path = [.session]
        model.leaveEndedSession()
        XCTAssertNil(model.route, "finished from elsewhere: back to the pane")
    }

    /// A swipe does what the button of the same screen does.
    func testLeavingAScreenGoesWhereItsBackButtonGoes() throws {
        let model = try model()
        model.path = [.exercises, .exerciseDetail(exerciseID: "x")]
        model.leaveScreen()
        XCTAssertEqual(model.path, [.exercises])
        model.leaveScreen()
        XCTAssertNil(model.route)
        model.leaveScreen()
        XCTAssertNil(model.route, "nothing before the first page")

        model.path = [.programme]
        model.start(model.nextRoutine)
        model.logSet()
        XCTAssertEqual(model.route, .session)
        model.leaveScreen()
        XCTAssertNil(model.route, "the session goes on behind the first page")
        XCTAssertNotNil(model.plan)
    }
}
