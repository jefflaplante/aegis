import Foundation

/// Where a message to the assistant comes from, and what that lets it do.
public enum SendSource: Equatable, Sendable {
    /// Typed in the message box.
    case composer
    /// Said aloud on this device (push-to-talk, the wake phrase).
    case voice
    /// Asked on the watch and relayed by the iPhone.
    case watch
    /// Approve or Deny on an approval card: no pictures go with it.
    case approval
    /// A button on a home tile that asks the assistant for something: no
    /// pictures go with it.
    case tile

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
    /// not arrived, a thread may have been archived meanwhile on another
    /// device, and a message sent to it would be refused: it waits. Never
    /// held: Main (it cannot be archived), a slash command (`/stop` must go
    /// at once), a thread kept on this device only, and anything with a
    /// gateway that does not keep the list.
    public static func decide(
        synced: Bool, snapshotThisConnection: Bool, localOnly: Bool, isMain: Bool = false, isCommand: Bool = false
    ) -> SendHold {
        guard synced, !localOnly, !isMain, !isCommand, !snapshotThisConnection else { return .send }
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

    /// The message an error refuses, taken out of the log. An error that
    /// names a request matches that request only (another message of the
    /// same session may long since have been taken). Without one, only an
    /// `archived` refusal is matched, to the last message sent to its
    /// session, else to its thread.
    public mutating func take(refusedBy error: ErrorResponse) -> SentRecord? {
        var index: Int?
        if let id = error.requestID, !id.isEmpty {
            index = records.lastIndex { $0.requestID == id }
        } else if SendRefusal.isArchived(error) {
            if let key = error.sessionKey, !key.isEmpty { index = records.lastIndex { $0.sessionKey == key } }
            if index == nil, let thread = error.threadID, !thread.isEmpty { index = records.lastIndex { $0.threadID == thread } }
        }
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
    /// Past the capacity the oldest waiting ones (never the one shown) go,
    /// and are returned so an action they carried can be settled.
    @discardableResult
    public mutating func push(_ text: String, actionTitle: String? = nil, action: Action? = nil) -> [Notice] {
        if let last = items.last, last.text == text, last.action == action { return [] }
        items.append(Notice(id: nextID, text: text, actionTitle: actionTitle, action: action))
        nextID += 1
        var evicted: [Notice] = []
        while items.count > Self.capacity { evicted.append(items.remove(at: 1)) }
        return evicted
    }

    /// The notice shown is done (its time ran out, or its action ran).
    @discardableResult
    public mutating func pop(_ id: Int) -> Notice? {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return nil }
        return items.remove(at: index)
    }

    public mutating func removeAll() { items = [] }
}

/// Room for images in a message box that holds at most `max`.
public enum AttachmentRoom {
    /// How many of `adding` fit after `existing`, and how many do not.
    public static func fit(existing: Int, adding: Int, max: Int) -> (taken: Int, overflow: Int) {
        let room = Swift.max(0, max - existing)
        let taken = Swift.min(room, Swift.max(0, adding))
        return (taken, Swift.max(0, adding) - taken)
    }
}

/// What the user was writing in threads they archived here: the draft and
/// the messages that were waiting to be sent (held for the gateway's list,
/// or for a session). Undo gives it back to the thread; otherwise it goes
/// to Main's message box. Nothing of it is shown as sent.
public struct ArchiveSalvage<Attachment: Equatable & Sendable>: Equatable, Sendable {
    public struct Item: Equatable, Sendable {
        public var text: String
        public var attachments: [Attachment]
    }

    public private(set) var items: [String: Item] = [:]

    public init() {}

    /// Keeps what was written in thread `id`, archived now. Returns
    /// whether there was anything.
    @discardableResult
    public mutating func archived(_ id: String, draft: String, held: [(text: String, attachments: [Attachment])]) -> Bool {
        var parts = held.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let typed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty { parts.append(typed) }
        let item = Item(text: parts.joined(separator: "\n\n"), attachments: held.flatMap { $0.attachments })
        guard !item.text.isEmpty || !item.attachments.isEmpty else { return false }
        items[id] = item
        return true
    }

    /// Undo, or the Undo offer ran out: what was kept, taken out.
    public mutating func take(_ id: String) -> Item? {
        items.removeValue(forKey: id)
    }

    /// Where what was kept goes when the archive's Undo is settled.
    public enum Settlement: Equatable, Sendable {
        /// Undo: back to the thread.
        case thread(Item)
        /// The offer ran out, or Undo could not reopen it: Main's box.
        case main(Item)
        case nothing
    }

    /// Settles thread `id`'s Undo: `undone` when the thread was reopened.
    public mutating func settle(_ id: String, undone: Bool) -> Settlement {
        guard let item = take(id) else { return .nothing }
        return undone ? .thread(item) : .main(item)
    }

    public mutating func removeAll() { items = [:] }
}
