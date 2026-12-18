import AegisCore
import Foundation
import SwiftUI

/// A closed tile that can still be brought back.
struct HomeUndo: Equatable {
    var id: String
    var title: String
    /// The tile refreshes on a schedule, so it comes back by itself.
    var returns: Bool
}

/// Closing home tiles from the device, without an agent turn.
///
/// The x on a tile hides it at once and offers Undo for a few seconds.
/// After that the close is carried out. For a tile the gateway holds,
/// `surface_dismiss` is sent: a tile with a refresh schedule keeps it and
/// stays hidden, on every device, until its next refresh; a tile without
/// one is removed. A built-in tile is also remembered as closed on this
/// device, so its empty placeholder stays away until the agent puts
/// something in it.
extension AppModel {
    static let homeDismissedKey = "aegis.home.dismissed.v1"
    static let homeAddedKey = "aegis.home.added.v1"
    static let homeCollapsedKey = "aegis.home.collapsed.v1"
    static let homeOrderKey = "aegis.home.order.v1"
    static let sharedTileHidesKey = "aegis.home.sharedHidden.v1"
    static let homeUndoWindow: TimeInterval = 6
    /// How long a sent close may go unconfirmed before the tile is shown
    /// again (a gateway from before `surface_dismiss` ignores the frame).
    static let homeConfirmWindow: TimeInterval = 10

    /// The tiles on the home screen right now.
    var homeTiles: [HomeTile] {
        // A member's home has no built-in placeholders, and shared tiles
        // the member closed here stay away until the owner changes them.
        let member = memberAccess.isMember
        let hiddenShared = member ? sharedTileHides.hiddenIDs(in: home.widgets) : []
        return HomeBoard.arranged(
            HomeBoard.tiles(
                widgets: HomeBoard.merged(home: home.widgets, session: surface.widgets),
                closing: homeClosing.union(homeAwaiting).union(hiddenShared),
                dismissedBuiltIns: homeDismissedBuiltIns, placeholders: !member,
                added: member ? [] : homeAddedTiles),
            order: homeOrder)
    }

    /// Whether a home tile is one the owner shares with this member: shown
    /// read-only. Never for the owner's own connection.
    func isSharedHomeTile(_ tile: HomeTile) -> Bool {
        memberAccess.isMember && MemberHome.isShared(tile.widget, id: tile.id)
    }

    // MARK: Folding and arranging (this device only, no gateway involved)

    /// Folds a tile down to its title bar, or opens it again.
    func toggleHomeTile(_ id: String) {
        withAnimation(.easeInOut(duration: 0.22)) {
            if homeCollapsed.contains(id) { homeCollapsed.remove(id) } else { homeCollapsed.insert(id) }
        }
        UserDefaults.standard.set(Array(homeCollapsed).sorted(), forKey: scoped(Self.homeCollapsedKey))
    }

    /// Puts the dragged tile where `target` is. From then on this device
    /// shows the tiles in the user's order, not the agent's.
    func moveHomeTile(_ id: String, onto target: String) {
        let shown = homeTiles.map(\.id)
        let next = HomeBoard.moved(shown, id: id, onto: target)
        guard next != shown else { return }
        withAnimation(.easeInOut(duration: 0.25)) { homeOrder = next }
        UserDefaults.standard.set(next, forKey: scoped(Self.homeOrderKey))
    }

    /// Back to the order the agent gave the tiles.
    func resetHomeOrder() {
        withAnimation(.easeInOut(duration: 0.25)) { homeOrder = [] }
        UserDefaults.standard.removeObject(forKey: scoped(Self.homeOrderKey))
    }

