import AegisCore
import AegisFitness
import Foundation
import os

/// The plugins' tiles and sheets in this app, drawn without a gateway: what
/// Conduit's gateway does for a home screen (plugin_tiles.go,
/// plugin_sheets.go, list_actions_plugin.go), done here against the plugins
/// in this process.
///
/// A tile is drawn at `start`, again when a call names its view in
/// `changed` (and the tile the tap came from, as the gateway does), and
/// every five minutes while the tiles are on screen (`setVisible`). Taps
/// on buttons, rows and compose lines call the plugin's tool with origin
/// `tap`, as the owner; a row or button with a `sheet` opens that view
/// with its arguments.
@MainActor
public final class LocalSurface: ObservableObject {
    /// A plugin view asked for as a tile.
    public struct TileSpec: Equatable, Sendable {
        public var plugin: String
        public var view: String
        public init(plugin: String, view: String) {
            self.plugin = plugin
            self.view = view
        }
        /// The gateway's id for it: plugin.<plugin>.<view>.
        public var id: String { "plugin.\(plugin).\(view)" }
    }

    /// One drawn view: a tile, or the sheet.
    public struct Tile: Identifiable, Equatable, Sendable {
        public let id: String
        public let plugin: String
        public let view: String
        public var title: String
        public var detail: String?
        public var span: Int?
        public var column: Int?
        /// The scene; nil before the first draw and after a failed one.
        public var root: SceneNode?
        /// Why the view is not shown, in the plugin's words.
        public var error: String?
        /// The sheet's arguments (nil for a tile).
        public var args: [String: JSONValue]?
    }

    /// The tiles, in the order they were asked for.
    @Published public private(set) var tiles: [Tile]
    /// The sheet open over the tiles, if one is.
    @Published public private(set) var sheet: Tile?
    /// The buttons whose tool is running, by "<tile id>/<action id>".
    @Published public private(set) var busy: Set<String> = []
    /// What the last tap said when it failed, for a short notice.
    @Published public private(set) var notice: String?
    /// Row actions waiting out their undo window or running, and what the
    /// rows look like meanwhile: the gateway's bookkeeping (ListOutbox),
    /// kept here with this surface standing in for the gateway.
    @Published public private(set) var rows = ListOutbox()

    /// How long a row action waits before its tool is called, so it can
    /// be taken back: the gateway's window (list_actions.go). An action
    /// with `undo: false` does not wait.
    public var undoWindow: TimeInterval = 5
    private var waiting: [String: Task<Void, Never>] = [:]

    /// How often every tile is drawn again while on screen.
    public static let redrawEvery: TimeInterval = 5 * 60
    /// What this surface tells a plugin it can draw.
    static let supports = ["surface.sheet.v1", "surface.rich.v1", "surface.bars.v1"]

    /// Told after a tap's tool ran, with the plugin: the app's own store of
    /// its records takes the change over.
    public var onWrote: ((String) async -> Void)?

    private let plugins: LocalPlugins
    private let specs: [TileSpec]
    private var timer: Task<Void, Never>?
    private var visible = false
    private static let log = Logger(subsystem: "dev.aegis.client", category: "local-surface")

    public init(plugins: LocalPlugins, tiles: [TileSpec]) {
        self.plugins = plugins
        self.specs = tiles
        self.tiles = tiles.map { Tile(id: $0.id, plugin: $0.plugin, view: $0.view, title: $0.view) }
    }

    // MARK: Drawing

    /// Draws every tile.
    public func start() async {
        await draw(specs)
    }

