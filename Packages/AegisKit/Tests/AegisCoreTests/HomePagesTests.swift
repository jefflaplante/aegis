import XCTest
@testable import AegisCore

/// Home pages, client side (home pages contract v1, A2 and A4). All names
/// here are invented.
final class HomePagesTests: XCTestCase {
    // A pager left part way between two pages (Health with a quarter of
    // the next page showing) goes on to the nearest; one on a page stays.
    func testAPagerCaughtBetweenPagesSettlesOnTheNearest() {
        let width = 402.0
        XCTAssertEqual(HomePages.settle(offset: 4 * width + 100, width: width, count: 7), 4)
        XCTAssertEqual(HomePages.settle(offset: 4 * width + 300, width: width, count: 7), 5)
        XCTAssertEqual(HomePages.settle(offset: 4 * width - 120, width: width, count: 7), 4)
        XCTAssertNil(HomePages.settle(offset: 4 * width, width: width, count: 7))
        XCTAssertNil(HomePages.settle(offset: 4 * width + 0.3, width: width, count: 7))
        // Pulled past either end, it comes back to the end.
        XCTAssertEqual(HomePages.settle(offset: -60, width: width, count: 7), 0)
        XCTAssertEqual(HomePages.settle(offset: 6 * width + 80, width: width, count: 7), 6)
        XCTAssertNil(HomePages.settle(offset: 50, width: 0, count: 7))
        XCTAssertNil(HomePages.settle(offset: 50, width: width, count: 0))
    }

    private let divider: JSONValue = .object(["type": .string("divider")])

    private func op(_ json: String) throws -> SurfaceOp {
        guard case .surfaceOp(let op) = try WireCodec.decode(Data(json.utf8)) else {
            XCTFail("not a surface_op")
            return SurfaceOp(op: "none", rev: 0)
        }
        return op
    }

    private func state(_ frames: String...) throws -> SurfaceState {
        var state = SurfaceState()
        for frame in frames {
            XCTAssertEqual(state.apply(try op(frame)), .applied, frame)
        }
        return state
    }

    private func board(_ state: SurfaceState, order: [String] = [], moving: [String: String] = [:]) -> [HomePageTiles] {
        HomePages.board(
            HomeBoard.arranged(HomeBoard.tiles(widgets: state.widgets), order: order),
            pages: state.pages, moving: moving)
    }

    private func ids(_ board: [HomePageTiles]) -> [[String]] {
        board.map { $0.tiles.map(\.id) }
    }

    /// Every tile shown once, on a page that exists.
    private func assertWhole(_ board: [HomePageTiles], file: StaticString = #filePath, line: UInt = #line) {
        let all = board.flatMap { $0.tiles.map(\.id) }
        XCTAssertEqual(all.count, Set(all).count, "a tile is shown twice", file: file, line: line)
    }

