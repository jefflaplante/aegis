import Foundation

// Placing tiles by hand on a gateway with `surface.layout.v1`. A drag of
// one tile onto another is sent to the gateway (the extended
// `surface_place`), which keeps it as the user's own placement: its rules
// and the plugins' redraws no longer move that tile, until the user resets
// it (`surface_reset`). The drag is shown at once and undone if the gateway
// does not answer. The order a device keeps by itself (`HomeBoard.arranged`)
// is for an older gateway.

public enum SurfaceLayout {
    /// Whether the gateway takes the extended `surface_place` and
    /// `surface_reset` (and sends tile sizes and page layouts).
    public static func available(supports: [String]?) -> Bool {
        supports?.contains(Capability.surfaceLayoutV1) == true
    }

    /// What a drag of `id` onto `target` on `page` sends: the page's tiles
    /// in their new order, and the column the tile lands in when the page
    /// is drawn in columns that tiles name (a page in columns, or a wide
    /// page of one plugin's tiles that all name one). Nil when there is
    /// nothing to send: either tile is not on the page, or they are the
    /// same tile.
    ///
    /// The tiles are all of the page's, those a phone leaves out included,
    /// so the gateway orders every one of them.
    public static func drag(_ id: String, onto target: String, page: HomePageTiles) -> (orderIDs: [String], column: Int?)? {
        let ids = page.tiles.map(\.id)
        guard id != target, let to = ids.firstIndex(of: target), ids.contains(id) else { return nil }
        let order = HomeBoard.moved(ids, id: id, onto: target)
        var column: Int?
        switch page.page.layout {
        case .columns(let widths):
            // Always sent on a page in columns: a tile that names none is
            // put in the column with the fewest tiles before it, which the
            // new order could change, and it should stay where it was
            // dropped.
            column = PageColumns(
                stacks: HomeBoard.assign(columns: page.tiles.map(\.column), count: widths.count), x: [], widths: []
            ).column(of: to)
        case .master:
            column = nil
        case nil:
            // A one-plugin page whose tiles each name a column: the tile
            // joins the column of the one it was dropped on, when that is
            // another.
            let named = page.tiles.map(\.column)
            if HomeBoard.maxColumns(tileIDs: ids) != nil,
               named.allSatisfy({ $0.map { (1...HomeBoard.maxSpan).contains($0) } ?? false }),
               Set(named.compactMap { $0 }).count > 1,
               named[to] != page.tiles.first(where: { $0.id == id })?.column {
                column = named[to]
            }
        }
        return (order, column)
    }
}

/// Drags within a page that the gateway has not answered yet. Each is shown
/// at once: the page's tiles in the dragged order, the dragged tile in the
/// column it was dropped into. The gateway's answer settles it.
public struct HomeReorders: Equatable, Sendable {
    public struct Pending: Equatable, Sendable {
        /// The page's tile ids in the new order.
        public var ids: [String]
        /// The dragged tile and the column it was dropped into.
        public var columns: [String: Int]
        /// Tells this drag from a later one on the same page.
        public var serial: Int
    }

    /// Page id to the drag shown on it.
    public private(set) var pending: [String: Pending] = [:]
    private var serial = 0

    public init() {}

    /// A drag was sent. Returns its serial, for `end`.
    @discardableResult
    public mutating func begin(page: String, ids: [String], moved: String, column: Int?) -> Int {
        serial += 1
        pending[page] = Pending(ids: ids, columns: column.map { [moved: $0] } ?? [:], serial: serial)
        return serial
    }

    /// The order to show the tiles in (`HomeBoard.arranged`): the dragged
    /// pages' tiles; a tile named on none keeps the gateway's place.
    public var order: [String] {
        pending.keys.sorted().flatMap { pending[$0]?.ids ?? [] }
    }

    /// The columns tiles were dropped into.
    public var columns: [String: Int] {
        pending.values.reduce(into: [:]) { out, drag in out.merge(drag.columns) { _, new in new } }
    }

    /// The gateway sent `op` (scope home). A snapshot is the whole home
    /// screen as it stands, and ends every drag at once. A tile of a
    /// dragged page put again is the gateway's answer: it puts the tiles
    /// that changed one after another, so the drag is returned (page and
    /// serial) to be let go a moment later, once the rest have come.
    @discardableResult
    public mutating func settle(by op: SurfaceOp) -> [String: Int] {
        switch op.op {
        case "snapshot", "widget.clear":
            pending = [:]
            return [:]
        case "widget.put":
            guard let id = op.widget?.id else { return [:] }
            return pending.filter { $0.value.ids.contains(id) }.mapValues(\.serial)
        case "widget.remove":
            guard let id = op.widgetID else { return [:] }
            for page in pending.keys { pending[page]?.ids.removeAll { $0 == id } }
            return [:]
        default:
            return [:]
        }
    }

    /// The drag is over: answered, or no answer came in time (the tiles
    /// go back). Only that drag ends; a later one on the page stays.
    public mutating func end(page: String, serial: Int) {
        if pending[page]?.serial == serial { pending.removeValue(forKey: page) }
    }

    /// The tiles as they are shown while drags are waiting: in the dragged
    /// order, each dropped tile in its new column.
    public func applied(to tiles: [HomeTile]) -> [HomeTile] {
        guard !pending.isEmpty else { return tiles }
        let columns = columns
        return HomeBoard.arranged(tiles, order: order).map { tile in
            guard let column = columns[tile.id] else { return tile }
            var moved = tile
            moved.placedColumn = column
            return moved
        }
    }
}
