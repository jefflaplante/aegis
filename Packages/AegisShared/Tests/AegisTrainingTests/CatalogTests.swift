import Foundation
import XCTest
@testable import AegisTraining

/// The standard movements in the picker: how the owner's exercises are
/// ranked, which catalog entries are offered under them, how the catalog
/// arrives in a sync, and what picking an entry does. Every figure here
/// is invented.
final class CatalogTests: XCTestCase {
    private static func entry(
        _ name: String, _ equipment: Equipment = .barbell, muscles: [String] = [], aliases: [String] = [],
        kind: ExerciseKind = .weightReps
    ) -> CatalogEntry {
        let key = ExerciseSearch.nameKey(name)
        return CatalogEntry(
            exercise: Exercise(
                id: "cat-\(key)", name: name, equipment: equipment, muscles: muscles, kind: kind, defaultRestS: 120, step: 5,
                stepUnit: .lb, barWeight: equipment == .barbell ? 45 : nil, barUnit: equipment == .barbell ? .lb : nil,
                sourceRef: "catalog:\(key)", updatedAt: ""),
            aliases: aliases)
    }

    private static let bench = entry("Bench Press", muscles: ["chest", "triceps"], aliases: ["flat bench"])
    private static let incline = entry("Incline Bench Press", muscles: ["chest", "shoulders"], aliases: ["incline barbell"])
    private static let pushUp = entry("Push-Up", .bodyweight, muscles: ["chest"], aliases: ["press up", "pushup"], kind: .bodyweightLoad)
    private static let ohp = entry("Overhead Press", muscles: ["shoulders"], aliases: ["ohp", "military press"])
    private static let rdl = entry("Romanian Deadlift", muscles: ["hamstrings", "glutes"], aliases: ["rdl"])
    private static let dbRDL = entry("Dumbbell Romanian Deadlift", .dumbbell, muscles: ["hamstrings"], aliases: ["db rdl"])
    private static let pullUp = entry("Pull-Up", .bodyweight, muscles: ["back", "biceps"], aliases: ["pullup"], kind: .bodyweightLoad)
    private static let squat = entry("Back Squat", muscles: ["quads", "glutes"], aliases: ["squat"])
    private static let front = entry("Front Squat", muscles: ["quads", "glutes"])
    private static let catalog = [bench, incline, pushUp, ohp, rdl, dbRDL, pullUp, squat, front]

    private func names(_ entries: [CatalogEntry]) -> [String] { entries.map(\.name) }

    // MARK: The owner's exercises, by use

