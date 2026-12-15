import XCTest
@testable import AegisTraining

final class RecordsTests: XCTestCase {
    private func snapshot(_ sets: [SetRecord], sessions: [SessionRecord]? = nil) -> TrainingSnapshot {
        TrainingSnapshot(
            exercises: [Fixture.squat, Fixture.press],
            sessions: sessions ?? [Fixture.session("s1", day: 2), Fixture.session("s2", day: 4), Fixture.session("s3", day: 6)],
            sets: sets)
    }

    func testEpley() {
        XCTAssertEqual(Weights.estimated1RM(weight: 200, reps: 5), 200 * (1 + 5.0 / 30), accuracy: 1e-9)
        XCTAssertEqual(Weights.estimated1RM(weight: 300, reps: 3), 330, accuracy: 1e-9)
    }

    func testTheFourRecords() {
        let records = Records.records(exerciseID: Fixture.squat.id, in: snapshot([
            Fixture.set("w", session: "s1", day: 2, ord: 1, kind: .warmup, weight: 400, reps: 1),
            Fixture.set("a", session: "s1", day: 2, ord: 2, weight: 200, reps: 5),
            Fixture.set("b", session: "s1", day: 2, ord: 3, weight: 200, reps: 4),
            Fixture.set("c", session: "s2", day: 4, ord: 1, weight: 210, reps: 3),
            Fixture.set("d", session: "s2", day: 4, ord: 2, weight: 180, reps: 12),
            Fixture.set("e", session: "s2", day: 4, ord: 3, weight: 200, reps: 6),
        ]))
        // Heaviest: a warm-up never counts.
        XCTAssertEqual(records.heaviest?.value, 210)
        XCTAssertEqual(records.heaviest?.reps, 3)
        XCTAssertEqual(records.heaviest?.sessionID, "s2")
        // Est 1RM: 200 x 6 = 240 beats 210 x 3 = 231; 180 x 12 is over ten reps.
        XCTAssertEqual(records.best1RM?.value ?? 0, 240, accuracy: 1e-9)
        XCTAssertEqual(records.best1RM?.reps, 6)
        // Most reps at each weight, heaviest first.
        XCTAssertEqual(records.repsAtWeight.map(\.value), [210, 200, 180])
        XCTAssertEqual(records.repsAtWeight.map(\.reps), [3, 6, 12])
        // Largest session volume: s2 = 630 + 2160 + 1200.
        XCTAssertEqual(records.volume?.value ?? 0, 3990, accuracy: 1e-6)
        XCTAssertEqual(records.volume?.sessionID, "s2")
    }

    func testOnlyWorkSetsOfTenOrFewerEstimateAMaximum() {
        let records = Records.records(exerciseID: Fixture.squat.id, in: snapshot([
            Fixture.set("a", session: "s1", day: 2, ord: 1, weight: 100, reps: 10),
            Fixture.set("b", session: "s1", day: 2, ord: 2, weight: 100, reps: 11),
            Fixture.set("c", session: "s1", day: 2, ord: 3, kind: .drop, weight: 150, reps: 5),
        ]))
        XCTAssertEqual(records.best1RM?.value ?? 0, 100 * (1 + 10.0 / 30), accuracy: 1e-9)
        XCTAssertEqual(records.heaviest?.value, 150, "a drop set can still be the heaviest")
    }

    func testACorrectedSetChangesTheRecords() throws {
        let store = try TrainingStore()
        try store.load(
            exercises: [Fixture.squat], sessions: [Fixture.session("s1", day: 2), Fixture.session("s2", day: 4)],
            sets: [
                Fixture.set("a", session: "s1", day: 2, weight: 200, reps: 5),
                // Mistyped: 2250 for 225.
                Fixture.set("b", session: "s2", day: 4, weight: 2250, reps: 5),
            ])
        XCTAssertEqual(Records.records(exerciseID: Fixture.squat.id, in: try store.snapshot()).heaviest?.value, 2250)

        var fixed = try XCTUnwrap(try store.set(id: "b"))
        fixed.weight = 225
        try store.save(fixed)
        let snapshot = try store.snapshot()
        let records = Records.records(exerciseID: Fixture.squat.id, in: snapshot)
        XCTAssertEqual(records.heaviest?.value, 225)
        XCTAssertEqual(records.best1RM?.value ?? 0, 225 * (1 + 5.0 / 30), accuracy: 1e-9)
        XCTAssertEqual(records.volume?.value ?? 0, 1125, accuracy: 1e-6)
        XCTAssertEqual(Records.events(sessionID: "s2", in: snapshot).map(\.kind), [.weight, .oneRM, .volume])
    }

