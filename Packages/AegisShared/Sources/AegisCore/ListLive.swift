import Foundation

// Actions on the rows of a `list` on a home tile, against a gateway
// (conduit gateway/list_actions.go, `surface.list.v1`). The user swipes a
// row; this app sends `surface_item_action` with an id of its own making
// for that one gesture, shows the effect at once, and from then on draws
// what the gateway says: every home tile comes with the state of its rows
// (`item_states`), and a change to one row is the home op `item.state`.
//
// Everything here is plain data, so it is tested without a screen or a
// connection. The demo's lists do not come through here: they change on
// this device only (ListLocalState).

extension Capability {
    /// This client runs the actions of list rows on home tiles.
    public static let surfaceListV1 = "surface.list.v1"
}

/// One row of one list on one home tile.
public struct ListRowKey: Hashable, Sendable {
    public var widgetID: String
    public var nodeID: String
    public var itemID: String

    public init(widgetID: String, nodeID: String, itemID: String) {
        self.widgetID = widgetID
        self.nodeID = nodeID
        self.itemID = itemID
    }
}

/// How the gateway says a row is to be shown, beside what the tile has.
/// Empty means: as the tile has it. Decoding is lenient: a field this build
/// cannot read is left out, never a failed frame.
public struct ListItemState: Codable, Equatable, Sendable {
    /// Set in a list of states (`item_states`); on an `item.state` op the
    /// op names the row.
    public var widgetID: String?
    public var nodeID: String?
    public var itemID: String?
    /// The row is not shown: a remove waits or was done.
    public var hidden: Bool
    /// Row flags (`unread`, `flagged`) to show instead of the tile's.
    public var flags: [String: Bool]
    /// The id of the action the row waits on.
    public var pending: String?
    /// The id of the action that failed on the row, why, and its op.
    public var failed: String?
    public var reason: String?
    public var opID: String?
    /// The id of an action that was carried out away from the tile (by
    /// the agent or a chain) on a row that stays, and what the agent said
    /// it did. The gateway keeps them for a while, then drops them.
    public var done: String?
    public var note: String?
    /// On an `item.state` op: the gateway also wrote `hidden` or `flags`
    /// into the tile, and this copy of the tile is to get the same.
    public var commit: Bool

    enum CodingKeys: String, CodingKey {
        case widgetID = "widget_id"
        case nodeID = "node_id"
        case itemID = "item_id"
        case hidden, flags, pending, failed, reason, commit, done, note
        case opID = "op_id"
    }

    public init(
        hidden: Bool = false, flags: [String: Bool] = [:], pending: String? = nil, failed: String? = nil,
        reason: String? = nil, opID: String? = nil, commit: Bool = false, done: String? = nil, note: String? = nil
    ) {
        self.done = done
        self.note = note
        self.hidden = hidden
        self.flags = flags
        self.pending = pending
        self.failed = failed
        self.reason = reason
        self.opID = opID
        self.commit = commit
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) -> String? {
            guard let value = try? c.decodeIfPresent(String.self, forKey: key), !value.isEmpty else { return nil }
            return value
        }
        widgetID = text(.widgetID)
        nodeID = text(.nodeID)
        itemID = text(.itemID)
        hidden = (try? c.decodeIfPresent(Bool.self, forKey: .hidden)) ?? false
        flags = ((try? c.decodeIfPresent([String: Bool].self, forKey: .flags)) ?? [:])
            .filter { ListLocalState.fields.contains($0.key) }
        pending = text(.pending)
        failed = text(.failed)
        reason = text(.reason)
        opID = text(.opID)
        done = text(.done)
        // A note says what a finished action did: none without one.
        note = done == nil ? nil : text(.note)
        commit = (try? c.decodeIfPresent(Bool.self, forKey: .commit)) ?? false
    }

    public var isEmpty: Bool { !hidden && flags.isEmpty && pending == nil && failed == nil && done == nil }

    /// What a row says about its finished action: "Later: Snoozed until
    /// Monday", or "Later: done" when the agent gave no note.
    public static func outcome(label: String, note: String?) -> String {
        "\(label): \(note ?? "done")"
    }

    public var key: ListRowKey? {
        guard let widgetID, let nodeID, let itemID else { return nil }
        return ListRowKey(widgetID: widgetID, nodeID: nodeID, itemID: itemID)
    }

    /// The states of a list as a table by row. Entries that name no row
    /// are dropped.
    public static func table(_ states: [ListItemState]?) -> [ListRowKey: ListItemState] {
        var out: [ListRowKey: ListItemState] = [:]
        for state in states ?? [] where !state.isEmpty {
            if let key = state.key { out[key] = state }
        }
        return out
    }

    /// The rows to show: the ones not hidden, with the flags to show.
    public static func visible(_ items: [ListItem], states: [String: ListItemState]) -> [ListItem] {
        items.compactMap { item in
            guard let state = states[item.id] else { return item }
            if state.hidden { return nil }
            var shown = item
            if let unread = state.flags["unread"] { shown.unread = unread }
            if let flagged = state.flags["flagged"] { shown.flagged = flagged }
            return shown
        }
    }
}

