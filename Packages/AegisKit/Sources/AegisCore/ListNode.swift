import Foundation

// The `list` scene node: rows that are swiped for actions, like a mail
// list. Everything here is plain data and arithmetic (reading the node,
// which actions a row offers, where a swipe is), so it is tested without a
// screen. The view is ListNodeView in AegisKit.
//
// The gateway's built-in `list` node (conduit surface/list_node.go). On the
// owner's home tiles, against a gateway that takes row actions
// (`surface.list.v1`), an action is sent to the gateway and the gateway
// says how the row stands (ListLive.swift). In the demo an action changes
// the list on this device only (ListLocalState). Anywhere else a list is
// rows and their details. Properties this build does not know are ignored.

/// What happens to the row when an action runs.
public enum ListEffect: String, Sendable {
    /// The row leaves the list.
    case remove
    /// The row stays; it is marked as waiting on the action.
    case keep
    /// The row stays and its `unread` or `flagged` state changes.
    case set
}

/// Something that can be done to a row.
public struct ListAction: Identifiable, Equatable, Sendable {
    public var id: String
    public var label: String
    /// A name from `ListIcon.symbols`.
    public var icon: String?
    public var tone: Tone?
    public var effect: ListEffect
    /// For `set`: the row state to write (`unread`, `flagged`).
    public var set: [String: Bool]
    /// For `set`: what the action is called, and its icon, on a row that
    /// is already in that state, where running it takes the state back.
    public var altLabel: String?
    public var altIcon: String?
    /// What to ask before the action runs ("Delete this message?"). An
    /// action that has one is never run by a gesture alone.
    public var confirm: String?
    /// For `keep`: the icon the row shows in place of its own while the
    /// action waits and runs.
    public var pendingIcon: String?
    /// Choices the user is given before the action is sent; empty for an
    /// action that asks nothing.
    public var options: [ListOption]
    /// A line of text the user is asked for before the action is sent
    /// (ListInput.swift); nil for an action that asks for none.
    public var input: ListInputAsk?
    /// Fields the user fills in before the action is sent
    /// (ActionForm.swift); nil for an action that asks for none.
    public var form: ActionForm?

    public init(
        id: String, label: String, icon: String? = nil, tone: Tone? = nil, effect: ListEffect = .keep,
        set: [String: Bool] = [:], altLabel: String? = nil, altIcon: String? = nil, confirm: String? = nil,
        pendingIcon: String? = nil, options: [ListOption] = [], input: ListInputAsk? = nil,
        form: ActionForm? = nil
    ) {
        self.input = input
        self.form = form
        self.id = id
        self.label = label
        self.icon = icon
        self.tone = tone
        self.effect = effect
        self.set = set
        self.altLabel = altLabel
        self.altIcon = altIcon
        self.confirm = confirm
        self.pendingIcon = pendingIcon
        self.options = options
    }

    /// The question to put before running this action on `item`, or nil
    /// when it runs at once.
    public func confirmation(for item: ListItem) -> ListConfirmation? {
        guard let question = confirm?.trimmingCharacters(in: .whitespacesAndNewlines), !question.isEmpty else { return nil }
        return ListConfirmation(itemID: item.id, action: self, title: question, subject: item.title, destructive: tone == .crit || effect == .remove)
    }

    /// The action as `item` offers it. A `set` action on a row already in
    /// that state is offered as its opposite: it writes the other values
    /// and carries the other name ("Read" on a read row is "Unread"), so
    /// the name always says what running it will do. Without an `alt_label`
    /// the name is "Undo" and the action's own.
    public func resolved(for item: ListItem) -> ListAction {
        guard effect == .set, !set.isEmpty else { return self }
        let current = ["unread": item.unread, "flagged": item.flagged]
        guard set.allSatisfy({ current[$0.key] == $0.value }) else { return self }
        var opposite = self
        opposite.label = altLabel ?? "Undo \(label.lowercased())"
        opposite.icon = altIcon ?? icon
        opposite.set = set.mapValues { !$0 }
        opposite.altLabel = label
        opposite.altIcon = icon
        // The question was written for the action as declared, not for
        // taking it back.
        opposite.confirm = nil
        return opposite
    }
}

