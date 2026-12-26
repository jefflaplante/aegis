import Foundation

// A page of one plugin's tiles on a wide pane, laid out as columns of
// stacked tiles instead of rows (the gateway's `surface.rich.v1`: a tile's
// `column`). A music page reads as now playing over recently played, the
// rooms beside them, and what is next over what to play: a tall tile sits
// beside two short ones, which rows of equal height cannot show.

extension HomeBoard {
    /// Which tiles go in which column, leading column first, each in the
    /// page's order: indices into `tileIDs`. Nil when the page is not laid
    /// out this way, and is drawn in rows as before:
    ///
    /// - the page holds other tiles than one plugin's, or only one tile;
    /// - a tile names no column, or one outside 1 to `maxSpan`;
    /// - every tile names the same column (that is one column: rows do it);
    /// - the board is too narrow for two columns, each at least
    ///   `minTileWidth` wide at this text size.
    ///
    /// A board with room for fewer columns than the tiles name keeps the
    /// leading ones and puts each column that does not fit under the stack
    /// holding the fewest tiles (the leading one when they tie): a music
    /// page in two columns is now playing, recently played, what is next
    /// and what to play beside the rooms.
    public static func columnStacks(
        tileIDs: [String], columns: [Int?], width: Double, textScale: Double = 1, spacing: Double = 14
    ) -> [[Int]]? {
        guard maxColumns(tileIDs: tileIDs) != nil, columns.count == tileIDs.count else { return nil }
        var named: [Int] = []
        for column in columns {
            guard let column, (1...maxSpan).contains(column) else { return nil }
            named.append(column)
        }
        guard let highest = named.max(), Set(named).count > 1 else { return nil }
        let cell = minTileWidth * max(0.5, textScale)
        let fit = min(highest, Int((width + spacing) / (cell + spacing)))
        guard fit >= 2 else { return nil }
        // A column nobody named leaves no gap: the others close up.
        var stacks: [[Int]] = (1...highest).compactMap { column in
            let stack = named.indices.filter { named[$0] == column }
            return stack.isEmpty ? nil : stack
        }
        while stacks.count > fit, stacks.count > 1 {
            let extra = stacks.remove(at: fit)
            let fewest = stacks[..<fit].map(\.count).min() ?? 0
            let target = stacks[..<fit].firstIndex { $0.count == fewest } ?? 0
            stacks[target] += extra
        }
        return stacks.count > 1 ? stacks : nil
    }
}
