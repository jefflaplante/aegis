import XCTest
@testable import AegisCore

final class HomeCacheSnapshotTests: XCTestCase {
    private func tile(_ id: String, page: String? = nil) -> SurfaceWidget {
        SurfaceWidget(id: id, title: "Tile \(id)", slot: "home", page: page, root: .object(["type": .string("divider")]))
    }

    private let pages = [HomePage(id: "main", name: "Main"), HomePage(id: "energy", name: "Energy")]

    func testASnapshotComesBackAsItWasWritten() throws {
        let snapshot = HomeCacheSnapshot(widgets: [tile("a", page: "main"), tile("b", page: "energy")], pages: pages)
        let data = try XCTUnwrap(snapshot.encoded())
        XCTAssertEqual(HomeCacheSnapshot.decode(data), snapshot)
        let plain = HomeCacheSnapshot(widgets: [tile("a")], pages: nil)
        XCTAssertEqual(HomeCacheSnapshot.decode(try XCTUnwrap(plain.encoded())), plain, "a gateway without pages")
        XCTAssertNil(HomeCacheSnapshot.decode(Data("not json".utf8)))
    }

    func testTheOldDefaultsValuesAreRead() throws {
        // What earlier versions kept: the tiles and the pages, each a
        // JSON array under its own key.
        let widgets = try JSONEncoder().encode([tile("a", page: "main"), tile("b")])
        let pageData = try JSONEncoder().encode(pages)
        let both = HomeCacheSnapshot.legacy(widgets: widgets, pages: pageData)
        XCTAssertEqual(both?.widgets.map(\.id), ["a", "b"])
        XCTAssertEqual(both?.pages, pages)
        let tilesOnly = HomeCacheSnapshot.legacy(widgets: widgets, pages: nil)
        XCTAssertEqual(tilesOnly?.widgets.count, 2)
        XCTAssertNil(tilesOnly?.pages)
        XCTAssertNil(HomeCacheSnapshot.legacy(widgets: nil, pages: pageData), "pages alone are no home screen")
        XCTAssertNil(HomeCacheSnapshot.legacy(widgets: Data("garbage".utf8), pages: nil))
    }

    func testASnapshotShowsAsTheHomeScreenItWas() throws {
        let snapshot = HomeCacheSnapshot(widgets: [tile("a", page: "main"), tile("b", page: "energy")], pages: pages)
        var home = SurfaceState()
        home.apply(try XCTUnwrap(snapshot.op))
        XCTAssertEqual(home.widgets.map(\.id).sorted(), ["a", "b"])
        XCTAssertEqual(home.pages, pages)
        // No tiles: nothing to show. No pages: none are invented.
        XCTAssertNil(HomeCacheSnapshot(widgets: [], pages: pages).op)
        XCTAssertNil(HomeCacheSnapshot(widgets: [tile("a")], pages: []).op?.pages)
    }

    func testOnlyAnIdentityBecomesAFileName() {
        XCTAssertTrue(IdentityScope.isFileName("0123456789abcdef"))
        XCTAssertTrue(IdentityScope.isFileName(IdentityScope.none))
        for bad in ["", "..", "a/b", "a.b", "a b", "~", String(repeating: "a", count: 65)] {
            XCTAssertFalse(IdentityScope.isFileName(bad), bad)
        }
    }

    func testTheWriteWaitsForAPauseButNotForEver() {
        let first = Date(timeIntervalSince1970: 1_000)
        XCTAssertEqual(HomeCacheTiming.wait(firstChange: first, now: first), 1, "a second after the last op")
        XCTAssertEqual(HomeCacheTiming.wait(firstChange: first, now: first.addingTimeInterval(5)), 1)
        XCTAssertEqual(HomeCacheTiming.wait(firstChange: first, now: first.addingTimeInterval(9.5)), 0.5, accuracy: 0.001)
        XCTAssertEqual(HomeCacheTiming.wait(firstChange: first, now: first.addingTimeInterval(30)), 0, "ops that never pause")
    }
}