/// A question to answer before an action is sent: the action's `confirm`
/// text, the row it is about, and the button that goes ahead.
public struct ListConfirmation: Identifiable, Equatable, Sendable {
    public var itemID: String
    public var action: ListAction
    /// The action's `confirm` text.
    public var title: String
    /// The row's title, shown under the question.
    public var subject: String
    /// Whether going ahead is drawn as destructive.
    public var destructive: Bool

    public var id: String { "\(itemID)/\(action.id)" }
    /// The label of the button that goes ahead.
    public var button: String { action.label }
}

/// One row.
public struct ListItem: Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var subtitle: String?
    public var preview: String?
    /// Short and right-aligned: a time, a count.
    public var meta: String?
    public var unread: Bool
    public var flagged: Bool
    public var badge: String?
    /// A name from `ListIcon.symbols`, drawn before the title.
    public var icon: String?
    /// Colours the icon and the badge.
    public var tone: Tone?
    /// A web page about the row, opened from the detail sheet.
    public var href: String?
    /// Markdown for the detail sheet.
    public var detail: String?
    /// The agent's handle for what the row stands for (a message id).
    /// Never shown.
    public var ref: String?
    /// Action ids for this row only; nil means the list's own.
    public var leading: [String]?
    public var trailing: [String]?
    /// The action a tap on the row's icon runs.
    public var tap: String?
    /// Action ids the held row's menu adds, for this row only; nil means
    /// the list's own.
    public var menu: [String]?
    /// Icons drawn before the row's own (a journal's signifiers).
    public var signifiers: [String]
    /// A line through the title.
    public var struck: Bool
    /// The title is board text: drawn in the monospaced face.
    public var mono: Bool
    /// How deep the row is nested, 0 to `ListSpec.maxIndent`.
    public var indent: Int
    /// A tap on the row opens a sheet the row's plugin draws
    /// (ListSheet.swift). What it opens is the gateway's to know.
    public var opensSheet: Bool
    /// What an action that asks for a line starts from, when that is not
    /// the row's title (`input_text`): a record as it is typed.
    public var inputText: String?
    /// A small square picture before the title (`surface.rich.v1`,
    /// RichScene.swift); nil for a row without one.
    public var image: ListThumb?
    /// A thin bar under the row's text (`surface.bars.v1`).
    public var bar: ListBar?
    /// A few characters in a column of their own before the title and the
    /// picture: a time.
    public var lead: String?
    /// A figure at the right of the row, and a quieter line under it
    /// ("420 kcal" over "18 g P").
    public var value: String?
    public var valueDetail: String?

    public init(
        id: String, title: String, subtitle: String? = nil, preview: String? = nil, meta: String? = nil,
        unread: Bool = false, flagged: Bool = false, badge: String? = nil, icon: String? = nil,
        tone: Tone? = nil, href: String? = nil, detail: String? = nil, ref: String? = nil,
        leading: [String]? = nil, trailing: [String]? = nil, tap: String? = nil, menu: [String]? = nil,
        signifiers: [String] = [], struck: Bool = false, indent: Int = 0, opensSheet: Bool = false,
        inputText: String? = nil, mono: Bool = false
    ) {
        self.mono = mono
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.preview = preview
        self.meta = meta
        self.unread = unread
        self.flagged = flagged
        self.badge = badge
        self.icon = icon
        self.tone = tone
        self.href = href
        self.detail = detail
        self.ref = ref
        self.leading = leading
        self.trailing = trailing
        self.tap = tap
        self.menu = menu
        self.signifiers = Array(signifiers.prefix(ListSpec.maxSignifiers))
        self.struck = struck
        self.indent = min(max(indent, 0), ListSpec.maxIndent)
        self.opensSheet = opensSheet
        self.inputText = inputText
    }

    /// Whether the row's details say more than the row and its menu do: it
    /// has text of its own for them, a page to open, or a preview the row
    /// may have cut short. A row's menu offers Details only then; its
    /// title and subtitle are on the menu itself, in full.
    public var hasMoreToShow: Bool {
        detail != nil || href != nil || preview != nil
    }
}

