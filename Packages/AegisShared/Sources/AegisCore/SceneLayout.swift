import Foundation

/// Arithmetic behind the agent-described layout. It lives here, free of any
/// UI framework, so the rules can be tested: how a grid with spans wraps,
/// and how a row shares its width between weighted children.
public enum SceneLayoutMath {
    /// Column widths of a key-value list `width` wide. The leading columns
    /// (keys, then symbols if any) are as wide as their widest entry, but
    /// together never take more than `leadingShare` of the row, so the
    /// value column always has room to wrap in. The last width is the
    /// value column's.
    public static func keyValueColumns(
        leading: [Double], width: Double, spacing: Double, leadingShare: Double = 0.45
    ) -> [Double] {
        let gaps = spacing * Double(leading.count)
        let room = max(0, width - gaps)
        var widths = leading.map { max(0, $0) }
        let wanted = widths.reduce(0, +)
        let allowed = room * leadingShare
        if wanted > allowed, wanted > 0 {
            widths = widths.map { $0 * allowed / wanted }
        }
        return widths + [max(0, room - widths.reduce(0, +))]
    }

    /// One grid item's place: which row, where it starts, how wide it is.
    public struct Cell: Equatable, Sendable {
        public var row: Int
        public var x: Double
        public var width: Double

        public init(row: Int, x: Double, width: Double) {
            self.row = row
            self.x = x
            self.width = width
        }
    }

    /// A layout is sometimes asked for its size with no width, or an
    /// infinite one, while its container is measuring. Arithmetic on that
    /// would trap, so such a width is replaced by a nominal one.
    public static let nominalWidth = 600.0

    static func usable(_ width: Double) -> Double {
        width.isFinite ? max(0, width) : nominalWidth
    }

    /// Columns the agent asked for: an explicit count, or as many
    /// `minCell`-wide columns as fit. With both, the count is the most and
    /// `minCell` the narrowest a column gets (six small covers across, fewer
    /// on a narrow tile).
    public static func requestedColumns(wanted: Int?, minCell: Double?, width: Double, spacing: Double) -> Int {
        let width = usable(width)
        if let minCell, minCell > 0 {
            let fit = max(1, min(12, Int((width + spacing) / (minCell + spacing))))
            if let wanted, wanted > 0 { return min(fit, wanted) }
            return fit
        }
        return max(1, min(12, wanted ?? 2))
    }

    /// Places grid items left to right, wrapping when a row is full.
    ///
    /// - `spans`: columns each item covers (nil = 1).
    /// - `cap`: the most columns this screen can show legibly. A grid wider
    ///   than the cap is folded down and spans are scaled with it, so an
    ///   8-of-12 item stays the wide one on a phone.
    /// - A row left short is stretched to the full width only when the agent
    ///   used spans; a plain uniform grid keeps its empty cells.
    /// - `fixed` and `maxWidths` (home tiles, `surface.layout.v1`): an item
    ///   that is fixed is never wider than its span of columns, and none is
    ///   wider than its max width. What they give up goes to the items of
    ///   the row that may still widen, in proportion to their spans; when
    ///   none may, the row ends short of the edge. Without either the grid
    ///   is laid out exactly as before.
    public static func grid(
        spans: [Int?], wanted: Int?, minCell: Double?, cap: Int, width: Double, spacing: Double,
        stretchShortRows: Bool = true, maxColumns: Int? = nil, fixed: [Bool]? = nil, maxWidths: [Double?]? = nil
    ) -> [Cell] {
        let width = usable(width)
        var base = requestedColumns(wanted: wanted, minCell: minCell, width: width, spacing: spacing)
        // A board that is never wider than `maxColumns`, however many fit.
        if let maxColumns { base = min(base, max(1, maxColumns)) }
        let columns = minCell != nil ? base : max(1, min(base, max(1, cap)))
        let usesSpans = spans.contains { $0 != nil }

        let scaled: [Int] = spans.map { span in
            let raw = max(1, min(base, span ?? 1))
            if columns == base { return raw }
            let folded = Int((Double(raw) * Double(columns) / Double(base)).rounded(.up))
            return max(1, min(columns, folded))
        }

        // Split into rows.
        var rows: [[Int]] = []
        var used = 0
        for (index, span) in scaled.enumerated() {
            if rows.isEmpty || used + span > columns {
                rows.append([])
                used = 0
            }
            rows[rows.count - 1].append(index)
            used += span
        }

        let unit = (width - spacing * Double(columns - 1)) / Double(columns)
        var cells = [Cell](repeating: Cell(row: 0, x: 0, width: 0), count: spans.count)
        for (rowIndex, row) in rows.enumerated() {
            let total = row.reduce(0) { $0 + scaled[$1] }
            let stretch = stretchShortRows && usesSpans && total < columns
            let available = width - spacing * Double(row.count - 1)
            var widths = row.map { index -> Double in
                let span = scaled[index]
                return stretch
                    ? available * Double(span) / Double(total)
                    : unit * Double(span) + spacing * Double(span - 1)
            }
            let limits = row.map { index -> Double in
                let span = scaled[index]
                var limit = Double.infinity
                if fixed?.indices.contains(index) == true, fixed?[index] == true {
                    limit = unit * Double(span) + spacing * Double(span - 1)
                }
                if let most = maxWidths?.indices.contains(index) == true ? maxWidths?[index] : nil, most > 0 {
                    limit = min(limit, most)
                }
                return max(0, limit)
            }
            if limits.contains(where: \.isFinite) {
                widths = limited(widths, limits: limits, spans: row.map { scaled[$0] })
            }
            var x = 0.0
            for (place, index) in row.enumerated() {
                cells[index] = Cell(row: rowIndex, x: x, width: max(0, widths[place]))
                x += widths[place] + spacing
            }
        }
        return cells
    }

