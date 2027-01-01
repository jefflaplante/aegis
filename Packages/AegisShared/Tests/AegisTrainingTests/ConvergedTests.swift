import AegisCore
import XCTest
@testable import AegisTraining

/// The converged logger: raised weights, the plate fit, alternatives, a
/// typed line, changing the plan and the one-tap finish. Invented figures.
final class ProgressionTests: XCTestCase {
    private func sets(_ weights: [Double], _ reps: [Int], exercise: Exercise = Fixture.squat, unit: WeightUnit = .lb) -> [SetRecord] {
        zip(weights, reps).enumerated().map { index, pair in
            Fixture.set("s\(index)", session: "old", day: 2, exercise: exercise, ord: index + 1, weight: pair.0, unit: unit, reps: pair.1)
        }
    }

    func testAFixedTargetGotOnEverySetRaisesAStep() throws {
        let targets = [SetTarget(kind: .warmup, reps: 5), SetTarget(reps: 5), SetTarget(reps: 5)]
        let raise = try XCTUnwrap(Progression.raise(targets: targets, exercise: Fixture.squat, last: sets([175, 175], [5, 6])))
        XCTAssertEqual(raise.kind, .weight)
        XCTAssertEqual(raise.amount, 5)
        XCTAssertEqual(raise.from, 175)
        XCTAssertEqual(raise.badge, "+5 lb")
        // The press goes up by its own step.
        let press = Progression.raise(targets: targets, exercise: Fixture.press, last: sets([95, 95], [5, 5], exercise: Fixture.press))
        XCTAssertEqual(press?.badge, "+2.5 lb")
    }

    func testAMissedRepRaisesNothing() {
        let targets = [SetTarget(reps: 5), SetTarget(reps: 5)]
        XCTAssertNil(Progression.raise(targets: targets, exercise: Fixture.squat, last: sets([175, 175], [5, 4])))
        XCTAssertNil(Progression.raise(targets: targets, exercise: Fixture.squat, last: []))
    }

    func testADumbbellRangeAddsARepThenAStep() throws {
        let targets = [SetTarget(repsMin: 10, repsMax: 12), SetTarget(repsMin: 10, repsMax: 12)]
        let rep = try XCTUnwrap(Progression.raise(targets: targets, exercise: Fixture.curl, last: sets([30, 30], [10, 10], exercise: Fixture.curl)))
        XCTAssertEqual(rep.kind, .reps)
        XCTAssertEqual(rep.badge, "+1 rep")
        let weight = try XCTUnwrap(Progression.raise(targets: targets, exercise: Fixture.curl, last: sets([30, 30], [12, 12], exercise: Fixture.curl)))
        XCTAssertEqual(weight.kind, .weight)
        XCTAssertEqual(weight.badge, "+2.5 lb")
        // The second set fell short of the first: stay.
        XCTAssertNil(Progression.raise(targets: targets, exercise: Fixture.curl, last: sets([30, 30], [11, 10], exercise: Fixture.curl)))
    }

    func testARangeOnAnythingElseNeedsTheTop() {
        let targets = [SetTarget(repsMin: 10, repsMax: 15), SetTarget(repsMin: 10, repsMax: 15)]
        XCTAssertNil(Progression.raise(targets: targets, exercise: Fixture.pushdown, last: sets([50, 50], [15, 12], exercise: Fixture.pushdown)))
        XCTAssertEqual(
            Progression.raise(targets: targets, exercise: Fixture.pushdown, last: sets([50, 50], [15, 15], exercise: Fixture.pushdown))?.kind, .weight)
    }

    func testARoutineThatNamesItsWeightOrATimedExerciseIsLeftAlone() {
        let fixed = [SetTarget(reps: 5, weightRule: .fixed, weight: 135, unit: .lb)]
        XCTAssertNil(Progression.raise(targets: fixed, exercise: Fixture.squat, last: sets([135], [5])))
        XCTAssertNil(Progression.raise(targets: [SetTarget(reps: 60)], exercise: Fixture.plank, last: sets([10], [60], exercise: Fixture.plank)))
    }

