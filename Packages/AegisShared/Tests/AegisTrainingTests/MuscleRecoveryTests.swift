import AegisAnatomy
import XCTest
@testable import AegisTraining

/// The figures are those of reps' own recovery_test.go.
final class MuscleRecoveryTests: XCTestCase {
    private let now = Fixture.at(20, 12)
    private let bench = Exercise(id: "bench", name: "Bench", muscles: ["Pecs", "triceps", "chest"])
    private let squat = Exercise(id: "squat", name: "Squat", muscles: ["quads", "glutes"])
    private let curl = Exercise(id: "curl", name: "Barbell Curl (imported)")
    private let odd = Exercise(id: "odd", name: "Zercher Thing")

    private struct Block {
        var exercise: String, ago: Double, sets: Int, kind = SetKind.work, rpe: Double? = nil, reps: Int? = 8, timed = true
    }

    private func snapshot(_ blocks: [Block]) -> TrainingSnapshot {
        var sessions: [SessionRecord] = [], sets: [SetRecord] = []
        for (index, block) in blocks.enumerated() {
            let at = Fixture.stamp(now.addingTimeInterval(-block.ago * 3600))
            sessions.append(SessionRecord(id: "s\(index)", startedAt: at, endedAt: at))
            sets += (0..<block.sets).map {
                SetRecord(
                    id: "s\(index)-\($0)", sessionID: "s\(index)", exerciseID: block.exercise, ord: $0 + 1, kind: block.kind, weight: 100,
                    reps: block.reps, rpe: block.rpe, doneAt: block.timed ? at : nil)
            }
        }
        return TrainingSnapshot(
            exercises: [bench, squat, curl, odd], sessions: sessions, sets: sets,
            catalog: [CatalogEntry(exercise: Exercise(name: "Curl", muscles: ["triceps"])), CatalogEntry(exercise: Exercise(name: "Barbell Curl", muscles: ["biceps", "forearms"]))])
    }

    private func hours(_ group: String, _ blocks: Block...) -> Double? {
        MuscleRecovery(snapshot(blocks), now: now).muscle(group)?.hoursLeft
    }

    func testTheTimesAreTheServers() throws {
        for (exercise, group, sets, want) in [
            ("bench", "chest", 3, 22.2), ("bench", "chest", 6, 36.2), ("bench", "chest", 12, 50.2), ("squat", "quads", 3, 33.3),
            ("squat", "quads", 6, 54.3), ("squat", "quads", 12, 75.3), ("bench", "triceps", 6, 22.2), ("curl", "biceps", 6, 36.2),
            ("bench", "chest", 1, 0),
        ] as [(String, String, Int, Double)] {
            XCTAssertEqual(try XCTUnwrap(hours(group, Block(exercise: exercise, ago: 0, sets: sets))), want, accuracy: 0.11, "\(group) \(sets)")
        }
    }

    func testAHarderSetTakesLonger() throws {
        XCTAssertEqual(try XCTUnwrap(hours("chest", Block(exercise: "bench", ago: 0, sets: 4, rpe: 10))), 14 * log2(5), accuracy: 0.06)
        XCTAssertEqual(try XCTUnwrap(hours("chest", Block(exercise: "bench", ago: 0, sets: 4, rpe: 6))), 14 * log2(3), accuracy: 0.06)
        XCTAssertEqual(try XCTUnwrap(hours("chest", Block(exercise: "bench", ago: 0, sets: 4, kind: .failure))), 14 * log2(5), accuracy: 0.06)
    }

    func testItPassesAndAddsUp() throws {
        XCTAssertEqual(try XCTUnwrap(hours("chest", Block(exercise: "bench", ago: 18.1, sets: 6))), 18.1, accuracy: 0.11)
        XCTAssertGreaterThan(
            try XCTUnwrap(hours("chest", Block(exercise: "bench", ago: 18.1, sets: 6), Block(exercise: "bench", ago: 0, sets: 6))), 37)
        XCTAssertEqual(hours("chest", Block(exercise: "bench", ago: 40, sets: 6)), 0)
        let soon = MuscleRecovery(snapshot([Block(exercise: "bench", ago: 30, sets: 6)]), now: now).muscle("chest")
        XCTAssertEqual(soon?.isNearly, true)
        XCTAssertEqual(soon?.hours, "7 h")
    }

    func testOnlyWhatWasDoneCounts() {
        let found = MuscleRecovery(snapshot([
            Block(exercise: "bench", ago: 1, sets: 5, kind: .warmup), Block(exercise: "bench", ago: 1, sets: 5, reps: nil),
            Block(exercise: "bench", ago: 24 * 60, sets: 5), Block(exercise: "bench", ago: -5, sets: 5), Block(exercise: "odd", ago: 1, sets: 5),
        ]), now: now)
        XCTAssertEqual(found.muscles, [])
        XCTAssertEqual(found.unknown, ["odd"])
        // An imported set has no time of its own: its session's is used.
        XCTAssertEqual(
            hours("chest", Block(exercise: "bench", ago: 5, sets: 6, timed: false)), hours("chest", Block(exercise: "bench", ago: 5, sets: 6)))
    }

