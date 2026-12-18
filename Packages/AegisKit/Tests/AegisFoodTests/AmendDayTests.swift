import Foundation
import XCTest
@testable import AegisFood

/// Amending an earlier day from the log sheet: the plate, a copy and a
/// coffee go onto the day chosen until the sheet goes back to today.
@MainActor
final class AmendDayTests: XCTestCase {
    /// 20:00 local on 4 March 2026; the day ends at 04:00 by default.
    private let now = FoodTime.calendar().date(from: DateComponents(year: 2026, month: 3, day: 4, hour: 20, minute: 0))!

    private func make() throws -> (FoodModel, FoodStore) {
        let store = try Fixture.store()
        let model = FoodModel(store: store, gateway: nil, now: { [now] in now })
        return (model, store)
    }

    func testThePlateGoesOntoTheDayBeingAmended() throws {
        let (model, _) = try make()
        XCTAssertEqual(model.today, "2026-03-04")
        XCTAssertFalse(model.amending)
        XCTAssertEqual(model.plateMoment, now)

        model.addTo("2026-03-01")
        XCTAssertTrue(model.amending)
        XCTAssertEqual(model.targetDay, "2026-03-01")
        // That date at the present clock time.
        XCTAssertEqual(FoodTime.day(model.plateMoment), "2026-03-01")
        XCTAssertEqual(FoodTime.calendar().component(.hour, from: model.plateMoment), 20)

        model.add(PlateItem(.food(Fixture.lentils, grams: 100)))
        model.logPlate()
        XCTAssertEqual(model.snapshot.entries(on: "2026-03-01").map(\.name), ["Acme lentils"])
        XCTAssertTrue(model.todayEntries.isEmpty)
        // Still amending: more may follow.
        XCTAssertEqual(model.targetDay, "2026-03-01")

        model.log(coffee: Coffee.standard)
        XCTAssertEqual(model.snapshot.entries(on: "2026-03-01").count, 2)

        model.addTo(nil)
        XCTAssertFalse(model.amending)
        model.add(PlateItem(.food(Fixture.rice, grams: 100)))
        model.logPlate()
        XCTAssertEqual(model.todayEntries.map(\.name), ["Acme brown rice"])
    }

    func testACopyGoesOntoTheDayBeingAmended() throws {
        let (model, store) = try make()
        try store.save([Fixture.entry("a1", day: 1, hour: 9, zone: .current)], now: now)
        model.reload()
        model.addTo("2026-03-02")
        XCTAssertEqual(model.copy(from: "2026-03-01"), 1)
        XCTAssertEqual(model.snapshot.entries(on: "2026-03-02").map(\.copiedFrom), ["a1"])
        XCTAssertTrue(model.todayEntries.isEmpty)
        XCTAssertEqual(model.drinksLeftOut(from: "2026-03-01"), 0)
    }

    /// Today, a day not begun and a day older than the phone keeps are
    /// not amended: the sheet adds to today.
    func testOnlyAnEarlierDayThePhoneHoldsIsAmended() throws {
        let (model, _) = try make()
        for day in ["2026-03-04", "2026-03-05", FoodTime.addDays("2026-03-04", -(FoodStore.keepDays + 1)), "nonsense"] {
            model.addTo(day)
            XCTAssertFalse(model.amending, day)
            XCTAssertEqual(model.targetDay, "2026-03-04", day)
        }
        model.addTo(model.oldestAmendable)
        XCTAssertTrue(model.amending)
    }

    /// Before the day's end the clock would put a time on the day before,
    /// so an earlier day takes noon.
    func testMomentOnAnEarlierDay() {
        let early = FoodTime.calendar().date(from: DateComponents(year: 2026, month: 3, day: 5, hour: 2, minute: 30))!
        // 02:30 on the 5th is still the 4th of the log.
        XCTAssertEqual(FoodTime.moment(on: "2026-03-04", now: early, dayEnd: 240), early)
        let moment = FoodTime.moment(on: "2026-03-02", now: early, dayEnd: 240)
        XCTAssertEqual(FoodTime.day(moment), "2026-03-02")
        XCTAssertEqual(FoodTime.calendar().component(.hour, from: moment), 12)
        XCTAssertEqual(FoodTime.logDay(moment, dayEnd: 240), "2026-03-02")
        // With the day ending at midnight the clock time stands.
        let late = FoodTime.moment(on: "2026-03-02", now: early, dayEnd: 0)
        XCTAssertEqual(FoodTime.calendar().component(.hour, from: late), 2)
    }
}
