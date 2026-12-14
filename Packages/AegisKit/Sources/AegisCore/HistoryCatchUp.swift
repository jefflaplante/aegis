import Foundation

/// Where the gateway's list stood for a thread when its transcript was last
/// read to the end: the transcript's epoch, how many messages it had and
/// when it last moved. The list says the same three things again on every
/// connection, so a thread whose mark still matches has nothing new.
public struct HistoryMark: Equatable, Sendable {
    public var epoch: Int64
    public var messageCount: Int
    public var lastActivityAt: String?

    public init(epoch: Int64, messageCount: Int, lastActivityAt: String?) {
        self.epoch = epoch
        self.messageCount = messageCount
        self.lastActivityAt = lastActivityAt
    }

    public init(_ thread: GatewayThread) {
        self.init(epoch: thread.epoch, messageCount: thread.messageCount, lastActivityAt: thread.lastActivityAt)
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

        public init(
            onScreen: Bool = false, loaded: Bool = false, hasLines: Bool = false, busy: Bool = false,
            midStream: Bool = false, mark: HistoryMark? = nil
        ) {
            self.onScreen = onScreen
            self.loaded = loaded
            self.hasLines = hasLines
            self.busy = busy
            self.midStream = midStream
            self.mark = mark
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
    public static func reads(_ thread: Thread, listed: HistoryMark?) -> Bool {
        if thread.onScreen || thread.busy || thread.midStream { return true }
        guard thread.loaded else { return thread.hasLines }
        guard let mark = thread.mark, let listed else { return true }
        return mark != listed
    }
}
