import XCTest
@testable import AegisTraining

/// A programme sent from one person to another: what goes into the file,
/// what is taken from one, and what it becomes in someone else's store.
@MainActor
final class SharedProgrammeTests: XCTestCase {
    private func sender() -> TrainingSnapshot {
        var squat = Fixture.squat
        squat.notes = "Left knee"
        let a = Routine(id: "r-a", name: "Lower", items: [
            RoutineItem(exerciseID: squat.id, sets: [
                SetTarget(kind: .warmup, reps: 5), SetTarget(reps: 5, weightRule: .fixed, weight: 225, unit: .lb),
            ], restS: 180, note: "Belt"),
            RoutineItem(exerciseID: Fixture.plank.id, sets: [SetTarget(reps: 60)]),
        ], note: "After work")
        let b = Routine(id: "r-b", name: "Upper", items: [
            RoutineItem(exerciseID: Fixture.press.id, sets: [SetTarget(repsMin: 6, repsMax: 8, weightRule: .pct1RM, pct: 80)], group: "A"),
            RoutineItem(exerciseID: Fixture.curl.id, sets: [SetTarget(reps: 12)], group: "A"),
        ])
        return TrainingSnapshot(
            exercises: [squat, Fixture.press, Fixture.curl, Fixture.plank, Fixture.pushdown], routines: [a, b],
            schedule: Schedule(rotation: ["r-a", "r-b"], pins: ["mon": "r-a", "tue": "gone"]))
    }

    private func sent(notes: Bool = false, weights: Bool = false, ids: [String] = ["r-a", "r-b"]) throws -> SharedProgramme {
        try SharedProgramme(data: SharedProgramme(name: "Two days", routineIDs: ids, in: sender(), notes: notes, weights: weights).data())
    }

    // MARK: Sending

    func testNotesAndWeightsStayBehindUnlessAskedFor() throws {
        let data = try SharedProgramme(name: "Two days", routineIDs: ["r-a", "r-b"], in: sender()).data()
        let text = String(decoding: data, as: UTF8.self)
        for private_ in ["knee", "Belt", "After work", "225"] { XCTAssertFalse(text.contains(private_), private_) }
        let got = try SharedProgramme(data: data)
        XCTAssertEqual(got.routines[0].items[0].sets[1], SetTarget(reps: 5))
        XCTAssertEqual(got.routines[1].items[0].sets[0].pct, 80)
        XCTAssertEqual(got.days, ["mon": "r-a"])

        let all = try sent(notes: true, weights: true)
        XCTAssertEqual(all.routines[0].items[0].sets[1].weight, 225)
        XCTAssertEqual(all.routines[0].items[0].note, "Belt")
        XCTAssertEqual(all.exercises.first?.notes, "Left knee")
        XCTAssertTrue(SharedProgramme.holds(routineIDs: ["r-a"], in: sender()) == (true, true))
        XCTAssertTrue(SharedProgramme.holds(routineIDs: ["r-b"], in: sender()) == (false, false))
    }

    func testOnlyTheExercisesOfTheChosenRoutinesGo() throws {
        let got = try sent(ids: ["r-b"])
        XCTAssertEqual(got.exercises.map(\.name), ["Overhead Press", "Dumbbell Curl"])
        XCTAssertEqual(got.days, [:])
    }

    func testTheFileNameHoldsNoPath() {
        let name = SharedProgramme(name: "../Push / Pull: 5x5", routineIDs: [], in: sender()).fileName
        XCTAssertEqual(name, "Push Pull 5x5.aegisprogramme")
        XCTAssertEqual(SharedProgramme(name: "//", routineIDs: [], in: sender()).fileName, "Programme.aegisprogramme")
    }

    // MARK: Reading

    private func failure(_ text: String) -> SharedProgramme.Failure? {
        do { _ = try SharedProgramme(data: Data(text.utf8)); return nil } catch { return error as? SharedProgramme.Failure }
    }