/// The side of a row that actions sit on. A swipe to the right uncovers
/// the leading side.
public enum ListEdge: String, Sendable, CaseIterable {
    case leading, trailing
}

/// A `list` node, read.
public struct ListSpec: Equatable, Sendable {
    public static let nodeType = "list"
    /// The most actions one side of a row shows.
    public static let maxPerEdge = 3
    /// The rows a list shows before it scrolls in its own box, when the
    /// node does not say: fewer on a screen as narrow as a phone's, where
    /// six rows are taller than the page.
    public static let defaultMaxRows = 6
    public static let narrowDefaultMaxRows = 4
    public static let maxRowsRange = 1...50

    public var actions: [ListAction]
    public var leading: [String]
    public var trailing: [String]
    public var items: [ListItem]
    /// Shown when there are no rows.
    public var empty: String?
    /// The rows shown at once, as the node gives them (`max_rows`, kept
    /// within `maxRowsRange`); nil when it does not say. See `rowLimit`.
    public var maxRows: Int?
    /// Action ids a held row's menu adds to those of its sides.
    public var menu: [String]
    /// The stops of the rows' slider, in order (ListJournal.swift).
    public var slider: [String]
    /// The line the user types into under the rows, on a plugin's tile
    /// (ListInput.swift); nil for a list without one.
    public var compose: ListInputAsk?

    public init(
        actions: [ListAction] = [], leading: [String] = [], trailing: [String] = [], items: [ListItem] = [],
        empty: String? = nil, maxRows: Int? = nil, menu: [String] = [], slider: [String] = [],
        compose: ListInputAsk? = nil
    ) {
        self.compose = compose
        self.maxRows = maxRows.map { min(max($0, Self.maxRowsRange.lowerBound), Self.maxRowsRange.upperBound) }
        self.actions = actions
        self.leading = leading
        self.trailing = trailing
        self.items = items
        self.empty = empty
        self.menu = menu
        self.slider = slider
    }

