@testable import AegisFocus
@testable import AegisDesign
@testable import AegisCore
import AegisScene
import SwiftUI
import XCTest
@testable import AegisKit

#if os(macOS)
import AppKit
#endif

/// What the app shows of the focus timer: the Mac's menu bar item and the
/// panel under it, the demo's states and, when AEGIS_SNAPSHOT_DIR names a
/// directory, PNG files of the face in each state.
final class FocusTimerUITests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_000_000)

    private func timer(_ state: String) throws -> FocusTimer {
        try XCTUnwrap(FocusDemo.parse(["--demo", "--demo-focus=\(state)"])).timer(settings: FocusSettings(), now: now)
    }

    // MARK: The demo

    func testTheDemoFlag() throws {
        XCTAssertNil(FocusDemo.parse(["--demo"]))
        // Only with the demo: it never replaces a real timer.
        XCTAssertNil(FocusDemo.parse(["--demo-focus=running"]))
        XCTAssertEqual(FocusDemo.parse(["--demo", "--demo-focus"]), FocusDemo(state: .ready, open: true))
        XCTAssertEqual(FocusDemo.parse(["--demo", "--demo-focus=paused,closed"]), FocusDemo(state: .paused, open: false))

        XCTAssertEqual(try timer("ready").state, .ready)
        XCTAssertEqual(try timer("running").remaining(at: now), 1_122, accuracy: 0.01)
        XCTAssertEqual(try timer("running").session, 2)
        XCTAssertTrue(try timer("paused").isPaused)
        XCTAssertEqual(try timer("break").phase, .shortBreak)
        XCTAssertTrue(try timer("break").isRunning)
        XCTAssertEqual(try timer("done").phase, .focus)
        XCTAssertTrue(try timer("done").isDone)
        XCTAssertEqual(try timer("breakdone").phase, .shortBreak)
        XCTAssertTrue(try timer("breakdone").isDone)
    }

    // MARK: The menu bar item

    func testTheItemsTitle() throws {
        let idle = FocusStatusLook(try timer("ready"), at: now)
        XCTAssertEqual(idle.mark, .timer)
        XCTAssertEqual(idle.title, "")
        XCTAssertNil(idle.tint)

        let running = FocusStatusLook(try timer("running"), at: now)
        XCTAssertEqual(running.title, "18:42")
        XCTAssertEqual(running.tint, Theme.accent)
        XCTAssertEqual(running.mark, .ring(steps: 45, paused: false))

        let paused = FocusStatusLook(try timer("paused"), at: now.addingTimeInterval(600))
        XCTAssertEqual(paused.title, "18:42")
        XCTAssertEqual(paused.tint, Theme.warn)
        XCTAssertEqual(paused.mark, .ring(steps: 45, paused: true))

        XCTAssertEqual(FocusStatusLook(try timer("break"), at: now).tint, Theme.ok)
        let done = FocusStatusLook(try timer("done"), at: now)
        XCTAssertEqual(done.title, "0:00")
        XCTAssertEqual(done.mark, .done)
    }

    /// The same within a second, so nothing is drawn for it.
    func testTheItemChangesOnceASecond() throws {
        let timer = try timer("running")
        XCTAssertEqual(
            FocusStatusLook(timer, at: now.addingTimeInterval(0.2)), FocusStatusLook(timer, at: now.addingTimeInterval(0.8)))
        XCTAssertNotEqual(
            FocusStatusLook(timer, at: now.addingTimeInterval(0.2)), FocusStatusLook(timer, at: now.addingTimeInterval(1.2)))
    }

    // MARK: Where the panel opens

    private let screen = CGRect(x: 0, y: 0, width: 1_440, height: 900)

    func testThePanelHangsUnderTheItem() {
        let item = CGRect(x: 900, y: 876, width: 70, height: 24)
        let place = FocusAnswerPlace.find(shown: true, item: item, screen: screen, drawn: true, barAway: false)
        XCTAssertEqual(place, .under(CGPoint(x: 935, y: 876)))
        let frame = FocusAnswerPlace.frame(size: CGSize(width: 360, height: 150), under: CGPoint(x: 935, y: 876), screen: screen)
        XCTAssertEqual(frame, CGRect(x: 755, y: 720, width: 360, height: 150))
        // Near the edge it stays on the screen.
        let edge = FocusAnswerPlace.frame(size: CGSize(width: 360, height: 150), under: CGPoint(x: 1_430, y: 876), screen: screen)
        XCTAssertEqual(edge.maxX, 1_434)
    }

    func testWithoutAnItemThereIsANotification() {
        let item = CGRect(x: 900, y: 876, width: 70, height: 24)
        // Switched off.
        XCTAssertEqual(FocusAnswerPlace.find(shown: false, item: nil, screen: screen, drawn: false, barAway: false), .notification)
        // No room: the system does not draw it, or puts it off the screen.
        XCTAssertEqual(FocusAnswerPlace.find(shown: true, item: item, screen: screen, drawn: false, barAway: false), .notification)
        let off = CGRect(x: -500, y: 876, width: 70, height: 24)
        XCTAssertEqual(FocusAnswerPlace.find(shown: true, item: off, screen: screen, drawn: true, barAway: false), .notification)
        // A full-screen space hides the whole bar, which is not that: the
        // panel hangs from the screen's top.
        let above = CGRect(x: 900, y: 910, width: 70, height: 24)
        XCTAssertEqual(
            FocusAnswerPlace.find(shown: true, item: above, screen: screen, drawn: false, barAway: true),
            .under(CGPoint(x: 935, y: 900)))
    }

    #if os(macOS)
    /// While a run lasts the item keeps its width, so its neighbours do not
    /// move; idle it is a plain square one.
    @MainActor
    func testTheItemKeepsItsWidth() throws {
        XCTAssertEqual(FocusMenuBar.length(FocusStatusLook(try timer("ready"), at: now)), NSStatusItem.squareLength)
        let running = try timer("running")
        let widths = Set([0, 60, 600, 1_100, 1_121].map {
            FocusMenuBar.length(FocusStatusLook(running, at: now.addingTimeInterval($0)))
        })
        XCTAssertEqual(widths.count, 1)
        XCTAssertEqual(widths.first, FocusMenuBar.length(FocusStatusLook(try timer("paused"), at: now)))
        XCTAssertGreaterThan(try XCTUnwrap(widths.first), 50)
        XCTAssertLessThan(try XCTUnwrap(widths.first), 90)
        // Idle it is drawn as the menu bar draws its own.
        XCTAssertEqual(FocusMenuBar.image(FocusStatusLook(try timer("ready"), at: now))?.isTemplate, true)
        XCTAssertEqual(FocusMenuBar.image(FocusStatusLook(running, at: now))?.isTemplate, false)
    }

    func testTheMenuCommandSaysWhatItDoes() throws {
        XCTAssertEqual(FocusCommands.startTitle(try timer("ready")), "Start Focus Timer")
        XCTAssertEqual(FocusCommands.startTitle(try timer("running")), "Pause Focus Timer")
        XCTAssertEqual(FocusCommands.startTitle(try timer("paused")), "Resume Focus Timer")
        XCTAssertEqual(FocusCommands.startTitle(try timer("done")), "Start Break")
        XCTAssertEqual(FocusCommands.startTitle(try timer("breakdone")), "Start Focus")
    }

    /// The face is as wide as it is given in every state and at every text
    /// size: nothing in it asks for more, on the narrowest iPhone (320
    /// points, 18 of margin) or in the popover. Its height is an iPhone's.
    @MainActor
    func testTheFaceFits() throws {
        let was = TextSize.rearranges
        defer { TextSize.rearranges = was; TextSize.follow(.large); TextSize.chosen = 1 }
        func check(phone: Bool, widths: [CGFloat], tallest: CGFloat, _ at: String) throws {
            for state in ["ready", "running", "paused", "done", "breakdone", "settings"] {
                let demo = try XCTUnwrap(FocusDemo.parse(["--demo", "--demo-focus=\(state)"]))
                let focus = FocusModel(store: FocusStore(defaults: nil))
                focus.show(demo.timer(settings: focus.settings, now: Date()))
                for width in widths {
                    var found = CGSize.zero
                    let host = NSHostingView(rootView: FocusFace(focus: focus, editing: demo.editing, phone: phone)
                        .background(GeometryReader { proxy in
                            let _ = found = proxy.size
                            Color.clear
                        })
                        .frame(width: width).fixedSize(horizontal: false, vertical: true))
                    host.frame = CGRect(origin: .zero, size: host.fittingSize)
                    host.layoutSubtreeIfNeeded()
                    XCTAssertGreaterThan(found.width, 0, "\(state) \(at)")
                    XCTAssertLessThanOrEqual(found.width, width + 0.5, "\(state) \(at)")
                    XCTAssertLessThan(host.fittingSize.height, tallest, "\(state) \(at)")
                }
            }
        }
        TextSize.rearranges = true
        for size in DynamicTypeSize.allCases {
            TextSize.follow(size)
            try check(phone: true, widths: [284, 339, 366], tallest: 500, "\(size)")
        }
        TextSize.rearranges = false
        TextSize.follow(.large)
        for scale in TextScale.steps {
            TextSize.chosen = scale
            try check(phone: false, widths: [308], tallest: 500, "\(scale)")
        }
    }

    /// The face as an iPhone shows it, and the Mac's panel, at the default
    /// and the largest text size.
    @MainActor
    func testRenderTheTextSizes() throws {
        guard let directory = ProcessInfo.processInfo.environment["AEGIS_SNAPSHOT_DIR"], !directory.isEmpty else {
            throw XCTSkip("Set AEGIS_SNAPSHOT_DIR to render the focus timer.")
        }
        let out = URL(fileURLWithPath: directory, isDirectory: true)
        let was = TextSize.rearranges
        defer { TextSize.rearranges = was; TextSize.follow(.large); TextSize.chosen = 1 }
        for state in ["ready", "running", "done", "settings"] {
            let demo = try XCTUnwrap(FocusDemo.parse(["--demo", "--demo-focus=\(state)"]))
            let focus = FocusModel(store: FocusStore(defaults: nil))
            focus.show(demo.timer(settings: focus.settings, now: Date()))
            TextSize.rearranges = true
            for (name, size) in [("default", DynamicTypeSize.large), ("largest", .accessibility5)] {
                TextSize.follow(size)
                for screen in [320.0, 402.0] {
                    try Self.write(
                        FocusFace(focus: focus, editing: demo.editing, phone: true).padding(18)
                            .frame(width: screen).background(Theme.deep),
                        to: out.appendingPathComponent("phone-\(Int(screen))-\(name)-\(state).png"))
                }
            }
            TextSize.rearranges = false
            TextSize.follow(.large)
            TextSize.chosen = try XCTUnwrap(TextScale.steps.last)
            try Self.write(
                FocusFace(focus: focus, editing: demo.editing).padding(16).frame(width: 340).background(Theme.deep),
                to: out.appendingPathComponent("mac-largest-\(state).png"))
            if state == "done" {
                try Self.write(FocusAnswerView(focus: focus), to: out.appendingPathComponent("mac-largest-answer.png"))
            }
            TextSize.chosen = 1
        }
    }

    @MainActor
    func testRenderTheFace() throws {
        guard let directory = ProcessInfo.processInfo.environment["AEGIS_SNAPSHOT_DIR"], !directory.isEmpty else {
            throw XCTSkip("Set AEGIS_SNAPSHOT_DIR to render the focus timer.")
        }
        let out = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        for state in ["ready", "running", "paused", "break", "done", "breakdone", "settings"] {
            let focus = FocusModel(store: FocusStore(defaults: nil))
            let demo = try XCTUnwrap(FocusDemo.parse(["--demo", "--demo-focus=\(state)"]))
            focus.show(demo.timer(settings: focus.settings, now: Date()))
            let face = FocusFace(focus: focus, editing: demo.editing).padding(16).frame(width: 340).background(Theme.deep)
            try Self.write(face, to: out.appendingPathComponent("focus-face-\(state).png"))
            if state != "settings" {
                // The menu bar item, on a dark and on a light bar.
                let look = FocusStatusLook(focus.timer, at: Date())
                let image = try XCTUnwrap(FocusMenuBar.image(look))
                let bar = HStack(spacing: 0) {
                    ForEach([Color(white: 0.12), Color(white: 0.93)], id: \.self) { back in
                        HStack(spacing: 4) {
                            Image(nsImage: image)
                            if !look.title.isEmpty { Text(look.title).font(.system(size: 12, weight: .medium)).monospacedDigit() }
                        }
                        .foregroundStyle(look.tint.map { Color(nsColor: FocusMenuBar.ink($0)) } ?? (back == Color(white: 0.12) ? .white : .black))
                        .frame(width: FocusMenuBar.length(look) > 0 ? FocusMenuBar.length(look) : 24, height: 24)
                        .padding(.horizontal, 12)
                        .background(back)
                        .environment(\.colorScheme, back == Color(white: 0.12) ? .dark : .light)
                    }
                }
                try Self.write(bar, to: out.appendingPathComponent("focus-item-\(state).png"))
            }
            if focus.timer.isDone {
                try Self.write(FocusAnswerView(focus: focus), to: out.appendingPathComponent("focus-answer-\(state).png"))
            }
        }
    }

    @MainActor
    static func write<Content: View>(_ view: Content, to url: URL) throws {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, .dark))
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: url)
    }
    #endif
}
