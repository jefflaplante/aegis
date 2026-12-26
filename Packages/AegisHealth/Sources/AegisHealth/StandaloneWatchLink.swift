#if os(iOS)
import AegisCore
import Foundation
import WatchConnectivity

/// Standalone's one word to the watch: the mode, in the application
/// context, so the watch shows only the Training session's screens. Conduit
/// mode's `WatchRelay` says `conduit` the same way.
final class StandaloneWatchLink: NSObject, WCSessionDelegate {
    static let shared = StandaloneWatchLink()

    func start() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        guard activationState == .activated else { return }
        try? session.updateApplicationContext([WatchLink.modeKey: "standalone"])
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }
}
#endif
