import XCTest
@testable import AegisCore

final class TileSizeTests: XCTestCase {
    private let spacing = 14.0

    // MARK: The grid

    func testWithoutLimitsTheGridIsAsBefore() {
        for spans in [[1, 2, 2, 1, 1], [1], [2, 1], [1, 1, 1, 1, 1], [4, 1, 3]] {
            for width in [380.0, 700, 1000, 1400, 2200] {
                let before = HomeBoard.layout(spans: spans, width: width)
                XCTAssertEqual(HomeBoard.layout(spans: spans, width: width, sizes: spans.map { _ in .none }), before)
                XCTAssertEqual(
                    SceneLayoutMath.grid(
                        spans: spans.map { Optional($0) }, wanted: nil, minCell: 320, cap: 12, width: width,
                        spacing: spacing, fixed: spans.map { _ in false }, maxWidths: spans.map { _ in nil }),
                    before)
            }
        }
        // The scene grid's own calls are untouched too.
        let plain = SceneLayoutMath.grid(spans: [8, 4, 12], wanted: 12, minCell: nil, cap: 6, width: 1190, spacing: 10)
        XCTAssertEqual(
            SceneLayoutMath.grid(
                spans: [8, 4, 12], wanted: 12, minCell: nil, cap: 6, width: 1190, spacing: 10,
                fixed: [false, false, false]),
            plain)
    }

    func testAFixedTileIsItsSpanAndTheOthersTakeTheRest() {
        // 1400 wide: four columns. Row of three one-column tiles is short:
        // today each gets a third.
        let unit = (1400.0 - spacing * 3) / 4
        let cells = HomeBoard.layout(
            spans: [1, 1, 1], width: 1400, sizes: [.none, TileSize(fixed: true), .none])
        XCTAssertEqual(cells.map(\.row), [0, 0, 0])
        XCTAssertEqual(cells[1].width, unit, accuracy: 0.01)
        let rest = (1400.0 - spacing * 2 - unit) / 2
        XCTAssertEqual(cells[0].width, rest, accuracy: 0.01)
        XCTAssertEqual(cells[2].width, rest, accuracy: 0.01)
        XCTAssertEqual(cells[1].x, rest + spacing, accuracy: 0.01)
        XCTAssertEqual(cells[2].x + cells[2].width, 1400, accuracy: 0.01)

        // In a full row a fixed tile is already its span: nothing moves.
        let full = HomeBoard.layout(spans: [1, 1, 1, 1], width: 1400, sizes: [TileSize(fixed: true), .none, .none, .none])
        XCTAssertEqual(full, HomeBoard.layout(spans: [1, 1, 1, 1], width: 1400))

        // A fixed two-column tile: two columns and the gap between them.
        let wide = HomeBoard.layout(spans: [2, 1], width: 1400, sizes: [TileSize(fixed: true), .none])
        XCTAssertEqual(wide[0].width, unit * 2 + spacing, accuracy: 0.01)
        XCTAssertEqual(wide[1].x + wide[1].width, 1400, accuracy: 0.01)
    }

    func testLeftoverGoesToStretchableTilesInProportionToSpan() {
        let cells = HomeBoard.layout(
            spans: [1, 2], width: 1400, sizes: [.none, .none])
        XCTAssertEqual(cells[1].width, 2 * cells[0].width, accuracy: 0.01)
        // A max width on the first: the second takes what it gives up.
        let limited = HomeBoard.layout(spans: [1, 1, 2], width: 1400, sizes: [TileSize(maxWidth: 200), .none, .none])
        XCTAssertEqual(limited[0].width, 200, accuracy: 0.01)
        // A full row: each had its columns; what the first gave up is
        // shared one to two.
        let unit = (1400.0 - spacing * 3) / 4
        let given = unit - 200
        XCTAssertEqual(limited[1].width, unit + given / 3, accuracy: 0.01)
        XCTAssertEqual(limited[2].width, unit * 2 + spacing + given * 2 / 3, accuracy: 0.01)
        XCTAssertEqual(limited[2].x + limited[2].width, 1400, accuracy: 0.01)
    }

    func testLeftoverIsSharedAgainWhenATileReachesItsLimit() {
        // Three one-column tiles in a row of four columns; the first is
        // held to 200, the second to 400: the third takes the rest.
        let cells = HomeBoard.layout(
            spans: [1, 1, 1], width: 1400, sizes: [TileSize(maxWidth: 200), TileSize(maxWidth: 400), .none])
        XCTAssertEqual(cells[0].width, 200, accuracy: 0.01)
        XCTAssertEqual(cells[1].width, 400, accuracy: 0.01)
        XCTAssertEqual(cells[2].width, 1400 - spacing * 2 - 600, accuracy: 0.01)
        XCTAssertEqual(cells[2].x + cells[2].width, 1400, accuracy: 0.01)
    }

