#if os(macOS)
@testable import AegisScene
import AppKit
import SwiftUI
import XCTest
@testable import AegisKit

/// The conversation under what a busy evening does to it, at random, looking
/// for the freeze of docs/performance.md: the main thread laying the rows out
/// again and again inside one turn of the run loop. Skipped unless
/// AEGIS_SOAK is set (seconds to run); AEGIS_SOAK_SEED picks the run, so
/// several can go side by side:
///
///     for s in 1 2 3 4; do AEGIS_SOAK=60 AEGIS_SOAK_SEED=$s xcrun xctest \
///         -XCTest AegisKitTests.TranscriptSoak .../AegisKitTests.xctest & done
///
/// A main thread that is away for eight seconds is a freeze: the stacks are
/// sampled to AEGIS_SOAK_SAMPLE and the process ends with status 9.
@MainActor
final class TranscriptSoak: XCTestCase {
    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private final class Beat: @unchecked Sendable {
        private let lock = NSLock()
        private var at = Date()
        private var doing = "opening"
        func here(_ what: String) { lock.withLock { at = Date(); doing = what } }
        /// The run is over: what the test takes to clear up is not looked at.
        func over() { lock.withLock { at = .distantFuture } }
        var last: (Date, String) { lock.withLock { (at, doing) } }
    }

    private func watch(_ beat: Beat, seed: UInt64) {
        let sample = ProcessInfo.processInfo.environment["AEGIS_SOAK_SAMPLE"]
        Thread.detachNewThread {
            while true {
                Thread.sleep(forTimeInterval: 0.5)
                let (at, doing) = beat.last
                guard Date().timeIntervalSince(at) > 8 else { continue }
                print("SOAK seed=\(seed) FROZE during: \(doing) footprint_mb=\(HangWatchdog.footprint() ?? 0)")
                fflush(stdout)
                if let sample {
                    let tool = Process()
                    tool.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
                    tool.arguments = ["\(getpid())", "2", "-mayDie", "-file", "\(sample)-\(seed).txt"]
                    tool.standardOutput = FileHandle.nullDevice
                    tool.standardError = FileHandle.nullDevice
                    try? tool.run()
                    tool.waitUntilExit()
                }
                exit(9)
            }
        }
    }

    private static func prose(_ dice: inout Dice) -> String {
        let words = ["dinner", "protein", "the", "logged", "about", "a", "reasonable", "kcal", "**total**", "`meal`", "outlet", "and", "then"]
        func line(_ range: ClosedRange<Int>) -> String {
            (0..<Int.random(in: range, using: &dice)).map { _ in words.randomElement(using: &dice)! }.joined(separator: " ")
        }
        var parts: [String] = []
        for _ in 0..<Int.random(in: 1...7, using: &dice) {
            switch Int.random(in: 0..<7, using: &dice) {
            case 0: parts.append("## " + line(1...6))
            case 1: parts.append((0..<Int.random(in: 1...6, using: &dice)).map { _ in "- " + line(1...20) }.joined(separator: "\n"))
            case 2: parts.append("| Food | kcal |\n| --- | --- |\n" + (0..<Int.random(in: 1...6, using: &dice)).map { _ in "| \(line(1...5)) | 120 |" }.joined(separator: "\n"))
            case 3: parts.append("```json\n{\"a\": 1,\n \"b\": 2}\n```")
            case 4: parts.append("> " + line(3...30))
            default: parts.append(line(1...70))
            }
        }
        return parts.joined(separator: "\n\n")
    }

    private static func history(_ count: Int, _ dice: inout Dice) -> [ChatItem] {
        (0..<count).map { _ in
            switch Int.random(in: 0..<10, using: &dice) {
            case 0: ChatItem(role: .notice, text: "Switched to another model")
            case 1: ChatItem(role: .fault, text: "The gateway did not answer in time")
            case 2...4: ChatItem(role: .user, text: String(prose(&dice).prefix(Int.random(in: 4...300, using: &dice))))
            default: ChatItem(role: .assistant, text: prose(&dice))
            }
        }
    }

