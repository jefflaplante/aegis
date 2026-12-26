import XCTest
@testable import AegisTraining

final class ProgrammeTests: XCTestCase {
    private let routines = ["r1", "r2", "r3"].map { Routine(id: $0, name: $0.uppercased()) }

    private func snapshot(_ sessions: [SessionRecord], rotation: [String] = ["r1", "r2", "r3"], routines: [Routine]? = nil) -> TrainingSnapshot {
        TrainingSnapshot(routines: routines ?? self.routines, schedule: Schedule(rotation: rotation), sessions: sessions)
    }

    /// Thursday 12 March 2026: no test above the fixed days pins it.
    private func nextRoutine(_ snapshot: TrainingSnapshot) -> Routine? {
        Programme.nextRoutine(in: snapshot, now: Fixture.at(12, 9), calendar: Fixture.utc)
    }

    // MARK: Rotation

    func testWithNoHistoryTheRotationStartsAtTheTop() {
        XCTAssertEqual(nextRoutine(snapshot([]))?.id, "r1")
        XCTAssertNil(nextRoutine(snapshot([], rotation: [])))
    }

    func testTheNextRoutineFollowsTheLastFinishedSession() {
        XCTAssertEqual(nextRoutine(snapshot([Fixture.session("a", routine: "r1", day: 2)]))?.id, "r2")
        XCTAssertEqual(
            nextRoutine(snapshot([
                Fixture.session("b", routine: "r3", day: 4), Fixture.session("a", routine: "r2", day: 2),
            ]))?.id, "r1", "after the last one it comes round again")
    }

    func testASessionThatIsRunningDoesNotMoveTheRotation() {
        XCTAssertEqual(
            nextRoutine(snapshot([
                Fixture.session("a", routine: "r1", day: 2), Fixture.session("b", routine: "r2", day: 4, finished: false),
            ]))?.id, "r2")
    }

    func testOpenSessionsAndRoutinesOutsideTheRotation() {
        // A session with no routine says nothing about the rotation.
        XCTAssertEqual(
            nextRoutine(snapshot([
                Fixture.session("a", routine: "r2", day: 2), Fixture.session("b", routine: nil, day: 4),
            ]))?.id, "r3")
        // The last routine has left the rotation: start at the top.
        XCTAssertEqual(
            nextRoutine(snapshot([Fixture.session("a", routine: "r2", day: 2)], rotation: ["r1", "r3"]))?.id, "r1")
        // An archived routine is passed over.
        var archived = routines
        archived[1].archived = true
        XCTAssertEqual(
            nextRoutine(snapshot([Fixture.session("a", routine: "r1", day: 2)], routines: archived))?.id, "r3")
    }

    func testTheRotationStandsAfterTheNewestSessionThatIsInIt() {
        // The server's rule: a session from a routine outside the rotation
        // is looked past, not taken as a reason to start at the top.
        XCTAssertEqual(
            nextRoutine(snapshot([
                Fixture.session("a", routine: "r1", day: 2), Fixture.session("b", routine: "r3", day: 4),
            ], rotation: ["r1", "r2"]))?.id, "r2")
        // Two sessions that began at the same moment: the lower id decides.
        XCTAssertEqual(
            nextRoutine(snapshot([
                Fixture.session("b", routine: "r2", day: 4), Fixture.session("a", routine: "r1", day: 4),
            ]))?.id, "r2")
    }

    // MARK: Fixed days

    /// r1 and r2 take turns; r3 is outside the rotation.
    private func pinned(_ pins: [String: String], _ sessions: [SessionRecord] = [], routines: [Routine]? = nil) -> TrainingSnapshot {
        TrainingSnapshot(
            routines: routines ?? self.routines, schedule: Schedule(rotation: ["r1", "r2"], pins: pins), sessions: sessions)
    }

    private func next(_ snapshot: TrainingSnapshot, day: Int, hour: Int = 9) -> Programme.Next? {
        Programme.next(in: snapshot, now: Fixture.at(day, hour), calendar: Fixture.utc)
    }

    func testAFixedDayNamesItsRoutineAndEveryOtherDayFollowsTheRotation() {
        // 7 March 2026 is a Saturday.
        let snapshot = pinned(["sat": "r3"], [Fixture.session("a", routine: "r1", day: 2)])
        XCTAssertEqual(next(snapshot, day: 7), Programme.Next(routine: routines[2], why: .pin))
        XCTAssertEqual(next(snapshot, day: 6), Programme.Next(routine: routines[1], why: .rotation, after: "r1"))
        // A day fixed to a routine of the rotation is a pin all the same.
        XCTAssertEqual(next(pinned(["fri": "r1"]), day: 6)?.why, .pin)
        // With nothing fixed and no session, the top of the rotation.
        XCTAssertEqual(next(pinned([:]), day: 7), Programme.Next(routine: routines[0], why: .rotation))
    }

