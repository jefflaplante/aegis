import AegisDesign
import AegisCore
import SwiftUI

// Renders a scene graph sent by the agent. Each node type maps to one view
// drawn in the Aegis style. The agent chooses what to show, its tone and
// how it is laid out (nesting, span, grow, size); never colors or code. Unknown node types render as a small placeholder so
// a newer gateway cannot break an older client.

/// Ticks a checklist item: (item id, done) -> whether it was sent. Set
/// where ticking works (home tiles); nil elsewhere, and the list is then
/// shown without working boxes.
public typealias SceneCheck = (String, Bool) -> Bool

private struct SceneCheckKey: EnvironmentKey {
    static let defaultValue: SceneCheck? = nil
}

extension EnvironmentValues {
    public var sceneCheck: SceneCheck? {
        get { self[SceneCheckKey.self] }
        set { self[SceneCheckKey.self] = newValue }
    }
}

private struct SceneActionsEnabledKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// False on a tile the owner shares with a household member: the
    /// gateway refuses its actions, so they are drawn disabled.
    public var sceneActionsEnabled: Bool {
        get { self[SceneActionsEnabledKey.self] }
        set { self[SceneActionsEnabledKey.self] = newValue }
    }
}

private struct SceneListActionsKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Whether a `list` node's actions run on this device alone: true on
    /// the demo's home tiles. Against a gateway they go through
    /// `sceneListLive`; with neither, a list is rows and their details.
    public var sceneListActions: Bool {
        get { self[SceneListActionsKey.self] }
        set { self[SceneListActionsKey.self] = newValue }
    }
}

private struct SceneListInSheetKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Whether a `list` node is drawn in a sheet (PluginSheetView): every
    /// row is on show, the sheet scrolls, and the sheet shows the Undo
    /// strip where it stays in view.
    public var sceneListInSheet: Bool {
        get { self[SceneListInSheetKey.self] }
        set { self[SceneListInSheetKey.self] = newValue }
    }
}

private struct SceneMaxColumnsKey: EnvironmentKey {
    static let defaultValue = 6
}

extension EnvironmentValues {
    /// Upper bound on grid columns; narrow layouts lower it.
    public var sceneMaxColumns: Int {
        get { self[SceneMaxColumnsKey.self] }
        set { self[SceneMaxColumnsKey.self] = newValue }
    }
}

/// Where a pressed `action` node goes: the model, for the widget the scene
/// belongs to (nil for the canvas). A value that compares and not a
/// closure handed down the tree, so a scene drawn again with the same
/// nodes is the same views.
public struct SceneAction: Equatable {
    let target: SceneActionTarget
    let widgetID: String?

    public init(target: SceneActionTarget, widgetID: String?) {
        self.target = target
        self.widgetID = widgetID
    }

    public static func == (lhs: SceneAction, rhs: SceneAction) -> Bool {
        lhs.target === rhs.target && lhs.widgetID == rhs.widgetID
    }

    @MainActor
    func callAsFunction(_ actionID: String, plugin: Bool = false, form: [String: String]? = nil) {
        target.activate(actionID: actionID, widgetID: widgetID, plugin: plugin, form: form)
    }

    /// A `slider` node was let go at `value`. False when nothing was sent.
    @MainActor
    func slider(_ nodeID: String, value: Double) -> Bool {
        guard let widgetID else { return false }
        return target.setSlider(widgetID: widgetID, nodeID: nodeID, value: value)
    }
}

/// What runs a scene's actions: the app model against the gateway, or the
/// plugins in this app (`LocalSceneTarget`).
public protocol SceneActionTarget: AnyObject {
    @MainActor func activate(actionID: String, widgetID: String?, plugin: Bool, form: [String: String]?)
    @MainActor func setSlider(widgetID: String, nodeID: String, value: Double) -> Bool
}

private struct SceneBusyActionsKey: EnvironmentKey {
    static let defaultValue: Set<String> = []
}

extension EnvironmentValues {
    /// The ids of this tile's buttons that wait on a plugin's tool.
    public var sceneBusyActions: Set<String> {
        get { self[SceneBusyActionsKey.self] }
        set { self[SceneBusyActionsKey.self] = newValue }
    }
}

private struct SceneActionKey: EnvironmentKey {
    static let defaultValue: SceneAction? = nil
}

extension EnvironmentValues {
    /// Set where a scene's actions run (the canvas, the owner's tiles);
    /// nil elsewhere, and a press then does nothing.
    public var sceneAction: SceneAction? {
        get { self[SceneActionKey.self] }
        set { self[SceneActionKey.self] = newValue }
    }
}

func sceneNumber(_ value: Double) -> String { SceneFormat.number(value) }

/// One node and everything under it. Equal while its node is: used with
/// `.equatable()`, so a parent drawn again (a tile's frame, another
/// widget's update) does not draw an unchanged subtree again.
public struct SceneNodeView: View, Equatable {
    /// Nodes that are small by nature and keep their own size in a row.
    static func hugs(_ node: SceneNode) -> Bool {
        (node.type == "icon" || node.type == "badge" || isPill(node) || MediaAction.isRound(node)
            || ChipText.isChip(node) || CompactScene.isLink(node))
            && node.number("grow") == nil && node.number("width") == nil
    }

    /// A small square button: one day of a tracker.
    static func isSquare(_ node: SceneNode) -> Bool {
        node.type == "action" && node.string("style") == "square"
    }

    /// A home device its scene asks to draw as a pill.
    static func isPill(_ node: SceneNode) -> Bool {
        node.type == EntityNodeSpec.nodeType && node.string("style") == EntityStyle.pill.rawValue
    }

    let node: SceneNode

    @Environment(\.sceneMaxColumns) private var maxColumns

    public static func == (lhs: SceneNodeView, rhs: SceneNodeView) -> Bool { lhs.node == rhs.node }

    public init(node: SceneNode) {
        self.node = node
    }

    public var body: some View {
        let _ = HangTrail.shared.drawn("SceneNodeView")
        // The subtree walk runs only for a node that has an address.
        if node.type == "link" || (node.string("href") != nil
            && (node.contains(type: EntityNodeSpec.nodeType) || node.contains(type: CameraNodeSpec.nodeType)
                || node.contains(type: CameraWallSpec.nodeType) || node.contains(type: CameraTimelineSpec.nodeType)
                || node.contains(type: HouseSpec.nodeType))) {
            // A link draws its own arrow and handles its own address. A
            // device row or a camera, or anything holding one, takes taps
            // itself, so an address on it is ignored: a link there would
            // swallow or double up a tap on a switch.
            content
                .modifier(EntityCrowdModifier(node: node))
                .modifier(NodeLayoutModifier(node: node))
        } else {
            // Any node may carry an address: the whole node opens it.
            content
                .sceneLink(node.string("href"), marked: true)
                .modifier(EntityCrowdModifier(node: node))
                .modifier(NodeLayoutModifier(node: node))
        }
    }

