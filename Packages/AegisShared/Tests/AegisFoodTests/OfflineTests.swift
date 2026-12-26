import Foundation
import XCTest
@testable import AegisFood

/// The server cannot be reached: everything can still be logged, is there
/// after the app was closed, and goes over once when the server is back.
@MainActor
final class OfflineTests: XCTestCase {
    func testAMealWaterAndASupplementWaitThroughARelaunch() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("offline-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("food.sqlite")
        let now = Fixture.at(2, 13)
        let fuel = FakeFuel()

        // Connected once, so the library is on the server.
        do {
            let store = try FoodStore(url: file)
            for food in Fixture.foods.values { try store.save(food, now: now) }
            try store.save(Fixture.bowl, now: now)
            try store.save(Fixture.magnesium, now: now)
            let model = FoodModel(store: store, gateway: fuel, now: { now })
            await model.sync()
            XCTAssertEqual(try store.outbox().count, 0)
        }

        // Out of reach: logged, and tried in vain.
        fuel.offline = true
        do {
            let store = try FoodStore(url: file)
            let model = FoodModel(store: store, gateway: fuel, now: { now })
            model.add(PlateItem(.meal(Fixture.bowl, servings: 1, items: Plate.items(of: Fixture.bowl, servings: 1, foods: model.snapshot.foods))))
            model.logPlate()
            model.logWater(ml: 300)
            let line = try XCTUnwrap(
                Due.lines(on: model.today, supplements: model.snapshot.supplements, doses: model.snapshot.doses, settings: model.snapshot.settings)
                    .first { $0.supplement.id == Fixture.magnesium.id })
            model.take(line)
            await model.sync()
            XCTAssertNil(model.problem)
        }

        // Closed and opened again, still out of reach.
        let store = try FoodStore(url: file)
        let model = FoodModel(store: store, gateway: fuel, now: { now })
        await model.sync()
        XCTAssertEqual(model.todayEntries.count, 1)
        XCTAssertEqual(model.snapshot.waters.count, 1)
        XCTAssertEqual(try store.outbox().count, 3)
        for type in ["entry", "water", "dose"] { XCTAssertEqual(fuel.ids(type), [], type) }

        // Back: each once, and nothing is left waiting.
        fuel.offline = false
        await model.sync()
        await model.sync()
        XCTAssertEqual(try store.outbox().count, 0)
        for type in ["entry", "water", "dose"] { XCTAssertEqual(fuel.ids(type).count, 1, type) }
        XCTAssertEqual(fuel.requests.suffix(2).map { ($0["records"] as? [Any])?.count ?? 0 }.sorted(), [0, 3])
    }
}
