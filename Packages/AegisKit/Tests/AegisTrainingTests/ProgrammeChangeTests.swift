import XCTest
@testable import AegisTraining

/// What the screens say about the programme and the history beyond the
/// records themselves: how long a routine takes, what changed in one and
/// the way back, the figures over History, where a session is saved, and
/// a set added to a session that is over. Every figure is invented.
@MainActor
final class ProgrammeChangeTests: XCTestCase {
    private func item(_ exercise: Exercise, sets: Int = 3, reps: Int = 5, rest: Int? = nil, group: String? = nil) -> RoutineItem {
        RoutineItem(exerciseID: exercise.id, sets: [SetTarget](repeating: SetTarget(reps: reps), count: sets), restS: rest, group: group)
    }

    private var exercises: [Exercise] { [Fixture.squat, Fixture.press, Fixture.curl, Fixture.pushdown, Fixture.plank] }

    // MARK: How long a routine takes

    func testTheEstimateCountsSetsAndRestsButNotTheLastRest() {
        let snapshot = TrainingSnapshot(exercises: exercises, settings: TrainingSettings(defaultRestS: 120))
        // Three sets of 45 s with 180 s after each, then two with the
        // default 120 s; nothing after the very last set.
        let routine = Routine(name: "Day", items: [item(Fixture.squat, rest: 180), item(Fixture.press, sets: 2)])
        XCTAssertEqual(Programme.estimatedSeconds(routine, in: snapshot), 3 * (45 + 180) + 2 * (45 + 120) - 120)
        XCTAssertEqual(Programme.estimatedSeconds(Routine(name: "Empty"), in: snapshot), 0)
    }

    func testASupersetRestsOnceARoundAndATimedSetTakesItsSeconds() {
        let snapshot = TrainingSnapshot(exercises: exercises)
        let pair = Routine(name: "Arms", items: [
            item(Fixture.curl, sets: 2, rest: 60, group: "A"), item(Fixture.pushdown, sets: 2, rest: 60, group: "A"),
        ])
        // The curl goes straight into the pushdown; the rest follows it.
        XCTAssertEqual(Programme.estimatedSeconds(pair, in: snapshot), 2 * 45 + 2 * (45 + 60) - 60)
        let plank = Routine(name: "Core", items: [item(Fixture.plank, sets: 2, reps: 60, rest: 30)])
        XCTAssertEqual(Programme.estimatedSeconds(plank, in: snapshot), 2 * (60 + 30) - 30)
    }

    func testAboutRoundsToFiveMinutes() {
        XCTAssertEqual(Programme.about(55 * 60 + 80), "about 55 min")
        XCTAssertEqual(Programme.about(58 * 60), "about 1 h 00 min")
        XCTAssertEqual(Programme.about(40), "about 5 min")
    }

    func testLastDoneIsTheNewestFinishedSessionOfThatRoutine() {
        let snapshot = TrainingSnapshot(sessions: [
            Fixture.session("a", routine: "r1", day: 2), Fixture.session("b", routine: "r1", day: 6),
            Fixture.session("c", routine: "r2", day: 9), Fixture.session("d", routine: "r1", day: 10, finished: false),
        ])
        XCTAssertEqual(Programme.lastDone(routineID: "r1", in: snapshot), Fixture.at(6))
        XCTAssertNil(Programme.lastDone(routineID: "r3", in: snapshot))
    }

    // MARK: What changed

    func testTheDiffNamesWhatWasAddedRemovedAndChanged() {
        let snapshot = TrainingSnapshot(exercises: exercises)
        let old = [item(Fixture.squat, rest: 180), item(Fixture.press), item(Fixture.curl, reps: 12)]
        let new = [item(Fixture.squat, sets: 4, rest: 150), item(Fixture.curl, reps: 12), item(Fixture.pushdown, reps: 15)]
        XCTAssertEqual(Programme.diff(from: old, to: new, in: snapshot), [
            "Back Squat is now 4 x 5 (was 3 x 5).", "Back Squat rests 2:30 (was 3:00).",
            "Added Triceps Pushdown, 3 x 15.", "Removed Overhead Press.",
        ])
        XCTAssertEqual(Programme.diff(from: old, to: old, in: snapshot), [])
        XCTAssertEqual(Programme.diff(from: old, to: old.reversed(), in: snapshot), ["The order of the exercises changed."])
    }

