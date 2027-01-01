import CryptoKit
import XCTest

@testable import AegisTraining

/// One trainer and several phones: programs go out as files, progress
/// comes back as files, and nothing else passes between them. All of it
/// invented.
@MainActor
final class TrainerModelTests: XCTestCase {
    private var root: URL!
    private let clock = FollowingTests.Clock()

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("trainer-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func owner() throws -> TrainingModel {
        let store = try TrainingStore(), clock = clock
        try TrainingDemo.load(into: store, now: clock.now)
        return TrainingModel(store: store, now: { clock.now })
    }

    private func desk(_ mine: TrainingModel? = nil) throws -> TrainerModel {
        let clock = clock
        return TrainerModel(store: try TrainerStore(root: root), mine: try mine ?? owner(), now: { clock.now })
    }

    private func phone() throws -> TrainingModel {
        let clock = clock
        return TrainingModel(store: try TrainingStore(), now: { clock.now })
    }

    /// A client with a program of two days from the trainer's own.
    private func client(_ name: String, _ desk: TrainerModel) throws -> (TrainerClient, TrainerProgram) {
        let client = try XCTUnwrap(desk.addClient(name: name))
        let ids = Programme.rotation(in: desk.mine.snapshot).prefix(2).map(\.id)
        return (client, try XCTUnwrap(desk.addProgram(name: "Base", for: client.id, from: .mine(ids))))
    }

    /// What is sent is read as the other phone would: from the file.
    private func send(_ program: TrainerProgram, _ desk: TrainerModel, to phone: TrainingModel) throws {
        let file = try XCTUnwrap(desk.makeFile(program.id))
        desk.sent(program.id)
        phone.receive(SharedProgramme.read(file))
        XCTAssertTrue(phone.addFromTrainer(theirs: [], shares: true, placement: .after))
    }

    private func lift(_ phone: TrainingModel, day: Int = 0) throws {
        let routine = Programme.rotation(in: phone.snapshot)[day]
        phone.start(routine)
        for _ in 0..<4 {
            phone.setWeight(100)
            phone.logSet()
        }
        clock.now += 1800
        phone.finish()
        phone.commitFinish()
        clock.pass(days: 1)
    }

    private func file(_ phone: TrainingModel) throws -> Data {
        try Data(contentsOf: try XCTUnwrap(phone.progressFile(phone.trainers[0].trainer)).url)
    }

    private func sessions(_ desk: TrainerModel, _ id: String) -> Int { desk.training(of: id).snapshot.finished.count }

    private func added(_ desk: TrainerModel, file: StaticString = #filePath, line: UInt = #line) throws -> ClientArrival.Added {
        guard case .added(let added)? = desk.arrival else {
            XCTFail("not added: \(String(describing: desk.arrival))", file: file, line: line)
            throw CancellationError()
        }
        return added
    }

    private func question(_ desk: TrainerModel) throws -> ClientArrival.Question.Kind {
        guard case .asks(let question)? = desk.arrival else { throw CancellationError() }
        return question.kind
    }

    // MARK: Matching

    func testAClientFromTheFirstFileToTheNext() throws {
        let desk = try desk(), phone = try phone()
        let (client, program) = try client("", desk)
        XCTAssertEqual(client.title, "Client \(client.code)")
        try send(program, desk, to: phone)
        try lift(phone)
        try lift(phone, day: 1)

        desk.receive(.success(try file(phone)))
        XCTAssertEqual(try question(desk), .first(client.id))
        XCTAssertEqual(sessions(desk, client.id), 0, "nothing is saved before the trainer answers")
        XCTAssertTrue(desk.assign(to: client.id, name: " Robin   Example "))
        XCTAssertEqual(try added(desk).difference, .init(new: 2))
        XCTAssertEqual(desk.clients.map(\.title), ["Robin Example"])
        XCTAssertEqual(sessions(desk, client.id), 2)

        // Known by its signature now. A set put right counts as that.
        try lift(phone)
        var set = try XCTUnwrap(phone.snapshot.sets.first)
        set.reps = 3
        phone.update(set)
        desk.receive(.success(try file(phone)))
        XCTAssertEqual(try added(desk).difference, .init(new: 1, corrected: 1))
        XCTAssertEqual(sessions(desk, client.id), 3)
        // The lifts are the trainer's own exercises, under their routines.
        let training = desk.training(of: client.id).snapshot
        XCTAssertEqual(Set(training.finished.compactMap(\.routineID)), Set(program.days))
        XCTAssertTrue(training.sets.allSatisfy { training.exercise($0.exerciseID) != nil })
        XCTAssertFalse(training.exercises.contains { $0.name.hasPrefix("Exercise no longer") })
    }

