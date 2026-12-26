import XCTest
@testable import AegisFood

/// 2 March 2026 is a Monday; the settings train on mon, wed, fri.
final class DueTests: XCTestCase {
    private let zone = Fixture.utc
    private let settings = FoodSettings(trainingDays: "mon,wed,fri")
    private let monday = "2026-03-02"
    private let tuesday = "2026-03-03"

    private func supplement(_ days: String) -> Supplement {
        Supplement(id: "s-\(days)", name: "Acme \(days)", schedule: Schedule(slots: ["morning"], days: days))
    }

    func testTrainingDaysComeFromTheSettings() {
        XCTAssertTrue(Due.isTraining(monday, settings: settings, zone: zone))
        XCTAssertFalse(Due.isTraining(tuesday, settings: settings, zone: zone))
        XCTAssertTrue(Due.isTraining("2026-03-04", settings: settings, zone: zone))
        XCTAssertTrue(Due.isTraining("2026-03-06", settings: settings, zone: zone))
        XCTAssertFalse(Due.isTraining("2026-03-08", settings: settings, zone: zone))
        // As a person would type it.
        XCTAssertTrue(Due.isTraining(tuesday, settings: FoodSettings(trainingDays: "Tue, Thu"), zone: zone))
        // No training days at all.
        XCTAssertFalse(Due.isTraining(monday, settings: FoodSettings(trainingDays: nil), zone: zone))
        XCTAssertFalse(Due.isTraining(monday, settings: FoodSettings(trainingDays: ""), zone: zone))
    }

    func testEverySchedule() {
        func due(_ days: String, _ day: String, _ s: FoodSettings? = nil) -> Bool {
            Due.isDue(supplement(days), on: day, settings: s ?? settings, zone: zone)
        }
        XCTAssertTrue(due("all", monday))
        XCTAssertTrue(due("all", tuesday))
        XCTAssertTrue(due("", tuesday))

        XCTAssertTrue(due("training", monday))
        XCTAssertFalse(due("training", tuesday))

        XCTAssertFalse(due("rest", monday))
        XCTAssertTrue(due("rest", tuesday))

        XCTAssertFalse(due("tue,thu", monday))
        XCTAssertTrue(due("tue,thu", tuesday))
        XCTAssertTrue(due("tue,thu", "2026-03-05"))
        XCTAssertFalse(due("tue,thu", "2026-03-06"))
        XCTAssertTrue(due("Tue, Thu", tuesday))
        XCTAssertTrue(due("sun", "2026-03-08"))

        // With no training days every day is a rest day.
        let none = FoodSettings(trainingDays: nil)
        XCTAssertFalse(due("training", monday, none))
        XCTAssertTrue(due("rest", monday, none))

        var archived = supplement("all")
        archived.archived = true
        XCTAssertFalse(Due.isDue(archived, on: monday, settings: settings, zone: zone))
    }

    func testLinesAreInSlotOrderThenByNameWithWhatWasTaken() {
        var twice = Fixture.magnesium
        twice.schedule = Schedule(slots: ["bed", "morning"])
        let supplements = [twice, Fixture.zinc, Fixture.creatine, Fixture.omega, Fixture.d3]
        let taken = Dose(id: "d1", supplementID: Fixture.d3.id, day: monday, slot: "morning", at: "2026-03-02T08:05:00+00:00")
        var undone = Dose(id: "d2", supplementID: Fixture.omega.id, day: monday, slot: "morning", at: "2026-03-02T08:05:00+00:00")
        undone.deleted = true
        let doses = [
            taken, undone,
            // The wrong slot and the wrong day do not count.
            Dose(id: "d3", supplementID: twice.id, day: monday, slot: "bed", at: "2026-03-02T21:35:00+00:00"),
            Dose(id: "d4", supplementID: Fixture.creatine.id, day: tuesday, slot: "midday", at: "2026-03-03T12:35:00+00:00"),
        ]

        // Monday trains: creatine is due, zinc (rest days) is not.
        let lines = Due.lines(on: monday, supplements: supplements, doses: doses, settings: settings, zone: zone)
        XCTAssertEqual(
            lines.map { "\($0.slot) \($0.supplement.name)" },
            ["morning Acme algae omega-3", "morning Acme magnesium", "morning Acme vitamin D3", "midday Acme creatine", "bed Acme magnesium"])
        XCTAssertEqual(lines.map(\.taken), [false, false, true, false, true])
        XCTAssertEqual(lines[2].dose, taken)
        XCTAssertEqual(lines[4].dose?.id, "d3")
        XCTAssertEqual(lines[0].id, Fixture.omega.id + ":morning")
        XCTAssertEqual(Set(lines.map(\.id)).count, 5)

        // Tuesday rests: zinc in the evening, no creatine, nothing taken.
        let rest = Due.lines(on: tuesday, supplements: supplements, doses: doses, settings: settings, zone: zone)
        XCTAssertEqual(
            rest.map { "\($0.slot) \($0.supplement.name)" },
            ["morning Acme algae omega-3", "morning Acme magnesium", "morning Acme vitamin D3", "evening Acme zinc", "bed Acme magnesium"])
        XCTAssertEqual(rest.map(\.taken), [false, false, false, false, false])

        XCTAssertEqual(Due.lines(on: monday, supplements: [], doses: doses, settings: settings, zone: zone), [])
    }

