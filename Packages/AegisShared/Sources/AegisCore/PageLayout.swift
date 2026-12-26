import Foundation

// Page layouts (conduit docs/rich-client.md, "Tile sizes, page layouts and
// rules"; `surface.layout.v1`). A home page may say how its tiles are laid
// out: a hero tile beside a stack of the rest (`master`), or columns of
// given widths with each tile stacked in one (`columns`). A page that says
// nothing, or something this build does not know, is the grid. What is
// worked out before drawing is here, so it can be tested without a screen.

/// How a home page lays out its tiles. Nil on a `HomePage` is the grid.
public enum PageLayout: Equatable, Sendable {
    /// One tile, the hero, at `ratio` of the width on `side`; the others
    /// stacked in order beside it.
    case master(Master)
    /// Columns as wide as these fractions of the page (two to four, adding
    /// up to one); a tile stacks in the column it names, or else in the
    /// one holding the fewest tiles so far.
    case columns([Double])

    public struct Master: Equatable, Sendable {
        public enum Side: String, Sendable {
            case leading, trailing
        }

        public var side: Side
        /// The hero's share of the width, 0.5 to 0.75.
        public var ratio: Double
        /// The hero's tile id; nil for the page's first tile.
        public var hero: String?

        public init(side: Side = .leading, ratio: Double = PageLayout.defaultRatio, hero: String? = nil) {
            self.side = side
            self.ratio = min(max(ratio.isFinite ? ratio : PageLayout.defaultRatio, PageLayout.ratioRange.lowerBound),
                             PageLayout.ratioRange.upperBound)
            self.hero = (hero ?? "").isEmpty ? nil : hero
        }
    }

    public static let ratioRange = 0.5...0.75
    public static let defaultRatio = 0.6
    /// Columns a `columns` page may have.
    public static let columnCounts = 2...4

    /// A page's `layout`, read leniently: nil (the grid) for none, for
    /// `{"kind":"grid"}`, for a kind this build does not know and for
    /// columns it cannot use. A master's side, ratio and hero fall back to
    /// their defaults; columns' widths are made to add up to one, and only
    /// the first four are kept.
    public static func lenient(_ value: JSONValue?) -> PageLayout? {
        guard case .object(let fields)? = value, case .string(let kind)? = fields["kind"] else { return nil }
        switch kind {
        case "master":
            var side = Master.Side.leading
            if case .string(let raw)? = fields["side"], let named = Master.Side(rawValue: raw) { side = named }
            var ratio = defaultRatio
            if case .number(let raw)? = fields["ratio"], raw.isFinite { ratio = raw }
            var hero: String?
            if case .string(let raw)? = fields["hero"] { hero = raw.trimmingCharacters(in: .whitespacesAndNewlines) }
            return .master(Master(side: side, ratio: ratio, hero: hero))
        case "columns":
            guard case .array(let entries)? = fields["widths"] else { return nil }
            var widths: [Double] = []
            for entry in entries {
                guard case .number(let raw) = entry, raw.isFinite, raw > 0 else { return nil }
                widths.append(raw)
            }
            widths = Array(widths.prefix(columnCounts.upperBound))
            guard widths.count >= columnCounts.lowerBound else { return nil }
            let total = widths.reduce(0, +)
            return .columns(widths.map { $0 / total })
        default:
            return nil
        }
    }

    /// The layout as the gateway sends it, for keeping between runs.
    public var json: JSONValue {
        switch self {
        case .master(let master):
            return .object([
                "kind": .string("master"), "side": .string(master.side.rawValue),
                "ratio": .number(master.ratio), "hero": .string(master.hero ?? ""),
            ])
        case .columns(let widths):
            return .object(["kind": .string("columns"), "widths": .array(widths.map { .number($0) })])
        }
    }

    /// How many columns the layout has.
    public var columnCount: Int {
        switch self {
        case .master: return 2
        case .columns(let widths): return widths.count
        }
    }
}

/// A page laid out in columns, as `PageLayout` and the width make it: which
/// tiles each column holds (indices into the page's tiles, top to bottom),
/// and where each column is across the page.
public struct PageColumns: Equatable, Sendable {
    public var stacks: [[Int]]
    public var x: [Double]
    public var widths: [Double]

    public init(stacks: [[Int]], x: [Double], widths: [Double]) {
        self.stacks = stacks
        self.x = x
        self.widths = widths
    }

