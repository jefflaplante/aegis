import XCTest
@testable import AegisTraining

/// A clock the test moves.
private final class TestClock: @unchecked Sendable {
    var now = Fixture.at(9, 18, 0)
    func advance(_ seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }
}

@MainActor
private final class SurfaceSpy: RestSurface {
    var events: [String] = []
    func restStarted(_ timer: RestTimer, exercise: String, next: String?) {
        events.append("start \(Int(timer.total)) \(next ?? "-")")
    }
    func restEnded() { events.append("end") }
}

@MainActor
final class SessionTests: XCTestCase {
    private let clock = TestClock()
    private var surface: SurfaceSpy!

    private var routine: Routine {
        Routine(id: "r1", name: "Day one", rev: 1, items: [
            RoutineItem(
                exerciseID: Fixture.squat.id,
                sets: [SetTarget(kind: .warmup, reps: 5), SetTarget(reps: 5), SetTarget(reps: 5)], restS: 180),
            RoutineItem(exerciseID: Fixture.curl.id, sets: [SetTarget(repsMin: 10, repsMax: 15), SetTarget(repsMin: 10, repsMax: 15)], restS: 60, group: "A"),
            RoutineItem(exerciseID: Fixture.pushdown.id, sets: [SetTarget(repsMin: 10, repsMax: 15), SetTarget(repsMin: 10, repsMax: 15)], restS: 60, group: "A"),
        ])
    }

    /// A store with a programme and one earlier session of squats.
    private func model() throws -> TrainingModel {
        let store = try TrainingStore()
        try store.load(
            exercises: [Fixture.squat, Fixture.press, Fixture.curl, Fixture.pushdown, Fixture.plank],
            routines: [routine, Routine(id: "r2", name: "Day two", rev: 1)],
            schedule: Schedule(rotation: ["r1", "r2"], rev: 1),
            sessions: [Fixture.session("old", routine: "r2", day: 2)],
            sets: [
                Fixture.set("o1", session: "old", day: 2, ord: 1, kind: .warmup, weight: 95, reps: 5),
                Fixture.set("o2", session: "old", day: 2, ord: 2, weight: 187, reps: 5),
                Fixture.set("o3", session: "old", day: 2, ord: 3, weight: 187, reps: 4),
            ])
        surface = SurfaceSpy()
        let clock = self.clock
        return TrainingModel(store: store, surfaces: [surface], now: { clock.now })
    }

    func testStartingPrefillsFromTheRoutineAndLastTime() throws {
        let model = try model()
        XCTAssertEqual(model.nextRoutine?.id, "r1")
        model.start(model.nextRoutine)
        let plan = try XCTUnwrap(model.plan)
        XCTAssertEqual(model.route, .session)
        XCTAssertEqual(plan.items.map { $0.sets.count }, [3, 2, 2])
        XCTAssertEqual(plan.items[0].sets.map(\.weight), [95, 187, 187])
        XCTAssertEqual(plan.items[0].sets.map(\.reps), [5, 5, 5])
        XCTAssertEqual(plan.items[0].sets.map(\.target), ["5", "5", "5"])
        XCTAssertEqual(plan.items[1].sets.map(\.reps), [10, 10], "never done: the bottom of the range")
        XCTAssertEqual(plan.items[1].sets.map(\.target), ["10-15", "10-15"])
        // The session is a record at once, running, and pinned to the routine's revision.
        let session = try XCTUnwrap(model.snapshot.session(plan.sessionID))
        XCTAssertNil(session.endedAt)
        XCTAssertEqual(session.routineRev, 1)
        XCTAssertEqual(session.device, .phone)
        // And the plan is on disk.
        XCTAssertEqual(try model.store.activePlan(), plan)
        // Starting again opens the same session.
        model.start(nil)
        XCTAssertEqual(model.plan?.sessionID, plan.sessionID)
    }