    func closeHomeTile(_ tile: HomeTile) {
        guard HomeBoard.canDismiss(tile), !homeClosing.contains(tile.id) else { return }
        if isSharedHomeTile(tile) {
            closeSharedTile(tile)
            return
        }
        withAnimation(.easeInOut(duration: 0.2)) {
            homeClosing.insert(tile.id)
            homeUndo = HomeUndo(
                id: tile.id, title: tile.title,
                returns: !(tile.widget?.refresh?.every ?? "").isEmpty)
        }
        let id = tile.id
        let builtIn = tile.builtIn
        homeCloseTimers[id]?.cancel()
        homeCloseTimers[id] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.homeUndoWindow * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.carryOutClose(id: id, builtIn: builtIn)
        }
    }

    func undoHomeClose() {
        guard let undo = homeUndo else { return }
        if sharedTileHides.hidden[undo.id] != nil {
            homeCloseTimers.removeValue(forKey: undo.id)?.cancel()
            withAnimation(.easeInOut(duration: 0.2)) {
                sharedTileHides.unhide(undo.id)
                homeUndo = nil
            }
            saveSharedTileHides()
            return
        }
        homeCloseTimers.removeValue(forKey: undo.id)?.cancel()
        withAnimation(.easeInOut(duration: 0.2)) {
            homeClosing.remove(undo.id)
            homeUndo = nil
        }
    }

    /// Puts a tile the app ships but does not show by default on the
    /// current page of the home screen, on this device.
    func addHomeTile(_ id: String) {
        guard HomeBoard.isAddable(id) else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            homeAddedTiles.insert(id)
            homeDismissedBuiltIns.remove(id)
        }
        UserDefaults.standard.set(Array(homeAddedTiles).sorted(), forKey: scoped(Self.homeAddedKey))
        UserDefaults.standard.set(Array(homeDismissedBuiltIns).sorted(), forKey: scoped(Self.homeDismissedKey))
    }

    /// Shows the built-in tiles closed on this device again.
    func restoreDismissedHomeTiles() {
        withAnimation(.easeInOut(duration: 0.2)) { homeDismissedBuiltIns = [] }
        UserDefaults.standard.removeObject(forKey: scoped(Self.homeDismissedKey))
    }

    private func carryOutClose(id: String, builtIn: Bool) {
        homeCloseTimers.removeValue(forKey: id)
        if homeUndo?.id == id { withAnimation(.easeInOut(duration: 0.2)) { homeUndo = nil } }
        guard homeClosing.contains(id) else { return }

        if HomeBoard.isAddable(id) {
            // Closed, it is no longer added; one the gateway placed stays
            // away like any closed built-in.
            homeAddedTiles.remove(id)
            UserDefaults.standard.set(Array(homeAddedTiles).sorted(), forKey: scoped(Self.homeAddedKey))
        }
        if builtIn {
            homeDismissedBuiltIns.insert(id)
            UserDefaults.standard.set(Array(homeDismissedBuiltIns).sorted(), forKey: scoped(Self.homeDismissedKey))
        }
        let heldByGateway = HomeBoard.heldByGateway(id, widgets: home.widgets)
        guard heldByGateway else {
            // An empty built-in tile: closing it is this device's business.
            homeClosing.remove(id)
            return
        }
        if demoMode {
            removeHomeTileLocally(id)
            homeClosing.remove(id)
            return
        }
        guard connection == .online, let gateway else {
            // Nothing to send it with: the tile comes back, which is the truth.
            withAnimation(.easeInOut(duration: 0.2)) { _ = homeClosing.remove(id) }
            return
        }
        homeAwaiting.insert(id)
        homeClosing.remove(id)
        Task { [weak self] in
            try? await gateway.send(SurfaceDismissOut(widgetID: id))
            try? await Task.sleep(nanoseconds: UInt64(Self.homeConfirmWindow * 1_000_000_000))
            guard let self, self.homeAwaiting.contains(id) else { return }
            withAnimation(.easeInOut(duration: 0.2)) { _ = self.homeAwaiting.remove(id) }
        }
    }

    /// A shared tile is the owner's: the gateway refuses to close it
    /// (`read_only`) and asks for it to be hidden on the device instead.
    /// It comes back when the owner changes it.
    private func closeSharedTile(_ tile: HomeTile) {
        guard let widget = tile.widget else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            sharedTileHides.hide(widget)
            homeUndo = HomeUndo(id: tile.id, title: tile.title, returns: true)
        }
        saveSharedTileHides()
        let id = tile.id
        homeCloseTimers[id]?.cancel()
        homeCloseTimers[id] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.homeUndoWindow * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.homeCloseTimers.removeValue(forKey: id)
            if self.homeUndo?.id == id { withAnimation(.easeInOut(duration: 0.2)) { self.homeUndo = nil } }
        }
    }

    /// The home screen changed: closed shared tiles that are gone or have
    /// changed since are forgotten.
    func sharedTilesChanged() {
        guard memberAccess.isMember, sharedTileHides.prune(home.widgets) else { return }
        saveSharedTileHides()
    }

    private func saveSharedTileHides() {
        if sharedTileHides.hidden.isEmpty {
            UserDefaults.standard.removeObject(forKey: scoped(Self.sharedTileHidesKey))
        } else {
            UserDefaults.standard.set(sharedTileHides.hidden, forKey: scoped(Self.sharedTileHidesKey))
        }
    }

    /// The gateway changed the home screen: a close it confirmed, or a tile
    /// it put back, no longer needs hiding here.
    func homeTilesChanged(by op: SurfaceOp) {
        switch op.op {
        case "snapshot", "widget.clear":
            homeAwaiting = []
        case "widget.remove":
            if let id = op.widgetID { homeAwaiting.remove(id) }
        case "widget.put":
            if let id = op.widget?.id { homeAwaiting.remove(id) }
        default:
            break
        }
    }
}

// MARK: Checklists

extension AppModel {
    /// Ticks or unticks a checklist item on a home tile. The gateway
    /// stores it and sends the tile back; nothing is asked of the agent.
    /// Returns false when it could not be sent (offline), so the view can
    /// put the box back.
    @discardableResult
    func checkHomeItem(widgetID: String, itemID: String, done: Bool) -> Bool {
        if demoMode { return true }
        guard connection == .online, let gateway else { return false }
        Task { try? await gateway.send(SurfaceCheckOut(widgetID: widgetID, itemID: itemID, done: done)) }
        return true
    }
}
