import XCTest
@testable import AegisTraining

final class StoreTests: XCTestCase {
    func testMigrationsRunInOrderAndOnce() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("aegis-training-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("training.sqlite")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let first = try TrainingStore(url: url)
        XCTAssertEqual(try first.appliedMigrations(), ["1 records", "2 active session", "3 sync", "4 trainers"])
        try first.save(Fixture.squat)
        // Opened again: nothing is run twice and what was written is there.
        let second = try TrainingStore(url: url)
        XCTAssertEqual(try second.appliedMigrations(), ["1 records", "2 active session", "3 sync", "4 trainers"])
        XCTAssertEqual(try second.snapshot().exercises.map(\.name), ["Back Squat"])
    }

    func testRecordsComeBackAsWritten() throws {
        let store = try TrainingStore()
        var exercise = Fixture.squat
        exercise.muscles = ["quads", "glutes"]
        exercise.defaultRestS = 180
        try store.save(exercise, now: Fixture.at(2))
        let session = Fixture.session("s1", routine: "r1", day: 2)
        try store.save(session)
        var set = Fixture.set("a", session: "s1", day: 2, weight: 102.5, unit: .kg, reps: 5)
        set.rpe = 8.5
        set.restBeforeS = 150
        try store.save(set)

        let snapshot = try store.snapshot()
        // Stamped by the store, in the device's own zone.
        XCTAssertEqual(snapshot.exercises.first.flatMap { TrainingTime.date($0.updatedAt) }, Fixture.at(2))
        exercise.updatedAt = snapshot.exercises.first?.updatedAt ?? ""
        // A step and a bar are kept with the unit they are in.
        exercise.stepUnit = .lb
        exercise.barUnit = .lb
        XCTAssertEqual(snapshot.exercises, [exercise])
        XCTAssertEqual(snapshot.sessions, [session])
        XCTAssertEqual(snapshot.sets, [set])
        // As entered: the weight is not converted and the unit is kept.
        XCTAssertEqual(snapshot.sets.first?.weight, 102.5)
        XCTAssertEqual(snapshot.sets.first?.unit, .kg)
        // Heart rate columns are there and empty.
        XCTAssertNil(snapshot.sets.first?.hrAvg)
        XCTAssertNil(snapshot.sets.first?.hrPeak)
    }

    func testTimesAreRFC3339WithAnOffset() {
        let zone = TimeZone(secondsFromGMT: -8 * 3600)!
        let text = TrainingTime.string(Fixture.at(2, 18, 5), zone: zone)
        XCTAssertEqual(text, "2026-03-02T10:05:00-08:00")
        XCTAssertEqual(TrainingTime.date(text), Fixture.at(2, 18, 5))
        XCTAssertEqual(TrainingTime.string(Fixture.at(2, 18, 5), zone: TimeZone(identifier: "UTC")!), "2026-03-02T18:05:00+00:00")
        XCTAssertEqual(TrainingTime.date("2026-03-02T18:05:00.250Z"), Fixture.at(2, 18, 5).addingTimeInterval(0.25))
    }

    func testEveryWriteIsQueuedOnce() throws {
        let store = try TrainingStore()
        try store.save(Fixture.squat)
        let routine = try store.save(Routine(id: "r1", name: "Lower", items: []))
        try store.save(Schedule(rotation: [routine.id]))
        try store.save(Fixture.session("s1", routine: "r1", day: 2))
        try store.save(Fixture.set("a", session: "s1", day: 2, weight: 185, reps: 5))
        XCTAssertEqual(
            try store.outbox().map { "\($0.type.rawValue):\($0.recordID)" }.sorted(),
            ["exercise:ex-squat", "routine:r1", "schedule:schedule", "session:s1", "set:a"])
        XCTAssertEqual(try store.snapshot().outboxCount, 5)

        // Written again: still one entry, attempts untouched.
        try store.save(Fixture.set("a", session: "s1", day: 2, weight: 190, reps: 5))
        XCTAssertEqual(try store.outbox().filter { $0.type == .set }.count, 1)
        XCTAssertEqual(try store.outbox().map(\.attempts), [0, 0, 0, 0, 0])
    }

    func testSettingsAndLoadedRecordsAreNotQueued() throws {
        let store = try TrainingStore()
        try store.save(TrainingSettings(units: .kg, defaultRestS: 90))
        try store.load(exercises: [Fixture.squat], sessions: [Fixture.session("s1", day: 2)])
        XCTAssertEqual(try store.outbox(), [])
        XCTAssertEqual(try store.settings(), TrainingSettings(units: .kg, defaultRestS: 90))
        XCTAssertEqual(try store.snapshot().settings.units, .kg)
    }

    func testARemovedSetIsATombstone() throws {
        let store = try TrainingStore()
        try store.load(
            sessions: [Fixture.session("s1", day: 2)],
            sets: [
                Fixture.set("a", session: "s1", day: 2, ord: 1, weight: 185, reps: 5),
                Fixture.set("b", session: "s1", day: 2, ord: 2, weight: 185, reps: 4),
            ])
        try store.removeSet(id: "b")

        // The row is still there, marked; readers no longer see it.
        XCTAssertEqual(try store.allSets().count, 2)
        XCTAssertEqual(try store.set(id: "b")?.deleted, true)
        XCTAssertEqual(try store.set(id: "b")?.reps, 4)
        XCTAssertEqual(try store.snapshot().sets.map(\.id), ["a"])
        // And the removal is queued to be sent.
        XCTAssertEqual(try store.outbox().map(\.recordID), ["b"])
        // Removing something that is not there queues nothing.
        try store.removeSet(id: "nope")
        XCTAssertEqual(try store.outbox().count, 1)
    }