    func testARoutineWaitsForWhatItIsFor() throws {
        func routine(_ ids: String...) -> Routine {
            Routine(id: "r", name: "R", rev: 1, items: ids.map { RoutineItem(exerciseID: $0, sets: [SetTarget(reps: 5)]) })
        }
        let log = snapshot([Block(exercise: "bench", ago: 10, sets: 6), Block(exercise: "squat", ago: 10, sets: 6)])
        let recovery = MuscleRecovery(log, now: now)
        // The glutes and triceps only help, so nothing waits for them.
        XCTAssertEqual(recovery.heldUp(routine("bench", "squat"), in: log)?.map(\.group), ["quads", "chest"])
        XCTAssertEqual(RoutineReady(routine("bench", "squat"), recovery, in: log)?.text, "45 h until fully recovered: quads and chest")
        XCTAssertEqual(RoutineReady(routine("bench"), MuscleRecovery(log, now: now.addingTimeInterval(4 * 86400)), in: log)?.text, "Its main muscles are ready")
        XCTAssertNil(recovery.heldUp(routine("curl", "odd"), in: log))
    }

    func testTheWeekStandsBesideTheUsual() throws {
        let this = Block(exercise: "bench", ago: 24, sets: 6)
        func chest(_ blocks: [Block]) throws -> MuscleRecovery.Muscle { try XCTUnwrap(MuscleRecovery(snapshot(blocks), now: now).muscle("chest")) }
        XCTAssertEqual(try chest([this]).weekSets, 6)
        XCTAssertNil(try chest([this]).usualSets)
        // Two weeks of log before this one: averaged over two, not four.
        let before = [this, Block(exercise: "bench", ago: 24 * 10, sets: 4), Block(exercise: "bench", ago: 24 * 21, sets: 8)]
        let found = try chest(before)
        XCTAssertEqual(found.usualSets, 6)
        XCTAssertEqual(found.from, [.init(exerciseID: "bench", sets: 6)])
        XCTAssertEqual(try chest(before + [Block(exercise: "bench", ago: 24 * 60, sets: 20)]).usualSets, 6)
        let quads = try XCTUnwrap(MuscleRecovery(snapshot(before + [Block(exercise: "squat", ago: 24 * 12, sets: 5)]), now: now).muscle("quads"))
        XCTAssertTrue(quads.isReady)
        XCTAssertEqual(quads.weekSets, 0)
        XCTAssertEqual(quads.from, [])
    }

    func testHowFarItIs() throws {
        let half = try XCTUnwrap(MuscleRecovery(snapshot([Block(exercise: "bench", ago: 18.1, sets: 6)]), now: now).muscle("chest"))
        XCTAssertEqual(half.percent, 50)
        XCTAssertEqual(try XCTUnwrap(half.readyAt).timeIntervalSince(now) / 3600, half.hoursLeft, accuracy: 0.06)
    }

    @MainActor
    func testAegisHealthDoesNotShowItAndASetChangesIt() throws {
        let store = try TrainingStore()
        try TrainingDemo.load(into: store)
        let model = TrainingModel(store: store)
        let before = try XCTUnwrap(model.recovery)
        model.start(model.nextRoutine)
        for _ in 0..<6 { model.logSet() }
        XCTAssertNotEqual(model.recovery, before)
        model.syncInApp = true
        XCTAssertNil(model.recovery)
    }

    @MainActor
    func testEveryGroupHasItsPartOfTheFigure() throws {
        let known = Set(try XCTUnwrap(ExerciseGuide.shared).moves.flatMap { $0.main + $0.also })
        for muscle in Set(TrainingDemo.catalog().flatMap(\.exercise.muscles)) {
            XCTAssertNotNil(MuscleTile(group: MuscleRecovery.group(muscle)), muscle)
        }
        for (group, areas) in MuscleTile.areas {
            XCTAssertTrue(known.isSuperset(of: areas), group)
            // Named as the estimate names them, not just alike.
            if !["neck", "hips", "legs"].contains(group) { XCTAssertEqual(Set(areas.map(MuscleRecovery.group)), [group]) }
        }
        XCTAssertNil(MuscleTile(group: "antlers"))
    }

    func testEveryAreaOfTheFigureHasAGroup() throws {
        let groups = Set(TrainingDemo.catalog().flatMap(\.exercise.muscles).map(MuscleRecovery.group)).union(["adductors", "neck", "traps"])
            // The server has no group for the shins: no set loads them.
            .union(["shins"])
        for move in try XCTUnwrap(ExerciseGuide.shared).moves {
            for area in move.main + move.also { XCTAssertTrue(groups.contains(MuscleRecovery.group(area)), area) }
        }
    }
}
