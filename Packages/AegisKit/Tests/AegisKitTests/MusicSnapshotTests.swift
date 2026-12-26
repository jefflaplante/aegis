#if os(macOS)
@testable import AegisCore
import AegisDesign
@testable import AegisScene
import AppKit
import SwiftUI
import XCTest
@testable import AegisKit

/// The demo's Music page and Home's Now playing tile: that the scenes are
/// what a music plugin sends (`surface.media.v1`), and, when
/// AEGIS_SNAPSHOT_DIR names a directory, PNG files of them as a phone and
/// a wide window show them.
final class MusicSnapshotTests: XCTestCase {
    private let now = ISO8601DateFormatter().date(from: "2026-12-16T03:10:00Z")!

    private func walk(_ node: SceneNode, _ visit: (SceneNode) -> Void) {
        visit(node)
        for child in node.children { walk(child, visit) }
    }

    /// Six tiles of one plugin on the Music page, and the compact one on
    /// Home. Each names its column: a wide pane stacks them in three (now
    /// playing over recently played, the rooms, what is next over For
    /// you), a narrower one folds them into two, a phone shows one column.
    func testTheDemoMusicPageIsThePluginsSixTilesAndHomeHasTheCompactOne() throws {
        let widgets = DemoMusic.widgets(now: now)
        XCTAssertEqual(
            widgets.map(\.id),
            ["now", "music", "find", "rooms", "next", "foryou", "recent", "limits", "now_compact"].map { "plugin.spot.\($0)" })
        let page = widgets.filter { $0.page == DemoMusic.page.id }
        XCTAssertEqual(page.count, 8)
        XCTAssertEqual(HomeBoard.maxColumns(tileIDs: page.map(\.id)), 2)
        XCTAssertEqual(page.map(\.column), [1, 2, 3, 2, 3, 3, 1, 2])
        XCTAssertEqual(
            HomeBoard.columnStacks(tileIDs: page.map(\.id), columns: page.map(\.column), width: 1148),
            [[0, 6], [1, 3, 7], [2, 4, 5]])
        XCTAssertEqual(
            HomeBoard.columnStacks(tileIDs: page.map(\.id), columns: page.map(\.column), width: 800),
            [[0, 6, 2, 4, 5], [1, 3, 7]])
        XCTAssertNil(HomeBoard.columnStacks(tileIDs: page.map(\.id), columns: page.map(\.column), width: 358))
        XCTAssertEqual(page.map(\.detail), [
            "2 rooms", "On Kitchen + Living Room", "“hollow pines”", "6 speakers", "Kitchen group", "Made 6:00 AM",
            "From spot's history", nil,
        ])
        XCTAssertEqual(widgets.last?.page, "main")
        XCTAssertTrue(DemoContent.homePages.contains(DemoMusic.page))
        let home = DemoContent.home(now: now)
        XCTAssertEqual(home.widgets?.filter { $0.id.hasPrefix("plugin.spot.") }.count, 9)
    }