/// Writes into a tile what the gateway wrote into its own copy when a local
/// action ran (`item.state` with `commit`).
public enum ListTree {
    /// `root` with the row `itemID` of the list `nodeID` taken out
    /// (`hidden`) or its flags written. Returns `root` unchanged when there
    /// is no such list or row.
    public static func committing(
        _ state: ListItemState, nodeID: String, itemID: String, in root: JSONValue
    ) -> JSONValue {
        guard case .object(var object) = root else { return root }
        if object["type"]?.stringValue == ListSpec.nodeType, object["id"]?.stringValue == nodeID {
            guard case .array(var items)? = object["items"],
                  let index = items.firstIndex(where: { $0.objectValue?["id"]?.stringValue == itemID })
            else { return root }
            if state.hidden {
                items.remove(at: index)
            } else if case .object(var row) = items[index] {
                // A false flag is left out, as the agent writes it.
                for (flag, on) in state.flags { row[flag] = on ? .bool(true) : nil }
                items[index] = .object(row)
            }
            object["items"] = .array(items)
            return .object(object)
        }
        guard case .array(var kids)? = object["children"] else { return root }
        for index in kids.indices {
            let next = committing(state, nodeID: nodeID, itemID: itemID, in: kids[index])
            if next != kids[index] {
                kids[index] = next
                object["children"] = .array(kids)
                return .object(object)
            }
        }
        return root
    }
}

// MARK: Frames

/// The user ran an action on a row of a list on a home tile.
public struct SurfaceItemActionOut: Encodable, Equatable, Sendable {
    public let type = "surface_item_action"
    public var scope = "home"
    public var widgetID: String
    public var nodeID: String
    public var itemID: String
    public var action: String
    /// A UUID made for this one gesture. Sending the frame again with the
    /// same id (after a reconnect) never runs the action twice.
    public var opID: String
    /// The place of the choice the user picked among the action's
    /// `options`; left out for an action that has none.
    public var option: Int?
    /// The line the user typed, for an action that asks for one.
    public var text: String?
    /// The values of the action's form (ActionForm.swift), for an action
    /// that asks for one.
    public var form: [String: String]?

    enum CodingKeys: String, CodingKey {
        case type, scope, action, option, text, form
        case widgetID = "widget_id"
        case nodeID = "node_id"
        case itemID = "item_id"
        case opID = "op_id"
    }

    public init(
        key: ListRowKey, action: String, opID: String, option: Int? = nil, text: String? = nil,
        form: [String: String]? = nil
    ) {
        self.text = text
        self.form = form
        widgetID = key.widgetID
        nodeID = key.nodeID
        itemID = key.itemID
        self.action = action
        self.opID = opID
        self.option = option
    }
}

