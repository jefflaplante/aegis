import Foundation
import XCTest
@testable import AegisTraining

/// The server cannot be reached: a workout can still be started, goes on
/// after the app was closed in the middle of it, and goes over once when
/// the server is back.
@MainActor
final class OfflineTests: XCTestCase {
    func testAWorkoutWaitsThroughARelaunch() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("offline-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("training.sqlite")
        let server = FakeServer()
        let away = Array(repeating: SyncTransportError.unreachable("no route"), count: 50)
        server.failures = away

        do {
            let model = TrainingModel(store: try TrainingStore(url: file), now: { Fixture.at(2) })
            model.attachSync(server)
            model.save(Fixture.squat)
            model.start(nil)
            model.addExercise(Fixture.squat)
            model.setWeight(135)
            model.setReps(5)
            model.logSet()
            let run = await model.syncNow()
            XCTAssertEqual(run.acked, 0)
            XCTAssertNotNil(run.failure)
        }

        // Closed in the middle, opened again, and finished.
        let store = try TrainingStore(url: file)
        let model = TrainingModel(store: store, now: { Fixture.at(2, 19) })
        model.attachSync(server)
        XCTAssertNotNil(model.plan, "the workout goes on")
        model.setReps(6)
        model.logSet()
        model.finish()
        model.commitFinish()
        await model.syncNow()
        XCTAssertEqual(try store.allSets().count, 2)
        XCTAssertTrue(server.sessions.isEmpty)

        // Back: the workout with both its sets, once.
        server.failures = []
        await model.syncNow(byHand: true)
        await model.syncNow(byHand: true)
        XCTAssertEqual(server.sessions.count, 1)
        XCTAssertEqual(server.sets.count, 2)
        XCTAssertEqual(try store.syncStatus().pending, 0)
        XCTAssertEqual(try store.allSets().count, 2)
    }
}
