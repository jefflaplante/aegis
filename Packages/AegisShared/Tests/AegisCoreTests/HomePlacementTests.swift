import XCTest
@testable import AegisCore

final class HomePlacementTests: XCTestCase {
    private func json<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try XCTUnwrap(String(data: encoder.encode(value), encoding: .utf8))
    }

    // MARK: Frames

    func testPlaceFrameIsAsBeforeWithoutAnOrder() throws {
        XCTAssertEqual(
            try json(SurfacePlaceOut(widgetID: "weather", page: "energy")),
            #"{"page":"energy","scope":"home","type":"surface_place","widget_id":"weather"}"#)
        // The wire encoder, as the app sends it: no new keys at all.
        let plain = try XCTUnwrap(String(data: WireCodec.encode(SurfacePlaceOut(widgetID: "weather", page: "energy")), encoding: .utf8))
        XCTAssertFalse(plain.contains("order_ids"))
        XCTAssertFalse(plain.contains("column"))
    }

    func testPlaceFrameCarriesTheDrag() throws {
        XCTAssertEqual(
            try json(SurfacePlaceOut(
                widgetID: "news", page: "main", orderIDs: ["weather", "news", "calendar", "plugin.spot.now"], column: 2)),
            #"{"column":2,"order_ids":["weather","news","calendar","plugin.spot.now"],"page":"main","scope":"home","type":"surface_place","widget_id":"news"}"#)
        XCTAssertEqual(
            try json(SurfacePlaceOut(widgetID: "news", page: "main", orderIDs: ["news", "weather"])),
            #"{"order_ids":["news","weather"],"page":"main","scope":"home","type":"surface_place","widget_id":"news"}"#)
    }

    func testResetFrames() throws {
        XCTAssertEqual(
            try json(SurfaceResetOut(widgetID: "news")),
            #"{"scope":"home","type":"surface_reset","widget_id":"news"}"#)
        XCTAssertEqual(
            try json(SurfaceResetOut(page: "main")),
            #"{"page":"main","scope":"home","type":"surface_reset"}"#)
    }

    func testLayoutNeedsTheGateway() {
        XCTAssertTrue(SurfaceLayout.available(supports: ["surface.v1", "surface.layout.v1"]))
        XCTAssertFalse(SurfaceLayout.available(supports: ["surface.v1"]))
        XCTAssertFalse(SurfaceLayout.available(supports: nil))
    }

    // MARK: The order a drag sends

    private func tile(_ id: String, column: Int? = nil) -> HomeTile {
        var tile = HomeTile(id: id, title: id, widget: nil, builtIn: false)
        tile.placedColumn = column
        return tile
    }

    private func page(_ tiles: [HomeTile], layout: PageLayout? = nil) -> HomePageTiles {
        HomePageTiles(page: HomePage(id: "main", name: "Home", layout: layout), number: 1, tiles: tiles)
    }

    func testADragSendsThePagesNewOrder() throws {
        let grid = page(["a", "b", "c", "d"].map { tile($0) })
        // Onto a later tile: after it. Onto an earlier one: before it.
        let later = try XCTUnwrap(SurfaceLayout.drag("a", onto: "c", page: grid))
        XCTAssertEqual(later.orderIDs, ["b", "c", "a", "d"])
        XCTAssertNil(later.column)
        XCTAssertEqual(SurfaceLayout.drag("d", onto: "b", page: grid)?.orderIDs, ["a", "d", "b", "c"])
        // Nothing to send.
        XCTAssertNil(SurfaceLayout.drag("a", onto: "a", page: grid))
        XCTAssertNil(SurfaceLayout.drag("a", onto: "elsewhere", page: grid))
        XCTAssertNil(SurfaceLayout.drag("elsewhere", onto: "a", page: grid))
        // A hero page has no columns to name.
        XCTAssertNil(SurfaceLayout.drag("c", onto: "a", page: page(grid.tiles, layout: .master(PageLayout.Master())))?.column)
    }

    func testOnAPageInColumnsTheDragNamesTheColumnDroppedInto() {
        // Three columns: a, b, c take one each, then d goes to the first.
        let columns = page(["a", "b", "c", "d"].map { tile($0) }, layout: .columns([0.4, 0.3, 0.3]))
        XCTAssertEqual(SurfaceLayout.drag("d", onto: "c", page: columns)?.column, 3)
        XCTAssertEqual(SurfaceLayout.drag("d", onto: "c", page: columns)?.orderIDs, ["a", "b", "d", "c"])
        // A tile that names its column counts there; one dropped in its
        // own column still says so, so the new order cannot move it.
        let named = page([tile("a", column: 2), tile("b"), tile("c")], layout: .columns([0.5, 0.5]))
        XCTAssertEqual(SurfaceLayout.drag("c", onto: "a", page: named)?.column, 2)
        XCTAssertEqual(SurfaceLayout.drag("b", onto: "c", page: named)?.column, 1)
    }

    func testOnAOnePluginPageInColumnsOnlyAChangeOfColumnIsSent() {
        let music = page([
            tile("plugin.spot.now", column: 1), tile("plugin.spot.rooms", column: 2), tile("plugin.spot.next", column: 2),
        ])
        XCTAssertEqual(SurfaceLayout.drag("plugin.spot.now", onto: "plugin.spot.next", page: music)?.column, 2)
        XCTAssertNil(SurfaceLayout.drag("plugin.spot.rooms", onto: "plugin.spot.next", page: music)?.column)
        // Not every tile names a column: rows, no column.
        let mixed = page([tile("plugin.spot.now", column: 1), tile("plugin.spot.rooms")])
        XCTAssertNil(SurfaceLayout.drag("plugin.spot.rooms", onto: "plugin.spot.now", page: mixed)?.column)
    }

    // MARK: Showing a drag before the answer

    private func put(_ id: String, rev: UInt64 = 1) -> SurfaceOp {
        SurfaceOp(scope: "home", op: "widget.put", rev: rev, widget: SurfaceWidget(id: id, slot: "home", root: .null))
    }

    func testADragShowsAtOnceAndEndsWithTheAnswer() {
        let tiles = ["a", "b", "c"].map { tile($0) }
        var drags = HomeReorders()
        let serial = drags.begin(page: "main", ids: ["c", "a", "b"], moved: "c", column: 2)
        XCTAssertEqual(drags.applied(to: tiles).map(\.id), ["c", "a", "b"])
        XCTAssertEqual(drags.applied(to: tiles).first?.column, 2)

        // A put of another page's tile says nothing of this drag.
        XCTAssertEqual(drags.settle(by: put("x")), [:])
        // A put of one of its tiles is the answer: let go a moment later.
        XCTAssertEqual(drags.settle(by: put("a")), ["main": serial])
        XCTAssertFalse(drags.pending.isEmpty)
        drags.end(page: "main", serial: serial)
        XCTAssertEqual(drags.applied(to: tiles).map(\.id), ["a", "b", "c"])
        XCTAssertNil(drags.applied(to: tiles).first?.column)
    }

    func testASnapshotEndsEveryDragAndALaterDragOutlivesAnEarlierOnesTimeout() {
        var drags = HomeReorders()
        let first = drags.begin(page: "main", ids: ["b", "a"], moved: "b", column: nil)
        let second = drags.begin(page: "main", ids: ["a", "b"], moved: "a", column: nil)
        // The first one's confirm window runs out: the second stays.
        drags.end(page: "main", serial: first)
        XCTAssertEqual(drags.pending["main"]?.serial, second)
        drags.begin(page: "music", ids: ["x", "y"], moved: "x", column: 1)
        // Pages in a steady order.
        XCTAssertEqual(drags.order, ["a", "b", "x", "y"])
        // A snapshot answers a drag that changed nothing: all go back.
        drags.settle(by: SurfaceOp(scope: "home", op: "snapshot", rev: 9, widgets: []))
        XCTAssertTrue(drags.pending.isEmpty)
    }

    func testARemovedTileLeavesTheDrag() {
        var drags = HomeReorders()
        drags.begin(page: "main", ids: ["a", "b", "c"], moved: "a", column: nil)
        drags.settle(by: SurfaceOp(scope: "home", op: "widget.remove", rev: 1, widgetID: "b"))
        XCTAssertEqual(drags.order, ["a", "c"])
    }
}
