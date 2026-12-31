import Foundation

public struct SurfaceCanvas: Codable, Equatable, Sendable {
    public var title: String?
    public var root: JSONValue?

    public init(title: String? = nil, root: JSONValue? = nil) {
        self.title = title
        self.root = root
    }
}

public struct SurfaceWidget: Codable, Equatable, Sendable, Identifiable {
    /// How the gateway keeps a home tile up to date.
    public struct Refresh: Codable, Equatable, Sendable {
        public var every: String
        public var instructions: String?

        public init(every: String, instructions: String? = nil) {
            self.every = every
            self.instructions = instructions
        }
    }

    public var id: String
    public var title: String?
    public var slot: String?
    /// Position among tiles in the same slot, lowest first.
    public var order: Int?
    /// The agent asked for the tile with this id not to be shown.
    public var hidden: Bool?
    /// The user closed this tile and the gateway kept it for its refresh
    /// schedule: not shown until its content next changes.
    public var dismissed: Bool?
    public var refresh: Refresh?
    /// Home tiles: columns of the home grid the tile takes (nil = one).
    public var span: Int?
    /// When the content last changed (RFC 3339), stamped by the gateway.
    public var updatedAt: String?
    /// Home tiles: the id of the page the tile is on (`surface.home.pages.v1`).
    /// Nil from a gateway without pages, and for a tile on no page yet.
    public var page: String?
    /// A member's home only: a tile the owner shares. Its buttons do
    /// nothing here, granted devices work (`MemberHome`). Never set on the owner's tiles.
    public var shared: Bool?
    /// A short line at the right of the tile's header, quieter than the
    /// title (`surface.rich.v1`): set on tiles and sheets the gateway
    /// draws from a plugin's view.
    public var detail: String?
    /// Home tiles a plugin draws (`surface.rich.v1`): the column of a wide
    /// page of that plugin's tiles this one stacks in, 1 to 4
    /// (`HomeBoard.columnStacks`). Nil when the view named none.
    public var column: Int?
    /// Home tiles (`surface.layout.v1`): "fixed" for a tile that is exactly
    /// its span of columns, never stretched; nil fills as before.
    public var width: String?
    /// Home tiles (`surface.layout.v1`): the widest and tallest the tile is
    /// drawn, in points. Nil for none (`TileHeight` holds some tiles to a
    /// height of its own).
    public var maxWidth: Int?
    public var maxHeight: Int?
    /// Home tiles (`surface.layout.v1`): "hide" for a tile left out on a
    /// phone-width board.
    public var compact: String?
    /// Home tiles (`surface.layout.v1`): the placement properties the user
    /// set by hand (`page`, `order`, `column`, `span`). Nil for none; a tile
    /// that has any offers "Reset to default".
    public var overridden: [String]?
    /// The scene. `.null` for a placement-only home tile: the gateway sent
    /// where one of this app's built-in tiles goes (page, order, span) and
    /// no content, so the app keeps drawing its own.
    public var root: JSONValue

    enum CodingKeys: String, CodingKey {
        case id, title, slot, order, hidden, dismissed, refresh, root, span, page, shared, detail, column
        case width, compact, overridden
        case updatedAt = "updated_at"
        case maxWidth = "max_width"
        case maxHeight = "max_height"
    }

    public init(
        id: String, title: String? = nil, slot: String? = nil, order: Int? = nil,
        hidden: Bool? = nil, refresh: Refresh? = nil, updatedAt: String? = nil, span: Int? = nil,
        page: String? = nil, detail: String? = nil, root: JSONValue
    ) {
        self.detail = detail
        self.page = page
        self.span = span
        self.id = id
        self.title = title
        self.slot = slot
        self.order = order
        self.hidden = hidden
        self.refresh = refresh
        self.updatedAt = updatedAt
        self.root = root
    }

