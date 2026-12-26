import AegisCore
import AegisScene
import SwiftUI

/// Columns of tiles, each a stack of tiles at their own height
/// (`HomeBoard.columnStacks`, `HomeBoard.pageColumns`). The subviews are in
/// the page's order; `columns` says which of them each column holds and
/// where the column is across a page `width` wide. A tile held to a width
/// (`TileSize`) sits at its column's leading edge.
struct ColumnStackLayout: Layout {
    var columns: PageColumns
    var spacing: CGFloat
    /// Each tile's size limits and span, in the page's order. Empty for none.
    var sizes: [TileSize] = []
    var spans: [Int] = []
    var textScale: Double = 1

    /// Equal columns side by side, holding these stacks.
    init(stacks: [[Int]], width: CGFloat, spacing: CGFloat, sizes: [TileSize] = [], spans: [Int] = [], textScale: Double = 1) {
        let count = CGFloat(max(1, stacks.count))
        let cell = Double(max(0, (width - spacing * (count - 1)) / count))
        self.init(
            columns: PageColumns(
                stacks: stacks, x: stacks.indices.map { Double($0) * (cell + Double(spacing)) },
                widths: stacks.map { _ in cell }),
            spacing: spacing, sizes: sizes, spans: spans, textScale: textScale)
    }

    init(columns: PageColumns, spacing: CGFloat, sizes: [TileSize] = [], spans: [Int] = [], textScale: Double = 1) {
        self.columns = columns
        self.spacing = spacing
        self.sizes = sizes
        self.spans = spans
        self.textScale = textScale
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (frames: [Int: CGRect], height: CGFloat) {
        var frames: [Int: CGRect] = [:]
        var tallest: CGFloat = 0
        for (column, stack) in columns.stacks.enumerated() where column < columns.widths.count {
            let x = CGFloat(columns.x[column])
            let cell = Double(columns.widths[column])
            var y: CGFloat = 0
            for index in stack where index < subviews.count {
                let tileWidth = CGFloat(HomeBoard.limitedWidth(
                    cell: cell, size: sizes.indices.contains(index) ? sizes[index] : .none,
                    span: spans.indices.contains(index) ? spans[index] : 1, width: Double(width),
                    textScale: textScale, spacing: Double(spacing)))
                let size = subviews[index].sizeThatFits(ProposedViewSize(width: tileWidth, height: nil))
                frames[index] = CGRect(x: x, y: y, width: tileWidth, height: size.height)
                y += size.height + spacing
            }
            tallest = max(tallest, y - spacing)
        }
        return (frames, max(0, tallest))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let width = SpanGridLayout.usable(proposal.width)
        return CGSize(width: width, height: arrange(width: width, subviews: subviews).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = arrange(width: SpanGridLayout.usable(bounds.width), subviews: subviews).frames
        for (index, subview) in subviews.enumerated() {
            // A tile no column holds cannot happen (every tile is put in
            // one); were it to, it is given no room rather than drawn over
            // another.
            let frame = frames[index] ?? .zero
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), anchor: .topLeading,
                proposal: ProposedViewSize(width: frame.width, height: frame.height))
        }
    }
}

/// A page with a hero tile (`PageLayout.master`): the hero at its share of
/// the width on its side, the other tiles stacked in order beside it, each
/// at its own height. Drawn as `grid` when the page is too narrow for two
/// tiles side by side, or has only one tile.
struct MasterLayout: Layout {
    var master: PageLayout.Master
    var tileIDs: [String]
    var grid: SpanGridLayout
    var sizes: [TileSize] = []
    var spans: [Int] = []

    private var textScale: Double { Double(grid.minCell ?? CGFloat(HomeBoard.minTileWidth)) / HomeBoard.minTileWidth }