    func testRepeatedOlderAndLostFilesAreHarmless() throws {
        let desk = try desk(), phone = try phone()
        let (client, program) = try client("Robin", desk)
        try send(program, desk, to: phone)
        try lift(phone)
        let one = try file(phone)
        try lift(phone)
        let lost = try file(phone)
        try lift(phone)
        let three = try file(phone)

        desk.receive(.success(three))
        desk.assign(to: client.id)
        XCTAssertEqual(sessions(desk, client.id), 3, "the lost one leaves no gap")
        let before = desk.training(of: client.id).snapshot
        for (data, standing) in [(three, ClientArrival.Added.Standing.again), (one, .older), (lost, .older), (one, .again)] {
            desk.receive(.success(data))
            let added = try added(desk)
            XCTAssertEqual(added.standing, standing)
            XCTAssertTrue(added.difference.isNothing)
        }
        XCTAssertEqual(desk.training(of: client.id).snapshot.sessions, before.sessions)
        XCTAssertEqual(desk.training(of: client.id).snapshot.sets, before.sets)
        // What the client took out goes.
        phone.removeSession(try XCTUnwrap(phone.snapshot.finished.first).id)
        desk.receive(.success(try file(phone)))
        XCTAssertEqual(try added(desk).difference, .init(removed: 1))
        XCTAssertEqual(sessions(desk, client.id), 2)
    }

    func testAPassedOnProgramIsAskedAboutAndBecomesSomeoneElse() throws {
        let desk = try desk(), phone = try phone(), friend = try self.phone()
        let (client, program) = try client("Robin", desk)
        try send(program, desk, to: phone)
        try send(program, desk, to: friend)
        try lift(phone)
        desk.receive(.success(try file(phone)))
        desk.assign(to: client.id)
        try lift(friend)
        desk.receive(.success(try file(friend)))
        XCTAssertEqual(try question(desk), .otherPhone(client.id, common: 0))
        XCTAssertEqual(desk.clients.count, 1)
        XCTAssertEqual(sessions(desk, client.id), 1)

        XCTAssertTrue(desk.assign(to: nil, name: "Sam"))
        let other = try XCTUnwrap(desk.clients.last)
        XCTAssertEqual(desk.clients.map(\.name), ["Robin", "Sam"])
        XCTAssertEqual(sessions(desk, client.id), 1)
        XCTAssertEqual(sessions(desk, other.id), 1)
        // Their program came with them: the next version updates it.
        var theirs = try XCTUnwrap(desk.programs(of: other.id).first)
        XCTAssertEqual(theirs.fileID, program.fileID)
        XCTAssertFalse(desk.isChanged(theirs))
        theirs.name = "Base for Sam"
        desk.save(theirs)
        XCTAssertEqual(desk.nextVersion(theirs), 2)
        friend.receive(SharedProgramme.read(try XCTUnwrap(desk.makeFile(theirs.id))))
        guard case .success(let update)? = friend.received else { return XCTFail() }
        XCTAssertEqual(TrainerArrival(update, links: friend.trainers, in: friend.snapshot)?.standing, .update(from: 1))
        XCTAssertEqual(desk.nextVersion(try XCTUnwrap(desk.program(program.id))), 1, "the other client's is as it was")
    }

