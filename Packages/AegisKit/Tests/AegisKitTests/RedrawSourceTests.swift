import AegisCore
@testable import AegisScene
import XCTest
@testable import AegisKit

/// What keeps a view from being built again when nothing it shows changed:
/// the environment value that can be compared, and the home screen's and
/// the canvas's own account of what they show.
@MainActor
final class RedrawSourceTests: XCTestCase {
    private final class Owner {}

    func testAMediaFetchEqualsAnotherOfTheSameOwner() {
        let owner = Owner(), other = Owner()
        let first = MediaFetch(owner: owner) { _ in (Data(), "image/png") }
        // Made again where the interface is built: another function value.
        let again = MediaFetch(owner: owner) { _ in (Data(), "image/png") }
        XCTAssertEqual(first, again)
        XCTAssertNotEqual(first, MediaFetch(owner: other) { _ in (Data(), "image/png") })
    }

    func testTheHomeScreenIsTheSameUntilSomethingItShowsChanges() throws {
        let model = AppModel()
        model.loadDemo()
        let before = HomeInputs(model)
        // A tool call, a reply's state: nothing of the home screen's.
        model.busy = true
        XCTAssertEqual(HomeInputs(model), before)

        var tile = try XCTUnwrap(model.home.widgets.first)
        tile.title = "Another title"
        model.putHomeTileLocally(tile)
        XCTAssertNotEqual(HomeInputs(model), before)

        let folded = HomeInputs(model)
        model.homeCollapsed.insert(tile.id)
        XCTAssertNotEqual(HomeInputs(model), folded)
    }

    /// One tile's change leaves the other tiles equal, so they are skipped.
    func testATileIsTheSameUntilWhatItShowsChanges() {
        func inputs(
            _ title: String, age: String? = "now", folded: Bool = false, busy: Set<String> = []
        ) -> HomeTileInputs {
            HomeTileInputs(
                tile: HomeBoard.tiles(widgets: [SurfaceWidget(id: "rain-card", title: title, slot: HomeBoard.slot, root: .object(["type": .string("text"), "text": .string("Rain")]))]).first { $0.id == "rain-card" }!,
                freshness: age, folded: folded, kiosk: false, shared: false, notice: nil,
                busyActions: busy, targets: [HomeTileInputs.Target(id: "p2", label: "2  House")], assistant: "Aegis", demo: true,
                onGateway: true, listsOffered: false, sheetsOffered: false, sheetButtonsOffered: false,
                lists: ListOutbox(), itemStates: [:], flapSound: nil, canReset: false, canRefresh: false)
        }
        let model = AppModel()
        XCTAssertEqual(HomeTileView(model: model, inputs: inputs("Weather")), HomeTileView(model: model, inputs: inputs("Weather")))
        XCTAssertNotEqual(inputs("Weather"), inputs("Forecast"))
        // A button that is answered is drawn again, not left busy.
        XCTAssertNotEqual(inputs("Weather", busy: ["trk.read.2026-12-14"]), inputs("Weather"))
        // The minute's tick changes a tile whose age text changed.
        XCTAssertNotEqual(inputs("Weather"), inputs("Weather", age: "1 min ago"))
        XCTAssertNotEqual(inputs("Weather"), inputs("Weather", folded: true))
    }

    private func tile(_ id: String, in model: AppModel) throws -> HomeTileInputs {
        let page = try XCTUnwrap(model.homeBoard.first { $0.tiles.contains { $0.id == id } })
        let tile = try XCTUnwrap(page.tiles.first { $0.id == id })
        return HomeView(model: model).tileInputs(tile, now: Date(timeIntervalSince1970: 1_798_000_000), targets: [])
    }

    private func homeOfTwoLists() -> AppModel {
        let model = AppModel()
        func list(_ id: String) -> SurfaceWidget {
            SurfaceWidget(id: id, title: id, slot: HomeBoard.slot, root: .object([
                "type": .string("list"), "id": .string("rows"),
                "items": .array([.object(["id": .string("r1"), "title": .string("Row")])]),
            ]))
        }
        model.apply(SurfaceOp(
            scope: HomeBoard.slot, op: "snapshot", rev: 1, widgets: [list("mail-list"), list("task-list")]))
        return model
    }

