import AegisCore
import AegisDesign
import AegisTraining
import SwiftUI

/// The visual language: a dark instrument panel. Thin luminous lines on a
/// near-black blue field, chamfered frames instead of rounded cards, and
/// monospaced labels in small caps. Color carries meaning (tone), never
/// decoration.
public enum Theme {
    public static let void = Palette.void
    public static let deep = Palette.deep
    public static let line = Palette.line
    public static let text = Palette.text
    public static let dim = Palette.dim
    public static let faint = Palette.faint
    public static let ghost = Palette.ghost

    public static let accent = Palette.accent
    public static let ok = Palette.ok
    public static let warn = Palette.warn
    public static let crit = Palette.crit
    public static let info = Palette.info

    /// Smallest comfortable control height. Touch needs 44 pt; a pointer does not.
    #if os(iOS)
    public static let minTarget: CGFloat = 44
    #else
    public static let minTarget: CGFloat = 0
    #endif

    /// The height of the small pills in a row (thread chips, home pages):
    /// about that of the status badges. Shorter than `minTarget` so a row
    /// of them leaves the height to the content; they are wide enough to
    /// hit.
    #if os(iOS)
    public static let pillTarget: CGFloat = 28
    #else
    public static let pillTarget: CGFloat = 0
    #endif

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

    /// Multiplier on every font size (and the few fixed boxes that hold
    /// text), set from the user's text-size choice. Views are rebuilt when
    /// it changes (see RootView), so reading it here is enough.
    ///
    /// Reading it gives that choice times the system's size (`TextSize`),
    /// which the training and food screens are sized by too.
    public static var textScale: CGFloat {
        get { TextSize.scale }
        set { TextSize.chosen = newValue }
    }

    /// A length that should grow and shrink with the text.
    public static func scaled(_ length: CGFloat) -> CGFloat { length * textScale }

    public static func label(_ size: CGFloat = 10) -> Font {
        .system(size: scaled(size), weight: .medium, design: .monospaced)
    }

    public static func body(_ size: CGFloat = 13) -> Font {
        .system(size: scaled(size), weight: .regular, design: .default)
    }

    public static func mono(_ size: CGFloat = 12) -> Font {
        .system(size: scaled(size), weight: .regular, design: .monospaced)
    }

    public static func display(_ size: CGFloat = 30) -> Font {
        .system(size: TextSize.figure(size), weight: .light, design: .rounded)
    }

    public static func heading(_ size: CGFloat = 18) -> Font {
        .system(size: scaled(size), weight: .semibold, design: .default)
    }
}

/// A rectangle with two opposite corners cut, the frame shape used
/// everywhere instead of a rounded rectangle.
public struct ChamferedRect: InsettableShape {
    var cut: CGFloat = 10
    var insetAmount: CGFloat = 0

    public func path(in rect: CGRect) -> Path {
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

    public func inset(by amount: CGFloat) -> ChamferedRect {
        ChamferedRect(cut: cut, insetAmount: insetAmount + amount)
    }

    public init(cut: CGFloat = 10, insetAmount: CGFloat = 0) {
        self.cut = cut
        self.insetAmount = insetAmount
    }
}

/// Small-caps instrument label.
public struct HUDLabel: View {
    let text: String
    var color: Color = Theme.dim
    var size: CGFloat = 10
    /// nil for a heading that wraps rather than end in an ellipsis. Large
    /// text may take a second line, unless `single`.
    var lines: Int? = 1
    var single = false
    /// Smaller, at any text size, rather than cut short.
    var shrinks = false

    public init(
        text: String, color: Color = Theme.dim, size: CGFloat = 10, lines: Int? = 1, single: Bool = false, shrinks: Bool = false
    ) {
        self.text = text
        self.color = color
        self.size = size
        self.lines = lines
        self.single = single
        self.shrinks = shrinks
    }

    public var body: some View {
        Text(text.capitals)
            .font(Theme.label(size))
            .tracking(1.6)
            .foregroundStyle(color)
            .lineLimit(lines == 1 && !single ? TextSize.lines(for: text) : lines)
            .minimumScaleFactor(shrinks ? 0.4 : (TextSize.stacks && lines == 1 ? 0.7 : 1))
            .fixedSize(horizontal: false, vertical: lines == nil)
    }
}

/// The standard frame: translucent fill, hairline border, a brighter
/// accent stroke on the cut corners, and an optional title bar.
public struct HUDPanel<Content: View>: View {
    var title: String?
    var trailing: String?
    /// A short line at the right of the header, before `trailing` and
    /// quieter than the title: a tile's `detail` ("2 rooms").
    var detail: String?
    var tint: Color = Theme.accent
    var padding: CGFloat = 14
    /// The content reaches the panel's edges, cut to its outline; the
    /// padding is the header's only.
    var flush = false
    /// Take all the height offered, so panels sharing a row end level.
    var fillHeight = false
    /// Shows an x in the header that closes the panel.
    var onClose: (() -> Void)?
    /// Folded down to the header: the content is not shown.
    var collapsed = false
    /// Makes the header a control that folds and unfolds the panel.
    var onToggle: (() -> Void)?
    /// Makes the header something to drag, carrying this text.
    var dragID: String?
    /// A context menu: on the Mac the whole panel's (right-click); on a
    /// touch screen the header's only (long press), so that holding a
    /// slider or a button in the content never opens it.
    var menu: PanelMenu?
    /// A small control in the header, before the x.
    var accessory: PanelAccessory?
    @ViewBuilder var content: () -> Content

