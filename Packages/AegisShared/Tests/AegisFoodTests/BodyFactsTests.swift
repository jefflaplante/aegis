import XCTest
@testable import AegisFood

/// Apple Health, as far as these tests need it. Every figure is invented.
private struct FakeHealth: BodyFactsSource {
    var facts: BodyFacts
    func bodyFacts() async -> BodyFacts { facts }
}

/// Sex, height and birth year go from Apple Health to fuel's settings.
@MainActor
final class BodyFactsTests: XCTestCase {
    private let all = FakeHealth(facts: BodyFacts(sex: "male", heightCm: 180, birthYear: 1990))

    private func make(_ fuel: FakeFuel? = nil) throws -> (FoodModel, FoodStore) {
        let store = try Fixture.store()
        return (FoodModel(store: store, gateway: fuel, now: { Fixture.at(4, 20) }), store)
    }

    private func queued(_ store: FoodStore) throws -> [String: Any] {
        var out: [String: Any] = [:]
        for action in try store.actions() where action.tool == "settings_set" {
            let args = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(action.args.utf8)) as? [String: Any])
            out.merge(args) { _, new in new }
        }
        return out
    }

    func testWhatHealthHasGoesToFuelWhenFuelHasNothing() async throws {
        let fuel = FakeFuel()
        let (model, store) = try make(fuel)

        let sent = await model.takeBodyFacts(from: all)

        XCTAssertEqual(sent, 3)
        let args = try queued(store)
        XCTAssertEqual(args["sex"] as? String, "male")
        XCTAssertEqual(args["height_cm"] as? Double, 180)
        XCTAssertEqual(args["birth_year"] as? Int, 1990)
        XCTAssertEqual(args.count, 3, "the year and nothing else of the date of birth")

        await model.sync()
        XCTAssertEqual(fuel.settings["sex"] as? String, "male")
        XCTAssertEqual(fuel.settings["height_cm"] as? Double, 180)
        XCTAssertEqual(fuel.settings["birth_year"] as? Int, 1990)
        XCTAssertEqual(try store.actions(), [])
        XCTAssertEqual(model.snapshot.settings.birthYear, 1990)
    }

    func testNothingInHealthSendsNothing() async throws {
        let (model, store) = try make()
        let sent = await model.takeBodyFacts(from: FakeHealth(facts: BodyFacts()))
        XCTAssertEqual(sent, 0)
        XCTAssertEqual(try store.actions(), [])
        XCTAssertNil(model.snapshot.settings.sex)
    }

    /// Health answers a refused read the way it answers an empty one, and
    /// "other" or "not set" for sex is no use to fuel: each field that is
    /// missing is left out, the rest still go.
    func testAMissingOrRefusedFieldIsLeftOut() async throws {
        let (model, store) = try make()
        let sent = await model.takeBodyFacts(from: FakeHealth(facts: BodyFacts(sex: nil, heightCm: 180, birthYear: nil)))
        XCTAssertEqual(sent, 1)
        XCTAssertEqual(try queued(store).keys.sorted(), ["height_cm"])
    }

    func testValuesFuelWouldRefuseAreNotSent() async throws {
        let (model, store) = try make()
        let odd = BodyFacts(sex: "other", heightCm: 18, birthYear: 2090)
        let sent = await model.takeBodyFacts(from: FakeHealth(facts: odd))
        XCTAssertEqual(sent, 0)
        XCTAssertEqual(try store.actions(), [])
    }

    func testUnchangedFactsAreNotSentAgain() async throws {
        let fuel = FakeFuel()
        let (model, store) = try make(fuel)
        await model.takeBodyFacts(from: all)
        await model.sync()
        let requests = fuel.actions.count

        let again = await model.takeBodyFacts(from: all)
        await model.sync()

        XCTAssertEqual(again, 0)
        XCTAssertEqual(fuel.actions.count, requests)
        XCTAssertEqual(try store.actions(), [])
    }

    func testAChangeInHealthFollowsThrough() async throws {
        let fuel = FakeFuel()
        let (model, store) = try make(fuel)
        await model.takeBodyFacts(from: all)
        await model.sync()

        let taller = FakeHealth(facts: BodyFacts(sex: "male", heightCm: 181.26, birthYear: 1990))
        let sent = await model.takeBodyFacts(from: taller)

        XCTAssertEqual(sent, 1)
        XCTAssertEqual(try queued(store)["height_cm"] as? Double, 181.3)
        await model.sync()
        XCTAssertEqual(fuel.settings["height_cm"] as? Double, 181.3)
        XCTAssertEqual(fuel.settings["sex"] as? String, "male")
    }

    /// fuel already has figures, set there by hand, and Health has others:
    /// nothing was ever sent from Health, so nothing counts as a change.
    func testFiguresFuelAlreadyHasAreLeftAlone() async throws {
        let fuel = FakeFuel()
        fuel.settings.merge(["sex": "female", "height_cm": 165.0, "birth_year": 1985]) { _, new in new }
        let (model, store) = try make(fuel)
        await model.sync()
        XCTAssertEqual(model.snapshot.settings.birthYear, 1985)

        let sent = await model.takeBodyFacts(from: all)

        XCTAssertEqual(sent, 0)
        XCTAssertEqual(try store.actions(), [])
        XCTAssertEqual(model.snapshot.settings.sex, "female")
    }

    func testOnlyTheFigureFuelLacksIsSent() async throws {
        let fuel = FakeFuel()
        fuel.settings["height_cm"] = 165.0
        let (model, store) = try make(fuel)
        await model.sync()

        let sent = await model.takeBodyFacts(from: all)

        XCTAssertEqual(sent, 2)
        XCTAssertEqual(try queued(store).keys.sorted(), ["birth_year", "sex"])
    }

    func testTheDemoSendsNothing() async throws {
        let store = try Fixture.store()
        let model = FoodModel(store: store, isDemo: true, now: { Fixture.at(4, 20) })
        let sent = await model.takeBodyFacts(from: all)
        XCTAssertEqual(sent, 0)
        XCTAssertEqual(try store.actions(), [])
    }
}
