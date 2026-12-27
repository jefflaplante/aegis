import AegisCore
import AegisFocus
import AVFoundation
import Foundation

#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Ties the focus timer to the rest of the app, once, at launch.
@MainActor
enum FocusSetup {
    private static var begun = false
    private static var player: AVAudioPlayer?

    /// Idempotent. In the demo the timer stays inside the app, unless
    /// `--demo-focus` asks for it.
    static func start() {
        guard !begun else { return }
        begun = true
        let focus = FocusModel.shared
        let arguments = ProcessInfo.processInfo.arguments
        let demo = arguments.contains("--demo")
        if demo, let state = FocusDemo.current { focus.show(state.timer(settings: focus.settings, now: Date())) }
        if !demo { FocusSync.shared.begin() }
        #if os(iOS)
        let alerts = FocusAlerts.shared
        if !demo || FocusDemo.current != nil {
            let activity = FocusActivityController(defaults: focus.store.defaults)
            if !demo {
                activity.onPushed = { FocusSync.shared.glimpsed($0) }
                activity.onToken = { FocusSync.shared.token(starts: $0, $1) }
            }
            // What a push made of it, before the app writes its own.
            activity.follow()
            focus.attach(activity)
            focus.attach(alerts)
        }
        // The alarm or the notification makes the sound. With neither
        // allowed, the app does while it is in front.
        focus.onDone = { [weak focus] _ in
            guard let focus, focus.rings, focus.settings.sound, !alerts.armed, UIApplication.shared.applicationState == .active else { return }
            playEnd()
        }
        let back = UIApplication.willEnterForegroundNotification
        NotificationCenter.default.addObserver(forName: back, object: nil, queue: .main) { _ in
            Task { @MainActor in FocusModel.shared.refresh() }
        }
        #else
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in FocusModel.shared.refresh() }
        }
        #endif
    }

    /// Three soft notes, rising.
    static func playEnd() {
        guard let made = try? AVAudioPlayer(data: ReplyCue.wav([.init(660, 0.14), .init(880, 0.14), .init(1_320, 0.3)])) else { return }
        // Kept, or it would stop as it starts.
        player = made
        made.play()
    }
}

/// `--demo-focus=running` (with `--demo`): the timer in that state, with
/// its face open, for screenshots. States: ready, running, paused, break,
/// done, breakdone, ending (a few seconds left), settings (the gear's page).
/// `--demo-focus=running,closed` leaves the face closed. Nothing is kept.
struct FocusDemo: Equatable {
    enum State: String { case ready, running, paused, `break`, done, breakdone, ending, settings }

    var state: State
    var open: Bool
    var editing: Bool { state == .settings }

    static let current = parse(ProcessInfo.processInfo.arguments)

    static func parse(_ arguments: [String]) -> FocusDemo? {
        guard arguments.contains("--demo"),
              let flag = arguments.first(where: { $0 == "--demo-focus" || $0.hasPrefix("--demo-focus=") }) else { return nil }
        let words = flag.dropFirst("--demo-focus=".count).split(separator: ",").map(String.init)
        return FocusDemo(
            state: words.lazy.compactMap(State.init(rawValue:)).first ?? .ready, open: !words.contains("closed"))
    }

    /// Reached by the timer's own actions, from a morning's work: one focus
    /// completed, the second in hand.
    func timer(settings: FocusSettings, now: Date) -> FocusTimer {
        var timer = FocusTimer(settings: settings)
        guard state != .ready, state != .settings else { return timer }
        func run(endingAt end: Date) { timer.start(at: end.addingTimeInterval(-timer.length)) }
        func finish(at end: Date) {
            run(endingAt: end)
            timer.settle(at: end)
        }
        finish(at: now.addingTimeInterval(-1_800))
        timer.stop(at: now.addingTimeInterval(-1_800), settings: settings)
        switch state {
        case .ready, .settings: break
        case .running: run(endingAt: now.addingTimeInterval(1_122))
        case .paused:
            run(endingAt: now.addingTimeInterval(1_122))
            timer.pause(at: now)
        case .ending: run(endingAt: now.addingTimeInterval(20))
        case .done: finish(at: now)
        case .break, .breakdone:
            finish(at: now.addingTimeInterval(-300))
            timer.skip(at: now.addingTimeInterval(-300), settings: settings)
            if state == .break { run(endingAt: now.addingTimeInterval(200)) } else { finish(at: now) }
        }
        return timer
    }
}