    func testANewPhoneOfTheSameClientAndAWrongChoiceUndone() throws {
        let desk = try desk(), old = try phone(), new = try phone()
        let (client, program) = try client("Robin", desk)
        try send(program, desk, to: old)
        try lift(old)
        desk.receive(.success(try file(old)))
        desk.assign(to: client.id)
        try send(program, desk, to: new)
        try lift(new)
        try lift(new)
        desk.receive(.success(try file(new)))
        XCTAssertEqual(try question(desk), .otherPhone(client.id, common: 0))
        desk.assign(to: client.id)
        XCTAssertEqual(sessions(desk, client.id), 3, "both phones' sessions")

        // It was somebody else after all.
        let phone = try XCTUnwrap(desk.client(client.id)?.phones.last)
        let other = try XCTUnwrap(desk.move(phone: phone.id, from: client.id, to: nil, name: "Sam"))
        XCTAssertEqual(sessions(desk, client.id), 1)
        XCTAssertEqual(sessions(desk, other.id), 2)
        XCTAssertEqual(desk.programs(of: other.id).map(\.fileID), [program.fileID])
        // And back again.
        desk.move(phone: phone.id, from: other.id, to: client.id)
        XCTAssertEqual(sessions(desk, client.id), 3)
        XCTAssertEqual(sessions(desk, other.id), 0)
        desk.receive(.success(try file(new)))
        XCTAssertEqual(try added(desk).clientID, client.id)
    }

    func testAnUnknownCodeAndAnotherTrainersFile() throws {
        let desk = try desk(), phone = try phone()
        let (client, program) = try client("Robin", desk)
        try send(program, desk, to: phone)
        try lift(phone)
        let data = try file(phone)
        desk.deleteClient(client.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: desk.store.folder(of: client.id).path))
        XCTAssertTrue(desk.programs.isEmpty)
        desk.receive(.success(data))
        XCTAssertEqual(try question(desk), .unknown)
        desk.discardArrival()
        XCTAssertTrue(desk.clients.isEmpty)
        desk.receive(.success(data))
        desk.assign(to: nil, name: "Robin")
        XCTAssertEqual(sessions(desk, desk.clients[0].id), 1, "without the program its sessions are still there")

