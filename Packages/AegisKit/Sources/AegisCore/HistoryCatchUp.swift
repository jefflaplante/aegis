import Foundation

/// Where the gateway's list stood for a thread when its transcript was last
/// read to the end: the transcript's epoch, how many messages it had and
/// when it last moved. The list says the same three things again on every
/// connection, so a thread whose mark still matches has nothing new.
///
/// A gateway that names the thread's newest stored message
/// (`last_message_id`) says a fourth thing, and the mark keeps it: two
/// entries with the same count and time and another newest message are
/// not the same entry. From a gateway that names none it is nil on both
/// sides and the three others decide, as before.
public struct HistoryMark: Equatable, Sendable {
    public var epoch: Int64
    public var messageCount: Int
    public var lastActivityAt: String?
    /// The newest stored user or assistant message the entry names; nil
    /// when it names none.
    public var lastMessageID: String?

    public init(epoch: Int64, messageCount: Int, lastActivityAt: String?, lastMessageID: String? = nil) {
        self.epoch = epoch
        self.messageCount = messageCount
        self.lastActivityAt = lastActivityAt
        self.lastMessageID = (lastMessageID ?? "").isEmpty ? nil : lastMessageID
    }

    public init(_ thread: GatewayThread) {
        self.init(
            epoch: thread.epoch, messageCount: thread.messageCount, lastActivityAt: thread.lastActivityAt,
            lastMessageID: thread.lastMessageID)
    }

    /// Whether this entry holds the very messages `base` holds: it is
    /// `base`, or both name the same newest message at the same count in
    /// the same epoch and only the time differs. The time is the session's
    /// last activity, which moves without a message being stored: a turn
    /// starting moves it, so the entry a turn of this device ends at is
    /// never the one the transcript was read at by its time. Nothing was
    /// inserted in between: a message would be one more in the count, and
    /// a user's or an assistant's would be the newest. An entry that names
    /// no newest message is the same only when it is equal, time included,
    /// as it was before the list named any; or when both count no message
    /// at all in the same epoch (`isEmpty`): the count is of every stored
    /// row, so two entries of none hold the same nothing, whatever their
    /// times.
    public func sameMessages(as base: HistoryMark) -> Bool {
        if self == base { return true }
        guard epoch == base.epoch, messageCount == base.messageCount else { return false }
        if isEmpty, base.isEmpty { return true }
        guard let newest = lastMessageID else { return false }
        return newest == base.lastMessageID
    }

    /// The entry of a thread with nothing stored: no row counted and no
    /// newest message named.
    public var isEmpty: Bool { messageCount == 0 && lastMessageID == nil }

    /// Whether this entry, reached from `base`, says the thread's newest
    /// message is `id`. An entry that names none says nothing either way
    /// and passes, as long as `base` named none either (a gateway without
    /// the field: the counts alone decide). One that names another
    /// message, or names none after `base` named one, does not.
    func newest(is id: String?, since base: HistoryMark) -> Bool {
        guard let named = lastMessageID else { return base.lastMessageID == nil }
        return named == id
    }
}

/// Which threads read paged history when the list arrives on a new
/// connection. Reading every open thread costs a request each (up to the
/// thread limit) on every reconnect, and most of them have not moved.
public enum HistoryCatchUp {
    /// A thread as this device holds it when the list arrives.
    public struct Thread: Equatable, Sendable {
        /// The thread on screen.
        public var onScreen: Bool
        /// A page of its transcript has arrived (`HistoryPager.loaded`).
        public var loaded: Bool
        /// It shows lines, with or without a page.
        public var hasLines: Bool
        /// A turn runs in it, here or elsewhere, or it waits on one.
        public var busy: Bool
        /// The last connection ended while a reply was streaming here, or
        /// a line sent or streamed here is not yet seen stored.
        public var midStream: Bool
        /// The list's entry when the transcript was last read to the end.
        public var mark: HistoryMark?
        /// The stored message the transcript was read through: the cursor
        /// its next read starts after (`HistoryPager.afterCursor`). Nil
        /// when no page arrived or its newest lines were dropped.
        public var readThrough: String?
        /// The epoch of the pages read (`HistoryPager.epoch`).
        public var epoch: Int64?

