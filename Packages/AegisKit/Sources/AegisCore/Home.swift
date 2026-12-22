import Foundation

/// One tile on the home screen.
public struct HomeTile: Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    /// The agent's content for this tile, when it has supplied any.
    public var widget: SurfaceWidget?
    /// True for a tile the app ships with.
    public var builtIn: Bool
    /// The page the gateway put the tile on; nil when it named none (see
    /// `HomePages.board` for where such a tile goes).
    public var page: String? = nil
    /// Columns asked for by a placement-only entry for a built-in tile,
    /// which has no `widget`.
    public var placedSpan: Int? = nil
    /// The column a placement-only entry names, or one the user has just
    /// dropped the tile into and the gateway has not confirmed yet.
    public var placedColumn: Int? = nil
    /// How big the tile may be drawn (`surface.layout.v1`). From the
    /// tile's entry, placement-only ones too: a rule can size a built-in
    /// tile.
    public var size: TileSize = .none
    /// The placement properties the user set by hand, which "Reset to
    /// default" gives back to the gateway's rules.
    public var overridden: [String] = []

    /// The column the tile stacks in, when its view named one: on a wide
    /// page of one plugin's tiles (`HomeBoard.columnStacks`) or a page laid
    /// out in columns (`PageLayout.columns`).
    public var column: Int? { placedColumn ?? widget?.column }

    /// Columns of the home grid this tile takes: what the agent asked for,
    /// from 1 to `HomeBoard.maxSpan`. One when it did not say.
    public var span: Int {
        max(1, min(HomeBoard.maxSpan, widget?.span ?? placedSpan ?? 1))
    }
}

/// Works out what the home screen shows. The app ships a fixed set of
/// tiles; the agent rearranges the screen with widgets in the `home` slot:
/// same id as a built-in tile fills or redesigns it, a new id adds a tile,
/// `order` moves tiles, `hidden` takes one away.
public enum HomeBoard {
    public static let slot = "home"
    /// The widest a tile can be, in columns.
    public static let maxSpan = 4
    /// The narrowest a one-column tile is drawn, in points at standard
    /// text size: wide enough for a four-column table of short values or
    /// about forty characters of text. The board shows as many columns of
    /// this width as fit.
    public static let minTileWidth = 320.0

    /// Where each tile goes on a board `width` wide. Tiles keep their order
    /// and wrap; a tile wider than the board takes the whole row; a row left
    /// short is widened to the board's edge in proportion to its tiles'
    /// spans, so the board has no empty cells. A tile with a size limit
    /// (`TileSize`) is held to it and its neighbours take the rest.
    public static func layout(
        spans: [Int], width: Double, textScale: Double = 1, spacing: Double = 14, sizes: [TileSize]? = nil
    ) -> [SceneLayoutMath.Cell] {
        SceneLayoutMath.grid(
            spans: spans.map { Optional(max(1, min(maxSpan, $0))) }, wanted: nil,
            minCell: minTileWidth * max(0.5, textScale), cap: 12, width: width, spacing: spacing,
            fixed: sizes?.map(\.fixed), maxWidths: sizes?.map(\.maxWidth))
    }

    /// The most columns a page of tiles is laid out in. A page that holds
    /// only one plugin's tiles (`plugin.<plugin>.<view>`, two or more) is
    /// that plugin's app: it reads as a spread of two columns however wide
    /// the window is. Nil for any other page, which takes as many as fit.
    public static func maxColumns(tileIDs: [String]) -> Int? {
        let plugins = Set(tileIDs.map { id -> String? in
            let parts = id.split(separator: ".", omittingEmptySubsequences: false)
            return parts.count == 3 && parts[0] == "plugin" && !parts[1].isEmpty ? String(parts[1]) : nil
        })
        return tileIDs.count >= 2 && plugins.count == 1 && plugins.first != .some(nil) ? 2 : nil
    }

    public static let builtIns: [(id: String, title: String)] = [
        ("weather", "Weather"),
        ("calendar", "Calendar"),
        ("markets", "Markets"),
        ("news", "News"),
        ("system", "System"),
    ]

    /// Tiles the app ships that are not on the home screen until the user
    /// adds one on this device, or the gateway places it (a placement-only
    /// entry, which is how it moves to another page). Drawn by the app.
    public static let addable: [(id: String, title: String)] = [
        (RidgelineTile.id, RidgelineTile.title),
    ]

