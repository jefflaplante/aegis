import AegisHealth
import SwiftUI

@main
struct AegisHealthApp: App {
    /// For the Home Screen quick action and the buttons on reminders.
    @UIApplicationDelegateAdaptor(HealthAppDelegate.self) private var appDelegate

    init() {
        // Before anything else: the system may have started the app in the
        // background because Apple Health changed.
        HealthLaunch.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            AegisHealthRoot()
        }
    }
}