    /// A store whose routine the assistant changed on day 16: revision 1
    /// was this device's, and is kept.
    private func changedStore() throws -> (store: TrainingStore, old: [RoutineItem], new: [RoutineItem]) {
        let store = try TrainingStore()
        let old = [item(Fixture.squat), item(Fixture.press)]
        let new = [item(Fixture.squat, sets: 4), item(Fixture.press), item(Fixture.curl, reps: 12)]
        try store.load(
            exercises: exercises,
            routines: [
                Routine(id: "r1", name: "Day one", rev: 2, items: new, updatedAt: Fixture.stamp(Fixture.at(16)), updatedBy: .agent),
                Routine(id: "r2", name: "Day two", rev: 1, items: old, updatedAt: Fixture.stamp(Fixture.at(2)), updatedBy: .device),
            ],
            schedule: Schedule(rotation: ["r1", "r2"], rev: 1),
            revs: [RoutineRev(routineID: "r1", rev: 1, items: old, at: Fixture.stamp(Fixture.at(2)), by: .device)])
        return (store, old, new)
    }

    func testAChangeByTheAssistantIsNewsUntilItIsKeptOrOld() throws {
        let (store, _, _) = try changedStore()
        var snapshot = try store.snapshot()
        XCTAssertEqual(snapshot.routineRevs.map(\.rev), [1], "the snapshot carries the earlier versions")

        let changes = Programme.changes(in: snapshot, now: Fixture.at(18))
        XCTAssertEqual(changes.map(\.routineID), ["r1"], "a routine this device wrote is not news")
        let change = try XCTUnwrap(changes.first)
        XCTAssertEqual(change.fromRev, 1)
        XCTAssertEqual(change.rev, 2)
        XCTAssertEqual(change.who, "the assistant")
        XCTAssertEqual(change.at, Fixture.at(16))
        XCTAssertEqual(change.lines, ["Back Squat is now 4 x 5 (was 3 x 5).", "Added Dumbbell Curl, 3 x 12."])

        // Two weeks on it is no longer news.
        XCTAssertEqual(Programme.changes(in: snapshot, now: Fixture.at(31)), [])

        // Kept: gone from the list, and nothing was queued for it.
        try store.markSeen(routineID: "r1", rev: 2)
        snapshot = try store.snapshot()
        XCTAssertEqual(snapshot.seenRevs, ["r1": 2])
        XCTAssertEqual(Programme.changes(in: snapshot, now: Fixture.at(18)), [])
        XCTAssertEqual(try store.outbox(), [])
        // The other settings are untouched by the mark, and it by them.
        try store.save(TrainingSettings(units: .kg, defaultRestS: 90))
        XCTAssertEqual(try store.snapshot().seenRevs, ["r1": 2])
        XCTAssertEqual(try store.settings(), TrainingSettings(units: .kg, defaultRestS: 90))
    }

    func testAChangeWithNoEarlierCopyOffersNoRevert() throws {
        let store = try TrainingStore()
        try store.load(exercises: exercises, routines: [
            Routine(id: "r1", name: "Day one", rev: 3, items: [item(Fixture.squat)], updatedAt: Fixture.stamp(Fixture.at(16)), updatedBy: .cli),
            Routine(id: "r2", name: "Day two", rev: 1, items: [item(Fixture.press)], updatedAt: Fixture.stamp(Fixture.at(17)), updatedBy: .agent),
        ])
        let changes = Programme.changes(in: try store.snapshot(), now: Fixture.at(18))
        XCTAssertEqual(changes.map(\.routineID), ["r2", "r1"], "newest first")
        XCTAssertEqual(changes.map(\.fromRev), [nil, nil])
        XCTAssertEqual(changes[0].lines, ["A new routine with 1 exercise."])
        XCTAssertTrue(changes[1].lines[0].contains("No earlier version is kept"))
        XCTAssertEqual(changes[1].who, "the command line")
    }