    // Written out so that a widget without a scene decodes (a placement-only
    // home tile has none, or a null one) and a malformed `page` is dropped
    // instead of failing the frame. Every other field decodes as before.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        slot = try c.decodeIfPresent(String.self, forKey: .slot)
        order = try c.decodeIfPresent(Int.self, forKey: .order)
        hidden = try c.decodeIfPresent(Bool.self, forKey: .hidden)
        dismissed = try c.decodeIfPresent(Bool.self, forKey: .dismissed)
        refresh = try c.decodeIfPresent(Refresh.self, forKey: .refresh)
        span = try c.decodeIfPresent(Int.self, forKey: .span)
        updatedAt = try c.decodeIfPresent(String.self, forKey: .updatedAt)
        let page = try? c.decodeIfPresent(String.self, forKey: .page)
        self.page = (page ?? "").isEmpty ? nil : page
        shared = (try? c.decodeIfPresent(Bool.self, forKey: .shared)) == true ? true : nil
        let detail = try? c.decodeIfPresent(String.self, forKey: .detail)
        self.detail = (detail ?? "").isEmpty ? nil : detail
        column = (try? c.decodeIfPresent(Int.self, forKey: .column)).flatMap { $0 }
        // The size fields never fail a frame: a value this build does not
        // know is the default.
        let width = try? c.decodeIfPresent(String.self, forKey: .width)
        self.width = width == Self.fixedWidth ? width : nil
        maxWidth = Self.points((try? c.decodeIfPresent(JSONValue.self, forKey: .maxWidth)) ?? nil, least: 160)
        maxHeight = Self.points((try? c.decodeIfPresent(JSONValue.self, forKey: .maxHeight)) ?? nil, least: 120)
        let compact = try? c.decodeIfPresent(String.self, forKey: .compact)
        self.compact = compact == Self.compactHide ? compact : nil
        let overridden = ((try? c.decodeIfPresent([JSONValue].self, forKey: .overridden)) ?? nil)?
            .compactMap { entry -> String? in
                guard case .string(let name) = entry, Self.placementProperties.contains(name) else { return nil }
                return name
            }
        self.overridden = (overridden ?? []).isEmpty ? nil : overridden
        root = try c.decodeIfPresent(JSONValue.self, forKey: .root) ?? .null
    }

    /// A home tile entry that only says where a built-in tile goes.
    public var isPlacementOnly: Bool { root == .null }
}

/// One surface mutation as sent by the gateway (`surface_op` frame).
public struct SurfaceOp: Codable, Equatable, Sendable {
    public var sessionKey: String?
    /// "home" for an op on the gateway's saved home screen, which has its
    /// own revision sequence; nil for a session's surface.
    public var scope: String?
    public var op: String
    public var rev: UInt64
    public var canvas: SurfaceCanvas?
    public var widget: SurfaceWidget?
    public var widgets: [SurfaceWidget]?
    public var widgetID: String?
    public var nodeID: String?
    public var node: JSONValue?
    /// Home scope, `snapshot` and `home.pages`: the home screen's pages in
    /// order. Nil when the gateway sent none (one without pages) or none
    /// that could be read (see `HomePages.lenient`).
    public var pages: [HomePage]?
    /// Home scope, `item.state`: the row of the list `nodeID` on the tile
    /// `widgetID`, and how it is to be shown now (nil: as the tile has it).
    public var itemID: String?
    public var state: ListItemState?
    /// Home scope, `snapshot` (every tile) and `widget.put` (that tile):
    /// the rows that are not simply as their tile has them (ListLive.swift).
    public var itemStates: [ListItemState]?

    enum CodingKeys: String, CodingKey {
        case sessionKey = "session_key"
        case scope, op, rev, canvas, widget, widgets
        case widgetID = "widget_id"
        case nodeID = "node_id"
        case node, pages, state
        case itemID = "item_id"
        case itemStates = "item_states"
    }

    public init(
        sessionKey: String? = nil, scope: String? = nil, op: String, rev: UInt64, canvas: SurfaceCanvas? = nil,
        widget: SurfaceWidget? = nil, widgets: [SurfaceWidget]? = nil,
        widgetID: String? = nil, nodeID: String? = nil, node: JSONValue? = nil, pages: [HomePage]? = nil,
        itemID: String? = nil, state: ListItemState? = nil, itemStates: [ListItemState]? = nil
    ) {
        self.itemID = itemID
        self.state = state
        self.itemStates = itemStates
        self.pages = pages
        self.sessionKey = sessionKey
        self.scope = scope
        self.op = op
        self.rev = rev
        self.canvas = canvas
        self.widget = widget
        self.widgets = widgets
        self.widgetID = widgetID
        self.nodeID = nodeID
        self.node = node
    }

