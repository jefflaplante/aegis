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
                onGateway: true, listsOffered: false, lists: ListOutbox(), itemStates: [:], flapSound: nil, canReset: false)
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