    /// One row's widths with each item held to its limit. The row keeps
    /// the width it had: what a limited item gives up is shared by the
    /// items still below their limits, in proportion to their spans, again
    /// and again until it is all given out or no item can take more. What
    /// is left over stays at the row's trailing end.
    static func limited(_ widths: [Double], limits: [Double], spans: [Int]) -> [Double] {
        var out = zip(widths, limits).map { min($0, $1) }
        var spare = widths.reduce(0, +) - out.reduce(0, +)
        // Each pass fills at least one item to its limit or gives out all
        // that is spare, so a pass per item is always enough.
        for _ in 0..<out.count where spare > 1e-9 {
            let open = out.indices.filter { out[$0] < limits[$0] - 1e-9 }
            guard !open.isEmpty else { break }
            let weight = open.reduce(0.0) { $0 + Double(max(1, spans[$1])) }
            var given = 0.0
            for index in open {
                let share = spare * Double(max(1, spans[index])) / weight
                let next = min(limits[index], out[index] + share)
                given += next - out[index]
                out[index] = next
            }
            spare -= given
        }
        return out
    }

    /// How many items go in each row when `count` equal items must fill the
    /// width and none may be narrower than `minCell`. As few rows as fit,
    /// and the rows as even as possible (5 items in 3 columns is 3 + 2, not
    /// 3 + 1 + 1), since every row is stretched to the full width.
    public static func evenRows(count: Int, minCell: Double, width: Double, spacing: Double) -> [Int] {
        guard count > 0 else { return [] }
        let width = usable(width)
        let fit = max(1, Int(((width + spacing) / (max(1, minCell) + spacing)).rounded(.down)))
        let rows = Int((Double(count) / Double(fit)).rounded(.up))
        let base = count / rows
        let extra = count % rows
        return (0..<rows).map { $0 < extra ? base + 1 : base }
    }

    /// Widths for a horizontal stack. A child with weight 0 keeps its
    /// natural width; the rest share what is left in proportion to their
    /// weights. Natural widths are squeezed evenly if they alone overflow.
    public static func row(weights: [Double], natural: [Double], width: Double, spacing: Double) -> [Double] {
        let count = min(weights.count, natural.count)
        guard count > 0 else { return [] }
        let natural = natural.map { $0.isFinite ? max(0, $0) : 0 }
        let available = max(0, usable(width) - spacing * Double(count - 1))
        var widths = [Double](repeating: 0, count: count)
        var fixed = 0.0
        var weightSum = 0.0
        for index in 0..<count {
            if weights[index] > 0 {
                weightSum += weights[index]
            } else {
                widths[index] = max(0, natural[index])
                fixed += widths[index]
            }
        }
        if fixed > available, fixed > 0 {
            let scale = available / fixed
            for index in 0..<count where weights[index] <= 0 { widths[index] *= scale }
            fixed = available
        }
        let spare = max(0, available - fixed)
        for index in 0..<count where weights[index] > 0 {
            widths[index] = spare * weights[index] / weightSum
        }
        return widths
    }
}

/// A ready-made layout this client offers to the agent. Templates are a
/// shortcut, never a requirement: the agent can always describe its own
/// layout, and a scene that names a template this build lacks is drawn as a
/// plain stack of its children.
public struct SceneTemplate: Codable, Equatable, Sendable {
    public struct Slot: Codable, Equatable, Sendable {
        public var name: String
        public var description: String

        public init(_ name: String, _ description: String) {
            self.name = name
            self.description = description
        }
    }

    public var name: String
    public var description: String
    public var slots: [Slot]

    public init(name: String, description: String, slots: [Slot]) {
        self.name = name
        self.description = description
        self.slots = slots
    }

    /// The layouts this build draws. Sent in `client_hello`.
    public static let catalog: [SceneTemplate] = [
        SceneTemplate(
            name: "sidebar",
            description: "A wide main column with a narrow column beside it.",
            slots: [
                Slot("main", "The primary content"),
                Slot("side", "Supporting detail, shown in a narrow column"),
            ]),
        SceneTemplate(
            name: "dashboard",
            description: "Headline, a strip of key figures, a main area with a side column, and a footer.",
            slots: [
                Slot("header", "Title or one-line summary"),
                Slot("metrics", "Key figures; each child becomes one tile in a strip"),
                Slot("main", "Charts or the main view"),
                Slot("side", "Lists and status beside the main area"),
                Slot("footer", "Notes or actions under everything"),
            ]),
        SceneTemplate(
            name: "incident",
            description: "An incident view: headline, current status and detail on the left, timeline on the right, actions below.",
            slots: [
                Slot("headline", "What is wrong, in one line"),
                Slot("status", "Current state of the affected things"),
                Slot("detail", "Evidence: charts, logs, tables"),
                Slot("timeline", "What happened and when"),
                Slot("actions", "Things the user can trigger"),
            ]),
    ]

    public static func named(_ name: String?) -> SceneTemplate? {
        guard let name else { return nil }
        return catalog.first { $0.name == name }
    }
}