/// Take an action back, while it has not started.
public struct SurfaceItemUndoOut: Encodable, Equatable, Sendable {
    public let type = "surface_item_undo"
    public var opID: String

    enum CodingKeys: String, CodingKey {
        case type
        case opID = "op_id"
    }

    public init(opID: String) { self.opID = opID }
}

/// The gateway's answer to an action or an undo.
public struct SurfaceItemResultIn: Decodable, Equatable, Sendable {
    public var opID: String
    public var ok: Bool
    /// `queued`, `duplicate` or `cancelled`.
    public var state: String?
    /// With `duplicate`: where that entry stands (`queued`, `claimed`,
    /// `done`, `failed`, `cancelled`).
    public var entryState: String?
    /// With `queued`: how long the action can still be undone.
    public var undoMS: Int?
    /// Why it was refused.
    public var code: String?

    enum CodingKeys: String, CodingKey {
        case opID = "op_id"
        case ok, state, code
        case entryState = "entry_state"
        case undoMS = "undo_ms"
    }

    public init(
        opID: String, ok: Bool, state: String? = nil, entryState: String? = nil, undoMS: Int? = nil,
        code: String? = nil
    ) {
        self.opID = opID
        self.ok = ok
        self.state = state
        self.entryState = entryState
        self.undoMS = undoMS
        self.code = code
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        opID = (try? c.decodeIfPresent(String.self, forKey: .opID)) ?? ""
        ok = (try? c.decodeIfPresent(Bool.self, forKey: .ok)) ?? false
        state = try? c.decodeIfPresent(String.self, forKey: .state)
        entryState = try? c.decodeIfPresent(String.self, forKey: .entryState)
        undoMS = try? c.decodeIfPresent(Int.self, forKey: .undoMS)
        code = try? c.decodeIfPresent(String.self, forKey: .code)
    }

    /// A short sentence for a refusal, for the row it was about.
    public static func reason(code: String?) -> String {
        switch code {
        case "busy": return "That row is still finishing its last change. Try again in a moment"
        case "rate_limited": return "Too many at once. Try again in a moment"
        case "draining": return "The gateway is restarting. Try again in a moment"
        case "unknown_item": return "That row is no longer there"
        case "unknown_action", "not_offered", "bad_option": return "That row no longer offers this"
        case "bad_input": return "That text cannot be sent: it is empty or too long"
        case "too_late": return "Too late to undo"
        case "unknown_op": return "Nothing to undo"
        case "forbidden": return "Not available on this connection"
        case "needs_approval": return "Its chain needs your approval again"
        case "not_allowed": return "The gateway does not allow that"
        case "unavailable": return "Not available right now"
        default: return "It did not go through"
        }
    }
}

// MARK: What this device has sent

/// The actions this device has sent and not yet seen settled: what to show
/// before the gateway has spoken, what to send again after a reconnect,
/// what can still be undone, and what was refused.
public struct ListOutbox: Equatable, Sendable {
    /// One gesture.
    public struct Sent: Equatable, Sendable, Identifiable {
        public var id: String { opID }
        public var opID: String
        public var key: ListRowKey
        /// The action as the row offered it (a `set` already resolved).
        public var action: ListAction
        public var itemTitle: String
        /// The choice picked among the action's options, if it has any.
        public var option: Int?
        /// The line typed for it: an action's input, or a compose line.
        public var text: String?
        /// The values of the action's form, if it asked for one.
        public var form: [String: String]?
        /// For a button under a board's compose field: the alignment
        /// chosen. Nil for everything else.
        public var boardAlign: FlapAlign?
        /// The gateway has answered.
        public var answered = false
        /// The gateway has said how the row stands since this was sent, so
        /// its word is shown and not this entry's guess.
        public var confirmed = false
        /// Until when it can be undone. Nil before the answer, for an
        /// action without an undo window, and once undo was asked for.
        public var undoUntil: Date?

