#if os(macOS)
import AegisCore
import AppKit
import XCTest
@testable import AegisKit

/// Placing tiles by hand in the demo, which does what a gateway with
/// `surface.layout.v1` does: a drag orders the page and marks its tiles as
/// placed by hand, a reset puts them back, and this device's own order is
/// left alone.
@MainActor
final class HomePlacementDemoTests: XCTestCase {
    private var suite = ""

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func makeModel() throws -> AppModel {
        _ = NSApplication.shared
        suite = "aegis.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        var settings = AppSettings()
        settings.voice.output = .off
        let store = SettingsStore(defaults: defaults)
        store.save(settings)
        let model = AppModel(store: store, token: nil)
        model.loadDemo()
        return model
    }

    private func ids(_ model: AppModel, page: String) -> [String] {
        model.homeBoard.first { $0.id == page }?.tiles.map(\.id) ?? []
    }

    func testADragIsKeptAsTheUsersAndResetGivesItBack() throws {
        let model = try makeModel()
        XCTAssertTrue(model.homePlacedByGateway)
        XCTAssertTrue(model.canResetHomeLayout)
        let before = ids(model, page: "desk")
        XCTAssertEqual(before, ["markets", "reading", "news"])
        XCTAssertTrue(model.homePagesPlacedByHand.isEmpty)

        model.moveHomeTile("news", onto: "markets")
        XCTAssertEqual(ids(model, page: "desk"), ["news", "markets", "reading"])
        // Kept on the tiles, not in this device's own order.
        XCTAssertTrue(model.homeOrder.isEmpty)
        let placed = model.homeBoard.first { $0.id == "desk" }?.tiles ?? []
        XCTAssertTrue(placed.allSatisfy { $0.overridden == ["order"] })
        XCTAssertEqual(model.homePagesPlacedByHand, ["desk"])

        // One tile back: it goes where the demo had it.
        model.resetHomeTile("reading")
        XCTAssertEqual(model.homeBoard.first { $0.id == "desk" }?.tiles.first { $0.id == "reading" }?.overridden, [])
        // The whole page.
        model.resetHomePage("desk")
        XCTAssertEqual(ids(model, page: "desk"), before)
        XCTAssertTrue(model.homePagesPlacedByHand.isEmpty)
    }

    func testAMoveToAnotherPageIsPlacedByHandAndResetBringsItBack() throws {
        let model = try makeModel()
        model.moveHomeTile("news", toPage: "house")
        XCTAssertTrue(ids(model, page: "house").contains("news"))
        XCTAssertEqual(model.homePagesPlacedByHand, ["house"])
        model.resetHomePage("house")
        XCTAssertFalse(ids(model, page: "house").contains("news"))
        XCTAssertTrue(ids(model, page: "desk").contains("news"))
    }

    func testOnAPageInColumnsADropChangesTheColumn() throws {
        let model = try makeModel()
        let health = try XCTUnwrap(model.homeBoard.first { $0.id == "health" })
        // Six tiles in three columns: today, sleep, heart, then again.
        XCTAssertEqual(health.tiles.map(\.id).first, "health-today")
        model.moveHomeTile("health-today", onto: "health-heart")
        let moved = try XCTUnwrap(model.homeBoard.first { $0.id == "health" }?.tiles.first { $0.id == "health-today" })
        XCTAssertEqual(moved.column, 3)
        XCTAssertEqual(Set(moved.overridden), ["column", "order"])
    }
}
#endif