    @ViewBuilder
    private var content: some View {
        switch node.type {
        case "stack": stack.padding(CGFloat(node.number("pad") ?? 0))
        case "grid": grid
        case "template": TemplateView(node: node)
        case "panel":
            HUDPanel(title: node.string("title"), trailing: node.string("subtitle"), tint: Theme.mark(node.tone)) {
                if node.number("height") != nil {
                    // A panel with a fixed height scrolls its contents and
                    // keeps its title in place.
                    ScrollView(.vertical, showsIndicators: true) {
                        VStack(alignment: .leading, spacing: 10) { children }
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 10) { children }
                }
            }
            // A panel that asks for the accent is the one to look at.
            .overlay {
                if node.tone == .accent {
                    ChamferedRect(cut: 12).fill(Theme.accent.opacity(0.07)).allowsHitTesting(false)
                }
            }
        case "spacer":
            let size = CGFloat(node.number("size") ?? 12)
            Color.clear.frame(width: size, height: size)
        case "divider":
            Rectangle().fill(Theme.line).frame(height: 1)
        // `style: "chip"` is a small boxed label (SceneRichViews.swift).
        case "text": if ChipText.isChip(node) { ChipTextView(node: node) } else { text.modifier(SheetProse()) }
        case "markdown":
            MarkdownView(text: node.string("value") ?? "", color: Theme.color(node.tone))
                .modifier(SheetProse())
        case "checklist": ChecklistView(node: node)
        // Rows that are swiped for actions (ListNodeView.swift).
        case ListSpec.nodeType: ListNodeView(node: node)
        case "forecast": ForecastView(node: node)
        case "html": HTMLNodeView(node: node)
        case "icon": IconNodeView(node: node)
        case "image": SceneImageView(node: node)
        case "link": LinkNodeView(node: node)
        // A usable `source` binds the value to a home device
        // (SourcedNodeView.swift); without one the node is drawn as always.
        case "metric": if EntitySourceSpec(node) == nil { MetricView(node: node) } else { RegisteredNodeView(kind: .sourced, node: node) { MetricView(node: node) } }
        case "gauge": if EntitySourceSpec(node) == nil { GaugeView(node: node) } else { RegisteredNodeView(kind: .sourced, node: node) { GaugeView(node: node) } }
        case "progress":
            // With a `playhead` the bar moves with its track (SceneMediaViews.swift).
            if let playhead = Playhead(node) {
                PlayheadProgressView(node: node, playhead: playhead)
            } else {
                ProgressBarView(node: node)
            }
        // A number set by dragging (SceneMediaViews.swift).
        case SliderSpec.nodeType: SliderNodeView(node: node)
        case "spark": if EntitySourceSpec(node) == nil { SparkNodeView(node: node) } else { RegisteredNodeView(kind: .sourced, node: node) { SparkNodeView(node: node) } }
        case "chart": ChartView(node: node)
        // Goal rings and time on lanes (SceneHealthViews.swift).
        case RingsSpec.nodeType: RingsView(node: node)
        case SpansSpec.nodeType: SpansView(node: node)
        case "status_list": StatusListView(node: node)
        case "timeline": TimelineListView(node: node)
        case "log": LogView(node: node)
        case "table": TableView(node: node)
        case "kv": KeyValueView(node: node)
        case "graph": GraphView(node: node)
        case "path": PathNodeView(node: node)
        case "action": ActionView(node: node)
        // Drawn by the app, where it has home devices and cameras.
        case EntityNodeSpec.nodeType: RegisteredNodeView(kind: .entity, node: node) { EmptyView() }
        case CameraNodeSpec.nodeType: RegisteredNodeView(kind: .camera, node: node) { EmptyView() }
        case CameraTimelineSpec.nodeType: RegisteredNodeView(kind: .cameraTimeline, node: node) { EmptyView() }
        case HouseSpec.nodeType: RegisteredNodeView(kind: .house, node: node) { EmptyView() }
        case CameraWallSpec.nodeType: RegisteredNodeView(kind: .cameraWall, node: node) { EmptyView() }
        // A split-flap board (FlapBoardView.swift).
        case FlapBoardSpec.nodeType: FlapBoardNodeView(node: node)
        // Declared to the gateway in ClientNode.catalog.
        case "badge": BadgeView(node: node)
        default:
            // A node type another client declared, or one newer than this
            // build: skip it rather than show a placeholder.
            EmptyView()
        }
    }

    private var children: some View {
        ForEach(node.children) { child in
            SceneNodeView(node: child).equatable()
        }
    }

