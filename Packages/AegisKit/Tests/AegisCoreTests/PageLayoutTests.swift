import XCTest
@testable import AegisCore

final class PageLayoutTests: XCTestCase {
    private func layout(_ json: String) throws -> PageLayout? {
        PageLayout.lenient(try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8)))
    }

    // MARK: Reading

    func testLayoutsAreReadLeniently() throws {
        XCTAssertEqual(
            try layout(#"{"kind":"master","side":"trailing","ratio":0.7,"hero":"plugin.spot.now"}"#),
            .master(PageLayout.Master(side: .trailing, ratio: 0.7, hero: "plugin.spot.now")))
        // Defaults: leading, 0.6, the first tile.
        XCTAssertEqual(try layout(#"{"kind":"master"}"#), .master(PageLayout.Master()))
        XCTAssertEqual(try layout(#"{"kind":"master","side":"left","ratio":"big","hero":""}"#), .master(PageLayout.Master()))
        // The ratio is held to 0.5...0.75.
        XCTAssertEqual(try layout(#"{"kind":"master","ratio":0.9}"#), .master(PageLayout.Master(ratio: 0.75)))
        XCTAssertEqual(try layout(#"{"kind":"master","ratio":0.1}"#), .master(PageLayout.Master(ratio: 0.5)))

        XCTAssertEqual(try layout(#"{"kind":"columns","widths":[0.5,0.25,0.25]}"#), .columns([0.5, 0.25, 0.25]))
        // Made to add up to one.
        XCTAssertEqual(try layout(#"{"kind":"columns","widths":[2,1,1]}"#), .columns([0.5, 0.25, 0.25]))
        // Four at most; a fifth is dropped.
        XCTAssertEqual(try layout(#"{"kind":"columns","widths":[1,1,1,1,1]}"#), .columns([0.25, 0.25, 0.25, 0.25]))
        // Columns that cannot be used are the grid.
        XCTAssertNil(try layout(#"{"kind":"columns","widths":[1]}"#))
        XCTAssertNil(try layout(#"{"kind":"columns","widths":[0.5,0,0.5]}"#))
        XCTAssertNil(try layout(#"{"kind":"columns","widths":[0.5,"half"]}"#))
        XCTAssertNil(try layout(#"{"kind":"columns"}"#))

        XCTAssertNil(try layout(#"{"kind":"grid"}"#))
        XCTAssertNil(try layout(#"{"kind":"spiral"}"#))
        XCTAssertNil(try layout(#""master""#))
        XCTAssertNil(PageLayout.lenient(nil))
    }

    func testPagesCarryTheirLayout() throws {
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(#"""
        [{"id":"music","name":"Music","layout":{"kind":"master","side":"leading","ratio":0.6,"hero":"plugin.spot.now"}},
         {"id":"energy","name":"Energy","layout":{"kind":"columns","widths":[0.5,0.25,0.25]}},
         {"id":"main","name":"Home"},
         {"id":"odd","name":"Odd","layout":{"kind":"hexagons"}}]
        """#.utf8))
        let pages = try XCTUnwrap(HomePages.lenient(value))
        XCTAssertEqual(pages.map(\.layout), [
            .master(PageLayout.Master(hero: "plugin.spot.now")), .columns([0.5, 0.25, 0.25]), nil, nil,
        ])
        // Kept for the next launch in the gateway's form, and read back.
        let kept = try JSONDecoder().decode([HomePage].self, from: JSONEncoder().encode(pages))
        XCTAssertEqual(kept, pages)
        // A page from before layouts encodes as it did.
        let plain = try XCTUnwrap(String(data: JSONEncoder().encode(HomePage(id: "main", name: "Home")), encoding: .utf8))
        XCTAssertFalse(plain.contains("layout"))
        // A kept layout this build cannot use is the grid, not a lost page.
        let odd = try JSONDecoder().decode(
            HomePage.self, from: Data(#"{"id":"x","name":"X","layout":{"kind":"columns","widths":[1]}}"#.utf8))
        XCTAssertEqual(odd, HomePage(id: "x", name: "X"))
    }

    // MARK: Master

    private let ids = ["a", "b", "c", "d"]

    func testMasterPutsTheHeroBesideTheRest() throws {
        let width = 1000.0
        let master = try XCTUnwrap(HomeBoard.pageColumns(
            .master(PageLayout.Master()), tileIDs: ids, columns: [], width: width))
        XCTAssertEqual(master.stacks, [[0], [1, 2, 3]])
        XCTAssertEqual(master.x[0], 0)
        XCTAssertEqual(master.widths[0], (width - 14) * 0.6, accuracy: 0.01)
        XCTAssertEqual(master.x[1], master.widths[0] + 14, accuracy: 0.01)
        XCTAssertEqual(master.x[1] + master.widths[1], width, accuracy: 0.01)

        // A named hero, on the trailing side; the rest keep their order.
        let trailing = try XCTUnwrap(HomeBoard.pageColumns(
            .master(PageLayout.Master(side: .trailing, ratio: 0.75, hero: "c")), tileIDs: ids, columns: [], width: width))
        XCTAssertEqual(trailing.stacks, [[0, 1, 3], [2]])
        XCTAssertEqual(trailing.widths[1], (width - 14) * 0.75, accuracy: 0.01)
        XCTAssertEqual(trailing.x[1] + trailing.widths[1], width, accuracy: 0.01)
        XCTAssertEqual(trailing.column(of: 2), 2)

        // A hero that is not on the page: the first tile.
        XCTAssertEqual(HomeBoard.pageColumns(
            .master(PageLayout.Master(hero: "gone")), tileIDs: ids, columns: [], width: width)?.stacks, [[0], [1, 2, 3]])
    }

    func testMasterFallsBackToTheGrid() {
        // One tile, or a board too narrow for two 320-point cells.
        XCTAssertNil(HomeBoard.pageColumns(.master(PageLayout.Master()), tileIDs: ["a"], columns: [], width: 1000))
        XCTAssertNil(HomeBoard.pageColumns(.master(PageLayout.Master()), tileIDs: ids, columns: [], width: 600))
        XCTAssertNotNil(HomeBoard.pageColumns(.master(PageLayout.Master()), tileIDs: ids, columns: [], width: 654))
        // Larger text: the cells are wider.
        XCTAssertNil(HomeBoard.pageColumns(.master(PageLayout.Master()), tileIDs: ids, columns: [], width: 900, textScale: 1.5))
        XCTAssertNil(HomeBoard.pageColumns(nil, tileIDs: ids, columns: [], width: 1400))
    }

    // MARK: Columns

    func testColumnsTakeTheirFractionsOfTheWidth() throws {
        let width = 1400.0
        let laid = try XCTUnwrap(HomeBoard.pageColumns(
            .columns([0.5, 0.25, 0.25]), tileIDs: ids, columns: [nil, nil, nil, nil], width: width))
        let available = width - 28
        XCTAssertEqual(laid.widths, [available * 0.5, available * 0.25, available * 0.25])
        XCTAssertEqual(laid.x, [0, available * 0.5 + 14, available * 0.75 + 28])
        XCTAssertEqual(laid.x[2] + laid.widths[2], width, accuracy: 0.01)
        // Too narrow for two cells: the grid.
        XCTAssertNil(HomeBoard.pageColumns(.columns([0.5, 0.5]), tileIDs: ids, columns: [nil, nil, nil, nil], width: 500))
        // A columns page draws its columns even when every tile names one
        // column (the one-plugin rule would not).
        XCTAssertEqual(HomeBoard.pageColumns(
            .columns([0.5, 0.5]), tileIDs: ids, columns: [1, 1, 1, 1], width: width)?.stacks, [[0, 1, 2, 3], []])
    }

    func testATileGoesToItsColumnOrToTheOneWithFewestSoFar() {
        // Unnamed: round the columns, leading first on a tie.
        XCTAssertEqual(HomeBoard.assign(columns: [nil, nil, nil, nil, nil], count: 3), [[0, 3], [1, 4], [2]])
        // Named ones count toward the fewest; out of range is held to the
        // count.
        XCTAssertEqual(HomeBoard.assign(columns: [2, nil, nil, 9, 0, nil], count: 3), [[1, 4], [0, 5], [2, 3]])
        // In page order, never by height: the same tiles always land in
        // the same columns.
        XCTAssertEqual(HomeBoard.assign(columns: [1, 1, nil, nil], count: 2), [[0, 1], [2, 3]])
    }

    // MARK: Size limits inside a column

    func testATileHeldToAWidthSitsInItsCell() {
        // 1400 wide: the grid would have four 339.5-point columns.
        let unit = (1400.0 - 42) / 4
        XCTAssertEqual(HomeBoard.limitedWidth(cell: 800, size: .none, span: 1, width: 1400), 800)
        XCTAssertEqual(HomeBoard.limitedWidth(cell: 800, size: TileSize(fixed: true), span: 1, width: 1400), unit, accuracy: 0.01)
        XCTAssertEqual(
            HomeBoard.limitedWidth(cell: 800, size: TileSize(fixed: true), span: 2, width: 1400), unit * 2 + 14, accuracy: 0.01)
        XCTAssertEqual(HomeBoard.limitedWidth(cell: 800, size: TileSize(maxWidth: 480), span: 1, width: 1400), 480)
        // Never wider than its cell.
        XCTAssertEqual(HomeBoard.limitedWidth(cell: 300, size: TileSize(fixed: true, maxWidth: 480), span: 4, width: 1400), 300)
    }
}