    /// Every slider, playhead, round button and picture of the demo is one
    /// this build reads, as a gateway would send it.
    func testTheDemoScenesAreTheContracts() throws {
        var sliders: [String: Double] = [:]
        var playheads = 0, round = 0, filled = 0, sheetButtons = 0, pictures = 0, thumbnails = 0, bare = 0
        var chips = 0, speakers = 0, covers = 0, searchFields = 0
        for widget in DemoMusic.widgets(now: now) {
            var ids = Set<String>()
            walk(try XCTUnwrap(SceneNode(widget.root), widget.id)) { node in
                switch node.type {
                case SliderSpec.nodeType:
                    guard let spec = SliderSpec(node) else { return XCTFail("\(widget.id): unreadable slider") }
                    XCTAssertTrue(spec.sends, spec.id)
                    XCTAssertTrue(ids.insert(spec.id).inserted, "\(spec.id) twice in \(widget.id)")
                    XCTAssertNotNil(spec.label, spec.id)
                    // Exactly the whole template, as the gateway requires.
                    let args = node.raw["plugin"]?.objectValue?["args"]?.objectValue ?? [:]
                    XCTAssertTrue(args.values.contains(.string("{{input.value}}")), spec.id)
                    sliders[spec.id] = spec.value
                case "progress":
                    let head = try? XCTUnwrap(Playhead(node), widget.id)
                    XCTAssertEqual(head?.elapsed(at: now), "1:48")
                    XCTAssertEqual(head?.remaining(at: now), "\u{2212}2:07")
                    XCTAssertEqual(head?.playing, true)
                    XCTAssertEqual(node.number("value") ?? 0, 108.0 / 235.0, accuracy: 0.001)
                    playheads += 1
                case "action":
                    XCTAssertNotNil(node.string("label"))
                    if SheetButton.opensSheet(node) {
                        // Move music, Group, More and Plays on open sheets,
                        // and do only that.
                        XCTAssertFalse(PluginButtons.isPlugin(node), node.string("action_id") ?? "")
                        if node.string("action_id") != "more" { XCTAssertNotNil(MediaAction.symbol(node)) }
                        sheetButtons += 1
                        return
                    }
                    if let picture = CoverButton.picture(node) {
                        // A cover of Your music: a picture that plays.
                        XCTAssertNotNil(DemoContent.media(picture.media), picture.media)
                        XCTAssertNotNil(picture.alt)
                        covers += 1
                    }
                    XCTAssertTrue(PluginButtons.isPlugin(node), node.string("action_id") ?? "")
                    if node.string("style") == "round" {
                        XCTAssertTrue(MediaAction.isRound(node), node.string("icon") ?? "no icon")
                        round += 1
                        if MediaAction.isOn(node) { filled += 1 }
                    }
                case "text":
                    if ChipText.isChip(node) { chips += 1 }
                case "icon":
                    XCTAssertNotNil(RichIcon.symbol(node.string("name")), node.string("name") ?? "")
                    speakers += 1
                case "list":
                    if widget.id == "plugin.spot.find" {
                        let spec = ListSpec(node)
                        if node.raw["compose"] != nil { searchFields += 1 }
                        for item in spec.items { XCTAssertNotNil(item.image, item.id) }
                    }
                    // The queue's covers; one track has none.
                    for item in ListSpec(node).items where widget.id == "plugin.spot.next" {
                        if let thumb = item.image {
                            XCTAssertNotNil(DemoContent.media(thumb.media), thumb.media)
                            thumbnails += 1
                        } else {
                            bare += 1
                        }
                    }
                case "image":
                    let media = node.string("media") ?? ""
                    XCTAssertTrue(MediaID.isValid(media), media)
                    let bytes = DemoContent.media(media)
                    XCTAssertEqual(bytes?.mediaType, "image/png")
                    XCTAssertEqual(bytes.flatMap { ImageKind.sniff($0.data) }?.isRaster, true, media)
                    pictures += 1
                default: break
                }
            }
        }
        XCTAssertEqual(sliders, [
            "vol-group": 31, "vol-kitchen": 34, "vol-living-room": 28, "vol-den": 22, "vol-office": 20,
            "vol-patio": 15, "vol-bedroom": 12,
        ])
        XCTAssertEqual(playheads, 2, "Now playing and its compact tile")
        XCTAssertEqual(round, 8, "five and mute on Now playing, two on the compact tile")
        XCTAssertEqual(filled, 2, "the pause button of each")
        XCTAssertEqual(sheetButtons, 4, "Move music, Group, More and Plays on")
        XCTAssertEqual(covers, 6, "the six of Your music")
        XCTAssertEqual(searchFields, 1, "the field of Find music")
        XCTAssertEqual(pictures, 6)
        XCTAssertEqual(thumbnails, 3)
        XCTAssertEqual(bare, 1, "a track without a cover")
        XCTAssertEqual(chips, 2, "the rooms under the track")
        XCTAssertEqual(speakers, 6, "one beside each room")
    }

