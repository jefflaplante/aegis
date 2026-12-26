import XCTest
@testable import AegisFood

/// An invented weight history: 1,234 weighings from 2019 on, with gaps,
/// read in pages the way Apple Health hands them over.
final class HealthBackfillTests: XCTestCase {
    private struct Stop: Error {}

    /// Health, as far as the backfill sees it: readings in order, an
    /// anchor that is a count of how many have been handed over.
    private final class FakeHealth {
        var readings: [HealthBackfill.Reading] = []
        var deleted: [String] = []
        var deletedSeen = 0
        var calls = 0
        var failOnCall: Int?

        func page(_ anchor: String?, _ limit: Int) throws -> HealthBackfill.Page {
            calls += 1
            if calls == failOnCall { throw Stop() }
            let from = anchor.flatMap { Int($0) } ?? 0
            let slice = Array(readings.dropFirst(from).prefix(limit))
            let gone = Array(deleted.dropFirst(deletedSeen))
            deletedSeen = deleted.count
            return HealthBackfill.Page(added: slice, deleted: gone, anchor: String(from + slice.count))
        }
    }

    private func history(_ count: Int) -> [HealthBackfill.Reading] {
        let start = Fixture.at(1, 7, 0, month: 1) .addingTimeInterval(-7 * 365 * 86_400)
        return (0..<count).map { i in
            // A weighing most days, none for the 200 days after the 400th.
            let day = i < 400 ? i : i + 200
            return HealthBackfill.Reading(
                id: String(format: "00000000-0000-4000-8000-%012d", i).uppercased(),
                at: start.addingTimeInterval(Double(day) * 2 * 86_400), value: 82 - Double(i % 50) * 0.1)
        }
    }

    func testTheWholeHistoryIsQueuedInPages() async throws {
        let store = try FoodStore()
        let health = FakeHealth()
        health.readings = history(1_234)
        let queued = await HealthBackfill.run(.weight, into: store, zone: Fixture.utc) { try health.page($0, $1) }
        XCTAssertEqual(queued, 1_234)
        // 500, 500, 234 and the empty page that ends it.
        XCTAssertEqual(health.calls, 4)
        let outbox = try store.outbox()
        XCTAssertEqual(outbox.count, 1_234)
        XCTAssertTrue(outbox.allSatisfy { $0.type == .weight })
        XCTAssertEqual(try store.text("hk_anchor_weight"), "1234")
        // Ids are Health's, in lower case; the figure is to 2 places.
        let first = try XCTUnwrap(try store.json(.weight, id: "00000000-0000-4000-8000-000000000001"))
        XCTAssertTrue(first.contains("\"kg\":81.9"), first)

        // Nothing new: one empty page, nothing queued again.
        let again = await HealthBackfill.run(.weight, into: store, zone: Fixture.utc) { try health.page($0, $1) }
        XCTAssertEqual(again, 0)
        XCTAssertEqual(health.calls, 5)
        XCTAssertEqual(try store.outbox().count, 1_234)
    }

    func testAReadCutShortGoesOnFromItsPage() async throws {
        let store = try FoodStore()
        let health = FakeHealth()
        health.readings = history(1_234)
        health.failOnCall = 2
        let part = await HealthBackfill.run(.weight, into: store, zone: Fixture.utc) { try health.page($0, $1) }
        XCTAssertEqual(part, 500)
        XCTAssertEqual(try store.text("hk_anchor_weight"), "500")

        health.failOnCall = nil
        let rest = await HealthBackfill.run(.weight, into: store, zone: Fixture.utc) { try health.page($0, $1) }
        XCTAssertEqual(rest, 734)
        XCTAssertEqual(Set(try store.outbox().map(\.recordID)).count, 1_234)
    }

    func testAPageQueuedTwiceIsTheSameRecords() async throws {
        // The anchor is lost after a page was queued: the page comes again.
        let store = try FoodStore()
        let health = FakeHealth()
        health.readings = history(300)
        _ = await HealthBackfill.run(.weight, into: store, zone: Fixture.utc) { try health.page($0, $1) }
        try store.setText("hk_anchor_weight", nil)
        let again = await HealthBackfill.run(.weight, into: store, zone: Fixture.utc) { try health.page($0, $1) }
        XCTAssertEqual(again, 300)
        XCTAssertEqual(try store.outbox().count, 300)
    }

    func testAReadingDeletedInHealthIsSentAsARemoval() async throws {
        let store = try FoodStore()
        let health = FakeHealth()
        health.readings = history(3)
        _ = await HealthBackfill.run(.weight, into: store, zone: Fixture.utc) { try health.page($0, $1) }
        health.deleted = [health.readings[1].id]
        health.readings.append(HealthBackfill.Reading(id: "NEW-ONE", at: Fixture.at(2, 7, 0), value: 80.126))
        let queued = await HealthBackfill.run(.weight, into: store, zone: Fixture.utc) { try health.page($0, $1) }
        XCTAssertEqual(queued, 2)
        let gone = try XCTUnwrap(try store.json(.weight, id: "00000000-0000-4000-8000-000000000001"))
        XCTAssertTrue(gone.contains("\"deleted\":true"), gone)
        let new = try XCTUnwrap(try store.json(.weight, id: "new-one"))
        XCTAssertTrue(new.contains("\"kg\":80.13"), new)
    }

    func testWaistHasItsOwnAnchorAndRecords() async throws {
        let store = try FoodStore()
        let health = FakeHealth()
        health.readings = [HealthBackfill.Reading(id: "W1", at: Fixture.at(2, 7, 0), value: 88.456), .init(id: "W0", at: Fixture.at(1), value: 0)]
        let queued = await HealthBackfill.run(.waist, into: store, zone: Fixture.utc) { try health.page($0, $1) }
        // A reading of nothing is not one.
        XCTAssertEqual(queued, 1)
        XCTAssertEqual(try store.outbox().map(\.type), [.waist])
        XCTAssertEqual(try store.text("hk_anchor_waist"), "2")
        XCTAssertNil(try store.text("hk_anchor_weight"))
        XCTAssertTrue(try XCTUnwrap(try store.json(.waist, id: "w1")).contains("\"cm\":88.46"))
    }
}
