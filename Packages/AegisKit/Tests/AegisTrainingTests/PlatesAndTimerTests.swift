import XCTest
@testable import AegisTraining

final class PlatesTests: XCTestCase {
    func testPoundPlates() {
        let load = Plates.load(total: 225, bar: 45, unit: .lb)
        XCTAssertEqual(load?.perSide, [45, 45])
        XCTAssertEqual(load?.line, "45 bar + 45 x 2 per side")
        XCTAssertEqual(Plates.load(total: 190, bar: 45, unit: .lb)?.perSide, [45, 25, 2.5])
        XCTAssertEqual(Plates.load(total: 190, bar: 45, unit: .lb)?.line, "45 bar + 45, 25, 2.5 per side")
        XCTAssertEqual(Plates.load(total: 315, bar: 45, unit: .lb)?.perSide, [45, 45, 45])
        XCTAssertEqual(Plates.load(total: 135, bar: 35, unit: .lb)?.perSide, [45, 5])
    }

    func testKilogramPlates() {
        XCTAssertEqual(Plates.load(total: 100, bar: 20, unit: .kg)?.perSide, [25, 15])
        XCTAssertEqual(Plates.load(total: 62.5, bar: 20, unit: .kg)?.perSide, [20, 1.25])
        XCTAssertEqual(Plates.load(total: 62.5, bar: 20, unit: .kg)?.line, "20 bar + 20, 1.25 per side")
        XCTAssertEqual(Plates.load(total: 140, bar: 20, unit: .kg)?.perSide, [25, 25, 10])
    }

    func testTheBarAloneAndLessThanTheBar() {
        XCTAssertEqual(Plates.load(total: 45, bar: 45, unit: .lb)?.perSide, [])
        XCTAssertEqual(Plates.load(total: 45, bar: 45, unit: .lb)?.line, "45 bar only")
        XCTAssertNil(Plates.load(total: 40, bar: 45, unit: .lb))
    }

    func testAWeightThePlatesCannotMake() {
        let load = Plates.load(total: 188, bar: 45, unit: .lb)
        XCTAssertEqual(load?.perSide, [45, 25])
        XCTAssertEqual(load?.remainder ?? 0, 3, accuracy: 1e-9)
        XCTAssertEqual(load?.line, "45 bar + 45, 25 per side (3 lb short)")
    }

    func testFigures() {
        XCTAssertEqual(Fmt.number(185), "185")
        XCTAssertEqual(Fmt.number(187.5), "187.5")
        XCTAssertEqual(Fmt.number(41.25), "41.25")
        XCTAssertEqual(Fmt.clock(125), "2:05")
        XCTAssertEqual(Fmt.clock(3725), "1:02:05")
        XCTAssertEqual(Fmt.duration(3900), "1 h 05 min")
        XCTAssertEqual(Fmt.volume(1000, in: .kg), "1,000 kg")
        XCTAssertEqual(Fmt.volume(1000, in: .lb), "2,205 lb")
    }
}

final class RestTimerTests: XCTestCase {
    private let t0 = Fixture.at(2, 18, 0)

    func testItIsAnEndTime() throws {
        let timer = try XCTUnwrap(RestTimer.start(seconds: 120, now: t0))
        XCTAssertEqual(timer.endAt, t0.addingTimeInterval(120))
        XCTAssertEqual(timer.remainingSeconds(now: t0), 120)
        // Nothing ticked in between: the answer comes from the clock.
        XCTAssertEqual(timer.remainingSeconds(now: t0.addingTimeInterval(45)), 75)
        XCTAssertEqual(timer.progress(now: t0.addingTimeInterval(30)), 0.25, accuracy: 1e-9)
        XCTAssertFalse(timer.isOver(now: t0.addingTimeInterval(119.9)))
        XCTAssertEqual(timer.remainingSeconds(now: t0.addingTimeInterval(119.9)), 1, "a part of a second still shows 0:01")
        XCTAssertTrue(timer.isOver(now: t0.addingTimeInterval(120)))
        XCTAssertEqual(timer.remainingSeconds(now: t0.addingTimeInterval(500)), 0)
        XCTAssertEqual(timer.progress(now: t0.addingTimeInterval(500)), 1)
    }

    func testNoRestMeansNoTimer() {
        XCTAssertNil(RestTimer.start(seconds: 0, now: t0))
    }

    func testThirtyMoreSeconds() throws {
        let timer = try XCTUnwrap(RestTimer.start(seconds: 60, now: t0))
        let more = timer.adding(30, now: t0.addingTimeInterval(50))
        XCTAssertEqual(more.endAt, t0.addingTimeInterval(90))
        XCTAssertEqual(more.total, 90)
        XCTAssertEqual(more.remainingSeconds(now: t0.addingTimeInterval(50)), 40)
        // Already over: thirty seconds from now, not from the old end.
        let late = timer.adding(30, now: t0.addingTimeInterval(100))
        XCTAssertEqual(late.endAt, t0.addingTimeInterval(130))
    }

    func testItSurvivesBeingStored() throws {
        let timer = try XCTUnwrap(RestTimer.start(seconds: 90, now: t0))
        let data = try JSONEncoder().encode(timer)
        XCTAssertEqual(try JSONDecoder().decode(RestTimer.self, from: data), timer)
    }
}