    /// Reads a node. Entries without an id are dropped (an action or a row
    /// that cannot be named cannot be acted on), and so is a second entry
    /// with an id already seen.
    public init(_ node: SceneNode) {
        var seenActions = Set<String>()
        actions = node.objects("actions").compactMap { raw in
            guard let id = raw["id"]?.stringValue, !id.isEmpty, seenActions.insert(id).inserted else { return nil }
            // A form this build cannot show: the gateway would refuse the
            // action without its values, so it is not offered.
            if raw["form"] != nil, ActionForm(raw["form"]) == nil { return nil }
            var set: [String: Bool] = [:]
            for (key, value) in raw["set"]?.objectValue ?? [:] where ListLocalState.fields.contains(key) {
                if case .bool(let flag) = value { set[key] = flag }
            }
            return ListAction(
                id: id, label: raw["label"]?.stringValue ?? id, icon: raw["icon"]?.stringValue,
                tone: raw["tone"]?.stringValue.flatMap(Tone.init(rawValue:)),
                effect: raw["effect"]?.stringValue.flatMap(ListEffect.init(rawValue:)) ?? .keep, set: set,
                altLabel: raw["alt_label"]?.stringValue, altIcon: raw["alt_icon"]?.stringValue,
                confirm: raw["confirm"]?.stringValue, pendingIcon: raw["pending_icon"]?.stringValue,
                // Every choice is kept, labelled or not: the gateway is
                // sent its place in the list.
                options: (raw["options"]?.arrayValue ?? []).map {
                    ListOption(label: $0.objectValue?["label"]?.stringValue ?? "")
                }, input: ListInputAsk(raw["input"]), form: ActionForm(raw["form"]))
        }
        leading = node.strings("leading")
        // A list that declares actions and names neither side would offer
        // none of them: its first actions are then on the trailing side,
        // in the order declared. The gateway applies the same rule.
        trailing = node.raw["leading"] == nil && node.raw["trailing"] == nil
            ? actions.prefix(Self.maxPerEdge).map(\.id) : node.strings("trailing")
        var seenItems = Set<String>()
        items = node.objects("items").compactMap { raw in
            guard let id = raw["id"]?.stringValue, !id.isEmpty, seenItems.insert(id).inserted else { return nil }
            func flag(_ key: String) -> Bool { if case .bool(let on)? = raw[key] { return on } else { return false } }
            func text(_ key: String) -> String? {
                guard let value = raw[key]?.stringValue, !value.isEmpty else { return nil }
                return value
            }
            func ids(_ key: String) -> [String]? { raw[key]?.arrayValue?.compactMap(\.stringValue) }
            var item = ListItem(
                id: id, title: raw["title"]?.stringValue ?? "", subtitle: text("subtitle"), preview: text("preview"),
                meta: text("meta"), unread: flag("unread"), flagged: flag("flagged"), badge: text("badge"),
                icon: text("icon"), tone: text("tone").flatMap(Tone.init(rawValue:)), href: text("href"),
                detail: text("detail"), ref: text("ref"), leading: ids("leading"), trailing: ids("trailing"),
                tap: text("tap"), menu: ids("menu"), signifiers: ids("signifiers") ?? [], struck: flag("struck"),
                indent: raw["indent"]?.numberValue.map { Int($0.rounded()) } ?? 0,
                opensSheet: raw["sheet"]?.objectValue != nil, inputText: text("input_text"),
                mono: raw["title_style"]?.stringValue == "mono")
            item.readRich(raw)
            item.bar = ListBar(raw["bar"])
            return item
        }
        empty = node.string("empty")
        menu = node.strings("menu")
        slider = node.strings("slider")
        // The gateway holds the tool the line goes to; without one named
        // there is nothing to send it to.
        compose = node.raw["compose"]?.objectValue?["plugin"] == nil ? nil : ListInputAsk(node.raw["compose"])
        maxRows = node.number("max_rows").map {
            min(max(Int($0.rounded()), Self.maxRowsRange.lowerBound), Self.maxRowsRange.upperBound)
        }
    }

    /// The rows shown at once; a longer list scrolls in its own box. The
    /// node's own number on every screen, else the default for the width.
    public func rowLimit(narrow: Bool) -> Int {
        maxRows ?? (narrow ? Self.narrowDefaultMaxRows : Self.defaultMaxRows)
    }

    /// The height of the list's box when it has more rows than `maxRows`:
    /// that of its first `maxRows` rows, the rest being scrolled to. Nil
    /// when every row fits, or before the rows on show have been measured.
    public static func boxHeight(rowHeights: [Double], maxRows: Int) -> Double? {
        guard rowHeights.count > maxRows else { return nil }
        let shown = rowHeights.prefix(maxRows)
        guard shown.allSatisfy({ $0 > 0 }) else { return nil }
        return shown.reduce(0, +)
    }

    /// The actions a row shows on one side, outermost first: the first is
    /// the one a full swipe runs. The row's own list replaces the node's
    /// (an empty one means none). Ids that name no action are skipped, an
    /// id is used once, and at most `maxPerEdge` are kept. Each is as the
    /// row offers it (see `ListAction.resolved`).
    public func actions(for item: ListItem, edge: ListEdge) -> [ListAction] {
        let ids: [String]
        switch edge {
        case .leading: ids = item.leading ?? leading
        case .trailing: ids = item.trailing ?? trailing
        }
        var seen = Set<String>()
        var found: [ListAction] = []
        for id in ids where seen.insert(id).inserted {
            if let action = actions.first(where: { $0.id == id }) { found.append(action.resolved(for: item)) }
            if found.count == Self.maxPerEdge { break }
        }
        return found
    }

