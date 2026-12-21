import CoreGraphics
import CoreText
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import AegisFood

/// Invented supplements only.
final class SupplementTests: XCTestCase {
    private let capsules = Supplement(
        id: Fixture.id(3, 50), name: "Acme magnesium", doseLabel: "2 capsules", schedule: Schedule(slots: ["bed"]), servingLabel: "2 capsules",
        servingUnits: 2, doseUnits: 2, perServing: ["magnesium": 200], forms: ["magnesium": "glycinate"], source: "dsld")

    private func dose(_ day: String, count: Double = 1) -> Dose {
        Dose(id: "d-\(day)", supplementID: capsules.id, day: day, slot: "bed", at: "\(day)T21:00:00+00:00", count: count)
    }

    // MARK: Revisions

    func testEarlierDosesKeepTheirFigures() throws {
        let store = try Fixture.store()
        try store.save(capsules, now: Fixture.at(1), today: Fixture.day(1))
        for d in [3, 9, 10] { try store.save([dose(Fixture.day(d))], now: Fixture.at(d)) }
        var changed = try XCTUnwrap(store.supplement(id: capsules.id))
        changed.perServing = ["magnesium": 300]
        try store.save(changed, now: Fixture.at(10), today: Fixture.day(10))
        var s = try store.snapshot()
        XCTAssertEqual([3, 9, 10].map { s.totals(on: Fixture.day($0)).totals["magnesium"] }, [200, 200, 300])

        // Back-dated: from the 9th. It replaces nothing before that.
        changed = try XCTUnwrap(store.supplement(id: capsules.id))
        changed.appliesFrom = Fixture.day(9)
        try store.save(changed, now: Fixture.at(11), today: Fixture.day(11))
        s = try store.snapshot()
        XCTAssertEqual([3, 9, 10].map { s.totals(on: Fixture.day($0)).totals["magnesium"] }, [200, 300, 300])

        // A correction from the start.
        changed = try XCTUnwrap(store.supplement(id: capsules.id))
        changed.perServing = ["magnesium": 250]
        changed.appliesFrom = Supplement.start
        try store.save(changed, now: Fixture.at(12), today: Fixture.day(12))
        s = try store.snapshot()
        XCTAssertEqual([3, 9, 10].map { s.totals(on: Fixture.day($0)).totals["magnesium"] }, [250, 250, 250])

        // Archived: still counted, no longer offered.
        changed = try XCTUnwrap(store.supplement(id: capsules.id))
        changed.archived = true
        try store.save(changed, now: Fixture.at(13), today: Fixture.day(13))
        s = try store.snapshot()
        XCTAssertTrue(s.supplements.isEmpty)
        XCTAssertEqual(s.archivedSupplements.map(\.id), [capsules.id])
        XCTAssertEqual(s.totals(on: Fixture.day(3)).totals["magnesium"], 250)
    }

    /// What is sent has every field fuel keeps and none it works out, and
    /// a day given before the sync outlives a rename.
    func testRequest() throws {
        let store = try Fixture.store()
        try store.apply(pulled: [(.supplement, capsules.id, "", String(data: try JSONEncoder().encode(capsules), encoding: .utf8)!)])
        var s = capsules
        s.perServing = ["magnesium": 300]
        s.appliesFrom = Fixture.day(2)
        try store.save(s, now: Fixture.at(5), today: Fixture.day(5))
        s = try XCTUnwrap(store.supplement(id: capsules.id))
        s.appliesFrom = nil
        s.name = "Acme magnesium 300"
        try store.save(s, now: Fixture.at(6), today: Fixture.day(6))
        let sync = FoodSync(store: store, gateway: FakeFuel())
        let body = try sync.request(outbox: store.outbox(), actions: [], seq: 0)
        let record = try XCTUnwrap((JSONSerialization.jsonObject(with: body) as? [String: Any])?["records"] as? [[String: Any]]).first!
        XCTAssertEqual(record["applies_from"] as? String, Fixture.day(2))
        XCTAssertEqual(record["name"] as? String, "Acme magnesium 300")
        XCTAssertEqual(record["per_serving"] as? [String: Double], ["magnesium": 300])
        XCTAssertEqual(record["serving_units"] as? Double, 2)
        for key in Supplement.readOnlyKeys { XCTAssertNil(record[key], key) }
    }

