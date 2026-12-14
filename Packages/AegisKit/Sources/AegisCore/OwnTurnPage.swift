import Foundation

/// Whether the small page of history asked for after a turn this device
/// streamed is still needed.
///
/// The page did four things. It gave the turn's two lines their stored
/// ids; it moved the cursor for "what was written since" past them; it
/// brought the stored text of the reply; and it showed anything else
/// written next to the turn (a message another device folded in, a line
/// the gateway wrote itself). A gateway that names `user_message_id` on
/// `stream_start` and `message_id` on `stream_end` already says the first
/// and the third, and the reply's id is the cursor. What only the page
/// can say is whether something else was written. The list answers that
/// without a read: its entry counts the thread's messages, and a turn
/// that wrote its two lines and nothing else moves the count by two.
///
/// So the page is skipped in two steps. At the turn's end (`atEnd`) it is
/// not asked for when both ids arrived and the transcript stands at its
/// end; the cursor and the mark stay as they were. When the list's op for
/// the turn arrives (`whenListed`) and counts exactly the two lines, the
/// cursor moves to the reply and the mark becomes that entry. Any other
/// count asks for the page then, from the old cursor, so nothing written
/// in between is passed over. If the op never comes the mark stays behind
/// the list and the next connection reads, as it should when in doubt.
public enum OwnTurnPage {
    /// The messages a turn of one question and one reply stores.
    public static let written = 2

    /// A turn this device streamed, at its `stream_end`.
    public struct Turn: Equatable, Sendable {
        /// The stored id on the line that asked; nil when the gateway did
        /// not name it, or no line of this device asked (then the stored
        /// question is not shown and only a page shows it).
        public var userID: String?
        /// The stored id on the reply's line; nil when the gateway did not
        /// name it.
        public var replyID: String?
        /// `stream_end` carried the reply's text. Without it the line shows
        /// what streamed, and the page's stored text is the one to trust.
        public var replyWhole: Bool
        /// A frame of the turn went missing on the way.
        public var gap: Bool
        /// Another line of the thread still waits for history: one sent or
        /// streamed here without a stored id (a message folded into the
        /// turn whose id did not come), one streaming or cut off.
        public var unconfirmed: Bool
        /// The transcript was read to its end while the turn ran (a
        /// reconnect, the thread opened again): the mark may already count
        /// the question, and two more would then be the reply and a line
        /// of someone else's.
        public var readMidTurn: Bool

        public init(
            userID: String?, replyID: String?, replyWhole: Bool = true, gap: Bool = false, unconfirmed: Bool = false,
            readMidTurn: Bool = false
        ) {
            self.userID = userID
            self.replyID = replyID
            self.replyWhole = replyWhole
            self.gap = gap
            self.unconfirmed = unconfirmed
            self.readMidTurn = readMidTurn
        }
    }

    public enum Decision: Equatable, Sendable {
        /// Ask for the page.
        case read
        /// No page: wait for the list to count the turn.
        case wait(HistoryPager.OwnTurn)
        /// No page: the list counts the turn and nothing else. The cursor
        /// moves to the reply and this entry is the mark.
        case stored(HistoryMark)
    }

    /// At the turn's end. `listed` is the thread's entry in the list now.
    ///
    /// The page is asked for whenever a part of the answer is missing: an
    /// id did not come, the reply's text did not come, a frame was lost,
    /// another line waits to be confirmed, no page was read yet or the
    /// thread is empty (the newest page then sets the anchors), the newest
    /// lines were dropped while reading back, a newer or newest page is on
    /// its way, an earlier turn still waits for the list, or the list's
    /// entry is not the one the transcript was read at (something moved
    /// that no page here has read, or the list already counted part of
    /// the turn and what it counted cannot be told apart).
    public static func atEnd(_ turn: Turn, pager: HistoryPager, listed: HistoryMark?) -> Decision {
        guard let userID = turn.userID, !userID.isEmpty, let replyID = turn.replyID, !replyID.isEmpty,
              turn.replyWhole, !turn.gap, !turn.unconfirmed, !turn.readMidTurn else { return .read }
        guard atEnd(of: pager), pager.ownTurn == nil,
              let mark = pager.mark, let listed, listed == mark, pager.epoch == mark.epoch else { return .read }
        return .wait(HistoryPager.OwnTurn(base: mark, replyID: replyID))
    }

    /// The list changed for a thread whose turn waits (`pager.ownTurn`);
    /// `listed` is its entry now. Nil when no turn waits.
    ///
    /// The same epoch and exactly two more messages than before the turn:
    /// the turn and nothing else. An entry that has not moved yet waits
    /// for the next op. Anything else (another count, another epoch, a
    /// transcript no longer at its end, a mark someone else moved) reads
    /// the page, from the cursor as it was before the turn.
    public static func whenListed(pager: HistoryPager, listed: HistoryMark?) -> Decision? {
        guard let turn = pager.ownTurn else { return nil }
        guard atEnd(of: pager), pager.mark == turn.base, let listed else { return .read }
        if listed == turn.base { return .wait(turn) }
        guard listed.epoch == turn.base.epoch, listed.messageCount == turn.base.messageCount + written else { return .read }
        return .stored(listed)
    }

    /// The transcript holds its end and no page that may change that is on
    /// its way.
    private static func atEnd(of pager: HistoryPager) -> Bool {
        guard let cursor = pager.afterCursor, !cursor.isEmpty else { return false }
        return !pager.tailMissing && !pager.isLoading(.newer) && !pager.isLoading(.newest)
    }
}
