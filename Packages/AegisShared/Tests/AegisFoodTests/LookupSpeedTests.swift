import XCTest
@testable import AegisFood

/// What one keystroke in the log sheet's box costs, on a log as full as
/// the phone keeps one. Every food is invented.
final class LookupSpeedTests: XCTestCase {
    /// 60 days of eight entries, 200 foods and 20 meals.
    static func fullLog() -> FoodSnapshot {
        var s = FoodSnapshot()
        let kinds = ["yogurt", "bread", "chicken", "rice", "lentils", "apple", "cheese", "granola", "soup", "salad"]
        var foods: [Food] = []
        for n in 0..<200 {
            let food = Food(
                id: Fixture.id(7, n), name: "Acme \(kinds[n % kinds.count]) \(n)", serving: [Serving(label: "1 cup", grams: 120)],
                per100g: ["kcal": 100 + Double(n), "protein": 5, "carbs": 12, "fat": 3])
            foods.append(food)
            s.foods[food.id] = food
        }
        s.meals = (0..<20).map { n in
            Meal(id: Fixture.id(8, n), name: "Acme \(kinds[n % kinds.count]) bowl \(n)", items: [MealItem(foodID: foods[n].id, grams: 100), MealItem(foodID: foods[n + 20].id, grams: 50)])
        }
        let now = Date()
        for day in 0..<60 {
            for n in 0..<8 {
                let at = now.addingTimeInterval(-Double(day) * 86_400 - Double(n) * 5_400)
                s.entries += Plate.entries([PlateItem(.food(foods[(day * 3 + n * 7) % 200], grams: 120))], at: at)
            }
        }
        return s
    }

    private func ms(_ runs: Int = 10, _ work: () -> Void) -> Double {
        work()
        let began = ContinuousClock.now
        for _ in 0..<runs { work() }
        let d = (ContinuousClock.now - began) / runs
        return Double(d.components.attoseconds) / 1e15 + Double(d.components.seconds) * 1000
    }

    /// Drawing the results once read the whole log for every row: over a
    /// second of the main thread a letter, on a fast Mac. It is read once now.
    @MainActor
    func testTheLogIsCountedOnceForAListNotOncePerRow() throws {
        let log = Self.fullLog()
        let store = try FoodStore()
        let now = Date()
        for food in log.foods.values { try store.save(food, now: now) }
        for meal in log.meals { try store.save(meal, now: now) }
        try store.save(log.entries, now: now)
        let model = FoodModel(store: store, now: { now })
        let hits = LocalSearch.hits("acme", in: model.snapshot)
        XCTAssertEqual(hits.count, 25)

        let perRow = ms(2) { for h in hits { _ = FoodPicks.pick(h.id, in: model.snapshot, hour: model.hourNow) } }
        let first = ms(2) {
            model.reload()
            for h in hits { _ = model.pick(h) }
        } - ms(2) { model.reload() }
        let again = ms { for h in hits { _ = model.pick(h) } }
        let letter = ms { _ = LocalSearch.hits("acme", in: model.snapshot) }
        print("SPEED rows: counted per row \(perRow) ms, first draw \(first) ms, later draws \(again) ms, own search \(letter) ms")
        XCTAssertLessThan(first * 5, perRow)
        XCTAssertLessThan(again * 5, perRow)
        // The same picks either way.
        func said(_ pick: FoodPick?) -> String { pick.map { "\($0.id) \($0.amount) \($0.near) \($0.uses)" } ?? "" }
        XCTAssertEqual(hits.map { said(model.pick($0)) }, hits.map { said(FoodPicks.pick($0.id, in: model.snapshot, hour: model.hourNow)) })
    }

    /// What is logged moves the counts at once.
    @MainActor
    func testLoggingCountsAgain() throws {
        let store = try Fixture.store()
        let model = FoodModel(store: store)
        XCTAssertEqual(model.pick(Fixture.lentils.id)?.uses, 0)
        model.add(PlateItem(.food(Fixture.lentils, grams: 150)))
        model.logPlate()
        XCTAssertEqual(model.pick(Fixture.lentils.id)?.uses, 1)
    }
}

/// Searching as the box does: letter by letter.
final class LookupTests: XCTestCase {
    private actor Asked {
        var all: [String] = []
        func add(_ q: String) { all.append(q) }
    }

    /// Answers every search with two reference foods, or refuses the first.
    private struct Reference: FoodGateway {
        let asked = Asked()
        var refusesFirst = false