    func testWhatIsNotAProgrammeIsRefusedInWords() {
        XCTAssertEqual(failure("not json"), .unreadable)
        XCTAssertEqual(failure(#"{"format":"other","version":1}"#), .unreadable)
        XCTAssertEqual(failure(#"{"format":"aegis-programme","version":2,"later":true}"#), .newer)
        XCTAssertEqual(failure(#"{"format":"aegis-programme","version":1,"exercises":[],"routines":[]}"#), .empty)
    }

    func testAStrangeFileIsCutToWhatTheServerTakes() throws {
        let sets = (0..<50).map { _ in #"{"reps_min":9000,"reps_max":-4,"weight_rule":"fixed","weight":99999,"unit":"lb"}"# }.joined(separator: ",")
        let long = String(repeating: "é", count: 500)
        let got = try SharedProgramme(data: Data("""
            {"format":"aegis-programme","version":1,
             "exercises":[{"id":"x","name":"Cu\\u202Erl\\n\\u0000 \(long)","equipment":"rocket"}],
             "routines":[{"id":"a","name":"Day","items":[
               {"exercise_id":"x","rest_s":999999,"sets":[\(sets)]},{"exercise_id":"missing","sets":[]}]},
               {"id":"a","name":"Twice","items":[{"exercise_id":"x","sets":[]}]}],
             "days":{"someday":"a","fri":"a","sat":"z"}}
            """.utf8))
        let exercise = try XCTUnwrap(got.exercises.first)
        XCTAssertTrue(exercise.name.hasPrefix("Curl é"))
        XCTAssertLessThanOrEqual(exercise.name.utf8.count, 120)
        XCTAssertEqual(exercise.equipment, .other)
        XCTAssertEqual(got.routines.count, 1)
        let item = try XCTUnwrap(got.routines[0].items.first)
        XCTAssertEqual(got.routines[0].items.count, 1)
        XCTAssertEqual(item.restS, 3600)
        XCTAssertEqual(item.sets.count, 20)
        XCTAssertEqual(item.sets[0], SetTarget(repsMin: 0, repsMax: 1000))
        XCTAssertEqual(got.days, ["fri": "a"])
    }

    // MARK: Adding

    private func receiver(_ exercises: [Exercise] = [], routines: [Routine] = [], schedule: Schedule? = nil) throws -> TrainingModel {
        let store = try TrainingStore()
        try store.load(exercises: exercises, routines: routines, schedule: schedule)
        return TrainingModel(store: store, now: { Fixture.at(2) })
    }

    func testAnEmptyStoreTakesTheWholeProgrammeAndQueuesIt() throws {
        let model = try receiver()
        model.receive(.success(try sent()))
        XCTAssertEqual(model.route, .received)
        XCTAssertTrue(model.snapshot.routines.isEmpty, "nothing is added before the owner says so")
        XCTAssertTrue(model.addReceived(routineIDs: ["r-a", "r-b"], placement: .instead))
        let now = model.snapshot
        let rotation = Programme.rotation(in: now)
        XCTAssertEqual(rotation.map(\.name), ["Lower", "Upper"])
        XCTAssertFalse(rotation.contains { $0.id == "r-a" }, "ids are the receiver's own")
        XCTAssertEqual(now.schedule.pins, ["mon": rotation[0].id])
        XCTAssertEqual(Set(now.exercises.map(\.name)), ["Back Squat", "Plank", "Overhead Press", "Dumbbell Curl"])
        XCTAssertTrue(rotation.flatMap(\.items).allSatisfy { now.exercise($0.exerciseID) != nil })
        XCTAssertEqual(try model.store.outbox().map(\.type), [.exercise, .exercise, .exercise, .exercise, .routine, .routine, .schedule])
        XCTAssertNil(model.received)
        XCTAssertEqual(model.path, [.programme])
        XCTAssertTrue(model.programmeChanges.isEmpty)
    }

    func testTheReceiversOwnExercisesAreUsedByNameAndKeptAsTheyAre() throws {
        let squat = Exercise(id: "mine", name: "back-squat", equipment: .barbell, step: 10, stepUnit: .lb, notes: "Mine", archived: true)
        // The same name, but counted in reps: not the same exercise.
        let plank = Exercise(id: "reps", name: "Plank")
        let model = try receiver([squat, plank])
        model.receive(.success(try sent()))
        model.addReceived(routineIDs: ["r-a"], placement: .after)
        let items = try XCTUnwrap(model.snapshot.routines.first).items
        XCTAssertEqual(items[0].exerciseID, "mine")
        XCTAssertNotEqual(items[1].exerciseID, "reps")
        let mine = try XCTUnwrap(model.snapshot.exercise("mine"))
        XCTAssertEqual(mine.notes, "Mine")
        XCTAssertEqual(mine.step, 10)
        XCTAssertFalse(mine.archived)
        XCTAssertEqual(model.snapshot.exercises.count, 3)
    }

    func testAStandardMovementIsAdoptedUnderItsId() throws {
        let model = try receiver()
        try model.store.saveCatalog([CatalogEntry(exercise: Exercise(id: "std-press", name: "Overhead press", equipment: .barbell))], rev: 1)
        model.reload()
        let programme = try sent(ids: ["r-b"])
        XCTAssertEqual(ProgrammeArrival(programme, in: model.snapshot).movements["ex-press"]?.origin, .standard)
        model.receive(.success(programme))
        model.addReceived(routineIDs: ["r-b"], placement: .aside)
        XCTAssertEqual(model.snapshot.routines.first?.items.first?.exerciseID, "std-press")
        XCTAssertEqual(model.snapshot.schedule.rotation, [])
    }

    func testReplacingTheRotationKeepsTheOldRoutines() throws {
        let old = Routine(id: "old", name: "Upper", items: [])
        let model = try receiver(routines: [old], schedule: Schedule(rotation: ["old"], pins: ["mon": "old", "fri": "old"]))
        model.receive(.success(try sent()))
        model.addReceived(routineIDs: ["r-b"], placement: .instead)
        XCTAssertEqual(Programme.rotation(in: model.snapshot).map(\.name), ["Upper (2)"])
        XCTAssertEqual(model.snapshot.schedule.pins, [:])
        XCTAssertEqual(model.snapshot.routine("old"), old)
    }

    func testOpeningItAgainSaysWhatIsHereAlready() throws {
        let model = try receiver()
        let programme = try sent()
        model.receive(.success(programme))
        model.addReceived(routineIDs: ["r-a"], placement: .after)
        XCTAssertEqual(ProgrammeArrival(programme, in: model.snapshot).alreadyHere, ["r-a"])
    }

    func testAFullRotationTakesNoMore() throws {
        let routines = (0..<30).map { Routine(id: "\($0)", name: "Day \($0)") }
        let model = try receiver(routines: routines, schedule: Schedule(rotation: routines.map(\.id)))
        model.receive(.success(try sent()))
        XCTAssertFalse(model.addReceived(routineIDs: ["r-a"], placement: .after))
        XCTAssertEqual(model.snapshot.routines.count, 30)
        XCTAssertTrue(model.addReceived(routineIDs: ["r-a"], placement: .aside))
    }

    func testAFileIsWrittenReadAndTakenFromTheInbox() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try sent().write(in: folder.appendingPathComponent("Inbox"))
        XCTAssertTrue(SharedProgramme.isProgramme(url))
        XCTAssertEqual(try SharedProgramme.read(url).get().name, "Two days")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(SharedProgramme.read(url), .failure(.unreadable))
    }

    func testThePageShowsTheProgrammeAndNoneOfItsTextAsMarkup() throws {
        let squat = Exercise(id: "x", name: "Squat <script>alert(1)</script>")
        let routine = Routine(id: "r", name: "Legs & \"back\"", items: [RoutineItem(exerciseID: "x", sets: [SetTarget(reps: 5)])])
        let data = try SharedProgramme(
            name: "<img src=x>", routineIDs: ["r"], in: TrainingSnapshot(exercises: [squat], routines: [routine])).data()
        let page = ProgrammePage.html(of: data)
        XCTAssertTrue(page.contains("Squat &lt;script&gt;alert(1)&lt;/script&gt;"))
        XCTAssertTrue(page.contains("Legs &amp; &quot;back&quot;"))
        XCTAssertFalse(page.contains("<script") || page.contains("<img"))
        XCTAssertTrue(ProgrammePage.html(of: Data("no".utf8)).contains("could not be read"))
    }
}
