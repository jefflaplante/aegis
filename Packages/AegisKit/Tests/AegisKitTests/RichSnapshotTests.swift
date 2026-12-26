#if os(macOS)
@testable import AegisCore
import AegisDesign
@testable import AegisScene
import AppKit
import SwiftUI
import XCTest
@testable import AegisKit

/// What `surface.rich.v1` adds, on one tile: that the scene is one this
/// build reads, and, when AEGIS_SNAPSHOT_DIR names a directory, PNG files
/// of it as a phone and a wide window show it.
final class RichSnapshotTests: XCTestCase {
    /// A plugin's tile as a gateway would send it to a client that
    /// declared `surface.rich.v1`. Invented content.
    static let tile = #"""
    {"id": "plugin.demo.rich", "title": "Kitchen", "detail": "2 rooms", "root":
     {"type": "stack", "gap": 12, "children": [
      {"type": "stack", "axis": "h", "gap": 8, "children": [
        {"type": "icon", "name": "speaker", "size": "s", "tone": "accent"},
        {"type": "text", "value": "Kitchen", "style": "chip", "tone": "accent"},
        {"type": "text", "value": "Den", "style": "chip"},
        {"type": "text", "value": "Live", "style": "chip", "tone": "ok"}]},
      {"type": "stack", "axis": "h", "children": [
        {"type": "action", "action_id": "move", "label": "Move music…", "icon": "move", "tone": "accent",
         "sheet": {"view": "rooms_sheet", "args": {"mode": "move"}}},
        {"type": "action", "action_id": "group", "label": "Group…", "icon": "group",
         "sheet": {"view": "rooms_sheet", "args": {"mode": "group"}}}]},
      {"type": "list", "id": "meals", "max_rows": 6, "items": [
        {"id": "m1", "title": "Oats and berries", "subtitle": "Breakfast", "lead": "7:30",
         "value": "420 kcal", "value_detail": "18 g P"},
        {"id": "m2", "title": "Lentil soup", "subtitle": "Lunch", "lead": "12:15",
         "value": "510 kcal", "value_detail": "24 g P", "meta": "logged"},
        {"id": "m3", "title": "Paper Lanterns", "subtitle": "The Tin Kites", "lead": "3:05",
         "image": {"url": "https://covers.example.com/a.jpg", "alt": "Cover"},
         "value": "3:42", "value_detail": "11 plays"},
        {"id": "m4", "title": "Tin Roof Weather", "subtitle": "The Tin Kites",
         "image": {"url": "https://covers.example.com/b.jpg", "alt": "Cover",
                   "media": "d00000000000000000000000000000a1", "media_type": "image/png", "w": 240, "h": 240},
         "value": "4:10"},
        {"id": "m5", "title": "A row as it always was", "subtitle": "No lead, picture or value", "meta": "9:41"}]},
      {"type": "progress", "label": "Protein", "value": 0.62, "tone": "ok"},
      {"type": "progress", "label": "Carbs", "value": 0.88, "tone": "warn"},
      {"type": "progress", "label": "Paper Lanterns", "value": 0.46, "tone": "info",
       "playhead": {"position_ms": 108000, "duration_ms": 235000, "playing": false, "as_of": "2026-12-16T03:10:00Z"}},
      {"type": "stack", "axis": "h", "gap": 14, "children": [
        {"type": "gauge", "style": "ring", "value": 1140, "min": 0, "max": 2000, "tone": "ok",
         "label": "Today", "center": {"value": "860", "label": "kcal left"}},
        {"type": "chart", "kind": "bar", "highlight": 6, "axis": false, "legend": false, "grow": 2, "series": [
          {"name": "kcal", "tone": "accent", "values": [1800, 2100, 1950, 2240, 1700, 2050, 1140]},
          {"name": "goal", "kind": "dots", "tone": "warn", "values": [2000, 2000, 2000, 2000, 2000, 2000, 2000]}]}]}]}}
    """#

    /// A day of food and training: every food and training symbol, on an
    /// `icon` node, a metric, a kv pair and a list row, each in a tone.
    static let day = #"""
    {"id": "plugin.demo.day", "title": "Today", "detail": "Wed", "root":
     {"type": "stack", "gap": 12, "children": [
      {"type": "grid", "columns": 7, "gap": 8, "children": [
        {"type": "icon", "name": "flame", "tone": "warn", "label": "flame"},
        {"type": "icon", "name": "fork", "tone": "accent", "label": "fork"},
        {"type": "icon", "name": "drop", "tone": "info", "label": "drop"},
        {"type": "icon", "name": "cup", "label": "cup"},
        {"type": "icon", "name": "pill", "tone": "crit", "label": "pill"},
        {"type": "icon", "name": "scale", "tone": "muted", "label": "scale"},
        {"type": "icon", "name": "target", "tone": "ok", "label": "target"},
        {"type": "icon", "name": "calendar", "label": "calendar"},
        {"type": "icon", "name": "dumbbell", "tone": "accent", "label": "dumbbell"},
        {"type": "icon", "name": "trophy", "tone": "warn", "label": "trophy"},
        {"type": "icon", "name": "timer", "tone": "info", "label": "timer"},
        {"type": "icon", "name": "chart-up", "tone": "ok", "label": "chart-up"},
        {"type": "icon", "name": "bolt", "tone": "warn", "label": "bolt"},
        {"type": "icon", "name": "leaf", "tone": "ok", "label": "leaf"}]},
      {"type": "stack", "axis": "h", "gap": 14, "children": [
        {"type": "metric", "label": "Energy", "value": "1,240", "unit": "kcal", "icon": "flame", "tone": "warn"},
        {"type": "metric", "label": "Session", "value": "48", "unit": "min", "icon": "dumbbell"},
        {"type": "metric", "label": "Outside", "value": "9°", "icon": "rain"}]},
      {"type": "grid", "columns": 2, "gap": 8, "children": [
        {"type": "metric", "size": "s", "label": "Protein", "value": "92 g", "icon": "bolt", "tone": "ok"},
        {"type": "metric", "size": "s", "label": "Carbs", "value": "148 g", "icon": "leaf", "tone": "warn"},
        {"type": "metric", "size": "s", "label": "Fat", "value": "41 g", "icon": "drop", "tone": "info"},
        {"type": "metric", "size": "s", "label": "Water", "value": "1.4 L", "icon": "cup"}]},
      {"type": "kv", "pairs": [
        {"k": "Weight", "v": "80.9 kg", "icon": "scale"},
        {"k": "Goal", "v": "2,100 kcal", "icon": "target", "tone": "ok"},
        {"k": "Streak", "v": "12 days", "icon": "trophy", "tone": "warn"},
        {"k": "Wind", "v": "12 km/h", "icon": "wind"}]},
      {"type": "list", "id": "day", "max_rows": 6, "items": [
        {"id": "d1", "title": "Oats and berries", "subtitle": "Breakfast", "icon": "fork", "tone": "ok",
         "value": "420 kcal", "value_detail": "18 g P"},
        {"id": "d2", "title": "Squat 5 × 5", "subtitle": "Lower body", "icon": "dumbbell", "tone": "accent",
         "value": "100 kg", "value_detail": "PR"},
        {"id": "d3", "title": "Creatine", "subtitle": "With lunch", "icon": "pill", "tone": "info", "value": "5 g"},
        {"id": "d4", "title": "Rest", "subtitle": "Between sets", "icon": "timer", "value": "1:30"},
        {"id": "d5", "title": "Archived note", "icon": "archive", "meta": "9:41"}]}]}}
    """#

    private func widget(_ json: String = RichSnapshotTests.tile) throws -> SurfaceWidget {
        try JSONDecoder().decode(SurfaceWidget.self, from: Data(json.utf8))
    }

    /// Every icon the day's tile names is one this build draws, wherever
    /// it stands, and the tones are read.
    func testTheDaysIconsAndTonesAreTheContract() throws {
        var nodes = Set<String>(), metrics = 0, pairs = 0, rows = 0, toned = 0
        walk(try XCTUnwrap(SceneNode(try widget(Self.day).root))) { node in
            switch node.type {
            case "icon":
                XCTAssertNotNil(RichIcon.symbol(node.string("name")), node.string("name") ?? "")
                nodes.insert(node.string("name") ?? "")
                if node.tone != nil { toned += 1 }
            case "metric":
                XCTAssertNotNil(RichIcon.symbol(node.string("icon")), node.string("label") ?? "")
                // A weather symbol keeps its colours; another takes the
                // reading's tone, accent without one.
                XCTAssertEqual(
                    MetricView.iconTone(node),
                    node.string("icon") == "rain" ? nil : (node.tone ?? .accent), node.string("label") ?? "")
                metrics += 1
            case "kv":
                for pair in node.objects("pairs") {
                    XCTAssertNotNil(RichIcon.symbol(pair["icon"]?.stringValue))
                    pairs += 1
                }
            case ListSpec.nodeType:
                for item in ListSpec(node).items {
                    XCTAssertNotNil(RichIcon.listSymbol(item.icon), item.title)
                    rows += 1
                }
                XCTAssertEqual(ListSpec(node).items.map(\.tone), [.ok, .accent, .info, nil, nil])
            default: break
            }
        }
        XCTAssertEqual(nodes, Set(RichIcon.symbols.keys))
        XCTAssertEqual([metrics, pairs, rows, toned], [7, 4, 5, 12])
    }

    private func walk(_ node: SceneNode, _ visit: (SceneNode) -> Void) {
        visit(node)
        for child in node.children { walk(child, visit) }
    }

    /// Every addition in the tile is one this build reads.
    func testTheTileIsTheContract() throws {
        let widget = try widget()
        XCTAssertEqual(widget.detail, "2 rooms")
        var chips = 0, sheets = 0, prominent = 0, icons = 0, toned = 0, centres = 0, charts = 0
        walk(try XCTUnwrap(SceneNode(widget.root))) { node in
            switch node.type {
            case "text": if ChipText.isChip(node) { chips += 1 }
            case "action":
                XCTAssertNotNil(SheetButton.actionID(node), node.string("label") ?? "")
                XCTAssertNotNil(MediaAction.symbol(node))
                sheets += 1
                if SheetButton.isProminent(node) { prominent += 1 }
            case "icon":
                XCTAssertNotNil(RichIcon.symbol(node.string("name")))
                XCTAssertFalse(RichIcon.isWeather(node.string("name")))
                icons += 1
            case "progress": if node.tone != nil { toned += 1 }
            case "gauge": if GaugeCenter(node) != nil { centres += 1 }
            case "chart":
                let chart = RichChart(node)
                XCTAssertEqual(chart.marks, [.bar, .dots])
                XCTAssertEqual(chart.highlight, 6)
                XCTAssertFalse(chart.axis)
                XCTAssertFalse(chart.legend)
                charts += 1
            case ListSpec.nodeType:
                let rows = ListSpec(node).items
                XCTAssertEqual(rows.map(\.lead), ["7:30", "12:15", "3:05", nil, nil])
                XCTAssertEqual(rows.map(\.value), ["420 kcal", "510 kcal", "3:42", "4:10", nil])
                XCTAssertEqual(rows.map(\.valueDetail), ["18 g P", "24 g P", "11 plays", nil, nil])
                XCTAssertEqual(rows.map { $0.image != nil }, [false, false, false, true, false],
                               "a picture the gateway stored nothing for is no thumbnail")
                XCTAssertEqual(ListSpec.leadSlot(rows), "12:15")
            default: break
            }
        }
        XCTAssertEqual([chips, sheets, prominent, icons, toned, centres, charts], [3, 2, 1, 1, 3, 1, 1])
    }

    /// The tile in a narrow column and a wide one.
    @MainActor
    func testRenderRichTile() throws {
        guard let directory = ProcessInfo.processInfo.environment["AEGIS_SNAPSHOT_DIR"], !directory.isEmpty else {
            throw XCTSkip("Set AEGIS_SNAPSHOT_DIR to render rich snapshots.")
        }
        let out = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let widget = try widget()
        let owner = NSObject()
        let covers = MediaFetch(owner: owner) { id in
            guard let media = DemoContent.media(id) else { throw MediaAPIError.notConnected }
            return media
        }
        func page(width: CGFloat, _ widget: SurfaceWidget = widget) -> some View {
            HUDPanel(title: widget.title ?? "", trailing: "now", detail: widget.detail, padding: 12) {
                if let root = SceneNode(widget.root) {
                    SceneNodeView(node: root)
                        .environment(\.sceneListActions, true)
                        .environment(\.mediaFetch, covers)
                }
            }
            .padding(16)
            .frame(width: width, alignment: .top)
            .background(Backdrop())
        }
        try writeHosted(page(width: 390), size: CGSize(width: 390, height: 900), to: out.appendingPathComponent("rich-tile-phone.png"))
        try writeHosted(page(width: 620), size: CGSize(width: 620, height: 860), to: out.appendingPathComponent("rich-tile-wide.png"))
        let day = try self.widget(Self.day)
        try writeHosted(page(width: 390, day), size: CGSize(width: 390, height: 860), to: out.appendingPathComponent("rich-icons-phone.png"))
        try writeHosted(page(width: 620, day), size: CGSize(width: 620, height: 760), to: out.appendingPathComponent("rich-icons-wide.png"))
    }

    @MainActor
    private func writeHosted<Content: View>(_ view: Content, size: CGSize, to url: URL) throws {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, .dark))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        // Long enough for the cover to be decoded.
        RunLoop.main.run(until: Date().addingTimeInterval(1.0))
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: url)
    }
}
#endif
