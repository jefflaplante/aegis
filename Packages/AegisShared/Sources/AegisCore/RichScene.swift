import Foundation

// What lets a page of tiles read like a designed page (the gateway's
// `surface.rich.v1`): a tile's header detail, a row's thumbnail, lead and
// value, a button that opens a sheet, the chip, the action icons on an
// `icon` node, the text inside a ring gauge, and a chart's dots, mixed
// series, highlighted point and hidden axis and legend. What is read from a
// node and worked out before drawing is here, so it can be tested without
// a screen.

extension Capability {
    /// This client draws a tile's `detail`, a list row's `image`, `lead`,
    /// `value` and `value_detail`, an `action` that opens a sheet, the
    /// `chip` text style, the action icons on an `icon` node, a gauge's
    /// `center` and a chart's `dots`, per-series kinds, `highlight`, `axis`
    /// and `legend`. A client that does not say so is sent the nearest
    /// thing it draws.
    public static let surfaceRichV1 = "surface.rich.v1"
}

/// A list row's `image`: a small square picture before the title.
public struct ListThumb: Equatable, Sendable {
    /// The side of the square, in points at standard text size.
    public static let side: Double = 40

    /// The picture's id in the gateway's store.
    public var media: String
    public var alt: String?
    /// The picture's own size in pixels, when the gateway gave it.
    public var width: Double?
    public var height: Double?

    public init(media: String, alt: String? = nil, width: Double? = nil, height: Double? = nil) {
        self.media = media
        self.alt = alt
        self.width = width
        self.height = height
    }

    /// Nil when the row has no picture or the gateway stored none for it
    /// (no `media`): the row is then drawn without a thumbnail.
    public init?(_ value: JSONValue?) {
        guard let raw = value?.objectValue, let media = raw["media"]?.stringValue, MediaID.isValid(media)
        else { return nil }
        self.media = media
        alt = raw["alt"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
        width = raw["w"]?.numberValue
        height = raw["h"]?.numberValue
    }

    /// The row's picture as an `image` node, so that it is fetched, decoded
    /// and drawn as any picture of a scene is.
    public var node: SceneNode { node(side: Self.side) }

    /// The picture as a square `image` node `side` points high.
    public func node(side: Double) -> SceneNode {
        var raw: [String: JSONValue] = [
            "type": .string("image"), "media": .string(media), "fit": .string("cover"),
            "height": .number(side),
        ]
        if let alt { raw["alt"] = .string(alt) }
        if let width { raw["w"] = .number(width) }
        if let height { raw["h"] = .number(height) }
        return SceneNode(raw: raw, path: "thumb/\(media)")
    }
}

extension ListItem {
    /// The most characters of a row's `lead`, and of its `value` and
    /// `value_detail`: the gateway's limits, kept here too.
    public static let maxLead = 16
    public static let maxValue = 24

    /// Reads what `surface.rich.v1` adds to a row. A `value_detail`
    /// without a `value` is dropped, as the gateway drops it.
    mutating func readRich(_ raw: [String: JSONValue]) {
        func text(_ key: String, limit: Int) -> String? {
            guard let value = raw[key]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty
            else { return nil }
            return String(value.prefix(limit))
        }
        image = ListThumb(raw["image"])
        lead = text("lead", limit: Self.maxLead)
        value = text("value", limit: Self.maxValue)
        valueDetail = value == nil ? nil : text("value_detail", limit: Self.maxValue)
    }
}

extension ListSpec {
    /// The longest `lead` among `rows`: every row keeps a column that wide
    /// before its title, so the titles line up. Nil when no row has one.
    public static func leadSlot(_ rows: [ListItem]) -> String? {
        rows.compactMap(\.lead).max { $0.count < $1.count }
    }
}

/// `image` on `action`: a button drawn as a picture with its label under
/// it, a cover to tap.
public enum CoverButton {
    /// The button's picture; nil for a node that is not a button, one
    /// with a `style` (the gateway refuses the two together) or one whose
    /// picture the gateway stored none for: it is then a plain button.
    public static func picture(_ node: SceneNode) -> ListThumb? {
        guard node.type == "action", node.string("style") == nil else { return nil }
        return ListThumb(node.raw["image"])
    }
}

/// `sheet` on `action`: a button that opens one of its plugin's sheets.
public enum SheetButton {
    /// The id the gateway is sent for the button; nil for a node that is
    /// not a button with a sheet, or one that cannot be named.
    public static func actionID(_ node: SceneNode) -> String? {
        guard node.type == "action", let sheet = node.raw["sheet"]?.objectValue,
              let view = sheet["view"]?.stringValue, !view.isEmpty,
              let id = node.string("action_id"), !id.isEmpty else { return nil }
        return id
    }

