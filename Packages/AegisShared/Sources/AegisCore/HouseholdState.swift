import Foundation

/// What the app should do after a household frame: ask for the list
/// again, fetch items again, and say something in a short notice.
public struct HouseholdEffects: Equatable, Sendable {
    public var refreshList = false
    public var fetch: [String] = []
    public var notice: String?

    public init(refreshList: Bool = false, fetch: [String] = [], notice: String? = nil) {
        self.refreshList = refreshList
        self.fetch = fetch
        self.notice = notice
    }

    public static let nothing = HouseholdEffects()
}

/// The household space as this device holds it (frames in Household.swift).
///
/// `items` is nil until the gateway sends a list: a gateway without the
/// household space, or a person who may not share, never does, and then
/// nothing is shown. As with saved views, every (re)connect leaves the
/// list unconfirmed: the gateway sends it right after the hello, before
/// the home snapshot or session info that answers the hello. When that
/// answer has come and the list has not, within `listGrace`, the
/// feature is hidden.
///
/// `shared_changed` carries no content: a created or updated item makes
/// the list be asked for again (and the open item fetched again); a
/// deleted one is dropped here at once. Answers are matched by request
/// id, and only the newest list request's answer is taken, so an answer
/// that was overtaken cannot bring back an item deleted since.
public struct HouseholdState: Equatable, Sendable {
    public enum Request: Equatable, Sendable {
        case list
        case get(String)
        case delete(String)
    }

    /// After the hello's answer, how long the list may take.
    public static let listGrace: TimeInterval = 3
    /// How long a request waits for its answer.
    public static let answerWindow: TimeInterval = 15

    /// Every item the gateway listed, in its order, or nil.
    public private(set) var items: [SharedItem]?
    /// The item open for reading: the list's copy until the gateway
    /// answers with the whole item.
    public private(set) var open: SharedItem?
    /// Whether `open` is the whole item (`shared_item`), not a list's copy
    /// (a note's body cut to 240 characters). A list answer never replaces
    /// a whole item.
    public private(set) var openWhole = false
    /// Requests in flight, by request id.
    public private(set) var pending: [String: Request] = [:]
    /// The newest list request; older answers are dropped.
    public private(set) var latestList: String?
    /// The newest fetch of the open item.
    public private(set) var latestGet: String?
    public private(set) var awaitingList = false
    public private(set) var helloAnsweredAt: Date?

    public init(items: [SharedItem]? = nil) {
        self.items = items
    }

    /// Whether the gateway offers the household space to this person.
    public var supported: Bool { items != nil }

    /// Items being deleted (the delete is sent and not answered).
    public var deleting: Set<String> {
        Set(pending.values.compactMap { request -> String? in
            if case .delete(let id) = request { return id }
            return nil
        })
    }

    // MARK: Connection

    public mutating func reset() { self = HouseholdState() }

    /// The connection is up and the hello is going out.
    public mutating func connected() {
        awaitingList = true
        helloAnsweredAt = nil
    }

    /// The hello's answer arrived. True when this starts the wait for the
    /// list: then call `listOverdue` after `listGrace`.
    public mutating func helloAnswered(now: Date) -> Bool {
        guard awaitingList, helloAnsweredAt == nil else { return false }
        helloAnsweredAt = now
        return true
    }

    /// No list came with the hello: this gateway has no household space for
    /// this person.
    public mutating func listOverdue() {
        guard awaitingList, helloAnsweredAt != nil else { return }
        hide()
    }

    /// The connection dropped: no answer will come for what is in flight.
    public mutating func connectionLost() {
        pending = [:]
        latestList = nil
        latestGet = nil
        awaitingList = false
        helloAnsweredAt = nil
    }

    private mutating func hide() {
        items = nil
        open = nil
        pending = [:]
        latestList = nil
        latestGet = nil
        awaitingList = false
        helloAnsweredAt = nil
    }

    // MARK: Requests

    /// A request goes out with `requestID`.
    public mutating func begin(_ request: Request, requestID: String) {
        pending[requestID] = request
        switch request {
        case .list: latestList = requestID
        case .get: latestGet = requestID
        case .delete: break
        }
    }

    /// No answer in time. Returns a notice when someone is waiting on it
    /// (a delete, or the open item being fetched).
    @discardableResult
    public mutating func expire(requestID: String) -> String? {
        guard let request = pending.removeValue(forKey: requestID) else { return nil }
        if latestList == requestID { latestList = nil }
        let wasLatestGet = latestGet == requestID
        if wasLatestGet { latestGet = nil }
        switch request {
        case .list:
            return nil
        case .get(let id):
            guard wasLatestGet, open?.id == id, !openWhole else { return nil }
            return "No answer from the household space; \(Self.quoted(itemTitle(of: id))) may be incomplete."
        case .delete(let id):
            return "No answer from the household space; \(Self.quoted(itemTitle(of: id))) may not have been deleted."
        }
    }

    /// Opens an item for reading: shown at once from the list, and to be
    /// fetched whole. False for an item that is not listed.
    @discardableResult
    public mutating func openItem(_ id: String) -> Bool {
        guard let item = items?.first(where: { $0.id == id }) else { return false }
        open = item
        openWhole = false
        return true
    }

    public mutating func closeItem() {
        open = nil
        openWhole = false
        latestGet = nil
    }

    /// Whether a delete may be offered for this item.
    public func canDelete(_ id: String) -> Bool {
        guard let item = items?.first(where: { $0.id == id }) ?? (open?.id == id ? open : nil) else { return false }
        return item.canChange && !deleting.contains(id)
    }

