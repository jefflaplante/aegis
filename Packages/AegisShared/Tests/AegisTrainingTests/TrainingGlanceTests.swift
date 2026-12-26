import XCTest

@testable import AegisTraining

/// What the Training widget draws from. Every figure here is invented.
final class TrainingGlanceTests: XCTestCase {
    private static let upper = Routine(
        id: "r-upper", name: "Upper body", items: [RoutineItem(exerciseID: Fixture.press.id, sets: []), RoutineItem(exerciseID: Fixture.curl.id, sets: [])])
    private static let lower = Routine(id: "r-lower", name: "Lower body", items: [RoutineItem(exerciseID: Fixture.squat.id, sets: [])])

    func testItNamesTheNextRoutineAndTheLastFinishedSession() {
        let snapshot = TrainingSnapshot(
            routines: [Self.upper, Self.lower], schedule: Schedule(rotation: [Self.upper.id, Self.lower.id]),
            sessions: [
                Fixture.session("s1", routine: Self.lower.id, day: 2), Fixture.session("s2", routine: Self.upper.id, day: 4),
                // Still going: neither the last session nor a turn of the rotation.
                Fixture.session("s3", routine: Self.lower.id, day: 5, finished: false),
            ])
        let glance = TrainingGlance(snapshot)
        XCTAssertEqual(glance, TrainingGlance(next: "Lower body", exercises: 1, last: Fixture.at(4)))
    }

    func testOnAFixedDayItNamesThatDaysRoutine() {
        // 7 March 2026 is a Saturday.
        let snapshot = TrainingSnapshot(
            routines: [Self.upper, Self.lower], schedule: Schedule(rotation: [Self.upper.id], pins: ["sat": Self.lower.id]))
        XCTAssertEqual(TrainingGlance(snapshot, now: Fixture.at(7), calendar: Fixture.utc).next, "Lower body")
        XCTAssertEqual(TrainingGlance(snapshot, now: Fixture.at(8), calendar: Fixture.utc).next, "Upper body")
    }

    func testWithNothingYetItSaysSo() {
        let empty = TrainingGlance(TrainingSnapshot())
        XCTAssertEqual(empty, TrainingGlance(next: nil, exercises: 0, last: nil))
        XCTAssertNil(empty.daysSince(Fixture.at(4), calendar: Fixture.utc))

        let fresh = TrainingGlance(TrainingSnapshot(routines: [Self.upper], schedule: Schedule(rotation: [Self.upper.id])))
        XCTAssertEqual(fresh, TrainingGlance(next: "Upper body", exercises: 2, last: nil))
    }

    func testDaysAreCalendarDaysNotTwentyFourHours() {
        let glance = TrainingGlance(next: "Upper body", exercises: 2, last: Fixture.at(4, 18))
        XCTAssertEqual(glance.daysSince(Fixture.at(4, 23, 59), calendar: Fixture.utc), 0)
        XCTAssertEqual(glance.daysSince(Fixture.at(5, 0, 1), calendar: Fixture.utc), 1, "six hours on, but the next day")
        XCTAssertEqual(glance.daysSince(Fixture.at(7, 6), calendar: Fixture.utc), 3)
        XCTAssertEqual(glance.daysSince(Fixture.at(3, 6), calendar: Fixture.utc), 0, "a clock set back does not count under zero")
    }

    func testTheWordsForTheDays() {
        XCTAssertEqual(TrainingGlance.words(daysSince: 0), "Today")
        XCTAssertEqual(TrainingGlance.words(daysSince: 1), "Yesterday")
        XCTAssertEqual(TrainingGlance.words(daysSince: 3), "3 days ago")
    }

    func testItSurvivesTheFile() throws {
        let glance = TrainingGlance(next: "Upper body", exercises: 2, last: Fixture.at(4, 18))
        let data = try JSONEncoder().encode(glance)
        XCTAssertEqual(try JSONDecoder().decode(TrainingGlance.self, from: data), glance)
    }
}
