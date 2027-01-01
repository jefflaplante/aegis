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
        XCTAssertFalse(try XCTUnwrap(RoutineBody(routine, in: snapshot)).work.muscles.isEmpty)
    }

    private func work(_ exercises: [(exercise: Exercise, sets: Int)], warmups: Int = 0) throws -> RoutineWork? {
        let store = try TrainingStore()
        let routine = Routine(id: "r", name: "R", rev: 1, items: exercises.map { entry in
            RoutineItem(
                exerciseID: entry.exercise.id,
                sets: [SetTarget](repeating: SetTarget(kind: .warmup, reps: 5), count: warmups)
                    + [SetTarget](repeating: SetTarget(reps: 5), count: entry.sets))
        })
        try store.load(exercises: exercises.map(\.exercise), routines: [routine])
        return RoutineWork(routine, in: try store.snapshot())
    }

    func testEachMuscleHasItsSetsAndTheMostWorkedIsFirst() throws {
        let found = try XCTUnwrap(work([
            (Exercise(name: "Triceps Pushdown", equipment: .cable), 2), (Exercise(name: "Bench Press", equipment: .barbell), 4),
            (Exercise(name: "Cable Fly", equipment: .cable), 3),
        ], warmups: 2))
        // The chest in 4 + 3; the triceps in 2 of their own and helping in
        // 4; the front shoulders help in 7 and the forearms in 2.
        XCTAssertEqual(found.focus, [.init(area: "chest", focus: 7, accessory: 0), .init(area: "triceps", focus: 2, accessory: 4)])
        XCTAssertEqual(found.accessory, [.init(area: "front_delts", focus: 0, accessory: 7), .init(area: "forearms", focus: 0, accessory: 2)])
        XCTAssertEqual(found.figure.main, ["chest", "triceps"])
        XCTAssertEqual(found.figure.also, ["front_delts", "forearms"])
        XCTAssertEqual(found.figure.heat?["chest"], 1)
        XCTAssertEqual(found.figure.heat?["front_delts"], 0.5)
        XCTAssertEqual(found.unknown, [])
    }

    func testAnExerciseOfYourOwnCountsByItsMuscles() throws {
        let sled = Exercise(name: "Rex's sled thing", equipment: .other)
        let found = try XCTUnwrap(work([
            (Exercise(name: "Rex's row", equipment: .other, muscles: ["back", "biceps"]), 3), (sled, 3),
        ]))
        XCTAssertEqual(found.muscles, [
            .init(area: "lats", focus: 3, accessory: 0), .init(area: "mid_back", focus: 3, accessory: 0), .init(area: "biceps", focus: 0, accessory: 3),
        ])
        XCTAssertEqual(found.unknown, ["Rex's sled thing"])
        XCTAssertNil(try work([(sled, 3)]))
        XCTAssertNil(try work([]))
        XCTAssertNil(try work([(Exercise(name: "Bench Press", equipment: .barbell), 0)], warmups: 3))
    }

    func testEveryMuscleOfTheCatalogIsOnTheFigure() throws {
        for entry in TrainingDemo.catalog() {
            for muscle in entry.exercise.muscles { XCTAssertFalse(RoutineWork.areas(of: muscle).isEmpty, muscle) }
        }
    }
}
