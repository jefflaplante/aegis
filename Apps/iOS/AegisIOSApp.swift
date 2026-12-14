import AegisKit
import SwiftUI

@main
struct AegisIOSApp: App {
    /// Held, not watched: a scene that watches the model is built again
    /// for everything the model says, and the window then goes over all of
    /// its views (see `RootView`). The views that follow the model watch
    /// it themselves.
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
        }
    }
}