    func testStreamingRepliesDoNotFreeze() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let seconds = environment["AEGIS_SOAK"].flatMap(Double.init) else {
            throw XCTSkip("Set AEGIS_SOAK to look for a freeze in the conversation.")
        }
        let seed = environment["AEGIS_SOAK_SEED"].flatMap(UInt64.init) ?? 1
        let whole = environment["AEGIS_SOAK_WINDOW"] != nil
        var dice = Dice(state: seed)
        let beat = Beat()
        watch(beat, seed: seed)

        _ = NSApplication.shared
        let model = AppModel()
        model.loadDemo()
        model.items = Self.history(Int.random(in: 5...300, using: &dice), &dice)
        var size = whole
            ? NSSize(width: Double.random(in: 1200...2560, using: &dice), height: Double.random(in: 700...1400, using: &dice))
            : NSSize(width: Double.random(in: 300...620, using: &dice), height: Double.random(in: 300...1300, using: &dice))
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = whole
            ? NSHostingView(rootView: AnyView(RootView(model: model)))
            : NSHostingView(rootView: AnyView(SoakColumn(model: model)))
        window.orderBack(nil)
        func spin(_ time: TimeInterval, _ doing: String) {
            beat.here(doing)
            RunLoop.main.run(until: Date().addingTimeInterval(time))
            beat.here(doing)
        }
        spin(0.3, "opening")
        model.showSettings = false
        spin(0.5, "opening")