        /// How the row looks while only this device knows.
        var isCompose: Bool { key.itemID == ListInput.composeItemID }

        var frame: ListFrame {
            if let boardAlign {
                return .board(SurfaceBoardActionOut(
                    widgetID: key.widgetID, nodeID: key.nodeID, action: action.id, text: text, align: boardAlign,
                    form: form, opID: opID))
            }
            if isCompose {
                return .compose(SurfaceComposeOut(
                    widgetID: key.widgetID, nodeID: key.nodeID, text: text ?? "", opID: opID))
            }
            return .action(SurfaceItemActionOut(
                key: key, action: action.id, opID: opID, option: option, text: text, form: form))
        }

        var guess: ListItemState {
            switch action.effect {
            case .remove: return ListItemState(hidden: true)
            case .set: return ListItemState(flags: action.set)
            case .keep: return ListItemState(pending: action.id)
            }
        }
    }

    /// A refusal to tell the user about, on the list it happened in.
    public struct Notice: Equatable, Sendable {
        public var key: ListRowKey
        public var text: String
        public var at: Date
    }

    /// A refusal the owner can cure (a chain that needs approving again):
    /// it stays on its row, with the action to try again, where a row the
    /// gateway failed later says the same.
    public struct Refusal: Equatable, Sendable {
        public var action: String
        public var reason: String
    }

    /// What the owner is told when a row's chain is not approved, whether
    /// the gateway refused the swipe or stopped the action later.
    public static let needsApprovalReason = SurfaceItemResultIn.reason(code: "needs_approval")

    /// What to ask the assistant so that the owner gets to approve the
    /// chain again: only a put of the tile in the owner's own conversation
    /// raises that prompt, a swipe never does.
    public static func approvalRequest(tileTitle: String, tileID: String, action: String) -> String {
        let name = tileTitle.isEmpty ? tileID : "\(tileTitle) (\(tileID))"
        return "The \"\(action)\" action on my home tile \(name) was refused: its chain needs my approval again. "
            + "Put the tile again so I am asked to approve it."
    }

    /// The owner asked the assistant for the approval: the row stops
    /// saying it was refused, and the put that follows brings it up to date.
    public mutating func approvalAsked(for key: ListRowKey) {
        refused[key] = nil
    }

    /// The refusal codes that stay on the row and are not just said once.
    public static let lastingCodes: Set<String> = ["needs_approval"]

    public private(set) var sent: [Sent] = []
    public private(set) var notice: Notice?
    public private(set) var refused: [ListRowKey: Refusal] = [:]

    public init() {}

    /// Only what is about the widgets `keep` takes: what one tile shows of
    /// it, to compare. The outbox itself stays whole.
    public func only(_ keep: (_ widgetID: String) -> Bool) -> ListOutbox {
        var out = self
        out.sent.removeAll { !keep($0.key.widgetID) }
        if let notice, !keep(notice.key.widgetID) { out.notice = nil }
        out.refused = refused.filter { keep($0.key.widgetID) }
        return out
    }

    /// Records a new gesture and returns its frame.
    public mutating func begin(
        opID: String, key: ListRowKey, action: ListAction, itemTitle: String, option: Int? = nil,
        text: String? = nil, form: [String: String]? = nil
    ) -> SurfaceItemActionOut {
        if notice?.key == key { notice = nil }
        refused[key] = nil // the new action is the retry
        sent.append(Sent(
            opID: opID, key: key, action: action, itemTitle: itemTitle, option: option, text: text, form: form))
        return SurfaceItemActionOut(key: key, action: action.id, opID: opID, option: option, text: text, form: form)
    }