    func testApplyingARaise() {
        var planned = [
            PlanSet(id: "a", kind: .warmup, target: "5", weight: 95, unit: .lb, reps: 5),
            PlanSet(id: "b", kind: .work, target: "5", weight: 175, unit: .lb, reps: 5),
        ]
        Progression.apply(
            Raise(kind: .weight, amount: 5, unit: .lb, from: 175, fromReps: 5), to: &planned, targets: [SetTarget(kind: .warmup, reps: 5), SetTarget(reps: 5)])
        XCTAssertEqual(planned.map(\.weight), [95, 180], "a warm-up is not raised")

        var curls = [PlanSet(id: "c", kind: .work, target: "10-12", weight: 30, unit: .lb, reps: 10)]
        let range = [SetTarget(repsMin: 10, repsMax: 12)]
        Progression.apply(Raise(kind: .reps, amount: 1, unit: .lb, from: 30, fromReps: 10), to: &curls, targets: range)
        XCTAssertEqual(curls[0].reps, 11)
        XCTAssertEqual(curls[0].weight, 30)
        Progression.apply(Raise(kind: .weight, amount: 2.5, unit: .lb, from: 30, fromReps: 12), to: &curls, targets: range)
        XCTAssertEqual(curls[0].weight, 32.5)
        XCTAssertEqual(curls[0].reps, 10, "a step of weight goes back to the bottom of the range")
    }
}

final class PlateFitTests: XCTestCase {
    func testPounds() throws {
        let load = try XCTUnwrap(Plates.load(total: 180, bar: 45, unit: .lb))
        XCTAssertEqual(load.perSide, [45, 10, 10, 2.5])
        XCTAssertEqual(load.sideLine, "45 · 10 · 10 · 2.5 a side")
        XCTAssertEqual(load.counts.map(\.plate), [45, 10, 2.5])
        XCTAssertEqual(load.counts.map(\.count), [1, 2, 1])
        let next = try XCTUnwrap(Plates.load(total: 185, bar: 45, unit: .lb))
        XCTAssertEqual(next.maths, "185 = 45 bar + 2 × 70")
        XCTAssertEqual(next.change(from: load, total: 180), "add 2.5 lb a side vs the last set (180)")
        XCTAssertEqual(load.change(from: next, total: 185), "take off 2.5 lb a side vs the last set (185)")
        XCTAssertEqual(next.change(from: next, total: 185), "same plates as the last set")
        XCTAssertNil(next.inexact(asked: 185))
        XCTAssertEqual(Plates.load(total: 45, bar: 45, unit: .lb)?.sideLine, "the bar alone")
    }

    func testKilograms() {
        XCTAssertEqual(Plates.load(total: 100, bar: 20, unit: .kg)?.perSide, [20, 20])
        XCTAssertEqual(Plates.load(total: 62.5, bar: 20, unit: .kg)?.perSide, [20, 1.25])
        XCTAssertEqual(Plates.load(total: 87.5, bar: 20, unit: .kg)?.perSide, [20, 10, 2.5, 1.25])
        XCTAssertEqual(Plates.bars(.kg).map(\.weight), [20, 15, 7])
        XCTAssertEqual(Plates.bars(.lb).map(\.weight), [45, 35, 15])
    }

    func testAWeightThePlatesCannotMakeIsSaid() throws {
        let pounds = try XCTUnwrap(Plates.load(total: 188, bar: 45, unit: .lb))
        XCTAssertFalse(pounds.isExact)
        XCTAssertEqual(pounds.loaded, 185)
        XCTAssertEqual(pounds.inexact(asked: 188), "The plates can't make 188 lb exactly: this loads 185.")
        let kilos = try XCTUnwrap(Plates.load(total: 61, bar: 20, unit: .kg))
        XCTAssertEqual(kilos.perSide, [20])
        XCTAssertEqual(kilos.inexact(asked: 61), "The plates can't make 61 kg exactly: this loads 60.")
    }
}

final class PlanChangeTests: XCTestCase {
    func testTheWeightEstimate() {
        XCTAssertEqual(PlanChange.estimate(200, from: .barbell, to: .dumbbell, step: 2.5), 80)
        XCTAssertEqual(PlanChange.estimate(200, from: .barbell, to: .machine, step: 5), 170)
        XCTAssertEqual(PlanChange.estimate(80, from: .dumbbell, to: .barbell, step: 5), 200)
        // Rounded to the step.
        XCTAssertEqual(PlanChange.estimate(185, from: .barbell, to: .dumbbell, step: 5), 75)
        XCTAssertNil(PlanChange.estimate(185, from: .barbell, to: .bodyweight, step: 5))
        XCTAssertNil(PlanChange.estimate(0, from: .barbell, to: .dumbbell, step: 5))
    }