    public init(
        title: String? = nil, trailing: String? = nil, detail: String? = nil, tint: Color = Theme.accent,
        padding: CGFloat = 14, flush: Bool = false, fillHeight: Bool = false, onClose: (() -> Void)? = nil,
        collapsed: Bool = false, onToggle: (() -> Void)? = nil, dragID: String? = nil,
        menu: PanelMenu? = nil, accessory: PanelAccessory? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.trailing = trailing
        self.detail = detail
        self.tint = tint
        self.padding = padding
        self.flush = flush
        self.fillHeight = fillHeight
        self.onClose = onClose
        self.collapsed = collapsed
        self.onToggle = onToggle
        self.dragID = dragID
        self.menu = menu
        self.accessory = accessory
        self.content = content
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if title != nil || trailing != nil || detail != nil || onClose != nil {
                HStack(spacing: 8) {
                    PanelHandle(name: title ?? "tile", collapsed: collapsed, onToggle: onToggle, dragID: dragID) {
                        HStack(spacing: 8) {
                            Rectangle().fill(tint).frame(width: 3, height: 10)
                            if let title { HUDLabel(text: title, color: tint.opacity(0.9)) }
                            if onToggle != nil {
                                Text("\u{25B8}")
                                    .font(Theme.mono(10))
                                    .foregroundStyle(Theme.faint)
                                    .rotationEffect(.degrees(collapsed ? 0 : 90))
                                    .accessibilityHidden(true)
                            }
                            Spacer(minLength: 8)
                            if let detail { HUDLabel(text: detail, color: Theme.dim).layoutPriority(-1) }
                            // Two short lines side by side read as one
                            // ("2 ROOMS NOW") without a mark between them.
                            if detail != nil, trailing != nil {
                                Text("\u{00B7}").font(Theme.mono(10)).foregroundStyle(Theme.faint)
                                    .accessibilityHidden(true)
                            }
                            if let trailing { HUDLabel(text: trailing, color: Theme.faint, size: 9) }
                        }
                    }
                    #if !os(macOS)
                    .modifier(PanelMenuModifier(menu: menu))
                    #endif
                    if let accessory { PanelAccessoryMark(accessory: accessory) }
                    if let onClose { PanelCloseMark(name: title ?? "tile", action: onClose) }
                }
                .padding(flush ? [.horizontal, .top] : [], padding)
                .padding(flush && collapsed ? .bottom : [], padding)
            }
            if !collapsed {
                content()
                    .transition(.opacity)
            }
        }
        .padding(flush ? 0 : padding)
        .clipShape(ChamferedRect(cut: flush ? 12 : 0, insetAmount: 0))
        .frame(maxWidth: .infinity, maxHeight: fillHeight && !collapsed ? .infinity : nil, alignment: .topLeading)
        .background(
            ChamferedRect(cut: 12)
                .fill(Theme.deep.opacity(0.72))
        )
        .overlay(
            // A gradient cut to the outline, not an outline painted with a
            // gradient: that one is a picture the size of the panel, twice,
            // and the tiles of a wide window held half a gigabyte of them.
            LinearGradient(
                colors: [tint.opacity(0.55), Theme.line, Theme.line, tint.opacity(0.35)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
                .mask(ChamferedRect(cut: 12).strokeBorder(Color.black, lineWidth: 1))
                .allowsHitTesting(false)
        )
        #if os(macOS)
        .modifier(PanelMenuModifier(menu: menu))
        #endif
    }
}

/// A control in a panel's header: a symbol that does one thing.
public struct PanelAccessory {
    /// An SF Symbol.
    var symbol: String
    /// What it does, for the tooltip and a screen reader.
    var label: String
    var action: () -> Void
    /// Not one thing but a choice of several: a menu, the one in effect
    /// checked.
    var choices: [Choice] = []

    public struct Choice: Identifiable {
        public var id: String
        var label: String
        var chosen: Bool
        var action: () -> Void

        public init(id: String, label: String, chosen: Bool, action: @escaping () -> Void) {
            self.id = id
            self.label = label
            self.chosen = chosen
            self.action = action
        }
    }

    public init(symbol: String, label: String, action: @escaping () -> Void) {
        self.symbol = symbol
        self.label = label
        self.action = action
    }

