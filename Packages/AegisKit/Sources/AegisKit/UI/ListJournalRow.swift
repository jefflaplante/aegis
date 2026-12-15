import AegisCore
import SwiftUI

// The parts of a list row that make it a journal's bullet (ListJournal in
// AegisCore): the marks and the bullet before the title, and the track the
// bullet is dragged along.

/// What lies before a journal row's title: its nesting, its marks, its
/// bullet. Every row of a list keeps room for the most marks any row has,
/// so the bullets line up.
struct ListBullet: View {
    let item: ListItem
    /// The icon drawn as the bullet: the row's own, or that of the action
    /// it waits on.
    let icon: String?
    /// How many marks the list keeps room for.
    let slots: Int
    /// Hidden while the bullet is out on its track.
    var lifted = false
    /// Run by a tap on the bullet. Nil: the bullet takes no tap.
    var onTap: (() -> Void)?
    /// Told where the bullet is, in the window.
    var onFrame: (CGRect) -> Void = { _ in }

    static var indentStep: CGFloat { Theme.scaled(14) }
    static var markWidth: CGFloat { Theme.scaled(11) }
    static var box: CGFloat { Theme.scaled(22) }

    /// The width of everything before the title.
    static func width(indent: Int, slots: Int) -> CGFloat {
        CGFloat(indent) * indentStep + CGFloat(slots) * markWidth + box
    }

    /// The middle of the bullet, from the row's leading edge.
    static func center(indent: Int, slots: Int) -> CGFloat {
        width(indent: indent, slots: slots) - box / 2
    }

    var body: some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: CGFloat(item.indent) * Self.indentStep, height: 1)
            HStack(spacing: 0) {
                ForEach(item.signifiers, id: \.self) { name in
                    ListIconView(name: name, size: 11).frame(width: Self.markWidth)
                }
            }
            .frame(width: CGFloat(slots) * Self.markWidth, alignment: .trailing)
            bullet
        }
    }

    @ViewBuilder
    private var bullet: some View {
        let glyph = ListIconView(name: icon, tint: ListGlyph.named(icon) == nil ? Theme.mark(item.tone) : nil)
            .frame(width: Self.box, height: Self.box)
            .opacity(lifted ? 0 : 1)
            .contentShape(Rectangle())
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { onFrame($0) }
        if let onTap {
            glyph.onTapGesture(perform: onTap)
        } else {
            glyph
        }
    }
}

/// The track a row's bullet is dragged along: a thin line from where the
/// bullet rests, a glyph at each stop, and the bullet itself, which takes
/// the glyph of the stop it is nearest and grows.
struct ListSliderTrack: View {
    let slider: ListSlider
    /// How far the bullet has been dragged.
    let travel: CGFloat
    let stops: [ListAction]
    /// The bullet as it is at rest: the start of the track.
    let rest: String?

    var body: some View {
        let offset = CGFloat(slider.offset(travel: Double(travel)))
        let near = slider.stop(travel: Double(travel))
        let action = near > 0 && near <= stops.count ? stops[near - 1] : nil
        let tint = action.map { Theme.mark($0.tone) } ?? Theme.dim
        let side = ListBullet.box
        ZStack(alignment: .leading) {
            Rectangle().fill(Theme.line).frame(width: CGFloat(slider.track), height: 1)
            Rectangle().fill(tint).frame(width: offset, height: 1.5)
                .shadow(color: tint.opacity(0.6), radius: 3)
            // The start: letting go here runs nothing.
            Circle().strokeBorder(Theme.dim, lineWidth: 1)
                .frame(width: 7, height: 7)
                .offset(x: -3.5)
                .opacity(near == 0 ? 0 : 1)
            ForEach(Array(stops.enumerated()), id: \.element.id) { index, stop in
                ListIconView(name: stop.icon, size: 14)
                    .frame(width: side, height: side)
                    .opacity(index + 1 == near ? 0 : 0.5)
                    .offset(x: CGFloat(slider.position(index + 1)) - side / 2)
            }
            ListIconView(name: action?.icon ?? rest)
                .frame(width: side, height: side)
                .scaleEffect(near == 0 ? 1.15 : 1.55)
                .shadow(color: tint.opacity(0.7), radius: 6)
                .offset(x: offset - side / 2)
                .animation(.snappy(duration: 0.15), value: near)
        }
        .frame(width: CGFloat(slider.track), height: side, alignment: .leading)
        .accessibilityHidden(true)
    }
}