        public init(
            onScreen: Bool = false, loaded: Bool = false, hasLines: Bool = false, busy: Bool = false,
            midStream: Bool = false, mark: HistoryMark? = nil, readThrough: String? = nil, epoch: Int64? = nil
        ) {
            self.onScreen = onScreen
            self.loaded = loaded
            self.hasLines = hasLines
            self.busy = busy
            self.midStream = midStream
            self.mark = mark
            self.readThrough = readThrough
            self.epoch = epoch
        }
    }

    /// Whether `thread` reads its history now. `listed` is its entry in the
    /// list that just arrived; nil when the list does not have it.
    ///
    /// The thread on screen always reads. One with a turn running, or cut
    /// off mid-reply, reads: the list's counts may not show yet what its
    /// transcript is missing. One with nothing shown waits until it is
    /// opened. Any other reads only when the list moved past its mark, and
    /// when in doubt (no mark, no entry) it reads.
    ///
    /// A list that names its newest message adds one case where a moved
    /// entry does not read (`atListsEnd`), and one where an entry with
    /// the same count and time does: when it names another newest message
    /// than the mark (the id is part of the mark).
    public static func reads(_ thread: Thread, listed: HistoryMark?) -> Bool {
        if thread.onScreen || thread.busy || thread.midStream { return true }
        guard thread.loaded else { return thread.hasLines }
        guard let mark = thread.mark, let listed else { return true }
        // A list that says nothing of a thread showing lines (a gateway
        // that does not count them) would match every mark: in doubt.
        if thread.hasLines, listed.messageCount == 0, listed.lastActivityAt == nil { return true }
        return mark != listed && !readThroughNewest(thread, listed: listed)
    }

    /// Whether a thread that does not read now, and whose mark is not the
    /// list's entry, takes that entry as its mark: its transcript was read
    /// through the very message the list names as the newest, so it is at
    /// the list's end although the count or the time differ. That happens
    /// when a page held a message before the list announced it, and when
    /// the entry moved for something that is not a user's or an
    /// assistant's message. With the mark at the entry, the next turn here
    /// can go without its page again.
    public static func atListsEnd(_ thread: Thread, listed: HistoryMark?) -> Bool {
        guard let listed, thread.mark != listed, !reads(thread, listed: listed) else { return false }
        return readThroughNewest(thread, listed: listed)
    }

    /// The list names its newest stored message, in the epoch of the pages
    /// read and of the mark, and it is the one the transcript was read
    /// through. Every stored message up to the cursor is held, ids are not
    /// used twice, and the list knows of none after it: nothing is left to
    /// read. This does not rest on counts or on the order of the list's
    /// ops. It needs a transcript read to its end once (a mark), and it is
    /// about the cursor, not the newest line shown: a line of this device
    /// with an id from its stream's frames may have others before it that
    /// were never read.
    private static func readThroughNewest(_ thread: Thread, listed: HistoryMark) -> Bool {
        guard let newest = listed.lastMessageID, let cursor = thread.readThrough, !cursor.isEmpty,
              let mark = thread.mark else { return false }
        return newest == cursor && thread.epoch == listed.epoch && mark.epoch == listed.epoch
    }

    /// Whether a thread that does not read now gets its unread mark from
    /// the list alone: one with nothing read or shown, not on screen,
    /// whose entry has more messages than the one the last connection's
    /// list had (`seen`), in the same epoch. It was written to while away;
    /// its lines load when it is opened. Not on the first list of a run
    /// (no `seen`): then nothing says what is new. Not for a reset or a
    /// compaction (another epoch, or fewer messages), nor when only the
    /// time moved: neither is a new message.
    public static func movedUnread(_ thread: Thread, seen: HistoryMark?, listed: HistoryMark?) -> Bool {
        guard !reads(thread, listed: listed), !thread.loaded, !thread.hasLines else { return false }
        guard let seen, let listed else { return false }
        return listed.epoch == seen.epoch && listed.messageCount > seen.messageCount
    }
}
