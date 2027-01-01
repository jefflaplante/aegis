#if os(macOS)
import AegisCore
import AppKit
import SwiftUI
import XCTest
@testable import AegisKit

/// The work of a running turn: what the model keeps of `session_info`, and
/// how it is shown.
@MainActor
final class RunViewTests: XCTestCase {
    private final class Sent: @unchecked Sendable {
        private let lock = NSLock()
        private var frames: [String] = []
        func take(_ data: Data) { lock.withLock { frames.append(String(decoding: data, as: UTF8.self)) } }
        var all: [String] { lock.withLock { frames } }
    }

    private var model: AppModel!
    private var suite = ""

    override func setUp() async throws {
        _ = NSApplication.shared
        suite = "aegis.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        model = AppModel(store: SettingsStore(defaults: defaults), token: nil)
        model.threads[0].sessionKey = "s"
    }

    override func tearDown() async throws {
        model.gateway = nil
        model = nil
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    private func info(_ rest: String) throws {
        model.route(try WireCodec.decode(Data(#"{"type":"session_info","session_key":"s","busy":true\#(rest)}"#.utf8)))
    }

    private let run = #","run":{"started_at":"2026-01-01T00:00:00Z","round":3,"step_count":4,"tasks":[{"text":"Fix it","status":"doing"}]}"#

    func testTheRunShowsWhileTheTurnWorksAndGoesWithIt() throws {
        model.threads[0].busy = true
        try info(run)
        XCTAssertEqual(model.activeRun?.headline, "Fix it")
        // The turn ended; the last report may still be there.
        model.threads[0].busy = false
        XCTAssertNil(model.activeRun)
        // The next turn starts without a run of its own yet.
        model.threads[0].busy = true
        try info("")
        XCTAssertNil(model.activeRun)
    }

    func testARepeatedReportPublishesNothing() throws {
        model.threads[0].busy = true
        let subs = #","subagents":[{"session_key":"sub","status":"running"}]"#
        try info(run + subs)
        var changes = 0
        let watch = model.objectWillChange.sink { _ in changes += 1 }
        try info(run + subs)
        watch.cancel()
        XCTAssertEqual(changes, 0)
    }

    func testAMessageToASubAgentNamesItsSession() async throws {
        let sent = Sent()
        model.gateway = GatewayConnection(outbox: { sent.take($0) })
        model.connection = .online
        let agent = SessionSubAgent(sessionKey: "sub-1", label: "survey", status: "running")
        XCTAssertFalse(model.tellSubAgent(agent, "  "))
        XCTAssertTrue(model.tellSubAgent(agent, "skip the archive"))
        for _ in 0..<50 where !sent.all.contains(where: { $0.contains("/tell") }) { try await Task.sleep(nanoseconds: 20_000_000) }
        let frame = try XCTUnwrap(sent.all.first { $0.contains("tell sub-1 skip the archive") })
        XCTAssertTrue(frame.contains("\"s\""))
        model.threads[0].subagents = [agent]
        XCTAssertTrue(model.tellSubAgent(agent, "and the drafts"))
        XCTAssertEqual(model.items.last { $0.role == .user }?.text, "/tell survey and the drafts")
        let ended = SessionSubAgent(sessionKey: "sub-1", status: "completed")
        XCTAssertFalse(model.tellSubAgent(ended, "hello"))
    }

    /// Skipped unless AEGIS_SNAPSHOT_DIR names a directory.
    func testRenderRun() throws {
        guard let directory = ProcessInfo.processInfo.environment["AEGIS_SNAPSHOT_DIR"], !directory.isEmpty else {
            throw XCTSkip("Set AEGIS_SNAPSHOT_DIR to render the run.")
        }
        let out = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let agent = SessionSubAgent(sessionKey: "sub-1", label: "rollout-history", status: "running", run: .demoSubAgent)
        for width in [340.0, 620.0] {
            let page = VStack(alignment: .leading, spacing: 16) {
                RunStrip(run: .demo)
                RunStrip(run: .demo, startsOpen: true)
                SubAgentStrip(subagents: [agent], onOpen: { _ in })
                SubAgentPanel(
                    transcript: SubAgentTranscript(agent: agent, items: [], loading: false),
                    onStop: {}, onTell: { _ in true }, onRefresh: {}, onClose: {}) { EmptyView() }
                    .frame(height: 360)
            }
            .padding(16)
            .frame(width: width, height: 820, alignment: .top)
            .background(Color.black)
            let host = NSHostingView(rootView: page.environment(\.colorScheme, .dark))
            host.frame = CGRect(x: 0, y: 0, width: width, height: 820)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                .write(to: out.appendingPathComponent("run-\(Int(width)).png"))
        }
    }
}
#endif