    /// Where a tile sorts when the agent gave it no `order`: built-in tiles
    /// in their shipped order, then the ones the user adds, any other tile
    /// after them.
    public static func defaultOrder(for id: String) -> Int {
        if let index = builtIns.firstIndex(where: { $0.id == id }) { return (index + 1) * 10 }
        if let index = addable.firstIndex(where: { $0.id == id }) { return (builtIns.count + index + 1) * 10 }
        return 1000
    }

    public static func isBuiltIn(_ id: String) -> Bool {
        builtIns.contains { $0.id == id } || isAddable(id)
    }

    public static func isAddable(_ id: String) -> Bool {
        addable.contains { $0.id == id }
    }

    /// Whether the gateway holds content for this tile, so that closing it
    /// is the gateway's business (`surface_dismiss`). A placement-only entry
    /// is not: it only says where a built-in tile goes, and closing that
    /// tile stays on this device, as it did before pages, keeping its page.
    public static func heldByGateway(_ id: String, widgets: [SurfaceWidget]) -> Bool {
        widgets.contains { $0.id == id && !$0.isPlacementOnly }
    }

    /// The tile that always stays: it shows this device's own state.
    public static let fixedTile = "system"

    /// Whether the user can close this tile. Every tile but the fixed one.
    public static func canDismiss(_ tile: HomeTile) -> Bool { tile.id != fixedTile }

    /// - Parameters:
    ///   - closing: tiles the user has just closed. They are not shown
    ///     whatever the gateway holds, until it confirms or the close is
    ///     undone.
    ///   - dismissedBuiltIns: built-in tiles the user closed on this
    ///     device. One stays away while it is empty and comes back when
    ///     the agent next puts something in it.
    ///   - placeholders: whether built-in tiles with no content are shown.
    ///     A member's home screen has none: it is only the member's own
    ///     tiles and the ones the owner shares.
    ///   - added: tiles of `addable` the user added on this device.
    public static func tiles(
        widgets: [SurfaceWidget], closing: Set<String> = [], dismissedBuiltIns: Set<String> = [],
        placeholders: Bool = true, added: Set<String> = []
    ) -> [HomeTile] {
        tiles(widgets: widgets, added: added).filter { tile in
            if !placeholders, tile.builtIn, tile.widget == nil { return false }
            if tile.id == fixedTile { return true }
            if closing.contains(tile.id) { return false }
            return !(tile.builtIn && tile.widget == nil && dismissedBuiltIns.contains(tile.id))
        }
    }

    public static func tiles(widgets: [SurfaceWidget], added: Set<String> = []) -> [HomeTile] {
        let home = widgets.filter { $0.slot == slot }
        var byID: [String: SurfaceWidget] = [:]
        for widget in home { byID[widget.id] = widget }

        // (sort key, tie-break, tile)
        var entries: [(order: Int, rank: Int, tile: HomeTile)] = []
        for (index, builtIn) in builtIns.enumerated() {
            let widget = byID.removeValue(forKey: builtIn.id)
            if widget?.hidden == true || widget?.dismissed == true { continue }
            let title = widget?.title.flatMap { $0.isEmpty ? nil : $0 } ?? builtIn.title
            // A placement-only entry moves the built-in tile and leaves its
            // content to the app: the tile stays empty.
            let content = widget?.isPlacementOnly == true ? nil : widget
            entries.append((
                widget?.order ?? defaultOrder(for: builtIn.id), index,
                placed(HomeTile(
                    id: builtIn.id, title: title, widget: content, builtIn: true,
                    page: widget?.page, placedSpan: widget?.span), by: widget)))
        }
        for (index, tile) in addable.enumerated() {
            let widget = byID.removeValue(forKey: tile.id)
            guard widget != nil || added.contains(tile.id) else { continue }
            if widget?.hidden == true || widget?.dismissed == true { continue }
            let title = widget?.title.flatMap { $0.isEmpty ? nil : $0 } ?? tile.title
            let content = widget?.isPlacementOnly == true ? nil : widget
            entries.append((
                widget?.order ?? defaultOrder(for: tile.id), builtIns.count + index,
                placed(HomeTile(
                    id: tile.id, title: title, widget: content, builtIn: true,
                    page: widget?.page, placedSpan: widget?.span), by: widget)))
        }
        // Placement-only entries for other ids have nothing to draw (the
        // gateway does not send them; `place` refuses such an id).
        let extras = byID.values.filter { !$0.isPlacementOnly }.sorted { $0.id < $1.id }
        for (index, widget) in extras.enumerated() where widget.hidden != true && widget.dismissed != true {
            let title = widget.title.flatMap { $0.isEmpty ? nil : $0 } ?? widget.id
            entries.append((
                widget.order ?? defaultOrder(for: widget.id), builtIns.count + addable.count + index,
                placed(HomeTile(id: widget.id, title: title, widget: widget, builtIn: false, page: widget.page), by: widget)))
        }
        return entries
            .sorted { ($0.order, $0.rank) < ($1.order, $1.rank) }
            .map(\.tile)
    }