    @MainActor
    func testAlternativesAreTheSameMuscleOnOtherEquipment() throws {
        let bench = Exercise(id: "ex-bench", name: "Bench Press", equipment: .barbell, muscles: ["chest"], step: 5, barWeight: 45)
        let dumbbell = Exercise(id: "ex-db-bench", name: "Dumbbell Bench Press", equipment: .dumbbell, muscles: ["chest"], step: 5)
        let machine = Exercise(id: "ex-chest-press", name: "Chest Press", equipment: .machine, muscles: ["chest"], step: 5)
        let incline = Exercise(id: "ex-incline", name: "Incline Bench Press", equipment: .barbell, muscles: ["chest"], step: 5)
        let store = try TrainingStore()
        try store.load(
            exercises: [bench, dumbbell, machine, incline, Fixture.curl], routines: [], schedule: Schedule(rotation: [], rev: 1),
            sessions: [Fixture.session("old", day: 2)],
            sets: [Fixture.set("m1", session: "old", day: 2, exercise: machine, weight: 150, reps: 10)])
        let snapshot = TrainingModel(store: store, surfaces: []).snapshot
        let found = PlanChange.alternatives(for: bench, weight: 185, unit: .lb, in: snapshot)
        XCTAssertLessThanOrEqual(found.count, 3)
        XCTAssertFalse(found.contains { $0.exercise.equipment == .barbell }, "another barbell is not an alternative")
        XCTAssertFalse(found.contains { $0.id == Fixture.curl.id })
        let byID = Dictionary(uniqueKeysWithValues: found.map { ($0.id, $0) })
        XCTAssertEqual(byID[dumbbell.id]?.weightLine, "est. 75 lb")
        // Its own last weight beats an estimate.
        XCTAssertEqual(byID[machine.id]?.weightLine, "last 150 lb")
        XCTAssertEqual(Array(found.prefix(2)).map(\.fromCatalog), [false, false], "the owner's own come first")
        // Another movement for the same muscle has no estimate.
        let fly = Exercise(id: "ex-fly", name: "Cable Fly", equipment: .cable, muscles: ["chest"], step: 5)
        let alone = Alternative(exercise: fly, fromCatalog: false, weight: nil, unit: .lb, estimated: true)
        XCTAssertEqual(alone.weightLine, "pick a weight")
        let flies = PlanChange.alternatives(for: bench, weight: 185, unit: .lb, in: snapshot, excluding: [dumbbell.id, machine.id])
        XCTAssertTrue(flies.allSatisfy { $0.weight == nil || $0.exercise.name.lowercased().contains("press") || !$0.estimated })
    }

    func testATypedLine() {
        XCTAssertEqual(PlanChange.parse("dips 3x10"), [PlanChange.Row(name: "dips", sets: 3, reps: 10)])
        XCTAssertEqual(
            PlanChange.parse("dips 3×10, hammer curls 3 x 12 30; face pull 2*15 @ 40 lb"),
            [
                PlanChange.Row(name: "dips", sets: 3, reps: 10),
                PlanChange.Row(name: "hammer curls", sets: 3, reps: 12, weight: 30),
                PlanChange.Row(name: "face pull", sets: 2, reps: 15, weight: 40),
            ])
        XCTAssertEqual(PlanChange.parse("curls 3x12 27.5").first?.figures, "3×12 · 27.5")
        // Without numbers it is a search.
        XCTAssertEqual(PlanChange.parse("dips"), [])
        XCTAssertEqual(PlanChange.parse("dips 3x10, curls"), [])
        XCTAssertEqual(PlanChange.parse("3x10"), [])
        XCTAssertEqual(PlanChange.parse(""), [])
    }
}

final class WorkoutCommandTests: XCTestCase {
    func testTheWireStaysReadable() throws {
        let plain = try JSONEncoder().encode(WorkoutCommand.logSet)
        XCTAssertEqual(String(data: plain, encoding: .utf8), "\"logSet\"", "an older watch still reads it")
        for command in [WorkoutCommand.logSet, .pause, .resume, .finish, .setLoad(weight: 182.5, reps: 4)] {
            let data = try JSONEncoder().encode(command)
            XCTAssertEqual(try JSONDecoder().decode(WorkoutCommand.self, from: data), command)
        }
    }
}

