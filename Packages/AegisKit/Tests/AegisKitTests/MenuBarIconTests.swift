#if os(macOS)
import AegisCore
import XCTest
@testable import AegisKit

final class MenuBarIconTests: XCTestCase {
    func testTheMostPressingThingShows() {
        let attention = MenuBarIcon.showing(attention: 2, waiting: .question, busy: true, online: true)
        XCTAssertEqual(attention.symbol, "bell.badge.fill")
        XCTAssertEqual(attention.label, "Aegis, 2 to look at")
        XCTAssertEqual(
            MenuBarIcon.showing(attention: 0, waiting: .question, busy: true, online: true).symbol, "questionmark.bubble.fill")
        XCTAssertEqual(MenuBarIcon.showing(attention: 0, waiting: nil, busy: true, online: true).symbol, "ellipsis.circle.fill")
        XCTAssertEqual(MenuBarIcon.showing(attention: 0, waiting: nil, busy: false, online: true).symbol, "shield.lefthalf.filled")
        XCTAssertEqual(MenuBarIcon.showing(attention: 0, waiting: nil, busy: false, online: false).symbol, "shield.slash")
    }

    /// The icon is set again only when it differs from the one shown.
    func testTheSameStateIsTheSameIcon() {
        let before = MenuBarIcon.showing(attention: 0, waiting: nil, busy: true, online: true)
        XCTAssertEqual(before, MenuBarIcon.showing(attention: 0, waiting: nil, busy: true, online: true))
        XCTAssertNotEqual(before, MenuBarIcon.showing(attention: 0, waiting: nil, busy: false, online: true))
        // The count is read out, so another count is another icon.
        XCTAssertNotEqual(
            MenuBarIcon.showing(attention: 1, waiting: nil, busy: false, online: true),
            MenuBarIcon.showing(attention: 2, waiting: nil, busy: false, online: true))
    }
}
#endif