    func testTheOwnersExercisesAreRankedByUseThenRecencyThenName() {
        let now = Fixture.at(30)
        let row = Exercise(id: "ex-row", name: "Barbell Row", equipment: .barbell, muscles: ["back"])
        let dip = Exercise(id: "ex-dip", name: "Dip", equipment: .bodyweight, muscles: ["chest"])
        let old = Exercise(id: "ex-old", name: "Ab Wheel", equipment: .other, muscles: ["core"])
        let never = Exercise(id: "ex-never", name: "Arnold Press", equipment: .dumbbell, muscles: ["shoulders"])
        // Squat in three sessions, press and curl in two each (curl the
        // more recently), row in one. The ab wheel was last done in
        // November: outside the 90 days, so it counts for nothing, but it
        // was still done more recently than what was never done.
        let sessions = [
            Fixture.session("s-nov", day: 10),
            Fixture.session("s1", day: 2), Fixture.session("s2", day: 9), Fixture.session("s3", day: 16),
            Fixture.session("s4", day: 23),
        ].map { session -> SessionRecord in
            guard session.id == "s-nov" else { return session }
            var early = session
            early.startedAt = Fixture.stamp(Fixture.at(10, month: 11).addingTimeInterval(-365 * 24 * 3600))
            return early
        }
        let sets = [
            Fixture.set("a1", session: "s-nov", day: 10, exercise: old, weight: 0, reps: 10),
            Fixture.set("b1", session: "s1", day: 2, weight: 185, reps: 5),
            // Two sets in one session are one use.
            Fixture.set("b2", session: "s1", day: 2, ord: 2, weight: 185, reps: 5),
            Fixture.set("b3", session: "s1", day: 2, exercise: Fixture.press, weight: 95, reps: 5),
            Fixture.set("c1", session: "s2", day: 9, weight: 185, reps: 5),
            Fixture.set("c2", session: "s2", day: 9, exercise: Fixture.press, weight: 95, reps: 5),
            Fixture.set("c3", session: "s2", day: 9, exercise: Fixture.curl, weight: 25, reps: 10),
            Fixture.set("d1", session: "s3", day: 16, weight: 190, reps: 5),
            Fixture.set("d2", session: "s3", day: 16, exercise: row, weight: 135, reps: 8),
            Fixture.set("e1", session: "s4", day: 23, exercise: Fixture.curl, weight: 25, reps: 10),
        ]
        let snapshot = TrainingSnapshot(
            exercises: [never, old, dip, row, Fixture.curl, Fixture.press, Fixture.squat], sessions: sessions, sets: sets)

        XCTAssertEqual(
            ExerciseSearch.owned("", in: snapshot, now: now).map(\.name),
            ["Back Squat", "Dumbbell Curl", "Overhead Press", "Barbell Row", "Ab Wheel", "Arnold Press", "Dip"])

        let use = ExerciseSearch.use(in: snapshot, now: now)
        XCTAssertEqual(use[Fixture.squat.id]?.sessions, 3)
        XCTAssertEqual(use[old.id]?.sessions, 0)
        XCTAssertNil(use[never.id])
    }

    func testAQueryPutsANameThatStartsWithItsFirstWordFirst() {
        let now = Fixture.at(30)
        let press = Exercise(id: "ex-leg-press", name: "Leg Press", equipment: .machine, muscles: ["quads"])
        let pressDown = Exercise(id: "ex-pressdown", name: "Pressdown", equipment: .cable, muscles: ["triceps"])
        let sets = [
            Fixture.set("a", session: "s1", day: 2, exercise: press, weight: 270, reps: 10),
            Fixture.set("b", session: "s2", day: 9, exercise: press, weight: 270, reps: 10),
            Fixture.set("c", session: "s2", day: 9, exercise: Fixture.press, weight: 95, reps: 5),
        ]
        let snapshot = TrainingSnapshot(
            exercises: [press, Fixture.press, pressDown, Fixture.squat],
            sessions: [Fixture.session("s1", day: 2), Fixture.session("s2", day: 9)], sets: sets)
        // "Pressdown" was never done, but its name starts with the word;
        // the other two follow by use.
        XCTAssertEqual(
            ExerciseSearch.owned("press", in: snapshot, now: now).map(\.name), ["Pressdown", "Leg Press", "Overhead Press"])
        // Muscles and equipment are still searched.
        XCTAssertEqual(ExerciseSearch.owned("quads", in: snapshot, now: now).map(\.name), ["Leg Press"])
        XCTAssertEqual(ExerciseSearch.owned("zz", in: snapshot, now: now), [])
    }

    func testArchivedExercisesComeLastAndThePickerLeavesThemOut() {
        var gone = Fixture.squat
        gone.archived = true
        let snapshot = TrainingSnapshot(
            exercises: [gone, Fixture.press], sessions: [Fixture.session("s1", day: 2)],
            sets: [Fixture.set("a", session: "s1", day: 2, weight: 185, reps: 5)])
        XCTAssertEqual(ExerciseSearch.owned("", in: snapshot, now: Fixture.at(3)).map(\.name), ["Overhead Press", "Back Squat"])
        XCTAssertEqual(ExerciseSearch.owned("", in: snapshot, archived: false, now: Fixture.at(3)).map(\.name), ["Overhead Press"])
    }

    // MARK: Standard movements