    func testAFixedDayHoldsOnceItsRoutineIsDoneAndTheRotationPicksUpAfter() {
        // Saturday's routine was done on Saturday, at six.
        let snapshot = pinned(["sat": "r3"], [
            Fixture.session("a", routine: "r1", day: 2), Fixture.session("b", routine: "r3", day: 7),
        ])
        // Later that day it is still the one named, as the server names
        // it, and said to be done.
        XCTAssertEqual(next(snapshot, day: 7, hour: 21), Programme.Next(routine: routines[2], why: .pin, doneToday: true))
        // Another routine done on the fixed day does not count as it.
        let other = pinned(["sat": "r3"], [Fixture.session("b", routine: "r1", day: 7)])
        XCTAssertEqual(next(other, day: 7, hour: 21)?.doneToday, false)
        // On Sunday the rotation goes on from where it stood.
        XCTAssertEqual(next(snapshot, day: 8), Programme.Next(routine: routines[1], why: .rotation, after: "r1"))
    }

    func testAPinToAnArchivedOrMissingRoutineIsPassedOver() {
        var archived = routines
        archived[2].archived = true
        let sessions = [Fixture.session("a", routine: "r1", day: 2)]
        XCTAssertEqual(
            next(pinned(["sat": "r3"], sessions, routines: archived), day: 7),
            Programme.Next(routine: routines[1], why: .rotation, after: "r1"))
        XCTAssertEqual(next(pinned(["sat": "r-gone"], sessions), day: 7)?.routine.id, "r2")
        XCTAssertEqual(next(pinned(["sat": ""], sessions), day: 7)?.routine.id, "r2")
    }

    func testAFixedDayNeedsNoRotation() {
        let snapshot = TrainingSnapshot(routines: routines, schedule: Schedule(rotation: [], pins: ["sat": "r3"]))
        XCTAssertEqual(next(snapshot, day: 7)?.routine.id, "r3")
        XCTAssertNil(next(snapshot, day: 8))
    }

    func testWeekdaysAreKeyedAsTheServerKeysThem() {
        // 2 March 2026 is a Monday, the 8th a Sunday.
        XCTAssertEqual((2...8).map { Schedule.weekday(of: Fixture.at($0), calendar: Fixture.utc) }, Schedule.weekdays)
        XCTAssertEqual(Schedule.dayName("sat"), "Saturday")
    }

    // MARK: A session's times

    func testASessionEndsAfterItStartsAndNotInTheFuture() {
        let now = Fixture.at(9, 18)
        XCTAssertNil(SessionEdit.problem(started: Fixture.at(9, 16), ended: Fixture.at(9, 17), now: now))
        XCTAssertNil(SessionEdit.problem(started: Fixture.at(9, 17), ended: now, now: now))
        XCTAssertEqual(SessionEdit.problem(started: Fixture.at(9, 17), ended: Fixture.at(9, 17), now: now), "The end is not after the start.")
        XCTAssertEqual(SessionEdit.problem(started: Fixture.at(9, 17), ended: Fixture.at(9, 16), now: now), "The end is not after the start.")
        XCTAssertEqual(SessionEdit.problem(started: Fixture.at(9, 17), ended: Fixture.at(9, 19), now: now), "The end is in the future.")
    }

    func testATimeStepperMovesToWholeFiveMinutes() {
        XCTAssertEqual(SessionEdit.step(Fixture.at(9, 18, 7), by: 1), Fixture.at(9, 18, 10))
        XCTAssertEqual(SessionEdit.step(Fixture.at(9, 18, 7), by: -1), Fixture.at(9, 18, 5))
        XCTAssertEqual(SessionEdit.step(Fixture.at(9, 18, 5), by: 1), Fixture.at(9, 18, 10))
        XCTAssertEqual(SessionEdit.step(Fixture.at(9, 18, 5), by: -1), Fixture.at(9, 18, 0))
        XCTAssertEqual(SessionEdit.step(Fixture.at(9, 18, 7).addingTimeInterval(30), by: -1), Fixture.at(9, 18, 5))
        XCTAssertEqual(Fmt.time(Fixture.at(9, 8, 5), calendar: Fixture.utc), "08:05")
    }

    // MARK: Last numbers

    func testLastNumbersComeFromTheNewestSessionThatHadTheExercise() {
        let snapshot = TrainingSnapshot(
            exercises: [Fixture.squat, Fixture.press],
            sessions: [Fixture.session("s1", day: 2), Fixture.session("s2", day: 4), Fixture.session("s3", day: 6)],
            sets: [
                Fixture.set("a", session: "s1", day: 2, weight: 180, reps: 5),
                Fixture.set("c", session: "s2", day: 4, ord: 2, weight: 185, reps: 4),
                Fixture.set("b", session: "s2", day: 4, ord: 1, weight: 185, reps: 5),
                Fixture.set("p", session: "s3", day: 6, exercise: Fixture.press, weight: 95, reps: 5),
            ])
        XCTAssertEqual(Programme.lastSets(exerciseID: Fixture.squat.id, in: snapshot).map(\.id), ["b", "c"])
        XCTAssertEqual(Programme.lastLine(exerciseID: Fixture.squat.id, in: snapshot), "185 x 5, 185 x 4 lb")
        // The session being logged is not "last time".
        XCTAssertEqual(Programme.lastSets(exerciseID: Fixture.squat.id, in: snapshot, excluding: "s2").map(\.id), ["a"])
        XCTAssertNil(Programme.lastLine(exerciseID: Fixture.curl.id, in: snapshot))
    }

