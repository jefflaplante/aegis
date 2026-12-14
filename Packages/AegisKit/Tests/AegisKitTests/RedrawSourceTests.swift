import AegisCore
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