    /// fuel's copy of a record just sent replaces the one here, revisions
    /// and all, unless it changed here again.
    func testFuelsCopyIsTaken() throws {
        let store = try Fixture.store()
        try store.save(capsules, now: Fixture.at(1), today: Fixture.day(1))
        let sent = try store.outbox()
        var copy = capsules
        copy.updatedAt = FoodTime.stamp(Fixture.at(1))
        copy.rev = 4
        let json = String(data: try JSONEncoder().encode(copy), encoding: .utf8)!
        try store.apply(pulled: [(.supplement, copy.id, "", json)])
        XCTAssertEqual(try store.supplement(id: copy.id)?.rev, nil, "one waiting is left alone")
        try store.apply(pulled: [(.supplement, copy.id, "", json)], sent: sent)
        XCTAssertEqual(try store.supplement(id: copy.id)?.rev, 4)
        try store.save(capsules, now: Fixture.at(2), today: Fixture.day(2))
        copy.rev = 5
        try store.apply(pulled: [(.supplement, copy.id, "", String(data: try JSONEncoder().encode(copy), encoding: .utf8)!)], sent: sent)
        XCTAssertNotEqual(try store.supplement(id: copy.id)?.rev, 5, "changed here since it was sent")
    }

    @MainActor
    func testDecide() throws {
        for accept in [true, false] {
            let store = try Fixture.store()
            var s = capsules
            var next = capsules
            next.perServing = ["magnesium": 300]
            next.settle()
            s.proposed = SupplementProposal(by: "agent", at: "2026-03-04T08:00:00+00:00", now: next)
            try store.apply(pulled: [(.supplement, s.id, "", String(data: try JSONEncoder().encode(s), encoding: .utf8)!)])
            try store.save([dose(Fixture.day(3))], now: Fixture.at(3))
            let model = FoodModel(store: store, now: { Fixture.at(5) })
            model.schedulesReminders = false
            model.reload()
            model.decide(try XCTUnwrap(model.snapshot.supplements.first), accept: accept)
            let now = try XCTUnwrap(model.snapshot.supplements.first)
            XCTAssertNil(now.proposed)
            XCTAssertEqual(now.perDose, ["magnesium": accept ? 300 : 200])
            XCTAssertEqual(model.snapshot.totals(on: Fixture.day(3)).totals["magnesium"], 200)
            let action = try XCTUnwrap(store.actions().first)
            XCTAssertEqual(action.tool, accept ? "supplement_confirm" : "supplement_drop_change")
            XCTAssertEqual(action.args, "{\"id\":\"\(s.id)\"}")
        }
    }

    // MARK: The draft

    func testOpeningChangesNothing() {
        for s in FoodDemo.supplements + [capsules, Fixture.d3, Fixture.omega, Fixture.magnesium] {
            let draft = SupplementDraft(s, today: Fixture.day(5))
            XCTAssertEqual(draft.changes, [], s.name)
            XCTAssertFalse(draft.changesAmounts, s.name)
            XCTAssertNil(draft.problem)
        }
        var small = capsules
        small.perServing = ["epa": 0.6473, "not_known_here": 2]
        small.settle()
        XCTAssertEqual(SupplementDraft(small, today: Fixture.day(5)).supplement.perServing, small.perServing)
    }

    /// The wording follows the units, unless it says more than their number.
    func testWordingFollowsUnits() {
        var s = capsules
        (s.doseLabel, s.doseUnits) = ("2 capsules", 2)
        var draft = SupplementDraft(s, today: Fixture.day(5))
        draft.doseUnits = ""
        XCTAssertEqual(draft.doseLabel, "2 capsules")
        draft.doseUnits = "1"
        XCTAssertEqual(draft.doseLabel, "1 capsule")
        draft.doseUnits = "12"
        XCTAssertEqual(draft.doseLabel, "12 capsules")
        draft.doseLabel = "a handful"
        draft.doseUnits = "3"
        XCTAssertEqual(draft.doseLabel, "a handful")
        (s.doseLabel, s.doseUnits) = ("1 scoop (5 g)", 1)
        draft = SupplementDraft(s, today: Fixture.day(5))
        draft.doseUnits = "2"
        XCTAssertEqual(draft.doseLabel, "1 scoop (5 g)")
    }