    @ViewBuilder
    private var stack: some View {
        let gap = CGFloat(node.number("gap") ?? 10)
        let align = node.string("align") ?? "start"
        switch node.string("axis") ?? "v" {
        case "h":
            if CompactScene.wraps(node), !node.children.isEmpty {
                // `wrap` (`surface.compact.v1`): each child its own width,
                // the rest onto the next line.
                FlowLayout(spacing: gap) {
                    ForEach(node.children) { child in
                        SceneNodeView(node: child).equatable().fixedSize(horizontal: true, vertical: false)
                    }
                }
                // `align` on a row is across it: each line's children
                // sit in its middle already. The lines start at the left.
                .frame(maxWidth: .infinity, alignment: .leading)
            } else if !node.children.isEmpty, node.children.allSatisfy({ ChipText.isChip($0) && SceneNodeView.hugs($0) }) {
                chips(gap: gap)
            } else if !node.children.isEmpty, node.children.allSatisfy({ SceneNodeView.isPill($0) }) {
                // A strip of device pills: they keep their size and wrap
                // onto another line when the row is full.
                FlowLayout(spacing: gap) { children }
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if !node.children.isEmpty, node.children.allSatisfy({ SceneNodeView.isSquare($0) }) {
                // A tracker's days: squares of one size that go onto
                // another line when the tile is narrower than the row.
                FlowLayout(spacing: gap) { children }
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if !node.children.isEmpty, node.children.allSatisfy({ SceneNodeView.hugs($0) && MediaAction.isRound($0) }) {
                // A row of round buttons (previous, pause, next): they keep
                // their size and sit together, in the middle unless the
                // scene says which side.
                let side = node.string("align")
                HStack(spacing: gap) { children }
                    .frame(maxWidth: .infinity, alignment: side == "start" ? .leading : (side == "end" ? .trailing : .center))
            } else if node.children.contains(where: { $0.number("grow") != nil }) {
                // The agent weighted the children: share the width as asked.
                WeightedRowLayout(spacing: gap, weights: node.children.map { $0.number("grow") ?? 0 }, centered: align == "center") {
                    children
                }
            } else {
                // Children share the width equally, except the ones that
                // are small by nature (a symbol, a badge): those keep their
                // own size, so a label next to an icon sits next to it and
                // not half a tile away.
                let compact = node.children.contains { SceneNodeView.hugs($0) }
                HStack(alignment: compact ? .center : .top, spacing: gap) {
                    ForEach(node.children) { child in
                        if SceneNodeView.hugs(child) {
                            SceneNodeView(node: child).equatable()
                        } else {
                            SceneNodeView(node: child).equatable()
                                .frame(maxWidth: .infinity, alignment: compact ? .leading : .topLeading)
                        }
                    }
                }
            }
        case "z":
            ZStack { children }
        default:
            let horizontal: HorizontalAlignment = align == "center" ? .center : (align == "end" ? .trailing : .leading)
            let frameAlign: Alignment = align == "center" ? .top : (align == "end" ? .topTrailing : .topLeading)
            VStack(alignment: horizontal, spacing: gap) {
                ForEach(Array(node.children.enumerated()), id: \.element.id) { index, child in
                    // A heading part-way down starts a new group: give it
                    // room above, whatever gap the agent chose.
                    SceneNodeView(node: child).equatable()
                        .padding(.top, index > 0 && SceneNodeView.startsGroup(child) ? Theme.scaled(10) : 0)
                }
            }
            .frame(maxWidth: .infinity, alignment: frameAlign)
        }
    }

    /// A text node used as a heading (title, display or label style, or
    /// bold), or a column that opens with one.
    static func startsGroup(_ node: SceneNode) -> Bool {
        switch node.type {
        case "text":
            if let style = node.string("style"), ["title", "display", "label"].contains(style) { return true }
            return node.string("weight") == "bold"
        case "stack":
            guard (node.string("axis") ?? "v") == "v", let first = node.children.first, first.type == "text" else {
                return false
            }
            return startsGroup(first)
        default:
            return false
        }
    }

    /// A row of chips and nothing else: each keeps its own width, and one
    /// that does not fit goes onto the next line.
    private func chips(gap: CGFloat) -> some View {
        FlowLayout(spacing: gap) { children }
            .environment(\.chipMayShrink, true)
    }

    @ViewBuilder
    private var grid: some View {
        if !node.children.isEmpty, node.children.allSatisfy({ ChipText.isChip($0) }) {
            // Columns of one width would put a long chip over the next one.
            chips(gap: CGFloat(node.number("gap") ?? 10))
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            cells
        }
    }

    private var cells: some View {
        let gap = CGFloat(node.number("gap") ?? 10)
        // Columns of compact readings need a clear gutter, or one reading's
        // value runs into the next one's name. The rows keep the agent's gap.
        let readings = !node.children.isEmpty
            && node.children.allSatisfy { $0.type == "metric" && $0.string("size") == "s" }
        return SpanGridLayout(
            wanted: node.number("columns").map { Int($0) },
            minCell: node.number("min_cell").map { CGFloat($0) },
            cap: maxColumns, spacing: readings ? max(gap, Theme.scaled(22)) : gap,
            spans: node.children.map { $0.number("span").map { Int($0) } },
            rowSpacing: gap
        ) { children }
    }

    /// One run of text, shaped by the agent: `style` picks the role,
    /// `size`, `weight` and `italic` adjust it, `align` places it.
    private var text: some View {
        let value = node.string("value") ?? ""
        let color = Theme.color(node.tone)
        let style = node.string("style") ?? "body"

        // Base size, weight and design for the style.
        var points: CGFloat
        var weight: Font.Weight
        var design: Font.Design
        switch style {
        case "display": (points, weight, design) = (34, .light, .rounded)
        case "title": (points, weight, design) = (18, .semibold, .default)
        case "caption": (points, weight, design) = (11, .regular, .default)
        case "mono": (points, weight, design) = (12, .regular, .monospaced)
        case "label": (points, weight, design) = (10, .medium, .monospaced)
        default: (points, weight, design) = (13, .regular, .default)
        }
        switch node.string("size") {
        case "xs": points *= 0.8
        case "s": points *= 0.9
        case "l": points *= 1.25
        case "xl": points *= 1.6
        default: break
        }
        switch node.string("weight") {
        case "regular": weight = .regular
        case "medium": weight = .medium
        case "bold": weight = .bold
        default: break
        }
        let italic: Bool
        if case .bool(let flag)? = node.raw["italic"] { italic = flag } else { italic = false }

        let alignment: Alignment
        let lines: TextAlignment
        switch node.string("align") {
        case "center": (alignment, lines) = (.center, .center)
        case "end": (alignment, lines) = (.trailing, .trailing)
        default: (alignment, lines) = (.leading, .leading)
        }

        return Text(style == "label" ? value.capitals : value)
            .font(.system(size: Theme.scaled(points), weight: weight, design: design))
            .italic(italic)
            .foregroundStyle(color)
            // `lines` (`surface.compact.v1`): cut with an ellipsis.
            .lineLimit(CompactScene.lines(node))
            .truncationMode(.tail)
            .multilineTextAlignment(lines)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: alignment)
            .textSelection(.enabled)
    }
}

// MARK: Scalar readouts

public struct MetricView: View {
    let node: SceneNode

    public init(node: SceneNode) {
        self.node = node
    }

