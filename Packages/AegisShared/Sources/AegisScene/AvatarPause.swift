import AegisDesign
import SwiftUI

#if os(macOS)
import AppKit
#endif

/// Stops the avatar drawing while nobody can see its window (see
/// `WindowInViewWatch`, which must be applied outside this). The avatar goes
/// on from where it stopped (see `CoreClock`).
public struct AvatarPause: ViewModifier {
    @Environment(\.windowInView) private var windowInView

    public init() {}

    public func body(content: Content) -> some View {
        content.environment(\.coreViewPaused, !windowInView)
    }
}

/// Sets `windowInView` for everything in a window: false on the iPhone and
/// iPad while the app is in the background, on the Mac while the window is
/// in the Dock, on another Space, wholly covered, or the app is hidden.
/// The one signal for work nobody would see: the avatar's drawing, camera
/// pictures, a camera's live stream.
///
/// The state is kept here and not in the view this is applied to, so a
/// window coming back into view redraws what reads the value and nothing
/// else.
///
/// It sets `windowFocused` as well: whether the window is also the one
/// being used. That is for what should not go on beside other work, the
/// flipping and the sound of a split-flap board.
public struct WindowInViewWatch: ViewModifier {
    #if os(macOS)
    @State private var windowInView = true
    @State private var windowFocused = true
    #else
    @Environment(\.scenePhase) private var scenePhase
    #endif

    public init() {}

    public func body(content: Content) -> some View {
        #if os(macOS)
        content
            .environment(\.windowInView, windowInView)
            .environment(\.windowFocused, windowInView && windowFocused)
            .background(WindowInView(report: { windowInView = $0 }, focus: { windowFocused = $0 }))
        #else
        // Inactive is still on the display (the app switcher, a sheet of
        // the system's over the app): only the background counts.
        content
            .environment(\.windowInView, scenePhase != .background)
            .environment(\.windowFocused, scenePhase == .active)
        #endif
    }
}

private struct WindowInViewKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// Whether the user can see the window a view is in (see
    /// `WindowInViewWatch`). True where nothing set it: the conversation
    /// under the menu bar item, a view with no window.
    public var windowInView: Bool {
        get { self[WindowInViewKey.self] }
        set { self[WindowInViewKey.self] = newValue }
    }
}

private struct WindowFocusedKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// Whether the window a view is in is the one in use: on the Mac the
    /// app is in front and the window is its main or key window, on the
    /// iPhone and iPad the app is active. Never true where `windowInView`
    /// is false. True where nothing set it.
    public var windowFocused: Bool {
        get { self[WindowFocusedKey.self] }
        set { self[WindowFocusedKey.self] = newValue }
    }
}

/// Puts what is under the canvas out of view: the home screen stays in the
/// window with the canvas drawn over it.
public struct CoveredByCanvas: ViewModifier {
    let covered: Bool
    @Environment(\.windowInView) private var windowInView
    @Environment(\.windowFocused) private var windowFocused

    public init(covered: Bool) {
        self.covered = covered
    }

    public func body(content: Content) -> some View {
        content
            .environment(\.windowInView, windowInView && !covered)
            .environment(\.windowFocused, windowFocused && !covered)
    }
}

/// Whether the app is showing a view to the user, for work that should
/// stop when it is not (camera pictures, a live stream).
public enum AppShowing {
    public static func now(windowInView: Bool, scenePhase: ScenePhase) -> Bool {
        #if os(macOS)
        // A Mac window that is not in front is still on a display; one in
        // the Dock, on another Space or wholly covered is not.
        return windowInView && scenePhase != .background
        #else
        return windowInView && scenePhase == .active
        #endif
    }
}

#if os(macOS)
/// Tells whether the window it is in can be seen, and again whenever that
/// changes. A view with no window yet reports nothing.
private struct WindowInView: NSViewRepresentable {
    let report: (Bool) -> Void
    /// Told whether the window is the one in use.
    let focus: (Bool) -> Void

    func makeNSView(context: Context) -> Probe {
        let probe = Probe()
        probe.report = report
        probe.focus = focus
        return probe
    }

    func updateNSView(_ probe: Probe, context: Context) {
        probe.report = report
        probe.focus = focus
    }

    final class Probe: NSView {
        var report: ((Bool) -> Void)?
        var focus: ((Bool) -> Void)?
        private var watching: [NSObjectProtocol] = []
        private var reported: Bool?
        private var focused: Bool?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopWatching()
            guard let window else { return }
            let center = NotificationCenter.default
            let names = [
                NSWindow.didChangeOcclusionStateNotification,
                NSWindow.didMiniaturizeNotification,
                NSWindow.didDeminiaturizeNotification,
            ]
            for name in names {
                watching.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.look() }
                })
            }
            // In use: the app in front and this its main or key window.
            let windowNames = [
                NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
                NSWindow.didBecomeMainNotification, NSWindow.didResignMainNotification,
            ]
            for name in windowNames {
                watching.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.look() }
                })
            }
            for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
                watching.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.look() }
                })
            }
            // This is called while the views are being laid out, where
            // state must not change: look on the next turn of the run loop.
            DispatchQueue.main.async { [weak self] in self?.look() }
        }

        private func look() {
            guard let window else { return }
            // A covered window, one on another Space and one of a hidden
            // app all lose `.visible`; one going into the Dock is asked
            // about as well, because its picture there is not a view.
            let inView = window.occlusionState.contains(.visible) && !window.isMiniaturized
            let inUse = NSApp.isActive && (window.isKeyWindow || window.isMainWindow)
            if inUse != focused {
                focused = inUse
                focus?(inUse)
            }
            guard inView != reported else { return }
            reported = inView
            report?(inView)
        }

        private func stopWatching() {
            for token in watching { NotificationCenter.default.removeObserver(token) }
            watching = []
        }

        deinit {
            for token in watching { NotificationCenter.default.removeObserver(token) }
        }
    }
}
#endif
