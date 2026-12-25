#if os(macOS)
import AegisCore
import AegisDesign
import AegisFitness
import AppKit
import SwiftUI
import XCTest
@testable import AegisKit

/// Renders the merge screens to PNG files, from two folders of invented
/// data (`fuel demo`, `reps demo`, `vitals demo`) that stand for this
/// iPhone and for Conduit. Skipped unless AEGIS_SNAPSHOT_DIR,
/// AEGIS_MERGE_STORES and AEGIS_MERGE_OTHER name them. Drawn on the Mac:
/// not what an iPhone shows to the pixel.
@MainActor
final class MergeSnapshotTests: XCTestCase {
    /// Conduit's side: a folder, slowed down or refusing on demand.
    final class Stand: MergeEnd, @unchecked Sendable {
        let copy: LocalMergeEnd
        var slow: Set<String> = []
        var refuse: String?
        /// Out of reach for these.
        var cut: Set<String> = []
        init(_ copy: LocalMergeEnd) { self.copy = copy }
        func call(_ plugin: MergePlugin, _ tool: String, _ args: Data) async throws -> Data {
            let name = "\(plugin.rawValue) \(tool)"
            if name == refuse { throw MergeFailure.missing("the plugin's entry does not list this tool in device_tools") }
            if cut.contains(name) { throw MergeFailure.unreachable("The network connection was lost.") }
            if slow.contains(name) { try? await Task.sleep(nanoseconds: 1_500_000_000) }
            return try await copy.call(plugin, tool, args)
        }
    }

    func testRenderMergeScreens() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let directory = env["AEGIS_SNAPSHOT_DIR"], let phone = env["AEGIS_MERGE_STORES"], let other = env["AEGIS_MERGE_OTHER"] else {
            throw XCTSkip("needs a folder for the pictures and two of invented data")
        }
        let out = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let notes = FileManager.default.temporaryDirectory.appendingPathComponent("merge-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: notes) }
        let stand = Stand(LocalMergeEnd(plugins: StandaloneCopy(root: URL(fileURLWithPath: other))))
        let phoneCopy = StandaloneCopy(root: URL(fileURLWithPath: phone))
        let merge = StoreMerge(
            mode: .standalone, standalone: LocalMergeEnd(plugins: phoneCopy),
            conduit: stand, file: MergeNotesFile(url: notes))
        merge.choose(from: .standalone)

        var windows: [NSWindow] = []
        func picture<V: View>(_ name: String, _ view: V, height: CGFloat, wait: Double = 0.4) async throws {
            let host = NSHostingView(rootView: view.background(Theme.void).environment(\.colorScheme, .dark))
            host.frame = CGRect(x: 0, y: 0, width: 402, height: height)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(nanoseconds: UInt64(wait * 1e9))
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: out.appendingPathComponent(name + ".png"))
            // Kept: a screen that goes away leaves the merge.
            windows.append(window)
        }
        func screen(_ name: String, height: CGFloat = 874) async throws {
            try await picture(name, MergeView(merge: merge) {}, height: height)
        }

        try await screen("1-start")
        stand.slow = ["reps merge_state"]
        merge.prepare()
        try await Task.sleep(nanoseconds: 900_000_000)
        try await screen("2-copying", height: 420)
        await merge.settled()
        XCTAssertEqual(merge.stage, .planned)
        try await screen("3-plan", height: 3600)
        try await picture(
            "4-records", MergeRecordsView(merge: merge, part: try XCTUnwrap(merge.part(.fuel)), outcome: .add, done: false) {}, height: 874)
        stand.slow = ["reps merge_apply"]
        stand.refuse = "vitals merge_apply"
        let work = Task { await merge.apply() }
        try await Task.sleep(nanoseconds: 1_000_000_000)
        try await screen("5-merging", height: 420)
        await work.value
        try await screen("6-merged-in-part", height: 1400)
        stand.refuse = nil
        stand.slow = []
        merge.prepareRest()
        await merge.settled()
        try await screen("7-plan-for-the-rest", height: 1100)
        await merge.apply()
        try await screen("8-merged", height: 1300)
        print("ONLY HERE", merge.onlyHere.formatted())
        // The same merge, seen from conduit mode: the standalone copy may go.
        let after = StoreMerge(
            mode: .conduit, standalone: LocalMergeEnd(plugins: phoneCopy), conduit: stand, file: MergeNotesFile(url: notes))
        func settings(_ name: String, asking: MergeView.Question? = nil) async throws {
            try await picture(name, MergeView(merge: after, hasStandalone: { true }, asking: asking) {}, height: 874, wait: 1.5)
        }
        try await picture("0-settings", MergePanel(mode: .standalone) { nil }.padding(20), height: 260)
        try await settings("11-removal-offered")
        try await settings("12-removal-question", asking: .remove)
        try await settings("13-consent", asking: .consent)
        // Out of reach from the moment the undo is sent, then back.
        stand.cut = ["fuel merge_undo"]
        let undo = Task { await merge.undo() }
        while merge.part(.fuel)?.state != .undoing { try await Task.sleep(nanoseconds: 1_000_000) }
        stand.cut.insert("fuel merge_cancel")
        await undo.value
        XCTAssertEqual(merge.part(.fuel)?.state, .unknown)
        try await screen("9-not-known", height: 1300)
        stand.cut = []
        await merge.checkUnknown()
        await merge.undo()
        try await screen("9-undone", height: 700)
        merge.reset()
        await merge.loadHistory()
        try await screen("10-earlier-merges")
    }
}
#endif