    public var body: some View {
        let tint = Theme.mark(node.tone)
        // "s": one reading among several (humidity, wind, ...), drawn as a
        // single row: symbol, name, value.
        if node.string("size") == "s" {
            compact(tint: tint)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                HUDLabel(text: node.string("label") ?? "", size: 10)
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    // A weather symbol keeps its own colours; any other
                    // symbol takes the reading's tone, like the value.
                    if RichIcon.symbol(node.string("icon")) != nil {
                        SceneIcon(name: node.string("icon"), points: 28, tone: Self.iconTone(node))
                            .padding(.trailing, 3)
                    }
                    Text(SceneFormat.metricText(node) ?? "–")
                        .font(Theme.display(32))
                        .foregroundStyle(tint)
                        .shadow(color: tint.opacity(0.45), radius: 8)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    if let unit = node.string("unit") {
                        Text(unit).font(Theme.label(12)).foregroundStyle(Theme.dim)
                    }
                }
                if let delta = node.string("delta") { deltaLine(delta, tint: tint, size: 11) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
    }

    private func deltaLine(_ delta: String, tint: Color, size: CGFloat) -> some View {
        let trend = node.string("trend") ?? "flat"
        let glyph = trend == "up" ? "▲" : (trend == "down" ? "▼" : "◆")
        return Text("\(glyph) \(delta)").font(Theme.label(size)).foregroundStyle(tint.opacity(0.8))
    }

    /// The tone of a reading's symbol: none for a weather symbol (its own
    /// colours, as always), else the reading's, accent when it has none.
    static func iconTone(_ node: SceneNode) -> Tone? {
        RichIcon.isWeather(node.string("icon")) ? nil : (node.tone ?? .accent)
    }

    /// The widest a compact reading's name-to-value row gets, in points.
    static let compactWidth: CGFloat = 230

    private func compact(tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            // Four to a row on a phone leaves no room for name and value
            // side by side: the name then goes above, rather than away.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 7) {
                    compactName
                    Spacer(minLength: 6)
                    compactValue(tint: tint).layoutPriority(1)
                }
                VStack(alignment: .leading, spacing: 2) {
                    compactName
                    compactValue(tint: tint)
                }
            }
            if let delta = node.string("delta") { deltaLine(delta, tint: tint, size: 10) }
        }
        .padding(.vertical, 3)
        // The name and its value stay within reach of each other. In a wide
        // cell the spare width is left after the value, so it widens the
        // gutter between two columns of readings, not the pair itself.
        .frame(maxWidth: Theme.scaled(Self.compactWidth), alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var compactName: some View {
        HStack(alignment: .center, spacing: 7) {
            if RichIcon.symbol(node.string("icon")) != nil {
                SceneIcon(name: node.string("icon"), points: 17, tone: Self.iconTone(node))
                    .frame(width: Theme.scaled(20))
            }
            HUDLabel(text: node.string("label") ?? "", color: Theme.dim, size: 11)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    private func compactValue(tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(SceneFormat.metricText(node) ?? "–")
                .font(Theme.mono(16))
                .foregroundStyle(node.tone == nil ? Theme.text : tint)
                .lineLimit(1)
                .minimumScaleFactor(TextSize.stacks ? 0.5 : 0.7)
                .layoutPriority(1)
            if let unit = node.string("unit") {
                Text(unit).font(Theme.label(11)).foregroundStyle(Theme.dim)
                    .lineLimit(1).minimumScaleFactor(0.6)
            }
        }
    }
}

/// The days ahead, side by side: the day, a symbol, high and low, and one
/// more line (rain, wind). Equal columns that wrap when the tile is narrow.
private struct ForecastView: View {
    let node: SceneNode

    var body: some View {
        let days = node.objects("days")
        // The days share the whole width, however wide the tile is.
        FillRowsLayout(minCell: Theme.scaled(72), spacing: 6) {
            ForEach(Array(days.enumerated()), id: \.offset) { _, day in
                VStack(spacing: 4) {
                    HUDLabel(text: day["label"]?.stringValue ?? "", color: Theme.dim, size: 11)
                    if let symbol = WeatherIcon.symbol(day["icon"]?.stringValue) {
                        WeatherSymbol(symbol: symbol, points: 24, tone: nil)
                            .frame(height: Theme.scaled(28))
                            .accessibilityLabel(WeatherIcon.spoken(day["icon"]?.stringValue ?? ""))
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        if let high = day["high"]?.stringValue, !high.isEmpty {
                            Text(high).font(Theme.mono(15)).foregroundStyle(Theme.text)
                        }
                        if let low = day["low"]?.stringValue, !low.isEmpty {
                            Text(low).font(Theme.mono(13)).foregroundStyle(Theme.dim)
                        }
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    if let detail = day["detail"]?.stringValue, !detail.isEmpty {
                        Text(detail).font(Theme.mono(12)).foregroundStyle(Theme.info)
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.vertical, 6)
                .background(ChamferedRect(cut: 5).fill(Theme.line.opacity(0.28)))
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A to-do list. On a home tile each row is a checkbox the user ticks; the
/// box changes at once and the gateway confirms by sending the tile back.
private struct ChecklistView: View {
    let node: SceneNode

    @Environment(\.sceneCheck) private var check
    /// Ticks made here that the gateway has not sent back yet.
    @State private var pending: [String: Bool] = [:]

    var body: some View {
        let items = node.objects("items")
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                let id = item["id"]?.stringValue ?? ""
                let stored: Bool = { if case .bool(let on)? = item["done"] { return on } else { return false } }()
                let done = pending[id] ?? stored
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Image(systemName: done ? "checkmark.square.fill" : "square")
                        .font(.system(size: Theme.scaled(14)))
                        .foregroundStyle(done ? Theme.ok : (check == nil ? Theme.faint : Theme.accent))
                        .frame(minWidth: Theme.minTarget > 30 ? Theme.minTarget : nil, minHeight: Theme.minTarget > 30 ? Theme.minTarget : nil)
                        .contentShape(Rectangle())
                        .onTapGesture { toggle(id, to: !done) }
                        .accessibilityLabel(done ? "Done: \(item["label"]?.stringValue ?? "")" : "Not done: \(item["label"]?.stringValue ?? "")")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { toggle(id, to: !done) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item["label"]?.stringValue ?? "")
                            .font(Theme.body(13))
                            .strikethrough(done, color: Theme.dim)
                            .foregroundStyle(done ? Theme.dim : Theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                        if let detail = item["detail"]?.stringValue, !detail.isEmpty {
                            Text(detail).font(Theme.mono(11)).foregroundStyle(Theme.faint)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .sceneLink(item["href"]?.stringValue)
                    Spacer(minLength: 0)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // What the gateway sends back is the truth: drop the local ticks.
        .onChange(of: items) { _, _ in pending = [:] }
    }

    private func toggle(_ id: String, to done: Bool) {
        guard let check, !id.isEmpty else { return }
        withAnimation(.easeInOut(duration: 0.15)) { pending[id] = done }
        if !check(id, done) {
            // Not sent (offline): the box goes back.
            withAnimation(.easeInOut(duration: 0.15)) { pending[id] = nil }
        }
    }
}

/// A weather symbol in its own colors (a yellow sun, a grey cloud, blue
/// rain), or in one color when the agent gave the node a tone.
struct WeatherSymbol: View {
    let symbol: String
    let points: Double
    let tone: Tone?

    var body: some View {
        let image = Image(systemName: symbol)
            .font(.system(size: Theme.scaled(CGFloat(points))))
        if let tone {
            image.symbolRenderingMode(.hierarchical).foregroundStyle(Theme.color(tone))
        } else {
            image.symbolRenderingMode(.multicolor).foregroundStyle(Theme.text)
        }
    }
}

/// Any icon a scene names (`RichIcon.symbol`), wherever it stands: a
/// weather symbol in its own colours unless a tone is given, every other
/// symbol in one colour, the tone's. Draws nothing for an unknown name.
struct SceneIcon: View {
    let name: String?
    let points: Double
    let tone: Tone?

    var body: some View {
        if let name, let symbol = RichIcon.symbol(name) {
            Group {
                if RichIcon.isWeather(name) {
                    WeatherSymbol(symbol: symbol, points: points, tone: tone)
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: Theme.scaled(CGFloat(points))))
                        .foregroundStyle(Theme.color(tone))
                }
            }
            .accessibilityLabel(RichIcon.spoken(name))
        }
    }
}

/// An `icon` node: one symbol, with an optional caption under it.
private struct IconNodeView: View {
    let node: SceneNode

    var body: some View {
        let name = node.string("name") ?? ""
        if RichIcon.symbol(name) != nil {
            VStack(spacing: 4) {
                SceneIcon(name: name, points: WeatherIcon.points(size: node.string("size")), tone: node.tone)
                if let label = node.string("label"), !label.isEmpty {
                    HUDLabel(text: label, color: Theme.dim, size: 9)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(node.string("label") ?? WeatherIcon.spoken(name))
        }
    }
}

/// A short status word in a pill. Declared by this client, not built into
/// the gateway (ClientNode.catalog).
private struct BadgeView: View {
    let node: SceneNode

    var body: some View {
        let tint = Theme.mark(node.tone)
        let solid = node.string("style") != "outline"
        Text((node.string("label") ?? "").capitals)
            .font(Theme.label(9))
            .tracking(1.2)
            .lineLimit(TextSize.lines)
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(tint.opacity(solid ? 0.16 : 0)))
            .overlay(Capsule().strokeBorder(tint.opacity(solid ? 0.35 : 0.7), lineWidth: 1))
            .fixedSize()
            .accessibilityLabel(node.string("label") ?? "")
    }
}

public struct GaugeView: View {
    let node: SceneNode
    /// A bound gauge with no reading and no fallback: an em dash in place
    /// of the number, and an empty dial.
    var missing = false

    public init(node: SceneNode, missing: Bool = false) {
        self.node = node
        self.missing = missing
    }

    public var body: some View {
        let value = node.number("value") ?? 0
        // `sig_digits` rounds the figure only; the dial keeps the exact value.
        let figure = missing ? EntitySourceResolver.emDash
            : SceneFormat.number(value, sigDigits: SceneFormat.sigDigits(node))
        let low = node.number("min") ?? 0
        let high = node.number("max") ?? 100
        let span = high - low
        let fraction = span > 0 && !missing ? min(1, max(0, (value - low) / span)) : 0
        let tint = Theme.mark(node.tone)
        let style = node.string("style") ?? "arc"

        if style == "bar" {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    HUDLabel(text: node.string("label") ?? "")
                    Spacer()
                    Text(figure + (node.string("unit") ?? "")).font(Theme.mono(12)).foregroundStyle(tint)
                }
                SegmentedBar(fraction: fraction, tint: tint)
            }
        } else {
            let sweep = style == "ring" ? 360.0 : 270.0
            let start = style == "ring" ? -90.0 : 135.0
            VStack(spacing: 6) {
                ZStack {
                    Canvas { context, size in
                        let radius = min(size.width, size.height) / 2 - 6
                        let center = CGPoint(x: size.width / 2, y: size.height / 2)
                        var track = Path()
                        track.addArc(center: center, radius: radius, startAngle: .degrees(start), endAngle: .degrees(start + sweep), clockwise: false)
                        context.stroke(track, with: .color(Theme.line), style: StrokeStyle(lineWidth: 5, lineCap: .butt, dash: [2, 3]))
                        var arc = Path()
                        arc.addArc(center: center, radius: radius, startAngle: .degrees(start), endAngle: .degrees(start + sweep * fraction), clockwise: false)
                        context.drawLayer { layer in
                            layer.addFilter(.shadow(color: tint.opacity(0.7), radius: 6))
                            layer.stroke(arc, with: .color(tint), style: StrokeStyle(lineWidth: 5, lineCap: .butt))
                        }
                    }
                    if let center = GaugeCenter(node) {
                        // The ring's own words, in place of the number.
                        GaugeCenterText(center: center, tint: tint)
                    } else {
                        VStack(spacing: 0) {
                            Text(figure).font(Theme.display(24)).foregroundStyle(tint)
                            if let unit = node.string("unit") {
                                Text(unit).font(Theme.label(9)).foregroundStyle(Theme.dim)
                            }
                        }
                    }
                }
                // A fixed square: a flexible one takes the height of
                // whatever column it lands in and leaves the dial adrift.
                .frame(width: TextSize.figure(116), height: TextSize.figure(116))
                .animation(.easeInOut(duration: 0.4), value: fraction)
                if let label = node.string("label") { HUDLabel(text: label) }
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(node.string("label") ?? "Gauge")
            .accessibilityValue(GaugeCenter(node)?.spoken ?? (figure + " " + (node.string("unit") ?? "")))
        }
    }
}

/// A bar made of discrete lit cells.
public struct SegmentedBar: View {
    let fraction: Double
    let tint: Color
    var cells = 28

    public init(fraction: Double, tint: Color, cells: Int = 28) {
        self.fraction = fraction
        self.tint = tint
        self.cells = cells
    }

    public var body: some View {
        Canvas { context, size in
            let gap: CGFloat = 2
            let width = (size.width - gap * CGFloat(cells - 1)) / CGFloat(cells)
            let lit = Int((fraction * Double(cells)).rounded())
            for index in 0..<cells {
                let rect = CGRect(x: CGFloat(index) * (width + gap), y: 0, width: max(1, width), height: size.height)
                context.fill(Path(rect), with: .color(index < lit ? tint : Theme.line.opacity(0.6)))
            }
        }
        .frame(height: 8)
        .shadow(color: tint.opacity(0.35), radius: 4)
    }
}

private struct ProgressBarView: View {
    let node: SceneNode

    var body: some View {
        let fraction = min(1, max(0, node.number("value") ?? 0))
        let tint = Theme.mark(node.tone)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if let label = node.string("label") {
                    Text(label).font(Theme.body(12)).foregroundStyle(Theme.text).lineLimit(TextSize.lines)
                }
                Spacer()
                Text("\(Int((fraction * 100).rounded()))%").font(Theme.mono(11)).foregroundStyle(tint)
            }
            SegmentedBar(fraction: fraction, tint: tint)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(node.string("label") ?? "Progress")
        .accessibilityValue("\(Int((fraction * 100).rounded())) percent")
    }
}

// MARK: Lists

private struct StatusListView: View {
    let node: SceneNode

    private func color(_ state: String) -> Color {
        switch state {
        case "ok": return Theme.ok
        case "warn": return Theme.warn
        case "crit": return Theme.crit
        case "busy": return Theme.info
        default: return Theme.dim
        }
    }

    private func row(_ item: [String: JSONValue], state: String, tint: Color, showDetail: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Rectangle()
                .fill(tint)
                .frame(width: 7, height: 7)
                .rotationEffect(.degrees(45))
                .shadow(color: tint.opacity(0.8), radius: 4)
            // Two lines before cutting off: "Dec 10: raise the 401(k)…" is
            // the whole point of the row.
            Text(item["label"]?.stringValue ?? "")
                .font(Theme.body(13)).foregroundStyle(Theme.text)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if WebLink.url(item["href"]?.stringValue) != nil { LinkMark() }
            Spacer(minLength: 6)
            if showDetail, let detail = item["detail"]?.stringValue {
                Text(detail).font(Theme.mono(11)).foregroundStyle(Theme.dim).lineLimit(1).fixedSize()
            }
            HUDLabel(text: state, color: tint, size: 9).fixedSize()
        }
    }

    var body: some View {
        let items = node.objects("items")
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                let state = item["state"]?.stringValue ?? "unknown"
                let tint = color(state)
                // With room, show the detail; without it, drop the detail
                // rather than squeeze the name down to a letter.
                ViewThatFits(in: .horizontal) {
                    row(item, state: state, tint: tint, showDetail: true)
                    row(item, state: state, tint: tint, showDetail: false)
                }
                .accessibilityElement(children: .combine)
                .sceneLink(item["href"]?.stringValue)
            }
        }
    }
}

private struct TimelineListView: View {
    let node: SceneNode

    var body: some View {
        let events = node.objects("events")
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(events.enumerated()), id: \.offset) { index, event in
                let tint = Theme.mark(event["tone"]?.stringValue.flatMap(Tone.init(rawValue:)))
                HStack(alignment: .top, spacing: 10) {
                    Circle().strokeBorder(tint, lineWidth: 1.5).frame(width: 9, height: 9).padding(.top, 3)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            if let time = event["time"]?.stringValue {
                                Text(time).font(Theme.mono(10)).foregroundStyle(Theme.dim)
                            }
                            Text(event["label"]?.stringValue ?? "").font(Theme.body(13)).foregroundStyle(Theme.text)
                            if WebLink.url(event["href"]?.stringValue) != nil { LinkMark() }
                        }
                        if let detail = event["detail"]?.stringValue {
                            Text(detail).font(Theme.body(11)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.bottom, 12)
                }
                // The connector runs behind the row so it spans the row's
                // full height whatever the text wraps to.
                .background(alignment: .topLeading) {
                    if index < events.count - 1 {
                        Rectangle().fill(Theme.line).frame(width: 1).padding(.leading, 4).padding(.top, 14)
                    }
                }
                .sceneLink(event["href"]?.stringValue)
            }
        }
    }
}

private struct LogView: View {
    let node: SceneNode

    private func color(_ level: String?) -> Color {
        switch level {
        case "error": return Theme.crit
        case "warn": return Theme.warn
        case "debug": return Theme.faint
        default: return Theme.text.opacity(0.85)
        }
    }

    var body: some View {
        // Show the tail: a log is read from the newest line.
        let lines = Array(node.objects("lines").suffix(200))
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if let ts = line["ts"]?.stringValue {
                        Text(ts).font(Theme.mono(10)).foregroundStyle(Theme.faint)
                    }
                    Text(line["text"]?.stringValue ?? "")
                        .font(Theme.mono(11))
                        .foregroundStyle(color(line["level"]?.stringValue))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Theme.void.opacity(0.55))
        .overlay(Rectangle().strokeBorder(Theme.line, lineWidth: 1))
        .textSelection(.enabled)
    }
}

private struct TableView: View {
    let node: SceneNode

