import XCTest
@testable import AegisFood

/// A bottle nothing knows, built as a drink: the kinds, the arithmetic of
/// one pour, and the food record that goes to fuel. The figures are held
/// to fuel's own test (`TestDrinkBuiltFromAKind`).
@MainActor
final class BottleTests: XCTestCase {
    private func kind(_ id: String) throws -> BottleKind { try XCTUnwrap(BottleKind.bundled.first { $0.id == id }) }

    private func record(_ food: Food) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(food)) as? [String: Any])
    }

    // MARK: The kinds

    func testTheBundledKindsAreFuelsTable() throws {
        let kinds = BottleKind.bundled
        XCTAssertEqual(kinds.count, 20)
        XCTAssertEqual(Set(kinds.map(\.id)).count, 20)
        XCTAssertEqual(kinds.first?.id, "bourbon")
        for k in kinds {
            XCTAssertTrue(BottleKind.groups.contains(k.group), k.id)
            XCTAssertNotNil(k.fdcID, k.id)
            XCTAssertTrue(k.abv > 0 && k.ml > 0 && k.carbsPer100g >= 0, k.id)
            // A distilled spirit, and only one, carries none: exactly.
            XCTAssertEqual(k.group == "spirit", k.exact, k.id)
            if k.exact { XCTAssertEqual(k.carbsPer100g, 0, k.id) }
        }
        XCTAssertEqual(try kind("bourbon").abv, 40)
        XCTAssertEqual(try kind("bourbon").ml, 44)
        XCTAssertEqual(try kind("wine_red").carbsPer100g, 2.61)
        XCTAssertEqual(try kind("beer").carbsPer100g, 3.55)
        XCTAssertEqual(try kind("liqueur").carbsPer100g, 32.2)
        XCTAssertEqual(try kind("liqueur_cream").abv, 17)
    }

    func testFuelsListReplacesTheBundledOneAndABadOneDoesNot() throws {
        XCTAssertEqual(BottleKind.cached(nil), BottleKind.bundled)
        XCTAssertEqual(BottleKind.cached("not json"), BottleKind.bundled)
        XCTAssertEqual(BottleKind.cached(#"{"kinds": []}"#), BottleKind.bundled)
        // What fuel's `drink_kinds` answers with, key for key.
        let answer = #"{"kinds": [{"id": "bourbon", "name": "Bourbon", "group": "spirit", "carbs_per_100g": 0, "exact": true, "abv": 40, "ml": 44, "fdc_id": 174815}, {"id": "cider", "name": "Cider", "group": "beer", "carbs_per_100g": 5.9, "exact": false, "abv": 5, "ml": 355, "fdc_id": 1}]}"#
        let kinds = BottleKind.cached(answer)
        XCTAssertEqual(kinds.map(\.id), ["bourbon", "cider"])
        XCTAssertEqual(kinds[0], try kind("bourbon"))
        XCTAssertEqual(kinds[1].carbsPer100g, 5.9)
    }

    func testTheListIsAskedOfFuelAndKept() async throws {
        let store = try Fixture.store()
        let gateway = KindsGateway(answer: #"{"kinds": [{"id": "gin", "name": "Gin", "group": "spirit", "carbs_per_100g": 0, "exact": true, "abv": 40, "ml": 44, "fdc_id": 174815}]}"#)
        let model = FoodModel(store: store, gateway: gateway, now: { Fixture.at(4) })
        XCTAssertEqual(model.bottleKinds, BottleKind.bundled)
        let fresh = await model.refreshBottleKinds()
        XCTAssertEqual(fresh.map(\.id), ["gin"])
        XCTAssertEqual(gateway.asked, [#"{"op":"drink_kinds"}"#])
        // Kept: a model with no gateway has fuel's list.
        XCTAssertEqual(FoodModel(store: store, now: { Fixture.at(4) }).bottleKinds.map(\.id), ["gin"])
        // No answer: what the phone has stays.
        let silent = FoodModel(store: store, gateway: KindsGateway(answer: nil), now: { Fixture.at(4) })
        let kept = await silent.refreshBottleKinds()
        XCTAssertEqual(kept.map(\.id), ["gin"])
    }

    // MARK: One pour

    func testProofAndFluidOunces() {
        XCTAssertEqual(Proof.of(abv: 45), 90)
        XCTAssertEqual(Proof.abv(proof: 101), 50.5)
        XCTAssertEqual(FluidOunce.of(ml: 44), 1.49, accuracy: 0.005)
        XCTAssertEqual(FluidOunce.ml(oz: 1.5), 44.36, accuracy: 0.005)
        XCTAssertEqual(FluidOunce.of(ml: 355), 12.0, accuracy: 0.005)
    }

    /// A bourbon at 45%: no carbohydrate, and that is a fact, not an
    /// estimate. fuel's figures for the same bottle: 37.79 g of alcohol
    /// and 264.52 kcal per 100 g.
    func testABourbonAt45Percent() throws {
        var draft = BottleDraft(kind: try kind("bourbon"))
        XCTAssertEqual(draft.abv, 40)
        XCTAssertEqual(draft.ml, 44)
        XCTAssertFalse(draft.canSave, "no name yet")
        draft.name = " Acme bourbon "
        draft.brand = "Acme"
        draft.abv = 45
        let pour = try XCTUnwrap(draft.pour)
        XCTAssertEqual(pour.alcoholG, 44 * 0.45 * 0.789, accuracy: 0.001)
        XCTAssertEqual(pour.alcoholG, 15.62, accuracy: 0.005)
        XCTAssertEqual(pour.grams, 44 * 0.9396, accuracy: 0.001)
        XCTAssertEqual(pour.carbsG, 0)
        XCTAssertEqual(pour.kcal, 7 * pour.alcoholG, accuracy: 0.001)
        XCTAssertEqual(pour.drinks(stdDrinkG: 14), 1.12)
        XCTAssertFalse(draft.carbsEstimated)

        let food = try XCTUnwrap(draft.food(barcode: "0000000000017"))
        XCTAssertEqual(food.name, "Acme bourbon")
        XCTAssertEqual(food.brand, "Acme")
        XCTAssertEqual(food.barcode, "0000000000017")
        XCTAssertEqual(food.source, "mine")
        XCTAssertTrue(food.confirmed)
        XCTAssertNil(food.partial)
        XCTAssertEqual(food.drink, DrinkServing(ml: 44, abv: 45, kind: "bourbon"))
        XCTAssertEqual(food.serving, [Serving(label: "44 ml", grams: 41.34)])
        XCTAssertEqual(food.per100g["carbs"], 0)
        XCTAssertEqual(food.per100g[Alcohol.key] ?? 0, 37.79, accuracy: 0.01)
        XCTAssertEqual(food.per100g["kcal"] ?? 0, 264.52, accuracy: 0.02)
        // One serving of the food is the pour.
        XCTAssertEqual(food.nutrients(grams: 41.34).alcohol, pour.alcoholG, accuracy: 0.01)
    }

    func testTheRecordSentForABottle() throws {
        var draft = BottleDraft(kind: try kind("bourbon"))
        draft.name = "Acme bourbon"
        draft.abv = 45
        let sent = try record(try XCTUnwrap(draft.food(barcode: "0000000000017")))
        XCTAssertEqual(sent["name"] as? String, "Acme bourbon")
        XCTAssertEqual(sent["barcode"] as? String, "0000000000017")
        let drink = try XCTUnwrap(sent["drink"] as? [String: Any])
        // No carbs_estimated for a spirit: fuel reads its absence as false.
        XCTAssertEqual(Set(drink.keys), ["ml", "abv", "kind"])
        XCTAssertEqual(drink["kind"] as? String, "bourbon")
        XCTAssertEqual(drink["abv"] as? Double, 45)
        XCTAssertEqual(drink["ml"] as? Double, 44)
        let per = try XCTUnwrap(sent["per_100g"] as? [String: Double])
        XCTAssertEqual(Set(per.keys), ["kcal", "carbs", "alcohol_g"])
        XCTAssertNil(sent["partial"])

        var liqueur = BottleDraft(kind: try kind("liqueur"))
        liqueur.name = "Acme liqueur"
        liqueur.abv = 20
        let estimate = try XCTUnwrap(try record(try XCTUnwrap(liqueur.food()))["drink"] as? [String: Any])
        XCTAssertEqual(estimate["carbs_estimated"] as? Bool, true)
        XCTAssertEqual(estimate["kind"] as? String, "liqueur")
        // A food from before kinds reads, and is written, as it was.
        let old = try JSONDecoder().decode(DrinkServing.self, from: Data(#"{"ml": 355, "abv": 5}"#.utf8))
        XCTAssertEqual(old, DrinkServing(ml: 355, abv: 5))
        XCTAssertEqual(String(data: try JSONEncoder().encode(old), encoding: .utf8).map { $0.contains("kind") }, false)
    }

    /// A liqueur: the kind's usual figure, said to be an estimate, until
    /// a label's figure replaces it.
    func testAnEstimateUntilALabelFigureIsTyped() throws {
        var draft = BottleDraft(kind: try kind("liqueur"))
        draft.name = "Acme liqueur"
        draft.abv = 20
        XCTAssertTrue(draft.carbsEstimated)
        XCTAssertEqual(draft.carbsG, FoodMath.round2(32.2 * draft.grams / 100))
        var food = try XCTUnwrap(draft.food())
        XCTAssertEqual(food.per100g["carbs"], 32.2)
        XCTAssertEqual(food.drink?.carbsEstimated, true)
        XCTAssertNil(food.partial)
        // The estimate follows the pour.
        draft.ml = 88
        XCTAssertEqual(draft.carbsG, FoodMath.round2(32.2 * draft.grams / 100))
        XCTAssertEqual(try XCTUnwrap(draft.food()).per100g["carbs"], 32.2)
        draft.ml = 44

        // The label says 11 g in the pour.
        draft.typedCarbs = 11
        XCTAssertFalse(draft.carbsEstimated)
        XCTAssertEqual(draft.pour?.carbsG, 11)
        food = try XCTUnwrap(draft.food())
        XCTAssertNil(food.drink?.carbsEstimated)
        XCTAssertEqual(food.drink?.kind, "liqueur")
        XCTAssertEqual(food.per100g["carbs"] ?? 0, 100 * 11 / draft.grams, accuracy: 0.01)
        XCTAssertEqual(food.per100g["kcal"] ?? 0, 7 * (food.per100g[Alcohol.key] ?? 0) + 4 * (food.per100g["carbs"] ?? 0), accuracy: 0.03)
        // Cleared: the kind's figure again.
        draft.typedCarbs = nil
        XCTAssertTrue(draft.carbsEstimated)

        // Another kind brings its own strength, pour and carbohydrate; the
        // name stays.
        draft.typedCarbs = 11
        draft.choose(try kind("beer"))
        XCTAssertEqual(draft.name, "Acme liqueur")
        XCTAssertEqual(draft.abv, 5)
        XCTAssertEqual(draft.ml, 355)
        XCTAssertNil(draft.typedCarbs)
        // fuel's beer pour: 3.55 g per 100 g of the pour's weight.
        XCTAssertEqual(draft.pour?.carbsG ?? 0, 3.55 * 355 * Alcohol.density(abv: 5) / 100, accuracy: 0.01)
        XCTAssertTrue(draft.carbsEstimated)
    }

    /// A pour weighed on a scale: 41 g at 45% is 43.64 ml and 15.49 g of
    /// alcohol by fuel's density table.
    func testAPourGivenByWeight() throws {
        var draft = BottleDraft(kind: try kind("bourbon"))
        draft.name = "Acme bourbon"
        draft.abv = 45
        draft.pour(grams: 41)
        XCTAssertEqual(draft.ml, 43.64)
        XCTAssertEqual(draft.grams, 41)
        XCTAssertEqual(draft.pour?.alcoholG ?? 0, 15.49, accuracy: 0.005)
        let food = try XCTUnwrap(draft.food(barcode: "0000000000017"))
        XCTAssertEqual(food.drink, DrinkServing(ml: 43.64, abv: 45, kind: "bourbon"))
        XCTAssertEqual(food.serving, [Serving(label: "41 g", grams: 41)])
        XCTAssertEqual(food.per100g[Alcohol.key] ?? 0, 37.79, accuracy: 0.01)
        // It opens again by its weight.
        var again = try XCTUnwrap(BottleDraft(food: food, kinds: BottleKind.bundled))
        XCTAssertEqual(again.weighed, 41)
        // A change of strength keeps the weight; the volume follows.
        again.abv = 50
        XCTAssertEqual(again.grams, 41)
        XCTAssertEqual(again.ml, FoodMath.round2(41 / Alcohol.density(abv: 50)))
        XCTAssertEqual(try XCTUnwrap(again.food(editing: food)).serving.first, Serving(label: "41 g", grams: 41))
        // A liqueur's estimate follows the weight.
        var liqueur = BottleDraft(kind: try kind("liqueur"))
        liqueur.pour(grams: 50)
        XCTAssertEqual(liqueur.carbsG, 16.1)
        // By volume again: the weight is let go, and so is it by a new kind.
        again.pour(ml: 44)
        XCTAssertNil(again.weighed)
        XCTAssertEqual(try XCTUnwrap(again.food(editing: food)).serving.first?.label, "44 ml")
        liqueur.choose(try kind("beer"))
        XCTAssertNil(liqueur.weighed)
        // One saved by volume does not open as weighed.
        var byVolume = BottleDraft(kind: try kind("gin"))
        byVolume.name = "Acme gin"
        XCTAssertNil(try XCTUnwrap(BottleDraft(food: try XCTUnwrap(byVolume.food()), kinds: BottleKind.bundled)).weighed)
    }

    func testWhatCannotBeSaved() throws {
        var draft = BottleDraft(kind: try kind("vodka"))
        draft.name = "Acme vodka"
        XCTAssertTrue(draft.canSave)
        draft.abv = 0
        XCTAssertNil(draft.food())
        draft.abv = 101
        XCTAssertNil(draft.food())
        draft.abv = 40
        draft.ml = 0
        XCTAssertNil(draft.food())
        draft.ml = 44
        draft.name = "  "
        XCTAssertNil(draft.food())
    }

    // MARK: Changing a drink

    func testADrinkOpensWithWhatItWasSavedWith() throws {
        // Built as a liqueur with a label figure.
        var draft = BottleDraft(kind: try kind("liqueur"))
        draft.name = "Acme liqueur"
        draft.brand = "Acme"
        draft.abv = 20
        draft.typedCarbs = 11
        let saved = try XCTUnwrap(draft.food(barcode: "0000000000024"))
        var again = try XCTUnwrap(BottleDraft(food: saved, kinds: BottleKind.bundled))
        XCTAssertEqual(again.kind?.id, "liqueur")
        XCTAssertEqual(again.name, "Acme liqueur")
        XCTAssertEqual(again.brand, "Acme")
        XCTAssertEqual(again.abv, 20)
        XCTAssertEqual(again.ml, 44)
        XCTAssertEqual(again.typedCarbs, 11)
        // A change of strength keeps the id, the barcode and the figure.
        again.abv = 22
        let changed = try XCTUnwrap(again.food(editing: saved))
        XCTAssertEqual(changed.id, saved.id)
        XCTAssertEqual(changed.barcode, "0000000000024")
        XCTAssertEqual(changed.drink?.abv, 22)
        XCTAssertNil(changed.drink?.carbsEstimated)
        XCTAssertEqual((changed.per100g["carbs"] ?? 0) * again.grams / 100, 11, accuracy: 0.02)

        // An estimate opens as an estimate, a spirit with nothing typed.
        var wine = BottleDraft(kind: try kind("wine_red"))
        wine.name = "Acme red"
        XCTAssertNil(try XCTUnwrap(BottleDraft(food: try XCTUnwrap(wine.food()), kinds: BottleKind.bundled)).typedCarbs)
        var rye = BottleDraft(kind: try kind("rye"))
        rye.name = "Acme rye"
        let ryeAgain = try XCTUnwrap(BottleDraft(food: try XCTUnwrap(rye.food()), kinds: BottleKind.bundled))
        XCTAssertNil(ryeAgain.typedCarbs)
        XCTAssertFalse(ryeAgain.carbsEstimated)

        // A food that is not a drink has no drink form.
        XCTAssertNil(BottleDraft(food: Fixture.lentils, kinds: BottleKind.bundled))
    }

    /// A drink from the quick builder, made before kinds: it opens with no
    /// kind and its own figures, and a kind picked later fills the
    /// carbohydrate it never had.
    func testADrinkFromBeforeKinds() throws {
        var quick = DrinkDraft(kind: .beer)
        quick.name = "Acme pale ale"
        let partial = try XCTUnwrap(quick.food())
        XCTAssertEqual(partial.partial, true)
        var draft = try XCTUnwrap(BottleDraft(food: partial, kinds: BottleKind.bundled))
        XCTAssertNil(draft.kind)
        XCTAssertNil(draft.typedCarbs)
        XCTAssertFalse(draft.carbsEstimated)
        // Saved as it is: still partial, no kind.
        let same = try XCTUnwrap(draft.food(editing: partial))
        XCTAssertEqual(same.partial, true)
        XCTAssertNil(same.drink?.kind)
        XCTAssertEqual(same.per100g, partial.per100g)
        // A kind is picked: its strength and pour come with it, and the
        // carbohydrate is its estimate.
        draft.choose(try kind("beer"))
        let filled = try XCTUnwrap(draft.food(editing: partial))
        XCTAssertNil(filled.partial)
        XCTAssertEqual(filled.id, partial.id)
        XCTAssertEqual(filled.drink, DrinkServing(ml: 355, abv: 5, kind: "beer", carbsEstimated: true))
        XCTAssertEqual(filled.per100g["carbs"], 3.55)

        // One with a label figure and no kind keeps the figure as typed.
        quick.carbs = 13
        let labelled = try XCTUnwrap(quick.food())
        let opened = try XCTUnwrap(BottleDraft(food: labelled, kinds: BottleKind.bundled))
        XCTAssertEqual(opened.typedCarbs, 13)
        XCTAssertNil(try XCTUnwrap(opened.food(editing: labelled)).partial)
    }

    // MARK: Through the model

    func testSavedUnderItsBarcodeFoundByItAndLogged() async throws {
        let store = try Fixture.store()
        let model = FoodModel(store: store, now: { Fixture.at(4, 19) })
        var draft = BottleDraft(kind: try kind("bourbon"))
        draft.name = "Acme bourbon"
        draft.abv = 45
        let food = try XCTUnwrap(draft.food(barcode: "0000000000017"))

        // Library only: saved, nothing logged.
        model.save(food)
        XCTAssertEqual(model.snapshot.foods[food.id]?.drink?.kind, "bourbon")
        XCTAssertTrue(model.todayEntries.isEmpty)
        // The next scan finds it on the phone, with no gateway.
        guard case .found(let hit) = await model.scan("0000000000017") else { return XCTFail("not found by its barcode") }
        XCTAssertEqual(hit.food?.id, food.id)
        XCTAssertEqual(hit.grams, 41.34)
        // What waits to be sent is the record fuel takes.
        let waiting = try store.outbox().filter { $0.type == .food && $0.recordID == food.id }
        XCTAssertEqual(waiting.count, 1)
        let json = try XCTUnwrap(try store.json(.food, id: food.id))
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual((sent["drink"] as? [String: Any])?["kind"] as? String, "bourbon")
        XCTAssertEqual(sent["barcode"] as? String, "0000000000017")

        // Save and log: one pour, now.
        model.saveAndLog(drink: food)
        let entries = model.todayEntries
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.name, "Acme bourbon")
        XCTAssertEqual(entries.first?.foodID, food.id)
        XCTAssertEqual(entries.first?.grams, 41.34)
        XCTAssertEqual(entries.first?.nutrients.alcohol ?? 0, 15.62, accuracy: 0.01)
        XCTAssertEqual(entries.first?.isDrink, true)
        XCTAssertEqual(model.recentDrinks.first?.entry.name, "Acme bourbon")
    }

    /// Figures only: nothing in the drink form reads as advice or a limit.
    func testTheFormSaysNothingAboutHowMuch() throws {
        let judgement = try NSRegularExpression(
            pattern: #"\b(limits?|risky?|risks|warn\w*|binge\w*|sober\w*|hangover|moderat\w*|excess\w*|too many|unsafe|safer?|should|guidelines?|recommend\w*|harm\w*|heavy|heavily|unhealthy|healthy|careful|cut back|cut down)\b"#,
            options: [.caseInsensitive])
        let ui = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/AegisFood/UI/FoodBottleViews.swift")
        let source = try String(contentsOf: ui, encoding: .utf8)
        let literals = source.split(separator: "\"", omittingEmptySubsequences: false).enumerated().filter { $0.offset % 2 == 1 }.map { String($0.element) }
        XCTAssertGreaterThan(literals.count, 30)
        XCTAssertTrue(literals.contains("Save and log"))
        for text in literals {
            XCTAssertEqual(judgement.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text)), 0, text)
        }
        for colour in ["Palette.ok", "Palette.warn", ".red", ".orange", ".yellow", ".green"] {
            XCTAssertFalse(source.contains(colour), "\(colour) in the drink form")
        }
    }
}

/// A gateway that answers `query` with one body, or not at all.
private final class KindsGateway: FoodGateway, @unchecked Sendable {
    private let answer: String?
    private let lock = NSLock()
    private var bodies: [String] = []

    init(answer: String?) { self.answer = answer }

    var asked: [String] { lock.withLock { bodies } }

    func sync(_ body: Data) async throws -> Data { throw FoodSyncError.offline }

    func query(_ body: Data) async throws -> Data {
        lock.withLock { bodies.append(String(data: body, encoding: .utf8) ?? "") }
        guard let answer else { throw FoodSyncError.offline }
        return Data(answer.utf8)
    }
}
