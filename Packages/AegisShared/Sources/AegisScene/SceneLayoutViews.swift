import AegisCore
import SwiftUI

// The agent describes the layout; these views carry it out. The arithmetic
// is in AegisCore (SceneLayoutMath) where it is unit-tested.

/// A grid whose items may cover several columns (`span`).
public struct SpanGridLayout: Layout {
    public var wanted: Int?
    public var minCell: CGFloat?
    public var cap: Int
    public var spacing: CGFloat
    public var spans: [Int?]
    /// Widen the items of a row that is not full. Off for the home board,
    /// where one-column tiles should be the same width in every row.
    public var stretchShortRows = true
    /// The gap between rows, when it differs from the gap between columns.
    public var rowSpacing: CGFloat?
    /// The most columns, however many `minCell` would fit.
    public var maxColumns: Int?
    /// Home tiles: which are never stretched past their spans, and the
    /// widest each may be (`TileSize`). Empty for none.
    public var fixed: [Bool] = []
    public var maxWidths: [Double?] = []

    /// Containers probe with nil and infinite widths while measuring.
    public static func usable(_ width: CGFloat?) -> CGFloat {
        guard let width, width.isFinite else { return CGFloat(SceneLayoutMath.nominalWidth) }
        return max(0, width)
    }

    private struct Arrangement {
        var frames: [CGRect]
        var size: CGSize
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> Arrangement {
        var spans = self.spans
        if spans.count < subviews.count {
            spans += Array(repeating: nil, count: subviews.count - spans.count)
        }
        let cells = SceneLayoutMath.grid(
            spans: Array(spans.prefix(subviews.count)), wanted: wanted, minCell: minCell.map(Double.init),
            cap: cap, width: Double(width), spacing: Double(spacing), stretchShortRows: stretchShortRows,
            maxColumns: maxColumns, fixed: fixed.isEmpty ? nil : fixed, maxWidths: maxWidths.isEmpty ? nil : maxWidths)

        var rowHeights: [CGFloat] = []
        var heights = [CGFloat](repeating: 0, count: subviews.count)
        for (index, cell) in cells.enumerated() {
            let size = subviews[index].sizeThatFits(ProposedViewSize(width: CGFloat(cell.width), height: nil))
            heights[index] = size.height
            while rowHeights.count <= cell.row { rowHeights.append(0) }
            rowHeights[cell.row] = max(rowHeights[cell.row], size.height)
        }
        var rowTops: [CGFloat] = []
        var y: CGFloat = 0
        let rowGap = rowSpacing ?? spacing
        for height in rowHeights {
            rowTops.append(y)
            y += height + rowGap
        }
        let frames = cells.enumerated().map { index, cell in
            CGRect(x: CGFloat(cell.x), y: rowTops[cell.row], width: CGFloat(cell.width), height: rowHeights[cell.row])
        }
        return Arrangement(frames: frames, size: CGSize(width: width, height: max(0, y - rowGap)))
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        return arrange(width: Self.usable(proposal.width), subviews: subviews).size
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let arrangement = arrange(width: Self.usable(bounds.width), subviews: subviews)
        for (index, frame) in arrangement.frames.enumerated() {
            subviews[index].place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: frame.width, height: frame.height))
        }
    }

    public init(
        wanted: Int? = nil, minCell: CGFloat? = nil, cap: Int, spacing: CGFloat, spans: [Int?],
        stretchShortRows: Bool = true, rowSpacing: CGFloat? = nil, maxColumns: Int? = nil,
        fixed: [Bool] = [], maxWidths: [Double?] = []
    ) {
        self.wanted = wanted
        self.minCell = minCell
        self.cap = cap
        self.spacing = spacing
        self.spans = spans
        self.stretchShortRows = stretchShortRows
        self.rowSpacing = rowSpacing
        self.maxColumns = maxColumns
        self.fixed = fixed
        self.maxWidths = maxWidths
    }
}

/// Equal cells that always fill the width: each row's items share it, and
/// the items wrap into even rows when they would be narrower than
/// `minCell`. A row is as tall as its tallest item, never taller.
struct FillRowsLayout: Layout {
    var minCell: CGFloat
    var spacing: CGFloat

    private struct Arrangement {
        var frames: [CGRect]
        var size: CGSize
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> Arrangement {
        let rows = SceneLayoutMath.evenRows(
            count: subviews.count, minCell: Double(minCell), width: Double(width), spacing: Double(spacing))
        var frames: [CGRect] = []
        var index = 0
        var y: CGFloat = 0
        for count in rows {
            let cell = max(0, (width - spacing * CGFloat(count - 1)) / CGFloat(count))
            var height: CGFloat = 0
            for item in index..<(index + count) {
                height = max(height, subviews[item].sizeThatFits(ProposedViewSize(width: cell, height: nil)).height)
            }
            for column in 0..<count {
                frames.append(CGRect(x: CGFloat(column) * (cell + spacing), y: y, width: cell, height: height))
            }
            index += count
            y += height + spacing
        }
        return Arrangement(frames: frames, size: CGSize(width: width, height: max(0, y - spacing)))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        return arrange(width: SpanGridLayout.usable(proposal.width), subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let arrangement = arrange(width: SpanGridLayout.usable(bounds.width), subviews: subviews)
        for (index, frame) in arrangement.frames.enumerated() {
            subviews[index].place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: frame.width, height: frame.height))
        }
    }
}

