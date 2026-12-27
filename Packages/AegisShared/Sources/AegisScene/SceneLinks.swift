import AegisDesign
import AegisCore
import SwiftUI

// Links the agent attached to what it drew. An address is checked
// (`WebLink`: full http or https only) and handed to the system browser;
// the app never loads it itself.

private struct SceneLinksEnabledKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// False on a wall display, where nobody is there to use a browser.
    public var sceneLinksEnabled: Bool {
        get { self[SceneLinksEnabledKey.self] }
        set { self[SceneLinksEnabledKey.self] = newValue }
    }
}

/// The small arrow that marks something as leading to a web page.
struct LinkMark: View {
    var color: Color = Theme.accent
    var size: CGFloat = 10

    var body: some View {
        Text("\u{2197}")
            .font(Theme.mono(size))
            .foregroundStyle(color)
            .accessibilityHidden(true)
    }
}

/// Makes whatever it wraps open a web page when activated. Without a
/// usable address, or on a wall display, it changes nothing.
struct SceneLinkModifier: ViewModifier {
    let href: String?
    /// Show the arrow in the corner (for nodes that do not draw their own).
    var marked = false

    @Environment(\.openURL) private var openURL
    @Environment(\.sceneLinksEnabled) private var enabled
    @State private var hovering = false

    func body(content: Content) -> some View {
        if enabled, let url = WebLink.url(href) {
            content
                .overlay(alignment: .topTrailing) {
                    if marked { LinkMark(color: Theme.accent.opacity(hovering ? 1 : 0.6)).padding(2) }
                }
                .background(hovering ? Theme.accent.opacity(0.07) : Color.clear)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
                .onTapGesture { openURL(url) }
                .help(url.absoluteString)
                .accessibilityAddTraits(.isLink)
                .accessibilityHint("Opens \(WebLink.host(href) ?? "a web page") in the browser")
                .accessibilityAction { openURL(url) }
        } else {
            content
        }
    }
}

extension View {
    /// The view opens `href` in the browser when activated.
    func sceneLink(_ href: String?, marked: Bool = false) -> some View {
        modifier(SceneLinkModifier(href: href, marked: marked))
    }
}

/// A `link` node: a headline or a reference that opens a web page, with a
/// quieter second line (the source or a date; the site when none is given).
struct LinkNodeView: View {
    let node: SceneNode

    @Environment(\.sceneLinksEnabled) private var enabled
    @State private var hovering = false

    var body: some View {
        let href = node.string("href")
        let live = enabled && WebLink.url(href) != nil
        let tint = live ? Theme.mark(node.tone ?? .accent) : Theme.text
        let detail = node.string("detail") ?? WebLink.host(href)
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(node.string("label") ?? "")
                    .font(Theme.body(13))
                    .lineSpacing(2)
                    .foregroundStyle(hovering && live ? tint : Theme.text)
                    .underline(hovering && live, color: tint.opacity(0.7))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(Theme.mono(10))
                        .foregroundStyle(Theme.dim)
                        .lineLimit(TextSize.lines)
                }
            }
            Spacer(minLength: 4)
            if live { LinkMark(color: tint.opacity(hovering ? 1 : 0.7), size: 12) }
        }
        // Room of its own above and below, so a list of headlines reads as
        // separate items even in a stack with a small gap.
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onHover { hovering = $0 }
        .sceneLink(href)
        .accessibilityElement(children: .combine)
    }
}