    /// Every action a row offers, for the detail sheet and the menus: the
    /// one its tap runs, then trailing (the side a mail list swipes to),
    /// then leading, then what its hold menu adds, each once.
    public func allActions(for item: ListItem) -> [ListAction] {
        var seen = Set<String>()
        let tap = tapAction(for: item).map { [$0] } ?? []
        return (tap + actions(for: item, edge: .trailing) + actions(for: item, edge: .leading) + menuActions(for: item))
            .filter { seen.insert($0.id).inserted }
    }
}

/// The system symbol for each icon name an action can carry. A closed set:
/// the agent picks a name, never a symbol.
public enum ListIcon {
    public static let symbols: [String: String] = [
        "archive": "archivebox.fill",
        "trash": "trash.fill",
        "edit": "pencil",
        "clock": "clock.fill",
        "bell": "bell.fill",
        "flag": "flag.fill",
        "envelope": "envelope.fill",
        "envelope-open": "envelope.open.fill",
        "reply": "arrowshape.turn.up.left.fill",
        "pin": "pin.fill",
        "check": "checkmark",
        "star": "star.fill",
        "folder": "folder.fill",
        "mute": "bell.slash.fill",
        "eye": "eye.fill",
        "more": "ellipsis",
        "undo": "arrow.uturn.backward",
        // A journal's icons are drawn as glyphs where there is room
        // (ListGlyph); these stand in for them in menus and small buttons.
        "bujo-task": "circle.fill",
        "bujo-done": "xmark",
        "bujo-migrated": "chevron.right",
        "bujo-scheduled": "chevron.left",
        "bujo-struck": "strikethrough",
        "bujo-event": "circle",
        "bujo-note": "minus",
        "bujo-priority": "asterisk",
        "bujo-inspiration": "exclamationmark",
        "bujo-explore": "eye",
    ]

    /// Nil for a name this build does not know: the button then shows its
    /// label alone.
    public static func symbol(_ name: String?) -> String? {
        guard let name else { return nil }
        return symbols[name]
    }

    /// Words an action is often called by, for an icon name outside the
    /// set (or none): the symbol that says the same.
    private static let hints: [(words: [String], symbol: String)] = [
        (["done", "complete", "finish", "resolve", "ack", "approve", "accept", "ok"], "checkmark"),
        (["archive"], "archivebox.fill"),
        (["file", "folder", "move"], "folder.fill"),
        (["delete", "trash", "remove", "discard"], "trash.fill"),
        (["flag"], "flag.fill"),
        (["star", "favorite", "favourite"], "star.fill"),
        (["snooze", "later", "defer", "remind", "clock"], "clock.fill"),
        (["reply", "respond", "answer"], "arrowshape.turn.up.left.fill"),
        (["read", "open", "view", "show"], "eye.fill"),
        (["mute", "silence", "ignore"], "bell.slash.fill"),
        (["notify", "ping", "alert", "bell"], "bell.fill"),
        (["pin"], "pin.fill"),
        (["mail", "send", "forward"], "envelope.fill"),
        (["undo", "revert"], "arrow.uturn.backward"),
    ]

    /// A symbol for a button that has room for nothing else, so that two
    /// actions never look alike for want of a known icon: the icon when
    /// this build knows it, else one its id, icon name or label suggests,
    /// else the label's first letter in a circle.
    public static func buttonSymbol(icon: String?, id: String, label: String) -> String {
        if let known = symbol(icon) { return known }
        let words = [icon ?? "", id, label].joined(separator: " ").lowercased()
            .split(whereSeparator: { !$0.isLetter }).map(String.init)
        for hint in hints where words.contains(where: { word in hint.words.contains { word.hasPrefix($0) } }) {
            return hint.symbol
        }
        let first = (label.isEmpty ? id : label).lowercased().unicodeScalars.first { ("a"..."z").contains($0) }
        return first.map { "\($0).circle.fill" } ?? symbols["more"] ?? "ellipsis"
    }
}

