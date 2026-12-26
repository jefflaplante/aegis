import XCTest
@testable import AegisCore

/// Sheets a plugin draws for a row of its tile: what is read from a row,
/// what is sent and read back, and where a sheet is kept. All names are
/// invented.
final class ListSheetTests: XCTestCase {
    private func json(_ text: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    private func widget(_ id: String, title: String = "Books", row: String = "Rex's field guide") throws -> SurfaceWidget {
        try JSONDecoder().decode(SurfaceWidget.self, from: Data(#"""
        {"id": "\#(id)", "title": "\#(title)", "slot": "home",
         "root": {"type": "list", "id": "rows", "items": [{"id": "r1", "title": "\#(row)"}]}}
        """#.utf8))
    }

    private let sheetID = "plugin.bujo.collection.0123456789ab"

    func testARowSaysItOpensASheetAndWhatAnEditStartsFrom() throws {
        let spec = ListSpec(try XCTUnwrap(SceneNode(try json(#"""
        {"type": "list", "id": "folders", "items": [
          {"id": "books", "title": "Books", "sheet": {"view": "collection", "args": {"collection": "books"}}},
          {"id": "r1", "title": "Rex's field guide", "input_text": "title: Rex's field guide; shelf: projects.alpha"},
          {"id": "plain", "title": "Plain", "sheet": "collection", "input_text": ""}]}
        """#))))
        XCTAssertTrue(spec.items[0].opensSheet)
        XCTAssertNil(spec.items[0].inputText)
        XCTAssertFalse(spec.items[1].opensSheet)
        XCTAssertEqual(spec.items[1].inputText, "title: Rex's field guide; shelf: projects.alpha")
        // A `sheet` that is not an object opens nothing.
        XCTAssertFalse(spec.items[2].opensSheet)
        XCTAssertNil(spec.items[2].inputText)
        XCTAssertEqual(ListIcon.symbol("edit"), "pencil")
    }

    func testSheetIDsAreToldFromTiles() {
        XCTAssertTrue(PluginSheet.isSheet(sheetID))
        for id in [
            "plugin.bujo.collections", "plugin.bujo.collection.0123456789AB", "plugin.bujo.collection.0123",
            "plugin.bujo.collection.0123456789ag", "weather", "plugin..collection.0123456789ab",
            "other.bujo.collection.0123456789ab", "plugin.bujo.collection.0123456789ab.x",
        ] {
            XCTAssertFalse(PluginSheet.isSheet(id), id)
        }
    }

    func testTheCapabilityIsTheOwnersOnly() {
        XCTAssertTrue(Capability.declared.contains(Capability.surfaceSheetV1))
        XCTAssertTrue(PluginSheet.available(supports: ["surface.list.v1", "surface.sheet.v1"]))
        XCTAssertFalse(PluginSheet.available(supports: ["surface.list.v1", "surface.list.v2"]))
        XCTAssertFalse(PluginSheet.available(supports: nil))
    }

    func testFramesAreSentAndRead() throws {
        let open = try JSONSerialization.jsonObject(with: JSONEncoder().encode(SurfaceSheetOpenOut(
            widgetID: "plugin.bujo.collections", nodeID: "folders", itemID: "books", requestID: "q1"))) as? [String: String]
        XCTAssertEqual(open, [
            "type": "surface_sheet_open", "scope": "home", "widget_id": "plugin.bujo.collections",
            "node_id": "folders", "item_id": "books", "request_id": "q1",
        ])
        let close = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(SurfaceSheetCloseOut(sheetID: sheetID))) as? [String: String]
        XCTAssertEqual(close, ["type": "surface_sheet_close", "sheet_id": sheetID])

        guard case .surfaceSheet(let answer) = try WireCodec.decode(Data(#"""
        {"type": "surface_sheet", "request_id": "q1", "ok": true, "sheet_id": "\#(sheetID)",
         "widget": {"id": "\#(sheetID)", "title": "Books", "slot": "home",
                    "root": {"type": "list", "id": "rows", "items": [{"id": "r1", "title": "Rex's field guide"}]}},
         "item_states": [{"widget_id": "\#(sheetID)", "node_id": "rows", "item_id": "r1", "pending": "remove"}]}
        """#.utf8)) else { return XCTFail("not a surface_sheet") }
        XCTAssertTrue(answer.ok)
        XCTAssertEqual(answer.sheetID, sheetID)
        XCTAssertEqual(answer.widget?.title, "Books")
        XCTAssertEqual(answer.itemStates?.first?.pending, "remove")

        guard case .surfaceSheet(let refused) = try WireCodec.decode(Data(
            #"{"type": "surface_sheet", "request_id": "q2", "ok": false, "code": "busy", "message": "x"}"#.utf8))
        else { return XCTFail("not a surface_sheet") }
        XCTAssertFalse(refused.ok)
        XCTAssertNil(refused.widget)
        XCTAssertEqual(PluginSheet.reason(code: refused.code, message: refused.message), "Too many sheets are open. Close one first")
        XCTAssertEqual(PluginSheet.reason(code: "unavailable", message: "The plugin cannot draw that now"), "The plugin cannot draw that now")
        XCTAssertEqual(PluginSheet.reason(code: nil, message: nil), "It could not be opened")
    }

    /// A sheet arrives as a home widget and is never one of the tiles: not
    /// in `widgets` (the tiles, the pages, the copy kept for next launch).
    func testASheetIsKeptApartFromTheTiles() throws {
        var home = SurfaceState()
        home.apply(SurfaceOp(scope: "home", op: "snapshot", rev: 4, widgets: [
            try widget("plugin.bujo.collections", title: "Collections"), try widget(sheetID),
        ]))
        XCTAssertEqual(home.widgets.map(\.id), ["plugin.bujo.collections"])
        XCTAssertEqual(home.sheets.map(\.id), [sheetID])
        XCTAssertEqual(HomeBoard.tiles(widgets: HomeBoard.merged(home: home.widgets, session: []))
            .filter { !$0.builtIn }.map(\.id), ["plugin.bujo.collections"])

        // A redraw of the sheet replaces it, with how its rows stand.
        var state = ListItemState()
        (state.widgetID, state.nodeID, state.itemID, state.pending) = (sheetID, "rows", "r1", "remove")
        XCTAssertEqual(home.apply(SurfaceOp(
            scope: "home", op: "widget.put", rev: 5, widget: try widget(sheetID, row: "Acme atlas"), itemStates: [state])), .applied)
        XCTAssertEqual(home.widgets.count, 1)
        XCTAssertEqual(ListSpec(try XCTUnwrap(SceneNode(home.sheets[0].root))).items.first?.title, "Acme atlas")
        let key = ListRowKey(widgetID: sheetID, nodeID: "rows", itemID: "r1")
        XCTAssertEqual(home.itemStates[key]?.pending, "remove")

        // A row's state reaches a sheet as it does a tile.
        XCTAssertEqual(home.apply(SurfaceOp(
            scope: "home", op: "item.state", rev: 6, widgetID: sheetID, nodeID: "rows", itemID: "r1", state: ListItemState())), .applied)
        XCTAssertNil(home.itemStates[key])

        // Closed by the gateway, or let go of here.
        XCTAssertEqual(home.apply(SurfaceOp(scope: "home", op: "widget.remove", rev: 7, widgetID: sheetID)), .applied)
        XCTAssertTrue(home.sheets.isEmpty)
        home.hold(sheet: try widget(sheetID), itemStates: [state])
        XCTAssertEqual(home.sheets.count, 1)
        XCTAssertEqual(home.rev, 7)
        XCTAssertEqual(home.itemStates[key]?.pending, "remove")
        home.hold(sheet: try widget("plugin.bujo.collections"), itemStates: nil)
        XCTAssertEqual(home.sheets.count, 1)
        home.drop(sheet: sheetID)
        XCTAssertTrue(home.sheets.isEmpty)
        XCTAssertNil(home.itemStates[key])
        XCTAssertEqual(home.widgets.map(\.id), ["plugin.bujo.collections"])

        // A session's surface never holds one.
        var session = SurfaceState()
        session.apply(SurfaceOp(op: "snapshot", rev: 1, widgets: [try widget(sheetID)]))
        XCTAssertTrue(session.sheets.isEmpty)
    }

    func testWhichAnswerASheetWaitsFor() {
        let folder = ListRowKey(widgetID: "plugin.bujo.collections", nodeID: "folders", itemID: "books")
        var sheet = OpenSheet(origin: folder, requestID: "q1", title: "Books")
        XCTAssertEqual(sheet.waiting(for: "q1")?.origin, .row(folder))
        XCTAssertNil(sheet.waiting(for: "q0"))
        sheet.sheetID = sheetID
        // It has arrived: a late or second answer is nobody's.
        XCTAssertNil(sheet.waiting(for: "q1"))
        // Another page asked for from it.
        let page = ListRowKey(widgetID: sheetID, nodeID: "pages", itemID: "p2")
        sheet.next = OpenSheet.Pending(origin: page, requestID: "q2", title: "Books, page 2")
        XCTAssertEqual(sheet.waiting(for: "q2")?.origin, .row(page))
        XCTAssertNil(sheet.waiting(for: "q1"))
        // One that failed waits for nothing.
        var failed = OpenSheet(origin: folder, requestID: "q3", title: "Books")
        failed.failure = "It could not be opened"
        XCTAssertNil(failed.waiting(for: "q3"))
    }

    func testOneUndoForAllOfASheetsLists() {
        var outbox = ListOutbox()
        let now = Date()
        let action = ListAction(id: "remove", label: "Remove")
        _ = outbox.begin(
            opID: "op1", key: ListRowKey(widgetID: sheetID, nodeID: "rows", itemID: "r1"), action: action,
            itemTitle: "Rex's field guide")
        outbox.apply(SurfaceItemResultIn(opID: "op1", ok: true, state: "queued", undoMS: 5000), now: now)
        XCTAssertEqual(outbox.undoable(widgetID: sheetID, now: now)?.opID, "op1")
        XCTAssertNil(outbox.undoable(widgetID: "plugin.bujo.collections", now: now))
        XCTAssertNil(outbox.undoable(widgetID: sheetID, now: now.addingTimeInterval(6)))
    }

    func testBusyIsSaidForARowStillInItsUndoWindow() {
        XCTAssertEqual(
            SurfaceItemResultIn.reason(code: "busy"), "That row is still finishing its last change. Try again in a moment")
    }
}
