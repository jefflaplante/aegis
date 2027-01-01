import CryptoKit
import XCTest

@testable import AegisTraining

/// A client follows a trainer's programme: added, lifted, brought up to
/// date in place, and sent back. All of it invented.
@MainActor
final class FollowingTests: XCTestCase {
    private let trainer = P256.KeyAgreement.PrivateKey()
    private var key: Data { trainer.publicKey.x963Representation }

    private func day(_ id: String, _ name: String, _ lifts: [(Exercise, Int)]) -> Routine {
        Routine(id: id, name: name, items: lifts.map { RoutineItem(exerciseID: "t-\($0.0.id)", sets: Array(repeating: SetTarget(reps: $0.1), count: 2)) })
    }

    /// The trainer's ids are their own: nothing in common with the client's.
    private func programme(_ version: Int, _ days: [Routine], id: String = "prog", fixed: [String: String] = [:]) throws -> SharedProgramme {
        var exercises = [Fixture.squat, Fixture.press, Fixture.curl, Fixture.plank]
        for i in exercises.indices { exercises[i].id = "t-\(exercises[i].id)" }
        var out = SharedProgramme(
            name: "Base", routineIDs: days.map(\.id),
            in: TrainingSnapshot(exercises: exercises, routines: days, schedule: Schedule(pins: fixed)))
        out.trainer = .init(programmeID: id, version: version, key: key, slot: "slot-\(id)", perWeek: 3, weeks: 12)
        // As it comes out of a file.
        return try SharedProgramme(data: out.data())
    }

    private lazy var first = [day("A", "Day A", [(Fixture.squat, 5), (Fixture.curl, 10)]), day("B", "Day B", [(Fixture.press, 5)])]

    /// A client with a routine and a squat of their own.
    private func client() throws -> (TrainingModel, Clock) {
        let store = try TrainingStore(), clock = Clock()
        try store.load(
            exercises: [Fixture.squat], routines: [Routine(id: "own", name: "My own", items: [RoutineItem(exerciseID: "ex-squat", sets: [SetTarget(reps: 3)])])],
            schedule: Schedule(rotation: ["own"]))
        return (TrainingModel(store: store, now: { clock.now }), clock)
    }

    final class Clock: @unchecked Sendable {
        var now = Fixture.at(2)
        func pass(days: Double) { now += days * 86_400 }
    }

    private func add(_ programme: SharedProgramme, to model: TrainingModel, theirs: Set<String> = [], shares: Bool = true,
                     _ placement: ProgrammeArrival.Placement = .after) -> Bool {
        model.receive(.success(programme))
        return model.addFromTrainer(theirs: theirs, shares: shares, placement: placement)
    }

    private func lift(_ name: String, _ model: TrainingModel, _ clock: Clock) throws {
        model.start(try XCTUnwrap(model.snapshot.routines.first { $0.name == name }))
        for _ in 0..<3 { model.logSet() }
        clock.now += 1800
        model.finish()
        model.commitFinish()
        clock.pass(days: 1)
    }

    private func routine(_ name: String, _ model: TrainingModel) throws -> Routine {
        try XCTUnwrap(model.snapshot.routines.first { $0.name == name && !$0.archived })
    }

    private func arrival(_ programme: SharedProgramme, _ model: TrainingModel) throws -> TrainerArrival {
        try XCTUnwrap(TrainerArrival(programme, links: model.trainers, in: model.snapshot))
    }

    // MARK: Adding

    func testAddingKeepsTheOwnersAndUsesTheirExercise() throws {
        let (model, _) = try client()
        XCTAssertTrue(add(try programme(1, first, fixed: ["mon": "A"]), to: model))
        XCTAssertEqual(Programme.rotation(in: model.snapshot).map(\.name), ["My own", "Day A", "Day B"])
        XCTAssertEqual(try routine("Day A", model).items[0].exerciseID, "ex-squat")
        // Added to a rotation of their own, their days stay as they were.
        XCTAssertEqual(model.snapshot.schedule.pins, [:])
        let link = try XCTUnwrap(model.trainers.first)
        XCTAssertTrue(link.shares)
        XCTAssertEqual(link.programmes.map(\.version), [1])
    }

