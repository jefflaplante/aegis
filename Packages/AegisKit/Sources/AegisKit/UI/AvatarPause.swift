import AegisDesign
import SwiftUI

#if os(macOS)
import AppKit
#endif

/// Stops the avatar drawing while nobody can see it: on the iPhone and iPad
/// while the app is in the background, on the Mac while its window is in
/// the Dock, on another Space, wholly covered, or the app is hidden. The
/// avatar goes on from where it stopped (see `CoreClock`).
///
/// The state is kept here and not in the view this is applied to, so a
/// window coming back into view redraws the avatar and nothing else.
struct AvatarPause: ViewModifier {
    #if os(macOS)
    @State private var windowInView = true
    #else
    @Environment(\.scenePhase) private var scenePhase
    #endif

    func body(content: Content) -> some View {
        #if os(macOS)
        content
            .environment(\.coreViewPaused, !windowInView)
            .background(WindowInView { windowInView = $0 })
        #else
        // Inactive is still on the display (the app switcher, a sheet of
        // the system's over the app): only the background stops it.
        content.environment(\.coreViewPaused, scenePhase == .background)
        #endif
    }
}

#if os(macOS)
/// Tells whether the window it is in can be seen, and again whenever that
/// changes. A view with no window yet reports nothing.
private struct WindowInView: NSViewRepresentable {
    let report: (Bool) -> Void

    func makeNSView(context: Context) -> Probe {
        let probe = Probe()
        probe.report = report
        return probe
    }

    func updateNSView(_ probe: Probe, context: Context) {
        probe.report = report
    }

    final class Probe: NSView {
        var report: ((Bool) -> Void)?
        private var watching: [NSObjectProtocol] = []
        private var reported: Bool?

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
