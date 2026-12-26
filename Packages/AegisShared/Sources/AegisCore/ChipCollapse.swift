import Foundation

/// A row of chips that gives up their names from the right as room runs
/// out (the Mac's home pages and threads): the left-most keep number and
/// name longest, the rest show only their number.
public enum ChipCollapse {
    /// How many chips, from the left, keep their names in `width`: the
    /// most that fit with every chip after them as a number. `full` and
    /// `compact` are each chip's width with and without its name, in order.
    /// Nil when not even every chip as a number fits.
    public static func named(full: [Double], compact: [Double], spacing: Double, width: Double) -> Int? {
        let count = min(full.count, compact.count)
        let gaps = spacing * Double(max(count - 1, 0))
        // Start with every chip a number, and name them from the left
        // while the row still fits.
        var used = compact.prefix(count).reduce(0, +) + gaps
        guard used <= width else { return nil }
        for index in 0..<count {
            let grown = used - compact[index] + max(full[index], compact[index])
            if grown > width { return index }
            used = grown
        }
        return count
    }
}
