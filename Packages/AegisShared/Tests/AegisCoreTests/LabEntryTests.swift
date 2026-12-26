import XCTest
@testable import AegisCore

final class LabEntryTests: XCTestCase {
    private var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }
    private let day = Date(timeIntervalSince1970: 1_767_355_200) // 2026-01-02T12:00Z

    func testBody() throws {
        var d = LabLine(id: "line-1")
        d.choose(LabTest.all.first { $0.id == "vitamin_d" }!)
        d.value = " 31 "
        d.range = "30-100"
        var other = LabLine(id: "line-2")
        other.rename("Example antibody")
        other.value = "Negative"
        var entry = LabEntry(day: day, lines: [d, other, LabLine()])
        entry.lab = "Example Lab"
        XCTAssertNil(entry.problem(now: day))
        let body = try JSONSerialization.jsonObject(with: entry.body(batchID: "b", calendar: utc)) as! NSDictionary
        XCTAssertEqual(body, [
            "v": 1, "batch_id": "b",
            "labs": [
                ["id": "line-1", "day": "2026-01-02", "lab": "Example Lab", "marker": "vitamin_d", "name": "Vitamin D", "value": "31",
                 "unit": "ng/mL", "ref_text": "30-100", "typed": true],
                ["id": "line-2", "day": "2026-01-02", "lab": "Example Lab", "name": "Example antibody", "value": "Negative", "typed": true],
            ],
        ] as NSDictionary)
    }

    func testProblems() {
        var entry = LabEntry(day: day)
        XCTAssertEqual(entry.problem(now: day), "Enter at least one result.")
        entry.lines[0].value = "3"
        XCTAssertEqual(entry.problem(now: day), "Say which test 3 is.")
        entry.lines[0].rename("Zinc")
        entry.lines[0].value = ""
        XCTAssertEqual(entry.problem(now: day), "Zinc has no value.")
        XCTAssertEqual(entry.problem(now: day.addingTimeInterval(-86_400)), "The day is in the future.")
    }

    func testNameDecidesTheTest() {
        XCTAssertEqual(LabTest.matching("vit d").map(\.id), ["vitamin_d"])
        XCTAssertEqual(LabTest.matching("").count, 0)
        var line = LabLine()
        line.choose(LabTest.matching("vit d")[0])
        line.rename("Vitamin D, other method")
        XCTAssertNil(line.test)
        XCTAssertEqual(Set(LabTest.all.map(\.id)).count, 52)
    }
}
