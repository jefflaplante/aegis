import AegisCore
import SwiftUI

/// Columns of equal width, each a stack of tiles at their own height
/// (`HomeBoard.columnStacks`). The subviews are in the page's order;
/// `stacks` says which of them each column holds.
struct ColumnStackLayout: Layout {
    var stacks: [[Int]]
    var spacing: CGFloat

    private func columnWidth(_ width: CGFloat) -> CGFloat {
        let count = CGFloat(max(1, stacks.count))
        return max(0, (width - spacing * (count - 1)) / count)
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (frames: [Int: CGRect], height: CGFloat) {
        let cell = columnWidth(width)
        var frames: [Int: CGRect] = [:]
        var tallest: CGFloat = 0
        for (column, stack) in stacks.enumerated() {
            var y: CGFloat = 0
            for index in stack where index < subviews.count {
                let size = subviews[index].sizeThatFits(ProposedViewSize(width: cell, height: nil))
                frames[index] = CGRect(x: CGFloat(column) * (cell + spacing), y: y, width: cell, height: size.height)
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
            // A tile no column holds cannot happen (every tile names one);
            // were it to, it is given no room rather than drawn over another.
            let frame = frames[index] ?? .zero
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), anchor: .topLeading,
                proposal: ProposedViewSize(width: frame.width, height: frame.height))
        }
    }
}

/// A page of home tiles: rows of tiles as wide as their spans, or, for a
/// wide page of one plugin's tiles that all name a column, columns of
/// stacked tiles (`HomeBoard.columnStacks`). Which one depends on the
/// width, so it is decided here, where the width is known.
struct HomePageLayout: Layout {
    var grid: SpanGridLayout
    var tileIDs: [String]
    var columns: [Int?]

    private func stacks(width: CGFloat) -> ColumnStackLayout? {
        let cell = Double(grid.minCell ?? CGFloat(HomeBoard.minTileWidth))
        return HomeBoard.columnStacks(
            tileIDs: tileIDs, columns: columns, width: Double(width),
            textScale: cell / HomeBoard.minTileWidth, spacing: Double(grid.spacing)
        ).map { ColumnStackLayout(stacks: $0, spacing: grid.spacing) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        if let stacked = stacks(width: SpanGridLayout.usable(proposal.width)) {
            return stacked.sizeThatFits(proposal: proposal, subviews: subviews, cache: &cache)
        }
        return grid.sizeThatFits(proposal: proposal, subviews: subviews, cache: &cache)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        if let stacked = stacks(width: SpanGridLayout.usable(bounds.width)) {
            stacked.placeSubviews(in: bounds, proposal: proposal, subviews: subviews, cache: &cache)
        } else {
            grid.placeSubviews(in: bounds, proposal: proposal, subviews: subviews, cache: &cache)
        }
    }
}