    /// A row the gateway says something about is drawn again on its own
    /// tile, and leaves the others as they are.
    func testARowsStateChangesItsOwnTileOnly() throws {
        let model = homeOfTwoLists()
        let mail = try tile("mail-list", in: model), tasks = try tile("task-list", in: model)
        model.feedDemo(#"{"type":"surface_op","scope":"home","rev":2,"op":"item.state","widget_id":"mail-list","node_id":"rows","item_id":"r1","state":{"flags":{"unread":true}}}"#)
        XCTAssertEqual(model.home.itemStates.count, 1)
        XCTAssertNotEqual(try tile("mail-list", in: model), mail)
        XCTAssertEqual(try tile("task-list", in: model), tasks)
    }

    /// The same for what this device sent: the pending row, its Undo strip,
    /// a refusal and a compose line are their own tile's.
    func testAnActionOnItsWayChangesItsOwnTileOnly() throws {
        let model = homeOfTwoLists()
        let tasks = try tile("task-list", in: model)
        let key = ListRowKey(widgetID: "mail-list", nodeID: "rows", itemID: "r1")
        var last = try tile("mail-list", in: model)
        func step(_ what: String, _ change: () -> Void) throws {
            change()
            let now = try tile("mail-list", in: model)
            XCTAssertNotEqual(now, last, what)
            XCTAssertEqual(try tile("task-list", in: model), tasks, what)
            last = now
        }
        let action = ListAction(id: "archive", label: "Archive", effect: .remove)
        try step("sent") { _ = model.listOutbox.begin(opID: "a", key: key, action: action, itemTitle: "Row") }
        try step("undo offered") {
            model.listOutbox.apply(SurfaceItemResultIn(opID: "a", ok: true, state: "queued", undoMS: 5000), now: Date())
        }
        try step("undone") { model.listOutbox.apply(SurfaceItemResultIn(opID: "a", ok: true, state: "cancelled"), now: Date()) }
        try step("notice") { model.listOutbox.note("Not connected", key: key, now: Date()) }
        try step("composed") { _ = model.listOutbox.compose(opID: "b", widgetID: "mail-list", nodeID: "rows", text: "Milk") }
        try step("refused") {
            model.listOutbox.apply(SurfaceItemResultIn(opID: "b", ok: false, code: "needs_approval"), now: Date())
        }
    }

    /// An op that settles nothing says the model changed once, for the home
    /// screen itself.
    func testAHomeOpIsSaidOnce() throws {
        let model = homeOfTwoLists()
        var said = 0
        let watch = model.objectWillChange.sink { said += 1 }
        defer { watch.cancel() }
        var tile = try XCTUnwrap(model.home.widgets.first)
        tile.title = "Another title"
        model.apply(SurfaceOp(scope: HomeBoard.slot, op: "widget.put", rev: 2, widget: tile))
        XCTAssertEqual(model.home.rev, 2)
        XCTAssertEqual(said, 1)
        model.feedDemo(#"{"type":"surface_op","scope":"home","rev":3,"op":"item.state","widget_id":"mail-list","node_id":"rows","item_id":"r1","state":{"flags":{"unread":true}}}"#)
        XCTAssertEqual(model.home.rev, 3)
        XCTAssertEqual(said, 2)
    }

    /// What an op does settle is still written: a move and a closed tile at
    /// once, an answered drag after the moment its other tiles take to come.
    func testAHomeOpStillSettlesMovesDragsAndClosedTiles() async throws {
        let model = homeOfTwoLists()
        model.homeMoves.begin("mail-list", to: "p2")
        model.homeAwaiting = ["mail-list"]
        model.homeReorders.begin(page: "p1", ids: ["task-list", "mail-list"], moved: "mail-list", column: nil)
        let tile = try XCTUnwrap(model.home.widgets.first { $0.id == "mail-list" })
        model.apply(SurfaceOp(scope: HomeBoard.slot, op: "widget.put", rev: 2, widget: tile))
        XCTAssertTrue(model.homeMoves.pending.isEmpty)
        XCTAssertTrue(model.homeAwaiting.isEmpty)
        XCTAssertEqual(model.homeReorders.order, ["task-list", "mail-list"], "held until the rest have come")
        try await Task.sleep(nanoseconds: 1_000_000_000)
        XCTAssertTrue(model.homeReorders.pending.isEmpty)

        model.homeReorders.begin(page: "p1", ids: ["task-list", "mail-list"], moved: "mail-list", column: nil)
        model.apply(SurfaceOp(scope: HomeBoard.slot, op: "snapshot", rev: 3, widgets: [tile]))
        XCTAssertTrue(model.homeReorders.pending.isEmpty)
    }

    /// A sheet opened, changed, acted on and closed leaves the home screen
    /// behind it as it is, while the sheet itself follows every step.
    func testASheetLeavesTheHomeScreenAsItIs() throws {
        let model = homeOfTwoLists()
        let before = HomeInputs(model)
        let id = "plugin.recipes.recipe.0123456789ab"
        let key = ListRowKey(widgetID: id, nodeID: "rows", itemID: "r1")
        func put(_ title: String, rev: UInt64) {
            model.apply(SurfaceOp(
                scope: HomeBoard.slot, op: "widget.put", rev: rev,
                widget: SurfaceWidget(
                    id: id, title: title, slot: HomeBoard.slot,
                    root: .object(["type": .string("text"), "text": .string(title)]))))
        }
        put("Soup", rev: 2)
        XCTAssertEqual(model.sheetWidget(id)?.title, "Soup")
        XCTAssertEqual(HomeInputs(model), before)
        put("Stew", rev: 3)
        XCTAssertEqual(model.sheetWidget(id)?.title, "Stew")
        XCTAssertEqual(HomeInputs(model), before)
        model.feedDemo(#"{"type":"surface_op","scope":"home","rev":4,"op":"item.state","widget_id":"\#(id)","node_id":"rows","item_id":"r1","state":{"flags":{"unread":true}}}"#)
        XCTAssertEqual(model.home.itemStates[key]?.flags, ["unread": true])
        XCTAssertEqual(HomeInputs(model), before)
        _ = model.listOutbox.begin(
            opID: "a", key: key, action: ListAction(id: "archive", label: "Archive", effect: .remove), itemTitle: "Row")
        model.listOutbox.apply(SurfaceItemResultIn(opID: "a", ok: true, state: "queued", undoMS: 5000), now: Date())
        XCTAssertNotNil(model.listOutbox.undoable(widgetID: id, now: Date()))
        XCTAssertEqual(HomeInputs(model), before)
        model.apply(SurfaceOp(scope: HomeBoard.slot, op: "widget.remove", rev: 5, widgetID: id))
        XCTAssertNil(model.sheetWidget(id))
        XCTAssertEqual(HomeInputs(model), before)
    }

    /// A tile's row is the home screen's: its state and an action on it are
    /// drawn, with or without a sheet up.
    func testARowOfATileChangesTheHomeScreen() {
        let model = homeOfTwoLists()
        let before = HomeInputs(model)
        model.feedDemo(#"{"type":"surface_op","scope":"home","rev":2,"op":"item.state","widget_id":"mail-list","node_id":"rows","item_id":"r1","state":{"flags":{"unread":true}}}"#)
        let unread = HomeInputs(model)
        XCTAssertNotEqual(unread, before)
        _ = model.listOutbox.begin(
            opID: "a", key: ListRowKey(widgetID: "mail-list", nodeID: "rows", itemID: "r1"),
            action: ListAction(id: "archive", label: "Archive", effect: .remove), itemTitle: "Row")
        XCTAssertNotEqual(HomeInputs(model), unread)
    }

    func testTheCanvasIsTheSameUntilItsSurfaceOrThreadChanges() {
        let model = AppModel()
        model.loadDemo()
        let before = CanvasInputs(model)
        model.busy = true
        XCTAssertEqual(CanvasInputs(model), before)
        model.apply(SurfaceOp(op: "canvas.clear", rev: model.surface.rev &+ 1))
        XCTAssertNotEqual(CanvasInputs(model), before)
    }

    func testDiagnosticsTextListsRepliesStillStreaming() {
        let snapshot = MetricsRegistry(clock: { 0 }).snapshot()
        let going = TurnRecord(deltas: 12, hitches: 4, worstHitchMS: 150)
        let text = AppModel.diagnosticsText(snapshot, turns: [], underWay: [going])
        XCTAssertTrue(text.contains("turn_under_way correlation_id=none deltas=12 hitches=4 worst_hitch_ms=150"))
        XCTAssertFalse(AppModel.diagnosticsText(snapshot, turns: []).contains("turn_under_way"))
    }
}
