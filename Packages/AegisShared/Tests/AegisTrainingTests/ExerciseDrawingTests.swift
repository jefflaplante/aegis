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

    private func work(_ exercises: [Exercise]) throws -> RoutineWork? {
        let store = try TrainingStore()
        let routine = Routine(id: "r", name: "R", rev: 1, items: exercises.map { RoutineItem(exerciseID: $0.id, sets: [SetTarget(reps: 5)]) })
        try store.load(exercises: exercises, routines: [routine])
        return RoutineWork(routine, in: try store.snapshot())
    }

    func testARoutineListsEveryMuscleOnceAndTheMostWorkedFirst() throws {
        let found = try XCTUnwrap(work([
            Exercise(name: "Triceps Pushdown", equipment: .cable), Exercise(name: "Bench Press", equipment: .barbell),
            Exercise(name: "Cable Fly", equipment: .cable),
        ]))
        XCTAssertEqual(found.main, ["chest", "triceps"])
        XCTAssertTrue(found.also.contains("front_delts"))
        XCTAssertTrue(Set(found.main).isDisjoint(with: found.also))
        XCTAssertEqual(Set(found.also).count, found.also.count)
        XCTAssertEqual(found.unknown, [])
    }

    func testAnExerciseOfYourOwnCountsByItsMuscles() throws {
        let found = try XCTUnwrap(work([
            Exercise(name: "Rex's row", equipment: .other, muscles: ["back", "biceps"]), Exercise(name: "Rex's sled thing", equipment: .other),
        ]))
        XCTAssertEqual(found.main, ["lats", "mid_back"])
        XCTAssertEqual(found.also, ["biceps"])
        XCTAssertEqual(found.unknown, ["Rex's sled thing"])
        XCTAssertNil(try work([Exercise(name: "Rex's sled thing", equipment: .other)]))
        XCTAssertNil(try work([]))
    }

    func testEveryMuscleOfTheCatalogIsOnTheFigure() throws {
        for entry in TrainingDemo.catalog() {
            for muscle in entry.exercise.muscles { XCTAssertFalse(RoutineWork.areas(of: muscle).isEmpty, muscle) }
        }
    }
}