    func testOneTapLogsAndStartsTheRest() throws {
        let model = try model()
        model.start(model.nextRoutine)
        model.logSet()
        var sets = model.snapshot.sets(in: try XCTUnwrap(model.plan).sessionID)
        XCTAssertEqual(sets.count, 1)
        XCTAssertEqual(sets[0].kind, .warmup)
        XCTAssertEqual(sets[0].weight, 95)
        XCTAssertEqual(sets[0].reps, 5)
        XCTAssertEqual(sets[0].ord, 1)
        XCTAssertEqual(sets[0].doneAt, TrainingTime.string(clock.now))
        XCTAssertNil(sets[0].restBeforeS)
        XCTAssertNil(sets[0].hrAvg)
        XCTAssertEqual(model.plan?.rest?.endAt, clock.now.addingTimeInterval(180))
        XCTAssertEqual(surface.events, ["start 180 Back Squat, set 2 of 3: 187 lb x 5"])

        // The next log, 100 s in, cancels that rest and starts another.
        clock.advance(100)
        model.logSet()
        sets = model.snapshot.sets(in: try XCTUnwrap(model.plan).sessionID)
        XCTAssertEqual(sets.map(\.ord), [1, 2])
        XCTAssertEqual(sets[1].restBeforeS, 100)
        XCTAssertEqual(model.plan?.rest?.startedAt, clock.now)
        XCTAssertEqual(model.plan?.rest?.endAt, clock.now.addingTimeInterval(180))
        XCTAssertEqual(surface.events.count, 2)
        XCTAssertEqual(try model.store.outbox().filter { $0.type == .set }.count, 2)
    }

    func testThirtyMoreSecondsAndSkip() throws {
        let model = try model()
        model.start(model.nextRoutine)
        model.logSet()
        clock.advance(20)
        model.addRest()
        XCTAssertEqual(model.plan?.rest?.endAt, clock.now.addingTimeInterval(190))
        XCTAssertEqual(surface.events.last?.hasPrefix("start 210"), true)
        XCTAssertEqual(try model.store.activePlan()?.rest, model.plan?.rest, "the end time is what is stored")
        model.skipRest()
        XCTAssertNil(model.plan?.rest)
        XCTAssertEqual(surface.events.last, "end")
        // With no rest running, neither does anything.
        model.addRest()
        XCTAssertNil(model.plan?.rest)
    }

    func testARestThatRanOutIsCleared() throws {
        let model = try model()
        model.start(model.nextRoutine)
        model.logSet()
        clock.advance(100)
        model.restRanOut()
        XCTAssertNotNil(model.plan?.rest, "not over yet")
        clock.advance(100)
        model.restRanOut()
        XCTAssertNil(model.plan?.rest)
    }

    func testSteppersUseTheExercisesStep() throws {
        let model = try model()
        model.start(model.nextRoutine)
        model.logSet()
        // 187 is off the squat's grid of 5: up goes to 190, and the set
        // after it, which had the same weight, follows.
        model.stepWeight(1)
        XCTAssertEqual(model.plan?.items[0].sets.map(\.weight), [95, 190, 190])
        model.stepWeight(1)
        XCTAssertEqual(model.plan?.items[0].sets[1].weight, 195)
        model.stepWeight(-2)
        XCTAssertEqual(model.plan?.items[0].sets[1].weight, 185)
        model.stepReps(-1)
        model.setRPE(8.5)
        XCTAssertEqual(model.plan?.items[0].sets[1].reps, 4)
        XCTAssertEqual(model.plan?.items[0].sets[2].reps, 5, "reps are the set's own")
        model.logSet()
        let logged = try XCTUnwrap(model.snapshot.sets(in: try XCTUnwrap(model.plan).sessionID).last)
        XCTAssertEqual(logged.weight, 185)
        XCTAssertEqual(logged.reps, 4)
        XCTAssertEqual(logged.rpe, 8.5)
        // The same chip again clears it.
        model.setRPE(9)
        model.setRPE(9)
        XCTAssertNil(model.plan?.items[0].sets[2].rpe)
    }

    func testStepOffTheGridGoingDown() {
        var plan = SessionPlan(sessionID: "s", routineID: nil, routineName: "", startedAt: Fixture.at(2), items: [
            PlanItem(id: "i", exerciseID: "e", skipped: false, sets: [
                PlanSet(id: "a", kind: .work, target: "", weight: 187, unit: .lb, reps: 5),
            ], restS: 60),
        ])
        plan.stepWeight(-1, step: 5)
        XCTAssertEqual(plan.items[0].sets[0].weight, 185)
        plan.stepWeight(-1, step: 5)
        XCTAssertEqual(plan.items[0].sets[0].weight, 180)
        plan.stepWeight(-100, step: 5)
        XCTAssertEqual(plan.items[0].sets[0].weight, 0, "never below nothing")
    }

