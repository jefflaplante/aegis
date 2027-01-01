import AegisAnatomy
import XCTest
@testable import AegisTraining

final class ExerciseDrawingTests: XCTestCase {
    func testTheDrawingFoldsOnceASetIsLogged() {
        XCTAssertTrue(DrawingFold.isOpen(logged: 0, byHand: nil))
        XCTAssertFalse(DrawingFold.isOpen(logged: 1, byHand: nil))
        // What was chosen by hand stays.
        XCTAssertTrue(DrawingFold.isOpen(logged: 2, byHand: true))
        XCTAssertFalse(DrawingFold.isOpen(logged: 0, byHand: false))
    }

    func testEveryStandardMovementOfTheDemoHasADrawing() throws {
        let store = try TrainingStore()
        try TrainingDemo.load(into: store)
        let snapshot = try store.snapshot()
        XCTAssertFalse(snapshot.catalog.isEmpty)
        for entry in snapshot.catalog { XCTAssertNotNil(entry.exercise.drawing, entry.name) }
    }

    func testAnExerciseOfYourOwnWithoutOneHasNone() {
        XCTAssertNil(Exercise(name: "Rex's sled thing", equipment: .other).drawing)
    }

    func testARoutineLightsWhatItsExercisesWork() throws {
        let store = try TrainingStore()
        try TrainingDemo.load(into: store)
        let snapshot = try store.snapshot()
        let routine = try XCTUnwrap(snapshot.routines.first { !$0.items.isEmpty })
        XCTAssertFalse(try XCTUnwrap(RoutineBody(routine, in: snapshot)).work.main.isEmpty)
    }
}
