import Foundation

// The household space and Relay (Conduit's multi-user phase 3;
// docs/rich-client.md, "Household space and Relay", frames `shared.v1`).
// A client that declares `shared.v1`, on a connection whose person may
// share, is sent `shared_items` once after the hello, `shared_changed`
// when an item it can see changes and `relay_notice` when someone relays
// it a message. It may send `shared_list`, `shared_get`, `shared_delete`
// and `relay_mute`. Any other connection is sent none of these.
//
// Everything in an item or a notice was written by a person in the
// household: it is shown as plain text only (see `HouseholdText`).
// Decoding is lenient: an entry this build cannot read is skipped, never
// the frame.

extension Capability {
    /// This client shows the household space and relay notices.
    public static let sharedV1 = "shared.v1"
}

/// One shared note or list (or, inside a list, one entry) as this person
/// sees it. Names are resolved by the gateway, and hidden where the
/// household says so ("a household member").
public struct SharedItem: Equatable, Sendable, Identifiable {
    public var id: String
    /// "note", "list", or "list_item" for an entry.
    public var kind: String
    public var title: String
    /// A note's text. In a list frame it is cut to 240 characters and
    /// `truncated` is set.
    public var body: String
    public var truncated: Bool
    public var pinned: Bool
    /// An entry's tick.
    public var checked: Bool
    public var author: String
    public var authorName: String
    public var updatedBy: String?
    public var updatedByName: String?
    public var audienceNames: [String]
    public var createdAt: String?
    public var updatedAt: String?
    /// A list's number of entries (list frames).
    public var entryCount: Int?
    /// A list's entries (`shared_item` only).
    public var entries: [SharedItem]
    /// This person may edit or delete it.
    public var canChange: Bool

    public init(
        id: String, kind: String, title: String = "", body: String = "", truncated: Bool = false,
        pinned: Bool = false, checked: Bool = false, author: String = "", authorName: String = "",
        updatedBy: String? = nil, updatedByName: String? = nil, audienceNames: [String] = [],
        createdAt: String? = nil, updatedAt: String? = nil, entryCount: Int? = nil,
        entries: [SharedItem] = [], canChange: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.body = body
        self.truncated = truncated
        self.pinned = pinned
        self.checked = checked
        self.author = author
        self.authorName = authorName
        self.updatedBy = updatedBy
        self.updatedByName = updatedByName
        self.audienceNames = audienceNames
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.entryCount = entryCount
        self.entries = entries
        self.canChange = canChange
    }

    /// Nil without a string id and kind.
    public init?(json: JSONValue) {
        guard case .object(let f) = json,
              let id = f["id"]?.stringValue, !id.isEmpty,
              let kind = f["kind"]?.stringValue, !kind.isEmpty
        else { return nil }
        func text(_ key: String) -> String { f[key]?.stringValue ?? "" }
        func optional(_ key: String) -> String? {
            let value = text(key)
            return value.isEmpty ? nil : value
        }
        self.id = id
        self.kind = kind
        title = text("title")
        body = text("body")
        truncated = f["truncated"] == .bool(true)
        pinned = f["pinned"] == .bool(true)
        checked = f["checked"] == .bool(true)
        author = text("author")
        authorName = text("author_name")
        updatedBy = optional("updated_by")
        updatedByName = optional("updated_by_name")
        audienceNames = (f["audience_names"]?.arrayValue ?? []).compactMap(\.stringValue)
        createdAt = optional("created_at")
        updatedAt = optional("updated_at")
        entryCount = f["entry_count"]?.numberValue.flatMap { $0 >= 0 && $0 < 1_000_000 ? Int($0) : nil }
        entries = (f["entries"]?.arrayValue ?? []).compactMap(SharedItem.init(json:))
        canChange = f["can_change"] == .bool(true)
    }

    public var isList: Bool { kind == "list" }
    public var isNote: Bool { kind == "note" }

    /// A list's entry count: what the gateway said, or the entries held.
    public var entriesShown: Int { entryCount ?? entries.count }
}

// MARK: Gateway -> client

/// `shared_items`: the items this person can see. An empty `requestID` is
/// the list sent after the hello.
public struct SharedItemsIn: Decodable, Equatable, Sendable {
    public var requestID: String
    public var items: [SharedItem]

    enum CodingKeys: String, CodingKey {
        case requestID = "request_id"
        case items
    }

