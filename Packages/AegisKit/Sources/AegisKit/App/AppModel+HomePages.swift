import AegisCore
import Foundation
import SwiftUI

/// Home pages on this device (see `HomePages` in AegisCore).
///
/// The gateway owns the page list and which page each tile is on. Which
/// page is in view is this device's own business: it is saved here by page
/// id and never sent. Moving a tile to another page sends `surface_place`;
/// the tile is shown on its new page at once and goes back if the gateway
/// does not confirm the move.
extension AppModel {
    static let homePageKey = "aegis.home.page.v1"
    static let homePagesCacheKey = "aegis.home.pages.cache.v1"

    /// The home screen page by page, as it is shown now.
    var homeBoard: [HomePageTiles] {
        HomePages.board(homeTiles, pages: home.pages, moving: homeMoves.pending)
    }

    /// The page in view: the one last shown here, or the first page.
    var homePageInView: HomePage {
        HomePages.inView(homePageID, pages: home.pages)
    }

    /// The pages' names in order (the View menu on the Mac lists them).
    public var homePageNames: [String] {
        HomePages.normalized(home.pages).map(\.name)
    }

    /// How many pages the digit keys reach (Option-Command-1 to 9). The
    /// View menu on the Mac lists every page and gives these a key.
    public static var homePageDigitKeys: Int { HomePages.keyed }

    /// Whether the page keys do anything now: there is more than one page,
    /// and neither Config nor a sheet is open (like Tab for the canvas).
    public var homePageKeysActive: Bool {
        memberAccess.homePages && HomePages.normalized(home.pages).count > 1 && !showSettings && statusSheet == nil
    }

    /// Option-Command-1 to 9, and the View menu for any page. A page that
    /// does not exist is ignored.
    public func showHomePage(number: Int) {
        guard homePageKeysActive, let page = HomePages.page(number: number, in: home.pages) else { return }
        showHomePage(page.id)
    }

    /// Option-Command-Right (+1) and Left (-1). Nothing past either end.
    public func stepHomePage(by delta: Int) {
        guard homePageKeysActive,
              let page = HomePages.step(from: homePageID, by: delta, in: home.pages)
        else { return }
        showHomePage(page.id)
    }

    /// Shows the page with this id (the strip, a swipe, the keys) and
    /// remembers it on this device.
    func showHomePage(_ id: String) {
        guard homePageID != id, HomePages.normalized(home.pages).contains(where: { $0.id == id }) else { return }
        homePageID = id
        // The demo's pages are not this device's: it does not replace the
        // page saved for the gateway.
        if !demoMode { UserDefaults.standard.set(id, forKey: scoped(Self.homePageKey)) }
    }

    // MARK: Moving a tile to another page

    /// Whether a tile's "Move to page" menu is offered: more than one page,
    /// a live connection (or the demo), and not on a wall display.
    var canMoveHomeTiles: Bool {
        guard memberAccess.homePages, HomePages.normalized(home.pages).count > 1, !kiosk else { return false }
        return demoMode || (connection == .online && gateway != nil)
    }

    func moveHomeTile(_ id: String, toPage page: String) {
        guard canMoveHomeTiles, HomePages.normalized(home.pages).contains(where: { $0.id == page }) else { return }
        if demoMode {
            guard var entry = HomePages.placement(of: id, on: page, widgets: home.widgets, pages: home.pages)
            else { return }
            // Placed by hand, as the gateway records it.
            if homePlacedByGateway { entry.overridden = Array(Set(entry.overridden ?? []).union(["page", "order"])).sorted() }
            withAnimation(.easeInOut(duration: 0.25)) { putHomeTileLocally(entry) }
            dropFromHomeOrder(id)
            return
        }
        guard let gateway else { return }
        withAnimation(.easeInOut(duration: 0.25)) { homeMoves.begin(id, to: page) }
        Task { [weak self] in
            do {
                try await gateway.send(SurfacePlaceOut(widgetID: id, page: page))
                try? await Task.sleep(nanoseconds: UInt64(Self.homeConfirmWindow * 1_000_000_000))
            } catch {
                // Not sent: the tile goes back now.
            }
            guard let self else { return }
            withAnimation(.easeInOut(duration: 0.25)) { self.homeMoves.expire(id, to: page) }
        }
    }

    /// A moved tile goes to the end of its new page, so this device's drag
    /// order must not pull it back up. Done once the gateway confirms the
    /// move: a move that is rolled back keeps the user's order. The demo
    /// does not touch the saved order.
    private func dropFromHomeOrder(_ id: String) {
        guard homeOrder.contains(id) else { return }
        homeOrder.removeAll { $0 == id }
        guard !demoMode else { return }
        if homeOrder.isEmpty {
            UserDefaults.standard.removeObject(forKey: scoped(Self.homeOrderKey))
        } else {
            UserDefaults.standard.set(homeOrder, forKey: scoped(Self.homeOrderKey))
        }
    }

    /// The gateway changed the home screen: moves it answered are settled,
    /// and a tile on a page this device has not heard of asks for the home
    /// screen again (once per such page).
    func homePagesChanged(by op: SurfaceOp) {
        homeReordersChanged(by: op)
        // Written only when a move was settled: a write says the model changed.
        var moves = homeMoves
        let confirmed = moves.settle(by: op)
        if moves != homeMoves { withAnimation(.easeInOut(duration: 0.25)) { homeMoves = moves } }
        for id in confirmed { dropFromHomeOrder(id) }
        guard homePageResync.needsSync(widgets: home.widgets, pages: home.pages) else { return }
        Task { [gateway] in try? await gateway?.send(SurfaceSyncOut(sessionKey: nil, scope: HomeBoard.slot)) }
    }
}