/// A horizontal stack whose children share the width by `grow` weight.
struct WeightedRowLayout: Layout {
    var spacing: CGFloat
    var weights: [Double]
    /// `align: "center"`: each child in the middle of the row's height,
    /// not at its top.
    var centered = false

    private func widths(total: CGFloat, subviews: Subviews) -> [CGFloat] {
        var weights = self.weights
        if weights.count < subviews.count {
            weights += Array(repeating: 0, count: subviews.count - weights.count)
        }
        let natural = subviews.map { Double($0.sizeThatFits(.unspecified).width) }
        return SceneLayoutMath.row(
            weights: Array(weights.prefix(subviews.count)), natural: natural,
            width: Double(total), spacing: Double(spacing)
        ).map { CGFloat($0) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let total = SpanGridLayout.usable(proposal.width)
        let widths = widths(total: total, subviews: subviews)
        var height: CGFloat = 0
        for (index, width) in widths.enumerated() {
            height = max(height, subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil)).height)
        }
        return CGSize(width: total, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let widths = widths(total: SpanGridLayout.usable(bounds.width), subviews: subviews)
        var x = bounds.minX
        for (index, width) in widths.enumerated() {
            var y = bounds.minY
            var height: CGFloat? = bounds.height
            if centered {
                let own = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil)).height
                y += max(0, (bounds.height - own) / 2)
                height = own
            }
            subviews[index].place(
                at: CGPoint(x: x, y: y), anchor: .topLeading,
                proposal: ProposedViewSize(width: width, height: height))
            x += width + spacing
        }
    }
}

/// Size and placement the agent asked for on one node.
///
/// A fixed `height` never hides content: when what is inside is taller, it
/// scrolls within that height. (It used to be cut off.) A panel scrolls its
/// contents under a title that stays put, which SceneNodeView handles, so
/// the panel itself is only sized here.
struct NodeLayoutModifier: ViewModifier {
    let node: SceneNode

    func body(content: Content) -> some View {
        // `path` uses width and height for its own drawing box, and an
        // `image` fits itself into its height instead of scrolling in it.
        let sized = node.type != "path"
        let width = sized ? node.number("width").map { CGFloat($0) } : nil
        let height = sized && node.type != "image" ? node.number("height").map { CGFloat($0) } : nil
        let place = node.string("place")
        let alignment: Alignment = {
            switch place {
            case "center": return .top
            case "end": return .topTrailing
            default: return .topLeading
            }
        }()
        Group {
            if let height, node.type != "panel" {
                ScrollView(.vertical, showsIndicators: true) {
                    content.frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .frame(width: width, height: height, alignment: .topLeading)
            } else {
                content.frame(width: width, height: height, alignment: .topLeading)
            }
        }
        .frame(maxWidth: place == nil ? nil : .infinity, alignment: alignment)
        .frame(maxHeight: place == "fill" ? .infinity : nil, alignment: .topLeading)
    }
}

/// One of this client's ready-made layouts, filled by slot. An unknown
/// name, or a narrow screen, falls back to a plain stack in slot order.
struct TemplateView: View {
    let node: SceneNode

    @Environment(\.sceneMaxColumns) private var maxColumns

    private func slot(_ name: String) -> [SceneNode] {
        node.children.filter { $0.slot == name }
    }

    private func views(_ nodes: [SceneNode]) -> some View {
        ForEach(nodes) { child in
            SceneNodeView(node: child).equatable()
        }
    }

    private func column(_ names: String...) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(names, id: \.self) { name in views(slot(name)) }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    /// Children that name no slot of this template, in their own order.
    private func leftovers(_ template: SceneTemplate?) -> [SceneNode] {
        let known = Set(template?.slots.map(\.name) ?? [])
        return node.children.filter { child in
            guard let slot = child.slot else { return true }
            return !known.contains(slot)
        }
    }