        let root = root!
        self.root = root.appendingPathComponent("other")
        let stranger = try self.desk()
        stranger.receive(.success(data))
        XCTAssertEqual(stranger.arrival, .refused(.notForYou))
        self.root = root
    }

    // MARK: Kept apart

    func testNothingOfTheOwnersReachesAClientAndBack() throws {
        let mine = try owner(), before = mine.snapshot
        let desk = try desk(mine), phone = try phone()
        let (client, program) = try client("Robin Example", desk)
        try send(program, desk, to: phone)
        try lift(phone)
        desk.receive(.success(try file(phone)))
        desk.assign(to: client.id)
        mine.reload()
        XCTAssertEqual(mine.snapshot, before, "the owner's training is as it was")

        let theirs = desk.training(of: client.id).snapshot
        XCTAssertEqual(theirs.finished.count, 1)
        XCTAssertTrue(theirs.starts.isEmpty, "first weights come from the owner's lifts")
        XCTAssertFalse(before.starts.isEmpty)
        XCTAssertTrue(theirs.routines.flatMap(\.items).allSatisfy { $0.note == nil && $0.sets.allSatisfy { $0.weight == nil } })
        XCTAssertTrue(theirs.exercises.allSatisfy(\.notes.isEmpty))
        XCTAssertTrue(Set(theirs.sessions.map(\.id)).isDisjoint(with: before.sessions.map(\.id)))

        // The name is in neither file.
        let sent = try Data(contentsOf: try XCTUnwrap(desk.makeFile(program.id)))
        XCTAssertNil(String(decoding: sent, as: UTF8.self).range(of: "Robin"))
        // Nor in the client's own store.
        let bytes = try Data(contentsOf: desk.store.folder(of: client.id).appendingPathComponent("training.sqlite"))
        XCTAssertNil(bytes.range(of: Data("Robin".utf8)))
    }

    // MARK: Programs

    func testVersionsCountWhatChanged() throws {
        let desk = try desk()
        let (client, program) = try client("Robin", desk)
        XCTAssertEqual(desk.nextVersion(program), 1)
        XCTAssertNotNil(desk.makeFile(program.id))
        desk.sent(program.id)
        func now() throws -> TrainerProgram { try XCTUnwrap(desk.program(program.id)) }
        XCTAssertFalse(desk.isChanged(try now()))
        XCTAssertNotNil(desk.makeFile(program.id), "sent again as it is")
        XCTAssertEqual(try now().versions.map(\.number), [1])

        let training = desk.training(of: client.id)
        var day = try XCTUnwrap(training.snapshot.routine(program.days[0]))
        day.items[0].sets = [SetTarget(reps: 3)]
        training.save(day)
        desk.addDays(.empty, to: program.id)
        XCTAssertEqual(desk.nextVersion(try now()), 2)
        XCTAssertEqual(desk.changes(in: try now()).map(\.name), [day.name], "a day with nothing in it is not sent")
        XCTAssertEqual(desk.changes(in: try now())[0].lines.count, 1)
        XCTAssertNotNil(desk.makeFile(program.id))
        XCTAssertEqual(try now().versions.map(\.number), [1, 2])
        XCTAssertEqual(try now().lastSent?.number, 1, "made, and not sent")
    }

    func testACopyForAnotherClientIsAnotherProgram() throws {
        let desk = try desk()
        let (_, program) = try client("Robin", desk)
        let other = try XCTUnwrap(desk.addClient(name: "Sam"))
        let copy = try XCTUnwrap(desk.addProgram(name: program.name, for: other.id, from: .program(program.id)))
        XCTAssertNotEqual(copy.fileID, program.fileID)
        XCTAssertTrue(Set(copy.days).isDisjoint(with: program.days))
        XCTAssertEqual(desk.days(of: copy).map(\.name), desk.days(of: program).map(\.name))
        XCTAssertTrue(desk.training(of: program.clientID).snapshot.routine(copy.days[0]) == nil)
    }

    // MARK: Figures

    func testTheInventedClientsAndTheirFigures() throws {
        let desk = try desk()
        TrainerDemo.load(into: desk)
        XCTAssertEqual(desk.clients.map(\.name), ["Maya Torres", "Theo Lindqvist", ""])
        XCTAssertEqual(desk.programs(of: nil).count, 1)
        XCTAssertNil(desk.route)
        func figures(_ at: Int) -> ClientFigures {
            let client = desk.clients[at]
            return ClientFigures(
                desk.training(of: client.id).snapshot, program: desk.current(of: client.id),
                lastFile: client.lastFile.flatMap(TrainerDates.date), now: clock.now)
        }
        let maya = figures(0)
        XCTAssertEqual(maya.week, 6)
        XCTAssertEqual(maya.expected, 18)
        XCTAssertGreaterThan(maya.sessions, 13)
        XCTAssertEqual(maya.lifts.count, 4)
        XCTAssertGreaterThan(try XCTUnwrap(maya.change), 0.03)
        XCTAssertEqual(maya.recent.map(\.done).reduce(0, +), maya.sessions)
        XCTAssertEqual(maya.recent.count, 12)
        XCTAssertTrue(figures(1).notes.contains { $0.hasSuffix("RPE 9.5 or more, the last two times.") })
        XCTAssertEqual(figures(2), figures(2))
        XCTAssertNil(figures(2).week)
        XCTAssertEqual(figures(2).sessions, 0)
        // Loaded once.
        TrainerDemo.load(into: desk)
        XCTAssertEqual(desk.clients.count, 3)
    }

    // MARK: On disk

    func testItIsAllThereAfterARestartAndInABackup() throws {
        let desk = try desk(), phone = try phone()
        let (client, program) = try client("Robin", desk)
        try send(program, desk, to: phone)
        try lift(phone)
        desk.receive(.success(try file(phone)))
        desk.assign(to: client.id)

        let copy = root.appendingPathComponent("copy")
        let paths = try TrainerStore.snapshot(root, to: copy)
        XCTAssertEqual(paths, ["trainer.db", "Clients/\(client.id)/training.sqlite"])
        XCTAssertTrue(paths.allSatisfy(TrainerStore.isPath))
        for path in ["../x", "Clients/../training.sqlite", "Clients/a/b.sqlite", "Clients//training.sqlite", "x"] {
            XCTAssertFalse(TrainerStore.isPath(path), path)
        }
        XCTAssertEqual(try TrainerStore.examine(copy), ["clients": 1, "sessions": 1])
        XCTAssertEqual(try TrainerStore.counts(root), ["clients": 1, "sessions": 1])

        try lift(phone)
        let next = try file(phone)
        root = copy
        let again = try self.desk()
        XCTAssertEqual(again.clients.map(\.name), ["Robin"])
        XCTAssertEqual(sessions(again, client.id), 1)
        again.receive(.success(next))
        XCTAssertEqual(try added(again).difference, .init(new: 1), "the key came along")
    }

    // MARK: Laying files over each other

    func testAFileThatStartsLaterLeavesWhatIsBefore() {
        func report(_ number: Int, from: String? = nil, _ days: [Int]) -> ClientHistory.File {
            .init(phone: "p", report: ProgressReport(
                slot: "s", made: "2026-03-20", number: number, from: from, programmes: [.init(id: "x", version: 1)],
                exercises: [.init(id: "e", kind: .weightReps)],
                sessions: days.map {
                    .init(id: "d\($0)", programme: 0, version: 1, routine: "r", day: "2026-03-\($0)", minutes: 30,
                          sets: [.init(exercise: 0, kind: .work, weight: 50, unit: .kg, reps: $0)])
                }))
        }
        let files = [report(1, [10, 11, 12]), report(2, from: "2026-03-12", [13]), report(3, from: "2026-03-13", [13, 14])]
        XCTAssertEqual(ClientHistory.sessions(files).map(\.day), ["2026-03-10", "2026-03-11", "2026-03-13", "2026-03-14"])
        XCTAssertEqual(ClientHistory.sessions(files.reversed()), ClientHistory.sessions(files))
        XCTAssertEqual(ClientHistory.needed(files), [true, true, true])
        XCTAssertEqual(ClientHistory.needed(files + [report(4, [13])]), [false, false, false, true])
        // Two phones that tell of the same session.
        var moved = report(1, [12, 15])
        moved.phone = "q"
        XCTAssertEqual(ClientHistory.sessions([files[0], moved]).map(\.day), ["2026-03-10", "2026-03-11", "2026-03-12", "2026-03-15"])
    }

    /// Nothing in the files tells the hour, and the figures go by the order.
    func testOnTheDayOfTheMoveTheOldPhonesSessionsComeFirst() {
        func file(_ phone: String, _ weights: [Double]) -> ClientHistory.File {
            .init(phone: phone, report: ProgressReport(
                slot: "s", made: "2026-03-20", number: 1, from: nil, programmes: [.init(id: "x", version: 1)],
                exercises: [.init(id: "e", kind: .weightReps)],
                sessions: weights.map {
                    .init(id: "w\($0)", programme: 0, version: 1, routine: "r", day: "2026-03-20", minutes: 30,
                          sets: [.init(exercise: 0, kind: .work, weight: $0, unit: .kg, reps: 5)])
                }))
        }
        for (old, new) in [("p", "q"), ("q", "p")] {
            let sessions = ClientHistory.sessions([file(old, [50, 55]), file(new, [60, 65])])
            XCTAssertEqual(sessions.map { $0.sets[0].weight }, [50, 55, 60, 65])
        }
    }
}
