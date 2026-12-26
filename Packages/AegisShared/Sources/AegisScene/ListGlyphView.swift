import AegisCore
import SwiftUI

// The journal icons of a list (ListGlyph in AegisCore), drawn as strokes:
// a bullet, and the mark put on it. When a row's bullet turns into another
// (a task is done, moved or struck) the new mark is drawn on, stroke by
// stroke, over the dot that stays.

/// The strokes of a glyph's parts, scaled from the 18-point box to `rect`.
private struct GlyphStrokes: Shape {
    let parts: [ListGlyph.Part]

    func path(in rect: CGRect) -> Path {
        let unit = min(rect.width, rect.height) / CGFloat(ListGlyph.box)
        func at(_ p: ListGlyph.Point) -> CGPoint {
            CGPoint(x: rect.minX + CGFloat(p.x) * unit, y: rect.minY + CGFloat(p.y) * unit)
        }
        var path = Path()
        for part in parts {
            switch part {
            case .dot:
                break
            case .ring(let center, let radius):
                let c = at(center)
                let r = CGFloat(radius) * unit
                path.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
            case .line(let points):
                guard let first = points.first else { continue }
                path.move(to: at(first))
                for point in points.dropFirst() { path.addLine(to: at(point)) }
            case .eye:
                let left = at(ListGlyph.Point(1.8, 9))
                let right = at(ListGlyph.Point(16.2, 9))
                path.move(to: left)
                path.addQuadCurve(to: right, control: at(ListGlyph.Point(9, 0)))
                path.addQuadCurve(to: left, control: at(ListGlyph.Point(9, 18)))
                path.closeSubpath()
            }
        }
        return path
    }
}

/// The filled dots of a glyph's parts.
private struct GlyphDots: Shape {
    let parts: [ListGlyph.Part]

    func path(in rect: CGRect) -> Path {
        let unit = min(rect.width, rect.height) / CGFloat(ListGlyph.box)
        var path = Path()
        for case .dot(let center, let radius) in parts {
            let r = CGFloat(radius) * unit
            path.addEllipse(in: CGRect(
                x: rect.minX + CGFloat(center.x) * unit - r, y: rect.minY + CGFloat(center.y) * unit - r,
                width: r * 2, height: r * 2))
        }
        return path
    }
}

struct ListGlyphView: View {
    let name: String
    /// One colour for the whole glyph (on a swipe button); nil for the
    /// glyph's own inks.
    var tint: Color?
    /// The side of the box, before the text-size setting.
    var size: CGFloat = 18

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// How much of the mark is drawn, 0 to 1.
    @State private var drawn: CGFloat = 1

    /// The cyan of a task moved forward and the violet of one scheduled
    /// into the future log: apart from each other and from every tone.
    private static let migrated = Color(red: 0.353, green: 0.847, blue: 1)
    private static let scheduled = Color(red: 0.725, green: 0.643, blue: 1)

    static func color(_ ink: ListGlyph.Ink) -> Color {
        switch ink {
        case .plain: return Theme.text.opacity(0.9)
        case .done: return Theme.ok
        case .migrated: return migrated
        case .scheduled: return scheduled
        case .priority: return Theme.warn
        case .struck: return Theme.faint
        }
    }

    var body: some View {
        let glyph = ListGlyph.named(name) ?? ListGlyph(base: [.dot(center: ListGlyph.Point(9, 9), radius: 2.6)])
        let side = Theme.scaled(size)
        let width = CGFloat(glyph.stroke) * side / CGFloat(ListGlyph.box)
        let style = StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
        let mark = tint ?? Self.color(glyph.ink)
        // Under a mark the bullet steps back; alone it is the glyph.
        let base = tint ?? (glyph.mark.isEmpty ? mark : (glyph.ink == .struck ? Theme.faint : Theme.dim))
        ZStack {
            GlyphDots(parts: glyph.base).fill(base)
            GlyphStrokes(parts: glyph.base).stroke(base, style: style)
            GlyphDots(parts: glyph.mark).fill(mark).opacity(Double(drawn))
            GlyphStrokes(parts: glyph.mark).trim(from: 0, to: drawn).stroke(mark, style: style)
        }
        .frame(width: side, height: side)
        .onChange(of: name) { _, _ in
            guard !reduceMotion else { return }
            drawn = 0
            withAnimation(.easeOut(duration: 0.32)) { drawn = 1 }
        }
        .accessibilityHidden(true)
    }
}

/// A list icon by name: a journal glyph, or the system symbol of a mail
/// icon. Nothing for a name this build does not know.
struct ListIconView: View {
    let name: String?
    var tint: Color?
    /// The glyph's box, or the symbol's point size times 1.5.
    var size: CGFloat = 18

    var body: some View {
        if let name, ListGlyph.named(name) != nil {
            ListGlyphView(name: name, tint: tint, size: size)
        } else if let symbol = ListIcon.symbol(name) {
            Image(systemName: symbol)
                .font(.system(size: Theme.scaled(size / 1.5), weight: .semibold))
                .foregroundStyle(tint ?? Theme.text)
                .accessibilityHidden(true)
        }
    }
}