    public init(symbol: String, label: String, choices: [Choice]) {
        self.symbol = symbol
        self.label = label
        self.choices = choices
        action = {}
    }
}

/// An accessory by itself, for a heading that is not a panel's.
public struct PanelAccessoryButton: View {
    let accessory: PanelAccessory

    public init(_ accessory: PanelAccessory) { self.accessory = accessory }

    public var body: some View { PanelAccessoryMark(accessory: accessory) }
}

struct PanelAccessoryMark: View {
    let accessory: PanelAccessory

    @State private var hovering = false

    var body: some View {
        if accessory.choices.isEmpty { mark } else { menu }
    }

    private var menu: some View {
        #if os(watchOS)
        EmptyView()
        #else
        Menu {
            ForEach(accessory.choices) { choice in
                Button(action: choice.action) {
                    if choice.chosen {
                        Label(choice.label, systemImage: "checkmark")
                    } else {
                        Text(choice.label)
                    }
                }
            }
        } label: {
            symbol
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hovering = $0 }
        .help(accessory.label)
        .accessibilityLabel(accessory.label)
        #endif
    }

    private var symbol: some View {
        Image(systemName: accessory.symbol)
            .font(.system(size: Theme.scaled(11), weight: .medium))
            .foregroundStyle(hovering ? Theme.accent : Theme.faint)
            .frame(minWidth: Theme.minTarget > 30 ? Theme.minTarget : 18, minHeight: Theme.minTarget > 30 ? Theme.minTarget : 14)
            .contentShape(Rectangle())
    }

    private var mark: some View {
        symbol
            .onHover { hovering = $0 }
            .onTapGesture(perform: accessory.action)
            .help(accessory.label)
            .accessibilityElement()
            .accessibilityLabel(accessory.label)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { accessory.action() }
    }
}

/// A panel's context menu: one submenu of plain items, and plain items
/// after it.
public struct PanelMenu {
    public struct Item: Identifiable {
        public var id: String
        var label: String
        var action: () -> Void

        public init(id: String, label: String, action: @escaping () -> Void) {
            self.id = id
            self.label = label
            self.action = action
        }
    }

    var title: String
    var items: [Item]
    /// Items of the menu itself, under the submenu.
    var actions: [Item] = []

    public init(title: String, items: [Item], actions: [Item] = []) {
        self.title = title
        self.items = items
        self.actions = actions
    }
}

/// Always applied, so the panel's structure stays the same when the menu
/// comes and goes (a reconnect, a second page): its content keeps its state.
/// With no menu the builder is empty and no menu is shown.
private struct PanelMenuModifier: ViewModifier {
    let menu: PanelMenu?

    func body(content: Content) -> some View {
        content.contextMenu {
            if let menu, !menu.items.isEmpty {
                Menu(menu.title) {
                    ForEach(menu.items) { item in
                        Button(item.label, action: item.action)
                    }
                }
            }
            if let menu {
                ForEach(menu.actions) { item in
                    Button(item.label, action: item.action)
                }
            }
        }
    }
}

/// The part of a panel's header that folds the panel when clicked and moves
/// it when dragged. Plain content when the panel offers neither.
private struct PanelHandle<Label: View>: View {
    let name: String
    let collapsed: Bool
    let onToggle: (() -> Void)?
    let dragID: String?
    @ViewBuilder var label: () -> Label

    var body: some View {
        if let onToggle {
            movable(
                label()
                    .frame(minHeight: Theme.minTarget > 30 ? Theme.minTarget : nil)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onToggle)
                    .help(collapsed ? "Show \(name)" : "Hide \(name). Drag to move it.")
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { onToggle() }
                    .accessibilityValue(collapsed ? "collapsed" : "expanded")
                    .accessibilityHint("Folds or unfolds this tile"))
        } else {
            movable(label())
        }
    }

    @ViewBuilder
    private func movable<V: View>(_ view: V) -> some View {
        if let dragID {
            view.draggable(dragID) {
                HUDLabel(text: name, color: Theme.accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(ChamferedRect(cut: 6).fill(Theme.deep))
            }
        } else {
            view
        }
    }
}

/// The x in a panel's header, like the one on a thread chip.
public struct PanelCloseMark: View {
    let name: String
    let action: () -> Void

    @State private var hovering = false

    public init(name: String, action: @escaping () -> Void) {
        self.name = name
        self.action = action
    }

    public var body: some View {
        Text("\u{00D7}")
            .font(Theme.mono(13))
            .foregroundStyle(hovering ? Theme.warn : Theme.faint)
            .frame(minWidth: Theme.minTarget > 30 ? Theme.minTarget : 18, minHeight: Theme.minTarget > 30 ? Theme.minTarget : 14)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .onTapGesture(perform: action)
            .help("Close \(name)")
            .accessibilityElement()
            .accessibilityLabel("Close \(name)")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action() }
    }
}

/// Faint engineering grid and vignette behind everything.
public struct Backdrop: View {

    public init() {}

    public var body: some View {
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