/// A clock the test moves.
private final class Clock: @unchecked Sendable {
    var now = Fixture.at(9, 18, 0)
    func advance(_ seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }
}

@MainActor
private final class Workout: WorkoutSession {
    var events: [String] = []
    var heartRate: Double? { nil }
    var changed: (() -> Void)?
    var commanded: ((WorkoutCommand) -> Void)?
    func begin(sessionID: String, at: Date) { events.append("begin") }
    func pause(at: Date) { events.append("pause") }
    func resume(at: Date) { events.append("resume") }
    func setLogged(id: String, at: Date) { events.append("set") }
    func end(at: Date) async -> WorkoutMeasurements? {
        events.append("end")
        return nil
    }
    func discard() { events.append("discard") }
    func show(_ status: WorkoutStatus) {}
    func removeSaved(workoutUUID: String) {}
}

@MainActor
final class SessionChangeTests: XCTestCase {
    private let clock = Clock()
    private var workout: Workout!

    private var routine: Routine {
        Routine(id: "r1", name: "Day one", rev: 1, items: [
            RoutineItem(exerciseID: Fixture.squat.id, sets: [SetTarget(kind: .warmup, reps: 5), SetTarget(reps: 5), SetTarget(reps: 5)], restS: 180),
            RoutineItem(exerciseID: Fixture.press.id, sets: [SetTarget(reps: 5), SetTarget(reps: 5)], restS: 120),
            RoutineItem(exerciseID: Fixture.curl.id, sets: [SetTarget(repsMin: 10, repsMax: 12), SetTarget(repsMin: 10, repsMax: 12)], restS: 60),
            RoutineItem(exerciseID: Fixture.pushdown.id, sets: [SetTarget(repsMin: 10, repsMax: 15)], restS: 60),
        ])
    }

    /// Last time every squat rep was got; the press missed one.
    private func model() throws -> TrainingModel {
        let store = try TrainingStore()
        try store.load(
            exercises: [Fixture.squat, Fixture.press, Fixture.curl, Fixture.pushdown],
            routines: [routine], schedule: Schedule(rotation: ["r1"], rev: 1),
            sessions: [Fixture.session("old", routine: "r1", day: 2)],
            sets: [
                Fixture.set("o1", session: "old", day: 2, ord: 1, kind: .warmup, weight: 95, reps: 5),
                Fixture.set("o2", session: "old", day: 2, ord: 2, weight: 175, reps: 5),
                Fixture.set("o3", session: "old", day: 2, ord: 3, weight: 175, reps: 5),
                Fixture.set("o4", session: "old", day: 2, exercise: Fixture.press, ord: 1, weight: 95, reps: 5),
                Fixture.set("o5", session: "old", day: 2, exercise: Fixture.press, ord: 2, weight: 95, reps: 4),
            ])
        workout = Workout()
        let clock = self.clock
        return TrainingModel(store: store, surfaces: [], workout: workout, now: { clock.now })
    }

    func testRaisedWeightsArePrefilledOnly() throws {
        let model = try model()
        model.start(model.nextRoutine)
        let plan = try XCTUnwrap(model.plan)
        XCTAssertEqual(plan.items[0].raised?.badge, "+5 lb")
        XCTAssertEqual(plan.items[0].sets.map(\.weight), [95, 180, 180])
        XCTAssertNil(plan.items[1].raised, "a missed rep is not raised")
        XCTAssertEqual(plan.items[1].sets.map(\.weight), [95, 95])
        XCTAssertEqual(model.snapshot.routine("r1")?.items[0].sets.compactMap(\.weight), [], "the routine is left alone")
    }