        func sync(_ body: Data) async throws -> Data { throw FoodSyncError.offline }
        func query(_ body: Data) async throws -> Data {
            let q = try XCTUnwrap((try JSONSerialization.jsonObject(with: body) as? [String: Any])?["q"] as? String)
            await asked.add(q)
            if refusesFirst, await asked.all.count == 1 { throw FoodSyncError.refused("too many queries; wait a second and ask again") }
            return Data(#"{"hits":[{"kind":"ref","id":"r1","name":"Yogurt, plain"},{"kind":"ref","id":"r2","name":"Yeast, dry"}]}"#.utf8)
        }
    }

    @MainActor
    private func settled(_ model: FoodModel) async throws {
        for _ in 0..<400 where model.searching { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertFalse(model.searching)
    }

    @MainActor
    func testTypingOnShowsWhatFitsAtOnceAndASearchIsAskedOnce() async throws {
        let gateway = Reference()
        let model = FoodModel(store: try Fixture.store(), gateway: gateway)
        model.search("ye")
        XCTAssertEqual(model.hits, [])
        try await settled(model)
        XCTAssertEqual(model.hits.map(\.id), ["r1", "r2"])

        model.search("yea")
        XCTAssertEqual(model.hits.map(\.id), ["r2"], "from the shorter search, before any answer")
        XCTAssertTrue(model.searching)
        try await settled(model)

        // Back a letter: known, nothing asked.
        model.search("ye")
        XCTAssertFalse(model.searching)
        XCTAssertEqual(model.hits.map(\.id), ["r1", "r2"])
        let asked = await gateway.asked.all
        XCTAssertEqual(asked, ["ye", "yea"])

        model.forgetSearches()
        XCTAssertEqual(model.hits, [])
        model.search("ye")
        XCTAssertTrue(model.searching, "another visit asks again")
        model.forgetSearches()
    }

    @MainActor
    func testFastTypingAsksOnlyForTheLastLetterAndARefusalIsAskedAgain() async throws {
        let gateway = Reference(refusesFirst: true)
        let model = FoodModel(store: try Fixture.store(), gateway: gateway)
        for q in ["yo", "yog", "yogu"] { model.search(q) }
        try await settled(model)
        XCTAssertEqual(model.hits.map(\.id), ["r1", "r2"])
        let asked = await gateway.asked.all
        XCTAssertEqual(asked, ["yogu", "yogu"])
    }

    /// Several ticked, one amount changed in the list, all logged at once.
    @MainActor
    func testSeveralFoundFoodsAreLoggedTogether() throws {
        let model = FoodModel(store: try Fixture.store())
        model.search("acme")
        let chosen = Array(model.hits.filter { $0.kind == "food" }.prefix(3))
        chosen.forEach { model.toggle($0) }
        XCTAssertEqual(model.plate.count, 3)
        let line = try XCTUnwrap(model.plateItem(chosen[0].id))
        model.change(line.id) { FoodUnits.step($0, by: 1, foods: model.snapshot.foods) }
        XCTAssertNotEqual(model.plateItem(chosen[0].id), line)
        model.toggle(chosen[1])
        model.logPlate()
        XCTAssertEqual(Set(model.lastLogged.compactMap(\.foodID)), [chosen[0].id, chosen[2].id])
        XCTAssertEqual(model.plate, [])
    }
}

#if os(macOS)
import AegisDesign
import AppKit
import SwiftUI

/// The log sheet's states as PNG files, when AEGIS_SNAPSHOT_DIR names a
/// directory.
final class FoodLogSnapshotTests: XCTestCase {
    @MainActor
    func testRenderTheLogSheet() throws {
        guard let directory = ProcessInfo.processInfo.environment["AEGIS_SNAPSHOT_DIR"], !directory.isEmpty else {
            throw XCTSkip("Set AEGIS_SNAPSHOT_DIR to render the food log.")
        }
        let out = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        for state in [nil, .picked, .units, .typing, .line, .logged, .more] as [FoodLogDemo?] {
            let host = NSHostingView(rootView: FoodLogSheet(model: FoodModel.standard(demo: true), demo: state).environment(\.colorScheme, .dark))
            host.frame = CGRect(x: 0, y: 0, width: 393, height: 780)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(1))
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: out.appendingPathComponent("log-\(state?.rawValue ?? "open").png"))
        }
    }
}
#endif
