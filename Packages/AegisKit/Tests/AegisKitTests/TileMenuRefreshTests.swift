import AegisCore
import XCTest
@testable import AegisKit

/// Refresh in a tile's own menu. All names are invented.
@MainActor
final class TileMenuRefreshTests: XCTestCase {
    func testOnlyAPluginsTileHasItAndOnlyWhenTheGatewayCanBeAsked() {
        let model = AppModel()
        model.gatewaySupports = [Capability.surfaceRefreshV1]
        XCTAssertFalse(model.canRefreshTile("plugin.acme.today"), "not connected")
        model.connection = .online
        XCTAssertTrue(model.canRefreshTile("plugin.acme.today"))
        XCTAssertFalse(model.canRefreshTile("rain-card"))
        XCTAssertFalse(model.canRefreshTile("system"))
        model.gatewaySupports = []
        XCTAssertFalse(model.canRefreshTile("plugin.acme.today"), "an older gateway")
    }

    /// With no gateway to send to, it says so instead of nothing.
    func testWithoutAConnectionItSaysWhy() {
        let model = AppModel()
        model.refreshTile("plugin.acme.today", title: "Today")
        XCTAssertNil(model.tileRefresh.waiting)
        XCTAssertEqual(model.tileRefresh.outcome?.failed, true)
        model.tileRefresh = TileRefresh()
        model.refreshTile("rain-card", title: "Rain")
        XCTAssertNil(model.tileRefresh.outcome)
    }
}
