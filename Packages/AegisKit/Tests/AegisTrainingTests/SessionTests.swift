import AegisCore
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
private final class WorkoutSpy: WorkoutSession {
    var events: [String] = []
    var heart: Double?
    var heartRate: Double? { heart }
    var changed: (() -> Void)?
    var commanded: ((WorkoutCommand) -> Void)?
    func begin(sessionID: String, at: Date) { events.append("begin \(sessionID)") }
    func pause(at: Date) { events.append("pause") }
    func resume(at: Date) { events.append("resume") }
    func setLogged(id: String, at: Date) { events.append("set") }
    func end(at: Date) async -> WorkoutMeasurements? { nil }
    func discard() { events.append("discard") }
    var shown: [WorkoutStatus] = []
    func show(_ status: WorkoutStatus) { shown.append(status) }
    var removed: [String] = []
    func removeSaved(workoutUUID: String) { removed.append(workoutUUID) }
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

    func testPausingStopsTheClockAndTheRest() throws {
        let model = try model()
        model.start(model.nextRoutine)
        clock.advance(60)
        model.logSet()
        clock.advance(30)
        model.pause()
        var plan = try XCTUnwrap(model.plan)
        XCTAssertTrue(plan.isPaused)
        XCTAssertEqual(plan.elapsed(now: clock.now), 90)
        XCTAssertEqual(surface.events.last, "end", "the rest leaves the Lock Screen")
        XCTAssertEqual(try model.store.activePlan(), plan, "a pause outlasts a restart")

        // Ten minutes of pause: neither clock moves, the rest is not over.
        clock.advance(600)
        XCTAssertEqual(model.plan?.elapsed(now: clock.now), 90)
        model.restRanOut()
        XCTAssertNotNil(model.plan?.rest)

        model.resume()
        plan = try XCTUnwrap(model.plan)
        XCTAssertFalse(plan.isPaused)
        XCTAssertEqual(plan.elapsed(now: clock.now), 90)
        XCTAssertEqual(plan.clockStart, plan.startedAt.addingTimeInterval(600))
        XCTAssertEqual(plan.rest?.remaining(now: clock.now), 150, "the rest picks up with what it had left")
        XCTAssertEqual(surface.events.last?.hasPrefix("start 180"), true)

        // The pause is not counted as rest before the next set.
        clock.advance(10)
        model.logSet()
        let sets = model.snapshot.sets(in: plan.sessionID)
        XCTAssertEqual(sets.last?.restBeforeS, 40)
        XCTAssertEqual(model.plan?.elapsed(now: clock.now), 100)
    }

    func testLoggingASetWhilePausedCarriesOn() throws {
        let model = try model()
        model.start(model.nextRoutine)
        model.pause()
        model.pause()
        clock.advance(120)
        model.logSet()
        XCTAssertEqual(model.plan?.isPaused, false)
        XCTAssertEqual(model.plan?.pausedS, 120)
        XCTAssertEqual(model.plan?.rest?.endAt, clock.now.addingTimeInterval(180))
        XCTAssertEqual(model.snapshot.sets(in: try XCTUnwrap(model.plan).sessionID).count, 1)
    }

