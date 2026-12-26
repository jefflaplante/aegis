import XCTest
@testable import AegisCore

final class HomeColumnsTests: XCTestCase {
    private let music = ["plugin.acme.now", "plugin.acme.rooms", "plugin.acme.next", "plugin.acme.recent", "plugin.acme.foryou"]
    private let hints: [Int?] = [1, 2, 3, 1, 3]

    func testAWidePageOfOnePluginStacksItsTilesInColumns() {
        XCTAssertEqual(
            HomeBoard.columnStacks(tileIDs: music, columns: hints, width: 1180), [[0, 3], [1], [2, 4]])
        // Exactly wide enough for three columns of the narrowest tile.
        XCTAssertNotNil(HomeBoard.columnStacks(tileIDs: music, columns: hints, width: 3 * 320 + 2 * 14))
        // Room for two only: the third column goes under the stack with
        // the fewest tiles, the leading one when they tie.
        XCTAssertEqual(
            HomeBoard.columnStacks(tileIDs: music, columns: hints, width: 3 * 320 + 2 * 14 - 1), [[0, 3], [1, 2, 4]])
        XCTAssertEqual(
            HomeBoard.columnStacks(tileIDs: music, columns: hints, width: 1180, textScale: 1.5), [[0, 3], [1, 2, 4]])
        XCTAssertEqual(
            HomeBoard.columnStacks(tileIDs: music, columns: [1, 2, 3, 3, 1], width: 700), [[0, 4], [1, 2, 3]])
        // A column nobody named leaves no gap.
        XCTAssertEqual(
            HomeBoard.columnStacks(tileIDs: Array(music.prefix(2)), columns: [1, 3], width: 1180), [[0], [1]])
    }

    func testAnythingElseIsLaidOutInRows() {
        // Too narrow for two columns: a phone, a narrow window, or large
        // text.
        XCTAssertNil(HomeBoard.columnStacks(tileIDs: music, columns: hints, width: 390))
        XCTAssertNil(HomeBoard.columnStacks(tileIDs: music, columns: hints, width: 2 * 320 + 14 - 1))
        XCTAssertNil(HomeBoard.columnStacks(tileIDs: music, columns: hints, width: 900, textScale: 1.5))
        // A tile without a column, or with one out of range.
        XCTAssertNil(HomeBoard.columnStacks(tileIDs: music, columns: [1, 2, 3, nil, 3], width: 1180))
        XCTAssertNil(HomeBoard.columnStacks(tileIDs: music, columns: [1, 2, 3, 0, 3], width: 1180))
        XCTAssertNil(HomeBoard.columnStacks(tileIDs: music, columns: [1, 2, 3, 5, 3], width: 4000))
        // One column for every tile.
        XCTAssertNil(HomeBoard.columnStacks(tileIDs: music, columns: [2, 2, 2, 2, 2], width: 1180))
        // Another tile on the page, or a page that is one tile.
        XCTAssertNil(HomeBoard.columnStacks(tileIDs: music + ["weather"], columns: hints + [1], width: 1180))
        XCTAssertNil(HomeBoard.columnStacks(tileIDs: ["plugin.acme.now"], columns: [1], width: 1180))
        XCTAssertNil(HomeBoard.columnStacks(tileIDs: music, columns: [1, 2], width: 1180))
    }
}