    /// Columns side by side from these widths, `spacing` apart.
    init(stacks: [[Int]], widths: [Double], spacing: Double) {
        var x: [Double] = []
        var at = 0.0
        for width in widths {
            x.append(at)
            at += width + spacing
        }
        self.init(stacks: stacks, x: x, widths: widths)
    }

    /// The column a tile is in, 1-based; nil for a tile none holds.
    public func column(of index: Int) -> Int? {
        stacks.firstIndex { $0.contains(index) }.map { $0 + 1 }
    }
}

extension HomeBoard {
    /// Whether a page with its own layout is drawn in it at this width: two
    /// cells of `minTileWidth` (at this text size) fit. Narrower, it is
    /// drawn as the grid.
    public static func pageLayoutFits(width: Double, textScale: Double = 1, spacing: Double = 14) -> Bool {
        let cell = minTileWidth * max(0.5, textScale)
        let width = SceneLayoutMath.usable(width)
        return Int((width + spacing) / (cell + spacing)) >= 2
    }

    /// The columns of a page with its own layout, or nil when it is drawn
    /// as the grid: it has no layout, the board is too narrow
    /// (`pageLayoutFits`), or a master page has fewer than two tiles.
    /// - Parameters:
    ///   - tileIDs: the page's tiles, in order.
    ///   - columns: each tile's `column`, for a columns page.
    public static func pageColumns(
        _ layout: PageLayout?, tileIDs: [String], columns: [Int?], width: Double, textScale: Double = 1,
        spacing: Double = 14
    ) -> PageColumns? {
        guard let layout, pageLayoutFits(width: width, textScale: textScale, spacing: spacing) else { return nil }
        let width = SceneLayoutMath.usable(width)
        switch layout {
        case .master(let master):
            guard tileIDs.count >= 2 else { return nil }
            let hero = master.hero.flatMap { tileIDs.firstIndex(of: $0) } ?? 0
            let rest = tileIDs.indices.filter { $0 != hero }
            let available = max(0, width - spacing)
            let heroWidth = available * master.ratio
            let restWidth = available - heroWidth
            return master.side == .leading
                ? PageColumns(stacks: [[hero], rest], widths: [heroWidth, restWidth], spacing: spacing)
                : PageColumns(stacks: [rest, [hero]], widths: [restWidth, heroWidth], spacing: spacing)
        case .columns(let fractions):
            let available = max(0, width - spacing * Double(fractions.count - 1))
            return PageColumns(
                stacks: assign(columns: columns, count: fractions.count),
                widths: fractions.map { available * $0 }, spacing: spacing)
        }
    }

    /// Which column of `count` each tile stacks in, in page order: the one
    /// it names (held to 1...count), or else the one with the fewest tiles
    /// so far, the leading one when they tie. Never by height: a tile does
    /// not change columns because another grew.
    public static func assign(columns: [Int?], count: Int) -> [[Int]] {
        let count = max(1, count)
        var stacks = [[Int]](repeating: [], count: count)
        for (index, named) in columns.enumerated() {
            let target: Int
            if let named {
                target = min(max(named, 1), count) - 1
            } else {
                let fewest = stacks.map(\.count).min() ?? 0
                target = stacks.firstIndex { $0.count == fewest } ?? 0
            }
            stacks[target].append(index)
        }
        return stacks
    }

    /// How wide a tile is drawn in a cell `cell` wide: the whole cell,
    /// unless its size holds it narrower (`TileSize`). A fixed tile is its
    /// span of the columns the grid would have at this width (`width` the
    /// page's). The tile sits at the cell's leading edge.
    public static func limitedWidth(
        cell: Double, size: TileSize, span: Int, width: Double, textScale: Double = 1, spacing: Double = 14
    ) -> Double {
        var limit = cell
        if size.fixed {
            let count = SceneLayoutMath.requestedColumns(
                wanted: nil, minCell: minTileWidth * max(0.5, textScale), width: width, spacing: spacing)
            let unit = (SceneLayoutMath.usable(width) - spacing * Double(count - 1)) / Double(count)
            let span = min(max(1, span), count)
            limit = min(limit, unit * Double(span) + spacing * Double(span - 1))
        }
        if let most = size.maxWidth, most > 0 { limit = min(limit, most) }
        return max(0, limit)
    }
}