    // Written out so that a page list this build cannot read is treated as
    // none instead of failing the frame. Every other field decodes as before.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sessionKey = try c.decodeIfPresent(String.self, forKey: .sessionKey)
        scope = try c.decodeIfPresent(String.self, forKey: .scope)
        op = try c.decode(String.self, forKey: .op)
        rev = try c.decode(UInt64.self, forKey: .rev)
        canvas = try c.decodeIfPresent(SurfaceCanvas.self, forKey: .canvas)
        widget = try c.decodeIfPresent(SurfaceWidget.self, forKey: .widget)
        widgets = try c.decodeIfPresent([SurfaceWidget].self, forKey: .widgets)
        widgetID = try c.decodeIfPresent(String.self, forKey: .widgetID)
        nodeID = try c.decodeIfPresent(String.self, forKey: .nodeID)
        node = try c.decodeIfPresent(JSONValue.self, forKey: .node)
        pages = HomePages.lenient(try? c.decodeIfPresent(JSONValue.self, forKey: .pages))
        itemID = try? c.decodeIfPresent(String.self, forKey: .itemID)
        state = try? c.decodeIfPresent(ListItemState.self, forKey: .state)
        itemStates = try? c.decodeIfPresent([ListItemState].self, forKey: .itemStates)
        // Only home tiles may come without a scene (placement-only). A
        // session's widget without one fails the frame as it always did, and
        // the revision gap that leaves asks for a snapshot.
        if scope != HomeBoard.slot {
            var raw: [JSONValue] = []
            if let one = try c.decodeIfPresent(JSONValue.self, forKey: .widget) { raw.append(one) }
            if case .array(let many)? = try c.decodeIfPresent(JSONValue.self, forKey: .widgets) { raw += many }
            for entry in raw {
                if case .object(let fields) = entry, fields["root"] == nil {
                    throw DecodingError.dataCorruptedError(
                        forKey: .widget, in: c, debugDescription: "a session widget without a root")
                }
            }
        }
    }
}

/// The client's copy of a session's surface. `apply` is a pure reducer so
/// it can be tested without any UI.
public struct SurfaceState: Equatable, Sendable {
    public private(set) var rev: UInt64 = 0
    public private(set) var canvas: SurfaceCanvas?
    public private(set) var widgets: [SurfaceWidget] = []
    /// Home scope: the sheets this device holds open (ListSheet.swift).
    /// They arrive as widgets and are kept apart from them: a sheet is
    /// never a tile, is on no page and is not kept for the next launch.
    public private(set) var sheets: [SurfaceWidget] = []
    /// Home scope: the pages the gateway sent, in order. Nil for a gateway
    /// without pages (and for a session's surface): one page.
    public private(set) var pages: [HomePage]?
    /// Home scope: the rows of lists that are not simply as their tile has
    /// them, as the gateway says (`surface.list.v1`).
    public private(set) var itemStates: [ListRowKey: ListItemState] = [:]

    public init() {}

    public enum ApplyResult: Equatable, Sendable {
        case applied
        /// The op could not be applied to what we hold (revision gap or a
        /// reference we do not have). Ask the gateway for a snapshot.
        case needsSync
    }

    public var isEmpty: Bool { canvas?.root == nil && widgets.isEmpty }

    /// Where everything is, without what it says: the tiles, their order,
    /// sizes and pages, and whether there is a canvas. Two surfaces with the
    /// same one differ only in the content of what is already there.
    public struct Arrangement: Equatable, Sendable {
        fileprivate let widgets: [SurfaceWidget]
        fileprivate let pages: [HomePage]?
        fileprivate let hasCanvas: Bool
    }

    public var arrangement: Arrangement {
        Arrangement(
            widgets: widgets.map { widget in
                var place = widget
                place.title = nil
                place.detail = nil
                place.refresh = nil
                place.updatedAt = nil
                // A tile without content of its own is drawn by the app.
                place.root = widget.root == .null ? .null : .bool(true)
                return place
            },
            pages: pages, hasCanvas: canvas?.root != nil)
    }

    /// Home scope: keeps a sheet the gateway answered with, as its
    /// `widget.put` would. The revision is the gateway's and stays.
    public mutating func hold(sheet widget: SurfaceWidget, itemStates states: [ListItemState]?) {
        guard PluginSheet.isSheet(widget.id) else { return }
        sheets.removeAll { $0.id == widget.id }
        sheets.append(widget)
        itemStates = itemStates.filter { $0.key.widgetID != widget.id }
        itemStates.merge(ListItemState.table(states)) { _, new in new }
    }

    /// Home scope: lets go of a sheet this device closed.
    public mutating func drop(sheet id: String) {
        guard PluginSheet.isSheet(id) else { return }
        sheets.removeAll { $0.id == id }
        itemStates = itemStates.filter { $0.key.widgetID != id }
    }

    /// Home scope: what the home screen shows of this, to compare. Without
    /// the open sheets and their rows, which are drawn over it, and without
    /// the revision, which every op moves.
    public var withoutSheets: SurfaceState {
        var out = self
        out.rev = 0
        out.sheets = []
        out.itemStates = itemStates.filter { !PluginSheet.isSheet($0.key.widgetID) }
        return out
    }

    public mutating func reset() { self = SurfaceState() }