    func testTheSlotTheClockIsIn() {
        func slot(_ hour: Int, _ minute: Int) -> String { Due.slot(at: Fixture.at(2, hour, minute, zone: Fixture.la), zone: Fixture.la) }
        XCTAssertEqual(slot(0, 0), "morning")
        XCTAssertEqual(slot(6, 30), "morning")
        XCTAssertEqual(slot(10, 59), "morning")
        XCTAssertEqual(slot(11, 0), "midday")
        XCTAssertEqual(slot(15, 59), "midday")
        XCTAssertEqual(slot(16, 0), "evening")
        XCTAssertEqual(slot(19, 59), "evening")
        XCTAssertEqual(slot(20, 0), "bed")
        XCTAssertEqual(slot(23, 59), "bed")
        // The zone decides: 18:00 UTC is 10:00 in Los Angeles.
        XCTAssertEqual(Due.slot(at: Fixture.at(2, 18, 0), zone: Fixture.utc), "evening")
        XCTAssertEqual(Due.slot(at: Fixture.at(2, 18, 0), zone: Fixture.la), "morning")
        XCTAssertEqual(Slot.all, ["morning", "midday", "evening", "bed"])
        XCTAssertEqual(Slot.all.map(Slot.label), ["Morning", "Midday", "Evening", "Bed"])
    }
}

final class QuickLineTests: XCTestCase {
    func testGoodLines() throws {
        let table: [(line: String, name: String, nutrients: Nutrients)] = [
            ("Acme oat bar 210", "Acme oat bar", ["kcal": 210]),
            ("Acme oat bar 210 8", "Acme oat bar", ["kcal": 210, "protein": 8]),
            ("Acme oat bar 210 8 30", "Acme oat bar", ["kcal": 210, "protein": 8, "carbs": 30]),
            ("Acme oat bar 210 8 30 6", "Acme oat bar", ["kcal": 210, "protein": 8, "carbs": 30, "fat": 6]),
            ("Acme oat bar 210kcal 8g 30g 6g", "Acme oat bar", ["kcal": 210, "protein": 8, "carbs": 30, "fat": 6]),
            ("Acme oat bar 210KCAL 8G", "Acme oat bar", ["kcal": 210, "protein": 8]),
            ("Acme oat bar 210cal", "Acme oat bar", ["kcal": 210]),
            ("Acme lentil soup 240.5 12.5g", "Acme lentil soup", ["kcal": 240.5, "protein": 12.5]),
            // A number inside the name belongs to the name.
            ("Acme 7 grain bread 250", "Acme 7 grain bread", ["kcal": 250]),
            ("Acme 7 grain bread 250 9 44 3", "Acme 7 grain bread", ["kcal": 250, "protein": 9, "carbs": 44, "fat": 3]),
            // Only the last four numbers are figures.
            ("Acme bar 12 210 8 30 6", "Acme bar 12", ["kcal": 210, "protein": 8, "carbs": 30, "fat": 6]),
            ("  Acme   oat bar \t 210  ", "Acme oat bar", ["kcal": 210]),
            ("Acme sparkling water 0", "Acme sparkling water", ["kcal": 0]),
            // The largest one entry can be.
            ("Acme feast 10000 1000 1000 1000", "Acme feast", ["kcal": 10000, "protein": 1000, "carbs": 1000, "fat": 1000]),
        ]
        for row in table {
            switch QuickLine.parse(row.line) {
            case .success(let got):
                XCTAssertEqual(got.name, row.name, row.line)
                XCTAssertEqual(got.nutrients, row.nutrients, row.line)
            case .failure(let refused):
                XCTFail("\"\(row.line)\" was refused: \(refused.reason)")
            }
        }
    }

    func testRefusedLinesEachSayWhy() {
        let table: [(line: String, why: String)] = [
            ("", "empty"),
            ("   ", "only spaces"),
            ("210", "no name"),
            ("210 8 30 6", "no name"),
            ("210kcal", "no name"),
            ("Acme oat bar", "no number"),
            ("Acme oat bar kcal", "no number"),
            ("Acme oat bar g", "no number"),
            ("Acme feast 10001", "energy too large"),
            ("Acme feast 20000kcal", "energy too large"),
            ("Acme feast 900 1001", "protein too large"),
            ("Acme feast 900 50 50 5000g", "fat too large"),
        ]
        var reasons: Set<String> = []
        for row in table {
            switch QuickLine.parse(row.line) {
            case .success(let got):
                XCTFail("\"\(row.line)\" (\(row.why)) was taken as \(got.name) \(got.nutrients)")
            case .failure(let refused):
                XCTAssertFalse(refused.reason.trimmingCharacters(in: .whitespaces).isEmpty, row.line)
                reasons.insert(refused.reason)
            }
        }
        // No name, no number and too large are told apart.
        XCTAssertGreaterThanOrEqual(reasons.count, 3)
        // The reason for a missing number names what was typed.
        guard case .failure(let refused) = QuickLine.parse("Acme oat bar") else { return XCTFail("taken") }
        XCTAssertTrue(refused.reason.contains("Acme oat bar"), refused.reason)
    }
}
