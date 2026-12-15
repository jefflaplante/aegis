#if os(macOS)
@testable import AegisCore
import AegisDesign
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
            .appendingPathComponent("AegisCoreTests/Fixtures/list_journal.json")
        let node = try XCTUnwrap(SceneNode(try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url))))
        // The second row waits on "tomorrow": its bullet is that action's.
        let states: [String: ListItemState] = ["e2": ListItemState(pending: "tomorrow")]
        let live = SceneListLive(
            states: { _ in states }, undoable: { _ in nil }, notice: { _ in nil }, run: { _, _, _, _ in }, undo: { _ in })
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
        try writeHosted(tracks, size: CGSize(width: 380, height: 240), to: out.appendingPathComponent("journal-slider.png"))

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
