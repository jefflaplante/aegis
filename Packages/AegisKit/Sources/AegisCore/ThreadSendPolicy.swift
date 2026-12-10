import Foundation

/// Where a message to the assistant comes from, and what that lets it do.
public enum SendSource: Equatable, Sendable {
    /// Typed in the message box.
    case composer
    /// Said aloud on this device (push-to-talk, the wake phrase).
    case voice
    /// Asked on the watch and relayed by the iPhone.
    case watch

    /// Whether the images waiting in the message box go with it. Only
    /// what is typed takes them, and never a slash command.
    public func takesAttachments(isCommand: Bool) -> Bool {
        self == .composer && !isCommand
    }

    /// Whether sending touches this device's own conversation state: stops
    /// speech, clears the "reply waiting" cue. The watch's question is not
    /// the phone user's.
    public var touchesDeviceUI: Bool { self != .watch }

    /// Whether the reply is to be spoken on this device.
    public var spoken: Bool { self == .voice }
}

/// Where a message to a synced thread goes now.
public enum SendHold: Equatable, Sendable {
    /// Sent at once.
    case send
    /// Held until this connection's snapshot says the thread is still open.
    case hold

    /// While the gateway keeps the list and this connection's snapshot has
    /// not arrived, the thread may have been archived meanwhile on another
    /// device, and a message sent to it would be refused: it waits. A
    /// thread kept on this device only is sent as before.
    public static func decide(synced: Bool, snapshotThisConnection: Bool, localOnly: Bool) -> SendHold {
        guard synced, !localOnly, !snapshotThisConnection else { return .send }
        return .hold
    }
}

/// A message this device sent, kept until the gateway takes it (a turn
/// starts) so a refusal can put it back where the user can see it.
public struct SentRecord: Equatable, Sendable {
    public var requestID: String
    public var threadID: String
    public var sessionKey: String
    public var text: String
    public var title: String

    public init(requestID: String, threadID: String, sessionKey: String, text: String, title: String) {
        self.requestID = requestID
        self.threadID = threadID
        self.sessionKey = sessionKey
        self.text = text
        self.title = title
    }
}

/// The last few messages sent, by request id.
public struct SentLog: Equatable, Sendable {
    public static let capacity = 32
    public private(set) var records: [SentRecord] = []

    public init() {}

    public mutating func record(_ sent: SentRecord) {
        records.removeAll { $0.requestID == sent.requestID }
        records.append(sent)
        if records.count > Self.capacity { records.removeFirst(records.count - Self.capacity) }
    }

    /// The gateway took the message (its turn started or was answered).
    public mutating func accepted(_ requestID: String) {
        records.removeAll { $0.requestID == requestID }
    }

    /// The message an error refuses, taken out of the log: by its request
    /// id (addendum A2), else the last message sent to its session, else
    /// the last one sent to its thread.
    public mutating func take(refusedBy error: ErrorResponse) -> SentRecord? {
        var index: Int?
        if let id = error.requestID, !id.isEmpty { index = records.lastIndex { $0.requestID == id } }
        if index == nil, let key = error.sessionKey, !key.isEmpty { index = records.lastIndex { $0.sessionKey == key } }
        if index == nil, let thread = error.threadID, !thread.isEmpty { index = records.lastIndex { $0.threadID == thread } }
        guard let index else { return nil }
        return records.remove(at: index)
    }
}

/// What to tell the user about a message the gateway refused.
public enum SendRefusal {
    /// A chat into an archived thread.
    public static func isArchived(_ error: ErrorResponse) -> Bool { error.code == "archived" }

    public static func notice(_ error: ErrorResponse, title: String?) -> String {
        let name = (title ?? "").isEmpty ? "the thread" : "\u{201C}\(title ?? "")\u{201D}"
        if isArchived(error) {
            return "Not sent: \(name) is archived. Your message is back in the message box."
        }
        let reason = error.message.trimmingCharacters(in: .whitespacesAndNewlines)
        let because = reason.isEmpty ? "." : ": " + reason + (reason.hasSuffix(".") ? "" : ".")
        return "Not sent to \(name)" + because + " Your message is back in the message box."
    }
}

/// Short notices at the bottom of the window, shown one after another so
/// several in a row are all seen. A notice may offer one action.
public struct NoticeQueue<Action: Equatable & Sendable>: Equatable, Sendable {
    public struct Notice: Equatable, Sendable, Identifiable {
        public var id: Int
        public var text: String
        public var actionTitle: String?
        public var action: Action?
    }

    public static var capacity: Int { 5 }
    public private(set) var items: [Notice] = []
    private var nextID = 1

    public init() {}

    public var current: Notice? { items.first }

    /// Adds a notice; the same text right behind itself is not repeated.
    /// Past the capacity the oldest waiting ones (never the one shown) go.
    public mutating func push(_ text: String, actionTitle: String? = nil, action: Action? = nil) {
        if let last = items.last, last.text == text, last.action == action { return }
        items.append(Notice(id: nextID, text: text, actionTitle: actionTitle, action: action))
        nextID += 1
        while items.count > Self.capacity { items.remove(at: 1) }
    }

    /// The notice shown is done (its time ran out, or its action ran).
    @discardableResult
    public mutating func pop(_ id: Int) -> Notice? {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return nil }
        return items.remove(at: index)
    }

    public mutating func removeAll() { items = [] }
}
