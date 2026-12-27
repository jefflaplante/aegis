import AegisDesign
import AegisCore
import SwiftUI

// What `surface.rich.v1` adds to a list row (AegisCore/RichScene.swift): a
// lead in a column of its own, a square thumbnail, and a value over a
// quieter line at the row's far end. Drawn by ListNodeView's rows.

/// A row's `lead`: a few characters before the title (a time). Every row
/// of the list keeps the width of the longest (`slot`), so the titles and
/// thumbnails line up; a row without one keeps the column empty.
struct ListLeadColumn: View {
    let lead: String?
    /// The longest lead of the list.
    let slot: String

    var body: some View {
        // One face, one width a character: the longest lead is the widest.
        Text(verbatim: slot)
            .hidden()
            .overlay(alignment: .leading) {
                if let lead { Text(verbatim: lead).foregroundStyle(Theme.dim) }
            }
            .font(Theme.mono(12))
            .monospacedDigit()
            .lineLimit(TextSize.lines)
            .fixedSize()
            .accessibilityHidden(true)
    }
}

/// A row's picture: a small square, fetched and drawn as a scene's `image`
/// is.
struct ListThumbnail: View {
    let thumb: ListThumb
    /// Smaller with `image_size: "s"` (`surface.compact.v1`).
    var points: Double = ListThumb.side

    var body: some View {
        let side = Theme.scaled(CGFloat(points))
        SceneImageView(node: thumb.node, thumbnail: true)
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.line.opacity(0.8), lineWidth: 1))
            .accessibilityHidden(true)
    }
}

/// The far end of a row that has a `value`: the row's `meta` when it has
/// one, the value, and its detail under it, all against the edge.
struct ListValueColumn: View {
    let meta: String?
    let value: String
    let detail: String?
    /// The row's tone: the figure is drawn in it (protein in one colour,
    /// fat in another). Without one it is plain text.
    var tone: Tone? = nil

    var body: some View {
        VStack(alignment: .trailing, spacing: 3) {
            if let meta {
                Text(verbatim: meta).font(Theme.mono(11)).foregroundStyle(Theme.dim)
            }
            Text(verbatim: value)
                .font(.system(size: Theme.scaled(14), weight: .medium))
                .monospacedDigit()
                .foregroundStyle(Theme.color(tone))
            if let detail {
                Text(verbatim: detail)
                    .font(Theme.body(11))
                    .monospacedDigit()
                    .foregroundStyle(Theme.dim)
            }
        }
        .lineLimit(TextSize.lines)
        .fixedSize()
    }
}
