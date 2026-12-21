import XCTest
@testable import AegisTraining

final class HeartRateSourceTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let name = "HeartRateSourceTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    func testTheWatchUnlessChosenOtherwise() {
        let defaults = defaults()
        XCTAssertEqual(HeartRateSource.saved(in: defaults), .watch)
        XCTAssertTrue(HeartRateSource.saved(in: defaults).asksWatch)
        defaults.set("nonsense", forKey: HeartRateSource.defaultsKey)
        XCTAssertEqual(HeartRateSource.saved(in: defaults), .watch)
    }

    func testAirPodsSkipsTheWatch() {
        let defaults = defaults()
        HeartRateSource.phone.save(in: defaults)
        XCTAssertEqual(HeartRateSource.saved(in: defaults), .phone)
        XCTAssertFalse(HeartRateSource.saved(in: defaults).asksWatch)
        XCTAssertEqual(HeartRateSource.phone.label, "AirPods (iPhone)")
    }
}

final class HeartReadingsTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func testTheSameBeatFromHealthIsKeptOnce() {
        var readings = HeartReadings()
        XCTAssertTrue(readings.add([(t0, 100), (t0.addingTimeInterval(5), 110)], live: true))
        // Health returns the same samples the live workout saved.
        XCTAssertFalse(readings.add([(t0.addingTimeInterval(0.2), 100), (t0.addingTimeInterval(5), 110)], live: false))
        XCTAssertEqual(readings.beats.map(\.bpm), [100, 110])
    }

    func testHealthOnlyFillsWhatTheLiveWorkoutHasNot() {
        var readings = HeartReadings()
        readings.add([(t0.addingTimeInterval(10), 120)], live: true)
        // From another source before the latest live beat: dropped.
        readings.add([(t0.addingTimeInterval(4), 90)], live: false)
        // After it (the live workout went quiet): kept.
        readings.add([(t0.addingTimeInterval(30), 125)], live: false)
        XCTAssertEqual(readings.beats.map(\.bpm), [120, 125])
        XCTAssertEqual(readings.latest?.bpm, 125)
    }

    func testHealthAloneIsKeptAsBefore() {
        var readings = HeartReadings()
        readings.add([(t0.addingTimeInterval(5), 95), (t0, 90)], live: false)
        readings.add([(t0, 90)], live: false)
        XCTAssertEqual(readings.beats.map(\.bpm), [90, 95])
        XCTAssertEqual(readings.latest?.bpm, 95)
    }

    func testSetFiguresCountEachBeatOnce() {
        var readings = HeartReadings()
        readings.add([(t0.addingTimeInterval(10), 100), (t0.addingTimeInterval(20), 140)], live: true)
        readings.add([(t0.addingTimeInterval(10), 100), (t0.addingTimeInterval(20), 140)], live: false)
        let measured = WorkoutMeasurements.heart(
            readings.beats, start: t0, end: t0.addingTimeInterval(60), sets: [("a", t0.addingTimeInterval(25))])
        XCTAssertEqual(measured.hrAvg, 120)
        XCTAssertEqual(measured.sets["a"], .init(avg: 120, peak: 140))
    }
}
