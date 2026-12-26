import XCTest
@testable import AegisCore

/// What decides how much of the home screen is built and when it animates.
final class HomeUpkeepTests: XCTestCase {
    private let pages = ["a", "b", "c", "d"]

    func testNeighboursAreThePagesASwipeCanReach() {
        XCTAssertEqual(HomePages.neighbours(of: "b", pages: pages), ["c", "a"])
        XCTAssertEqual(HomePages.neighbours(of: "a", pages: pages), ["b"])
        XCTAssertEqual(HomePages.neighbours(of: "d", pages: pages), ["c"])
        XCTAssertEqual(HomePages.neighbours(of: "gone", pages: pages), [])
        XCTAssertEqual(HomePages.neighbours(of: "a", pages: ["a"]), [])
    }

    func testOnlyATurnPastAPageIsAJump() {
        XCTAssertFalse(HomePages.isJump(from: "a", to: "b", pages: pages))
        XCTAssertFalse(HomePages.isJump(from: "b", to: "b", pages: pages))
        XCTAssertTrue(HomePages.isJump(from: "a", to: "c", pages: pages))
        XCTAssertTrue(HomePages.isJump(from: "d", to: "a", pages: pages))
        XCTAssertFalse(HomePages.isJump(from: nil, to: "c", pages: pages))
        XCTAssertFalse(HomePages.isJump(from: "gone", to: "c", pages: pages))
    }

    func testNewContentIsTheSameArrangementAndAMoveIsNot() {
        func surface(_ widgets: SurfaceWidget...) -> SurfaceState.Arrangement {
            var state = SurfaceState()
            for (index, widget) in widgets.enumerated() {
                state.apply(SurfaceOp(scope: HomeBoard.slot, op: "widget.put", rev: UInt64(index + 1), widget: widget))
            }
            return state.arrangement
        }
        func tile(_ id: String, _ text: String, order: Int = 0, page: String? = nil) -> SurfaceWidget {
            var widget = SurfaceWidget(
                id: id, title: text, slot: HomeBoard.slot,
                root: .object(["type": .string("text"), "text": .string(text)]))
            widget.order = order
            widget.page = page
            widget.updatedAt = text
            return widget
        }
        let before = surface(tile("rain", "dry"), tile("mail", "3", order: 1))
        XCTAssertEqual(before, surface(tile("rain", "wet"), tile("mail", "4", order: 1)))
        XCTAssertNotEqual(before, surface(tile("rain", "dry"), tile("mail", "3", order: -1)))
        XCTAssertNotEqual(before, surface(tile("rain", "dry"), tile("mail", "3", order: 1, page: "p2")))
        XCTAssertNotEqual(before, surface(tile("rain", "dry")))
    }
}