    func testNamesAreFoldedToLettersAndDigits() {
        XCTAssertEqual(ExerciseSearch.nameKey("Pull-Up"), "pullup")
        XCTAssertEqual(ExerciseSearch.nameKey("pull up"), "pullup")
        XCTAssertEqual(ExerciseSearch.nameKey("  PULLUP "), "pullup")
        XCTAssertEqual(ExerciseSearch.nameKey("Farmer's Carry (2 x 20 m)"), "farmerscarry2x20m")
        XCTAssertEqual(ExerciseSearch.words("Close-Grip Bench Press"), ["close", "grip", "bench", "press"])
    }

    func testAnEntryTheOwnerAlreadyHasIsHidden() {
        // The same id (it was picked before), and the same name folded:
        // an import called it "Pull Up", "BENCH PRESS" and so on.
        let picked = Self.front.adopted
        let imported = Exercise(id: "ex-imp-1", name: "pull up", equipment: .bodyweight)
        let shouting = Exercise(id: "ex-imp-2", name: "BENCH-PRESS", equipment: .barbell)
        var archived = Exercise(id: "ex-imp-3", name: "Overhead Press", equipment: .barbell)
        archived.archived = true
        let snapshot = TrainingSnapshot(exercises: [picked, imported, shouting, archived], catalog: Self.catalog)

        let offered = names(ExerciseSearch.standard("", in: snapshot, limit: 99))
        XCTAssertEqual(Set(offered), ["Incline Bench Press", "Push-Up", "Romanian Deadlift", "Dumbbell Romanian Deadlift", "Back Squat"])
        XCTAssertEqual(names(ExerciseSearch.standard("pull", in: snapshot)), [])
        XCTAssertEqual(names(ExerciseSearch.standard("bench", in: snapshot)), ["Incline Bench Press"])
        // A name that only looks alike is another movement.
        XCTAssertEqual(names(ExerciseSearch.standard("squat", in: snapshot)), ["Back Squat"])
    }

    func testTheCatalogIsSearchedByNameAndByAlias() {
        let snapshot = TrainingSnapshot(catalog: Self.catalog)
        // An alias finds its movement, and the movement whose alias has
        // the word too.
        XCTAssertEqual(names(ExerciseSearch.standard("rdl", in: snapshot)), ["Romanian Deadlift", "Dumbbell Romanian Deadlift"])
        XCTAssertEqual(names(ExerciseSearch.standard("RDL ", in: snapshot)), ["Romanian Deadlift", "Dumbbell Romanian Deadlift"])
        XCTAssertEqual(names(ExerciseSearch.standard("ohp", in: snapshot)), ["Overhead Press"])
        // Every word must start a word of one name: "rom dead" does,
        // "rom squat" does not, and "ead" starts nothing.
        XCTAssertEqual(names(ExerciseSearch.standard("rom dead", in: snapshot)), ["Romanian Deadlift", "Dumbbell Romanian Deadlift"])
        XCTAssertEqual(names(ExerciseSearch.standard("rom squat", in: snapshot)), [])
        XCTAssertEqual(names(ExerciseSearch.standard("ead", in: snapshot)), [])
        // Found by name before found by an alias, each in catalog order:
        // "Push-Up" is a "press up".
        XCTAssertEqual(
            names(ExerciseSearch.standard("press", in: snapshot)),
            ["Bench Press", "Incline Bench Press", "Overhead Press", "Push-Up"])
        XCTAssertEqual(names(ExerciseSearch.standard("pull-up", in: snapshot)), ["Pull-Up"])
        // No catalog (an older server): nothing is offered.
        XCTAssertEqual(ExerciseSearch.standard("press", in: TrainingSnapshot()), [])
    }

