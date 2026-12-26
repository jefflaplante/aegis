import AegisCore
import XCTest

@testable import AegisFood

/// The Caffeine and Water widget's figures: both kinds of tap counted in,
/// and when its one timeline draws again. Every figure is invented.
final class DrinksTests: XCTestCase {
    private let utc = Fixture.utc

    private var stored: FoodGlance {
        var glance = FoodGlance(dayEnd: DayEnd.midnight)
        var settings = WaterSettings()
        settings.dayEnd = DayEnd.midnight
        glance.water = WaterGlance(byDay: [Fixture.day(4): 1000], lastAt: Fixture.at(4, 9), settings: settings)
        return glance
    }

    func testBothHalvesCountTheirOwnTaps() throws {
        var coffee = CoffeeTaps()
        coffee.add(Coffee.standard, at: Fixture.at(4, 11, 59), id: "c")
        var water = WaterTaps()
        water.add(ml: 473, at: Fixture.at(4, 11, 59), id: "w")
        let glance = try XCTUnwrap(DrinksGlance.glance(stored, coffee: coffee, water: water, zone: utc))
        XCTAssertEqual(glance.water(at: Fixture.at(4, 12), zone: utc)?.ml, 1473)
        XCTAssertEqual(glance.caffeine(at: Fixture.at(4, 12), zone: utc).today, Coffee.standard.caffeine, accuracy: 0.001)
        // Without taps each half is as the app left it.
        let plain = try XCTUnwrap(DrinksGlance.glance(stored, coffee: CoffeeTaps(), water: WaterTaps(), zone: utc))
        XCTAssertEqual(plain.water(at: Fixture.at(4, 12), zone: utc)?.ml, 1000)
        XCTAssertEqual(plain.caffeine(at: Fixture.at(4, 12), zone: utc).today, 0)
        // Nothing from the app yet: both halves say to open it.
        XCTAssertNil(DrinksGlance.glance(nil, coffee: coffee, water: water, zone: utc))
    }

    func testAFileFromBeforeWaterLeavesOnlyTheWaterHalfEmpty() throws {
        var coffee = CoffeeTaps()
        coffee.add(Coffee.standard, at: Fixture.at(4, 11), id: "c")
        var water = WaterTaps()
        water.add(ml: 473, at: Fixture.at(4, 11), id: "w")
        let glance = try XCTUnwrap(
            DrinksGlance.glance(FoodGlance(dayEnd: DayEnd.midnight), coffee: coffee, water: water, zone: utc))
        XCTAssertNil(glance.water(at: Fixture.at(4, 12), zone: utc))
        XCTAssertGreaterThan(glance.caffeine(at: Fixture.at(4, 12), zone: utc).today, 0)
    }

    func testTheTimelineMovesOnForEitherUndoAndAtTheDaysEnd() {
        let now = Fixture.at(4, 12)
        var coffee = CoffeeTaps()
        coffee.add(Coffee.standard, at: now.addingTimeInterval(-30), id: "c")
        var water = WaterTaps()
        water.add(ml: 473, at: now.addingTimeInterval(-90), id: "w")
        let dates = DrinksGlance.moments(now: now, glance: stored, coffee: coffee, water: water, zone: utc)
        XCTAssertEqual(dates.first, now)
        XCTAssertEqual(dates, dates.sorted())
        XCTAssertEqual(Set(dates).count, dates.count)
        // Where each offer to take a tap back ends.
        XCTAssertTrue(dates.contains(now.addingTimeInterval(90)))
        XCTAssertTrue(dates.contains(now.addingTimeInterval(30)))
        // Half-hourly for twelve hours, and just after midnight ends the day.
        XCTAssertTrue(dates.contains(now.addingTimeInterval(12 * 3600)))
        XCTAssertTrue(dates.contains(Fixture.at(5, 0).addingTimeInterval(1)))
        XCTAssertEqual(dates.count, 1 + 24 + 2 + 1)
    }
}
