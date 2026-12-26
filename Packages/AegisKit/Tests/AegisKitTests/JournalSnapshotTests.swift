#if os(macOS)
@testable import AegisCore
import AegisDesign
@testable import AegisScene
import AppKit
import SwiftUI
import XCTest
@testable import AegisKit

/// Renders a journal's list (its bullets, marks, a waiting row and the
/// bullet out on its track) to PNG files so the look can be reviewed
/// without a gateway. Skipped unless AEGIS_SNAPSHOT_DIR names a directory.
final class JournalSnapshotTests: XCTestCase {
    @MainActor
    func testRenderJournal() throws {
        guard let directory = ProcessInfo.processInfo.environment["AEGIS_SNAPSHOT_DIR"], !directory.isEmpty else {
            throw XCTSkip("Set AEGIS_SNAPSHOT_DIR to render journal snapshots.")
        }
        let out = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

        // The core tests' fixture, read where it lies in the source tree.
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("AegisShared/Tests/AegisCoreTests/Fixtures/list_journal.json")
        let node = try XCTUnwrap(SceneNode(try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url))))
        // The second row waits on "tomorrow": its bullet is that action's.
        let states: [String: ListItemState] = ["e2": ListItemState(pending: "tomorrow")]
        let live = SceneListLive(
            states: { _ in states }, undoable: { _ in nil }, notice: { _ in nil }, run: { _, _, _, _, _, _ in }, undo: { _ in })
        func tile(width: CGFloat) -> some View {
            HUDPanel(title: "Today", trailing: "Tue 15", padding: 12) {
                ListNodeView(node: node).environment(\.sceneListLive, live)
            }
            .padding(16)
            .frame(width: width)
            .background(Backdrop())
        }
        try writeHosted(tile(width: 420), size: CGSize(width: 420, height: 400), to: out.appendingPathComponent("journal-today.png"))
        try writeHosted(tile(width: 320), size: CGSize(width: 320, height: 420), to: out.appendingPathComponent("journal-today-narrow.png"))

        // The bullet out on its track, at the start, on a stop and between.
        let spec = ListSpec(node)
        let row = try XCTUnwrap(spec.items.first)
        let stops = spec.sliderStops(for: row)
        let slider = ListSlider(track: 300, stops: stops.count)
        let tracks = VStack(alignment: .leading, spacing: 26) {
            ForEach([0.0, 75.0, 190.0, 300.0], id: \.self) { travel in
                ListSliderTrack(slider: slider, travel: CGFloat(travel), stops: stops, rest: row.icon)
            }
        }
        .padding(30)
        .frame(width: 380, alignment: .leading)
        .background(Backdrop())
        try writeHosted(tracks, size: CGSize(width: 380, height: 420), to: out.appendingPathComponent("journal-slider.png"))

        // What a journal action asks before it runs, in the app's own
        // frame: which option, new words, a yes.
        let later = try XCTUnwrap(spec.actions.first { !$0.options.isEmpty })
        let questions: [Decision] = [
            Decision(
                id: "later", label: later.label, title: row.title, confirmTitle: later.label,
                choices: later.options.enumerated().map { Decision.Choice(id: $0.offset, label: $0.element.label) {} },
                choiceTint: Theme.mark(later.tone), confirm: { _ in }, cancel: {}),
            Decision(
                id: "rewrite", label: "Rewrite", title: "clear the left shelf of the shed", confirmTitle: "Rewrite",
                field: Decision.Field(label: "New words", text: "clear the left shelf of the shed"),
                confirm: { _ in }, cancel: {}),
            Decision(
                id: "close", label: "Close the day",
                title: "Close the day with 2 tasks still open? They stay on today's page.",
                confirmTitle: "Close the day", confirm: { _ in }, cancel: {}),
        ]
        let prompts = VStack(spacing: 20) {
            ForEach(questions) { DecisionCard(decision: $0) }
        }
        .padding(24)
        .frame(width: 390)
        .background(Backdrop())
        try writeHosted(prompts, size: CGSize(width: 390, height: 760), to: out.appendingPathComponent("journal-prompts.png"))

        // Every glyph, large, on the panel's ground.
        let glyphs = HStack(spacing: 14) {
            ForEach(ListGlyph.all.keys.sorted(), id: \.self) { name in
                ListGlyphView(name: name, size: 36)
            }
        }
        .padding(20)
        .background(Backdrop())
        try writeHosted(glyphs, size: CGSize(width: 560, height: 80), to: out.appendingPathComponent("journal-glyphs.png"))
    }

    /// The demo's Journal page: the plugin's eight tiles in ritual order,
    /// every scene readable, every list icon one this build draws.
    func testTheDemoJournalPageIsTheEightTilesInRitualOrder() throws {
        let widgets = try JSONDecoder().decode([SurfaceWidget].self, from: Data("[\(DemoJournal.widgets)]".utf8))
        XCTAssertEqual(
            widgets.map(\.id),
            ["ritual", "today", "month", "future", "migration", "trackers", "collections", "stale"]
                .map { "plugin.bujo.\($0)" })
        XCTAssertEqual(HomeBoard.maxColumns(tileIDs: widgets.map(\.id)), 2)
        var lists = 0, squares = 0, composes = 0
        func walk(_ node: SceneNode) {
            if node.type == ListSpec.nodeType {
                lists += 1
                let spec = ListSpec(node)
                if spec.compose != nil { composes += 1 }
                for item in spec.items {
                    XCTAssertTrue(
                        ListGlyph.named(item.icon) != nil || ListIcon.symbol(item.icon) != nil,
                        "\(item.id): \(item.icon ?? "no icon")")
                }
            }
            if node.type == "action", node.string("style") == "square" {
                squares += 1
                XCTAssertTrue(PluginButtons.isPlugin(node))
            }
            for child in node.children { walk(child) }
        }
        for widget in widgets {
            XCTAssertEqual(widget.page, DemoJournal.page.id)
            walk(try XCTUnwrap(SceneNode(widget.root), widget.id))
        }
        XCTAssertGreaterThanOrEqual(lists, 6)
        XCTAssertGreaterThanOrEqual(composes, 1)
        XCTAssertEqual(squares, 30, "two trackers of fifteen days")
    }

    /// The demo's Journal page as a wide window and a phone show it.
    @MainActor
    func testRenderJournalPage() throws {
        guard let directory = ProcessInfo.processInfo.environment["AEGIS_SNAPSHOT_DIR"], !directory.isEmpty else {
            throw XCTSkip("Set AEGIS_SNAPSHOT_DIR to render journal snapshots.")
        }
        let out = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let widgets = try JSONDecoder().decode([SurfaceWidget].self, from: Data("[\(DemoJournal.widgets)]".utf8))
        func page(width: CGFloat, only: [String]? = nil) -> some View {
            let shown = widgets.filter { only == nil || only!.contains($0.id) }
            return SpanGridLayout(
                wanted: nil, minCell: CGFloat(HomeBoard.minTileWidth), cap: 12, spacing: 14,
                spans: shown.map { _ in 1 }, maxColumns: HomeBoard.maxColumns(tileIDs: widgets.map(\.id))
            ) {
                ForEach(shown, id: \.id) { widget in
                    HUDPanel(title: widget.title ?? "", padding: 12) {
                        if let root = SceneNode(widget.root) {
                            SceneNodeView(node: root).environment(\.sceneListActions, true)
                        }
                    }
                }
            }
            .padding(16)
            .frame(width: width, alignment: .top)
            .background(Backdrop())
        }
        try writeHosted(page(width: 1100), size: CGSize(width: 1100, height: 1900), to: out.appendingPathComponent("journal-page-wide.png"))
        try writeHosted(
            page(width: 390, only: ["plugin.bujo.ritual", "plugin.bujo.today"]), size: CGSize(width: 390, height: 1100),
            to: out.appendingPathComponent("journal-page-phone.png"))
        try writeHosted(
            page(width: 390, only: ["plugin.bujo.trackers", "plugin.bujo.collections", "plugin.bujo.stale"]),
            size: CGSize(width: 390, height: 900), to: out.appendingPathComponent("journal-page-phone-2.png"))
    }

    @MainActor
    private func writeHosted<Content: View>(_ view: Content, size: CGSize, to url: URL) throws {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, .dark))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: url)
    }
}
#endif