    func testARowNoTileMayStretchEndsShort() {
        let unit = (1400.0 - spacing * 3) / 4
        let cells = HomeBoard.layout(
            spans: [1, 1], width: 1400, sizes: [TileSize(fixed: true), TileSize(maxWidth: 250)])
        XCTAssertEqual(cells[0].x, 0)
        XCTAssertEqual(cells[0].width, unit, accuracy: 0.01)
        XCTAssertEqual(cells[1].x, unit + spacing, accuracy: 0.01)
        XCTAssertEqual(cells[1].width, 250, accuracy: 0.01)
        XCTAssertLessThan(cells[1].x + cells[1].width, 1400 - 100)
    }

    func testOnAPhoneAFixedTileIsTheOneColumn() {
        // One column: a fixed tile is the whole width, a max width holds.
        let cells = HomeBoard.layout(spans: [1, 2], width: 380, sizes: [TileSize(fixed: true), TileSize(maxWidth: 300)])
        XCTAssertEqual(cells.map(\.row), [0, 1])
        XCTAssertEqual(cells[0].width, 380, accuracy: 0.01)
        XCTAssertEqual(cells[1].width, 300, accuracy: 0.01)
    }

    // MARK: Height

    func testTheDefaultCapHoldsListsAndVeryTallTiles() {
        let list = TileHeight.cap(maxHeight: nil, mostlyList: true, textScale: 1)
        XCTAssertEqual(list, TileHeight.Cap(cap: 520, threshold: 520))
        XCTAssertEqual(list.height(natural: 300), 300)
        XCTAssertEqual(list.height(natural: 900), 520)

        // Any other tile keeps its height up to one and a half times.
        let other = TileHeight.cap(maxHeight: nil, mostlyList: false, textScale: 1)
        XCTAssertEqual(other, TileHeight.Cap(cap: 520, threshold: 780))
        XCTAssertEqual(other.height(natural: 700), 700)
        XCTAssertEqual(other.height(natural: 781), 520)

        // Larger text, a taller cap.
        XCTAssertEqual(TileHeight.cap(maxHeight: nil, mostlyList: true, textScale: 1.5).cap, 780)

        // The gateway's height wins, list or not.
        XCTAssertEqual(
            TileHeight.cap(maxHeight: 300, mostlyList: false, textScale: 2), TileHeight.Cap(cap: 300, threshold: 300))
    }

    func testOnAPhoneAHeldTileLeavesPageToDragBy() {
        // 600 points of page: a held tile is at most 360.
        let list = TileHeight.cap(maxHeight: nil, mostlyList: true, textScale: 1, compactPage: 600)
        XCTAssertEqual(list, TileHeight.Cap(cap: 360, threshold: 360))
        XCTAssertEqual(TileHeight.cap(maxHeight: 900, mostlyList: false, textScale: 1, compactPage: 600).cap, 360)
        // A tile that is not held does not scroll, so it may be taller.
        let other = TileHeight.cap(maxHeight: nil, mostlyList: false, textScale: 1, compactPage: 600)
        XCTAssertEqual(other.height(natural: 700), 700)
        XCTAssertEqual(other.height(natural: 800), 360)
        // A page not measured yet, or a tiny one.
        XCTAssertEqual(TileHeight.cap(maxHeight: nil, mostlyList: true, textScale: 1, compactPage: 0).cap, 520)
        XCTAssertEqual(TileHeight.cap(maxHeight: nil, mostlyList: true, textScale: 1, compactPage: 100).cap, 120)
    }