    func testWithNoQueryAFewAreOfferedTheUncoveredMusclesFirst() {
        let snapshot = TrainingSnapshot(exercises: [Fixture.squat], catalog: Self.catalog)
        // One of each main muscle in catalog order, then the next of each.
        // "Back Squat" is the owner's already.
        XCTAssertEqual(
            names(ExerciseSearch.standard("", in: snapshot, limit: 6)),
            ["Bench Press", "Overhead Press", "Romanian Deadlift", "Pull-Up", "Front Squat", "Incline Bench Press"])
        XCTAssertEqual(ExerciseSearch.standard("", in: snapshot, limit: 3).count, 3)
        // The session already works chest and hamstrings: those wait.
        XCTAssertEqual(
            names(ExerciseSearch.standard("", in: snapshot, covered: ["chest", "hamstrings"], limit: 4)),
            ["Overhead Press", "Pull-Up", "Front Squat", "Bench Press"])
        let chest = Exercise(id: "ex-fly", name: "Cable Fly", equipment: .cable, muscles: ["chest", "shoulders"])
        XCTAssertEqual(
            ExerciseSearch.mainMuscles(of: [chest.id, "ex-unknown"], in: TrainingSnapshot(exercises: [chest])), ["chest"])
    }

    func testTheStartWeightLine() {
        let start = StartWeight(
            catalogID: Self.incline.id, weight: 145, unit: .lb, fromExerciseID: "ex-bench", fromName: "Bench Press", fromWeight: 185)
        XCTAssertEqual(start.line, "Start 145 lb · from Bench Press 185")
        XCTAssertEqual(StartWeight(catalogID: "x", weight: 42.5, unit: .kg).line, "Start 42.5 kg")
        let snapshot = TrainingSnapshot(catalog: Self.catalog, starts: [start])
        XCTAssertEqual(ExerciseSearch.start(for: Self.incline.id, in: snapshot), start)
        XCTAssertNil(ExerciseSearch.start(for: Self.bench.id, in: snapshot))
    }

    // MARK: The sync answer

    func testAnAnswerWithTheCatalogIsRead() throws {
        let data = Data("""
            {"store":"s","acked":[],"refused":[],"programme_rev":3,"catalog_rev":2,
             "catalog":[
               {"id":"cat-1","name":"Romanian Deadlift","equipment":"barbell","muscles":["hamstrings","glutes"],
                "kind":"weight_reps","per_side":false,"default_rest_s":120,"step":5,"step_unit":"lb","bar_weight":45,
                "bar_unit":"lb","notes":"","archived":false,"source_ref":"catalog:romaniandeadlift","updated_at":"",
                "aliases":["rdl"]},
               {"id":"cat-2","name":"Side Plank","equipment":"bodyweight","muscles":["core"],"kind":"timed","per_side":true,
                "default_rest_s":45,"step":0,"step_unit":"lb","bar_unit":"lb","source_ref":"catalog:sideplank","aliases":[],
                "something_new":7},
               {"id":"","name":"No id"},
               {"id":"cat-4","name":""}
             ],
             "starts":[
               {"catalog_id":"cat-1","weight":145,"unit":"lb","from_exercise_id":"ex-dl","from_name":"Deadlift","from_weight":185},
               {"catalog_id":"cat-9","weight":0,"unit":"lb"},
               {"weight":20}
             ]}
            """.utf8)
        let answer = try XCTUnwrap(SyncAnswer.decode(data))
        XCTAssertEqual(answer.catalogRev, 2)
        let catalog = try XCTUnwrap(answer.catalog)
        XCTAssertEqual(catalog.map(\.id), ["cat-1", "cat-2"])
        XCTAssertEqual(catalog[0].aliases, ["rdl"])
        XCTAssertEqual(catalog[0].exercise, Exercise(
            id: "cat-1", name: "Romanian Deadlift", equipment: .barbell, muscles: ["hamstrings", "glutes"], kind: .weightReps,
            perSide: false, defaultRestS: 120, step: 5, stepUnit: .lb, barWeight: 45, barUnit: .lb,
            sourceRef: "catalog:romaniandeadlift", updatedAt: ""))
        // "None" written as zero: no step, no bar, and no unit for them.
        XCTAssertEqual(catalog[1].exercise.kind, .timed)
        XCTAssertTrue(catalog[1].exercise.perSide)
        XCTAssertNil(catalog[1].exercise.step)
        XCTAssertNil(catalog[1].exercise.stepUnit)
        XCTAssertNil(catalog[1].exercise.barWeight)
        XCTAssertNil(catalog[1].exercise.barUnit)
        XCTAssertEqual(catalog[1].aliases, [])
        XCTAssertEqual(answer.starts, [
            StartWeight(catalogID: "cat-1", weight: 145, unit: .lb, fromExerciseID: "ex-dl", fromName: "Deadlift", fromWeight: 185),
        ])
    }