    /// The tile with what its entry says about its size and placement.
    private static func placed(_ tile: HomeTile, by widget: SurfaceWidget?) -> HomeTile {
        guard let widget else { return tile }
        var out = tile
        out.size = widget.size
        out.overridden = widget.overridden ?? []
        if widget.isPlacementOnly { out.placedColumn = widget.column }
        return out
    }

    /// The tiles in the order the user dragged them into on this device.
    /// Tiles named in `order` come first, in that order; a tile that is not
    /// (one added since) follows, where the gateway's order puts it.
    public static func arranged(_ tiles: [HomeTile], order: [String]) -> [HomeTile] {
        guard !order.isEmpty else { return tiles }
        var rank: [String: Int] = [:]
        for (index, id) in order.enumerated() where rank[id] == nil { rank[id] = index }
        return tiles.enumerated()
            .sorted { lhs, rhs in
                let left = rank[lhs.element.id] ?? order.count + lhs.offset
                let right = rank[rhs.element.id] ?? order.count + rhs.offset
                return (left, lhs.offset) < (right, rhs.offset)
            }
            .map(\.element)
    }

    /// `ids` with `id` moved to where `target` is: dropped on a tile further
    /// along it lands after that tile, dropped on an earlier one, before.
    /// Unchanged when either is missing or they are the same tile.
    public static func moved(_ ids: [String], id: String, onto target: String) -> [String] {
        guard id != target, let from = ids.firstIndex(of: id), let to = ids.firstIndex(of: target) else { return ids }
        var out = ids
        out.remove(at: from)
        out.insert(id, at: to)
        return out
    }

    /// The home screen's widgets: the gateway's saved tiles, plus any
    /// home-slot widgets on the session's own surface (a gateway from before
    /// the saved home screen sends them that way). A saved tile wins an id
    /// clash.
    public static func merged(home: [SurfaceWidget], session: [SurfaceWidget]) -> [SurfaceWidget] {
        var out = home.map { widget -> SurfaceWidget in
            var tile = widget
            tile.slot = slot
            return tile
        }
        let taken = Set(out.map(\.id))
        out += session.filter { $0.slot == slot && !taken.contains($0.id) }
        return out
    }

    // Kept: making one for each tile was a tenth of what a change to the
    // home screen cost.
    private static let wholeSeconds = Date.ISO8601FormatStyle()
    private static let fractionalSeconds = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    /// How long ago a tile changed, in a few characters ("now", "12m",
    /// "3h", "2d"). Nil when the gateway sent no usable time.
    public static func age(updatedAt: String?, now: Date) -> String? {
        guard let updatedAt, !updatedAt.isEmpty else { return nil }
        guard let date = (try? wholeSeconds.parse(updatedAt)) ?? (try? fractionalSeconds.parse(updatedAt)) else { return nil }
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 90 { return "now" }
        if seconds < 3600 { return "\(Int(seconds / 60))m" }
        if seconds < 86_400 { return "\(Int(seconds / 3600))h" }
        return "\(Int(seconds / 86_400))d"
    }

    /// Widgets pinned outside the home tiles.
    public static func pinned(widgets: [SurfaceWidget]) -> [SurfaceWidget] {
        widgets
            .filter { $0.slot != slot && $0.hidden != true }
            .sorted { ($0.order ?? 1000, $0.id) < ($1.order ?? 1000, $1.id) }
    }
}