    func testASupersetAlternatesAndRestsAfterTheRound() throws {
        let model = try model()
        model.start(model.nextRoutine)
        let plan = try XCTUnwrap(model.plan)
        model.jump(to: plan.items[1].id)
        XCTAssertEqual(model.currentExercise?.id, Fixture.curl.id)
        model.logSet()
        XCTAssertEqual(model.currentExercise?.id, Fixture.pushdown.id)
        XCTAssertNil(model.plan?.rest, "no rest between the two halves")
        model.logSet()
        XCTAssertEqual(model.currentExercise?.id, Fixture.curl.id)
        XCTAssertEqual(model.plan?.rest?.total, 60)
        model.logSet()
        model.logSet()
        // The superset is done: back to what was left.
        XCTAssertEqual(model.currentExercise?.id, Fixture.squat.id)
        XCTAssertEqual(model.plan?.loggedCount, 4)
        XCTAssertEqual(model.plan?.upNext.count, 0)
    }

    func testJumpSkipAndUpNext() throws {
        let model = try model()
        model.start(model.nextRoutine)
        let items = try XCTUnwrap(model.plan).items
        XCTAssertEqual(model.plan?.upNext.map(\.exerciseID), [Fixture.curl.id, Fixture.pushdown.id])
        model.skip(items[0].id)
        XCTAssertEqual(model.currentExercise?.id, Fixture.curl.id)
        XCTAssertEqual(model.plan?.plannedCount, 4, "a skipped exercise is not owed")
        // Jumping back to it brings it back.
        model.jump(to: items[0].id)
        XCTAssertEqual(model.currentExercise?.id, Fixture.squat.id)
        XCTAssertEqual(model.plan?.plannedCount, 7)
    }

    func testSwapForTodayLeavesTheRoutineAlone() throws {
        let model = try model()
        model.start(model.nextRoutine)
        let item = try XCTUnwrap(model.plan).items[0]
        model.logSet()
        model.swap(item.id, to: Fixture.press)
        let plan = try XCTUnwrap(model.plan)
        // The warm-up done on the squat stays a squat set; the two left are presses.
        XCTAssertEqual(plan.items.map(\.exerciseID).prefix(2), [Fixture.squat.id, Fixture.press.id])
        XCTAssertEqual(plan.items[0].sets.count, 1)
        XCTAssertEqual(plan.items[1].sets.count, 2)
        XCTAssertEqual(plan.items[1].swappedFrom, Fixture.squat.id)
        XCTAssertEqual(plan.items[1].sets.map(\.target), ["5", "5"])
        XCTAssertEqual(model.currentExercise?.id, Fixture.press.id)
        model.logSet()
        XCTAssertEqual(model.snapshot.sets(in: plan.sessionID).map(\.exerciseID), [Fixture.squat.id, Fixture.press.id])
        XCTAssertEqual(model.snapshot.routine("r1")?.items.first?.exerciseID, Fixture.squat.id)
        XCTAssertEqual(model.snapshot.routine("r1")?.rev, 1)
    }

    func testAddSetAndAddExercise() throws {
        let model = try model()
        model.start(model.nextRoutine)
        let item = try XCTUnwrap(model.plan).items[0]
        model.addSet(to: item.id)
        XCTAssertEqual(model.plan?.items[0].sets.count, 4)
        XCTAssertEqual(model.plan?.items[0].sets.last?.weight, 187)
        XCTAssertEqual(model.plan?.items[0].sets.last?.target, "")
        model.addExercise(Fixture.press)
        XCTAssertEqual(model.plan?.items.map(\.exerciseID)[1], Fixture.press.id, "after the exercise in hand")
        XCTAssertEqual(model.plan?.items[1].sets.count, 3)

        // An open session starts empty and takes exercises as they come.
        model.finish()
        model.start(nil)
        XCTAssertEqual(model.plan?.items.count, 0)
        XCTAssertNil(model.plan?.current)
        model.addExercise(Fixture.plank)
        XCTAssertEqual(model.currentExercise?.id, Fixture.plank.id)
        model.stepReps(1)
        model.logSet()
        let set = try XCTUnwrap(model.snapshot.sets(in: try XCTUnwrap(model.plan).sessionID).first)
        XCTAssertNil(set.reps)
        XCTAssertEqual(set.seconds, 35, "a timed set moves five seconds at a time")
    }

