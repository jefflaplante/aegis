import Foundation

/// What an `error_response` to one of this app's opens does. Only
/// `view_not_found` takes the view off the menu, and only
/// `views_not_allowed` hides the feature; every failure gets a notice.
public struct SavedViewFailure: Equatable, Sendable {
    public var name: String
    public var code: String
    public var removesEntry: Bool
    public var hidesFeature: Bool
    public var notice: String

    public init(name: String, code: String, message: String) {
        self.name = name
        self.code = code
        removesEntry = code == "view_not_found"
        hidesFeature = code == "views_not_allowed"
        let quoted = "\u{201C}\(name)\u{201D}"
        switch code {
        case "view_not_found":
            notice = "\(quoted) is no longer a saved canvas view, so it was not opened."
        case "view_not_shown":
            notice = "\(quoted) is saved but the gateway could not put it on the canvas."
        case "no_session":
            notice = "The gateway had no session to open \(quoted) in."
        case "forbidden":
            notice = "This device may not use this thread's session, so \(quoted) was not opened."
        case "views_not_allowed":
            notice = "This connection may not open saved views."
        case "invalid_request":
            notice = "The gateway refused the request to open \(quoted)."
        default:
            let detail = message.trimmingCharacters(in: .whitespacesAndNewlines)
            notice = detail.isEmpty ? "\(quoted) was not opened." : "\(quoted) was not opened: \(detail)"
        }
    }
}

/// The saved views this app knows, and the opens it has sent and has no
/// answer for yet.
///
/// The list is nil until a `surface_views` arrives; a gateway without saved
/// views never sends one, and then nothing is shown. After each (re)connect
/// the list is unconfirmed: the gateway sends it, possibly empty, to an
/// allowed client right behind the home snapshot that answers the hello.
/// When the hello's answer has come (the first home snapshot or session
/// info after connecting) and the list has not, within `listGrace`, the
/// feature is hidden.
///
/// Opens are matched to answers by request id only: any number may be in
/// flight, and an answer whose id is not ours is someone else's.
public struct SavedViewList: Equatable, Sendable {
    /// An open sent and not answered yet.
    public struct Pending: Equatable, Sendable {
        public var name: String
        public var sessionKey: String
    }

    /// Every view the gateway listed, or nil.
    public private(set) var all: [SavedView]?
    /// Opens in flight, by request id.
    public private(set) var pending: [String: Pending] = [:]
    /// Opens waiting for their thread's new session, by thread id (the
    /// latest open per thread).
    public private(set) var waiting: [String: String] = [:]
    /// Connected and no list yet on this connection.
    public private(set) var awaitingList = false
    /// When the hello's answer was seen without the list.
    public private(set) var helloAnsweredAt: Date?

    public init(all: [SavedView]? = nil) {
        self.all = all
    }

    /// Whether the gateway lists views at all (an empty list included).
    public var supported: Bool { all != nil }

    /// The views that can be opened here, in the gateway's order.
    public var canvas: [SavedView] { (all ?? []).filter(\.isCanvas) }

    /// The canvas view with this 1-based number, or nil.
    public func canvas(number: Int) -> SavedView? {
        let list = canvas
        guard number >= 1, number <= list.count else { return nil }
        return list[number - 1]
    }

    /// What the menu says when there is no canvas view to open; nil when
    /// there is one.
    public func emptyText(assistant: String) -> String? {
        guard canvas.isEmpty else { return nil }
        if (all ?? []).isEmpty {
            return "No saved views yet. Ask \(assistant) to save a canvas as a view."
        }
        return "The saved views are home tiles or pages, which \(assistant) puts on the home screen. Ask \(assistant) to save a canvas as a view to open one here."
    }

    // MARK: The list

    /// A `surface_views` frame: the whole list, replacing what was held.
    public mutating func replace(with views: [SavedView]) {
        all = views
        awaitingList = false
        helloAnsweredAt = nil
    }

    /// Another gateway or identity: its views are not ours.
    public mutating func reset() {
        self = SavedViewList()
    }

    /// The connection is up and the hello is going out. The list held so
    /// far stays on screen until the gateway confirms or withdraws it.
    public mutating func connected() {
        awaitingList = true
        helloAnsweredAt = nil
    }

    /// The hello's answer arrived (a home snapshot or session info). True
    /// when this starts the wait for the list: then call `listOverdue`
    /// after `SavedViews.listGrace`.
    public mutating func helloAnswered(now: Date) -> Bool {
        guard awaitingList, helloAnsweredAt == nil else { return false }
        helloAnsweredAt = now
        return true
    }

    /// The grace after the hello's answer is over. With no list on this
    /// connection the gateway has no saved views for this client: hidden.
    public mutating func listOverdue() {
        guard awaitingList, helloAnsweredAt != nil else { return }
        awaitingList = false
        helloAnsweredAt = nil
        all = nil
    }

    // MARK: Opening

    /// The connection dropped: no answer will come for an open in flight
    /// and no session for one that waits. Returns the views that were
    /// waiting for a session, which the user should hear about.
    public mutating func connectionLost() -> [String] {
        pending = [:]
        let lost = waiting.values.sorted()
        waiting = [:]
        awaitingList = false
        helloAnsweredAt = nil
        return lost
    }

    /// Whether `name` is a canvas view this list holds.
    public func canOpen(_ name: String) -> Bool {
        canvas.contains { $0.name == name }
    }

    /// The user opened `name` and the frame goes out with `requestID`.
    /// False, and nothing is recorded, for a name that is not a canvas view
    /// here or an empty session key (never sent).
    @discardableResult
    public mutating func begin(_ name: String, sessionKey: String, requestID: String) -> Bool {
        guard canOpen(name), !sessionKey.isEmpty, !requestID.isEmpty else { return false }
        pending[requestID] = Pending(name: name, sessionKey: sessionKey)
        return true
    }

    /// The thread has no session: the open waits for it. Never Main, whose
    /// session is not made this way (`SavedViews.Target.mainNeedsMessage`).
    public mutating func wait(thread: String, for name: String) {
        guard canOpen(name), thread != Threads.mainID else { return }
        waiting[thread] = name
    }

    /// The thread's session was made: the view waiting for it, if any, to
    /// send now.
    public mutating func sessionCreated(thread: String) -> String? {
        waiting.removeValue(forKey: thread)
    }

    /// No session came in time: the view that was waiting, if it still is
    /// `name`.
    public mutating func sessionOverdue(thread: String, name: String) -> Bool {
        guard waiting[thread] == name else { return false }
        waiting.removeValue(forKey: thread)
        return true
    }

    /// `surface_view_shown`. True when it answers one of our opens.
    public mutating func shown(_ frame: SurfaceViewShownIn) -> Bool {
        pending.removeValue(forKey: frame.requestID) != nil
    }

    /// An `error_response`. Nil when its request id is not one of ours
    /// (the error goes the normal way, untouched). Otherwise the open is
    /// over and the failure says what to do.
    public mutating func failed(_ error: ErrorResponse) -> SavedViewFailure? {
        guard let id = error.requestID, let open = pending.removeValue(forKey: id) else { return nil }
        let failure = SavedViewFailure(name: open.name, code: error.code, message: error.message)
        if failure.removesEntry { all?.removeAll { $0.name == open.name } }
        if failure.hidesFeature {
            all = nil
            pending = [:]
            waiting = [:]
        }
        return failure
    }

    /// No answer in time: only the request id is forgotten.
    public mutating func expire(requestID: String) {
        pending.removeValue(forKey: requestID)
    }
}