    private let snapshot = #"""
    {"type":"surface_op","scope":"home","op":"snapshot","rev":7,
     "pages":[{"id":"main","name":"Home"},{"id":"energy","name":"Energy"},{"id":"house","name":"House"}],
     "widgets":[
       {"id":"weather","slot":"home","page":"main","root":{"type":"divider"}},
       {"id":"solar","slot":"home","page":"energy","order":20,"root":{"type":"divider"}},
       {"id":"meter","slot":"home","page":"energy","order":10,"span":2,"root":{"type":"divider"}},
       {"id":"rooms","slot":"home","page":"house","root":{"type":"divider"}},
       {"id":"markets","slot":"home","page":"house","order":5,"root":null}
     ]}
    """#

    // MARK: Capability and wire

    func testHelloDeclaresPages() throws {
        XCTAssertTrue(Capability.declared.contains("surface.home.pages.v1"))
        XCTAssertTrue(Capability.declared.contains(Capability.surfaceHomeV1))
        let hello = try XCTUnwrap(String(
            data: JSONEncoder().encode(ClientHello(client: "t", version: "1", capabilities: Capability.declared)),
            encoding: .utf8))
        XCTAssertTrue(hello.contains("surface.home.pages.v1"))
    }

    func testDecodesTheContractSnapshot() throws {
        let home = try state(snapshot)
        XCTAssertEqual(home.pages?.map(\.id), ["main", "energy", "house"])
        XCTAssertEqual(home.pages?.map(\.name), ["Home", "Energy", "House"])
        XCTAssertEqual(home.widgets.first { $0.id == "solar" }?.page, "energy")

        let pages = board(home)
        XCTAssertEqual(pages.map(\.number), [1, 2, 3])
        // Built-in tiles never placed are on the first page; the order
        // sorts tiles within their page.
        XCTAssertEqual(ids(pages), [["weather", "calendar", "news", "system"], ["meter", "solar"], ["markets", "rooms"]])
        XCTAssertEqual(pages[1].spokenName, "Page 2, Energy")
        XCTAssertEqual(pages[1].tiles.first?.span, 2)
        assertWhole(pages)
    }

    func testPlacementOnlyPutMovesABuiltInTileAndKeepsItsOwnContent() throws {
        let home = try state(
            snapshot,
            #"{"type":"surface_op","scope":"home","op":"widget.put","rev":8,"widget":{"id":"calendar","slot":"home","page":"energy","order":30,"span":2}}"#)
        let calendar = try XCTUnwrap(home.widgets.first { $0.id == "calendar" })
        XCTAssertTrue(calendar.isPlacementOnly)
        let pages = board(home)
        XCTAssertEqual(ids(pages)[1], ["meter", "solar", "calendar"])
        let tile = try XCTUnwrap(pages[1].tiles.last)
        XCTAssertNil(tile.widget, "the app draws its own content")
        XCTAssertTrue(tile.builtIn)
        XCTAssertEqual(tile.title, "Calendar")
        XCTAssertEqual(tile.span, 2)
        // A null scene reads the same; one for an id that is not built in
        // has nothing to draw.
        XCTAssertTrue(ids(pages)[2].contains("markets"))
        let stray = SurfaceWidget(id: "stray", slot: "home", page: "main", root: .null)
        XCTAssertFalse(HomeBoard.tiles(widgets: [stray]).contains { $0.id == "stray" })
        // A closed built-in stays away while it has only a placement.
        XCTAssertFalse(HomeBoard.tiles(widgets: home.widgets, dismissedBuiltIns: ["calendar"]).contains { $0.id == "calendar" })
    }

    // MARK: Page list changes

    func testHomePagesOpRenamesReordersAndRemoves() throws {
        var home = try state(snapshot)
        // Rename.
        XCTAssertEqual(home.apply(try op(#"{"type":"surface_op","scope":"home","op":"home.pages","rev":8,"pages":[{"id":"main","name":"Home"},{"id":"energy","name":"Power"},{"id":"house","name":"House"}]}"#)), .applied)
        XCTAssertEqual(board(home)[1].page.name, "Power")
        XCTAssertEqual(ids(board(home))[1], ["meter", "solar"])
        // Reorder: numbers follow the list; tiles with no page go with the
        // first page, whichever it is.
        XCTAssertEqual(home.apply(try op(#"{"type":"surface_op","scope":"home","op":"home.pages","rev":9,"pages":[{"id":"energy","name":"Power"},{"id":"main","name":"Home"},{"id":"house","name":"House"}]}"#)), .applied)
        XCTAssertEqual(board(home).map(\.page.id), ["energy", "main", "house"])
        XCTAssertEqual(ids(board(home))[0], ["meter", "calendar", "solar", "news", "system"])
        XCTAssertEqual(ids(board(home))[1], ["weather"])
        // Remove "house": the gateway sends the moved tiles first, then the
        // list. At no step is a tile on a page that is gone.
        let steps = [
            #"{"type":"surface_op","scope":"home","op":"widget.put","rev":10,"widget":{"id":"rooms","slot":"home","page":"energy","order":40,"root":{"type":"divider"}}}"#,
            #"{"type":"surface_op","scope":"home","op":"widget.put","rev":11,"widget":{"id":"markets","slot":"home","page":"energy","order":41}}"#,
            #"{"type":"surface_op","scope":"home","op":"home.pages","rev":12,"pages":[{"id":"energy","name":"Power"},{"id":"main","name":"Home"}]}"#,
        ]
        for frame in steps {
            XCTAssertEqual(home.apply(try op(frame)), .applied)
            XCTAssertTrue(HomePages.unknownPageIDs(widgets: home.widgets, pages: home.pages).isEmpty)
            assertWhole(board(home))
        }
        XCTAssertEqual(board(home).count, 2)
        XCTAssertEqual(ids(board(home))[0], ["meter", "calendar", "solar", "news", "rooms", "markets", "system"])
    }

    func testHomePagesOpKeepsTheRevisionSequence() throws {
        var home = try state(snapshot)
        // A gap: ask for a snapshot.
        XCTAssertEqual(home.apply(try op(#"{"type":"surface_op","scope":"home","op":"home.pages","rev":9,"pages":[{"id":"main","name":"Home"}]}"#)), .needsSync)
        // A list that cannot be read does not collapse the pages into one.
        XCTAssertEqual(home.apply(try op(#"{"type":"surface_op","scope":"home","op":"home.pages","rev":8,"pages":"oops"}"#)), .needsSync)
        XCTAssertEqual(home.pages?.count, 3)
        XCTAssertEqual(home.rev, 7)
    }

    // MARK: Older gateways and lenient decoding

    func testLegacyFramesGiveOnePageIdenticalToBefore() throws {
        let legacy = #"""
        {"type":"surface_op","session_key":"","scope":"home","op":"snapshot","rev":3,"widgets":[
          {"id":"weather","slot":"home","title":"Forecast","root":{"type":"divider"}},
          {"id":"news","slot":"home","hidden":true,"root":{"type":"divider"}},
          {"id":"deploys","slot":"home","order":5,"title":"Deploys","root":{"type":"divider"}},
          {"id":"zeta","slot":"home","root":{"type":"divider"}},
          {"id":"markets","slot":"home","order":900,"root":{"type":"divider"}}
        ]}
        """#
        var home = try state(legacy)
        XCTAssertNil(home.pages)
        let put = #"{"type":"surface_op","scope":"home","op":"widget.put","rev":4,"widget":{"id":"todo","slot":"home","order":15,"root":{"type":"divider"}}}"#
        XCTAssertEqual(home.apply(try op(put)), .applied)

        for order in [[], ["zeta", "weather"]] {
            let before = HomeBoard.arranged(HomeBoard.tiles(widgets: home.widgets), order: order)
            let pages = board(home, order: order)
            XCTAssertEqual(pages.count, 1, "one page: no strip")
            XCTAssertEqual(pages[0].page, HomePages.defaultPage)
            XCTAssertEqual(pages[0].tiles, before)
        }
        XCTAssertEqual(
            board(home)[0].tiles.map(\.id), ["deploys", "weather", "todo", "calendar", "system", "markets", "zeta"])
        // Nothing to resync for: every tile is on the one page by design.
        var resync = HomePageResync()
        XCTAssertFalse(resync.needsSync(widgets: home.widgets, pages: home.pages))
    }

    func testMissingOrMalformedPagesAreOnePage() throws {
        for pages in [#""pages":"x","#, #""pages":[],"#, #""pages":[{"name":"No id"},7],"#, ""] {
            let frame = #"{"type":"surface_op","scope":"home","op":"snapshot","rev":1,"# + pages
                + #""widgets":[{"id":"a","slot":"home","page":"elsewhere","root":{"type":"divider"}}]}"#
            let home = try state(frame)
            XCTAssertNil(home.pages, pages)
            XCTAssertEqual(board(home).map(\.page), [HomePage(id: "main", name: "Home")])
            XCTAssertTrue(board(home)[0].tiles.contains { $0.id == "a" })
        }
        // Entries are read one by one: a blank name is the id, a repeated
        // id keeps its first place.
        XCTAssertEqual(
            HomePages.lenient(.array([
                .object(["id": .string("main"), "name": .string("Home")]),
                .object(["id": .string("lab"), "name": .string("  ")]),
                .object(["id": .string("main"), "name": .string("Again")]),
                .string("junk"),
            ])),
            [HomePage(id: "main", name: "Home"), HomePage(id: "lab", name: "lab")])
        // A widget's page that is not a string is dropped, not fatal.
        let widget = try JSONDecoder().decode(
            SurfaceWidget.self, from: Data(#"{"id":"a","slot":"home","page":3,"root":{"type":"divider"}}"#.utf8))
        XCTAssertNil(widget.page)
    }

    func testWidgetRoundTripsThroughTheCacheWithItsPage() throws {
        let home = try state(snapshot)
        let cached = try JSONDecoder().decode([SurfaceWidget].self, from: JSONEncoder().encode(home.widgets))
        XCTAssertEqual(cached, home.widgets)
        let pages = try JSONDecoder().decode([HomePage].self, from: JSONEncoder().encode(try XCTUnwrap(home.pages)))
        XCTAssertEqual(pages, home.pages)
    }

    // MARK: Unknown pages

    func testUnknownPageShowsOnTheFirstPageAndAsksOnce() throws {
        var home = try state(snapshot)
        var resync = HomePageResync()
        XCTAssertFalse(resync.needsSync(widgets: home.widgets, pages: home.pages))

        let put = #"{"type":"surface_op","scope":"home","op":"widget.put","rev":8,"widget":{"id":"garden","slot":"home","page":"garden","root":{"type":"divider"}}}"#
        XCTAssertEqual(home.apply(try op(put)), .applied)
        XCTAssertEqual(ids(board(home))[0].last, "garden")
        XCTAssertTrue(resync.needsSync(widgets: home.widgets, pages: home.pages))
        // The fresh snapshot still has it: no second request.
        XCTAssertFalse(resync.needsSync(widgets: home.widgets, pages: home.pages))
        XCTAssertFalse(resync.needsSync(widgets: home.widgets, pages: home.pages))
        // Another unknown page is asked about once too.
        var second = try XCTUnwrap(home.widgets.first { $0.id == "rooms" })
        second.page = "attic"
        XCTAssertTrue(resync.needsSync(widgets: home.widgets + [second], pages: home.pages))
        XCTAssertFalse(resync.needsSync(widgets: home.widgets + [second], pages: home.pages))
        // Once the page exists the record is dropped, so it can be asked
        // about again if it goes missing later.
        let known = (home.pages ?? []) + [HomePage(id: "garden", name: "Garden"), HomePage(id: "attic", name: "Attic")]
        XCTAssertFalse(resync.needsSync(widgets: home.widgets + [second], pages: known))
        XCTAssertTrue(resync.asked.isEmpty)
        XCTAssertTrue(resync.needsSync(widgets: home.widgets, pages: home.pages))
    }

    // MARK: Page in view

    func testPageInViewFallsBackToTheFirstPage() throws {
        let pages = try XCTUnwrap(try state(snapshot).pages)
        XCTAssertEqual(HomePages.inView("energy", pages: pages).id, "energy")
        XCTAssertEqual(HomePages.inView("gone", pages: pages).id, "main")
        XCTAssertEqual(HomePages.inView(nil, pages: pages).id, "main")
        // The saved id is kept, not replaced, while its page is missing (a
        // gateway without pages, or a launch before the snapshot): it is
        // shown again once the page is back.
        XCTAssertEqual(HomePages.inView("energy", pages: nil), HomePages.defaultPage)
        XCTAssertEqual(HomePages.inView("energy", pages: pages).id, "energy")
    }

    func testSelectByNumberAndStepStopAtTheEnds() throws {
        let pages = try XCTUnwrap(try state(snapshot).pages)
        XCTAssertEqual(HomePages.page(number: 1, in: pages)?.id, "main")
        XCTAssertEqual(HomePages.page(number: 3, in: pages)?.id, "house")
        XCTAssertNil(HomePages.page(number: 4, in: pages))
        XCTAssertNil(HomePages.page(number: 0, in: pages))
        XCTAssertNil(HomePages.page(number: -2, in: pages))
        XCTAssertEqual(HomePages.step(from: "main", by: 1, in: pages)?.id, "energy")
        XCTAssertEqual(HomePages.step(from: "energy", by: -1, in: pages)?.id, "main")
        XCTAssertNil(HomePages.step(from: "main", by: -1, in: pages))
        XCTAssertNil(HomePages.step(from: "house", by: 1, in: pages))
        // From a page that is gone, steps count from the first page.
        XCTAssertEqual(HomePages.step(from: "gone", by: 1, in: pages)?.id, "energy")
        // One page: nowhere to go.
        XCTAssertNil(HomePages.step(from: nil, by: 1, in: nil))
        XCTAssertEqual(HomePages.page(number: 1, in: nil), HomePages.defaultPage)
    }

    /// The gateway may hold more pages than the digit keys reach. Every one
    /// is laid out, numbered, selectable by number and reached by stepping.
    func testMorePagesThanTheDigitKeysReach() {
        let count = 16
        XCTAssertGreaterThan(count, HomePages.keyed)
        let raw = JSONValue.array((1...count).map { n in
            .object(["id": .string("p\(n)"), "name": .string("Page \(n)")])
        })
        let pages = HomePages.lenient(raw)
        XCTAssertEqual(pages?.count, count)
        let board = HomePages.board([], pages: pages)
        XCTAssertEqual(board.map(\.number), Array(1...count))
        XCTAssertEqual(board.last?.spokenName, "Page 16, Page 16")
        XCTAssertEqual(HomePages.page(number: 10, in: pages)?.id, "p10")
        XCTAssertEqual(HomePages.page(number: count, in: pages)?.id, "p16")
        XCTAssertNil(HomePages.page(number: count + 1, in: pages))
        XCTAssertEqual(HomePages.step(from: "p9", by: 1, in: pages)?.id, "p10")
        XCTAssertEqual(HomePages.step(from: "p10", by: -1, in: pages)?.id, "p9")
        XCTAssertEqual(HomePages.inView("p12", pages: pages).id, "p12")
    }

    // MARK: Moving a tile

    func testPlaceFrame() throws {
        let frame = try XCTUnwrap(String(
            data: JSONEncoder().encode(SurfacePlaceOut(widgetID: "weather", page: "energy")), encoding: .utf8))
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [String: String])
        XCTAssertEqual(fields, ["type": "surface_place", "scope": "home", "widget_id": "weather", "page": "energy"])
    }

    func testMoveShowsAtOnceAndRollsBackWhenTheGatewayDisagrees() throws {
        var home = try state(snapshot)
        var moves = HomeMoves()
        moves.begin("weather", to: "house")
        var pages = board(home, moving: moves.pending)
        XCTAssertEqual(ids(pages), [["calendar", "news", "system"], ["meter", "solar"], ["markets", "rooms", "weather"]])
        assertWhole(pages)

        // A snapshot that still has the tile on its old page: it goes back.
        let again = try op(snapshot.replacingOccurrences(of: #""rev":7"#, with: #""rev":8"#))
        XCTAssertEqual(home.apply(again), .applied)
        XCTAssertEqual(moves.settle(by: again), [], "not confirmed: the drag order is kept")
        XCTAssertTrue(moves.pending.isEmpty)
        XCTAssertEqual(ids(board(home, moving: moves.pending))[0].first, "weather")

        // A put that disagrees moves it back too; one that agrees keeps it.
        moves.begin("weather", to: "energy")
        let back = try op(#"{"type":"surface_op","scope":"home","op":"widget.put","rev":9,"widget":{"id":"weather","slot":"home","page":"main","root":{"type":"divider"}}}"#)
        XCTAssertEqual(home.apply(back), .applied)
        XCTAssertEqual(moves.settle(by: back), [])
        XCTAssertEqual(ids(board(home, moving: moves.pending))[0].first, "weather")

        moves.begin("weather", to: "energy")
        let agreed = try op(#"{"type":"surface_op","scope":"home","op":"widget.put","rev":10,"widget":{"id":"weather","slot":"home","page":"energy","order":21,"root":{"type":"divider"}}}"#)
        XCTAssertEqual(home.apply(agreed), .applied)
        XCTAssertEqual(moves.settle(by: agreed), ["weather"], "confirmed")
        pages = board(home, moving: moves.pending)
        XCTAssertEqual(ids(pages)[1], ["meter", "solar", "weather"])
        assertWhole(pages)

        // A put for another tile settles nothing.
        moves.begin("news", to: "house")
        XCTAssertEqual(moves.settle(by: back), [])
        XCTAssertEqual(moves.pending, ["news": "house"])
        // A snapshot confirms the moves it shows done and ends the others.
        var confirming = try op(snapshot)
        confirming.widgets = (confirming.widgets ?? []) + [SurfaceWidget(id: "news", slot: "home", page: "house", root: .null)]
        var both = moves
        both.begin("weather", to: "house")
        XCTAssertEqual(both.settle(by: confirming), ["news"])
        XCTAssertTrue(both.pending.isEmpty)
        // No answer in time: back it goes, unless moved again since.
        moves.expire("news", to: "energy")
        XCTAssertEqual(moves.pending, ["news": "house"])
        moves.expire("news", to: "house")
        XCTAssertTrue(moves.pending.isEmpty)
        // A move to a page that no longer exists shows the tile where it is.
        XCTAssertEqual(ids(board(home, moving: ["news": "gone"]))[0], ["calendar", "news", "system"])
    }

    func testLocalPlacementPutsTheTileAtTheEndOfItsNewPage() throws {
        var home = try state(snapshot)
        // A held tile: copied with its new page, one past the highest order.
        let weather = try XCTUnwrap(HomePages.placement(of: "weather", on: "energy", widgets: home.widgets, pages: home.pages))
        XCTAssertEqual(weather.page, "energy")
        XCTAssertEqual(weather.order, 21)
        XCTAssertFalse(weather.isPlacementOnly)
        // A built-in tile the gateway holds nothing for: a placement only.
        // A tile with no order counts where it sorts (after the built-ins).
        let calendar = try XCTUnwrap(HomePages.placement(of: "calendar", on: "house", widgets: home.widgets, pages: home.pages))
        XCTAssertTrue(calendar.isPlacementOnly)
        XCTAssertEqual(calendar.order, 1001)
        // The first page counts the built-in tiles that sit there unplaced.
        XCTAssertEqual(HomePages.placement(of: "rooms", on: "main", widgets: home.widgets, pages: home.pages)?.order, 51)
        // Unknown tile or page: nothing.
        XCTAssertNil(HomePages.placement(of: "nope", on: "house", widgets: home.widgets, pages: home.pages))
        XCTAssertNil(HomePages.placement(of: "weather", on: "gone", widgets: home.widgets, pages: home.pages))

        XCTAssertEqual(home.apply(SurfaceOp(scope: "home", op: "widget.put", rev: 8, widget: calendar)), .applied)
        XCTAssertEqual(ids(board(home))[2], ["markets", "rooms", "calendar"])
    }

    // MARK: Order within a page, hidden and dismissed tiles

    func testDragOrderAppliesWithinEachPage() throws {
        let home = try state(snapshot)
        // The user's order on this device names tiles across pages; each page
        // keeps its own tiles in that order, and a tile not named follows.
        let pages = board(home, order: ["solar", "system", "meter", "weather"])
        XCTAssertEqual(ids(pages), [["system", "weather", "calendar", "news"], ["solar", "meter"], ["markets", "rooms"]])
        // Dragging moves a tile among the tiles of its page only.
        let all = HomeBoard.arranged(HomeBoard.tiles(widgets: home.widgets), order: []).map(\.id)
        let dragged = HomeBoard.moved(all, id: "solar", onto: "meter")
        XCTAssertEqual(ids(board(home, order: dragged))[1], ["solar", "meter"])
        XCTAssertEqual(ids(board(home, order: dragged))[0], ids(board(home))[0])
    }

    func testHiddenAndDismissedTilesKeepTheirPage() throws {
        var home = try state(snapshot)
        let hide = #"{"type":"surface_op","scope":"home","op":"widget.put","rev":8,"widget":{"id":"solar","slot":"home","page":"energy","order":20,"hidden":true,"root":{"type":"divider"}}}"#
        let dismiss = #"{"type":"surface_op","scope":"home","op":"widget.put","rev":9,"widget":{"id":"rooms","slot":"home","page":"house","dismissed":true,"root":{"type":"divider"}}}"#
        XCTAssertEqual(home.apply(try op(hide)), .applied)
        XCTAssertEqual(home.apply(try op(dismiss)), .applied)
        XCTAssertEqual(ids(board(home)), [["weather", "calendar", "news", "system"], ["meter"], ["markets"]])
        XCTAssertEqual(home.widgets.first { $0.id == "solar" }?.page, "energy")
        XCTAssertEqual(home.widgets.first { $0.id == "rooms" }?.page, "house")
        // Shown again: back on the same page.
        let show = #"{"type":"surface_op","scope":"home","op":"widget.put","rev":10,"widget":{"id":"rooms","slot":"home","page":"house","root":{"type":"divider"}}}"#
        XCTAssertEqual(home.apply(try op(show)), .applied)
        XCTAssertEqual(ids(board(home))[2], ["markets", "rooms"])
        // Closed on this device (closing, or a built-in closed while empty)
        // does not move anything either.
        let closing = HomeBoard.tiles(widgets: home.widgets, closing: ["meter"])
        XCTAssertEqual(HomePages.board(closing, pages: home.pages)[1].tiles.map(\.id), [])
        XCTAssertEqual(HomePages.board(HomeBoard.tiles(widgets: home.widgets), pages: home.pages)[1].tiles.map(\.id), ["meter"])
    }

    // MARK: Review fixes: closing, scene-less widgets, placements over content

    func testClosingAMovedEmptyBuiltInStaysOnThisDevice() throws {
        let home = try state(
            snapshot,
            #"{"type":"surface_op","scope":"home","op":"widget.put","rev":8,"widget":{"id":"calendar","slot":"home","page":"energy","order":30}}"#)
        // Only a placement: closing it sends nothing (the device remembers it).
        XCTAssertFalse(HomeBoard.heldByGateway("calendar", widgets: home.widgets))
        XCTAssertFalse(HomeBoard.heldByGateway("markets", widgets: home.widgets))
        // A tile with content is the gateway's to close (surface_dismiss).
        XCTAssertTrue(HomeBoard.heldByGateway("weather", widgets: home.widgets))
        XCTAssertTrue(HomeBoard.heldByGateway("solar", widgets: home.widgets))
        XCTAssertFalse(HomeBoard.heldByGateway("news", widgets: home.widgets))
        // Closed here, it keeps its page and comes back on it.
        let closed = HomeBoard.tiles(widgets: home.widgets, dismissedBuiltIns: ["calendar"])
        XCTAssertEqual(HomePages.board(closed, pages: home.pages)[1].tiles.map(\.id), ["meter", "solar"])
        XCTAssertEqual(home.widgets.first { $0.id == "calendar" }?.page, "energy")
        XCTAssertEqual(ids(board(home))[1], ["meter", "solar", "calendar"])
    }

    func testOnlyHomeWidgetsMayComeWithoutAScene() throws {
        // A session's widget without a root fails the frame, as before.
        XCTAssertThrowsError(try WireCodec.decode(Data(
            #"{"type":"surface_op","session_key":"s","op":"widget.put","rev":1,"widget":{"id":"a","slot":"dock"}}"#.utf8)))
        XCTAssertThrowsError(try WireCodec.decode(Data(
            #"{"type":"surface_op","session_key":"s","op":"snapshot","rev":1,"widgets":[{"id":"a","root":{"type":"divider"}},{"id":"b"}]}"#.utf8)))
        // With a root (null included, which always decoded) it is read.
        XCTAssertNoThrow(try WireCodec.decode(Data(
            #"{"type":"surface_op","session_key":"s","op":"widget.put","rev":1,"widget":{"id":"a","root":null}}"#.utf8)))
        // A home tile without one is a placement.
        let home = try op(#"{"type":"surface_op","scope":"home","op":"widget.put","rev":1,"widget":{"id":"weather","page":"energy"}}"#)
        XCTAssertEqual(home.widget?.isPlacementOnly, true)
    }

    func testPlacementOverATileWithContent() throws {
        var home = try state(snapshot)
        // A built-in tile with the agent's content: moved, content kept.
        XCTAssertEqual(home.apply(try op(#"{"type":"surface_op","scope":"home","op":"widget.put","rev":8,"widget":{"id":"weather","slot":"home","page":"energy","order":3,"span":2}}"#)), .applied)
        let weather = try XCTUnwrap(home.widgets.first { $0.id == "weather" })
        XCTAssertEqual(weather.root, divider)
        XCTAssertEqual(weather.page, "energy")
        XCTAssertEqual(weather.order, 3)
        XCTAssertEqual(weather.span, 2)
        XCTAssertEqual(ids(board(home))[1], ["weather", "meter", "solar"])
        XCTAssertNotNil(board(home)[1].tiles.first?.widget)
        // Any other tile with content: not replaced, and the home screen is
        // asked for again.
        XCTAssertEqual(home.apply(try op(#"{"type":"surface_op","scope":"home","op":"widget.put","rev":9,"widget":{"id":"solar","slot":"home","page":"house"}}"#)), .needsSync)
        XCTAssertEqual(home.rev, 8)
        XCTAssertEqual(home.widgets.first { $0.id == "solar" }?.root, divider)
        XCTAssertEqual(home.widgets.first { $0.id == "solar" }?.page, "energy")
    }

    /// The strip marked Nutrition over the tiles of Training: a touch on
    /// the pager stopped a turn it had been told to make, and it said
    /// nothing. Whatever page a pager at rest draws, and however it got
    /// there, what it does next leaves the page drawn and the page in view
    /// the same.
    func testAPagerAtRestDrawsThePageInView() {
        let pages = ["home", "nutrition", "training"]
        // The turn from Training to Nutrition that stopped where it began.
        XCTAssertEqual(HomePages.atRest(drawn: 2, wanted: "nutrition", pages: pages, byHand: false), .scroll(to: "nutrition"))
        // A swipe is the user's choice of page: the strip follows it.
        XCTAssertEqual(HomePages.atRest(drawn: 2, wanted: "nutrition", pages: pages, byHand: true), .show("training"))
        for drawn in pages.indices {
            for wanted in pages {
                for byHand in [false, true] {
                    var shown = drawn
                    var inView = wanted
                    switch HomePages.atRest(drawn: drawn, wanted: wanted, pages: pages, byHand: byHand) {
                    case .inStep: break
                    case .show(let id): inView = id
                    case .scroll(let id): shown = pages.firstIndex(of: id) ?? -1
                    }
                    XCTAssertEqual(pages[shown], inView, "drawn \(drawn), wanted \(wanted), by hand \(byHand)")
                }
            }
        }
        // Nothing to go by (an offset past the pages, a page that has
        // gone): left alone, the snapshot that removed the page moves it.
        XCTAssertEqual(HomePages.atRest(drawn: 5, wanted: "home", pages: pages, byHand: false), .inStep)
        XCTAssertEqual(HomePages.atRest(drawn: -1, wanted: "home", pages: pages, byHand: true), .inStep)
        XCTAssertEqual(HomePages.atRest(drawn: 1, wanted: "gone", pages: pages, byHand: false), .inStep)
    }

    func testThePagerDecidesWhichPageIsInView() {
        let pages = ["home", "energy", "house"]
        func shows(_ page: String, scrolled: String?, wanted: String) -> Bool {
            HomePages.shows(page, scrolled: scrolled, wanted: wanted, pages: pages)
        }
        // Settled: the one page, and no other.
        XCTAssertTrue(shows("energy", scrolled: "energy", wanted: "energy"))
        XCTAssertFalse(shows("home", scrolled: "energy", wanted: "energy"))
        XCTAssertFalse(shows("house", scrolled: "energy", wanted: "energy"))
        // The pager landed on another page than the one this device means
        // to show (a window resized, an iPad turned): the page really
        // shown counts, and so does the other until the two agree.
        XCTAssertTrue(shows("house", scrolled: "house", wanted: "energy"))
        XCTAssertTrue(shows("energy", scrolled: "house", wanted: "energy"))
        XCTAssertFalse(shows("home", scrolled: "house", wanted: "energy"))
        // The pager names no page, or one that is gone: every page counts.
        for page in pages {
            XCTAssertTrue(shows(page, scrolled: nil, wanted: "energy"), page)
            XCTAssertTrue(shows(page, scrolled: "removed", wanted: "energy"), page)
        }
    }
}
