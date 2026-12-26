#if os(macOS)
import AegisCore
import AegisDesign
@testable import AegisScene
import AppKit
import SwiftUI
import XCTest
@testable import AegisKit

/// Renders the press particles and the saved-view picker to PNG files so
/// their look can be reviewed without launching an app. Skipped unless
/// AEGIS_SNAPSHOT_DIR names a directory.
final class ControlSnapshotTests: XCTestCase {
    @MainActor
    func testRenderControls() throws {
        guard let directory = ProcessInfo.processInfo.environment["AEGIS_SNAPSHOT_DIR"], !directory.isEmpty else {
            throw XCTSkip("Set AEGIS_SNAPSHOT_DIR to render control snapshots.")
        }
        let out = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

        let began = Date(timeIntervalSinceReferenceDate: 1000)
        func frame(_ title: String, after: Double, charges: Bool = false, fired: Double? = nil, ended: Double? = nil) -> some View {
            var spark = PressSpark(origin: CGPoint(x: 52, y: 22), seed: 11, began: began, charges: charges)
            spark.fired = fired.map { began.addingTimeInterval($0) }
            spark.ended = ended.map { began.addingTimeInterval($0) }
            return VStack(spacing: 14) {
                HUDButton(title: "Canvas") {}
                    .fixedSize()
                    .overlay(PressSparkView(spark: spark, frozenAt: began.addingTimeInterval(after)))
                    .frame(width: 320, height: 300)
                HUDLabel(text: title, color: Theme.dim, size: 9)
            }
        }
        let strip = VStack(spacing: 0) {
            HStack(spacing: 0) {
                frame("touch 150 ms", after: 0.15)
                frame("touch 600 ms", after: 0.6)
                frame("held 1.5 s", after: 1.5)
                frame("released +700 ms", after: 2.2, ended: 1.5)
            }
            HStack(spacing: 0) {
                frame("hold 300 ms", after: 0.30, charges: true)
                frame("fired +150 ms", after: 0.60, charges: true, fired: 0.45)
                frame("fired +700 ms", after: 1.15, charges: true, fired: 0.45)
                frame("released +900 ms", after: 2.1, charges: true, fired: 0.45, ended: 1.2)
            }
        }
        .padding(20)
        .background(Backdrop())
        try write(strip, to: out.appendingPathComponent("press-particles.png"))

        // The fill and glow of a touched button cannot be drawn from
        // here (the pressed state is the control's own), only the embers.
        let picker = ZStack {
            Theme.void.opacity(0.82)
            SavedViewPanel(
                views: SavedViewsDemo.views.filter(\.isCanvas), emptyText: "", active: true, open: { _ in }, close: {})
                .padding(20)
        }
        .frame(width: 393, height: 520)
        .background(Backdrop())
        try write(picker, to: out.appendingPathComponent("saved-view-picker.png"))

        let thread = ThreadInfo(
            id: "t1", title: "Porch lights schedule", busy: false, unread: false, isMain: false, runningSubAgents: 0)
        let menu = ZStack {
            Theme.void.opacity(0.82)
            ThreadMenuPanel(
                thread: thread, synced: true, items: ThreadMenu.Item.allCases, pick: { _ in }, close: {})
                .padding(20)
        }
        .frame(width: 393, height: 600)
        .background(Backdrop())
        try write(menu, to: out.appendingPathComponent("thread-menu.png"))

        // The thread bar: titles while they fit, numbers when they do
        // not, and a chip that waits on the user lit at its edge. Hosted:
        // the numbered row is in a scroll view.
        let titles = [
            "Main", "Survey the alpha logs", "Draft the release note", "Porch lights schedule", "Compare error rates",
            "Plan the Acme migration", "Rollout notes for job A", "Weekly summary", "Garage door routine",
        ]
        func bar(_ count: Int, waiting: Set<Int>, width: CGFloat) -> some View {
            let threads = (0..<count).map { index in
                ThreadInfo(
                    id: "t\(index)", title: titles[index % titles.count], busy: index == 1, unread: index == 2,
                    isMain: index == 0, runningSubAgents: 0, needsAttention: waiting.contains(index))
            }
            return ThreadBar(
                threads: threads, active: "t0", canAdd: true, onSelect: { _ in }, onClose: { _ in }, onAdd: {},
                actions: ThreadChipActions(
                    synced: true, rename: { _ in }, keep: { _, _ in }, move: { _, _ in }, openArchived: {}))
                .padding(12)
                .frame(width: width, alignment: .leading)
        }
        let bars = VStack(alignment: .leading, spacing: 0) {
            bar(4, waiting: [3], width: 900)
            bar(9, waiting: [5], width: 900)
            bar(4, waiting: [3], width: 393)
            bar(12, waiting: [2, 7], width: 393)
        }
        .frame(width: 900, alignment: .leading)
        .background(Backdrop())
        try writeHosted(bars, size: CGSize(width: 900, height: 240), to: out.appendingPathComponent("thread-bar.png"))

        // The Mac's rows as the window narrows: names go from the right,
        // one chip at a time, then the row scrolls.
        let narrowing: [CGFloat] = [1100, 900, 760, 640, 520, 420, 330]
        let threadRows = VStack(alignment: .leading, spacing: 0) {
            ForEach(narrowing, id: \.self) { width in bar(6, waiting: [4], width: width) }
        }
        .frame(width: 1100, alignment: .leading)
        .background(Backdrop())
        try writeHosted(threadRows, size: CGSize(width: 1100, height: 60 * CGFloat(narrowing.count)), to: out.appendingPathComponent("thread-bar-narrowing.png"))
        let pageNames = ["Home", "Energy", "Climate", "Security", "Garden", "Media", "Vestaboard"]
        let pages = HomePages.board([], pages: pageNames.enumerated().map { HomePage(id: "p\($0.offset)", name: $0.element) })
        let pageRows = VStack(alignment: .leading, spacing: 0) {
            ForEach(narrowing, id: \.self) { width in
                HomePageStrip(pages: pages, current: "p2", select: { _ in })
                    .padding(12)
                    .frame(width: width, alignment: .leading)
            }
        }
        .frame(width: 1100, alignment: .leading)
        .background(Backdrop())
        try writeHosted(pageRows, size: CGSize(width: 1100, height: 60 * CGFloat(narrowing.count)), to: out.appendingPathComponent("home-pages-narrowing.png"))

        // Notifications: one panel sized to its rows in a wide window,
        // on a phone, and with more than fit (which scroll).
        let notes = [
            AttentionItem(id: "a", title: "Water under the kitchen sink", body: "The leak sensor tripped two minutes ago. The main valve is still open.", level: .critical),
            AttentionItem(id: "b", title: "Garage door has been open for 40 minutes", body: "Nobody is home.", level: .important),
            AttentionItem(id: "c", title: "Laundry is done", body: "", level: .info),
        ]
        func notifications(_ items: [AttentionItem], width: CGFloat, height: CGFloat) -> some View {
            ZStack {
                Backdrop()
                AttentionPanel(items: items, assistantName: "Aegis", dismiss: { _ in }, dismissAll: {})
                    .padding(20)
            }
            .frame(width: width, height: height)
        }
        try write(notifications(notes, width: 1720, height: 900), to: out.appendingPathComponent("notifications-wide.png"))
        try write(notifications(Array(notes.prefix(1)), width: 1100, height: 700), to: out.appendingPathComponent("notifications-one.png"))
        try write(notifications(notes, width: 393, height: 760), to: out.appendingPathComponent("notifications-phone.png"))
        let many = (0..<12).map { index in
            AttentionItem(
                id: "m\(index)", title: "Notification \(index + 1)", body: "Something the assistant wants looked at.",
                level: index == 3 ? .critical : (index % 2 == 0 ? .important : .info))
        }
        // ImageRenderer leaves a scroll view empty, so this one is drawn
        // from a window that is never shown.
        try writeHosted(
            notifications(many, width: 1720, height: 900), size: CGSize(width: 1720, height: 900),
            to: out.appendingPathComponent("notifications-many.png"))

        // As wide as a phone's conversation: no row may push it wider.
        let commands = ChatMenu(
            heading: "Commands",
            rows: [
                ChatMenuRow(id: "/model", title: "/model", detail: "Show or switch the model", note: "[alias]"),
                ChatMenuRow(id: "/stop", title: "/stop", detail: "Stop the current operation, or one sub-agent by label", note: "[sub-agent]"),
                ChatMenuRow(
                    id: "/topic", title: "/topic", detail: "List, switch or manage topics",
                    note: "[slug|home|park|close|rename|persona|stitch]"),
                ChatMenuRow(id: "/reset", title: "/reset", detail: "Clear the conversation and start fresh", destructive: true),
            ],
            onPick: { _ in })
            .frame(width: 361)
            .padding(16)
            .frame(width: 393)
            .background(Backdrop())
        try write(commands, to: out.appendingPathComponent("command-menu.png"))

        // The questions asked before something happens, in the app's own
        // frame: a destructive one, one with a field and a plain one.
        let questions: [Decision] = [
            Decision(
                id: "delete", label: "Delete", title: "Move this thread to Gmail Trash?", message: "Acme Support",
                confirmTitle: "Delete", destructive: true, confirm: { _ in }, cancel: {}),
            Decision(
                id: "archive", label: "Archive", title: "Archive \u{201C}projects.alpha\u{201D}?",
                message: "Work is running in this thread, maybe on another device. Archiving stops it. "
                    + "The thread can be recalled from Archived threads.",
                confirmTitle: "Archive and Stop the Work", destructive: true, confirm: { _ in }, cancel: {}),
            Decision(
                id: "rename", label: "Rename thread", title: "Name this thread",
                message: "A name you give is kept: it is not replaced by one made from the first message.",
                confirmTitle: "Rename", field: Decision.Field(label: "Title", text: "Job A"), confirm: { _ in }, cancel: {}),
            Decision(
                id: "link", label: "Open link", title: "Open this link in your browser?",
                message: "https://example.com/reports/2026/summary?view=full", confirmTitle: "Open example.com",
                confirm: { _ in }, cancel: {}),
        ]
        func decisions(width: CGFloat) -> some View {
            VStack(spacing: 20) {
                ForEach(questions) { DecisionCard(decision: $0) }
            }
            .padding(24)
            .frame(width: width)
            .background(Backdrop())
        }
        try writeHosted(decisions(width: 520), size: CGSize(width: 520, height: 900), to: out.appendingPathComponent("decisions.png"))
        try writeHosted(decisions(width: 340), size: CGSize(width: 340, height: 1100), to: out.appendingPathComponent("decisions-phone.png"))

        // The conversation as one text to select from, in place of the
        // transcript. Hosted: the text is in the system's own text view.
        let said = TranscriptText.plain(
            [
                ChatItem(role: .user, text: "Compare the error rates for job A before and after the rollout."),
                ChatItem(role: .assistant, text: "Before the rollout job A failed 2.1% of its runs. After it, 0.4%.\n\nThe drop is in timeouts."),
                ChatItem(role: .user, text: "And the alpha logs?"),
                ChatItem(role: .assistant, text: "Nothing new in projects.alpha since Tuesday."),
            ], assistant: "Aegis")
        let selecting = TranscriptSelectView(text: said, done: {})
            .padding(16)
            .background(Backdrop())
        try writeHosted(selecting, size: CGSize(width: 520, height: 420), to: out.appendingPathComponent("transcript-select.png"))
    }

    @MainActor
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

    @MainActor
    private func write<Content: View>(_ view: Content, to url: URL) throws {
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, .dark))
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.cgImage, "ImageRenderer produced no image")
        let bitmap = NSBitmapImageRep(cgImage: image)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: url)
    }
}
#endif