    func testReorderingUpNext() throws {
        let model = try model()
        model.start(model.nextRoutine)
        model.addExercise(Fixture.press)
        let id = { (exercise: Exercise) in try XCTUnwrap(model.plan?.items.first { $0.exerciseID == exercise.id }).id }
        XCTAssertEqual(model.plan?.upNext.map(\.exerciseID), [Fixture.press.id, Fixture.curl.id, Fixture.pushdown.id])

        model.reorder(upNext: [try id(Fixture.pushdown), try id(Fixture.press), try id(Fixture.curl)])
        XCTAssertEqual(model.currentExercise?.id, Fixture.squat.id, "the exercise in hand stays")
        XCTAssertEqual(model.plan?.upNext.map(\.exerciseID), [Fixture.pushdown.id, Fixture.press.id, Fixture.curl.id])
        XCTAssertEqual(try model.store.activePlan()?.items.map(\.exerciseID), model.plan?.items.map(\.exerciseID))

        // Done exercises move out of the way; the order to come is kept.
        model.jump(to: try id(Fixture.press))
        model.logSet()
        model.logSet()
        model.logSet()
        XCTAssertEqual(model.currentExercise?.id, Fixture.curl.id)
        let upNext = try XCTUnwrap(model.plan?.upNext.map(\.id))
        model.reorder(upNext: upNext.reversed())
        XCTAssertEqual(model.currentExercise?.id, Fixture.curl.id)
        XCTAssertEqual(model.plan?.upNext.map(\.id), upNext.reversed())
        XCTAssertEqual(model.plan?.items.first?.exerciseID, Fixture.press.id)

        // An id that is not to come is ignored; one left out keeps its turn after.
        model.reorder(upNext: ["nope", upNext[1]])
        XCTAssertEqual(model.plan?.upNext.map(\.id), [upNext[1], upNext[0]])
    }

    func testMovingAnIDInAList() {
        XCTAssertEqual(SessionView.moving("c", to: 0, in: ["a", "b", "c"]), ["c", "a", "b"])
        XCTAssertEqual(SessionView.moving("a", to: 2, in: ["a", "b", "c"]), ["b", "c", "a"])
        XCTAssertEqual(SessionView.moving("a", to: 9, in: ["a", "b"]), ["b", "a"])
        XCTAssertEqual(SessionView.moving("z", to: 0, in: ["a", "b"]), ["a", "b"])
    }

    func testHeartRateOverTheSessionAndEachSet() {
        let start = clock.now
        let beat = { (seconds: TimeInterval, bpm: Double) in (at: start.addingTimeInterval(seconds), bpm: bpm) }
        let measured = WorkoutMeasurements.heart(
            [beat(-30, 70), beat(10, 100), beat(50, 120), beat(70, 140), beat(100, 110), beat(400, 90)],
            start: start, end: start.addingTimeInterval(300),
            sets: [(id: "b", at: start.addingTimeInterval(110)), (id: "a", at: start.addingTimeInterval(60)), (id: "c", at: start.addingTimeInterval(200))])
        XCTAssertEqual(measured.hrAvg, 118, "only beats inside the session")
        XCTAssertEqual(measured.hrMin, 100)
        XCTAssertEqual(measured.hrMax, 140)
        XCTAssertEqual(measured.sets["a"], .init(avg: 110, peak: 120))
        XCTAssertEqual(measured.sets["b"], .init(avg: 125, peak: 140), "from the set before it")
        XCTAssertNil(measured.sets["c"], "no beat in its window")
    }

    func testTheWorkoutFollowsTheSession() throws {
        let store = try TrainingStore()
        try store.load(
            exercises: [Fixture.squat], routines: [Routine(id: "r1", name: "Day one", rev: 1, items: [
                RoutineItem(exerciseID: Fixture.squat.id, sets: [SetTarget(reps: 5), SetTarget(reps: 5)], restS: 60),
            ])],
            schedule: Schedule(rotation: ["r1"], rev: 1), sessions: [], sets: [])
        let spy = WorkoutSpy()
        let clock = self.clock
        let model = TrainingModel(store: store, workout: spy, now: { clock.now })
        model.start(model.nextRoutine)
        let id = try XCTUnwrap(model.plan?.sessionID)
        model.pause()
        model.logSet()
        model.pause()
        model.resume()
        XCTAssertEqual(spy.events, ["begin \(id)", "pause", "resume", "set", "pause", "resume"])
        spy.heart = 131
        spy.changed?()
        XCTAssertEqual(model.heartRate, 131)

        // Opened again with the session running: its workout picks up.
        let again = WorkoutSpy()
        _ = TrainingModel(store: store, workout: again, now: { clock.now })
        XCTAssertEqual(again.events, ["begin \(id)"])
        XCTAssertEqual(again.shown.count, 1)
    }

