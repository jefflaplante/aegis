#if os(macOS)
import AppKit
import CryptoKit
import SwiftUI
import XCTest

@testable import AegisTraining

/// A client's training is a store of its own, shown by a model of its own.
/// What is done to one leaves the other's file as it was, to the byte.
@MainActor
final class SeparateStoresTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("stores-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    private func store(_ name: String) throws -> (TrainingStore, URL) {
        let url = folder.appendingPathComponent(name).appendingPathComponent("training.sqlite")
        let store = try TrainingStore(url: url)
        try TrainingDemo.load(into: store)
        return (store, url)
    }

    private func print(_ url: URL) throws -> String {
        // The file and what SQLite may keep beside it.
        let parts = ["", "-wal", "-journal"].compactMap { try? Data(contentsOf: URL(fileURLWithPath: url.path + $0)) }
        XCTAssertFalse(parts.isEmpty)
        return SHA256.hash(data: parts.reduce(Data(), +)).map { String(format: "%02x", $0) }.joined()
    }

    /// Everything the programme's editor and a session can write.
    private func useEverything(_ model: TrainingModel) throws {
        var routine = try XCTUnwrap(model.snapshot.routines.first)
        routine.name = "Changed by the trainer"
        routine.items[0].restS = 205
        model.save(routine)
        model.revert(routine.id)
        model.moveInRotation(model.snapshot.schedule.rotation[0], by: 1)
        model.setPin("sun", routineID: routine.id)
        model.setInRotation(routine.id, false)
        var exercise = try XCTUnwrap(model.snapshot.exercises.first)
        exercise.name = "Renamed"
        model.save(exercise)
        var settings = model.settings
        settings.defaultRestS = 77
        model.save(settings)
        let sent = SharedProgramme(name: "Sent", routineIDs: [model.snapshot.routines[1].id], in: model.snapshot)
        model.receive(.success(try SharedProgramme(data: sent.data())))
        XCTAssertTrue(model.addReceived(routineIDs: Set(sent.routines.map(\.id)), placement: .after))
        model.start(model.snapshot.routines.first)
        model.logSet()
        model.finish()
        model.commitFinish()
        let old = try XCTUnwrap(model.snapshot.sessions.first)
        model.setNote("note", sessionID: old.id)
        model.removeSession(old.id)
        XCTAssertNil(model.problem)
    }

    /// Draws a screen with this model, as the app would.
    private func draw(_ model: TrainingModel, _ path: [TrainingRoute]) {
        model.path = path
        let host = NSHostingView(rootView: TrainingPane(model: model).frame(width: 800, height: 1000))
        host.frame = NSRect(x: 0, y: 0, width: 800, height: 1000)
        host.layoutSubtreeIfNeeded()
        model.path = []
    }

    func testWhatIsDoneToOneStoreLeavesTheOtherAsItWas() throws {
        let (mine, mineURL) = try store("mine"), (client, clientURL) = try store("client")
        let owner = TrainingModel(store: mine), trainer = TrainingModel(store: client)
        let (mineFile, mineRows) = (try print(mineURL), owner.snapshot)
        let clientRows = trainer.snapshot

        try useEverything(trainer)
        let routine = trainer.snapshot.routines[0].id, exercise = trainer.snapshot.exercises[0].id
        for screen: [TrainingRoute] in [
            [], [.programme], [.routineEditor(routineID: routine)], [.routineEditor(routineID: nil)], [.exercises],
            [.exerciseEditor(exerciseID: exercise)], [.history], [.exerciseDetail(exerciseID: exercise)], [.share(routineID: routine)],
        ] { draw(trainer, screen) }

        XCTAssertNotEqual(trainer.snapshot, clientRows)
        XCTAssertEqual(try print(mineURL), mineFile, "the owner's file changed")
        owner.reload()
        XCTAssertEqual(owner.snapshot, mineRows)

        // And the other way round.
        let clientFile = try print(clientURL)
        try useEverything(owner)
        draw(owner, [.programme])
        XCTAssertEqual(try print(clientURL), clientFile, "the client's file changed")
        XCTAssertNotEqual(try print(mineURL), mineFile)
    }

    /// Progress is worked out of the snapshot it is given and nothing else.
    func testProgressComesFromTheStoreItIsAskedOf() throws {
        let (client, _) = try store("client")
        let empty = TrainingModel(store: try TrainingStore(url: folder.appendingPathComponent("mine/training.sqlite")))
        let trainer = TrainingModel(store: client)
        let lift = try XCTUnwrap(trainer.snapshot.exercises.first { !Records.oneRMSeries(exerciseID: $0.id, in: trainer.snapshot, unit: .lb).isEmpty })
        XCTAssertFalse(Records.recent(in: trainer.snapshot, since: .distantPast).isEmpty)
        XCTAssertTrue(Records.oneRMSeries(exerciseID: lift.id, in: empty.snapshot, unit: .lb).isEmpty)
        XCTAssertTrue(Records.recent(in: empty.snapshot, since: .distantPast).isEmpty)
    }
}
#endif
