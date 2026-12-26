import XCTest
@testable import AegisCore

/// `surface.bars.v1`: a bar under a list row, stacked bars and a limit.
final class BarsSceneTests: XCTestCase {
    private func node(_ json: String) throws -> SceneNode {
        try XCTUnwrap(SceneNode(try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))))
    }

    private func bar(_ json: String) throws -> ListBar? {
        ListBar(try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8)))
    }

    func testTheCapabilityIsDeclared() {
        XCTAssertEqual(Capability.surfaceBarsV1, "surface.bars.v1")
        XCTAssertTrue(Capability.declared.contains(Capability.surfaceBarsV1))
    }

    func testARowsBar() throws {
        let list = try node(#"""
        {"type": "list", "id": "v", "items": [
          {"id": "vitamin_d", "title": "Vitamin D", "value": "30 µg",
           "bar": {"parts": [{"value": 0.1, "tone": "ok"}, {"value": 0.2, "tone": "info"}],
                   "marks": [{"at": 0.15}, {"at": 1, "tone": "warn"}], "label": "5 µg from food, 25 from supplements"}},
          {"id": "zinc", "title": "Zinc"}]}
        """#)
        let items = try XCTUnwrap(ListSpec(list)).items
        let first = try XCTUnwrap(items.first?.bar)
        XCTAssertEqual(first.parts, [.init(value: 0.1, tone: .ok), .init(value: 0.2, tone: .info)])
        XCTAssertEqual(first.marks, [.init(at: 0.15, tone: nil), .init(at: 1, tone: .warn)])
        XCTAssertEqual(first.label, "5 µg from food, 25 from supplements")
        XCTAssertNil(items.last?.bar)
    }

    func testABarIsHeldToItsWidth() throws {
        let over = try XCTUnwrap(try bar(#"{"parts": [{"value": 0.75}, {"value": 0.9}, {"value": 0.5}], "marks": [{"at": 4}, {"at": -1}]}"#))
        XCTAssertEqual(over.parts.map(\.value), [0.75, 0.25, 0])
        XCTAssertEqual(over.marks.map(\.at), [1, 0])
        XCTAssertNil(over.label)
        XCTAssertNil(try bar(#"{"parts": []}"#))
        XCTAssertNil(try bar(#"{"marks": [{"at": 0.5}]}"#))
        XCTAssertNil(try bar(#""half""#))
    }

    func testStackedBarsAndALimit() throws {
        let chart = try node(#"""
        {"type": "chart", "kind": "bar", "stacked": true, "limit": {"value": 100, "label": "Upper limit"},
         "series": [{"name": "Food", "values": [5, 4, 6]}, {"name": "Supplements", "values": [25, 0]}]}
        """#)
        XCTAssertTrue(BarsScene.stacked(chart))
        XCTAssertEqual(BarsScene.limit(chart), .init(value: 100, label: "Upper limit"))
        let values = [[5.0, 4, 6], [25.0, 0]]
        XCTAssertEqual(BarsScene.totals(values), [30, 4, 6])
        let pieces = BarsScene.stack(values)
        XCTAssertEqual(pieces[1].map(\.from), [5, 4])
        XCTAssertEqual(pieces[1].map(\.to), [30, 4])

        // A line among the bars is not a stack, nor is a line chart.
        XCTAssertFalse(BarsScene.stacked(try node(#"{"type": "chart", "kind": "bar", "stacked": true, "series": [{"values": [1]}, {"kind": "line", "values": [1]}]}"#)))
        XCTAssertFalse(BarsScene.stacked(try node(#"{"type": "chart", "stacked": true, "series": [{"values": [1]}]}"#)))
        XCTAssertNil(BarsScene.limit(try node(#"{"type": "chart", "limit": 4, "series": []}"#)))
    }
}