    public init(requestID: String = "", items: [SharedItem]) {
        self.requestID = requestID
        self.items = items
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        requestID = (try? c.decodeIfPresent(String.self, forKey: .requestID)) ?? ""
        let raw = (try? c.decodeIfPresent(JSONValue.self, forKey: .items))?.arrayValue ?? []
        var seen = Set<String>()
        items = raw.compactMap(SharedItem.init(json:)).filter { seen.insert($0.id).inserted }
    }
}

/// `shared_item`: one item, with a list's entries. Nil `item` when it
/// could not be read.
public struct SharedItemIn: Decodable, Equatable, Sendable {
    public var requestID: String
    public var item: SharedItem?

    enum CodingKeys: String, CodingKey {
        case requestID = "request_id"
        case item
    }

    public init(requestID: String, item: SharedItem?) {
        self.requestID = requestID
        self.item = item
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        requestID = (try? c.decodeIfPresent(String.self, forKey: .requestID)) ?? ""
        let raw: JSONValue? = try? c.decodeIfPresent(JSONValue.self, forKey: .item)
        item = raw.flatMap(SharedItem.init(json:))
    }
}

/// `shared_result`: how a request ended. `code` is set when `ok` is
/// false: not_found, not_allowed, invalid_request or unavailable.
public struct SharedResultIn: Decodable, Equatable, Sendable {
    public var requestID: String
    public var ok: Bool
    public var code: String?
    public var message: String?

    enum CodingKeys: String, CodingKey {
        case requestID = "request_id"
        case ok, code, message
    }

    public init(requestID: String, ok: Bool, code: String? = nil, message: String? = nil) {
        self.requestID = requestID
        self.ok = ok
        self.code = code
        self.message = message
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        requestID = (try? c.decodeIfPresent(String.self, forKey: .requestID)) ?? ""
        ok = (try? c.decodeIfPresent(Bool.self, forKey: .ok)) == true
        code = try? c.decodeIfPresent(String.self, forKey: .code)
        message = try? c.decodeIfPresent(String.self, forKey: .message)
    }
}

/// `shared_changed`: an item this person can see (or could before) was
/// created, updated or deleted. It carries no content.
public struct SharedChangedIn: Decodable, Equatable, Sendable {
    public var itemID: String
    public var change: String

    enum CodingKeys: String, CodingKey {
        case itemID = "item_id"
        case change
    }

    public init(itemID: String, change: String) {
        self.itemID = itemID
        self.change = change
    }

    public var isDeleted: Bool { change == "deleted" }
}

/// `relay_notice`: a message someone in the household confirmed for this
/// person. `text` is exactly what the sender confirmed. `from` is the
/// sender's id ("member" when the household hides member names).
public struct RelayNoticeIn: Decodable, Equatable, Sendable {
    public var from: String
    public var fromName: String
    public var agent: String
    public var text: String
    public var at: String?

    enum CodingKeys: String, CodingKey {
        case from, agent, text, at
        case fromName = "from_name"
    }

    public init(from: String, fromName: String, agent: String, text: String, at: String? = nil) {
        self.from = from
        self.fromName = fromName
        self.agent = agent
        self.text = text
        self.at = at
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        from = (try? c.decodeIfPresent(String.self, forKey: .from)) ?? ""
        fromName = (try? c.decodeIfPresent(String.self, forKey: .fromName)) ?? ""
        agent = (try? c.decodeIfPresent(String.self, forKey: .agent)) ?? ""
        text = (try? c.decodeIfPresent(String.self, forKey: .text)) ?? ""
        at = try? c.decodeIfPresent(String.self, forKey: .at)
    }
}

/// `relay_mutes`: every sender this person has muted, from any device or
/// through the Relay tool. Sent after the hello's list and after every
/// change. A gateway from before it never sends it.
public struct RelayMutesIn: Decodable, Equatable, Sendable {
    public struct Muted: Equatable, Sendable, Identifiable {
        /// The handle `relay_mute` takes.
        public var sender: String
        public var name: String
        public var id: String { sender }

        public init(sender: String, name: String) {
            self.sender = sender
            self.name = name
        }
    }

    public var mutes: [Muted]

    enum CodingKeys: String, CodingKey { case mutes }

    public init(mutes: [Muted]) {
        self.mutes = mutes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let raw = (try? c.decodeIfPresent(JSONValue.self, forKey: .mutes))?.arrayValue ?? []
        var seen = Set<String>()
        mutes = raw.compactMap { entry -> Muted? in
            guard case .object(let f) = entry, let sender = f["sender"]?.stringValue,
                  !sender.isEmpty, seen.insert(sender).inserted else { return nil }
            return Muted(sender: sender, name: f["name"]?.stringValue ?? "")
        }
    }
}