    func testSetsWithoutRepsStartFromTheSetBefore() throws {
        let store = try TrainingStore()
        let bare = Routine(id: "r9", name: "Bare", rev: 1, items: [
            // No reps named: only last time to go on.
            RoutineItem(exerciseID: Fixture.squat.id, sets: [SetTarget(kind: .work), SetTarget(kind: .work), SetTarget(kind: .work)]),
            // Never done and no reps named.
            RoutineItem(exerciseID: Fixture.press.id, sets: [SetTarget(kind: .work), SetTarget(kind: .work)]),
        ])
        try store.load(
            exercises: [Fixture.squat, Fixture.press], routines: [bare], schedule: Schedule(rotation: ["r9"], rev: 1),
            sessions: [Fixture.session("old", routine: "r9", day: 2)],
            sets: [Fixture.set("o1", session: "old", day: 2, ord: 1, weight: 175, reps: 6)])
        let clock = self.clock
        let model = TrainingModel(store: store, surfaces: [], now: { clock.now })
        model.start(model.nextRoutine)
        let plan = try XCTUnwrap(model.plan)
        XCTAssertEqual(plan.items[0].sets.map(\.reps), [6, 6, 6])
        XCTAssertEqual(plan.items[0].sets.map(\.weight), [175, 175, 175])
        XCTAssertEqual(plan.items[1].sets.map(\.reps), [10, 10])
        XCTAssertFalse(plan.items.flatMap(\.sets).contains { $0.reps == 0 })

    }

    func testChangingTheWeightCarriesToTheSetsAfter() throws {
        let model = try model()
        model.start(model.nextRoutine)
        model.logSet()  // the warm-up
        model.setWeight(185)
        XCTAssertEqual(model.plan?.items[0].sets.map(\.weight), [95, 185, 185])
        model.setReps(3)
        XCTAssertEqual(model.plan?.items[0].sets.map(\.reps), [5, 3, 5])
        let last = try XCTUnwrap(model.plan?.items[0].sets[2].id)
        model.select(setID: last)
        XCTAssertEqual(model.plan?.current?.set, 2)
        model.logSet()
        XCTAssertEqual(model.plan?.current?.set, 1, "the one passed over is next")
    }

    func testDoNowLaterAndSkip() throws {
        let model = try model()
        model.start(model.nextRoutine)
        let ids = try XCTUnwrap(model.plan).items.map(\.id)

        // The curl now: the squat comes straight after.
        model.doNow(ids[2])
        XCTAssertEqual(model.currentExercise?.id, Fixture.curl.id)
        XCTAssertEqual(model.plan?.upNext.map(\.id), [ids[0], ids[1], ids[3]])

        // Its bench is busy: off to the end, the squat comes up.
        model.later(ids[2])
        XCTAssertEqual(model.currentExercise?.id, Fixture.squat.id)
        XCTAssertEqual(model.plan?.items.last?.id, ids[2])

        // The press is skipped today and shows on the summary.
        model.skip(ids[1])
        XCTAssertEqual(model.plan?.upNext.map(\.id), [ids[3], ids[2]])
        XCTAssertEqual(model.plan?.skippedItems.map(\.id), [ids[1]])

        // Skipping the one in hand brings up the next.
        model.skip(ids[0])
        XCTAssertEqual(model.currentExercise?.id, Fixture.pushdown.id)
        XCTAssertEqual(try model.store.activePlan()?.items.map(\.id), model.plan?.items.map(\.id), "kept across a restart")
    }

    func testUndoingTheLastSet() throws {
        let model = try model()
        model.start(model.nextRoutine)
        model.logSet()
        let logged = try XCTUnwrap(model.lastLogged)
        XCTAssertNotNil(model.plan?.rest)
        model.undoLastSet()
        XCTAssertNil(model.lastLogged)
        XCTAssertNil(model.plan?.rest)
        XCTAssertEqual(model.plan?.loggedCount, 0)
        XCTAssertEqual(model.plan?.current?.set, 0)
        XCTAssertEqual(try model.store.set(id: logged.id)?.deleted, true, "a removal on its way to the server")
    }

    /// The effort tapped after a correction used to write the set back as
    /// it was first logged, and to bring a removed one back.
    func testRatingTheLastSetKeepsItsCorrection() throws {
        let model = try model()
        model.start(model.nextRoutine)
        model.logSet()
        var set = try XCTUnwrap(model.lastLogged)
        set.weight = 47.5
        set.reps = 3
        model.update(set)
        XCTAssertEqual(model.lastLogged?.weight, 47.5, "the toast shows the correction")
        model.rateLast(8)
        var stored = try XCTUnwrap(model.store.set(id: set.id))
        XCTAssertEqual([stored.weight, Double(stored.reps ?? 0), stored.rpe], [47.5, 3, 8])
        XCTAssertEqual(model.lastLogged?.rpe, 8)
        model.rateLast(8)
        stored = try XCTUnwrap(model.store.set(id: set.id))
        XCTAssertNil(stored.rpe, "the lit one clears it")

        model.remove(stored)
        XCTAssertNil(model.lastLogged)
        model.rateLast(9)
        XCTAssertEqual(try model.store.set(id: set.id)?.deleted, true)
    }