        let key = model.sessionKey ?? ""
        let end = Date().addingTimeInterval(seconds)
        var turn = 0, steps = 0
        while Date() < end {
            turn += 1
            let request = "soak-\(turn)"
            if Bool.random(using: &dice) { model.append(ChatItem(role: .user, text: String(Self.prose(&dice).prefix(120)))) }
            model.feedDemo(#"{"type":"stream_start","session_key":"\#(key)","request_id":"\#(request)"}"#)
            var text = ""
            for step in 0..<Int.random(in: 20...160, using: &dice) where Date() < end {
                steps += 1
                let what = Int.random(in: 0..<40, using: &dice)
                var doing = "text"
                switch what {
                case 0..<3:
                    doing = "tool"
                    for kind in Bool.random(using: &dice) ? ["start"] : ["start", "complete"] {
                        model.feedDemo(#"{"type":"tool_event","session_key":"\#(key)","request_id":"\#(request)","tool_name":"Read","event_type":"\#(kind)","seq":\#(step)}"#)
                    }
                case 3:
                    doing = "chips leave"
                    model.activity.removeAll()
                case 4:
                    doing = "approval"
                    let code = "S\(steps)"
                    model.approvals.prompt(code: code, sessionKey: key, text: String(Self.prose(&dice).prefix(200)), by: "laptop")
                    spin(0.1, doing)
                    model.approvals.resolved(code: code, decision: "approved", by: "someone")
                case 5:
                    doing = "cards leave"
                    model.approvals.prune(now: Date().addingTimeInterval(60))
                case 6:
                    doing = "resize"
                    size.width += Double.random(in: -30...30, using: &dice)
                    size.height += Double.random(in: -80...80, using: &dice)
                    size.width = max(whole ? 1000 : 280, size.width)
                    size.height = max(260, size.height)
                    window.setContentSize(size)
                case 7:
                    doing = "history merged"
                    var rows = model.items
                    if rows.count > 12, let index = rows.indices.dropLast(2).randomElement(using: &dice) {
                        rows[index].text = Self.prose(&dice)
                        if Bool.random(using: &dice) { rows.removeFirst(Int.random(in: 1...8, using: &dice)) }
                        if Bool.random(using: &dice) { rows.insert(contentsOf: Self.history(10, &dice), at: 0) }
                        model.items = rows
                    }
                case 8:
                    doing = "scroll"
                    if let scroll = Self.conversation(in: window.contentView, tallest: size.height) {
                        let clip = scroll.contentView
                        let tall = scroll.documentView?.bounds.height ?? 0
                        clip.scroll(to: NSPoint(x: 0, y: Double.random(in: 0...max(1, tall), using: &dice)))
                        scroll.reflectScrolledClipView(clip)
                    }
                default:
                    let piece = String(Self.prose(&dice).prefix(Int.random(in: 1...160, using: &dice)))
                    text += piece
                    let quoted = String(decoding: try JSONEncoder().encode(piece), as: UTF8.self)
                    model.feedDemo(#"{"type":"stream_delta","session_key":"\#(key)","request_id":"\#(request)","delta":\#(quoted)}"#)
                }
                spin(Double.random(in: 0.002...0.05, using: &dice), "turn \(turn) step \(step): \(doing)")
            }
            let whole = String(decoding: try JSONEncoder().encode(text), as: UTF8.self)
            model.feedDemo(#"{"type":"stream_end","session_key":"\#(key)","request_id":"\#(request)","content":\#(whole),"message_id":"\#(request)-m"}"#)
            spin(0.1, "turn \(turn) end")
            // As a gateway's transcript is kept: not for ever.
            if model.items.count > 400 { model.items = Array(model.items.suffix(250)) }
        }
        beat.over()
        print("SOAK seed=\(seed) fine: \(turn) turns, \(steps) steps, footprint_mb=\(HangWatchdog.footprint() ?? 0)")
    }

    /// The window a point taller or shorter at a time and the conversation
    /// opened afresh again and again, so that every row comes to lie on the
    /// edge of what is in view, where a lazy list decides whether to keep it.
    func testRowsOnTheEdgeDoNotFreeze() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let seconds = environment["AEGIS_SOAK"].flatMap(Double.init) else {
            throw XCTSkip("Set AEGIS_SOAK to look for a freeze in the conversation.")
        }
        let seed = environment["AEGIS_SOAK_SEED"].flatMap(UInt64.init) ?? 1
        var dice = Dice(state: seed)
        let beat = Beat()
        watch(beat, seed: seed)
        _ = NSApplication.shared
        let model = AppModel()
        model.loadDemo()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 700), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.orderBack(nil)
        let end = Date().addingTimeInterval(seconds)
        let key = model.sessionKey ?? ""
        var opened = 0, steps = 0
        while Date() < end {
            opened += 1
            let request = "edge-\(opened)"
            model.items = Self.history(Int.random(in: 3...200, using: &dice), &dice)
            var size = NSSize(width: Double(Int.random(in: 300...620, using: &dice)), height: Double(Int.random(in: 280...1200, using: &dice)))
            window.setContentSize(size)
            window.contentView = NSHostingView(rootView: SoakColumn(model: model))
            model.feedDemo(#"{"type":"stream_start","session_key":"\#(key)","request_id":"\#(request)"}"#)
            for step in 0..<120 where Date() < end { autoreleasepool {
                steps += 1
                size.height += step < 60 ? 1 : -1
                window.setContentSize(size)
                if step % 5 == 0 {
                    model.feedDemo(#"{"type":"stream_delta","session_key":"\#(key)","request_id":"\#(request)","delta":"a few more words "}"#)
                }
                if step % 17 == 0 {
                    model.feedDemo(#"{"type":"tool_event","session_key":"\#(key)","request_id":"\#(request)","tool_name":"Read","event_type":"start","seq":\#(step)}"#)
                }
                if step % 17 == 9 { model.activity.removeAll() }
                beat.here("opened \(opened) step \(step) size \(size)")
                RunLoop.main.run(until: Date().addingTimeInterval(0.004))
                beat.here("opened \(opened) step \(step) size \(size)")
            } }
            model.feedDemo(#"{"type":"stream_end","session_key":"\#(key)","request_id":"\#(request)","content":"done","message_id":"\#(request)-m"}"#)
        }
        beat.over()
        print("SOAK edge seed=\(seed) fine: \(opened) opened, \(steps) steps, footprint_mb=\(HangWatchdog.footprint() ?? 0)")
    }

    /// The tallest vertical scroll view with more in it than it shows.
    private static func conversation(in view: NSView?, tallest: CGFloat) -> NSScrollView? {
        guard let view else { return nil }
        var found: [NSScrollView] = []
        func walk(_ view: NSView) {
            if let scroll = view as? NSScrollView, (scroll.documentView?.bounds.height ?? 0) > scroll.bounds.height + 1 { found.append(scroll) }
            view.subviews.forEach(walk)
        }
        walk(view)
        return found.max { ($0.documentView?.bounds.height ?? 0) < ($1.documentView?.bounds.height ?? 0) }
    }
}

/// The conversation as the window has it: beside the approval cards.
private struct SoakColumn: View {
    @ObservedObject var model: AppModel
    var body: some View { ChatView(model: model).padding(12) }
}
#endif
