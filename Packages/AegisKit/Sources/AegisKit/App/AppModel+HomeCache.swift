import AegisCore
import Foundation

/// The last home screen this identity saw, kept for the next launch
/// (`HomeCacheWriter`). Scoped per identity like the rest of its state
/// (AppModel+Identity): another gateway or token has its own file.
extension AppModel {
    /// The home screen changed (an op was applied): it is written once the
    /// ops pause, off the main thread.
    func homeCacheChanged(_ state: SurfaceState) {
        homeCache.schedule(HomeCacheSnapshot(widgets: state.widgets, pages: state.pages), identity: identity)
    }

    /// The home screen kept for the loaded identity, as a surface to show
    /// until the gateway sends the current one. Empty when nothing is
    /// kept, or `showing` is false (a member without a home screen).
    func cachedHome(showing: Bool) -> SurfaceState {
        // Read even when it is not shown, so a home screen kept in the
        // defaults by an earlier version moves to its file either way.
        let kept = homeCache.load(
            identity: identity, legacyWidgets: scoped(Self.homeCacheKey), legacyPages: scoped(Self.homePagesCacheKey),
            moving: !ProcessInfo.processInfo.arguments.contains("--demo"))
        var cached = SurfaceState()
        if showing, let op = kept?.op { cached.apply(op) }
        return cached
    }

    /// Forgets the cached home screen of the loaded identity.
    func clearHomeCache() {
        homeCache.clear(identity: identity)
    }
}