    func testEditingAndRemovingASetInTheRunningSession() throws {
        let model = try model()
        model.start(model.nextRoutine)
        model.logSet()
        model.logSet()
        let sessionID = try XCTUnwrap(model.plan).sessionID
        var second = model.snapshot.sets(in: sessionID)[1]
        second.weight = 200
        second.reps = 3
        model.update(second)
        XCTAssertEqual(model.plan?.items[0].sets[1].weight, 200)
        XCTAssertEqual(model.snapshot.sets(in: sessionID)[1].reps, 3)

        model.remove(second)
        XCTAssertEqual(model.snapshot.sets(in: sessionID).count, 1)
        XCTAssertEqual(model.plan?.items[0].sets.count, 2)
        XCTAssertEqual(try model.store.set(id: second.id)?.deleted, true)
        XCTAssertEqual(model.plan?.loggedCount, 1)
    }

    func testEditingASetInAnOldSession() throws {
        let model = try model()
        var old = try XCTUnwrap(model.snapshot.sets(in: "old").last)
        old.reps = 6
        model.update(old)
        XCTAssertEqual(model.snapshot.sets(in: "old").last?.reps, 6)
        model.remove(old)
        XCTAssertEqual(model.snapshot.sets(in: "old").map(\.id), ["o1", "o2"])
        XCTAssertEqual(try model.store.outbox().map(\.recordID), ["o3"])
    }

    func testFinishEndsTheSessionAndMovesTheRotation() throws {
        let model = try model()
        model.start(model.nextRoutine)
        let sessionID = try XCTUnwrap(model.plan).sessionID
        model.logSet()
        clock.advance(1500)
        model.finish()
        XCTAssertNil(model.plan)
        XCTAssertNil(try model.store.activePlan())
        XCTAssertEqual(model.route, .summary(sessionID: sessionID))
        XCTAssertEqual(model.snapshot.session(sessionID)?.endedAt, TrainingTime.string(clock.now))
        XCTAssertEqual(model.nextRoutine?.id, "r2")
        XCTAssertEqual(surface.events.last, "end")
        model.setNote("Felt strong", sessionID: sessionID)
        XCTAssertEqual(model.snapshot.session(sessionID)?.note, "Felt strong")
    }

    func testFinishingWithNothingLoggedKeepsNothing() throws {
        let model = try model()
        model.start(model.nextRoutine)
        let sessionID = try XCTUnwrap(model.plan).sessionID
        model.finish()
        XCTAssertNil(model.plan)
        XCTAssertNil(model.snapshot.session(sessionID))
        XCTAssertEqual(try model.store.outbox(), [])
        XCTAssertEqual(model.path, [])
        XCTAssertEqual(model.nextRoutine?.id, "r1")
    }

    func testASessionIsPickedUpAgainAfterARestart() throws {
        let model = try model()
        model.start(model.nextRoutine)
        model.logSet()
        let plan = try XCTUnwrap(model.plan)
        // The app goes away and comes back two minutes into a three minute rest.
        clock.advance(120)
        let clock = self.clock
        let again = TrainingModel(store: model.store, now: { clock.now })
        XCTAssertEqual(again.plan, plan)
        XCTAssertEqual(again.plan?.rest?.remainingSeconds(now: clock.now), 60)
        // And again after it has run out: the rest is gone, the session is not.
        clock.advance(120)
        let later = TrainingModel(store: model.store, now: { clock.now })
        XCTAssertNil(later.plan?.rest)
        XCTAssertEqual(later.plan?.loggedCount, 1)
    }

    func testProgrammeEdits() throws {
        let model = try model()
        var changed = try XCTUnwrap(model.snapshot.routine("r1"))
        changed.items.removeLast()
        model.save(changed)
        XCTAssertEqual(model.snapshot.routine("r1")?.rev, 2)
        XCTAssertEqual(try model.store.routineRevs(id: "r1").first?.items.count, 3)

        model.save(Routine(id: "r3", name: "Day three"))
        XCTAssertEqual(model.snapshot.schedule.rotation, ["r1", "r2", "r3"], "a new routine joins the rotation")
        model.moveInRotation("r3", by: -1)
        XCTAssertEqual(model.snapshot.schedule.rotation, ["r1", "r3", "r2"])
        model.moveInRotation("r1", by: -1)
        XCTAssertEqual(model.snapshot.schedule.rotation, ["r1", "r3", "r2"], "already first")
        model.setInRotation("r3", false)
        XCTAssertEqual(model.snapshot.schedule.rotation, ["r1", "r2"])

        model.save(Exercise(id: "ex-new", name: "Face Pull", equipment: .cable))
        XCTAssertNotNil(model.snapshot.exercise("ex-new"))
        model.save(TrainingSettings(units: .kg, defaultRestS: 90))
        XCTAssertEqual(model.settings, TrainingSettings(units: .kg, defaultRestS: 90))
    }
}
