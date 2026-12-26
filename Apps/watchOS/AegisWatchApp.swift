import AegisWatchKit
import AegisWatchRemote
import SwiftUI

@main
struct AegisWatchApp: App {
    // Opens the workout the iPhone asks for when a Training session starts.
    @WKApplicationDelegateAdaptor(WatchAppDelegate.self) private var delegate

    init() {
        WatchWorkout.shared.onStarted = { LiftActionButton.arm() }
    }

    var body: some Scene {
        WindowGroup {
            WatchRootView()
        }
    }
}