    private func columns(width: CGFloat) -> ColumnStackLayout? {
        HomeBoard.pageColumns(
            .master(master), tileIDs: tileIDs, columns: [], width: Double(width), textScale: textScale,
            spacing: Double(grid.spacing)
        ).map { ColumnStackLayout(columns: $0, spacing: grid.spacing, sizes: sizes, spans: spans, textScale: textScale) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        if let stacked = columns(width: SpanGridLayout.usable(proposal.width)) {
            return stacked.sizeThatFits(proposal: proposal, subviews: subviews, cache: &cache)
        }
        return grid.sizeThatFits(proposal: proposal, subviews: subviews, cache: &cache)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        if let stacked = columns(width: SpanGridLayout.usable(bounds.width)) {
            stacked.placeSubviews(in: bounds, proposal: proposal, subviews: subviews, cache: &cache)
        } else {
            grid.placeSubviews(in: bounds, proposal: proposal, subviews: subviews, cache: &cache)
        }
    }
}

/// A page of home tiles. A page with a layout of its own (`PageLayout`) is
/// drawn in it: a hero beside the rest (`MasterLayout`) or columns of given
/// widths; narrower than two tiles side by side, it is drawn as the grid.
/// A page without one is as before: rows of tiles as wide as their spans,
/// or, for a wide page of one plugin's tiles that all name a column,
/// columns of stacked tiles (`HomeBoard.columnStacks`). Which one depends
/// on the width, so it is decided here, where the width is known.
struct HomePageLayout: Layout {
    var grid: SpanGridLayout
    var tileIDs: [String]
    var columns: [Int?]
    /// The page's own layout; nil for the grid.
    var pageLayout: PageLayout? = nil
    /// Each tile's size limits, in the page's order. Empty for none.
    var sizes: [TileSize] = []

    private var textScale: Double { Double(grid.minCell ?? CGFloat(HomeBoard.minTileWidth)) / HomeBoard.minTileWidth }
    private var spans: [Int] { grid.spans.map { $0 ?? 1 } }

    private enum Drawn {
        case grid
        case master(MasterLayout)
        case stacks(ColumnStackLayout)
    }

    private func drawn(width: CGFloat) -> Drawn {
        switch pageLayout {
        case .master(let master):
            return .master(MasterLayout(master: master, tileIDs: tileIDs, grid: grid, sizes: sizes, spans: spans))
        case .columns:
            guard let laid = HomeBoard.pageColumns(
                pageLayout, tileIDs: tileIDs, columns: columns, width: Double(width), textScale: textScale,
                spacing: Double(grid.spacing))
            else { return .grid }
            return .stacks(ColumnStackLayout(
                columns: laid, spacing: grid.spacing, sizes: sizes, spans: spans, textScale: textScale))
        case nil:
            guard let stacks = HomeBoard.columnStacks(
                tileIDs: tileIDs, columns: columns, width: Double(width), textScale: textScale,
                spacing: Double(grid.spacing))
            else { return .grid }
            return .stacks(ColumnStackLayout(
                stacks: stacks, width: width, spacing: grid.spacing, sizes: sizes, spans: spans, textScale: textScale))
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        switch drawn(width: SpanGridLayout.usable(proposal.width)) {
        case .grid: return grid.sizeThatFits(proposal: proposal, subviews: subviews, cache: &cache)
        case .master(let layout): return layout.sizeThatFits(proposal: proposal, subviews: subviews, cache: &cache)
        case .stacks(let layout): return layout.sizeThatFits(proposal: proposal, subviews: subviews, cache: &cache)
        }
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        switch drawn(width: SpanGridLayout.usable(bounds.width)) {
        case .grid: grid.placeSubviews(in: bounds, proposal: proposal, subviews: subviews, cache: &cache)
        case .master(let layout): layout.placeSubviews(in: bounds, proposal: proposal, subviews: subviews, cache: &cache)
        case .stacks(let layout): layout.placeSubviews(in: bounds, proposal: proposal, subviews: subviews, cache: &cache)
        }
    }
}