    /// The tiles are on screen (or not): every five minutes they are drawn
    /// again while they are.
    public func setVisible(_ on: Bool) {
        guard on != visible else { return }
        visible = on
        timer?.cancel()
        timer = nil
        guard on else { return }
        timer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(Self.redrawEvery * 1_000_000_000))
                guard !Task.isCancelled, let self else { return }
                await self.start()
                await self.redrawSheet()
            }
        }
    }

    /// Draws the tiles of these views of a plugin, and the open sheet when
    /// it is one of them.
    public func changed(_ plugin: String, views: [String]) async {
        await draw(specs.filter { $0.plugin == plugin && views.contains($0.view) })
        if let sheet, sheet.plugin == plugin, views.contains(sheet.view) { await redrawSheet() }
    }

    private func draw(_ which: [TileSpec]) async {
        for spec in which {
            let drawn = await render(plugin: spec.plugin, view: spec.view, id: spec.id, args: nil)
            guard let at = tiles.firstIndex(where: { $0.id == spec.id }) else { continue }
            if tiles[at] != drawn { tiles[at] = drawn }
        }
    }

    private func redrawSheet() async {
        guard let open = sheet else { return }
        let drawn = await render(plugin: open.plugin, view: open.view, id: open.id, args: open.args)
        // Closed while it was drawn.
        guard sheet?.id == open.id else { return }
        sheet = drawn
    }

    private func render(plugin: String, view: String, id: String, args: [String: JSONValue]?) async -> Tile {
        var tile = Tile(id: id, plugin: plugin, view: view, title: view, args: args)
        var request: [String: JSONValue] = [
            "protocol": .number(1), "view": .string(view), "supports": .array(Self.supports.map(JSONValue.string)),
        ]
        if let args { request["args"] = .object(args) }
        do {
            let body = try JSONEncoder().encode(JSONValue.object(request))
            let answer = try await plugins.view(plugin, view, request: body)
            let result = try JSONDecoder().decode(ViewAnswer.self, from: answer)
            if let title = result.title, !title.isEmpty { tile.title = String(title.prefix(120)) }
            guard result.ok, let root = SceneNode(result.root) else {
                tile.error = "\(plugin): \(result.error ?? "the view's root is not a JSON object")"
                return tile
            }
            tile.root = root
            tile.detail = result.detail
            tile.span = result.span.flatMap { (1...4).contains($0) ? $0 : nil }
            tile.column = result.column.flatMap { (1...4).contains($0) ? $0 : nil }
        } catch {
            tile.error = "\(plugin): \(error)"
        }
        return tile
    }

    // MARK: Taps

    /// A button (an `action` node) of a tile or of the sheet was pressed:
    /// its tool runs, or its sheet opens. `form` holds the values of its
    /// form, `input` a line it asked for.
    public func press(tileID: String, actionID: String, form: [String: String]? = nil, input: String? = nil) async {
        guard let tile = self.tile(tileID), let root = tile.root,
              let node = Self.find(in: .object(root.raw), where: { $0["action_id"]?.stringValue == actionID }) else {
            notice = "That button is no longer there."
            return
        }
        if let sheet = node["sheet"]?.objectValue {
            await openSheet(plugin: tile.plugin, sheet)
            return
        }
        guard let call = node["plugin"]?.objectValue else { return }
        let key = "\(tileID)/\(actionID)"
        busy.insert(key)
        defer { busy.remove(key) }
        var pairs: [String: String] = [:]
        if let input { pairs["input.text"] = input }
        await run(tile, call, pairs: pairs, form: form)
    }

    /// A `slider` node was let go: its tool is called once, with the
    /// argument whose value is exactly "{{input.value}}" set to the number.
    public func slide(tileID: String, nodeID: String, value: Double) async {
        guard let tile = self.tile(tileID), let root = tile.root,
              let node = Self.find(in: .object(root.raw), where: { $0["type"]?.stringValue == "slider" && $0["id"]?.stringValue == nodeID }),
              let call = node["plugin"]?.objectValue, let tool = call["tool"]?.stringValue else { return }
        let args = (call["args"]?.objectValue ?? [:]).mapValues { $0 == .string("{{input.value}}") ? .number(value) : $0 }
        await run(tile, ["tool": .string(tool), "args": .object(args)], pairs: [:], form: nil)
    }

    /// An action on a row of a tile's list: `{{item.id}}`, `{{item.ref}}`,
    /// `{{op_id}}`, `{{input.text}}` and `{{form.<name>}}` in its
    /// arguments are the row's, as the gateway fills them.
    public func runRow(tileID: String, listID: String, itemID: String, actionID: String, option: Int? = nil,
                       input: String? = nil, form: [String: String]? = nil, action declared: ListAction? = nil) async {
        guard let tile = self.tile(tileID), let list = Self.list(listID, in: tile),
              let action = list["actions"]?.arrayValue?.compactMap(\.objectValue).first(where: { $0["id"]?.stringValue == actionID }),
              var call = action["plugin"]?.objectValue else {
            notice = "That action is no longer there."
            return
        }
        // An action with options needs one of them, and its args are laid
        // over the call's (surface.ListActionDecl.Choose).
        let options = action["options"]?.arrayValue?.compactMap(\.objectValue) ?? []
        if !options.isEmpty {
            guard let option, options.indices.contains(option) else {
                notice = "Choose one of the options."
                return
            }
            var args = call["args"]?.objectValue ?? [:]
            args.merge(options[option]["args"]?.objectValue ?? [:]) { _, chosen in chosen }
            call["args"] = .object(args)
        } else if option != nil {
            notice = "That action has no options."
            return
        }
        let item = list["items"]?.arrayValue?.compactMap(\.objectValue).first { $0["id"]?.stringValue == itemID }
        let opID = UUID().uuidString.lowercased()
        var pairs = ["item.id": itemID, "item.ref": item?["ref"]?.stringValue ?? "", "op_id": opID]
        if let input { pairs["input.text"] = input }
        let key = ListRowKey(widgetID: tileID, nodeID: listID, itemID: itemID)
        let window = action["undo"] == .bool(false) ? 0 : undoWindow
        let label = action["label"]?.stringValue ?? actionID
        _ = rows.begin(
            opID: opID, key: key, action: declared ?? ListAction(id: actionID, label: label),
            itemTitle: item?["title"]?.stringValue ?? "", option: option, text: input, form: form)
        rows.apply(.init(opID: opID, ok: true, state: "queued", undoMS: window > 0 ? Int(window * 1000) : nil), now: Date())
        guard window > 0 else {
            await perform(opID: opID, key: key, tile: tile, call: call, pairs: pairs, form: form)
            return
        }
        waiting[opID] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(window * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.rows.expire(now: Date())
            await self.perform(opID: opID, key: key, tile: tile, call: call, pairs: pairs, form: form)
        }
    }

    /// Takes back a row action still in its undo window: its tool is
    /// never called.
    public func undo(opID: String) {
        guard let task = waiting.removeValue(forKey: opID) else { return }
        task.cancel()
        rows.undoRequested(opID: opID)
        rows.apply(.init(opID: opID, ok: true, state: "cancelled"), now: Date())
    }

    /// The row action's call, once its window is over; then the row shows
    /// what the plugin drew, or why it did not go through.
    private func perform(
        opID: String, key: ListRowKey, tile: Tile, call: [String: JSONValue], pairs: [String: String], form: [String: String]?
    ) async {
        waiting[opID] = nil
        if await run(tile, call, pairs: pairs, form: form) != nil {
            rows.gatewaySent(widgetID: key.widgetID)
            return
        }
        let why = notice ?? "It did not go through."
        rows.apply(.init(opID: opID, ok: false, code: "plugin"), now: Date())
        rows.note(why, key: key, now: Date())
        notice = nil
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64((ListOutbox.noticeSeconds + 0.1) * 1_000_000_000))
            self?.rows.expire(now: Date())
        }
    }

    /// A line typed into a list's compose field.
    public func compose(tileID: String, listID: String, text: String) async {
        guard let tile = self.tile(tileID), let list = Self.list(listID, in: tile),
              let call = list["compose"]?.objectValue?["plugin"]?.objectValue else { return }
        await run(tile, call, pairs: ["input.text": text], form: nil)
    }

    /// A row that carries `sheet` was opened.
    public func openRow(tileID: String, listID: String, itemID: String) async {
        guard let tile = self.tile(tileID), let list = Self.list(listID, in: tile),
              let item = list["items"]?.arrayValue?.compactMap(\.objectValue).first(where: { $0["id"]?.stringValue == itemID }),
              let sheet = item["sheet"]?.objectValue else { return }
        await openSheet(plugin: tile.plugin, sheet)
    }

    public func closeSheet() {
        sheet = nil
    }

    public func clearNotice() {
        notice = nil
    }

    private func openSheet(plugin: String, _ sheet: [String: JSONValue]) async {
        guard let view = sheet["view"]?.stringValue else { return }
        let args = sheet["args"]?.objectValue ?? [:]
        let id = "plugin.\(plugin).\(view).sheet"
        self.sheet = Tile(id: id, plugin: plugin, view: view, title: view, args: args)
        let drawn = await render(plugin: plugin, view: view, id: id, args: args)
        guard self.sheet?.id == id else { return }
        self.sheet = drawn
    }

    /// Calls a tool as a tap, then draws what it changed and the view the
    /// tap came from.
    @discardableResult
    func run(_ tile: Tile, _ call: [String: JSONValue], pairs: [String: String], form: [String: String]?) async -> CallAnswer? {
        guard let tool = call["tool"]?.stringValue else { return nil }
        let args = Self.expand(call["args"]?.objectValue ?? [:], pairs: pairs, form: form ?? [:])
        let answer = await self.call(tile.plugin, tool, args: args)
        guard let answer else { return nil }
        var views = answer.changed ?? []
        if !views.contains(tile.view) { views.append(tile.view) }
        // First, so that no other sync takes the change over unseen.
        await onWrote?(tile.plugin)
        await changed(tile.plugin, views: views)
        return answer
    }

    /// One tool call as the owner's: a tap, or (`device`) what this
    /// device hands a plugin, as the ingest endpoint does. Nil, with a
    /// notice, when it failed.
    public func call(_ plugin: String, _ tool: String, args: [String: JSONValue], origin: String = "tap") async -> CallAnswer? {
        do {
            let context = try JSONEncoder().encode(JSONValue.object(["origin": .string(origin), "principal": .string("owner")]))
            let body = try JSONEncoder().encode(JSONValue.object(args))
            let raw = try await plugins.call(plugin, tool, context: context, args: body)
            let answer = try JSONDecoder().decode(CallAnswer.self, from: raw)
            if !answer.ok {
                notice = answer.error ?? "\(plugin) could not do that."
                return nil
            }
            Self.log.info("tap \(plugin, privacy: .public) \(tool, privacy: .public) changed \(answer.changed?.count ?? 0)")
            return answer
        } catch {
            notice = "\(plugin) could not do that: \(error)"
            return nil
        }
    }

    private func tile(_ id: String) -> Tile? {
        if let sheet, sheet.id == id { return sheet }
        return tiles.first { $0.id == id }
    }

    // MARK: Scenes

    /// Fills the gateway's templates in a call's arguments: top-level
    /// strings only, in one pass (typed text that looks like a template
    /// stays text).
    static func expand(_ args: [String: JSONValue], pairs: [String: String], form: [String: String]) -> [String: JSONValue] {
        var all = pairs
        for (name, value) in form { all["form.\(name)"] = value }
        return args.mapValues { value in
            guard case .string(let text) = value else { return value }
            return .string(replace(text, all))
        }
    }

    private static func replace(_ text: String, _ vars: [String: String]) -> String {
        var out = ""
        var rest = Substring(text)
        while let open = rest.range(of: "{{") {
            out += rest[..<open.lowerBound]
            let after = rest[open.upperBound...]
            guard let close = after.range(of: "}}") else {
                out += rest[open.lowerBound...]
                return out
            }
            let name = String(after[..<close.lowerBound])
            if let value = vars[name] { out += value } else { out += rest[open.lowerBound..<close.upperBound] }
            rest = after[close.upperBound...]
        }
        return out + rest
    }

    static func list(_ id: String, in tile: Tile) -> [String: JSONValue]? {
        guard let root = tile.root else { return nil }
        return find(in: .object(root.raw)) { $0["type"]?.stringValue == "list" && $0["id"]?.stringValue == id }
    }

    /// The first object in the tree, depth first, that matches.
    static func find(in value: JSONValue, where match: ([String: JSONValue]) -> Bool) -> [String: JSONValue]? {
        switch value {
        case .object(let object):
            if match(object) { return object }
            for key in object.keys.sorted() {
                if let found = find(in: object[key]!, where: match) { return found }
            }
            return nil
        case .array(let items):
            for item in items {
                if let found = find(in: item, where: match) { return found }
            }
            return nil
        default:
            return nil
        }
    }
}

/// A plugin's answer to a call (protocol.CallResult).
public struct CallAnswer: Decodable, Equatable, Sendable {
    public var ok: Bool
    public var content: String?
    public var data: JSONValue?
    public var error: String?
    public var changed: [String]?
}

/// A plugin's answer to a view (protocol.ViewResult).
struct ViewAnswer: Decodable {
    var ok: Bool
    var title: String?
    var root: JSONValue?
    var span: Int?
    var detail: String?
    var column: Int?
    var error: String?
}