// MARK: Local effects

/// What the actions run on this device have done to a list, until the
/// gateway's next version of it replaces them: rows taken out, rows whose
/// state changed, rows waiting on an action. The last action can be undone.
public struct ListLocalState: Equatable, Sendable {
    /// The row state a `set` action may write.
    public static let fields: Set<String> = ["unread", "flagged"]

    /// What ran last, kept so it can be taken back.
    public struct Undo: Equatable, Sendable {
        public var itemID: String
        public var itemTitle: String
        public var action: ListAction
        fileprivate var before: ListLocalState.Snapshot
    }

    fileprivate struct Snapshot: Equatable, Sendable {
        var removed: Bool
        var unread: Bool?
        var flagged: Bool?
        var pending: String?
        var marked: String?
    }

    public private(set) var removed: Set<String> = []
    public private(set) var unread: [String: Bool] = [:]
    public private(set) var flagged: [String: Bool] = [:]
    /// Row id -> the label of the action it waits on.
    public private(set) var pending: [String: String] = [:]
    /// Row id -> the icon a `keep` action with a `pending_icon` left it
    /// with. With no gateway to draw the list again, the mark stays.
    public private(set) var marked: [String: String] = [:]
    public private(set) var undo: Undo?

    public init() {}

    /// The rows to show: the ones not taken out, with their state as the
    /// actions left it.
    public func visible(_ items: [ListItem]) -> [ListItem] {
        items.filter { !removed.contains($0.id) }.map { item in
            var shown = item
            shown.unread = unread[item.id] ?? item.unread
            shown.flagged = flagged[item.id] ?? item.flagged
            if let icon = marked[item.id] {
                shown.icon = icon
                shown.struck = icon == "bujo-struck"
                // A marked bullet is decided: tapping it again does nothing.
                shown.tap = nil
            }
            return shown
        }
    }

    /// Runs `action` on `item` (as shown, so with earlier changes applied).
    /// A `set` that would change nothing flips the state instead, so one
    /// "Read" action reads as a toggle while the list is only local.
    public mutating func apply(_ action: ListAction, to item: ListItem) {
        let before = Snapshot(
            removed: removed.contains(item.id), unread: unread[item.id], flagged: flagged[item.id],
            pending: pending[item.id], marked: marked[item.id])
        switch action.effect {
        case .remove:
            removed.insert(item.id)
        case .keep:
            if let icon = action.pendingIcon { marked[item.id] = icon } else { pending[item.id] = action.label }
        case .set:
            let current = ["unread": item.unread, "flagged": item.flagged]
            let alreadySo = action.set.allSatisfy { current[$0.key] == $0.value }
            for (key, value) in action.set {
                let next = alreadySo ? !value : value
                if key == "unread" { unread[item.id] = next } else if key == "flagged" { flagged[item.id] = next }
            }
        }
        undo = Undo(itemID: item.id, itemTitle: item.title, action: action, before: before)
    }

    /// Takes back the last action. Does nothing when there is none.
    public mutating func undoLast() {
        guard let undo else { return }
        let id = undo.itemID
        if undo.before.removed { removed.insert(id) } else { removed.remove(id) }
        unread[id] = undo.before.unread
        flagged[id] = undo.before.flagged
        pending[id] = undo.before.pending
        marked[id] = undo.before.marked
        self.undo = nil
    }

    /// The time to undo ran out: the action stands.
    public mutating func forgetUndo() { undo = nil }
}

// MARK: Swipe

