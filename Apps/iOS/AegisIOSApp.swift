import AegisKit
import SwiftUI

@main
struct AegisIOSApp: App {
    /// For the Home Screen quick action ("Log food"), which a SwiftUI app
    /// hears of only through a scene delegate.
    @UIApplicationDelegateAdaptor(AegisAppDelegate.self) private var appDelegate

    init() {
        // Before anything else. The system may have started the app in the
        // background because the health store changed, and delivers that
        // wake only to observers that are already in place. The app model is
        // made here once and held, not watched: a scene that watches the model is
        // built again for everything the model says (see `RootView`).
        AegisLaunch.start()
    }

    var body: some Scene {
        WindowGroup {
            AegisRoot()
        }
    }
}