    public static func opensSheet(_ node: SceneNode) -> Bool { actionID(node) != nil }

    /// Filled in: the main button of its row (`tone: "accent"`). The
    /// others are outlined.
    public static func isProminent(_ node: SceneNode) -> Bool { node.tone == .accent }

    /// What the sheet is called until it says so itself: the button's
    /// label without the dots that say it opens something ("Move music…").
    public static func title(_ node: SceneNode) -> String {
        var label = (node.string("label") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        for dots in ["\u{2026}", "..."] where label.hasSuffix(dots) {
            label = String(label.dropLast(dots.count)).trimmingCharacters(in: .whitespaces)
        }
        return label
    }
}

extension PluginSheet {
    /// Whether the gateway opens a sheet from a button: it opens sheets and
    /// knows the buttons (`surface.rich.v1`).
    public static func buttonsAvailable(supports: [String]?) -> Bool {
        available(supports: supports) && supports?.contains(Capability.surfaceRichV1) == true
    }
}

/// `style: "chip"` on `text`: a small boxed label.
public enum ChipText {
    public static func isChip(_ node: SceneNode) -> Bool {
        node.type == "text" && node.string("style") == "chip"
    }
}

/// The one table of icon names a scene draws (`surface.rich.v1`): the
/// weather symbols, the icons of a button (`MediaAction.symbols`) and the
/// symbols of food and training. An `icon` node, a metric's `icon`, a kv
/// pair's `icon` and (beside the list's own names) a list item's `icon`
/// all read it, so a name drawn in one place is drawn in the others.
public enum RichIcon {
    /// The symbols of a day's food and training: the gateway's
    /// `surface.RichIcons`, name for name.
    public static let symbols: [String: String] = [
        "flame": "flame.fill",
        "fork": "fork.knife",
        "drop": "drop.fill",
        "cup": "cup.and.saucer.fill",
        "pill": "pills.fill",
        "scale": "scalemass.fill",
        "target": "target",
        "calendar": "calendar",
        "dumbbell": "dumbbell.fill",
        "trophy": "trophy.fill",
        "timer": "timer",
        "chart-up": "chart.line.uptrend.xyaxis",
        "bolt": "bolt.fill",
        "leaf": "leaf.fill",
    ]

    /// The system symbol for a name; nil for one this build does not know
    /// (nothing is drawn).
    public static func symbol(_ name: String?) -> String? {
        guard let name else { return nil }
        return WeatherIcon.symbols[name] ?? MediaAction.symbols[name] ?? symbols[name]
    }

    /// The symbol of a list item's icon: one of the list's own names
    /// (`ListIcon.symbols`), else any name above.
    public static func listSymbol(_ name: String?) -> String? {
        ListIcon.symbol(name) ?? symbol(name)
    }

    /// Whether the name is a weather symbol, drawn in its own colours when
    /// the node has no tone. The others are one colour always.
    public static func isWeather(_ name: String?) -> Bool { WeatherIcon.symbol(name) != nil }

    /// "speaker-mute" read aloud: "speaker mute".
    public static func spoken(_ name: String) -> String { WeatherIcon.spoken(name) }
}

/// `center` on a ring `gauge`: the text inside the ring, in place of the
/// number.
public struct GaugeCenter: Equatable, Sendable {
    public var value: String
    public var label: String?