    func testRescan() throws {
        var draft = SupplementDraft(capsules, today: Fixture.day(5))
        draft.doseUnits = "1"
        draft.doseLabel = "1 capsule"
        draft.apply(SupplementLabel(
            name: "ACME MAGNESIUM 150", source: "label_photo", servingLabel: "3 capsules", servingUnits: 3, perServing: ["magnesium": 300, "zinc": 6],
            forms: ["magnesium": "citrate"]))
        draft.from = .day
        draft.fromDay = Fixture.day(4)
        let s = draft.supplement
        XCTAssertEqual(s.name, "Acme magnesium", "a name the owner gave is kept")
        XCTAssertEqual(s.doseUnits, 1, "and so is how much they take")
        XCTAssertEqual(s.perDose, ["magnesium": 100, "zinc": 2])
        XCTAssertEqual(s.source, "label_photo")
        XCTAssertEqual(s.appliesFrom, Fixture.day(4))
        XCTAssertEqual(
            draft.changes.map { "\($0.title): \($0.was) > \($0.now)" },
            ["Dose: 2 capsules > 1 capsule", "Serving: 2 capsules > 3 capsules", "Units in a serving: 2 > 3", "Units in a dose: 2 > 1",
             "Magnesium: 200 mg > 100 mg", "Zinc: none > 2 mg", "Magnesium, form: glycinate > citrate"])
    }

    func testFormQuestions() throws {
        var draft = SupplementDraft(nil, today: Fixture.day(5))
        draft.apply(SupplementLabel(perServing: [:], rows: [
            LabelRead(text: "Vitamin A 5000 IU", key: "vitamin_a", review: "Say which it is."),
            LabelRead(text: "Vitamin E 30 IU", key: "vitamin_e", review: "Depends on its form."),
            LabelRead(text: "Zinc 5 mg", key: "zinc", amount: 5, unit: "mg"),
        ]))
        XCTAssertEqual(draft.questions.map(\.key), ["vitamin_a", "vitamin_e"])
        let a = draft.questions[0]
        draft.answer(a, a.answers[0])
        XCTAssertEqual(draft.supplement.perServing, ["vitamin_a": 1500, "retinol": 1500])
        draft.answer(a, a.answers[1])
        XCTAssertEqual(draft.supplement.perServing, ["vitamin_a": 1500])
        XCTAssertEqual(draft.supplement.forms, ["vitamin_a": "beta-carotene"])
        draft.answer(draft.questions[1], draft.questions[1].answers[1])
        XCTAssertEqual(draft.supplement.perServing["vitamin_e"], 13.5)
    }

    func testProblems() {
        var draft = SupplementDraft(nil, today: Fixture.day(5))
        XCTAssertEqual(draft.problem, "Give it a name.")
        draft.name = "Acme zinc"
        draft.set("zinc", "1o")
        XCTAssertEqual(draft.problem, "Zinc: \"1o\" is not a number.")
        draft.set("zinc", "10")
        draft.doseUnits = "0"
        XCTAssertEqual(draft.problem, "Units are a number above 0.")
        draft.doseUnits = "0,5"
        XCTAssertNil(draft.problem)
        XCTAssertEqual(draft.supplement.perDose, ["zinc": 5])
        XCTAssertEqual(draft.supplement.source, "typed")
        XCTAssertNil(draft.supplement.appliesFrom)
    }

    // MARK: The panel

    /// Text on a page 1 wide: each row's cells at their x, 0.03 apart,
    /// turned by `slope`.
    private func page(_ rows: [[(Double, String)]], slope: Double = 0) -> [ReadText] {
        rows.enumerated().flatMap { i, row in
            row.map { x, text in
                let y = 0.1 + 0.03 * Double(i)
                let end = x + 0.012 * Double(text.count)
                return ReadText(
                    text, left: CGPoint(x: x - slope * y, y: y + slope * x), right: CGPoint(x: end - slope * y, y: y + slope * end), height: 0.02)
            }
        }
    }