/// The frames that belong to the household and to a member's read-only
/// tiles: gateway-wide, handled before a frame is routed to a thread, and
/// never shown in a conversation.
public enum HouseholdRouting {
    public static func owns(_ frame: Inbound) -> Bool {
        switch frame {
        case .sharedItems, .sharedItem, .sharedResult, .sharedChanged, .relayNotice, .relayMutes:
            return true
        case .error(let error):
            return error.code == "read_only"
        default:
            return false
        }
    }
}

// MARK: Client -> gateway

/// Asks for the items this person can see (`kind` nil: notes and lists).
public struct SharedListOut: Encodable, Sendable {
    public let type = "shared_list"
    public var requestID: String
    public var kind: String?

    enum CodingKeys: String, CodingKey {
        case type, kind
        case requestID = "request_id"
    }

    public init(requestID: String, kind: String? = nil) {
        self.requestID = requestID
        self.kind = kind
    }
}

/// Asks for one item with its entries.
public struct SharedGetOut: Encodable, Sendable {
    public let type = "shared_get"
    public var requestID: String
    public var itemID: String

    enum CodingKeys: String, CodingKey {
        case type
        case requestID = "request_id"
        case itemID = "item_id"
    }

    public init(requestID: String, itemID: String) {
        self.requestID = requestID
        self.itemID = itemID
    }
}

/// Deletes an item (its author's, or the owner's for any item the owner
/// can see).
public struct SharedDeleteOut: Encodable, Sendable {
    public let type = "shared_delete"
    public var requestID: String
    public var itemID: String

    enum CodingKeys: String, CodingKey {
        case type
        case requestID = "request_id"
        case itemID = "item_id"
    }

    public init(requestID: String, itemID: String) {
        self.requestID = requestID
        self.itemID = itemID
    }
}

/// Mutes (or unmutes) relays from a sender, by the id a notice carried.
public struct RelayMuteOut: Encodable, Equatable, Sendable {
    public let type = "relay_mute"
    public var requestID: String
    public var sender: String
    public var muted: Bool

    enum CodingKeys: String, CodingKey {
        case type, sender, muted
        case requestID = "request_id"
    }

    public init(requestID: String, sender: String, muted: Bool) {
        self.requestID = requestID
        self.sender = sender
        self.muted = muted
    }
}

/// Household text is untrusted display text: someone else wrote it. It is
/// drawn with `Text(verbatim:)`, so no Markdown, link or HTML is ever
/// interpreted; this also takes out control and invisible formatting
/// characters (bidi overrides, zero-width spaces), which the gateway
/// removes too, and bounds the length. The joiner and the tag characters
/// that build emoji are kept (variation selectors are marks, not format
/// characters, and are kept anyway).
public enum HouseholdText {
    /// Text for a block: line breaks kept, at most `limit` characters.
    public static func block(_ raw: String, limit: Int = 8_000) -> String {
        clean(raw, keepNewlines: true, limit: limit)
    }

    /// Text for one line (titles, names): line breaks become spaces.
    public static func line(_ raw: String, limit: Int = 200) -> String {
        clean(raw, keepNewlines: false, limit: limit)
    }

    /// A short preview of a body.
    public static func preview(_ raw: String, limit: Int = 140) -> String {
        line(raw, limit: limit)
    }

    /// Format characters emoji need: the zero-width joiner and the tag
    /// characters of subdivision flags.
    private static func keptFormat(_ scalar: Unicode.Scalar) -> Bool {
        scalar.value == 0x200D || (0xE0020...0xE007F).contains(scalar.value)
    }

    private static func clean(_ raw: String, keepNewlines: Bool, limit: Int) -> String {
        var out = String.UnicodeScalarView()
        for scalar in raw.unicodeScalars {
            if scalar == "\n" {
                out.append(keepNewlines ? "\n" : " ")
            } else if scalar == "\t" {
                out.append(" ")
            } else if keptFormat(scalar) {
                out.append(scalar)
            } else if scalar.properties.generalCategory == .control
                        || scalar.properties.generalCategory == .format
                        || scalar.properties.generalCategory == .lineSeparator
                        || scalar.properties.generalCategory == .paragraphSeparator {
                continue
            } else {
                out.append(scalar)
            }
        }
        var text = String(out).trimmingCharacters(in: .whitespacesAndNewlines)
        if !keepNewlines {
            while text.contains("  ") { text = text.replacingOccurrences(of: "  ", with: " ") }
        }
        guard text.count > limit else { return text }
        return String(text.prefix(max(0, limit - 1))).trimmingCharacters(in: .whitespaces) + "\u{2026}"
    }
}
