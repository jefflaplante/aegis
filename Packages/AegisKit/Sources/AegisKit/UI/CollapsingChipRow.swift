import AegisCore
import SwiftUI

/// How many times a chip was asked its size, in a debug build (see
/// `ChipSizeProbe`). The thread bar's tests hold it to a budget.
enum ChipMeasurements {
    @MainActor static var count = 0
}

/// Lays out its one subview as it is and counts each time it is asked
/// its size. Only in a debug build: a release build adds nothing.
struct ChipSizeProbe: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        MainActor.assumeIsolated { ChipMeasurements.count += 1 }
        return subviews.first?.sizeThatFits(proposal) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
    }
}

extension View {
    /// Counts how often this chip is asked its size, in a debug build.
    @ViewBuilder func chipSizeProbe() -> some View {
        #if DEBUG
        ChipSizeProbe { self }
        #else
        self
        #endif
    }
}

/// A row of chips that drop their names from the right as it narrows (see
/// `ChipCollapse`). Each subview is a `ViewThatFits` of the chip with its
/// name and then without, both at their own width: the row offers a named
/// chip just its named width, and the others nothing, so each picks its
/// own form. Asked for its ideal width it gives the narrowest it can be,
/// every chip a number, so a `ViewThatFits` around it moves on to a
/// scrolling row only when even that does not fit. Inside a scroll view it
/// is given the width it is seen in (`width`) and is as wide as its chips:
/// wider than that only when even the numbers do not fit, and it scrolls.
struct CollapsingChipRow: Layout {
    var spacing: CGFloat
    /// The width the row is seen in, when what it is offered is not that:
    /// inside a scroll view, which offers any width. Nil: the offer.
    var width: CGFloat?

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
        let shown = widths(named(width ?? proposal.width, cache), cache)
        let total = shown.reduce(0, +) + spacing * CGFloat(max(shown.count - 1, 0))
        return CGSize(width: total, height: cache.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let shown = widths(named(width ?? bounds.width, cache), cache)
        var x = bounds.minX
        for (index, subview) in subviews.enumerated() {
            subview.place(
                at: CGPoint(x: x, y: bounds.midY), anchor: .leading,
                proposal: ProposedViewSize(width: shown[index], height: cache.height))
            x += shown[index] + spacing
        }
    }
}
