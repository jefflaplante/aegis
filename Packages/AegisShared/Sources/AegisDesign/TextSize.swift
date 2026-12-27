import SwiftUI

/// How large text is drawn: the size chosen inside the app (Aegis has one)
/// times the size set on the iPhone or iPad. Every font of the shared
/// screens, and every fixed box that holds text, is multiplied by `scale`.
/// At the system's standard size nothing differs from the design.
public enum TextSize {
    /// The app's own choice, 1 at standard.
    public static var chosen: CGFloat = 1
    /// What the system's setting adds, 1 at its standard size.
    public private(set) static var system: CGFloat = 1

    /// Past this the rows and buttons of a phone have no room to grow. An
    /// app's own choice may still be larger, and then counts alone.
    public static let ceiling: CGFloat = 1.65

    public static var scale: CGFloat { max(chosen, min(chosen * system, max(ceiling, 1))) }

    /// A length that grows with the text.
    public static func scaled(_ length: CGFloat) -> CGFloat { length * scale }

    /// The same for the big figures. They are easily read as they are, and
    /// grown in full they would push what they stand beside off the screen.
    public static func figure(_ length: CGFloat) -> CGFloat { length * max(chosen, min(scale, 1.25)) }

    /// For a text that has one line in the design: it takes more once it is
    /// so large that it would end in an ellipsis.
    public static var lines: Int { stacks ? 3 : 1 }

    /// The lines a short label may take: never more than it has words, so
    /// that a word is made smaller rather than broken in two.
    public static func lines(for label: String) -> Int {
        guard stacks else { return 1 }
        return min(2, max(1, label.split(separator: " ").count))
    }

    /// Whether what stands side by side in the design should stand in a
    /// column instead.
    public static var stacks: Bool { rearranges && scale > 1.2 }

    /// A phone's width has no room for large text in the design's rows. A
    /// Mac's window does, and keeps them at every size.
    #if os(macOS)
    static var rearranges = false
    #else
    static var rearranges = true
    #endif

    /// How far a short label may shrink to stay whole.
    public static var shrink: CGFloat { rearranges && scale > 1 ? 0.7 : 1 }

    /// For a label at the end of a line that may take several lines. (At the
    /// standard size it has one, and stays exactly where it is.)
    public static var trailing: TextAlignment { stacks ? .trailing : .leading }

    /// Room above and below the text of a row, which the row's own height
    /// gives at the standard size.
    public static var rowPadding: CGFloat { stacks ? 6 : 0 }

    /// The body text of each system size over that of the standard one.
    /// Smaller than standard changes nothing: the design's text is small.
    public static func factor(_ size: DynamicTypeSize) -> CGFloat {
        switch size {
        case .xSmall, .small, .medium, .large: return 1
        case .xLarge: return 19.0 / 17
        case .xxLarge: return 21.0 / 17
        case .xxxLarge: return 23.0 / 17
        case .accessibility1: return 28.0 / 17
        default: return 33.0 / 17
        }
    }

    public static func follow(_ size: DynamicTypeSize) { system = factor(size) }
}

private struct FollowsTextSize: ViewModifier {
    @Environment(\.dynamicTypeSize) private var size

    func body(content: Content) -> some View {
        TextSize.follow(size)
        // Fonts are sized when a view is built, so a new size builds the
        // screen again.
        return content.id(TextSize.system)
    }
}

public extension View {
    /// Put once, around everything a window shows: its text then follows
    /// the size set on the iPhone or iPad. (A Mac has no such setting.)
    func followsTextSize() -> some View { modifier(FollowsTextSize()) }
}

/// Side by side in the design, one under the other in large text.
public struct RowOrColumn<Content: View>: View {
    private let spacing: CGFloat
    private let alignment: HorizontalAlignment
    private let content: Content

    public init(spacing: CGFloat = 8, alignment: HorizontalAlignment = .leading, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.alignment = alignment
        self.content = content()
    }

    public var body: some View {
        if TextSize.stacks {
            VStack(alignment: alignment, spacing: spacing) { content }
        } else {
            HStack(spacing: spacing) { content }
        }
    }
}
