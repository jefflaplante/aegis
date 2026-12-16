import SwiftUI
#if canImport(WidgetKit)
import WidgetKit
#endif

// What the Home Screen and Lock Screen widgets share. The views that use
// these are plain SwiftUI and are told their size, so they can be drawn
// (and tested) outside a widget.

/// The sizes the widgets come in.
public enum GlanceFamily: Sendable {
    /// Home Screen, the small square.
    case small
    /// Home Screen, two squares wide.
    case medium
    /// Lock Screen, the circle.
    case circular
    /// Lock Screen, the three-line rectangle.
    case rectangular

    /// The Lock Screen draws in one tint over the wallpaper, so nothing
    /// there may depend on a color.
    public var isLockScreen: Bool { self == .circular || self == .rectangular }
}

#if canImport(WidgetKit) && os(iOS)
public extension GlanceFamily {
    init(_ family: WidgetFamily) {
        switch family {
        case .systemMedium: self = .medium
        case .accessoryCircular: self = .circular
        case .accessoryRectangular: self = .rectangular
        default: self = .small
        }
    }
}
#endif

public enum GlanceStyle {
    public static func label(_ size: CGFloat = 10) -> Font { .system(size: size, weight: .medium, design: .monospaced) }
    public static func mono(_ size: CGFloat = 11) -> Font { .system(size: size, weight: .regular, design: .monospaced) }
    public static func body(_ size: CGFloat = 13) -> Font { .system(size: size, weight: .regular, design: .default) }
    public static func display(_ size: CGFloat = 30) -> Font { .system(size: size, weight: .light, design: .rounded) }

    /// Behind every Home Screen widget, in light and dark alike: the
    /// app's own field.
    public static var background: some View {
        LinearGradient(colors: [Palette.deep, Palette.void], startPoint: .top, endPoint: .bottom)
    }
}

/// A widget's heading: small capitals in the accent color.
public struct GlanceLabel: View {
    private let text: String
    private let color: Color
    private let size: CGFloat

    public init(_ text: String, color: Color = Palette.accent, size: CGFloat = 10) {
        self.text = text
        self.color = color
        self.size = size
    }

    public var body: some View {
        Text(text.uppercased()).font(GlanceStyle.label(size)).tracking(1.5).foregroundStyle(color).lineLimit(1)
    }
}

/// A thin bar: how much of a whole.
public struct GlanceBar: View {
    private let fraction: Double
    private let tint: Color
    private let height: CGFloat

    public init(_ fraction: Double, tint: Color = Palette.accent, height: CGFloat = 5) {
        self.fraction = fraction.isFinite ? min(1, max(0, fraction)) : 0
        self.tint = tint
        self.height = height
    }

    public var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Rectangle().fill(Palette.line)
                Rectangle().fill(tint).frame(width: geometry.size.width * CGFloat(fraction))
            }
        }
        .frame(height: height)
    }
}

/// What a widget shows before the app has left it anything to draw.
public struct GlanceEmpty: View {
    private let title: String
    private let symbol: String
    private let hint: String
    private let family: GlanceFamily

    public init(_ title: String, symbol: String, hint: String = "Open Aegis", family: GlanceFamily) {
        self.title = title
        self.symbol = symbol
        self.hint = hint
        self.family = family
    }

    public var body: some View {
        Group {
            switch family {
            case .circular:
                Image(systemName: symbol).font(.system(size: 20))
            case .rectangular:
                VStack(alignment: .leading, spacing: 2) {
                    Label(title, systemImage: symbol).font(.headline)
                    Text(hint).font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            case .small, .medium:
                VStack(alignment: .leading, spacing: 6) {
                    GlanceLabel(title)
                    Spacer(minLength: 0)
                    Text(hint).font(GlanceStyle.body(13)).foregroundStyle(Palette.dim)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title). \(hint).")
    }
}

/// The face of a button on a Home Screen widget: a small outlined chip.
/// It is taller than it looks, so a thumb finds it.
public struct GlanceChip: View {
    private let text: String
    private let tint: Color

    public init(_ text: String, tint: Color = Palette.accent) {
        self.text = text
        self.tint = tint
    }

    public var body: some View {
        Text(text.uppercased()).font(GlanceStyle.label(9)).tracking(1).foregroundStyle(tint).lineLimit(1)
            .padding(.horizontal, 6).padding(.vertical, 4)
            .background(tint.opacity(0.12))
            .overlay(Rectangle().stroke(tint.opacity(0.6), lineWidth: 1))
            .padding(.leading, 8).padding(.bottom, 10)
            .contentShape(Rectangle())
    }
}
