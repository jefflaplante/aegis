#if os(macOS)
@testable import AegisCore
import AegisDesign
@testable import AegisScene
import AppKit
import SwiftUI
import XCTest
@testable import AegisKit

/// The demo's tile sizes and page layouts (`surface.layout.v1`): that the
/// demo holds them as a gateway would send them, and, when
/// AEGIS_SNAPSHOT_DIR names a directory, PNG files of the pages as a wide
/// window and a phone lay them out: a long list that scrolls inside its
/// tile beside a fixed-width one (Desk), a hero page (Journal) and a page
/// of columns (Health).
final class LayoutSnapshotTests: XCTestCase {
    private let now = ISO8601DateFormatter().date(from: "2026-12-16T03:10:00Z")!

    func testTheDemoHasSizesAndLayouts() throws {
        let home = DemoContent.home(now: now)
        let widgets = try XCTUnwrap(home.widgets)
        let reading = try XCTUnwrap(widgets.first { $0.id == "reading" })
        XCTAssertTrue(TileHeight.isMostlyList(reading.root))
        XCTAssertEqual(widgets.first { $0.id == "news" }?.size.fixed, true)
        let pages = try XCTUnwrap(home.pages)
        XCTAssertEqual(pages.first { $0.id == "journal" }?.layout, .master(PageLayout.Master(ratio: 0.55, hero: "plugin.bujo.today")))
        XCTAssertEqual(pages.first { $0.id == "health" }?.layout, .columns([0.4, 0.3, 0.3]))
        XCTAssertNil(pages.first { $0.id == "main" }?.layout)
    }

    @MainActor
    func testRenderLayouts() throws {
        guard let directory = ProcessInfo.processInfo.environment["AEGIS_SNAPSHOT_DIR"], !directory.isEmpty else {
            throw XCTSkip("Set AEGIS_SNAPSHOT_DIR to render layout snapshots.")
        }
        let out = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let home = DemoContent.home(now: now)
        let tiles = HomeBoard.tiles(widgets: home.widgets ?? [])
        let board = HomePages.board(tiles, pages: home.pages)

        func page(_ id: String, width: CGFloat) -> some View {
            let entry = board.first { $0.id == id }
            let shown = (entry?.tiles ?? []).filter { $0.widget != nil }
            let layout = entry?.page.layout
            // As the home screen lays a page out (HomeView).
            return HomePageLayout(
                grid: SpanGridLayout(
                    wanted: nil, minCell: CGFloat(HomeBoard.minTileWidth), cap: 12, spacing: 14,
                    spans: shown.map { Optional($0.span) },
                    maxColumns: layout == nil ? HomeBoard.maxColumns(tileIDs: shown.map(\.id)) : nil,
                    fixed: shown.map(\.size.fixed), maxWidths: shown.map(\.size.maxWidth)),
                tileIDs: shown.map(\.id), columns: shown.map(\.column), pageLayout: layout, sizes: shown.map(\.size)
            ) {
                ForEach(shown) { tile in
                    if let widget = tile.widget {
                        HUDPanel(title: tile.title, detail: widget.detail, padding: 12, fillHeight: true) {
                            CappedTileBody(maxHeight: tile.size.maxHeight, mostlyList: TileHeight.isMostlyList(widget.root)) {
                                if let root = SceneNode(widget.root) {
                                    SceneNodeView(node: root).environment(\.sceneListActions, true)
                                }
                            }
                        }
                        .environment(\.sceneMaxColumns, 2 * tile.span)
                    }
                }
            }
            .padding(16)
            .frame(width: width, alignment: .top)
            .background(Backdrop())
        }
        try writeHosted(page("desk", width: 1180), size: CGSize(width: 1180, height: 900), to: out.appendingPathComponent("layout-desk-wide.png"))
        try writeHosted(page("desk", width: 390), size: CGSize(width: 390, height: 1500), to: out.appendingPathComponent("layout-desk-phone.png"))
        try writeHosted(page("journal", width: 1180), size: CGSize(width: 1180, height: 1600), to: out.appendingPathComponent("layout-journal-master.png"))
        try writeHosted(page("health", width: 1180), size: CGSize(width: 1180, height: 1400), to: out.appendingPathComponent("layout-health-columns.png"))
        try writeHosted(page("health", width: 760), size: CGSize(width: 760, height: 2200), to: out.appendingPathComponent("layout-health-columns-narrow.png"))
        try writeHosted(page("main", width: 1180), size: CGSize(width: 1180, height: 1400), to: out.appendingPathComponent("layout-home-grid.png"))
        // On a phone a held tile is at most 60% of the page in view.
        try writeHosted(
            page("desk", width: 390).environment(\.homeCompactPageHeight, 700), size: CGSize(width: 390, height: 1300),
            to: out.appendingPathComponent("layout-desk-phone-held.png"))
    }

    @MainActor
    private func writeHosted<Content: View>(_ view: Content, size: CGSize, to url: URL) throws {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, .dark))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: url)
    }
}
#endif