    @discardableResult
    public mutating func apply(_ op: SurfaceOp) -> ApplyResult {
        if op.op == "snapshot" {
            rev = op.rev
            canvas = op.canvas?.root == nil ? nil : op.canvas
            let all = op.widgets ?? []
            widgets = all.filter { !PluginSheet.isSheet($0.id) }.sorted { $0.id < $1.id }
            sheets = op.scope == HomeBoard.slot ? all.filter { PluginSheet.isSheet($0.id) } : []
            pages = op.pages
            itemStates = ListItemState.table(op.itemStates)
            return .applied
        }
        // Ops must arrive in order. Anything else means a frame was lost.
        guard op.rev == rev &+ 1 else { return .needsSync }

        switch op.op {
        case "canvas.set":
            guard let next = op.canvas, next.root != nil else { return .needsSync }
            canvas = next
        case "canvas.patch":
            guard let root = canvas?.root, let nodeID = op.nodeID, let node = op.node,
                  let updated = SceneTree.replacing(nodeID: nodeID, in: root, with: node)
            else { return .needsSync }
            canvas?.root = updated
        case "canvas.clear":
            canvas = nil
        case "widget.put":
            guard var widget = op.widget else { return .needsSync }
            if op.scope == HomeBoard.slot, PluginSheet.isSheet(widget.id) {
                hold(sheet: widget, itemStates: op.itemStates)
                break
            }
            if op.scope == HomeBoard.slot, widget.isPlacementOnly,
               let held = widgets.first(where: { $0.id == widget.id }), !held.isPlacementOnly {
                // A placement for a tile that has content. For a built-in
                // tile it moves the tile and keeps what it shows. For any
                // other tile it cannot be right (the gateway sends such a
                // tile whole): keep the tile and ask for the home screen.
                guard HomeBoard.isBuiltIn(widget.id) else { return .needsSync }
                var moved = held
                moved.page = widget.page
                moved.order = widget.order
                moved.span = widget.span
                moved.column = widget.column
                moved.overridden = widget.overridden
                widget = moved
            }
            widgets.removeAll { $0.id == widget.id }
            widgets.append(widget)
            widgets.sort { $0.id < $1.id }
            // A put says how every row of that tile stands: what is not in
            // its list is as the tile has it.
            itemStates = itemStates.filter { $0.key.widgetID != widget.id }
            itemStates.merge(ListItemState.table(op.itemStates)) { _, new in new }
        case "widget.patch":
            guard let widgetID = op.widgetID, let nodeID = op.nodeID, let node = op.node else { return .needsSync }
            if let index = sheets.firstIndex(where: { $0.id == widgetID }) {
                guard let updated = SceneTree.replacing(nodeID: nodeID, in: sheets[index].root, with: node)
                else { return .needsSync }
                sheets[index].root = updated
                break
            }
            guard let index = widgets.firstIndex(where: { $0.id == widgetID }),
                  let updated = SceneTree.replacing(nodeID: nodeID, in: widgets[index].root, with: node)
            else { return .needsSync }
            widgets[index].root = updated
        case "widget.remove":
            widgets.removeAll { $0.id == op.widgetID }
            sheets.removeAll { $0.id == op.widgetID }
            itemStates = itemStates.filter { $0.key.widgetID != op.widgetID }
        case "widget.clear":
            widgets = []
            sheets = []
            itemStates = [:]
        case "item.state":
            guard let widgetID = op.widgetID, let nodeID = op.nodeID, let itemID = op.itemID else { return .needsSync }
            var state = op.state ?? ListItemState()
            if state.commit, let index = widgets.firstIndex(where: { $0.id == widgetID }) {
                // The gateway wrote this into its tile; so does this copy.
                widgets[index].root = ListTree.committing(state, nodeID: nodeID, itemID: itemID, in: widgets[index].root)
            } else if state.commit, let index = sheets.firstIndex(where: { $0.id == widgetID }) {
                sheets[index].root = ListTree.committing(state, nodeID: nodeID, itemID: itemID, in: sheets[index].root)
            }
            state.commit = false
            (state.widgetID, state.nodeID, state.itemID) = (widgetID, nodeID, itemID)
            let key = ListRowKey(widgetID: widgetID, nodeID: nodeID, itemID: itemID)
            itemStates[key] = state.isEmpty ? nil : state
        case HomePages.op:
            // A list that could not be read is not a list of one page: ask
            // for the snapshot instead of dropping the user's pages.
            guard let next = op.pages else { return .needsSync }
            pages = next
        default:
            // An op kind this build does not know. A snapshot brings us to
            // a state we can render.
            return .needsSync
        }
        rev = op.rev
        return .applied
    }
}
