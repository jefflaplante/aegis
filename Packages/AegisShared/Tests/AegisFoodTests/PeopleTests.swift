import AegisCore
import XCTest
@testable import AegisFood

/// The widgets' taps and the reminders' buttons go to the person they were
/// made for, whoever is signed in when they land.
final class PeopleTests: XCTestCase {
    private let alice = RecordsPerson(id: "00000000000000aa", principal: "m_alice")
    private let now = Date(timeIntervalSince1970: 1_767_700_000)

    override func setUp() {
        StoreRoot.override = FileManager.default.temporaryDirectory.appendingPathComponent("people-\(UUID().uuidString)")
    }

    override func tearDown() {
        if let root = StoreRoot.override { try? FileManager.default.removeItem(at: root) }
        StoreRoot.override = nil
    }

    private func store(_ person: RecordsPerson) throws -> FoodStore { try FoodStore(url: FoodStore.defaultURL(for: person)) }

    func testAWaterReminderLogsToItsOwnPerson() throws {
        let action = WaterNudgePlan.smallAction
        XCTAssertNotNil(WaterNudges.handle(action: action, userInfo: ["food_person": alice.id], now: now))
        XCTAssertEqual(try store(alice).snapshot().waters.count, 1)
        XCTAssertEqual(try store(.original).snapshot().waters.count, 0)
        // A reminder from before there were people is the owner's.
        XCTAssertNotNil(WaterNudges.handle(action: action, userInfo: [:], now: now))
        XCTAssertEqual(try store(.original).snapshot().waters.count, 1)
        XCTAssertEqual(try store(alice).snapshot().waters.count, 1)
        XCTAssertNil(WaterNudges.handle(action: action, userInfo: ["food_person": "../x"], now: now))
    }

    func testTakenGoesToItsOwnPerson() throws {
        for person in [alice, .original] {
            try store(person).save(
                Supplement(id: "s-1", name: "Iron", schedule: Schedule(slots: ["morning"])), now: now)
        }
        XCTAssertTrue(SupplementReminders.handle(
            action: ReminderPlan.takenAction, userInfo: ["food_slot": "morning", "food_person": alice.id], delivered: now, now: now))
        XCTAssertEqual(try store(alice).snapshot().doses.count, 1)
        XCTAssertEqual(try store(.original).snapshot().doses.count, 0)
    }

    func testTapsKeepTheirPerson() throws {
        var taps = WaterTaps()
        taps.add(ml: 250, at: now)
        taps.add(ml: 500, at: now.addingTimeInterval(5), person: alice.tag)
        XCTAssertEqual(taps.of(nil).taps.map(\.ml), [250])
        XCTAssertEqual(taps.of(alice.tag).taps.map(\.ml), [500])
        // Undo never takes back someone else's.
        XCTAssertTrue(taps.undo(at: now.addingTimeInterval(10)))
        XCTAssertEqual(taps.taps.map(\.ml), [500])
        XCTAssertFalse(taps.undo(at: now.addingTimeInterval(10)))
        var coffees = CoffeeTaps()
        coffees.add(Coffee.standard, at: now, person: alice.tag)
        XCTAssertFalse(coffees.undo(at: now))
        XCTAssertEqual(coffees.except(alice.tag).taps.count, 0)
        // A file from the version before reads as the owner's.
        let old = try JSONDecoder().decode(WaterTaps.self, from: Data(#"{"taps":[{"id":"a","at":0,"ml":100}]}"#.utf8))
        XCTAssertEqual(old.of(nil).taps.count, 1)
    }

    @MainActor
    func testTheWidgetsFileSaysWhoseItIs() throws {
        let owner = FoodModel(store: try store(.original))
        XCTAssertNil(owner.glance(at: now).person)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(owner.glance(at: now)), as: UTF8.self).contains("person"))
        XCTAssertEqual(FoodModel(store: try store(alice), person: alice).glance(at: now).person, alice.id)
    }
}
