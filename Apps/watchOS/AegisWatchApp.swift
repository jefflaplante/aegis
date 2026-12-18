import AegisWatchKit
import SwiftUI

@main
struct AegisWatchApp: App {
    // Opens the workout the iPhone asks for when a Training session starts.
    @WKApplicationDelegateAdaptor(WatchAppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup {
            WatchRootView()
        }
    }
}