    func testMostlyAList() throws {
        func node(_ json: String) throws -> JSONValue {
            try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        }
        let rows = (1...12).map { #"{"id":"r\#($0)","title":"Row \#($0)","subtitle":"Detail"}"# }.joined(separator: ",")
        XCTAssertTrue(TileHeight.isMostlyList(try node(#"{"type":"list","items":[]}"#)))
        XCTAssertTrue(TileHeight.isMostlyList(try node(
            #"{"type":"stack","children":[{"type":"text","value":"Inbox"},{"type":"list","items":[\#(rows)]}]}"#)))
        // One level further in.
        XCTAssertTrue(TileHeight.isMostlyList(try node(
            #"{"type":"stack","children":[{"type":"metric","label":"a","value":"1"},{"type":"stack","children":[{"type":"list","items":[\#(rows)]}]}]}"#)))
        // A small list beside a big grid of figures is not.
        let metrics = (1...12).map { #"{"type":"metric","label":"m\#($0)","value":"\#($0)","unit":"%"}"# }.joined(separator: ",")
        XCTAssertFalse(TileHeight.isMostlyList(try node(
            #"{"type":"stack","children":[{"type":"list","items":[{"id":"a","title":"A"}]},{"type":"grid","children":[\#(metrics)]}]}"#)))
        XCTAssertFalse(TileHeight.isMostlyList(try node(#"{"type":"metric","label":"a","value":"1"}"#)))
        XCTAssertFalse(TileHeight.isMostlyList(.null))
    }

    // MARK: Decoding

    private func widget(_ fields: String) throws -> SurfaceWidget {
        try JSONDecoder().decode(
            SurfaceWidget.self, from: Data(#"{"id":"news","slot":"home","root":{"type":"text","value":"x"}\#(fields)}"#.utf8))
    }

    func testSizeFieldsAreRead() throws {
        let tile = try widget(#","width":"fixed","max_width":480,"max_height":520.0,"compact":"hide","overridden":["order","page"]"#)
        XCTAssertEqual(tile.width, "fixed")
        XCTAssertEqual(tile.maxWidth, 480)
        XCTAssertEqual(tile.maxHeight, 520)
        XCTAssertEqual(tile.compact, "hide")
        XCTAssertEqual(tile.overridden, ["order", "page"])
        XCTAssertEqual(tile.size, TileSize(fixed: true, maxWidth: 480, maxHeight: 520, hidesWhenCompact: true))
        // Kept for the next launch as they came.
        let again = try JSONDecoder().decode(SurfaceWidget.self, from: JSONEncoder().encode(tile))
        XCTAssertEqual(again, tile)
    }

    func testBadSizeValuesAreTheDefaultsAndNeverFailTheFrame() throws {
        let tile = try widget(#","width":"huge","max_width":"wide","max_height":-5,"compact":7,"overridden":["order",3,"size"]"#)
        XCTAssertNil(tile.width)
        XCTAssertNil(tile.maxWidth)
        XCTAssertNil(tile.maxHeight)
        XCTAssertNil(tile.compact)
        XCTAssertEqual(tile.overridden, ["order"])
        XCTAssertEqual(tile.size, .none)
        // Out of range: held to what the gateway allows.
        let clamped = try widget(#","max_width":20,"max_height":99999"#)
        XCTAssertEqual(clamped.maxWidth, 160)
        XCTAssertEqual(clamped.maxHeight, 4000)
        // Zero is none, as are the values that clear.
        let cleared = try widget(#","width":"fill","max_width":0,"compact":"show","overridden":[]"#)
        XCTAssertEqual(cleared.size, .none)
        XCTAssertNil(cleared.overridden)
        // A tile from a gateway that sends none of them.
        XCTAssertEqual(try widget("").size, .none)
        XCTAssertNil(try widget("").overridden)
    }

    func testATileTakesItsSizeAndOverridesFromItsEntry() throws {
        let widgets = try JSONDecoder().decode([SurfaceWidget].self, from: Data(#"""
        [{"id":"news","slot":"home","width":"fixed","overridden":["order"],"root":{"type":"text","value":"x"}},
         {"id":"weather","slot":"home","max_height":300,"column":2,"overridden":["page"]}]
        """#.utf8))
        let tiles = HomeBoard.tiles(widgets: widgets)
        let news = try XCTUnwrap(tiles.first { $0.id == "news" })
        XCTAssertTrue(news.size.fixed)
        XCTAssertEqual(news.overridden, ["order"])
        // A built-in tile's placement-only entry sizes and places it.
        let weather = try XCTUnwrap(tiles.first { $0.id == "weather" })
        XCTAssertNil(weather.widget)
        XCTAssertEqual(weather.size.maxHeight, 300)
        XCTAssertEqual(weather.column, 2)
        XCTAssertEqual(weather.overridden, ["page"])
        XCTAssertEqual(tiles.first { $0.id == "calendar" }?.size, TileSize.none)
    }

    func testTheClientDeclaresLayout() {
        XCTAssertTrue(Capability.declared.contains("surface.layout.v1"))
    }
}