    func testTheWatchIsShownTheSetInHandAndTheRest() throws {
        let store = try TrainingStore()
        try store.load(
            exercises: [Fixture.squat], routines: [Routine(id: "r1", name: "Day one", rev: 1, items: [
                RoutineItem(exerciseID: Fixture.squat.id, sets: [SetTarget(reps: 5), SetTarget(reps: 5)], restS: 60),
            ])],
            schedule: Schedule(rotation: ["r1"], rev: 1), sessions: [], sets: [])
        let spy = WorkoutSpy()
        let clock = self.clock
        let model = TrainingModel(store: store, workout: spy, now: { clock.now })
        model.start(model.nextRoutine)
        let first = try XCTUnwrap(spy.shown.last)
        XCTAssertEqual(first.routine, "Day one")
        XCTAssertEqual(first.exercise, Fixture.squat.name)
        XCTAssertEqual([first.set, first.sets, first.logged, first.planned], [1, 2, 0, 2])
        XCTAssertNil(first.restEnds)
        XCTAssertFalse(first.isPaused)

        model.logSet()
        let resting = try XCTUnwrap(spy.shown.last)
        XCTAssertEqual(resting.set, 2)
        XCTAssertEqual(resting.logged, 1)
        XCTAssertEqual(resting.restEnds, clock.now.addingTimeInterval(60))

        clock.advance(30)
        model.pause()
        XCTAssertEqual(try XCTUnwrap(spy.shown.last).pausedElapsed, 30)

        model.resume()
        model.logSet()
        let done = try XCTUnwrap(spy.shown.last)
        XCTAssertNil(done.exercise)
        XCTAssertEqual(done.logged, 2)
    }

    func testAbandonThrowsAwayASessionWithSets() throws {
        let store = try TrainingStore()
        try store.load(
            exercises: [Fixture.squat], routines: [Routine(id: "r1", name: "Day one", rev: 1, items: [
                RoutineItem(exerciseID: Fixture.squat.id, sets: [SetTarget(reps: 5), SetTarget(reps: 5)], restS: 60),
            ])],
            schedule: Schedule(rotation: ["r1"], rev: 1), sessions: [], sets: [])
        let spy = WorkoutSpy()
        let clock = self.clock
        let model = TrainingModel(store: store, workout: spy, now: { clock.now })
        model.start(model.nextRoutine)
        let id = try XCTUnwrap(model.plan?.sessionID)
        model.logSet()
        model.abandon()
        XCTAssertNil(model.plan)
        XCTAssertNil(try store.session(id: id))
        XCTAssertNil(try store.activePlan())
        XCTAssertEqual(spy.events.last, "discard")
    }

    func testRemovingASessionRemovesItsHealthWorkout() throws {
        let store = try TrainingStore()
        try store.load(
            exercises: [Fixture.squat], routines: [], schedule: Schedule(rotation: [], rev: 1),
            sessions: [SessionRecord(id: "s1", startedAt: "2026-12-01T09:00:00Z", endedAt: "2026-12-01T10:00:00Z", hkWorkoutUUID: "W-1")],
            sets: [])
        let spy = WorkoutSpy()
        let model = TrainingModel(store: store, workout: spy, now: { Date() })
        model.removeSession("s1")
        XCTAssertEqual(spy.removed, ["W-1"])
    }