    public init(value: String, label: String? = nil) {
        self.value = value
        self.label = label
    }

    /// Nil for a gauge that is not a ring, or has no `center` with a value.
    public init?(_ node: SceneNode) {
        guard node.type == "gauge", node.string("style") == "ring", let raw = node.raw["center"]?.objectValue
        else { return nil }
        let text: String
        if let string = raw["value"]?.stringValue {
            text = string.trimmingCharacters(in: .whitespacesAndNewlines)
        } else if let number = raw["value"]?.numberValue, number.isFinite {
            text = SceneFormat.number(number)
        } else {
            return nil
        }
        guard !text.isEmpty else { return nil }
        value = text
        label = raw["label"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// "860 kcal left".
    public var spoken: String { [value, label].compactMap { $0 }.joined(separator: " ") }
}

/// What `chart` gained: dots, a kind per series, one point brought out,
/// and the axis and legend left out.
public struct RichChart: Equatable, Sendable {
    /// How one series is drawn.
    public enum Mark: String, Sendable {
        case line, area, bar, dots
    }

    /// How much of its colour a point keeps when another is the
    /// highlighted one.
    public static let quiet: Double = 0.4

    /// The chart's own way of drawing, for a series that names none. A
    /// kind this build does not know is a line, as it always was.
    public var mark: Mark
    /// A "range" chart: bands, drawn as before. Series kinds do not apply.
    public var ranged: Bool
    /// The way each series is drawn, in order.
    public var marks: [Mark]
    /// The index of the one point drawn in full colour; nil when every
    /// point is.
    public var highlight: Int?
    /// Whether the axis labels and the grid are drawn.
    public var axis: Bool
    /// Whether the legend is drawn.
    public var legend: Bool

    public init(_ node: SceneNode) {
        let kind = node.string("kind") ?? "line"
        ranged = kind == "range"
        let own = Mark(rawValue: kind) ?? .line
        mark = own
        let isRange = ranged
        marks = node.objects("series").map { raw in
            isRange ? own : (raw["kind"]?.stringValue.flatMap(Mark.init(rawValue:)) ?? own)
        }
        if let index = node.number("highlight"), index >= 0, index == index.rounded(), index < 100_000 {
            highlight = Int(index)
        } else {
            highlight = nil
        }
        axis = Self.flag(node.raw["axis"])
        legend = Self.flag(node.raw["legend"])
    }

    /// Only an outright `false` turns a part off.
    private static func flag(_ value: JSONValue?) -> Bool {
        if case .bool(false)? = value { return false }
        return true
    }

    /// Whether any series is bars: the scale then reads from zero and the
    /// points sit in the middle of their slots.
    public var hasBars: Bool { !ranged && marks.contains(.bar) }

    /// The place of series `index` among the bars, and how many series
    /// are bars: they share each slot side by side.
    public func barPlace(_ index: Int) -> (place: Int, count: Int) {
        let bars = marks.indices.filter { marks[$0] == .bar }
        return (bars.firstIndex(of: index) ?? 0, max(1, bars.count))
    }

    /// How much of its colour the point at `index` keeps: all of it with
    /// no highlight or when it is the highlighted one, else `quiet`.
    public func strength(_ index: Int) -> Double {
        guard let highlight else { return 1 }
        return index == highlight ? 1 : Self.quiet
    }

    /// Where the point at `index` of `count` is across the chart, 0 to 1.
    /// With bars every point is in the middle of its slot of `slots`;
    /// without, the first is at the left edge and the last at the right.
    public func position(_ index: Int, count: Int, slots: Int) -> Double {
        if hasBars || ranged {
            return (Double(index) + 0.5) / Double(max(1, slots))
        }
        guard count > 1 else { return 0.5 }
        return Double(index) / Double(count - 1)
    }
}
