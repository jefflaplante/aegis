import AegisKit
import SwiftUI

@main
struct AegisIOSApp: App {
    /// Held, not watched: a scene that watches the model is built again
    /// for everything the model says, and the window then goes over all of
    /// its views (see `RootView`). The views that follow the model watch
    /// it themselves.
    @State private var model = AppModel()
    /// For the Home Screen quick action ("Log food"), which a SwiftUI app
    /// hears of only through a scene delegate.
    @UIApplicationDelegateAdaptor(AegisAppDelegate.self) private var appDelegate

    init() {
        // Before anything else: the system may have started the app in
        // the background because the health store changed, and delivers
        // that wake only to observers that are already in place.
        HealthSync.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
        }
    }
}
