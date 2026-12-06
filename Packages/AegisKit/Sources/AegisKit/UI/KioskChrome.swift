import SwiftUI

#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

/// What the system shows around the app in kiosk mode: nothing. On the Mac
/// the window goes full screen (which hides its buttons, the menu bar and
/// the Dock), the pointer hides until it is moved, and the display is kept
/// awake. On iPad and iPhone the status bar and home indicator hide and the
/// screen stays on. Leaving kiosk mode undoes all of it.
///
/// This does not lock the device to the app. For that, use Guided Access on
/// iPad (Settings > Accessibility) or a dedicated account on the Mac.
struct KioskChrome: ViewModifier {
    let active: Bool

    #if os(macOS)
    @State private var awake: NSObjectProtocol?
    #endif

    func body(content: Content) -> some View {
        content
            #if os(iOS)
            .statusBarHidden(active)
            .persistentSystemOverlays(active ? .hidden : .automatic)
            #endif
            .onAppear { apply(active) }
            .onChange(of: active) { apply(active) }
    }

    private func apply(_ on: Bool) {
        #if os(macOS)
        // The window may not exist yet on the first pass at launch.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) ?? NSApp.mainWindow else { return }
            let full = window.styleMask.contains(.fullScreen)
            if on != full { window.toggleFullScreen(nil) }
            if on { NSCursor.setHiddenUntilMouseMoves(true) }
        }
        if on, awake == nil {
            awake = ProcessInfo.processInfo.beginActivity(
                options: [.idleDisplaySleepDisabled, .idleSystemSleepDisabled],
                reason: "Aegis is showing as a wall display")
        } else if !on, let token = awake {
            ProcessInfo.processInfo.endActivity(token)
            awake = nil
        }
        #elseif os(iOS)
        UIApplication.shared.isIdleTimerDisabled = on
        #endif
    }
}