    /// The widest a cell gets before its text wraps, in points at
    /// standard text size.
    static let cellLimit: CGFloat = 320

    var body: some View {
        // Columns are as wide as their content, so values are never cut
        // off mid-number. When that does not fit, the table scrolls
        // sideways instead of squeezing its columns.
        ViewThatFits(in: .horizontal) {
            grid
            ScrollView(.horizontal, showsIndicators: false) { grid }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    private var grid: some View {
        let columns = node.strings("columns")
        let rows = Array(node.rows("rows").prefix(200))
        let links = node.strings("row_links")
        return Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 7) {
            GridRow {
                ForEach(Array(columns.enumerated()), id: \.offset) { _, column in
                    HUDLabel(text: column, color: Theme.accent.opacity(0.8), size: 9).fixedSize()
                }
            }
            Rectangle().fill(Theme.line).frame(height: 1).gridCellUnsizedAxes(.horizontal)
            ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, row in
                // A row with an address: every cell opens it, and the first
                // one is marked.
                let href = rowIndex < links.count ? links[rowIndex] : nil
                let linked = WebLink.url(href) != nil
                GridRow {
                    ForEach(Array(row.enumerated()), id: \.offset) { column, cell in
                        // Short values stay on one line; a long cell wraps
                        // inside a readable width, and the row is as tall
                        // as its tallest cell.
                        CappedWidthLayout(limit: Theme.scaled(Self.cellLimit)) {
                            Text(linked && column == 0 ? "\(cell) \u{2197}" : cell)
                                .font(Theme.mono(12))
                                .foregroundStyle(linked && column == 0 ? Theme.accent : Theme.text)
                                .lineLimit(4)
                                .multilineTextAlignment(.leading)
                        }
                        .sceneLink(href)
                    }
                }
            }
        }
    }
}

private struct KeyValueView: View {
    let node: SceneNode

