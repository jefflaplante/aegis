import XCTest
@testable import AegisTraining

/// Training where no session is run: the Mac.
@MainActor
final class LibraryTests: XCTestCase {
    private func library() throws -> TrainingModel {
        let store = try TrainingStore()
        try TrainingDemo.load(into: store)
        let model = TrainingModel(store: store)
        model.logsSessions = false
        return model
    }

    func testNoSessionIsStartedOrGoneOnWith() throws {
        let model = try library()
        model.start(model.nextRoutine)
        XCTAssertNil(model.plan)
        XCTAssertNil(model.route)
        XCTAssertNil(model.continuable)
        let last = try XCTUnwrap(model.snapshot.finished.first)
        model.continueSession(last.id)
        XCTAssertNil(model.plan)
    }

    func testTheProgrammeAndTheExercisesAreChangedAndQueued() throws {
        let model = try library()
        let before = model.snapshot.outboxCount
        let exercise = Exercise(name: "Zercher Squat", equipment: .barbell)
        model.save(exercise)
        let routine = Routine(name: "Made on the Mac", rev: 0, items: [RoutineItem(exerciseID: exercise.id, sets: [SetTarget(kind: .work, reps: 5)])])
        model.save(routine)
        XCTAssertEqual(model.snapshot.exercise(exercise.id)?.name, "Zercher Squat")
        XCTAssertEqual(model.snapshot.schedule.rotation.last, routine.id)
        // The exercise, the routine and the rotation.
        XCTAssertEqual(model.snapshot.outboxCount, before + 3)
        XCTAssertNil(model.problem)
    }

    /// The library shows the programme itself: nothing opens over it.
    func testAReceivedProgrammeEndsInTheLibrary() throws {
        let model = try library()
        let routine = try XCTUnwrap(model.snapshot.routines.first { !$0.items.isEmpty })
        let sent = SharedProgramme(name: "Sent", routineIDs: [routine.id], in: model.snapshot, notes: false, weights: false)
        model.receive(.success(sent))
        XCTAssertEqual(model.route, .received)
        XCTAssertTrue(model.addReceived(routineIDs: Set(sent.routines.map(\.id)), placement: .aside))
        XCTAssertNil(model.route)
    }
}