    /// Records a press of a button under a board's compose field and
    /// returns its frame. It is kept like a compose line: the field shows
    /// it on its way and says why if it fails.
    public mutating func board(
        opID: String, widgetID: String, nodeID: String, action: String, label: String, text: String?,
        align: FlapAlign, form: [String: String]? = nil
    ) -> SurfaceBoardActionOut {
        let key = ListRowKey(widgetID: widgetID, nodeID: nodeID, itemID: ListInput.composeItemID)
        if notice?.key == key { notice = nil }
        refused[key] = nil
        sent.append(Sent(
            opID: opID, key: key, action: ListAction(id: action, label: label, effect: .keep), itemTitle: text ?? "",
            text: text, form: form, boardAlign: align))
        return SurfaceBoardActionOut(
            widgetID: widgetID, nodeID: nodeID, action: action, text: text, align: align, form: form, opID: opID)
    }

    /// The button under a board's compose field that is on its way: its
    /// action id.
    public func boardSending(widgetID: String, nodeID: String) -> String? {
        sent.last {
            $0.boardAlign != nil && !$0.confirmed && $0.key.widgetID == widgetID && $0.key.nodeID == nodeID
        }?.action.id
    }

    /// Records a line sent from a list's compose line and returns its
    /// frame. The line is kept until the gateway has spoken of it: the
    /// field shows it on its way, and has it back if it fails.
    public mutating func compose(opID: String, widgetID: String, nodeID: String, text: String) -> SurfaceComposeOut {
        let key = ListRowKey(widgetID: widgetID, nodeID: nodeID, itemID: ListInput.composeItemID)
        if notice?.key == key { notice = nil }
        refused[key] = nil
        sent.append(Sent(opID: opID, key: key, action: ListInput.composeListAction, itemTitle: text, text: text))
        return SurfaceComposeOut(widgetID: widgetID, nodeID: nodeID, text: text, opID: opID)
    }

    /// The compose line of a list that is on its way: its text.
    public func composing(widgetID: String, nodeID: String) -> String? {
        sent.last {
            $0.isCompose && !$0.confirmed && $0.key.widgetID == widgetID && $0.key.nodeID == nodeID
        }?.text
    }

    /// Says something about a row without sending anything (offline).
    public mutating func note(_ text: String, key: ListRowKey, now: Date) {
        notice = Notice(key: key, text: text, at: now)
    }

    /// Applies the gateway's answer to an action or an undo.
    public mutating func apply(_ result: SurfaceItemResultIn, now: Date) {
        guard let index = sent.firstIndex(where: { $0.opID == result.opID }) else { return }
        let key = sent[index].key
        guard result.ok else {
            if result.code == "too_late" || result.code == "unknown_op" {
                // An undo that came too late: the action stands.
                sent[index].undoUntil = nil
                sent[index].answered = true
            } else {
                // Refused: the row goes back to how the gateway has it.
                let action = sent[index].action.id
                let lasting = Self.lastingCodes.contains(result.code ?? "") || sent[index].isCompose
                sent.remove(at: index)
                // A refused compose line stays said under its field, where
                // the text was put back, until the next one is sent.
                if lasting {
                    refused[key] = Refusal(action: action, reason: SurfaceItemResultIn.reason(code: result.code))
                    if notice?.key == key { notice = nil }
                    return
                }
            }
            notice = Notice(key: key, text: SurfaceItemResultIn.reason(code: result.code), at: now)
            return
        }
        switch result.state {
        case "queued":
            sent[index].answered = true
            if let ms = result.undoMS, ms > 0 {
                sent[index].undoUntil = now.addingTimeInterval(Double(ms) / 1000)
            }
        case "duplicate":
            // Sent again after a reconnect. The gateway had it: from here
            // its state of the row is the one shown.
            sent[index].answered = true
            if ["failed", "cancelled", "done"].contains(result.entryState ?? "") {
                sent.remove(at: index)
            }
        default:
            // cancelled: the undo worked.
            sent.remove(at: index)
        }
    }

    /// The gateway said how this row stands (an `item.state` op).
    public mutating func gatewaySpoke(of key: ListRowKey) {
        refused[key] = nil // its word about the row is newer
        for index in sent.indices where sent[index].key == key { sent[index].confirmed = true }
        prune()
    }