    var body: some View {
        let pairs = node.objects("pairs")
        let hasIcons = pairs.contains { RichIcon.symbol($0["icon"]?.stringValue) != nil }
        // Not SwiftUI's Grid: it can report a shorter height than it draws
        // when values wrap, and the next node then lands on top of the
        // last rows.
        KeyValueLayout(columns: hasIcons ? 3 : 2) {
            ForEach(Array(pairs.enumerated()), id: \.offset) { _, pair in
                let href = pair["href"]?.stringValue
                let linked = WebLink.url(href) != nil
                HUDLabel(text: pair["k"]?.stringValue ?? "")
                if hasIcons {
                    // One column for the symbols, so they line up.
                    if let name = pair["icon"]?.stringValue, RichIcon.symbol(name) != nil {
                        // The pair's tone colours its symbol as it does
                        // its value; a weather symbol keeps its own.
                        SceneIcon(
                            name: name, points: 14,
                            tone: RichIcon.isWeather(name)
                                ? nil : (pair["tone"]?.stringValue.flatMap(Tone.init(rawValue:)) ?? .accent))
                    } else {
                        Color.clear.frame(width: 1, height: 1)
                    }
                }
                Text(linked ? "\(pair["v"]?.stringValue ?? "") \u{2197}" : (pair["v"]?.stringValue ?? ""))
                    .font(Theme.mono(12))
                    .foregroundStyle(linked ? Theme.accent : Theme.color(pair["tone"]?.stringValue.flatMap(Tone.init(rawValue:))))
                    .multilineTextAlignment(.leading)
                    .sceneLink(href)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }
}

// MARK: Interaction

/// A control the agent placed on the surface. Activating it reports the
/// action id to the gateway, which turns it into a user turn, or, for a
/// button with a `plugin` call on a plugin's tile, runs that tool and
/// answers: the button is busy until then. Actions that carry a `confirm`
/// text need a second, deliberate tap; a plugin's button asks its question
/// in the app's dialog instead (DecisionDialog). `style: "square"` is a small square
/// that is filled in (`on`) or not: one day of a tracker. `style: "round"`
/// with an `icon` is a round button that shows only the symbol; an `icon`
/// on a plain button is drawn before its label. A button with an `image`
/// is drawn as that picture with its label under it. A button with a `sheet`
/// opens that sheet of its plugin, as a row with one does; it is filled in
/// when its tone is the accent.
private struct ActionView: View {
    let node: SceneNode

    @Environment(\.sceneActionsEnabled) private var enabled
    @Environment(\.sceneAction) private var action
    @Environment(\.sceneBusyActions) private var busyActions
    @Environment(\.sceneListActions) private var demo
    @Environment(\.sceneListLive) private var live
    @State private var armed = false
    /// Whether a plugin's button is asking its `confirm` question.
    @State private var asking = false
    /// In the demo a square is flipped on this device only.
    @State private var flipped = false
    /// The form a plugin's button asks for before it runs.
    @State private var formAsk: ActionFormAsk?

    private var plugin: Bool { PluginButtons.isPlugin(node) }
    private var busy: Bool { node.string("action_id").map(busyActions.contains) ?? false }
    /// The id of a button that opens a sheet; nil for any other.
    private var sheetID: String? { SheetButton.actionID(node) }
    /// Whether the button does anything here: one that opens a sheet needs
    /// a gateway that opens them (the demo has none, and opens nothing).
    private var usable: Bool { enabled && !busy && (sheetID == nil || demo || live?.openButtonSheet != nil) }

    private func press() {
        guard enabled, !busy, let actionID = node.string("action_id") else { return }
        if sheetID != nil {
            live?.openButtonSheet?(actionID, SheetButton.title(node))
            return
        }
        if node.string("confirm") != nil, plugin {
            // A plugin's button asks in the app's own dialog.
            asking = true
            return
        }
        if node.string("confirm") != nil, !armed {
            armed = true
            Task {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                armed = false
            }
            return
        }
        armed = false
        fire(actionID)
    }

    /// A plugin's button with a form asks for it first; the others go.
    private func fire(_ actionID: String) {
        if plugin, let form = ActionForm(node.raw["form"]) {
            let label = node.string("label") ?? "Run"
            formAsk = ActionFormAsk(
                id: "action:\(actionID)", form: form, title: label, button: form.submit ?? "Done",
                draftKey: demo ? nil : action?.widgetID.map { PluginButtons.key(widgetID: $0, actionID: actionID) }
            ) { values in
                send(actionID, form: values)
            }
            return
        }
        send(actionID, form: nil)
    }

    private func send(_ actionID: String, form: [String: String]?) {
        if demo, plugin {
            // A round button (pause, next) changes nothing in the demo.
            if !MediaAction.isRound(node) { withAnimation(.easeInOut(duration: 0.15)) { flipped.toggle() } }
            return
        }
        action?(actionID, plugin: plugin, form: form)
    }

    /// The question a plugin's button with a `confirm` text asks first.
    private var question: Decision? {
        guard asking, let actionID = node.string("action_id"), let confirm = node.string("confirm") else { return nil }
        let label = node.string("label") ?? "Run"
        return Decision(
            id: "action:\(actionID)",
            // "Close the day · 2 left" is asked about as "Close the day".
            label: label.components(separatedBy: " \u{00B7} ").first ?? label,
            title: confirm,
            confirmTitle: label.components(separatedBy: " \u{00B7} ").first ?? label,
            confirm: { _ in
                asking = false
                if enabled, !busy { fire(actionID) }
            },
            cancel: { asking = false })
    }

    var body: some View {
        let label = node.string("label") ?? "Run"
        if CompactScene.isLink(node) {
            // A line of text that is a button (`surface.compact.v1`).
            link(label)
                .decision(question)
                .sheet(item: $formAsk) { ActionFormSheet(ask: $0) }
        } else if let picture = CoverButton.picture(node), CompactScene.isSmall(node) {
            // Only the picture: a small cover among many.
            smallCover(label, picture)
                .decision(question)
                .sheet(item: $formAsk) { ActionFormSheet(ask: $0) }
        } else if let picture = CoverButton.picture(node) {
            cover(label, picture)
                .decision(question)
                .sheet(item: $formAsk) { ActionFormSheet(ask: $0) }
        } else if node.string("style") == "square" {
            square(label)
        } else if MediaAction.isRound(node), let symbol = MediaAction.symbol(node) {
            // A round button that shows its icon (SceneMediaViews.swift).
            // Armed by a `confirm` text it turns to the warning colour and
            // says so to assistive technology. Play and pause turn into
            // each other the moment they are pressed, not when the speaker
            // has answered: the press is seen at once.
            let flipped = busy ? MediaAction.flippedToggle(node) : nil
            let small = CompactScene.isSmall(node)
            let fill = small ? CompactScene.fill(node) : nil
            RoundIconButton(
                symbol: flipped ?? symbol, label: armed ? "Confirm: \(node.string("confirm") ?? label)" : label,
                tint: armed ? Theme.warn : Theme.mark(node.tone),
                // A small one says a state: `on` is its ring, `fill` its fill.
                on: armed || (small ? fill == .solid : MediaAction.isOn(node)),
                enabled: usable,
                side: small ? CGFloat(CompactScene.smallRoundSide) : RoundIconButton.side,
                ringed: small && MediaAction.isOn(node) && fill != .solid,
                dim: fill == .dim,
                action: press)
                .opacity(busy && flipped == nil ? 0.55 : 1)
                .animation(.easeInOut(duration: 0.15), value: busy)
                .decision(question)
                .sheet(item: $formAsk) { ActionFormSheet(ask: $0) }
        } else {
            let confirm = node.string("confirm")
            let tint = armed ? Theme.warn : Theme.mark(node.tone)
            HUDButton(
                title: armed ? "Confirm: \(confirm ?? label)" : label, symbol: MediaAction.symbol(node), tint: tint,
                prominent: armed || (sheetID != nil && SheetButton.isProminent(node)), enabled: usable, action: press)
                .opacity(busy ? 0.55 : 1)
                .animation(.easeInOut(duration: 0.15), value: busy)
                .decision(question)
                .sheet(item: $formAsk) { ActionFormSheet(ask: $0) }
        }
    }

    /// A button with an `image`: the picture, square and as wide as its
    /// place, with the label under it on at most two lines. The whole card
    /// is the button.
    private func cover(_ label: String, _ picture: ListThumb) -> some View {
        let said = armed ? "Confirm: \(node.string("confirm") ?? label)" : label
        return Button(action: press) {
            VStack(alignment: .leading, spacing: 6) {
                Color.clear
                    .aspectRatio(1, contentMode: .fit)
                    .overlay {
                        GeometryReader { proxy in
                            SceneImageView(node: picture.node(side: Double(proxy.size.width)), thumbnail: true)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(armed ? Theme.warn : Theme.line.opacity(0.8), lineWidth: armed ? 1.5 : 1))
                Text(verbatim: said)
                    .font(.system(size: Theme.scaled(12), weight: .medium))
                    .foregroundStyle(armed ? Theme.warn : Theme.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!usable)
        .opacity(busy ? 0.55 : 1)
        .animation(.easeInOut(duration: 0.15), value: busy)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(said)
        .accessibilityAddTraits(.isButton)
    }

    /// `style: "link"`: the label as one line of text in the accent, or
    /// dim with `tone: "muted"`. Underlined under the pointer.
    private func link(_ label: String) -> some View {
        let said = armed ? "Confirm: \(node.string("confirm") ?? label)" : label
        let color = armed ? Theme.warn : (node.tone == .muted ? Theme.dim : Theme.mark(node.tone))
        return Button(action: press) {
            LinkLabel(text: said, color: color)
        }
        .buttonStyle(.plain)
        .disabled(!usable)
        .opacity(busy ? 0.55 : (usable ? 1 : 0.6))
        .animation(.easeInOut(duration: 0.15), value: busy)
        .help(said)
        .accessibilityLabel(said)
        .accessibilityAddTraits(.isButton)
    }

    /// A small picture button (`size: "s"`): the picture alone, square and
    /// as wide as its cell, with its `badge` on the corner. The label is
    /// the pointer's help and, on a phone, what a long press shows.
    private func smallCover(_ label: String, _ picture: ListThumb) -> some View {
        SmallCoverButton(
            label: armed ? "Confirm: \(node.string("confirm") ?? label)" : label, picture: picture,
            badge: CompactScene.badge(node), armed: armed, busy: busy, enabled: usable, action: press)
    }

    private func square(_ label: String) -> some View {
        var on = false
        if case .bool(let value)? = node.raw["on"] { on = value }
        if flipped { on.toggle() }
        let today = node.tone == .accent
        let side = Theme.scaled(28)
        // A tick is drawn as one, and a dot is a box still to be ticked.
        let ticked = label == "\u{2713}"
        let open = label == "\u{00B7}"
        return Button(action: press) {
            Group {
                if ticked {
                    Image(systemName: "checkmark").font(.system(size: Theme.scaled(14), weight: .bold))
                } else {
                    Text(verbatim: open ? "" : label).font(Theme.mono(11))
                }
            }
                .foregroundStyle(on ? Theme.void : (today ? Theme.accent : Theme.dim))
                .frame(width: side, height: side)
                .background {
                    ChamferedRect(cut: 5).fill(on ? Theme.accent.opacity(today ? 1 : 0.8) : Theme.line.opacity(0.25))
                    ChamferedRect(cut: 5).stroke(today ? Theme.accent : (open ? Theme.dim : Theme.line), lineWidth: today || open ? 1.4 : 1)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled || busy)
        .opacity(busy ? 0.45 : 1)
        .animation(.easeInOut(duration: 0.15), value: busy)
        .animation(.easeInOut(duration: 0.15), value: on)
        .accessibilityLabel((ticked || open ? "" : "\(label), ") + (on ? "marked" : "not marked"))
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A link's text: one line, cut at the end, underlined under the pointer.
private struct LinkLabel: View {
    let text: String
    let color: Color

    @State private var hovering = false

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: Theme.scaled(12), weight: .medium))
            .foregroundStyle(color)
            .underline(hovering, color: color)
            .lineLimit(TextSize.lines)
            .truncationMode(.tail)
            .padding(.vertical, Theme.scaled(3))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}

/// A small cover: the picture alone, with a badge on its corner. A long
/// press on a phone shows its label.
private struct SmallCoverButton: View {
    let label: String
    let picture: ListThumb
    let badge: String?
    let armed: Bool
    let busy: Bool
    let enabled: Bool
    let action: () -> Void

    @State private var pressed = false
    @State private var hovering = false
    @State private var helping = false

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                GeometryReader { proxy in
                    SceneImageView(node: picture.node(side: Double(proxy.size.width)), thumbnail: true)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay(alignment: .topLeading) {
                if let badge {
                    Text(verbatim: badge)
                        .font(.system(size: Theme.scaled(8), weight: .bold, design: .monospaced))
                        .foregroundStyle(Theme.void)
                        .padding(.horizontal, 3)
                        .padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 2).fill(Theme.accent))
                        .padding(3)
                        .accessibilityHidden(true)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .strokeBorder(armed ? Theme.warn : (hovering ? Theme.accent : Theme.line.opacity(0.8)),
                                  lineWidth: armed || hovering ? 1.5 : 1))
            .scaleEffect(pressed ? 0.96 : 1)
            .opacity(busy ? 0.55 : (enabled ? 1 : 0.6))
            .animation(.easeInOut(duration: 0.15), value: busy)
            .animation(.easeOut(duration: 0.12), value: hovering)
            .onHover { hovering = enabled && $0 }
            .modifier(PressAction(pressed: $pressed, enabled: enabled, onLongPress: helpOnPress, action: action))
            .help(label)
            .popover(isPresented: $helping) { HelpBubble(text: label) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(badge.map { "\(label), \($0.lowercased())" } ?? label)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { if enabled { action() } }
    }

    private var helpOnPress: (() -> Void)? {
        #if os(iOS)
        { helping = true }
        #else
        nil
        #endif
    }
}