    func testARemovedSetNoLongerHoldsARecord() throws {
        let store = try TrainingStore()
        try store.load(
            exercises: [Fixture.squat], sessions: [Fixture.session("s1", day: 2), Fixture.session("s2", day: 4)],
            sets: [
                Fixture.set("a", session: "s1", day: 2, weight: 200, reps: 5),
                Fixture.set("b", session: "s2", day: 4, ord: 1, weight: 230, reps: 2),
                Fixture.set("c", session: "s2", day: 4, ord: 2, weight: 190, reps: 5),
            ])
        XCTAssertEqual(Records.records(exerciseID: Fixture.squat.id, in: try store.snapshot()).heaviest?.value, 230)
        try store.removeSet(id: "b")
        let snapshot = try store.snapshot()
        let records = Records.records(exerciseID: Fixture.squat.id, in: snapshot)
        XCTAssertEqual(records.heaviest?.value, 200)
        XCTAssertEqual(records.heaviest?.sessionID, "s1")
        XCTAssertEqual(records.repsAtWeight.map(\.value), [200, 190])
        XCTAssertEqual(Records.events(sessionID: "s2", in: snapshot).filter { $0.kind != .reps }, [])
        XCTAssertEqual(Programme.lastSets(exerciseID: Fixture.squat.id, in: snapshot).map(\.id), ["c"])
    }

    func testTheFirstSessionSetsMarksAndBeatsNothing() {
        let snapshot = snapshot([
            Fixture.set("a", session: "s1", day: 2, weight: 200, reps: 5),
            Fixture.set("b", session: "s2", day: 4, weight: 200, reps: 5),
            Fixture.set("c", session: "s3", day: 6, ord: 1, weight: 205, reps: 5),
            Fixture.set("d", session: "s3", day: 6, ord: 2, weight: 200, reps: 7),
        ])
        XCTAssertEqual(Records.events(sessionID: "s1", in: snapshot), [])
        XCTAssertEqual(Records.events(sessionID: "s2", in: snapshot), [], "matching a record is not beating it")
        let third = Records.events(sessionID: "s3", in: snapshot)
        XCTAssertEqual(third.map(\.kind), [.weight, .oneRM, .reps, .volume])
        XCTAssertEqual(third.first?.text, "205 lb x 5")
        XCTAssertEqual(third.first { $0.kind == .reps }?.text, "7 reps at 200 lb")
        // 200 x 7 = 246.67 beats 205 x 5 = 239.17.
        XCTAssertEqual(third.first { $0.kind == .oneRM }?.reps, 7)
        let recent = Records.recent(in: snapshot, since: Fixture.at(5))
        XCTAssertEqual(recent.map(\.kind), [.weight], "one line for an exercise in a session")
        XCTAssertEqual(Records.recent(in: snapshot, since: Fixture.at(7)), [])
    }

    func testWeightsAreComparedAcrossUnits() {
        let records = Records.records(exerciseID: Fixture.squat.id, in: snapshot([
            Fixture.set("a", session: "s1", day: 2, weight: 220, unit: .lb, reps: 5),
            // 100 kg is 220.46 lb: heavier, and shown as entered.
            Fixture.set("b", session: "s2", day: 4, weight: 100, unit: .kg, reps: 5),
        ]))
        XCTAssertEqual(records.heaviest?.value, 100)
        XCTAssertEqual(records.heaviest?.unit, .kg)
        XCTAssertEqual(records.heaviest?.text, "100 kg x 5")
        XCTAssertEqual(Weights.convert(100, from: .kg, to: .lb), 220.462, accuracy: 0.001)
    }

    func testTheOneRMSeriesIsOnePointASession() {
        let series = Records.oneRMSeries(exerciseID: Fixture.squat.id, in: snapshot([
            Fixture.set("a", session: "s1", day: 2, ord: 1, weight: 200, reps: 5),
            Fixture.set("b", session: "s1", day: 2, ord: 2, weight: 200, reps: 3),
            Fixture.set("c", session: "s3", day: 6, weight: 210, reps: 5),
        ]), unit: .lb)
        XCTAssertEqual(series.map(\.sessionID), ["s1", "s3"])
        XCTAssertEqual(series[0].value, 200 * (1 + 5.0 / 30), accuracy: 1e-6)
        XCTAssertEqual(series[1].value, 245, accuracy: 1e-6)
    }
}