    var body: some View {
        let template = SceneTemplate.named(node.string("name"))
        VStack(alignment: .leading, spacing: 12) {
            if let template, maxColumns > 2 {
                arranged(template)
            } else if let template {
                // Narrow: every slot in the template's order, full width.
                ForEach(template.slots, id: \.name) { item in views(slot(item.name)) }
            }
            views(leftovers(template))
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private func arranged(_ template: SceneTemplate) -> some View {
        switch template.name {
        case "sidebar":
            HStack(alignment: .top, spacing: 14) {
                column("main")
                column("side").frame(width: 280)
            }
        case "dashboard":
            views(slot("header"))
            if !slot("metrics").isEmpty {
                SpanGridLayout(wanted: nil, minCell: 170, cap: maxColumns, spacing: 12, spans: []) {
                    views(slot("metrics"))
                }
            }
            HStack(alignment: .top, spacing: 14) {
                column("main")
                if !slot("side").isEmpty { column("side").frame(width: 280) }
            }
            views(slot("footer"))
        case "incident":
            views(slot("headline"))
            HStack(alignment: .top, spacing: 14) {
                column("status", "detail")
                if !slot("timeline").isEmpty { column("timeline").frame(width: 320) }
            }
            if !slot("actions").isEmpty {
                HStack(alignment: .top, spacing: 10) { views(slot("actions")) }
            }
        default:
            ForEach(template.slots, id: \.name) { item in views(slot(item.name)) }
        }
    }
}

/// One view, no wider than `limit` and as tall as its content is at the
/// width it ends up with.
///
/// `frame(maxWidth:)` with `fixedSize()` gets this wrong for text that
/// wraps: the ideal height it reports is one line, the text then wraps to
/// several, and the lines are drawn over whatever follows. This asks the
/// view how tall it is at the capped width and reports that.
struct CappedWidthLayout: Layout {
    var limit: CGFloat

    private func size(_ proposal: ProposedViewSize, _ subview: LayoutSubview) -> CGSize {
        let natural = subview.sizeThatFits(.unspecified)
        var width = min(natural.width, limit)
        if let offered = proposal.width, offered.isFinite { width = min(width, max(0, offered)) }
        let fitted = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
        return CGSize(width: min(width, fitted.width), height: fitted.height)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        return size(proposal, subview)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let subview = subviews.first else { return }
        subview.place(
            at: bounds.origin, anchor: .topLeading,
            proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

/// Rows of a key-value list: `columns` views per row, in order. The
/// leading columns are as wide as their widest entry and the last one (the
/// value) takes the rest and wraps. Every row is as tall as its tallest
/// cell at those widths, and the same arithmetic measures and places, so
/// the list always reports the height it draws at.
struct KeyValueLayout: Layout {
    var columns: Int
    var horizontalSpacing: CGFloat = 14
    var verticalSpacing: CGFloat = 6

    private struct Arrangement {
        var widths: [CGFloat]
        var rowHeights: [CGFloat]
        var cellHeights: [CGFloat]
        var size: CGSize
    }

    private func arrange(width proposed: CGFloat?, subviews: Subviews) -> Arrangement {
        let columns = max(1, self.columns)
        let rows = (subviews.count + columns - 1) / columns
        var leading = [Double](repeating: 0, count: columns - 1)
        var valueNatural: CGFloat = 0
        for (index, subview) in subviews.enumerated() {
            let column = index % columns
            let natural = subview.sizeThatFits(.unspecified).width
            if column < columns - 1 {
                leading[column] = max(leading[column], Double(natural))
            } else {
                valueNatural = max(valueNatural, natural)
            }
        }
        // With no width on offer, the list is as wide as it would like.
        let gaps = horizontalSpacing * CGFloat(columns - 1)
        let width: CGFloat
        if let proposed, proposed.isFinite {
            width = max(0, proposed)
        } else {
            width = CGFloat(leading.reduce(0, +)) + gaps + valueNatural
        }
        let widths = SceneLayoutMath.keyValueColumns(
            leading: leading, width: Double(width), spacing: Double(horizontalSpacing)
        ).map { CGFloat($0) }

        var rowHeights = [CGFloat](repeating: 0, count: rows)
        var cellHeights = [CGFloat](repeating: 0, count: subviews.count)
        for (index, subview) in subviews.enumerated() {
            let fitted = subview.sizeThatFits(ProposedViewSize(width: widths[index % columns], height: nil))
            cellHeights[index] = fitted.height
            rowHeights[index / columns] = max(rowHeights[index / columns], fitted.height)
        }
        let height = rowHeights.reduce(0, +) + verticalSpacing * CGFloat(max(0, rows - 1))
        return Arrangement(
            widths: widths, rowHeights: rowHeights, cellHeights: cellHeights,
            size: CGSize(width: width, height: height))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        return arrange(width: proposal.width, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let columns = max(1, self.columns)
        let arrangement = arrange(width: bounds.width, subviews: subviews)
        var y = bounds.minY
        for row in 0..<arrangement.rowHeights.count {
            var x = bounds.minX
            for column in 0..<columns {
                let index = row * columns + column
                guard index < subviews.count else { break }
                // A short cell beside a tall one sits level with its first
                // line; in a one-line row that centers it.
                let slack = arrangement.rowHeights[row] - arrangement.cellHeights[index]
                subviews[index].place(
                    at: CGPoint(x: x, y: y + min(slack / 2, 3)), anchor: .topLeading,
                    proposal: ProposedViewSize(width: arrangement.widths[column], height: nil))
                x += arrangement.widths[column] + horizontalSpacing
            }
            y += arrangement.rowHeights[row] + verticalSpacing
        }
    }
}
