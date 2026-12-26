import Foundation

// Tile sizes and page layouts (conduit docs/rich-client.md, "Tile sizes,
// page layouts and rules"; `surface.layout.v1`). The gateway may say a tile
// is never stretched past its span of columns, never wider or taller than a
// number of points, or left out on a phone. Without a height the app holds
// a tile of mostly list, or a very tall one, to a default height, and the
// rest of its content scrolls inside the tile. What is worked out before
// drawing is here, so it can be tested without a screen.

extension Capability {
    /// This client draws a tile's `width`, `max_width`, `max_height` and
    /// `compact`, a page's `layout`, and offers "Reset to default" for a
    /// tile the user placed by hand (`overridden`). Declared in
    /// `client_hello`; a gateway that lists it in `supports` takes the
    /// extended `surface_place` and `surface_reset`.
    public static let surfaceLayoutV1 = "surface.layout.v1"
}

/// How big a home tile may be drawn, as the gateway says (`SurfaceWidget`'s
/// `width`, `max_width`, `max_height`, `compact`). The default is none of
/// it: a tile as wide as the grid makes it and as tall as its content.
public struct TileSize: Equatable, Sendable {
    /// Exactly its span of columns, never stretched to fill a row.
    public var fixed: Bool
    /// The widest the tile is drawn, in points.
    public var maxWidth: Double?
    /// The tallest the tile is drawn, in points: content beyond it scrolls
    /// inside the tile.
    public var maxHeight: Double?
    /// Left out on a phone-width board.
    public var hidesWhenCompact: Bool

    public init(fixed: Bool = false, maxWidth: Double? = nil, maxHeight: Double? = nil, hidesWhenCompact: Bool = false) {
        self.fixed = fixed
        self.maxWidth = maxWidth
        self.maxHeight = maxHeight
        self.hidesWhenCompact = hidesWhenCompact
    }

    public static let none = TileSize()

    /// Whether the tile is held to anything across.
    public var limitsWidth: Bool { fixed || maxWidth != nil }
}

extension SurfaceWidget {
    /// The tile's size limits, from the fields the gateway sent.
    public var size: TileSize {
        TileSize(
            fixed: width == SurfaceWidget.fixedWidth, maxWidth: maxWidth.map(Double.init),
            maxHeight: maxHeight.map(Double.init), hidesWhenCompact: compact == SurfaceWidget.compactHide)
    }

    /// `width` of a tile that is never stretched.
    public static let fixedWidth = "fixed"
    /// `compact` of a tile left out on a phone-width board.
    public static let compactHide = "hide"
    /// The placement properties a tile's `overridden` may name.
    public static let placementProperties: Set<String> = ["page", "order", "column", "span"]

    /// The gateway's numbers, read leniently: a number of any kind, rounded;
    /// none for anything else, zero or less; clamped to what the gateway
    /// allows (`least` to 4000 points).
    static func points(_ value: JSONValue?, least: Int) -> Int? {
        guard case .number(let raw)? = value, raw.isFinite, raw > 0 else { return nil }
        return min(4000, max(least, Int(raw.rounded())))
    }
}

/// The height a home tile is drawn at.
public enum TileHeight {
    /// The default cap, in points at the standard text size: about a dozen
    /// list rows with a line of detail each, a little under a laptop
    /// screen's height of tiles.
    public static let defaultCap = 520.0
    /// A tile that is not mostly a list is held to the default only when
    /// it is this many times taller than it: a tall tile of numbers or
    /// charts reads better whole, and only one that is far too tall to
    /// take in at a glance scrolls.
    public static let tallFactor = 1.5
    /// On a phone-width board a tile that scrolls is never taller than this
    /// share of the page's visible height, so the page can always be
    /// dragged by the part of it that is not the tile.
    public static let compactShare = 0.6
    /// Nor shorter than this, however short the page.
    public static let leastCap = 120.0

    /// When a tile is held to `cap`: once its natural height is more than
    /// `threshold`. The two are the same for a tile with `max_height` and
    /// for one of mostly list.
    public struct Cap: Equatable, Sendable {
        public var cap: Double
        public var threshold: Double

        public init(cap: Double, threshold: Double) {
            self.cap = cap
            self.threshold = threshold
        }

        /// The height of a tile whose content wants `natural` points.
        public func height(natural: Double) -> Double {
            natural > threshold ? cap : natural
        }
    }

    /// The cap for one tile's body.
    /// - Parameters:
    ///   - maxHeight: the gateway's `max_height`, nil when it sent none.
    ///   - mostlyList: the tile's scene is mostly a list (`isMostlyList`).
    ///   - textScale: the app's text size, 1 at standard.
    ///   - compactPage: the page's visible height on a phone-width board,
    ///     nil on a wider one.
    public static func cap(maxHeight: Double?, mostlyList: Bool, textScale: Double, compactPage: Double? = nil) -> Cap {
        let fallback = defaultCap * max(0.5, textScale)
        let explicit = maxHeight.flatMap { $0 > 0 ? $0 : nil }
        var cap = explicit ?? fallback
        if let compactPage, compactPage.isFinite, compactPage > 0 {
            cap = min(cap, max(leastCap, compactPage * compactShare))
        }
        // Any other tile keeps its height unless it is far too tall.
        let threshold = explicit != nil || mostlyList ? cap : fallback * tallFactor
        return Cap(cap: cap, threshold: threshold)
    }

    /// Whether a scene is mostly a list: a `list`, or a stack whose largest
    /// child is one (or a stack whose largest child is such a stack). The
    /// largest child is the one with the most to it: the most values in
    /// its JSON, which grows with a list's rows.
    public static func isMostlyList(_ root: JSONValue) -> Bool {
        guard case .object(let node) = root, case .string(let type)? = node["type"] else { return false }
        if type == ListSpec.nodeType { return true }
        guard type == "stack", case .array(let children)? = node["children"], !children.isEmpty else { return false }
        var largest = children[0]
        var most = weight(children[0])
        for child in children.dropFirst() {
            let size = weight(child)
            if size > most { (largest, most) = (child, size) }
        }
        return isMostlyList(largest)
    }

    /// How much there is to a scene: the number of values in its JSON.
    static func weight(_ value: JSONValue) -> Int {
        switch value {
        case .array(let items): return 1 + items.reduce(0) { $0 + weight($1) }
        case .object(let fields): return 1 + fields.values.reduce(0) { $0 + weight($1) }
        default: return 1
        }
    }
}