    func testTypedExercisesGoInTheirPlace() throws {
        let model = try model()
        model.start(model.nextRoutine)
        let rows = PlanChange.parse("dumbbell curl 3x12 30, lateral raise 2x15")
        XCTAssertEqual(model.addTyped(rows, now: true), 2)
        XCTAssertEqual(model.currentExercise?.id, Fixture.curl.id, "an exercise of the owner's is found by name")
        let plan = try XCTUnwrap(model.plan)
        let current = try XCTUnwrap(plan.current)
        let curls = plan.items[current.item]
        XCTAssertEqual(curls.sets.map(\.reps), [12, 12, 12])
        XCTAssertEqual(curls.sets.map(\.weight), [30, 30, 30])
        let after = plan.items[current.item + 1]
        XCTAssertEqual(model.snapshot.exerciseName(after.exerciseID).lowercased(), "lateral raise")
        XCTAssertEqual(after.sets.count, 2)
        XCTAssertEqual(plan.items[current.item + 2].exerciseID, Fixture.squat.id, "the one in hand comes after them")

        XCTAssertEqual(model.addTyped(PlanChange.parse("dips 3x10"), now: false), 1)
        XCTAssertTrue(model.snapshot.exerciseName(try XCTUnwrap(model.plan?.items.last).exerciseID).lowercased().hasPrefix("dip"))
    }

    func testFinishIsOneTapWithUndo() throws {
        let model = try model()
        model.start(model.nextRoutine)
        let sessionID = try XCTUnwrap(model.plan).sessionID
        let ids = try XCTUnwrap(model.plan).items.map(\.id)
        model.logSet()
        model.logSet()
        model.skip(ids[3])
        clock.advance(1200)
        model.finish()

        XCTAssertNil(model.plan)
        XCTAssertEqual(model.route, .summary(sessionID: sessionID))
        XCTAssertNotNil(model.snapshot.session(sessionID)?.endedAt)
        let done = try XCTUnwrap(model.finished)
        XCTAssertFalse(done.committed)
        XCTAssertFalse(workout.events.contains("end"), "the workout runs on while Undo is there")
        XCTAssertEqual(done.plan.unloggedSets.count, 5, "one squat, two presses, two curls")
        XCTAssertEqual(done.plan.skippedItems.map(\.id), [ids[3]])

        // Undo: the session runs again where it was.
        model.undoFinish()
        XCTAssertNil(model.finished)
        XCTAssertEqual(model.plan?.sessionID, sessionID)
        XCTAssertEqual(model.plan?.loggedCount, 2)
        XCTAssertEqual(model.route, .session)
        XCTAssertNil(model.snapshot.session(sessionID)?.endedAt)

        // Finished again and left: now it is for keeps.
        model.finish()
        model.commitFinish()
        XCTAssertEqual(model.finished?.committed, true)
        model.undoFinish()
        XCTAssertNil(model.plan, "too late to undo")
        let ended = expectation(description: "the workout ends")
        Task {
            while !self.workout.events.contains("end") { await Task.yield() }
            ended.fulfill()
        }
        wait(for: [ended], timeout: 2)
    }

    func testLoggingWhatWasNotLoggedAsPlanned() throws {
        let model = try model()
        model.start(model.nextRoutine)
        let sessionID = try XCTUnwrap(model.plan).sessionID
        model.skip(try XCTUnwrap(model.plan).items[3].id)
        model.logSet()
        model.finish()
        XCTAssertEqual(model.finished?.plan.unloggedSets.count, 6)
        model.logUnloggedAsPlanned()
        XCTAssertEqual(model.finished?.plan.unloggedSets.count, 0)
        XCTAssertEqual(model.snapshot.sets(in: sessionID).count, 7, "the skipped exercise stays off")
    }
}