    func testRevertWritesTheEarlierVersionAsANewRevisionAndQueuesIt() throws {
        let (store, old, new) = try changedStore()
        let model = TrainingModel(store: store, now: { Fixture.at(18) })
        XCTAssertEqual(model.programmeChanges.count, 1)

        model.revert("r1")
        let routine = try XCTUnwrap(model.snapshot.routine("r1"))
        XCTAssertEqual(routine.items, old)
        XCTAssertEqual(routine.rev, 3, "a revert is the next revision, not a rewind")
        XCTAssertEqual(routine.updatedBy, .device)
        XCTAssertEqual(try store.outbox().map(\.recordID), ["r1"], "sent the way any edit is")
        XCTAssertEqual(model.programmeChanges, [], "the owner has answered it")

        // The version that was reverted is kept, so the revert can be undone.
        XCTAssertEqual(try store.routineRevs(id: "r1").map(\.rev), [2, 1])
        XCTAssertEqual(Programme.previous(of: routine, in: model.snapshot)?.items, new)
        model.revert("r1")
        XCTAssertEqual(model.snapshot.routine("r1")?.items, new)
        XCTAssertEqual(model.snapshot.routine("r1")?.rev, 4)

        // With no earlier version there is nothing to go back to.
        model.revert("r2")
        XCTAssertEqual(model.snapshot.routine("r2")?.rev, 1)
    }

    func testKeepingAChangeLeavesTheRoutineAlone() throws {
        let (store, _, new) = try changedStore()
        let model = TrainingModel(store: store, now: { Fixture.at(18) })
        let change = try XCTUnwrap(model.programmeChanges.first)
        model.keepChange(change)
        XCTAssertEqual(model.programmeChanges, [])
        XCTAssertEqual(model.snapshot.routine("r1")?.items, new)
        XCTAssertEqual(model.snapshot.routine("r1")?.rev, 2)
        XCTAssertEqual(try store.outbox(), [])
    }

    // MARK: History's figures

    func testSessionsPerWeekAndMissedDays() {
        // Sessions on Monday 2, Wednesday 4 and Monday 9 March 2026; it is
        // Thursday the 12th. Mondays and Wednesdays are pinned.
        var snapshot = TrainingSnapshot(
            schedule: Schedule(rotation: ["r1"], pins: ["mon": "r1", "wed": "r1"], rev: 1),
            sessions: [Fixture.session("a", day: 2), Fixture.session("b", day: 4), Fixture.session("c", day: 9)])
        let days = TrainingCalendar.days(weeks: 5, now: Fixture.at(12, 9), in: snapshot, calendar: Fixture.utc)
        let figures = TrainingCalendar.figures(days, in: snapshot, calendar: Fixture.utc)
        XCTAssertEqual(figures.sessions, 3)
        // Eleven days since the first session, today included.
        XCTAssertEqual(figures.perWeek, 3 / (11.0 / 7), accuracy: 1e-9)
        XCTAssertEqual(figures.missed, 1, "Wednesday the 11th; nothing before the first session, nothing still to come")

        // On a pinned day that is not over yet, nothing is missed.
        let wednesday = TrainingCalendar.days(weeks: 5, now: Fixture.at(11, 9), in: snapshot, calendar: Fixture.utc)
        XCTAssertEqual(TrainingCalendar.figures(wednesday, in: snapshot, calendar: Fixture.utc).missed, 0)

        // The rotation alone names no days: no count at all.
        snapshot.schedule.pins = [:]
        XCTAssertNil(TrainingCalendar.figures(days, in: snapshot, calendar: Fixture.utc).missed)
        // And with no session yet, a week is still a week.
        let empty = TrainingSnapshot()
        let none = TrainingCalendar.figures(
            TrainingCalendar.days(weeks: 5, now: Fixture.at(12, 9), in: empty, calendar: Fixture.utc), in: empty, calendar: Fixture.utc)
        XCTAssertEqual(none, HistoryFigures(sessions: 0, perWeek: 0, missed: nil))
    }

    func testTheBestEstimatedMaximumOfEachExerciseStrongestFirst() {
        let snapshot = TrainingSnapshot(
            exercises: exercises,
            sessions: [Fixture.session("s1", day: 2), Fixture.session("s2", day: 4)],
            sets: [
                Fixture.set("a", session: "s1", day: 2, weight: 200, reps: 5),
                Fixture.set("b", session: "s2", day: 4, weight: 210, reps: 3),
                Fixture.set("c", session: "s1", day: 2, exercise: Fixture.press, weight: 60, unit: .kg, reps: 5),
                // Fifteen reps say nothing about a maximum.
                Fixture.set("d", session: "s1", day: 2, exercise: Fixture.curl, weight: 30, reps: 15),
            ])
        let bests = Records.bestOneRMs(in: snapshot)
        XCTAssertEqual(bests.map(\.exerciseID), [Fixture.squat.id, Fixture.press.id])
        XCTAssertEqual(bests[0].value, 200 * (1 + 5.0 / 30), accuracy: 1e-9)
        XCTAssertEqual(bests[0].sessionID, "s1")
        XCTAssertEqual(bests[1].unit, .kg)
    }

