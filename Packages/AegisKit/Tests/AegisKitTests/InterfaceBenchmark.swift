#if os(macOS)
import AegisCore
@testable import AegisScene
import AppKit
import SwiftUI
import XCTest
@testable import AegisKit

/// What the whole window costs, for comparing one build with another (see
/// docs/performance.md). Skipped unless AEGIS_BENCH is set. Run it in
/// release:
///
///     AEGIS_BENCH=1 swift test -c release -Xswiftc -enable-testing \
///         --scratch-path .build/bench --filter InterfaceBenchmark
///
/// Times are the main thread's own processor time, so a busy machine moves
/// them little; "longest" is the longest stretch by the clock in which the
/// main run loop did not come back to wait.
@MainActor
final class InterfaceBenchmark: XCTestCase {
    private static func mainSeconds() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e9 }
    private static func processSeconds() -> Double { Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID)) / 1e9 }

    private var longest = 0.0
    private var woke = CFAbsoluteTimeGetCurrent()

    private func spin(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    private func measure(_ name: String, per count: Int = 1, _ work: () -> Void) {
        // AEGIS_BENCH=<a stretch's name>: its stacks as well, for `sample`'s
        // reader (AEGIS_BENCH_SAMPLE is the file).
        let environment = ProcessInfo.processInfo.environment
        if environment["AEGIS_BENCH"] == name, let file = environment["AEGIS_BENCH_SAMPLE"] {
            let sampler = Process()
            sampler.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
            sampler.arguments = ["\(getpid())", "6", "-mayDie", "-file", file]
            sampler.standardOutput = FileHandle.nullDevice
            sampler.standardError = FileHandle.nullDevice
            try? sampler.run()
            spin(5) // it takes that long to begin
        }
        longest = 0
        woke = CFAbsoluteTimeGetCurrent()
        let main = Self.mainSeconds(), all = Self.processSeconds(), start = Date()
        work()
        let mainMS = (Self.mainSeconds() - main) * 1000, allMS = (Self.processSeconds() - all) * 1000
        print(String(
            format: "BENCH %@ main_ms=%.1f process_ms=%.1f per=%.2f longest_ms=%.1f wall_s=%.1f footprint_mb=%d",
            name.padding(toLength: 16, withPad: " ", startingAt: 0), mainMS, allMS, mainMS / Double(count),
            longest * 1000, Date().timeIntervalSince(start), HangWatchdog.footprint() ?? 0))
        fflush(stdout)
    }

    func testTheWindow() throws {
        guard ProcessInfo.processInfo.environment["AEGIS_BENCH"] != nil else {
            throw XCTSkip("Set AEGIS_BENCH to measure the window.")
        }
        _ = NSApplication.shared
        let observer = CFRunLoopObserverCreateWithHandler(
            nil, CFRunLoopActivity([.afterWaiting, .beforeWaiting]).rawValue, true, CFIndex.max
        ) { [weak self] _, activity in
            MainActor.assumeIsolated {
                guard let self else { return }
                let now = CFAbsoluteTimeGetCurrent()
                if activity == .beforeWaiting { self.longest = max(self.longest, now - self.woke) }
                self.woke = now
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        defer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }

        let suite = "aegis.bench.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        var settings = AppSettings()
        settings.voice.output = .off
        let store = SettingsStore(defaults: defaults)
        store.save(settings)
        let model = AppModel(store: store, token: nil)
        model.loadDemo()
        model.items = AppModel.demoLoadHistory(messages: 160)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 2560, height: 1400), styleMask: [.borderless], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        measure("open") {
            window.contentView = NSHostingView(rootView: RootView(model: model))
            window.orderFrontRegardless()
            // Not configured, the window opens Config over itself on
            // appearing: put away, or Config is what is measured.
            spin(0.2)
            model.showSettings = false
            spin(3.8)
        }
        XCTAssertFalse(model.showSettings)
        let pages = HomePages.normalized(model.home.pages)

        measure("idle 8 s") { spin(8) }

        measure("model says", per: 40) {
            for _ in 0..<40 { model.objectWillChange.send(); spin(0.03) }
        }

        let request = "bench"
        let key = model.sessionKey ?? ""
        model.feedDemo(#"{"type":"stream_start","session_key":"\#(key)","request_id":"\#(request)"}"#)
        // A turn under way that says nothing: what only being busy costs.
        measure("busy 4 s") { spin(4) }
        measure("streaming", per: 240) {
            for step in 0..<240 {
                let word = step % 12 == 11 ? "steps.\\n\\n" : "word\(step % 7) "
                model.feedDemo(#"{"type":"stream_delta","session_key":"\#(key)","request_id":"\#(request)","delta":"\#(word)"}"#)
                if step % 13 == 0 {
                    let kind = (step / 13) % 2 == 0 ? "start" : "complete"
                    model.feedDemo(#"{"type":"tool_event","session_key":"\#(key)","request_id":"\#(request)","tool_name":"Read","event_type":"\#(kind)","seq":\#(step)}"#)
                }
                spin(0.03)
            }
        }
        model.feedDemo(#"{"type":"stream_end","session_key":"\#(key)","request_id":"\#(request)","content":"done","message_id":"bench-m"}"#)
        spin(1)

        measure("tile changes", per: 40) {
            for step in 0..<40 {
                if var tile = model.home.widgets.first {
                    tile.title = "Change \(step)"
                    model.putHomeTileLocally(tile)
                }
                spin(0.05)
            }
        }

        // Every page once and back: what paging costs, and what is held
        // when every page has been seen.
        // There and back twice: pages seen for the first time, then again.
        // The turn itself (what is felt) apart from what follows it.
        let turns = Array(2...pages.count) + Array((1..<pages.count).reversed())
        for pass in ["first", "again"] {
            var turning = (main: 0.0, longest: 0.0), after = (main: 0.0, longest: 0.0)
            for number in turns {
                for part in 0..<2 {
                    longest = 0
                    woke = CFAbsoluteTimeGetCurrent()
                    let main = Self.mainSeconds()
                    if part == 0 { model.showHomePage(number: number) }
                    spin(part == 0 ? 0.35 : 1.2)
                    let took = Self.mainSeconds() - main
                    if part == 0 {
                        turning = (turning.main + took, max(turning.longest, longest))
                    } else {
                        after = (after.main + took, max(after.longest, longest))
                    }
                }
            }
            let each = 1000 / Double(turns.count)
            print(String(
                format: "BENCH pages %@: turning per=%.1f longest_ms=%.1f, after per=%.1f longest_ms=%.1f footprint_mb=%d",
                pass, turning.main * each, turning.longest * 1000, after.main * each, after.longest * 1000,
                HangWatchdog.footprint() ?? 0))
        }
        spin(6) // the pages far from the one shown are let go
        measure("resize", per: 20) {
            for step in 0..<20 {
                window.setContentSize(NSSize(width: 2560 - Double(step * 20), height: 1400))
                spin(0.05)
            }
        }
        spin(2)
        print("BENCH held footprint_mb=\(HangWatchdog.footprint() ?? 0)")
    }
}
#endif
