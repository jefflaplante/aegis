#if os(macOS)
@testable import AegisCore
import AegisDesign
@testable import AegisScene
import AppKit
import SwiftUI
import XCTest
@testable import AegisKit

@MainActor
private final class RowStates: ObservableObject {
    @Published var states: [String: ListItemState] = [:]
}

/// A list in a home tile's panel, in the home grid, whose rows' states
/// change while it is on screen.
private struct LiveTile: View {
    @ObservedObject var holder: RowStates
    let node: SceneNode

    var body: some View {
        // Built from the states as they are now, as the app does.
        let live = SceneListLive(
            states: { [states = holder.states] _ in states }, undoable: { _ in nil }, notice: { _ in nil },
            run: { _, _, _, _, _, _ in }, undo: { _ in })
        ScrollView(.vertical) {
            SpanGridLayout(wanted: nil, minCell: 300, cap: 12, spacing: 14, spans: [1, 1]) {
                HUDPanel(title: "Agent test", trailing: "now", padding: 12, fillHeight: true) {
                    Text(verbatim: "Another tile in the same row").font(Theme.body(12)).foregroundStyle(Theme.dim)
                }
                HUDPanel(title: "List test", trailing: "now", padding: 12, fillHeight: true) {
                    ListNodeView(node: node).environment(\.sceneListLive, live)
                }
            }
            .padding(16)
        }
        .frame(width: 1036)
        .background(Backdrop())
    }
}

