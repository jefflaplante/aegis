import AegisCore
import SwiftUI

/// The visual language: a dark instrument panel. Thin luminous lines on a
/// near-black blue field, chamfered frames instead of rounded cards, and
/// monospaced labels in small caps. Color carries meaning (tone), never
/// decoration.
public enum Theme {
    public static let void = Color(hex: 0x04070C)
    public static let deep = Color(hex: 0x0A111B)
    public static let line = Color(hex: 0x1D3346)
    public static let text = Color(hex: 0xD9ECF7)
    public static let dim = Color(hex: 0x6F8799)
    /// Tertiary text. The darkest shade that still clears 4.5:1 against the
    /// panel and window backgrounds, so it is safe for small labels.
    public static let faint = Color(hex: 0x66809A)
    /// Decoration only (inactive marks, the offline avatar). Too dark for text.
    public static let ghost = Color(hex: 0x3A4E5F)

    /// Smallest comfortable control height. Touch needs 44 pt; a pointer does not.
    #if os(iOS)
    public static let minTarget: CGFloat = 44
    #else
    public static let minTarget: CGFloat = 0
    #endif

    public static let accent = Color(hex: 0x5BE1FF)
    public static let ok = Color(hex: 0x4FF2B8)
    public static let warn = Color(hex: 0xFFB85C)
    public static let crit = Color(hex: 0xFF5A78)
    public static let info = Color(hex: 0x93A9FF)

    public static func color(_ tone: Tone?) -> Color {
        switch tone {
        case .accent: return accent
        case .ok: return ok
        case .warn: return warn
        case .crit: return crit
        case .info: return info
        case .muted: return dim
        case .neutral, .none: return text
        }
    }

    /// Tone for data marks, where "neutral" should still read as the accent.
    public static func mark(_ tone: Tone?) -> Color {
        switch tone {
        case .none, .neutral: return accent
        default: return color(tone)
        }
    }

    public static func label(_ size: CGFloat = 10) -> Font {
        .system(size: size, weight: .medium, design: .monospaced)
    }

    public static func body(_ size: CGFloat = 13) -> Font {
        .system(size: size, weight: .regular, design: .default)
    }

    public static func mono(_ size: CGFloat = 12) -> Font {
        .system(size: size, weight: .regular, design: .monospaced)
    }

    public static func display(_ size: CGFloat = 30) -> Font {
        .system(size: size, weight: .light, design: .rounded)
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity)
    }
}

/// A rectangle with two opposite corners cut, the frame shape used
/// everywhere instead of a rounded rectangle.
struct ChamferedRect: InsettableShape {
    var cut: CGFloat = 10
    var insetAmount: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: insetAmount, dy: insetAmount)
        let c = min(cut, min(r.width, r.height) / 2)
        var path = Path()
        path.move(to: CGPoint(x: r.minX + c, y: r.minY))
        path.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        path.addLine(to: CGPoint(x: r.maxX, y: r.maxY - c))
        path.addLine(to: CGPoint(x: r.maxX - c, y: r.maxY))
        path.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        path.addLine(to: CGPoint(x: r.minX, y: r.minY + c))
        path.closeSubpath()
        return path
    }

    func inset(by amount: CGFloat) -> ChamferedRect {
        ChamferedRect(cut: cut, insetAmount: insetAmount + amount)
    }
}

/// Small-caps instrument label.
struct HUDLabel: View {
    let text: String
    var color: Color = Theme.dim
    var size: CGFloat = 10

    var body: some View {
        Text(text.uppercased())
            .font(Theme.label(size))
            .tracking(1.6)
            .foregroundStyle(color)
            .lineLimit(1)
    }
}

/// The standard frame: translucent fill, hairline border, a brighter
/// accent stroke on the cut corners, and an optional title bar.
struct HUDPanel<Content: View>: View {
    var title: String?
    var trailing: String?
    var tint: Color = Theme.accent
    var padding: CGFloat = 14
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if title != nil || trailing != nil {
                HStack(spacing: 8) {
                    Rectangle().fill(tint).frame(width: 3, height: 10)
                    if let title { HUDLabel(text: title, color: tint.opacity(0.9)) }
                    Spacer(minLength: 8)
                    if let trailing { HUDLabel(text: trailing, color: Theme.faint, size: 9) }
                }
            }
            content()
        }
        .padding(padding)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(
            ChamferedRect(cut: 12)
                .fill(Theme.deep.opacity(0.72))
        )
        .overlay(
            ChamferedRect(cut: 12)
                .strokeBorder(
                    LinearGradient(
                        colors: [tint.opacity(0.55), Theme.line, Theme.line, tint.opacity(0.35)],
                        startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 1)
        )
    }
}

/// Faint engineering grid and vignette behind everything.
struct Backdrop: View {
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Theme.void))

            let glow = Gradient(colors: [Theme.accent.opacity(0.10), .clear])
            context.fill(
                Path(CGRect(origin: .zero, size: size)),
                with: .radialGradient(
                    glow, center: CGPoint(x: size.width * 0.22, y: size.height * 0.18),
                    startRadius: 0, endRadius: max(size.width, size.height) * 0.7))

            let step: CGFloat = 32
            var grid = Path()
            var x: CGFloat = 0
            while x <= size.width {
                grid.move(to: CGPoint(x: x, y: 0))
                grid.addLine(to: CGPoint(x: x, y: size.height))
                x += step
            }
            var y: CGFloat = 0
            while y <= size.height {
                grid.move(to: CGPoint(x: 0, y: y))
                grid.addLine(to: CGPoint(x: size.width, y: y))
                y += step
            }
            context.stroke(grid, with: .color(Theme.line.opacity(0.22)), lineWidth: 0.5)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}
