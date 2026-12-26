import AegisWatchKit
import SwiftUI

@main
struct AegisHealthWatchApp: App {
    // Opens the workout the iPhone asks for when a Training session starts.
    @WKApplicationDelegateAdaptor(WatchAppDelegate.self) private var delegate

    init() {
        WatchWorkout.shared.onStarted = { LiftActionButton.arm() }
    }

    var body: some Scene {
        WindowGroup {
            WatchTrainingView()
        }
    }
}
