import AegisCore
import SwiftUI

// Refreshing the home tiles (AegisCore/TileRefresh.swift). Command-R on
// the Mac and a pull on the home screen of an iPhone or iPad ask the
// gateway to draw the plugin tiles of the page in view again now;
// Shift-Command-R asks for every page, and Refresh in a plugin tile's own
// menu for that plugin's tiles. The gateway sends the tiles that
// changed and then says how many it drew, which the home screen shows for
// a few seconds.

extension AppModel {
    /// Whether the gateway draws tiles again when asked.
    var tileRefreshOffered: Bool {
        !demoMode && TileRefresh.available(supports: gatewaySupports)
    }

    /// Command-R, and Shift-Command-R for every page. The display is
    /// redrawn too, as the key always did: views rebuilt, images fetched
    /// again and the gateway asked for both surfaces.
    public func refreshTiles(allPages: Bool = false) {
        refreshDisplay()
        _ = requestTileRefresh(page: allPages ? nil : homePageInView.id)
    }

    /// Whether the menu of the home tile `id` has Refresh: a plugin draws
    /// it, and the gateway can be asked.
    func canRefreshTile(_ id: String) -> Bool {
        tileRefreshOffered && connection == .online && TileRefresh.plugin(ofTile: id) != nil
    }

    /// Refresh in a tile's menu.
    func refreshTile(_ id: String, title: String) {
        guard TileRefresh.plugin(ofTile: id) != nil else { return }
        _ = requestTileRefresh(page: nil, tile: (id, title))
    }

    /// A pull on the home page `page`. Returns when the gateway has
    /// answered or the wait is given up, so the pull's spinner stays that
    /// long. The views are left as they are: rebuilding them would take
    /// the page out from under the finger.
    func pullTileRefresh(page: String) async {
        if connection == .online, !demoMode {
            Task { [gateway] in try? await gateway?.send(SurfaceSyncOut(sessionKey: nil, scope: HomeBoard.slot)) }
        }
        guard let requestID = requestTileRefresh(page: page) else {
            // Nothing is waited for: long enough to see the spinner.
            try? await Task.sleep(nanoseconds: 600_000_000)
            return
        }
        await withCheckedContinuation { waiter in
            // Answered already (it cannot be, on the main actor, but the
            // check costs nothing): do not wait for what will not come.
            guard tileRefresh.waiting?.requestID == requestID else { return waiter.resume() }
            tileRefreshWaiters[requestID, default: []].append(waiter)
        }
    }

    /// Sends the request and returns its id, or says why not and returns
    /// nil. With one already out, nothing is sent and its id is returned.
    private func requestTileRefresh(page: String?, tile: (id: String, title: String)? = nil) -> String? {
        if let out = tileRefresh.waiting { return out.requestID }
        guard !demoMode else { return nil }
        guard connection == .online, let gateway else {
            showRefreshNote("Not connected. Tiles refresh when the gateway is back", failed: true)
            return nil
        }
        // An older gateway, or a member with no plugin tiles: the surfaces
        // were asked for again, which is all there is to do.
        guard tileRefreshOffered else { return nil }
        // A member's home has no pages to name.
        let page = memberAccess.homePages ? page : nil
        let scope: TileRefresh.Scope = if let tile {
            .tile(id: tile.id, title: tile.title)
        } else {
            page == nil ? .everyPage : .page
        }
        let plugin = tile.flatMap { TileRefresh.plugin(ofTile: $0.id) }
        let requestID = "rf_\(UUID().uuidString.lowercased())"
        guard tileRefresh.begin(requestID: requestID, scope: scope) else { return nil }
        Task { try? await gateway.send(SurfaceRefreshOut(page: page, plugin: plugin, requestID: requestID)) }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(TileRefresh.patience * 1_000_000_000))
            guard let self, self.tileRefresh.giveUp(requestID: requestID) else { return }
            self.tileRefreshEnded(requestID)
        }
        return requestID
    }

    /// The gateway's answer to `surface_refresh`.
    func handleSurfaceRefreshed(_ answer: SurfaceRefreshedIn) {
        guard tileRefresh.finish(answer) else { return }
        tileRefreshEnded(answer.requestID)
    }

    /// The connection went away: a request that was out gets no answer.
    func tileRefreshLostConnection() {
        guard let out = tileRefresh.waiting, tileRefresh.giveUp(requestID: out.requestID) else { return }
        tileRefreshEnded(out.requestID)
    }

    private func showRefreshNote(_ text: String, failed: Bool) {
        tileRefresh.note(text, failed: failed)
        scheduleRefreshOutcomeExpiry()
    }

    /// Lets the pulls go and takes the outcome off the screen after a
    /// while.
    private func tileRefreshEnded(_ requestID: String) {
        for waiter in tileRefreshWaiters.removeValue(forKey: requestID) ?? [] { waiter.resume() }
        scheduleRefreshOutcomeExpiry()
    }

    private func scheduleRefreshOutcomeExpiry() {
        guard let shown = tileRefresh.outcome else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(TileRefresh.outcomeShown * 1_000_000_000))
            guard let self else { return }
            withAnimation(.easeInOut(duration: 0.2)) { self.tileRefresh.clear(shown) }
        }
    }
}