/// Where a row is in a swipe, from how far it has been dragged. Plain
/// arithmetic, shared by touch, the pointer and the trackpad.
public struct ListSwipe: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case rest
        /// Part-way: the buttons of one side are showing.
        case reveal(ListEdge)
        /// Far enough that letting go runs the first action.
        case full(ListEdge)
    }

    /// How a row comes to rest when the drag ends.
    public enum Settle: Equatable, Sendable {
        case close
        /// The buttons of one side stay showing.
        case open(ListEdge)
        /// Run the first action of that side.
        case run(ListEdge)
    }

    /// The width of the row.
    public var width: Double
    /// The width of one action button.
    public var button: Double
    public var leadingCount: Int
    public var trailingCount: Int

    public init(width: Double, button: Double, leadingCount: Int, trailingCount: Int) {
        self.width = width
        self.button = button
        self.leadingCount = leadingCount
        self.trailingCount = trailingCount
    }

    /// The width a button gets in a row `rowWidth` wide whose fuller side
    /// has `count` of them: the preferred width, less in a narrow row, so
    /// the open buttons leave some of the row showing and a full swipe
    /// still has somewhere to go.
    public static func buttonWidth(preferred: Double, rowWidth: Double, count: Int) -> Double {
        guard count > 0, rowWidth > 0 else { return preferred }
        return min(preferred, rowWidth * 0.62 / Double(count))
    }

    public func count(_ edge: ListEdge) -> Int { edge == .leading ? leadingCount : trailingCount }

    /// How far the row sits from rest when a side's buttons are open.
    public func openWidth(_ edge: ListEdge) -> Double { Double(count(edge)) * button }

    /// Past this, letting go runs the first action: well beyond the open
    /// buttons and at least half the row, but never more than the row can
    /// travel.
    public func fullThreshold(_ edge: ListEdge) -> Double {
        let wanted = max(openWidth(edge) + button * 0.9, width * 0.55)
        return min(wanted, max(openWidth(edge) + 24, width - 24))
    }

    /// The side a row dragged to `offset` shows. Positive is to the right.
    public static func edge(for offset: Double) -> ListEdge? {
        offset > 0 ? .leading : (offset < 0 ? .trailing : nil)
    }

    /// Where the row is drawn for a drag of `translation` that began with
    /// the row at `start` (0, or an open side). A side with no actions
    /// gives a little and resists; no side moves past the row's width.
    public func offset(start: Double, translation: Double) -> Double {
        let raw = start + translation
        guard let edge = Self.edge(for: raw) else { return 0 }
        let sign: Double = raw > 0 ? 1 : -1
        let distance = abs(raw)
        if count(edge) == 0 {
            // Nothing on this side: a short, damped pull.
            return sign * min(18, distance * 0.18)
        }
        return sign * min(distance, width)
    }

    public func phase(offset: Double) -> Phase {
        guard let edge = Self.edge(for: offset), count(edge) > 0 else { return .rest }
        return abs(offset) >= fullThreshold(edge) ? .full(edge) : .reveal(edge)
    }

    /// Where the row goes when the drag ends at `offset`. `velocity` is in
    /// points a second along the drag; a flick opens or closes a row that
    /// was let go before half-way, but only distance runs an action.
    public func settle(offset: Double, velocity: Double = 0) -> Settle {
        switch phase(offset: offset) {
        case .rest:
            return .close
        case .full(let edge):
            return .run(edge)
        case .reveal(let edge):
            let outward = edge == .leading ? velocity : -velocity
            if outward > 300 { return .open(edge) }
            if outward < -300 { return .close }
            return abs(offset) >= openWidth(edge) / 2 ? .open(edge) : .close
        }
    }

    /// The offset a settled row rests at.
    public func restOffset(_ settle: Settle) -> Double {
        switch settle {
        case .close, .run: return 0
        case .open(.leading): return openWidth(.leading)
        case .open(.trailing): return -openWidth(.trailing)
        }
    }

    /// Whether a drag that starts moving by (`dx`, `dy`) is this row's:
    /// it must be clearly sideways, and towards a side that has actions or
    /// back from an open one. Anything else is left to the scroll views
    /// around the list (the page up and down, the pager sideways).
    public func claims(dx: Double, dy: Double, start: Double) -> Bool {
        guard abs(dx) > abs(dy) * 1.25, dx != 0 else { return false }
        if start != 0 { return true }
        return count(dx > 0 ? .leading : .trailing) > 0
    }
}