/// Renders a list row with a finished action, approval cards and a code
/// block to PNG files so their look can be reviewed without a gateway.
/// Skipped unless AEGIS_SNAPSHOT_DIR names a directory.
final class OutcomeSnapshotTests: XCTestCase {
    @MainActor
    func testRenderOutcomes() throws {
        guard let directory = ProcessInfo.processInfo.environment["AEGIS_SNAPSHOT_DIR"], !directory.isEmpty else {
            throw XCTSkip("Set AEGIS_SNAPSHOT_DIR to render outcome snapshots.")
        }
        let out = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

        let json = """
            {"type":"list","id":"rows","actions":[
              {"id":"triage","label":"Triage","agent":true},{"id":"file","label":"File","chain":"file-mail"}],
             "trailing":["triage","file"],
             "items":[
              {"id":"m1","title":"Acme Billing","subtitle":"Invoice 1042 is ready","meta":"09:12","unread":true},
              {"id":"m2","title":"Rex","subtitle":"Walk schedule for next week","meta":"08:40"},
              {"id":"m3","title":"projects.alpha","subtitle":"Build finished","meta":"Mon"},
              {"id":"m4","title":"Job A","subtitle":"Nightly report","meta":"Sun"}]}
            """
        let node = try XCTUnwrap(SceneNode(try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))))
        let states: [String: ListItemState] = [
            "m1": ListItemState(done: "triage", note: "Marked as a bill and added a reminder for the 15th"),
            "m2": ListItemState(done: "triage"),
            "m3": ListItemState(pending: "triage"),
            "m4": ListItemState(failed: "file", reason: "Its chain needs your approval again"),
        ]
        let live = SceneListLive(states: { _ in states }, undoable: { _ in nil }, notice: { _ in nil }, run: { _, _, _, _, _, _ in }, undo: { _ in })
        func list(width: CGFloat) -> some View {
            ListNodeView(node: node)
                .environment(\.sceneListLive, live)
                .padding(16)
                .frame(width: width)
                .background(Backdrop())
        }
        try writeHosted(list(width: 520), size: CGSize(width: 520, height: 420), to: out.appendingPathComponent("list-outcomes.png"))
        try writeHosted(list(width: 393), size: CGSize(width: 393, height: 460), to: out.appendingPathComponent("list-outcomes-phone.png"))

        // A refusal under a row of a list that shows fewer rows than it
        // has: the box grows with the line, no row is cut.
        let boxedJSON = json.replacingOccurrences(of: "\"id\":\"rows\",", with: "\"id\":\"rows\",\"max_rows\":3,")
        let boxedNode = try XCTUnwrap(SceneNode(try JSONDecoder().decode(JSONValue.self, from: Data(boxedJSON.utf8))))
        let refused: [String: ListItemState] = ["m2": ListItemState(failed: "file", reason: ListOutbox.needsApprovalReason)]
        let asking = SceneListLive(
            states: { _ in refused }, undoable: { _ in nil }, notice: { _ in nil }, run: { _, _, _, _, _, _ in }, undo: { _ in },
            askApproval: { _, _, _ in })
        func boxed(width: CGFloat) -> some View {
            VStack(alignment: .leading, spacing: 8) {
                ListNodeView(node: boxedNode).environment(\.sceneListLive, asking)
                Text(verbatim: "below the list").font(Theme.body(11)).foregroundStyle(Theme.dim)
            }
            .padding(16)
            .frame(width: width)
            .background(Backdrop())
        }
        try writeHosted(boxed(width: 520), size: CGSize(width: 520, height: 360), to: out.appendingPathComponent("list-refused.png"))

        // The refusal arrives while the tile is on screen: the tile grows
        // with it, as it does when laid out with the line from the start.
        let holder = RowStates()
        let previewJSON = json.replacingOccurrences(of: "\"meta\":", with: "\"preview\":\"Synthetic row, ready for swipe testing.\",\"meta\":")
        let previewNode = try XCTUnwrap(SceneNode(try JSONDecoder().decode(JSONValue.self, from: Data(previewJSON.utf8))))
        let tile = LiveTile(holder: holder, node: previewNode)
        let host = NSHostingView(rootView: tile.environment(\.colorScheme, .dark))
        host.frame = CGRect(x: 0, y: 0, width: 1036, height: 520)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        withAnimation(.easeInOut(duration: 0.25)) { holder.states = ["m1": ListItemState(done: "file")] }
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        withAnimation(.easeInOut(duration: 0.25)) {
            holder.states = ["m1": ListItemState(done: "file"), "m2": ListItemState(failed: "file", reason: ListOutbox.needsApprovalReason)]
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: out.appendingPathComponent("list-refused-late.png"))
        try writeHosted(boxed(width: 320), size: CGSize(width: 320, height: 380), to: out.appendingPathComponent("list-refused-narrow.png"))

        let now = Date()
        let steps = (1...4).map { "  \($0). Filer: {\"id\":\"{{item.ref}}\",\"folder\":\"Archive/2026\"}" }.joined(separator: "\n")
        let short = "APPROVAL NEEDED [AB12CD]\nAllow the saved chain \"file-mail\" to run from list rows.\n\nSteps:\n\(steps)\n\nHash: e1756d535caa\nApproving lets a tap on a row run exactly these steps.\n\nReply \"YES AB12CD\" to approve or \"NO AB12CD\" to cancel. Expires in 5m0s (13:51:02)."
        let long = short.replacingOccurrences(of: steps, with: (1...40).map { "  \($0). Filer: {\"id\":\"{{item.ref}}\"}" }.joined(separator: "\n"))
        func card(_ text: String) -> ApprovalCard {
            ApprovalCard(
                code: "AB12CD", sessionKey: "s1", text: text, truncated: false, by: "aegis-macos", turn: nil, state: .open,
                settled: false, alreadyAnswered: false, result: nil, doneAt: nil, expiresAt: now.addingTimeInterval(272))
        }
        func cards(width: CGFloat) -> some View {
            VStack(spacing: 12) {
                ApprovalCardView(card: card(short), live: true, answer: { _ in }, dismiss: {})
                ApprovalCardView(card: card(long), live: true, answer: { _ in }, dismiss: {})
            }
            .padding(16)
            .frame(width: width)
            .background(Backdrop())
        }
        try writeHosted(cards(width: 640), size: CGSize(width: 640, height: 900), to: out.appendingPathComponent("approval-cards.png"))
        try writeHosted(cards(width: 393), size: CGSize(width: 393, height: 1000), to: out.appendingPathComponent("approval-cards-phone.png"))

        let reply = """
            Here is the tile as stored:

            ```json
            {"type":"list","id":"rows","actions":[{"id":"triage","label":"Triage","agent":true,"urgency":"now"}],"items":[{"id":"m1","title":"Acme Billing"}]}
            ```

            And a short one:

            ```sh
            make test
            ```
            """
        let chat = MarkdownView(text: reply, size: 14)
            .padding(16)
            .frame(width: 393)
            .background(Backdrop())
        try writeHosted(chat, size: CGSize(width: 393, height: 420), to: out.appendingPathComponent("code-block.png"))
    }

    private func writeHosted<Content: View>(_ view: Content, size: CGSize, to url: URL) throws {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, .dark))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: url)
    }
}
#endif
