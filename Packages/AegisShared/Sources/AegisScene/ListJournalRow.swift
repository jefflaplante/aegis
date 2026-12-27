import AegisDesign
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

/// The track a row's bullet is dragged along, on ground of its own above
/// the row's words: a glyph in a ring for the start and for each stop with
/// its name under it, and under those a thin line with the thumb on it.
/// The ring the thumb is nearest grows and takes its action's colour.
struct ListSliderTrack: View {
    let slider: ListSlider
    /// How far the bullet has been dragged.
    let travel: CGFloat
    let stops: [ListAction]
    /// The bullet as it is at rest: the start of the track.
    let rest: String?

    /// What the start is called: letting go there runs nothing.
    static let startLabel = "Leave"

    static var ring: CGFloat { Theme.scaled(26) }
    static var nearRing: CGFloat { Theme.scaled(34) }
    static var thumb: CGFloat { Theme.scaled(12) }

    var body: some View {
        let offset = CGFloat(slider.offset(travel: Double(travel)))
        let near = slider.stop(travel: Double(travel))
        let action = near > 0 && near <= stops.count ? stops[near - 1] : nil
        let tint = action.map { Theme.mark($0.tone) } ?? Theme.dim
        let track = CGFloat(slider.track)
        // A name has the room between two stops, and no more than fits
        // short of the row's end after the last.
        let room = max(0, min(CGFloat(slider.gap) - 4, Theme.scaled(52)))
        VStack(alignment: .leading, spacing: Theme.scaled(5)) {
            ZStack(alignment: .leading) {
                ring(icon: rest, tint: Theme.dim, near: near == 0).offset(x: -Self.nearRing / 2)
                ForEach(Array(stops.enumerated()), id: \.element.id) { index, stop in
                    ring(icon: stop.icon, tint: Theme.mark(stop.tone), near: index + 1 == near)
                        .offset(x: CGFloat(slider.position(index + 1)) - Self.nearRing / 2)
                }
            }
            .frame(width: track, height: Self.nearRing, alignment: .leading)
            ZStack(alignment: .leading) {
                // The start's name begins where the row does.
                name(Self.startLabel, tint: near == 0 ? Theme.text : Theme.faint)
                    .frame(width: room / 2 + ListBullet.box / 2, alignment: .leading)
                    .offset(x: -ListBullet.box / 2)
                ForEach(Array(stops.enumerated()), id: \.element.id) { index, stop in
                    name(stop.label, tint: index + 1 == near ? Theme.mark(stop.tone) : Theme.faint)
                        .frame(width: room)
                        .offset(x: CGFloat(slider.position(index + 1)) - room / 2)
                }
            }
            .frame(width: track, alignment: .leading)
            ZStack(alignment: .leading) {
                Rectangle().fill(Theme.line).frame(width: track, height: 2)
                Rectangle().fill(tint).frame(width: offset, height: 2)
                    .shadow(color: tint.opacity(0.6), radius: 3)
                Circle().fill(tint)
                    .frame(width: Self.thumb, height: Self.thumb)
                    .shadow(color: tint.opacity(0.7), radius: 5)
                    .offset(x: offset - Self.thumb / 2)
            }
            .frame(width: track, height: Self.thumb, alignment: .leading)
        }
        .animation(.snappy(duration: 0.15), value: near)
        .accessibilityHidden(true)
    }

    private func ring(icon: String?, tint: Color, near: Bool) -> some View {
        let side = near ? Self.nearRing : Self.ring
        return ListIconView(name: icon, size: near ? 20 : 14)
            .frame(width: side, height: side)
            .background(Circle().fill(near ? tint.opacity(0.13) : Color.clear))
            .overlay(Circle().strokeBorder(near ? tint : Theme.line, lineWidth: 1))
            .opacity(near ? 1 : 0.7)
            .frame(width: Self.nearRing, height: Self.nearRing)
    }

    private func name(_ text: String, tint: Color) -> some View {
        Text(verbatim: text)
            .font(Theme.label(9))
            .tracking(1)
            .textCase(.uppercase)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .foregroundStyle(tint)
    }
}