    func testAnAnswerWithoutTheCatalogIsRead() throws {
        // An older server: none of the three.
        let old = try XCTUnwrap(SyncAnswer.decode(Data(#"{"store":"s","acked":["a"],"refused":[],"programme_rev":3}"#.utf8)))
        XCTAssertNil(old.catalogRev)
        XCTAssertNil(old.catalog)
        XCTAssertNil(old.starts)
        XCTAssertEqual(old.acked, ["a"])
        // This device's revision is the server's, and nothing is suggested.
        let same = try XCTUnwrap(SyncAnswer.decode(Data(#"{"store":"s","acked":[],"refused":[],"programme_rev":3,"catalog_rev":2}"#.utf8)))
        XCTAssertEqual(same.catalogRev, 2)
        XCTAssertNil(same.catalog)
        XCTAssertNil(same.starts)
    }

    // MARK: The sync

    private static func wire(_ entry: CatalogEntry) -> [String: Any] {
        var object = SyncRecordBody.object(entry.exercise, type: .exercise) ?? [:]
        object["type"] = nil
        object["aliases"] = entry.aliases
        return object
    }

    private func engine(_ store: TrainingStore, _ server: FakeServer) -> TrainingSync {
        TrainingSync(store: store, transport: server, device: "phone", autoRetry: false, now: { Fixture.at(2, 20) })
    }

    func testTheCatalogComesWithASyncAndIsKept() async throws {
        let store = try TrainingStore()
        let server = FakeServer()
        server.catalogRev = 1
        server.catalog = [Self.bench, Self.incline, Self.rdl].map(Self.wire)
        server.starts = [[
            "catalog_id": Self.incline.id, "weight": 145.0, "unit": "lb", "from_exercise_id": "ex-bench", "from_name": "Bench Press",
            "from_weight": 185.0,
        ]]
        XCTAssertEqual(try store.catalogRev(), 0)

        await engine(store, server).sync()
        XCTAssertEqual(server.catalogRevs, [0])
        XCTAssertEqual(try store.catalogRev(), 1)
        var snapshot = try store.snapshot()
        XCTAssertEqual(snapshot.catalog, [Self.bench, Self.incline, Self.rdl])
        XCTAssertEqual(snapshot.starts.map(\.catalogID), [Self.incline.id])
        XCTAssertEqual(snapshot.starts.first?.line, "Start 145 lb · from Bench Press 185")
        // They are the server's: nothing of them waits to be sent, and
        // none is an exercise of the owner's.
        XCTAssertEqual(try store.outbox().count, 0)
        XCTAssertEqual(snapshot.exercises, [])

        // The next sync names the revision held and is sent no catalog.
        // The start weights come every time: none sent is none.
        server.starts = []
        await engine(store, server).sync()
        XCTAssertEqual(server.catalogRevs, [0, 1])
        snapshot = try store.snapshot()
        XCTAssertEqual(snapshot.catalog.count, 3)
        XCTAssertEqual(snapshot.starts, [])

        // A new revision replaces the catalog.
        server.catalogRev = 2
        server.catalog = [Self.squat].map(Self.wire)
        await engine(store, server).sync()
        XCTAssertEqual(try store.catalogRev(), 2)
        XCTAssertEqual(try store.snapshot().catalog, [Self.squat])
    }

    func testAnOlderServerLeavesWhatIsHere() async throws {
        let store = try TrainingStore()
        let start = StartWeight(catalogID: Self.incline.id, weight: 145, fromName: "Bench Press", fromWeight: 185)
        try store.saveCatalog([Self.bench, Self.incline], rev: 1, starts: [start])
        try store.save(Fixture.squat, now: Fixture.at(1))
        let server = FakeServer()

        let run = await engine(store, server).sync()
        XCTAssertNil(run.failure)
        XCTAssertEqual(server.catalogRevs, [1])
        XCTAssertEqual(try store.outbox().count, 0)
        let snapshot = try store.snapshot()
        XCTAssertEqual(snapshot.catalog, [Self.bench, Self.incline])
        XCTAssertEqual(snapshot.starts, [start])
        XCTAssertEqual(try store.catalogRev(), 1)
    }

    func testAnotherStoreIsAskedForItsCatalog() async throws {
        let store = try TrainingStore()
        let server = FakeServer()
        server.catalogRev = 1
        server.catalog = [Self.bench].map(Self.wire)
        await engine(store, server).sync()
        XCTAssertEqual(try store.catalogRev(), 1)

        // A restore: the same revision number may be another list.
        server.storeID = "store-2"
        server.catalog = [Self.squat].map(Self.wire)
        await engine(store, server).sync()
        XCTAssertEqual(server.catalogRevs.last, 0)
        XCTAssertEqual(try store.snapshot().catalog, [Self.squat])
    }

    // MARK: Picking an entry

    @MainActor
    func testPickingAnEntryMakesItTheOwnersExerciseAndSendsIt() async throws {
        let store = try TrainingStore()
        try store.saveCatalog([Self.bench, Self.rdl], rev: 1)
        let model = TrainingModel(store: store, now: { Fixture.at(2, 18) })
        XCTAssertEqual(ExerciseSearch.standard("rdl", in: model.snapshot).map(\.id), [Self.rdl.id])

        let exercise = try XCTUnwrap(model.adopt(Self.rdl))
        XCTAssertNil(model.problem)
        // The entry's own id and figures, so two devices make one exercise.
        var expected = Self.rdl.exercise
        expected.updatedAt = Fixture.stamp(Fixture.at(2, 18))
        XCTAssertEqual(TrainingTime.date(exercise.updatedAt), Fixture.at(2, 18))
        expected.updatedAt = exercise.updatedAt
        XCTAssertEqual(exercise, expected)
        XCTAssertEqual(exercise.sourceRef, "catalog:romaniandeadlift")
        XCTAssertEqual(model.snapshot.exercises, [exercise])
        // Queued like any new exercise, and no longer offered.
        XCTAssertEqual(try store.outbox().map(\.recordID), [Self.rdl.id])
        XCTAssertEqual(try store.outbox().map(\.type), [.exercise])
        XCTAssertEqual(ExerciseSearch.standard("rdl", in: model.snapshot), [])
        XCTAssertEqual(ExerciseSearch.standard("", in: model.snapshot).map(\.id), [Self.bench.id])

        // Picked again (a second tap): the same exercise, nothing new queued.
        XCTAssertEqual(model.adopt(Self.rdl), exercise)
        XCTAssertEqual(try store.outbox().count, 1)

        // It goes to the server as an ordinary exercise record.
        let server = FakeServer()
        model.attachSync(server, device: "phone")
        await model.syncNow()
        XCTAssertEqual(try store.outbox().count, 0)
        let sent = try XCTUnwrap(server.exercises[Self.rdl.id])
        XCTAssertEqual(sent["name"] as? String, "Romanian Deadlift")
        XCTAssertEqual(sent["source_ref"] as? String, "catalog:romaniandeadlift")
        XCTAssertEqual(sent["equipment"] as? String, "barbell")
        XCTAssertEqual(sent["muscles"] as? [String], ["hamstrings", "glutes"])
        XCTAssertEqual(sent["step"] as? Double, 5)
        XCTAssertEqual(sent["bar_weight"] as? Double, 45)
        XCTAssertNil(sent["aliases"])
    }

    @MainActor
    func testAPickedEntryStartsAtTheSuggestedWeight() throws {
        let store = try TrainingStore()
        try store.load(
            exercises: [Fixture.squat], sessions: [Fixture.session("s1", day: 2)],
            sets: [Fixture.set("a", session: "s1", day: 2, weight: 225, reps: 5)])
        try store.saveCatalog([Self.front, Self.incline], rev: 1, starts: [
            StartWeight(catalogID: Self.front.id, weight: 180, unit: .lb, fromExerciseID: Fixture.squat.id, fromName: "Back Squat", fromWeight: 225),
        ])
        let model = TrainingModel(store: store, now: { Fixture.at(9, 18) })
        model.start(nil)

        // Never done, and the server suggests a weight: the sets begin there.
        model.addExercise(try XCTUnwrap(model.adopt(Self.front)))
        let front = try XCTUnwrap(model.plan?.items.first { $0.exerciseID == Self.front.id })
        XCTAssertEqual(front.sets.map(\.weight), [180, 180, 180])
        XCTAssertEqual(front.sets.map(\.unit), [.lb, .lb, .lb])
        XCTAssertEqual(front.sets.map(\.reps), [10, 10, 10])

        // No suggestion: no weight, as before.
        model.addExercise(try XCTUnwrap(model.adopt(Self.incline)))
        let incline = try XCTUnwrap(model.plan?.items.first { $0.exerciseID == Self.incline.id })
        XCTAssertEqual(incline.sets.map(\.weight), [0, 0, 0])

        // An exercise with a history starts from the history, whatever
        // is suggested for it.
        try store.saveCatalog([Self.front], rev: 1, starts: [StartWeight(catalogID: Fixture.squat.id, weight: 100)])
        model.reload()
        model.addExercise(Fixture.squat)
        let squat = try XCTUnwrap(model.plan?.items.first { $0.exerciseID == Fixture.squat.id })
        XCTAssertEqual(squat.sets.map(\.weight), [225, 225, 225])
    }

    // MARK: The demo

    func testTheDemoHasACatalogAndStartWeights() throws {
        let store = try TrainingStore()
        try TrainingDemo.load(into: store, now: Fixture.at(30), calendar: Fixture.utc)
        let snapshot = try store.snapshot()
        XCTAssertEqual(snapshot.catalog.count, 40)
        XCTAssertEqual(Set(snapshot.catalog.map(\.id)).count, 40)
        XCTAssertEqual(try store.outbox().count, 0)
        // The demo's own exercises are not offered twice: twelve of its
        // thirteen are standard movements.
        let offered = ExerciseSearch.standard("", in: snapshot, limit: 99)
        XCTAssertEqual(offered.count, 28)
        XCTAssertFalse(offered.contains { $0.name == "Bench Press" })
        XCTAssertEqual(ExerciseSearch.standard("", in: snapshot).count, 12)
        // A start weight for a movement never done, four fifths of the
        // last working weight of a like exercise, on the movement's step.
        XCTAssertEqual(Set(snapshot.starts.map(\.fromName)), ["Bench Press", "Back Squat", "Dumbbell Curl"])
        for start in snapshot.starts {
            let entry = try XCTUnwrap(snapshot.catalog.first { $0.id == start.catalogID })
            XCTAssertNil(snapshot.exercise(entry.id))
            XCTAssertGreaterThan(start.weight, 0)
            XCTAssertLessThanOrEqual(start.weight, start.fromWeight * 0.8)
            XCTAssertGreaterThan(start.weight, start.fromWeight * 0.8 - (entry.exercise.step ?? 5))
            XCTAssertEqual((start.weight / (entry.exercise.step ?? 5)).rounded(), start.weight / (entry.exercise.step ?? 5))
            XCTAssertTrue(start.line.hasPrefix("Start "))
        }
        XCTAssertEqual(ExerciseSearch.standard("rdl", in: snapshot).map(\.name), ["Dumbbell Romanian Deadlift"])
    }
}
