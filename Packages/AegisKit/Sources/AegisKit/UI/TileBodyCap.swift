import AegisCore
import AegisScene
import SwiftUI

/// A home tile's body held to a height (`TileHeight`): what is beyond it
/// scrolls inside the tile, under a header that stays put, and fades at the
/// edge where it is cut.
///
/// Only a tile that may be held is drawn in a scroll view: one with the
/// gateway's `max_height`, one of mostly list, and one found to be far
/// taller than the default (it starts as plain content and changes once).
/// Any other is its content as before, filling the height its row gives it.
///
/// Scrolling inside a scrolling page: the tile's scroll view takes a drag
/// only when its content is taller than the tile; otherwise it is switched
/// off and the drag moves the page (`scrollDisabled`, and no bounce when it
/// fits). On a phone-width board a tile that scrolls is at most 60% of the
/// page's visible height, so there is always page to drag by (iOS does not
/// hand a drag on from a scroll view that reached its end to the one around
/// it). A sideways swipe still turns the page: the tile scrolls only
/// vertically. On the Mac the wheel over the tile scrolls the tile until it
/// reaches its end.
struct CappedTileBody<Content: View>: View {
    /// The gateway's `max_height`, if it sent one.
    let maxHeight: Double?
    /// The tile's scene is mostly a list.
    let mostlyList: Bool
    @ViewBuilder var content: () -> Content

    /// The page's visible height on a phone-width board; nil on a wider one.
    @Environment(\.homeCompactPageHeight) private var compactPage
    /// Found to be far taller than the default cap: drawn in a scroll view
    /// from then on.
    @State private var tall = false
    /// The content is taller than the tile, and where it is cut.
    @State private var cut = TileCut()

    private var cap: TileHeight.Cap {
        TileHeight.cap(
            maxHeight: maxHeight, mostlyList: mostlyList, textScale: Double(Theme.textScale),
            compactPage: compactPage.map(Double.init))
    }

    var body: some View {
        let _ = HangTrail.shared.drawn("CappedTileBody")
        let cap = cap
        if maxHeight != nil || mostlyList || tall {
            TileCapLayout(cap: cap) {
                ScrollView(.vertical, showsIndicators: false) {
                    content()
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .scrollBounceBehavior(.basedOnSize, axes: .vertical)
                .modifier(TileScrollWatch(cut: $cut))
                .scrollDisabled(!cut.overflows)
                .mask { fade }
            }
        } else {
            content()
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                    if Double(height) > cap.threshold { tall = true }
                }
        }
    }

    private static var depth: CGFloat { 22 }

    private var fade: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                .frame(height: cut.above ? Self.depth : 0)
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: cut.below ? Self.depth : 0)
        }
        .animation(.easeOut(duration: 0.15), value: cut)
    }
}

/// Where a tile's scrolling body is cut.
struct TileCut: Equatable {
    /// The content is taller than the tile.
    var overflows = false
    /// Content lies above the top edge, or below the bottom one.
    var above = false
    var below = false
}

/// Follows a tile's scroll view: whether there is more than fits, and on
/// which side. Before macOS 15 and iOS 18 there is no scroll position to
/// read: the tile scrolls whenever it is held and fades at the bottom.
private struct TileScrollWatch: ViewModifier {
    @Binding var cut: TileCut

    func body(content: Content) -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            content.onScrollGeometryChange(for: TileCut.self) { geometry in
                let top = geometry.contentOffset.y + geometry.contentInsets.top
                let bottom = geometry.contentSize.height - geometry.containerSize.height
                return TileCut(overflows: bottom > 0.5, above: top > 1, below: top < bottom - 1)
            } action: { _, now in
                cut = now
            }
        } else {
            content.onAppear { cut = TileCut(overflows: true, above: false, below: true) }
        }
    }
}

/// Sizes a tile's scrolling body: as tall as its content, or the cap when
/// the content is taller than the cap's threshold. A vertical scroll view
/// asked for its height with none offered answers with its content's.
/// In a row made taller by another tile, a held tile shows as much more of
/// its content as the row has room for, rather than empty space.
struct TileCapLayout: Layout {
    var cap: TileHeight.Cap

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let body = subviews.first else { return .zero }
        let ideal = body.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        let natural = Double(ideal.height)
        var height = cap.height(natural: natural)
        if natural > cap.threshold, let offered = proposal.height, offered.isFinite {
            height = min(natural, max(height, Double(offered)))
        }
        return CGSize(width: proposal.width ?? ideal.width, height: CGFloat(height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(
            at: bounds.origin, anchor: .topLeading,
            proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}

private struct HomeCompactPageHeightKey: EnvironmentKey {
    static let defaultValue: CGFloat? = nil
}

extension EnvironmentValues {
    /// The visible height of the home page a tile is on, on a phone-width
    /// board; nil on a wider one and off the home screen.
    var homeCompactPageHeight: CGFloat? {
        get { self[HomeCompactPageHeightKey.self] }
        set { self[HomeCompactPageHeightKey.self] = newValue }
    }
}