    // MARK: Where a session is saved

    func testASessionIsOnTheServerOnlyOnceEverythingOfItWasAcknowledged() throws {
        let store = try TrainingStore()
        let session = Fixture.session("s1", day: 2)
        let set = Fixture.set("a", session: "s1", day: 2, weight: 185, reps: 5)
        try store.save(session)
        try store.save(set)
        XCTAssertEqual(try store.saved(sessionID: "s1"), SessionSaved(waiting: 2, refused: false, sent: false, inHealth: false))

        // Sent, and both acknowledged.
        let batch = try store.syncBatch(device: "phone-test", limit: 50)
        XCTAssertEqual(try store.saved(sessionID: "s1").sent, true)
        XCTAssertFalse(try store.saved(sessionID: "s1").onServer, "sent is not acknowledged")
        try store.apply(SyncAnswer(store: "srv", acked: ["s1", "a"]), to: batch)
        XCTAssertEqual(try store.saved(sessionID: "s1"), SessionSaved(waiting: 0, refused: false, sent: true, inHealth: false))
        XCTAssertTrue(try store.saved(sessionID: "s1").onServer)

        // A correction waits again; a refusal is said.
        var corrected = set
        corrected.reps = 6
        try store.save(corrected)
        XCTAssertEqual(try store.saved(sessionID: "s1").waiting, 1)
        let second = try store.syncBatch(device: "phone-test", limit: 50)
        try store.apply(SyncAnswer(store: "srv", refused: [.init(id: "a", reason: "invalid: reps")]), to: second)
        XCTAssertTrue(try store.saved(sessionID: "s1").refused)
        XCTAssertFalse(try store.saved(sessionID: "s1").onServer)

        // Health is named only when a workout was written.
        var measured = session
        measured.hkWorkoutUUID = "00000000-0000-4000-a000-000000000001"
        try store.save(measured)
        XCTAssertTrue(try store.saved(sessionID: "s1").inHealth)
        // Another session's records are not counted.
        XCTAssertEqual(try store.saved(sessionID: "other"), SessionSaved())
    }

    // MARK: A set added after the session is over

    private func model() throws -> TrainingModel {
        let store = try TrainingStore()
        try store.load(
            exercises: exercises,
            sessions: [Fixture.session("old", day: 2), Fixture.session("new", day: 6)],
            sets: [
                Fixture.set("o1", session: "old", day: 2, exercise: Fixture.press, ord: 1, weight: 95, reps: 6),
                Fixture.set("n1", session: "new", day: 6, ord: 1, kind: .warmup, weight: 95, reps: 5),
                Fixture.set("n2", session: "new", day: 6, ord: 2, weight: 185, reps: 5),
            ])
        return TrainingModel(store: store, now: { Fixture.at(9) })
    }

    func testAForgottenSetIsAddedAsACopyOfTheLastAndQueued() throws {
        let model = try model()
        let added = try XCTUnwrap(model.addSet(toSession: "new", exerciseID: Fixture.squat.id))
        XCTAssertEqual(added.ord, 3)
        XCTAssertEqual(added.kind, .work)
        XCTAssertEqual(added.weight, 185)
        XCTAssertEqual(added.reps, 5)
        XCTAssertEqual(added.doneAt, model.snapshot.sets.first { $0.id == "n2" }?.doneAt)
        XCTAssertTrue(added.counts)
        XCTAssertEqual(model.snapshot.sets(in: "new").map(\.id), ["n1", "n2", added.id], "after the set it copies")
        XCTAssertEqual(try model.store.outbox().map(\.recordID), [added.id])
        XCTAssertEqual(try model.store.outbox().first?.type, .set)

        // Another session, another exercise: it follows that one's last set.
        let press = try XCTUnwrap(model.addSet(toSession: "old", exerciseID: Fixture.press.id))
        XCTAssertEqual(press.ord, 2)
        XCTAssertEqual(press.reps, 6)
    }

