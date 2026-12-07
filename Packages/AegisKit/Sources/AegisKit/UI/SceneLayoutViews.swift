import AegisCore
import SwiftUI

// The agent describes the layout; these views carry it out. The arithmetic
// is in AegisCore (SceneLayoutMath) where it is unit-tested.

/// A grid whose items may cover several columns (`span`).
struct SpanGridLayout: Layout {
    var wanted: Int?
    var minCell: CGFloat?
    var cap: Int
    var spacing: CGFloat
    var spans: [Int?]
    /// Widen the items of a row that is not full. Off for the home board,
    /// where one-column tiles should be the same width in every row.
    var stretchShortRows = true

    /// Containers probe with nil and infinite widths while measuring.
    static func usable(_ width: CGFloat?) -> CGFloat {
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
            cap: cap, width: Double(width), spacing: Double(spacing), stretchShortRows: stretchShortRows)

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
        for height in rowHeights {
            rowTops.append(y)
            y += height + spacing
        }
        let frames = cells.enumerated().map { index, cell in
            CGRect(x: CGFloat(cell.x), y: rowTops[cell.row], width: CGFloat(cell.width), height: rowHeights[cell.row])
        }
        return Arrangement(frames: frames, size: CGSize(width: width, height: max(0, y - spacing)))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        return arrange(width: Self.usable(proposal.width), subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let arrangement = arrange(width: Self.usable(bounds.width), subviews: subviews)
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
            subviews[index].place(
                at: CGPoint(x: x, y: bounds.minY), anchor: .topLeading,
                proposal: ProposedViewSize(width: width, height: bounds.height))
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
    let onAction: (String) -> Void

    @Environment(\.sceneMaxColumns) private var maxColumns

    private func slot(_ name: String) -> [SceneNode] {
        node.children.filter { $0.slot == name }
    }

    private func views(_ nodes: [SceneNode]) -> some View {
        ForEach(nodes) { child in
            SceneNodeView(node: child, onAction: onAction)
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