    func testTheWatchCanLogPauseAndResume() throws {
        let store = try TrainingStore()
        try store.load(
            exercises: [Fixture.squat], routines: [Routine(id: "r1", name: "Day one", rev: 1, items: [
                RoutineItem(exerciseID: Fixture.squat.id, sets: [SetTarget(reps: 5), SetTarget(reps: 5)], restS: 60),
            ])],
            schedule: Schedule(rotation: ["r1"], rev: 1), sessions: [], sets: [])
        let spy = WorkoutSpy()
        let clock = self.clock
        let model = TrainingModel(store: store, workout: spy, now: { clock.now })
        spy.commanded?(.logSet)
        XCTAssertNil(model.plan, "nothing to log before a session starts")

        model.start(model.nextRoutine)
        spy.commanded?(.logSet)
        XCTAssertEqual(model.plan?.loggedCount, 1)
        spy.commanded?(.pause)
        XCTAssertEqual(model.plan?.isPaused, true)
        spy.commanded?(.resume)
        XCTAssertEqual(model.plan?.isPaused, false)
        spy.commanded?(.logSet)
        spy.commanded?(.logSet)
        XCTAssertEqual(model.plan?.loggedCount, 2, "every set done: a press does nothing")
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

    // MARK: Fixed days

    /// The schedule record as the next sync would send it.
    private func sent(_ type: String, _ model: TrainingModel) throws -> [[String: Any]] {
        let batch = try model.store.syncBatch(device: "phone", limit: 50)
        let request = try XCTUnwrap(JSONSerialization.jsonObject(with: batch.body) as? [String: Any])
        let records = try XCTUnwrap(request["records"] as? [[String: Any]])
        return records.filter { $0["type"] as? String == type }
    }

    func testFixingADayIsStoredAndQueuedInTheScheduleRecord() throws {
        let model = try model()
        model.setPin("sat", routineID: "r2")
        XCTAssertEqual(model.snapshot.schedule.pins, ["sat": "r2"])
        XCTAssertEqual(model.snapshot.schedule.rotation, ["r1", "r2"], "the rotation is left as it was")
        XCTAssertEqual(try model.store.outbox().map { "\($0.type.rawValue):\($0.recordID)" }, ["schedule:schedule"])

        // The record in the shape the server takes: its id, the revision
        // it was changed on, the rotation, and pins keyed by weekday.
        let record = try XCTUnwrap(sent("schedule", model).first)
        XCTAssertEqual(record["id"] as? String, "schedule")
        XCTAssertEqual(record["base_rev"] as? Int, 0)
        XCTAssertEqual(record["rotation"] as? [String], ["r1", "r2"])
        XCTAssertEqual(record["pins"] as? [String: String], ["sat": "r2"])
        XCTAssertEqual(Set(record.keys), ["type", "id", "base_rev", "rotation", "pins", "rev"], "the server refuses a field it does not know")
    }

    func testAFixedDayCanBeChangedAndCleared() throws {
        let model = try model()
        model.setPin("sat", routineID: "r2")
        model.setPin("mon", routineID: "r1")
        model.setPin("sat", routineID: "r1")
        XCTAssertEqual(model.snapshot.schedule.pins, ["sat": "r1", "mon": "r1"])
        XCTAssertEqual(try model.store.outbox().count, 1, "one schedule record, sent as it stands")
        XCTAssertEqual(try sent("schedule", model).first?["pins"] as? [String: String], ["sat": "r1", "mon": "r1"])

        // Cleared: the day has no key at all. The server refuses a pin
        // that names no routine.
        model.setPin("sat", routineID: nil)
        model.setPin("mon", routineID: "")
        XCTAssertEqual(model.snapshot.schedule.pins, [:])
        let pins = try XCTUnwrap(try sent("schedule", model).first?["pins"] as? [String: Any])
        XCTAssertTrue(pins.isEmpty, "an empty object, not left out")
    }

    func testAFixedDayThatChangesNothingIsNotQueued() throws {
        let model = try model()
        model.setPin("sat", routineID: nil)
        model.setPin("someday", routineID: "r1")
        // A routine that is not here: the server would refuse the whole
        // schedule, the rotation with it.
        model.setPin("sat", routineID: "r-gone")
        XCTAssertEqual(model.snapshot.schedule.pins, [:])
        XCTAssertEqual(try model.store.outbox(), [])
        model.setPin("sat", routineID: "r2")
        let rev = model.snapshot.schedule.rev
        model.setPin("sat", routineID: "r2")
        XCTAssertEqual(model.snapshot.schedule.rev, rev)
    }

    func testTodaysFixedRoutineIsTheNextOne() throws {
        let model = try model()
        XCTAssertEqual(model.next?.why, .rotation)
        XCTAssertEqual(model.nextRoutine?.id, "r1")
        // Whatever weekday the test's clock falls on where it runs.
        let today = Schedule.weekday(of: clock.now)
        model.setPin(today, routineID: "r2")
        XCTAssertEqual(model.next, Programme.Next(routine: try XCTUnwrap(model.snapshot.routine("r2")), why: .pin))
        // Archived, it is passed over: the rotation decides again.
        var routine = try XCTUnwrap(model.snapshot.routine("r2"))
        routine.archived = true
        model.save(routine)
        XCTAssertEqual(model.snapshot.schedule.pins, [today: "r2"], "the pin is kept for when the routine is restored")
        XCTAssertEqual(model.next?.why, .rotation)
        XCTAssertEqual(model.nextRoutine?.id, "r1")
        model.setPin(today, routineID: nil)
        XCTAssertEqual(model.nextRoutine?.id, "r1")
    }

    // MARK: A finished session's times and routine

    func testChangingAFinishedSessionsTimesIsStoredAndQueued() throws {
        let model = try model()
        let before = try XCTUnwrap(model.snapshot.session("old"))
        let sets = model.snapshot.sets(in: "old")
        // It began at 18:00 and ended at 19:00 on the 2nd; it really ran
        // from 17:30 to 18:40.
        XCTAssertNil(model.editSession("old", started: Fixture.at(2, 17, 30), ended: Fixture.at(2, 18, 40), routineID: "r2"))
        let after = try XCTUnwrap(model.snapshot.session("old"))
        XCTAssertEqual(after.started, Fixture.at(2, 17, 30))
        XCTAssertEqual(after.ended, Fixture.at(2, 18, 40))
        XCTAssertEqual(after.routineID, "r2")
        XCTAssertEqual(after.routineRev, before.routineRev)
        XCTAssertEqual(
            Set(try model.store.outbox().map { "\($0.type.rawValue):\($0.recordID)" }),
            Set(["session:old"] + sets.map { "set:\($0.id)" }))
        XCTAssertEqual(
            model.snapshot.sets(in: "old").map(\.done), sets.map { $0.done?.addingTimeInterval(-1800) },
            "the sets start half an hour earlier too")

        // The whole record under its own id, as the server takes it.
        let record = try XCTUnwrap(sent("session", model).first)
        XCTAssertEqual(record["id"] as? String, "old")
        XCTAssertEqual((record["started_at"] as? String).flatMap(TrainingTime.date), Fixture.at(2, 17, 30))
        XCTAssertEqual((record["ended_at"] as? String).flatMap(TrainingTime.date), Fixture.at(2, 18, 40))
        XCTAssertEqual(record["routine_id"] as? String, "r2")
        XCTAssertEqual(record["deleted"] as? Bool, false)
    }

    func testATimeThatDidNotMoveKeepsItsText() throws {
        let model = try model()
        let before = try XCTUnwrap(model.snapshot.session("old"))
        XCTAssertNil(model.editSession("old", started: before.started, ended: Fixture.at(2, 19, 30), routineID: "r2"))
        let after = try XCTUnwrap(model.snapshot.session("old"))
        XCTAssertEqual(after.startedAt, before.startedAt)
        XCTAssertEqual(after.ended, Fixture.at(2, 19, 30))
        // Saved again with nothing changed: nothing more is queued.
        let queued = try model.store.outbox()
        XCTAssertNil(model.editSession("old", started: after.started, ended: Fixture.at(2, 19, 30), routineID: "r2"))
        XCTAssertEqual(try model.store.outbox(), queued)
    }

    func testChangingAFinishedSessionsRoutineMovesTheRotation() throws {
        let model = try model()
        let old = try XCTUnwrap(model.snapshot.session("old"))
        let started = old.started
        let ended = try XCTUnwrap(old.ended)
        XCTAssertEqual(model.nextRoutine?.id, "r1", "after Day two")
        // It was Day one that was done.
        XCTAssertNil(model.editSession("old", started: started, ended: ended, routineID: "r1"))
        XCTAssertEqual(model.snapshot.session("old")?.routineID, "r1")
        XCTAssertEqual(model.snapshot.session("old")?.routineRev, 1)
        XCTAssertEqual(model.nextRoutine?.id, "r2")

        // No routine: the session names none, and the record carries none
        // (the server reads a missing routine_id as no routine).
        XCTAssertNil(model.editSession("old", started: started, ended: ended, routineID: nil))
        XCTAssertNil(model.snapshot.session("old")?.routineID)
        XCTAssertNil(model.snapshot.session("old")?.routineRev)
        let record = try XCTUnwrap(sent("session", model).first)
        XCTAssertNil(record["routine_id"])
        XCTAssertNil(record["routine_rev"])
        XCTAssertEqual(model.nextRoutine?.id, "r1", "nothing says where the rotation stands")
    }

    func testASessionEditThatMakesNoSenseIsNotSaved() throws {
        let model = try model()
        let before = try XCTUnwrap(model.snapshot.session("old"))
        // The clock stands at 18:00 on the 9th.
        XCTAssertEqual(
            model.editSession("old", started: Fixture.at(2, 19), ended: Fixture.at(2, 18), routineID: "r2"), "The end is not after the start.")
        XCTAssertEqual(
            model.editSession("old", started: Fixture.at(9, 17), ended: Fixture.at(9, 19), routineID: "r2"), "The end is in the future.")
        XCTAssertEqual(
            model.editSession("old", started: before.started, ended: Fixture.at(2, 19), routineID: "r-gone"), "That routine is no longer here.")
        XCTAssertNotNil(model.editSession("nothing", started: Fixture.at(2, 17), ended: Fixture.at(2, 18), routineID: nil))
        XCTAssertEqual(model.snapshot.session("old"), before)
        XCTAssertEqual(try model.store.outbox(), [])
    }

    func testTheRunningSessionsTimesAreNotChangedFromHistory() throws {
        let model = try model()
        model.start(model.nextRoutine)
        let running = try XCTUnwrap(model.plan).sessionID
        let before = try XCTUnwrap(model.snapshot.session(running))
        XCTAssertNotNil(model.editSession(running, started: Fixture.at(9, 16), ended: Fixture.at(9, 17), routineID: nil))
        XCTAssertEqual(model.snapshot.session(running), before)
    }

    func testASessionMovedToAnotherTimeTakesItsSetsAlong() throws {
        let model = try model()
        let before = try XCTUnwrap(model.snapshot.session("old"))
        let sets = model.snapshot.sets(in: "old")
        XCTAssertFalse(sets.isEmpty)
        let shift: TimeInterval = -26 * 3600
        XCTAssertNil(model.editSession(
            "old", started: before.started.addingTimeInterval(shift),
            ended: try XCTUnwrap(before.ended).addingTimeInterval(shift), routineID: before.routineID))
        for set in sets {
            let was = try XCTUnwrap(set.done)
            XCTAssertEqual(model.snapshot.sets(in: "old").first { $0.id == set.id }?.done, was.addingTimeInterval(shift))
        }
        // Every set is sent again, with the session.
        XCTAssertEqual(Set(try model.store.outbox().map(\.recordID)), Set(["old"] + sets.map(\.id)))
    }

    func testOnlyAnEndOrARoutineChangedLeavesTheSetsAlone() throws {
        let model = try model()
        let before = try XCTUnwrap(model.snapshot.session("old"))
        let sets = model.snapshot.sets(in: "old")
        XCTAssertNil(model.editSession(
            "old", started: before.started, ended: try XCTUnwrap(before.ended).addingTimeInterval(600), routineID: before.routineID))
        XCTAssertEqual(model.snapshot.sets(in: "old").map(\.doneAt), sets.map(\.doneAt))
        XCTAssertEqual(try model.store.outbox().map(\.recordID), ["old"])
    }
}