    private let invented: [[(Double, String)]] = [
        [(0.1, "ACME DAILY MULTI 60 CAPSULES")],
        [(0.1, "Supplement Facts")],
        [(0.1, "Serving Size: 2 Capsules")],
        [(0.1, "Servings Per Container 30")],
        [(0.4, "Amount Per Serving"), (0.8, "% Daily Value")],
        [(0.1, "Calories"), (0.6, "10")],
        [(0.1, "Vitamin A (as beta-carotene)"), (0.6, "900 mcg RAE"), (0.8, "100%")],
        [(0.1, "Vitamin D3 (as cholecalciferol)"), (0.6, "25 mcg (1,000 IU)"), (0.8, "125%")],
        [(0.1, "Vitamin B6 (as pyridoxal"), (0.6, "10 mg"), (0.8, "588%")],
        [(0.1, "5'-phosphate)")],
        [(0.1, "Folate"), (0.6, "665 mcg DFE (400 mcg folic acid)"), (0.9, "166%")],
        [(0.1, "Vitamin B12"), (0.6, "1,000 mcq"), (0.8, "41667%")],
        [(0.1, "(as methylcobalamin)")],
        [(0.1, "Total Omega-3"), (0.6, "1.2 g"), (0.8, "†")],
        [(0.14, "EPA"), (0.6, "647 mg"), (0.8, "†")],
        [(0.1, "Chromium"), (0.6, "< 1 mcg"), (0.8, "2%")],
        [(0.1, "Iodine"), (0.8, "100%")],
        [(0.1, "Acme cultures"), (0.6, "5 billion CFU"), (0.8, "†")],
        [(0.1, "† Daily Value not established.")],
        [(0.1, "Other ingredients: rice flour 5 mg")],
    ]

    func testPanel() {
        for slope in [0, 0.06, -0.05] {
            let panel = PanelParser.parse(page(invented, slope: slope))
            XCTAssertEqual(panel.servingLabel, "2 capsules")
            XCTAssertEqual(panel.servingUnits, 2)
            XCTAssertEqual(panel.rows, [
                LabelRow(name: "Calories", amount: 10, unit: "kcal"),
                LabelRow(name: "Vitamin A", amount: 900, unit: "mcg RAE", form: "beta-carotene"),
                LabelRow(name: "Vitamin D3", amount: 25, unit: "mcg", form: "cholecalciferol"),
                LabelRow(name: "Vitamin B6", amount: 10, unit: "mg", form: "pyridoxal 5'-phosphate"),
                LabelRow(name: "Folate", amount: 665, unit: "mcg DFE"),
                LabelRow(name: "folic acid", amount: 400, unit: "mcg", depth: 1),
                LabelRow(name: "Vitamin B12", amount: 1000, unit: "mcg", form: "methylcobalamin"),
                LabelRow(name: "Total Omega-3", amount: 1.2, unit: "g"),
                LabelRow(name: "EPA", amount: 647, unit: "mg", depth: 1),
                LabelRow(name: "Chromium", amount: 1, unit: "mcg", below: true),
                LabelRow(name: "Iodine"),
                LabelRow(name: "Acme cultures", amount: 5, unit: "billion CFU"),
            ], "at \(slope)")
            XCTAssertEqual(panel.lines.filter { $0.doubt != nil }.map(\.row.name), ["Vitamin B12", "Iodine"])
            XCTAssertEqual(panel.unread, [])
        }
    }

    func testDoubts() {
        func doubt(_ text: String, confidence: Double = 1) -> String? {
            PanelParser.parse([ReadText(text, confidence: confidence, left: CGPoint(x: 0.1, y: 0.1), right: CGPoint(x: 0.8, y: 0.1), height: 0.02)])
                .lines.first?.doubt
        }
        XCTAssertNil(doubt("Vitamin D 25 mcg (1000 IU) 125%"))
        XCTAssertEqual(doubt("Vitamin D 26 mcg (1000 IU) 125%"), nil, "rounding on a label is not a doubt")
        XCTAssertEqual(doubt("Vitamin D 75 mcg (1000 IU) 125%"), "75 mcg and 1000 IU do not agree.")
        XCTAssertEqual(doubt("Zinc 15 mg", confidence: 0.3), "This line was hard to read.")
        XCTAssertEqual(doubt("Acme blend 15 xyz"), "\"xyz\" is no unit this app knows.")
        XCTAssertEqual(PanelParser.parse([]).lines, [])
    }

    /// The reader itself, on a drawn panel of invented figures.
    func testReadingAPicture() async throws {
        let texts = try await PanelReader.read(try picture([
            [(60, "Supplement Facts")], [(60, "Serving Size 2 Capsules")],
            [(60, "Vitamin C (as ascorbic acid)"), (640, "500 mg"), (900, "556%")],
            [(60, "Vitamin D3"), (640, "50 mcg (2,000 IU)"), (980, "250%")],
            [(60, "Zinc (as zinc picolinate)"), (640, "15 mg"), (900, "136%")],
        ]))
        let panel = PanelParser.parse(texts)
        XCTAssertEqual(panel.servingUnits, 2)
        XCTAssertEqual(panel.rows, [
            LabelRow(name: "Vitamin C", amount: 500, unit: "mg", form: "ascorbic acid"),
            LabelRow(name: "Vitamin D3", amount: 50, unit: "mcg"),
            LabelRow(name: "Zinc", amount: 15, unit: "mg", form: "zinc picolinate"),
        ])
        do {
            _ = try await PanelReader.read(Data("not a picture".utf8))
            XCTFail("read")
        } catch {}
    }