    // MARK: Frames

    /// `shared_items`: the hello's list, or the answer to the newest list
    /// request. An overtaken answer is dropped. True when it was taken.
    @discardableResult
    public mutating func received(_ frame: SharedItemsIn) -> Bool {
        if !frame.requestID.isEmpty {
            // Only an answer to a list request of ours that is still
            // waiting, and the newest one.
            guard pending.removeValue(forKey: frame.requestID) == .list,
                  latestList == frame.requestID else { return false }
            latestList = nil
        } else if latestList != nil {
            // The hello's list, overtaken by a request of ours.
            return false
        }
        items = frame.items
        awaitingList = false
        helloAnsweredAt = nil
        if let current = open, !openWhole, let listed = frame.items.first(where: { $0.id == current.id }) {
            open = listed
        }
        return true
    }

    /// `shared_item`: the open item, whole. Any other answer is dropped.
    @discardableResult
    public mutating func received(_ frame: SharedItemIn) -> Bool {
        let ours = pending.removeValue(forKey: frame.requestID) != nil
        guard ours, frame.requestID == latestGet else { return false }
        latestGet = nil
        guard let item = frame.item, item.id == open?.id else { return false }
        open = item
        openWhole = true
        return true
    }

    /// `shared_result` for one of this app's requests. Nil when the
    /// request id is not ours.
    public mutating func received(_ result: SharedResultIn) -> HouseholdEffects? {
        guard let request = pending.removeValue(forKey: result.requestID) else { return nil }
        switch request {
        case .list:
            if latestList == result.requestID { latestList = nil }
            // Sharing was turned off for this person.
            if !result.ok, result.code == "not_allowed" { hide() }
            return HouseholdEffects.nothing
        case .get(let id):
            if latestGet == result.requestID { latestGet = nil }
            guard !result.ok else { return HouseholdEffects.nothing }
            if result.code == "not_found" {
                // Deleted, or taken off this person's audience.
                let title = drop(id)
                return HouseholdEffects(notice: "\(Self.quoted(title)) is no longer shared with you.")
            }
            return HouseholdEffects(notice: "The household space did not answer; try again later.")
        case .delete(let id):
            if result.ok {
                drop(id)
                return HouseholdEffects.nothing
            }
            let name = Self.quoted(itemTitle(of: id))
            switch result.code {
            case "not_found":
                drop(id)
                return HouseholdEffects(notice: "\(name) was already gone.")
            case "not_allowed":
                return HouseholdEffects(notice: "Only the author of \(name) or the owner can delete it.")
            default:
                return HouseholdEffects(notice: "\(name) was not deleted: the household space is unavailable right now.")
            }
        }
    }

    /// `shared_changed`.
    public mutating func changed(_ change: SharedChangedIn) -> HouseholdEffects {
        guard supported, !change.itemID.isEmpty else { return HouseholdEffects.nothing }
        if change.isDeleted {
            let wasOpen = open?.id == change.itemID
            let title = drop(change.itemID)
            return HouseholdEffects(notice: wasOpen ? "\(Self.quoted(title)) was deleted." : nil)
        }
        let fetch = open?.id == change.itemID ? [change.itemID] : []
        return HouseholdEffects(refreshList: true, fetch: fetch)
    }

    // MARK: Without a gateway (the demo)

    /// Shows `item` whole if it is the open one.
    public mutating func setOpen(_ item: SharedItem) {
        guard open?.id == item.id else { return }
        open = item
        openWhole = true
    }

    /// Takes an item away, as a confirmed delete does.
    public mutating func remove(_ id: String) {
        drop(id)
    }

    // MARK: Helpers

    private func itemTitle(of id: String) -> String {
        let item = items?.first(where: { $0.id == id }) ?? (open?.id == id ? open : nil)
        return item.map(Self.displayTitle) ?? ""
    }

    /// Takes an item away from the list and closes it if it was open.
    /// Returns its title.
    @discardableResult
    private mutating func drop(_ id: String) -> String {
        let title = itemTitle(of: id)
        items?.removeAll { $0.id == id }
        if open?.id == id { closeItem() }
        return title
    }

    /// What an item is called on screen: its title, or the start of its
    /// text, or what it is.
    public static func displayTitle(_ item: SharedItem) -> String {
        let title = HouseholdText.line(item.title, limit: 80)
        if !title.isEmpty { return title }
        let body = HouseholdText.preview(item.body, limit: 40)
        if !body.isEmpty { return body }
        return item.isList ? "Untitled list" : "Untitled note"
    }

    static func quoted(_ title: String) -> String {
        title.isEmpty ? "That item" : "\u{201C}\(title)\u{201D}"
    }

    /// The line under an item's title: who wrote it, when it last changed,
    /// and a list's entry count.
    public static func byline(_ item: SharedItem, now: Date) -> String {
        var parts: [String] = []
        let author = HouseholdText.line(item.authorName, limit: 40)
        parts.append(author.isEmpty ? "From someone in the household" : "From \(author)")
        if let age = HomeBoard.age(updatedAt: item.updatedAt, now: now) {
            parts.append(age == "now" ? "updated just now" : "updated \(age) ago")
        }
        if item.isList {
            let count = item.entriesShown
            parts.append(count == 1 ? "1 entry" : "\(count) entries")
        }
        return parts.joined(separator: " \u{00B7} ")
    }

    /// A fresh request id.
    public static func newRequestID() -> String {
        "sh_\(UUID().uuidString.lowercased())"
    }
}