    func testARoutineWriteKeepsThePreviousRevision() throws {
        let store = try TrainingStore()
        let item = RoutineItem(
            exerciseID: Fixture.squat.id,
            sets: [SetTarget(kind: .warmup, reps: 5), SetTarget(reps: 5), SetTarget(repsMin: 8, repsMax: 12, weightRule: .fixed, weight: 135, unit: .lb)],
            restS: 180, group: "A", note: "belt")
        let first = try store.save(Routine(id: "r1", name: "Lower", rev: 7, items: [item]), now: Fixture.at(2))
        XCTAssertEqual(first.rev, 1, "the store counts revisions, not the caller")
        XCTAssertEqual(try store.routineRevs(id: "r1"), [])

        var changed = first
        changed.items[0].sets.removeLast()
        let second = try store.save(changed, now: Fixture.at(3))
        XCTAssertEqual(second.rev, 2)
        let revs = try store.routineRevs(id: "r1")
        XCTAssertEqual(revs.map(\.rev), [1])
        XCTAssertEqual(revs.first?.items, [item])
        XCTAssertEqual(revs.first.flatMap { TrainingTime.date($0.at) }, Fixture.at(2))
        XCTAssertEqual(try store.routine(id: "r1")?.items.first?.sets.count, 2)
    }

    func testRoutineItemsUseTheServersNames() throws {
        let item = RoutineItem(
            exerciseID: "e1",
            sets: [SetTarget(kind: .work, repsMin: 8, repsMax: 12, weightRule: .pct1RM, pct: 80)], restS: 90, group: "A")
        let json = TrainingStore.encode([item])
        XCTAssertEqual(
            json,
            #"[{"exercise_id":"e1","group":"A","rest_s":90,"sets":[{"kind":"work","pct":80,"reps_max":12,"reps_min":8,"weight_rule":"pct_1rm"}]}]"#)
        // A group written as a number elsewhere is read as its text, and
        // missing fields take their defaults.
        let other = #"[{"exercise_id":"e1","group":2,"sets":[{"reps":5}]}]"#
        let decoded = try XCTUnwrap(TrainingStore.decode([RoutineItem].self, other))
        XCTAssertEqual(decoded.first?.group, "2")
        XCTAssertEqual(decoded.first?.sets.first, SetTarget(kind: .work, reps: 5, weightRule: .last))
    }

    func testAnEmptySessionCanBeTakenBack() throws {
        let store = try TrainingStore()
        try store.save(Fixture.session("s1", day: 2, finished: false))
        try store.save(Fixture.session("s2", day: 3, finished: false))
        try store.save(Fixture.set("a", session: "s2", day: 3, weight: 185, reps: 5))
        XCTAssertTrue(try store.discardEmptySession(id: "s1"))
        XCTAssertFalse(try store.discardEmptySession(id: "s2"), "a session with a set is kept")
        XCTAssertEqual(try store.snapshot().sessions.map(\.id), ["s2"])
        XCTAssertEqual(try store.outbox().map(\.recordID).sorted(), ["a", "s2"])
    }

    func testTheRunningSessionSurvivesAReopen() throws {
        let store = try TrainingStore()
        XCTAssertNil(try store.activePlan())
        var plan = SessionPlan(sessionID: "s1", routineID: nil, routineName: "Open session", startedAt: Fixture.at(2), items: [])
        plan.rest = RestTimer.start(seconds: 90, now: Fixture.at(2, 18, 10))
        try store.saveActivePlan(plan)
        XCTAssertEqual(try store.activePlan(), plan)
        try store.saveActivePlan(nil)
        XCTAssertNil(try store.activePlan())
    }

    func testTheDemoIsTheSameEveryTime() throws {
        let now = Fixture.at(18, 9)
        let a = TrainingDemo.content(now: now, calendar: Fixture.utc)
        let b = TrainingDemo.content(now: now, calendar: Fixture.utc)
        XCTAssertEqual(a.sets, b.sets)
        XCTAssertEqual(a.sessions, b.sessions)
        XCTAssertEqual(a.routines.count, 4)
        XCTAssertEqual(a.exercises.count, 13)
        XCTAssertEqual(a.sessions.count, 30)
        // Eight weeks, none of it in the future, all of it finished.
        let starts = a.sessions.map(\.started)
        XCTAssertTrue(starts.allSatisfy { $0 < now })
        XCTAssertGreaterThan(now.timeIntervalSince(starts.min()!), 50 * 86400)
        XCTAssertTrue(a.sessions.allSatisfy(\.isFinished))

        let store = try TrainingStore()
        try TrainingDemo.load(into: store, now: now, calendar: Fixture.utc)
        let snapshot = try store.snapshot()
        XCTAssertEqual(snapshot.outboxCount, 0)
        XCTAssertNotNil(Programme.nextRoutine(in: snapshot, now: Date()))
        XCTAssertFalse(Records.recent(in: snapshot, since: now.addingTimeInterval(-30 * 86400)).isEmpty)
    }
}