    // MARK: Prefill

    private let last = [
        Fixture.set("w", session: "s1", day: 2, ord: 1, kind: .warmup, weight: 95, reps: 5),
        Fixture.set("a", session: "s1", day: 2, ord: 2, weight: 185, reps: 5),
        Fixture.set("b", session: "s1", day: 2, ord: 3, weight: 190, reps: 4),
    ]

    private func fill(_ target: SetTarget, _ index: Int, last: [SetRecord]? = nil, best: Double? = nil, units: WeightUnit = .lb) -> Programme.Prefill {
        Programme.prefill(
            target: target, index: index, exercise: Fixture.squat, last: last ?? self.last, best1RMKg: best,
            settings: TrainingSettings(units: units))
    }

    func testPrefillTakesTheSameSetOfTheLastSession() {
        XCTAssertEqual(fill(SetTarget(kind: .warmup, reps: 5), 0), .init(weight: 95, unit: .lb, reps: 5))
        XCTAssertEqual(fill(SetTarget(reps: 5), 0), .init(weight: 185, unit: .lb, reps: 5))
        // Reps come from the routine, the weight from last time.
        XCTAssertEqual(fill(SetTarget(reps: 5), 1), .init(weight: 190, unit: .lb, reps: 5))
        // More sets than last time: like the last of them.
        XCTAssertEqual(fill(SetTarget(reps: 5), 2).weight, 190)
    }

    func testPrefillInARangeAimsForWhatWasDone() {
        XCTAssertEqual(fill(SetTarget(repsMin: 3, repsMax: 6), 1).reps, 4)
        XCTAssertEqual(fill(SetTarget(repsMin: 8, repsMax: 12), 0).reps, 8, "below the range: its lower end")
        XCTAssertEqual(fill(SetTarget(repsMin: 1, repsMax: 3), 0).reps, 3, "above the range: its upper end")
        XCTAssertEqual(fill(SetTarget(repsMin: 8, repsMax: 12), 0, last: []).reps, 8)
    }

    func testPrefillWithNoHistory() {
        XCTAssertEqual(fill(SetTarget(reps: 5), 0, last: []), .init(weight: 0, unit: .lb, reps: 5))
        XCTAssertEqual(fill(SetTarget(reps: 5), 0, last: [], units: .kg).unit, .kg)
        // The unit follows what was lifted, not the setting.
        XCTAssertEqual(fill(SetTarget(reps: 5), 0, units: .kg).unit, .lb)
    }

    func testPrefillFixedAndPercent() {
        let fixed = SetTarget(reps: 5, weightRule: .fixed, weight: 60, unit: .kg)
        XCTAssertEqual(fill(fixed, 0, last: []), .init(weight: 60, unit: .kg, reps: 5))
        // Converted into the unit in use for the exercise.
        XCTAssertEqual(fill(fixed, 0).weight, 132.277, accuracy: 0.001)
        // 80 % of a 100 kg maximum is 176.37 lb, to the squat's step of 5.
        let percent = SetTarget(reps: 5, weightRule: .pct1RM, pct: 80)
        XCTAssertEqual(fill(percent, 0, best: 100), .init(weight: 175, unit: .lb, reps: 5))
        XCTAssertEqual(fill(percent, 0, best: nil).weight, 185, "no maximum yet: like last time")
    }

    // MARK: Calendar

    func testTheWeekStripAndTheFiveWeekCalendar() {
        let snapshot = TrainingSnapshot(
            exercises: [Fixture.squat],
            sessions: [
                Fixture.session("s1", day: 2), Fixture.session("s2", day: 4), Fixture.session("old", day: 3, finished: true),
                Fixture.session("running", day: 5, finished: false),
            ],
            sets: [Fixture.set("a", session: "s1", day: 2, weight: 100, unit: .kg, reps: 5)])
        // Thursday 5 March 2026; weeks start on Monday.
        let week = TrainingCalendar.days(weeks: 1, now: Fixture.at(5, 9), in: snapshot, calendar: Fixture.utc)
        XCTAssertEqual(week.count, 7)
        XCTAssertEqual(week.first?.date, Fixture.at(2, 0))
        XCTAssertEqual(week.map { $0.sessionIDs.count }, [1, 1, 1, 0, 0, 0, 0], "a running session is not on the calendar")
        XCTAssertEqual(week.map(\.isToday), [false, false, false, true, false, false, false])
        XCTAssertEqual(week.map(\.isFuture), [false, false, false, false, true, true, true])
        XCTAssertEqual(week.first?.volumeKg ?? 0, 500, accuracy: 1e-9)
        let five = TrainingCalendar.days(weeks: 5, now: Fixture.at(5, 9), in: snapshot, calendar: Fixture.utc)
        XCTAssertEqual(five.count, 35)
        XCTAssertEqual(five.first?.date, Fixture.at(2, 0, month: 2))
        XCTAssertEqual(five.last?.date, Fixture.at(8, 0))
    }
}