    /// The demo's track starts again from the top, in both tiles.
    func testTheDemoTrackRestarts() throws {
        let again = DemoMusic.playing(now: now, positionMs: 0)
        XCTAssertEqual(again.map(\.id), [DemoMusic.nowID, DemoMusic.compactID])
        for widget in again {
            var seen = false
            walk(try XCTUnwrap(SceneNode(widget.root))) { node in
                guard let head = Playhead(node) else { return }
                XCTAssertEqual(head.elapsed(at: now), "0:00")
                XCTAssertEqual(head.elapsed(at: now.addingTimeInterval(61)), "1:01")
                seen = true
            }
            XCTAssertTrue(seen, widget.id)
        }
    }

    /// The Music page as a phone and a wide window show it, and Home's
    /// compact tile.
    @MainActor
    func testRenderMusicPage() throws {
        guard let directory = ProcessInfo.processInfo.environment["AEGIS_SNAPSHOT_DIR"], !directory.isEmpty else {
            throw XCTSkip("Set AEGIS_SNAPSHOT_DIR to render music snapshots.")
        }
        let out = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        // The track where it was when the scene was made: the pictures
        // are the same on every run.
        let widgets = DemoMusic.widgets(now: Date())
        let owner = NSObject()
        let covers = MediaFetch(owner: owner) { id in
            guard let media = DemoContent.media(id) else { throw MediaAPIError.notConnected }
            return media
        }
        func page(width: CGFloat, only: [String]) -> some View {
            let shown = only.compactMap { id in widgets.first { $0.id == "plugin.spot.\(id)" } }
            // As the home screen lays a page out (HomeView).
            return HomePageLayout(
                grid: SpanGridLayout(
                    wanted: nil, minCell: CGFloat(HomeBoard.minTileWidth), cap: 12, spacing: 14,
                    spans: shown.map { _ in 1 }, maxColumns: 2),
                tileIDs: shown.map(\.id), columns: shown.map(\.column)
            ) {
                ForEach(shown, id: \.id) { widget in
                    HUDPanel(title: widget.title ?? "", detail: widget.detail, padding: 12) {
                        if let root = SceneNode(widget.root) {
                            SceneNodeView(node: root)
                                .environment(\.sceneListActions, true)
                                .environment(\.mediaFetch, covers)
                        }
                    }
                }
            }
            .padding(16)
            .frame(width: width, alignment: .top)
            .background(Backdrop())
        }
        let all = ["now", "music", "find", "rooms", "next", "foryou", "recent", "limits"]
        try writeHosted(page(width: 1180, only: all), size: CGSize(width: 1180, height: 1400), to: out.appendingPathComponent("music-page-wide.png"))
        try writeHosted(page(width: 800, only: all), size: CGSize(width: 800, height: 2400), to: out.appendingPathComponent("music-page-two-columns.png"))
        try writeHosted(page(width: 390, only: ["music"]), size: CGSize(width: 390, height: 520), to: out.appendingPathComponent("music-page-phone-covers.png"))
        try writeHosted(page(width: 390, only: ["find"]), size: CGSize(width: 390, height: 760), to: out.appendingPathComponent("music-page-phone-find.png"))
        try writeHosted(page(width: 390, only: ["now", "rooms"]), size: CGSize(width: 390, height: 1000), to: out.appendingPathComponent("music-page-phone.png"))
        try writeHosted(page(width: 390, only: ["next", "foryou"]), size: CGSize(width: 390, height: 900), to: out.appendingPathComponent("music-page-phone-2.png"))
        try writeHosted(page(width: 390, only: ["recent", "limits"]), size: CGSize(width: 390, height: 700), to: out.appendingPathComponent("music-page-phone-3.png"))
        try writeHosted(page(width: 390, only: ["now_compact"]), size: CGSize(width: 390, height: 200), to: out.appendingPathComponent("music-home-compact.png"))
    }

    @MainActor
    private func writeHosted<Content: View>(_ view: Content, size: CGSize, to url: URL) throws {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, .dark))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        // Long enough for the covers to be decoded.
        RunLoop.main.run(until: Date().addingTimeInterval(1.0))
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: url)
    }
}
#endif