    func testWithoutSharingThereIsNoKeyAndNothingToSend() throws {
        let (model, clock) = try client()
        XCTAssertTrue(add(try programme(1, first), to: model, shares: false))
        try lift("Day A", model, clock)
        XCTAssertNil(model.trainers[0].signer)
        XCTAssertNil(model.progressFile(key))
        // It can be turned on later, and then covers what was done.
        var link = model.trainers[0]
        link.startSharing()
        model.save(link)
        XCTAssertEqual(model.progressFile(key)?.report.sessions.count, 1)
    }

    func testReplacingTheRotationTakesTheFixedDays() throws {
        let (model, _) = try client()
        XCTAssertTrue(add(try programme(1, first, fixed: ["mon": "A"]), to: model, .instead))
        XCTAssertEqual(Programme.rotation(in: model.snapshot).map(\.name), ["Day A", "Day B"])
        XCTAssertEqual(model.snapshot.schedule.pins, ["mon": try routine("Day A", model).id])
        XCTAssertNotNil(model.snapshot.routine("own"))
    }

    // MARK: A new version

    func testANewVersionChangesTheSameRoutinesAndKeepsTheirHistory() throws {
        let (model, clock) = try client()
        XCTAssertTrue(add(try programme(1, first), to: model))
        try lift("Day A", model, clock)
        let before = try routine("Day A", model)

        let second = [
            day("A", "Day A", [(Fixture.squat, 3), (Fixture.curl, 10)]), day("B", "Press day", [(Fixture.press, 5)]),
            day("C", "Day C", [(Fixture.plank, 60)]),
        ]
        let update = try programme(2, second)
        let arrival = try arrival(update, model)
        XCTAssertEqual(arrival.standing, .update(from: 1))
        XCTAssertEqual(arrival.days.map(\.change), [
            .changed(["Back Squat is now 2 x 3 (was 2 x 5)."]), .changed(["Now called Press day."]), .added,
        ])
        XCTAssertTrue(add(update, to: model))
        let after = try routine("Day A", model)
        XCTAssertEqual(after.id, before.id)
        XCTAssertEqual(after.rev, before.rev + 1)
        XCTAssertEqual(after.items[0].sets[0].reps, 3)
        XCTAssertEqual(Programme.rotation(in: model.snapshot).map(\.name), ["My own", "Day A", "Press day", "Day C"])
        XCTAssertNotNil(Programme.lastDone(routineID: after.id, in: model.snapshot))

        try lift("Day A", model, clock)
        let report = try XCTUnwrap(model.progressFile(key)).report
        XCTAssertEqual(report.sessions.map(\.version), [1, 2])
        XCTAssertEqual(Set(report.sessions.map(\.routine)), ["A"])
        // The client's own squat goes under the trainer's id.
        XCTAssertEqual(report.exercises.first, .init(id: "t-ex-squat", kind: .weightReps))
    }

    func testADayBothChangedIsAskedAbout() throws {
        let (model, _) = try client()
        XCTAssertTrue(add(try programme(1, first), to: model))
        var mine = try routine("Day A", model)
        mine.items[0].sets.append(SetTarget(reps: 20))
        model.save(mine)

        let second = [day("A", "Day A", [(Fixture.squat, 3), (Fixture.curl, 10)]), first[1]]
        guard case .crossed(let yours, let theirs)? = try arrival(programme(2, second), model).days.first?.change else { return XCTFail("not asked") }
        XCTAssertEqual(yours, ["Back Squat is now 5, 5, 20 (was 2 x 5)."])
        XCTAssertEqual(theirs, ["Back Squat is now 2 x 3 (was 2 x 5)."])

        // Kept: it stays, and the same version does not ask again.
        XCTAssertTrue(add(try programme(2, second), to: model))
        XCTAssertEqual(try routine("Day A", model).items[0].sets.count, 3)
        XCTAssertEqual(try arrival(programme(3, second), model).days.map(\.change), [.same, .same])
        // Taken the next time it crosses.
        let third = [day("A", "Day A", [(Fixture.squat, 8)]), first[1]]
        XCTAssertTrue(add(try programme(3, third), to: model, theirs: ["A"]))
        XCTAssertEqual(try routine("Day A", model).items.map(\.summary), ["2 x 8"])
    }

    func testADayOnlyTheClientChangedStaysTheirs() throws {
        let (model, _) = try client()
        XCTAssertTrue(add(try programme(1, first), to: model))
        var mine = try routine("Day B", model)
        mine.items[0].sets = [SetTarget(reps: 1)]
        model.save(mine)
        XCTAssertTrue(add(try programme(2, [day("A", "Day A", [(Fixture.squat, 3)]), first[1]]), to: model))
        XCTAssertEqual(try routine("Day B", model).items[0].summary, "1 x 1")
    }