    func testAnExerciseTheSessionDidNotHaveStartsFromItsLastSet() throws {
        let model = try model()
        // The press was last done at 95 x 6, in another session.
        let press = try XCTUnwrap(model.addSet(toSession: "new", exerciseID: Fixture.press.id))
        XCTAssertEqual(press.ord, 1)
        XCTAssertEqual(press.weight, 95)
        XCTAssertEqual(press.reps, 6)
        XCTAssertEqual(model.snapshot.setsByExercise(in: "new").map(\.exerciseID), [Fixture.squat.id, Fixture.press.id])

        // Never done, and timed: thirty seconds, no weight.
        let plank = try XCTUnwrap(model.addSet(toSession: "new", exerciseID: Fixture.plank.id))
        XCTAssertEqual(plank.seconds, 30)
        XCTAssertNil(plank.reps)
        // Never done, with reps: ten of them to correct.
        let curl = try XCTUnwrap(model.addSet(toSession: "old", exerciseID: Fixture.curl.id))
        XCTAssertEqual(curl.reps, 10)

        XCTAssertNil(model.addSet(toSession: "gone", exerciseID: Fixture.squat.id))
        XCTAssertNil(model.addSet(toSession: "new", exerciseID: "no-such-exercise"))
    }

    func testTheRunningSessionIsNotChangedFromHistory() throws {
        let model = try model()
        model.start(nil)
        let running = try XCTUnwrap(model.plan).sessionID
        XCTAssertNil(model.addSet(toSession: running, exerciseID: Fixture.squat.id))
        XCTAssertEqual(model.snapshot.sets(in: running), [])
    }

    // MARK: The demo

    func testTheDemoShowsAProgrammeChangeHeartRatesAndAMissedDay() throws {
        // Wednesday 18 March 2026.
        let now = Fixture.at(18, 9)
        let store = try TrainingStore()
        try TrainingDemo.load(into: store, now: now, calendar: Fixture.utc)
        let snapshot = try store.snapshot()

        // The routine that comes next was changed by the invented
        // assistant two days ago, and the version before it is kept.
        // Wednesday is not one of the demo's fixed days: the rotation decides.
        let next = try XCTUnwrap(Programme.nextRoutine(in: snapshot, now: now, calendar: Fixture.utc))
        let change = try XCTUnwrap(Programme.changes(in: snapshot, now: now).first)
        XCTAssertEqual(change.routineID, next.id)
        XCTAssertEqual(change.by, .agent)
        XCTAssertEqual(change.fromRev, 1)
        XCTAssertEqual(change.lines, [
            "Added Incline Dumbbell Press, 3 x 8-12.", "Lat Pulldown is now 4 x 10-12 (was 3 x 10-12).",
        ])
        XCTAssertEqual(next.items.count, 6)
        XCTAssertEqual(Programme.about(Programme.estimatedSeconds(next, in: snapshot)), "about 45 min")
        XCTAssertNotNil(Programme.lastDone(routineID: next.id, in: snapshot))

        // Every session has a heart rate, and every set of the last one.
        XCTAssertTrue(snapshot.sessions.allSatisfy { ($0.hrAvg ?? 0) > 60 && ($0.hrMax ?? 0) >= ($0.hrAvg ?? 0) })
        let last = try XCTUnwrap(snapshot.finished.first)
        XCTAssertTrue(snapshot.sets(in: last.id).allSatisfy { ($0.hrPeak ?? 0) >= ($0.hrAvg ?? 999) })
        // Nothing invented is called written to Health.
        XCTAssertFalse(try store.saved(sessionID: last.id).inHealth)

        // Four days a week are pinned, so History can count what was missed.
        let days = TrainingCalendar.days(weeks: 5, now: now, in: snapshot, calendar: Fixture.utc)
        let figures = TrainingCalendar.figures(days, in: snapshot, calendar: Fixture.utc)
        XCTAssertEqual(figures.missed, 1)
        XCTAssertGreaterThan(figures.perWeek, 3)
        XCTAssertFalse(Records.bestOneRMs(in: snapshot).isEmpty)
        XCTAssertEqual(snapshot.outboxCount, 0)
    }
}