    private func picture(_ rows: [[(CGFloat, String)]]) throws -> Data {
        let size = CGSize(width: 1100, height: 80 + 80 * rows.count)
        let context = try XCTUnwrap(CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        let font = CTFontCreateWithName("Helvetica" as CFString, 32, nil)
        for (i, row) in rows.enumerated() {
            for (x, text) in row {
                let line = CTLineCreateWithAttributedString(NSAttributedString(
                    string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
                context.textPosition = CGPoint(x: x, y: size.height - 80 - CGFloat(i) * 80)
                CTLineDraw(line, context)
            }
        }
        let data = NSMutableData()
        let out = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(out, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(out))
        return data as Data
    }

    // MARK: Asking fuel

    @MainActor
    func testLookUp() async throws {
        let store = try Fixture.store()
        try store.save(capsules, now: Fixture.at(1), today: Fixture.day(1))
        let model = FoodModel(store: store, now: { Fixture.at(5) })
        model.schedulesReminders = false
        model.reload()
        var result = await model.lookUp(supplement: "0000000000024")
        XCTAssertEqual(result, .failed(FoodModel.offline))
        let gateway = Answers()
        model.gateway = gateway
        gateway.answer = """
            {"found":true,"barcode":"0000000000024","existing":"\(capsules.id)","label":{"name":"Acme magnesium","barcode":"0000000000024",
             "source":"dsld","source_ref":"1","serving_label":"2 capsules","serving_units":2,"per_serving":{"magnesium":200},"forms":{},
             "other":[{"name":"rice flour"}],"rows":[{"text":"Magnesium 200 mg","key":"magnesium","amount":200,"unit":"mg"}]}}
            """
        result = await model.lookUp(supplement: "0000000000024")
        guard case .label(let label, let existing) = result else { return XCTFail("\(result)") }
        XCTAssertEqual(existing, capsules.id)
        XCTAssertEqual(label.perServing, ["magnesium": 200])
        XCTAssertEqual(label.other, [OtherIngredient(name: "rice flour")])
        XCTAssertEqual(gateway.asked as? [String: String], ["op": "supplement_lookup", "code": "0000000000024"])
        gateway.answer = #"{"found":false,"barcode":"0000000000031"}"#
        result = await model.lookUp(supplement: "0000000000031")
        XCTAssertEqual(result, .notFound(existing: nil))
        gateway.answer = nil
        result = await model.lookUp(supplement: "0000000000031")
        XCTAssertEqual(result, .failed("the barcode could not be looked up now"))

        // A panel: what the photo left in doubt goes with the row.
        gateway.answer = """
            {"label":{"per_serving":{"zinc":15},"forms":{},"other":[],"rows":[{"text":"Zinc 15 mg","key":"zinc","amount":15,"unit":"mg"}]}}
            """
        let panel = Panel(
            servingLabel: "1 capsule", servingUnits: 1, lines: [.init(row: LabelRow(name: "Zinc", amount: 15, unit: "mg"), doubt: "Hard to read.")],
            unread: ["smudge"])
        guard case .label(let read, nil) = await model.read(panel) else { return XCTFail("not read") }
        XCTAssertEqual(read.rows?.first?.review, "Hard to read.")
        XCTAssertEqual(read.unread, ["smudge"])
        XCTAssertEqual(read.source, "label_photo")
        XCTAssertEqual(read.sourceDate, Fixture.day(5))
        XCTAssertEqual(gateway.asked["rows"] as? NSArray, [["name": "Zinc", "amount": 15, "unit": "mg"]] as NSArray)
    }

    private final class Answers: FoodGateway, @unchecked Sendable {
        var answer: String?
        var asked: [String: Any] = [:]
        func sync(_ body: Data) async throws -> Data { throw FoodSyncError.offline }
        func query(_ body: Data) async throws -> Data {
            asked = try JSONSerialization.jsonObject(with: body) as? [String: Any] ?? [:]
            guard let answer else { throw FoodSyncError.refused("the barcode could not be looked up now") }
            return Data(answer.utf8)
        }
    }
}