    /// The gateway sent a tile again with its rows' states, or (nil) the
    /// whole home screen.
    public mutating func gatewaySent(widgetID: String?) {
        // A tile put again is how a chain gets approved again.
        refused = refused.filter { widgetID != nil && $0.key.widgetID != widgetID }
        for index in sent.indices where widgetID == nil || sent[index].key.widgetID == widgetID {
            // An action it has not answered is not in what it sent.
            if sent[index].answered { sent[index].confirmed = true }
        }
        prune()
    }

    /// Undo was asked for: the bar goes, the answer decides the rest.
    public mutating func undoRequested(opID: String) {
        guard let index = sent.firstIndex(where: { $0.opID == opID }) else { return }
        sent[index].undoUntil = nil
        prune()
    }

    /// Drops what has nothing left to say: the undo windows that ran out.
    public mutating func expire(now: Date) {
        for index in sent.indices {
            if let until = sent[index].undoUntil, until <= now { sent[index].undoUntil = nil }
        }
        if let notice, now.timeIntervalSince(notice.at) >= Self.noticeSeconds { self.notice = nil }
        prune()
    }

    /// How long a refusal stays on show.
    public static let noticeSeconds: Double = 4

    private mutating func prune() {
        sent.removeAll { $0.answered && $0.confirmed && $0.undoUntil == nil }
    }

    /// The frames to send again after a reconnect: every action the
    /// gateway has not answered, oldest first, under its first id.
    public func unanswered() -> [ListFrame] {
        sent.filter { !$0.answered }.map(\.frame)
    }

    /// The action that can be undone now in one list: the latest.
    public func undoable(widgetID: String, nodeID: String, now: Date) -> Sent? {
        sent.last {
            $0.key.widgetID == widgetID && $0.key.nodeID == nodeID && ($0.undoUntil.map { $0 > now } ?? false)
        }
    }

    /// The same over every list of one widget: a sheet shows one strip.
    public func undoable(widgetID: String, now: Date) -> Sent? {
        sent.last { $0.key.widgetID == widgetID && ($0.undoUntil.map { $0 > now } ?? false) }
    }

    /// The next moment `expire` has something to do, if any.
    public func nextExpiry() -> Date? {
        var dates = sent.compactMap(\.undoUntil)
        if let notice { dates.append(notice.at.addingTimeInterval(Self.noticeSeconds)) }
        return dates.min()
    }

    /// How the rows of one list are to be shown: the gateway's states, with
    /// this device's guesses on top for what the gateway has not spoken of.
    public func states(
        widgetID: String, nodeID: String, gateway: [ListRowKey: ListItemState]
    ) -> [String: ListItemState] {
        var out: [String: ListItemState] = [:]
        for (key, state) in gateway where key.widgetID == widgetID && key.nodeID == nodeID {
            out[key.itemID] = state
        }
        for entry in sent where !entry.confirmed && entry.key.widgetID == widgetID && entry.key.nodeID == nodeID {
            var state = out[entry.key.itemID] ?? ListItemState()
            let guess = entry.guess
            if guess.hidden { state.hidden = true }
            state.flags.merge(guess.flags) { _, new in new }
            if let pending = guess.pending { state.pending = pending }
            // A new action on a row is the retry of the one that failed.
            state.failed = nil
            state.reason = nil
            out[entry.key.itemID] = state
        }
        for (key, refusal) in refused where key.widgetID == widgetID && key.nodeID == nodeID {
            var state = out[key.itemID] ?? ListItemState()
            // Not over an action on its way, nor a row that is gone.
            guard state.pending == nil, !state.hidden else { continue }
            state.failed = refusal.action
            state.reason = refusal.reason
            state.done = nil
            state.note = nil
            out[key.itemID] = state
        }
        return out
    }
}