    func testADayTakenOutLeavesTheRotationAndStaysInTheReport() throws {
        let (model, clock) = try client()
        XCTAssertTrue(add(try programme(1, first), to: model))
        try lift("Day B", model, clock)
        XCTAssertTrue(add(try programme(2, [first[0]]), to: model))
        XCTAssertEqual(Programme.rotation(in: model.snapshot).map(\.name), ["My own", "Day A"])
        XCTAssertNotNil(try routine("Day B", model))
        XCTAssertEqual(model.progressFile(key)?.report.sessions.map(\.routine), ["B"])
        // And back.
        XCTAssertTrue(add(try programme(3, first), to: model))
        XCTAssertEqual(Programme.rotation(in: model.snapshot).map(\.name), ["My own", "Day A", "Day B"])
        XCTAssertEqual(model.snapshot.routines.filter { $0.name == "Day B" }.count, 1)
    }

    func testTheSameOrAnOlderVersionChangesNothing() throws {
        let (model, _) = try client()
        XCTAssertTrue(add(try programme(2, first), to: model))
        let before = model.snapshot
        for version in [1, 2] {
            XCTAssertEqual(try arrival(programme(version, [first[0]]), model).standing, .here(2))
            XCTAssertFalse(add(try programme(version, [first[0]]), to: model))
        }
        XCTAssertEqual(model.snapshot, before)
    }

    // MARK: Sending

    func testOnlyTheProgrammesSessionsAreNewAndSent() throws {
        let (model, clock) = try client()
        XCTAssertTrue(add(try programme(1, first), to: model))
        try lift("My own", model, clock)
        XCTAssertEqual(model.unshared(model.trainers[0]), 0)
        XCTAssertNil(model.progressFile(key))
        try lift("Day A", model, clock)
        XCTAssertEqual(model.unshared(model.trainers[0]), 1)

        let made = try XCTUnwrap(model.progressFile(key))
        XCTAssertEqual(made.url.lastPathComponent, "Progress \(model.trainers[0].client!.code).aegisprogress")
        let opened = try ProgressFile.open(Data(contentsOf: made.url), with: trainer)
        XCTAssertEqual(opened.client, model.trainers[0].client)
        XCTAssertEqual(opened.report, made.report)
        XCTAssertEqual(opened.report.slot, "slot-prog")
        // What the screens show is this file, not what the next would say.
        XCTAssertEqual(model.progressMade?.report, opened.report)
        model.progressSent(key)
        XCTAssertEqual(model.unshared(model.trainers[0]), 0)
        // The next one is later and says all of it again.
        try lift("Day B", model, clock)
        let next = try XCTUnwrap(model.progressFile(key)).report
        XCTAssertTrue(next.isLater(than: made.report))
        XCTAssertEqual(next.sessions.count, 2)
        XCTAssertEqual(next.sessions.first, made.report.sessions.first)
    }

    func testTheKeyMovesWithTheStore() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("following-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let (model, clock) = try client()
        XCTAssertTrue(add(try programme(1, first), to: model))
        try lift("Day A", model, clock)
        try model.store.snapshot(to: folder.appendingPathComponent("copy.sqlite"))
        let phone = TrainingModel(store: try TrainingStore(url: folder.appendingPathComponent("copy.sqlite")), now: { clock.now })
        XCTAssertEqual(phone.trainers, model.trainers)
        XCTAssertEqual(phone.progressFile(key)?.report.sessions, model.progressFile(key)?.report.sessions)
    }

    func testTheReminderIsForSundayEvening() throws {
        let next = try XCTUnwrap(ProgressReminder.next(after: Fixture.at(4), calendar: Fixture.utc))
        XCTAssertEqual(next, Fixture.at(8, 18))
        XCTAssertEqual(ProgressReminder.next(after: next, calendar: Fixture.utc), Fixture.at(15, 18))
    }

    func testAProgrammeWithoutATrainerIsNoneOfThis() throws {
        var plain = try programme(1, first)
        plain.trainer = nil
        XCTAssertNil(TrainerArrival(plain, links: [], in: TrainingSnapshot()))
    }
}
