#if os(macOS)
@testable import AegisCore
import AegisDesign
import AppKit
import SwiftUI
import XCTest
@testable import AegisKit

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
        let live = SceneListLive(states: { _ in states }, undoable: { _ in nil }, notice: { _ in nil }, run: { _, _, _ in }, undo: { _ in })
        func list(width: CGFloat) -> some View {
            ListNodeView(node: node)
                .environment(\.sceneListLive, live)
                .padding(16)
                .frame(width: width)
                .background(Backdrop())
        }
        try writeHosted(list(width: 520), size: CGSize(width: 520, height: 420), to: out.appendingPathComponent("list-outcomes.png"))
        try writeHosted(list(width: 393), size: CGSize(width: 393, height: 460), to: out.appendingPathComponent("list-outcomes-phone.png"))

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
