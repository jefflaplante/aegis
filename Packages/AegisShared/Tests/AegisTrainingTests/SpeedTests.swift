import Foundation
import GRDB
import XCTest
@testable import AegisTraining

/// What keeps the pane quick must not change what it shows: a snapshot
/// brought up to date is the one a full read gives, a date read by hand is
/// the formatter's, and nothing worked out outlives the records it is from.
final class SpeedTests: XCTestCase {
    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 31)
        }
    }

    func testASnapshotBroughtUpToDateIsTheFullOne() throws {
        let store = try TrainingStore()
        var dice = Dice(state: 11)
        let exercises = [Fixture.squat, Fixture.press, Fixture.curl]
        try store.load(
            exercises: exercises, sessions: (1...6).map { Fixture.session("s\($0)", day: $0) },
            sets: (0..<60).map { n in
                Fixture.set("x\(n)", session: "s\(n % 6 + 1)", day: n % 6 + 1, exercise: exercises[n % 3], ord: n % 5, weight: Double(n), reps: 5)
            })
        // Sessions the server has heard of are removed by a mark.
        try store.db.write { db in
            try db.execute(sql: "INSERT INTO sync_known (type, record_id) VALUES ('session', 's1'), ('session', 's2')")
        }
        func same(_ step: String) throws {
            let full = try store.db.read { try SnapshotReader().read($0) }
            let kept = try store.snapshot()
            XCTAssertEqual(kept, full, step)
            XCTAssertEqual(kept.finished.map(\.id), full.finished.map(\.id), step)
            for id in ["s1", "s3"] { XCTAssertEqual(kept.sets(in: id), full.sets(in: id), step) }
            for exercise in exercises {
                XCTAssertEqual(
                    Records.events(exerciseID: exercise.id, in: kept), Records.events(exerciseID: exercise.id, in: full), step)
            }
        }
        try same("loaded")
        for round in 0..<300 {
            let id = "x\(Int.random(in: 0..<90, using: &dice))", session = "s\(Int.random(in: 1...6, using: &dice))"
            let kind = Int.random(in: 0..<13, using: &dice)
            switch kind {
            case 0...4:
                try store.save(Fixture.set(id, session: session, day: 3, ord: round % 7, weight: Double(round), reps: 5))
            case 5:
                var set = Fixture.set(id, session: session, day: 4, weight: 100, reps: 3)
                // One `source_ref` at a time: this takes another set's row.
                set.sourceRef = "import:\(round % 3)"
                try store.save(set)
            case 6: try store.removeSet(id: id)
            case 7:
                var set = Fixture.set(id, session: session, day: 5, weight: 90, reps: 8)
                set.deleted = true
                try store.save(set)
            case 8 where round % 4 == 0: try store.removeSession(id: session)
            case 9: try store.save(Fixture.session(session, day: round % 20 + 1))
            case 10:
                var exercise = exercises[round % 3]
                exercise.notes = "\(round)"
                try store.save(exercise)
            case 11:
                try store.save(Routine(id: "r\(round % 2)", name: "Day \(round)", items: [RoutineItem(exerciseID: "ex-squat", sets: [SetTarget(reps: 5)])]))
                try store.markSeen(routineID: "r\(round % 2)", rev: round)
            case 12:
                try store.saveCatalog([CatalogEntry(exercise: Fixture.plank, aliases: ["hold \(round % 2)"])], rev: round)
                try store.save(Schedule(rotation: ["r\(round % 2)"]))
            default: break
            }
            // Sometimes several writes before the next read.
            if round % 3 != 0 { try same("round \(round), \(kind)") }
        }
        // A write that is taken back.
        struct Stop: Error {}
        XCTAssertThrowsError(try store.db.write { db in
            try db.execute(sql: "UPDATE sets SET weight = 999")
            try db.execute(sql: "DELETE FROM exercises")
            throw Stop()
        })
        try same("taken back")
        // More at once than are read one by one.
        try store.load(sets: (0..<900).map { Fixture.set("y\($0)", session: "s5", day: 5, ord: $0, weight: 20, reps: 5) })
        try same("many")
    }

    /// Another connection to the file (a second copy of the app's store).
    func testAWriteFromElsewhereIsSeen() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("speed-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let here = try TrainingStore(url: folder.appendingPathComponent("t.sqlite"))
        XCTAssertEqual(try here.snapshot().exercises.count, 0)
        let there = try TrainingStore(url: folder.appendingPathComponent("t.sqlite"))
        try there.save(Fixture.squat)
        XCTAssertEqual(try here.snapshot().exercises.map(\.id), ["ex-squat"])
    }

    func testNothingWorkedOutOutlivesItsRecords() {
        var snapshot = TrainingSnapshot(
            exercises: [Fixture.squat], sessions: [Fixture.session("a", day: 1), Fixture.session("b", day: 2)],
            sets: [Fixture.set("1", session: "a", day: 1, weight: 100, reps: 5)])
        let before = snapshot
        XCTAssertEqual(Records.records(exerciseID: "ex-squat", in: snapshot).heaviest?.value, 100)
        snapshot.sets.append(Fixture.set("2", session: "b", day: 2, weight: 120, reps: 5))
        XCTAssertEqual(Records.records(exerciseID: "ex-squat", in: snapshot).heaviest?.value, 120)
        XCTAssertEqual(snapshot.sets(in: "b").count, 1)
        XCTAssertEqual(Records.records(exerciseID: "ex-squat", in: before).heaviest?.value, 100)
        snapshot.sets[1].weight = 90
        XCTAssertEqual(Records.records(exerciseID: "ex-squat", in: snapshot).heaviest?.value, 100)
        snapshot.exercises[0].name = "Squat"
        XCTAssertEqual(snapshot.exerciseName("ex-squat"), "Squat")
        snapshot.sessions.removeLast()
        XCTAssertEqual(snapshot.finished.map(\.id), ["a"])
    }

    func testDatesAreTheFormattersDates() {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        var dice = Dice(state: 5)
        let zones = ["UTC", "America/Los_Angeles", "Asia/Kolkata", "Pacific/Auckland", "America/St_Johns"].map { TimeZone(identifier: $0)! }
        for _ in 0..<2000 {
            let date = Date(timeIntervalSince1970: TimeInterval(Int.random(in: -2_000_000_000...4_200_000_000, using: &dice)))
            for zone in zones {
                let text = TrainingTime.string(date, zone: zone)
                XCTAssertEqual(TrainingTime.date(text), date, text)
            }
        }
        for text in [
            "2028-02-29T00:00:00Z", "2026-12-31T23:59:59-08:00", "2000-02-29T12:00:00+05:30", "2026-02-29T00:00:00Z",
            "2026-13-01T00:00:00Z", "2026-01-32T00:00:00Z", "2026-01-01T24:00:00Z", "2026-01-01 00:00:00Z", "2026-01-01T00:00:00",
            "2026-01-01T00:00:00+0100", "", "yesterday", "2026-01-01T00:00:0aZ", "2026-01-01T00:00:00 08:00",
        ] {
            XCTAssertEqual(TrainingTime.date(text), formatter.date(from: text), text)
        }
        XCTAssertNotNil(TrainingTime.date("2026-01-01T00:00:00.250Z"))
    }
}
