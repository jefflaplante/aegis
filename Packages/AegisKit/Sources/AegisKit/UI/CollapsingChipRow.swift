import AegisCore
import SwiftUI

/// A row of chips that drop their names from the right as it narrows (see
/// `ChipCollapse`). Each subview is a `ViewThatFits` of the chip with its
/// name and then without, both at their own width: the row offers a named
/// chip just its named width, and the others nothing, so each picks its
/// own form. Asked for its ideal width it gives the narrowest it can be,
/// every chip a number, so a `ViewThatFits` around it moves on to a
/// scrolling row only when even that does not fit.
struct CollapsingChipRow: Layout {
    var spacing: CGFloat

    struct Cache {
        var full: [CGFloat] = []
        var compact: [CGFloat] = []
        var height: CGFloat = 0
    }

    func makeCache(subviews: Subviews) -> Cache { measure(subviews) }

    func updateCache(_ cache: inout Cache, subviews: Subviews) { cache = measure(subviews) }

    private func measure(_ subviews: Subviews) -> Cache {
        var cache = Cache()
        for subview in subviews {
            let full = subview.sizeThatFits(.unspecified)
            let compact = subview.sizeThatFits(ProposedViewSize(width: 0, height: nil))
            cache.full.append(full.width)
            cache.compact.append(min(compact.width, full.width))
            cache.height = max(cache.height, full.height, compact.height)
        }
        return cache
    }

    /// How many chips keep their names in `width`; none when even the
    /// numbers overflow (the row is then cut at its edge).
    private func named(_ width: CGFloat?, _ cache: Cache) -> Int {
        guard let width else { return 0 }
        guard width.isFinite else { return cache.full.count }
        return ChipCollapse.named(
            full: cache.full.map(Double.init), compact: cache.compact.map(Double.init),
            spacing: Double(spacing), width: Double(width)) ?? 0
    }

    private func widths(_ named: Int, _ cache: Cache) -> [CGFloat] {
        cache.full.indices.map { $0 < named ? cache.full[$0] : cache.compact[$0] }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let shown = widths(named(proposal.width, cache), cache)
        let width = shown.reduce(0, +) + spacing * CGFloat(max(shown.count - 1, 0))
        return CGSize(width: width, height: cache.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let shown = widths(named(bounds.width, cache), cache)
        var x = bounds.minX
        for (index, subview) in subviews.enumerated() {
            subview.place(
                at: CGPoint(x: x, y: bounds.midY), anchor: .leading,
                proposal: ProposedViewSize(width: shown[index], height: cache.height))
            x += shown[index] + spacing
        }
    }
}
