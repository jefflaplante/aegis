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
///
/// Turns that follow one another closely: the op that counts one arrives
/// while the next already runs, and nobody looks at the list then. They
/// wait together (`HistoryPager.OwnTurn.turns`): the base stays the entry
/// before the first, and the list counts them and nothing else when it
/// has two more messages for each. Every message stored after the base is
/// one of theirs or someone else's, so a count of exactly that many leaves
/// room for no other.
///
/// All of this rests on the order of what the gateway sends. Its
/// `thread.busy` ops travel on the stream's own channel, in order: one
/// when a turn starts, counting what was stored before the question, and
/// one after the turn's `stream_end`. So the entry seen at a turn's end
/// counts everything stored before that turn's question and none of the
/// turn, and the next change counts the turn. Whatever does not fit that
/// order reads the page: an entry at a turn's end that does not count
/// exactly the turns before it, and an op after the last turn's end that
/// counts only some of the turns that wait. With ops out of order a later
/// count of exactly two for each turn could hide another writer's two
/// messages between them (turn, someone else's two, turn: +2, +4, +6).
/// The count includes the rows a turn's tools and the gateway itself
/// store: a turn with any of those never counts as two and reads.
///
/// A gateway that names the thread's newest stored message on the entry
/// (`last_message_id`, `HistoryMark.lastMessageID`) closes most of that.
/// The turns are then counted when the entry has exactly two more
/// messages for each AND names the last one's reply as the newest. Both,
/// not the id alone: a message someone else stored before a question of
/// this device, or between two of its turns, leaves the last reply the
/// newest, and only the count shows it. Not the count alone either: an
/// entry from before the last turn can have the right count with another
/// writer's message as its newest. Together they do not rest on the order
/// of the ops after the base: the entry that names the last reply counts
/// it and everything stored before it, which is at least the two lines of
/// every turn that waits, so exactly that many more than the base leaves
/// room for nothing else. What still rests on the order is the base
/// itself, the entry taken at the first turn's end as counting none of it.
/// An entry that names another newest message reads the page from the old
/// cursor, unless it is the base unchanged, which still waits.
///
/// The base is compared by what it holds, not by its time, when the list
/// names its newest message (`HistoryMark.sameMessages`). The gateway's op
/// at a turn's start carries the session's last activity, which the start
/// itself moves, so the entry at a turn's end always has another time
/// than the one the transcript was read at; taken as another entry, every
/// turn read its page. The same count with the same newest message in the
/// same epoch has nothing new in it. Without a named newest message the
/// time still counts, as before.
///
/// An empty thread is at its end too: its newest page came back with no
/// messages, and the list counts none (`HistoryMark.isEmpty`). Its first
/// turn used to read the newest page for the anchors a page sets; the
/// turn's own ids are those anchors, so it waits for the list like any
/// other. Such a turn is settled only by an entry that names its reply:
/// with nothing read before it, a count of two alone (a list that names
/// no message) is not taken, and the newest page is read then. An entry
/// that names none is judged by the count alone, as before; one that names
/// none after the base named one reads.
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

        /// The gateway named both of the turn's lines: it stored at least
        /// `written` messages.
        public var named: Bool {
            guard let userID, !userID.isEmpty, let replyID, !replyID.isEmpty else { return false }
            return true
        }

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
    /// its way, an earlier turn whose page was read still waits for the
    /// list (what such a turn stored is not known), or the list's entry is
    /// not the one the transcript was read at (something moved that no
    /// page here has read, or the list already counted part of the turn
    /// and what it counted cannot be told apart).
    ///
    /// When earlier turns still wait for the list without a page, this one
    /// waits with them, when the list's entry has moved by exactly the two
    /// lines of each of those earlier turns: their op came while this turn
    /// ran, as the order of the gateway's ops has it. An entry that counts
    /// more may count this turn's question or someone else's writing; one
    /// that counts fewer was not brought up to this turn's start, so the
    /// ops are not in that order and no later count can be trusted. An
    /// entry that names its newest message must name the reply of the last
    /// of those earlier turns: with the right count and another newest
    /// message it is not the entry this turn started at.
    public static func atEnd(_ turn: Turn, pager: HistoryPager, listed: HistoryMark?) -> Decision {
        guard turn.named, let replyID = turn.replyID,
              turn.replyWhole, !turn.gap, !turn.unconfirmed, !turn.readMidTurn else { return .read }
        guard atEnd(of: pager), let mark = pager.mark, let listed, pager.epoch == mark.epoch else { return .read }
        if let waiting = pager.ownTurn {
            guard waiting.base == mark,
                  counted(from: mark, to: listed, of: waiting.turns) == waiting.turns,
                  listed.newest(is: waiting.replyID, since: mark) else { return .read }
            return .wait(HistoryPager.OwnTurn(base: mark, replyID: replyID, turns: waiting.turns + 1))
        }
        guard listed.sameMessages(as: mark), pager.readTurns?.base != mark else { return .read }
        return .wait(HistoryPager.OwnTurn(base: mark, replyID: replyID))
    }

    /// At the end of a turn whose page is asked for (`atEnd` said `.read`,
    /// or the turn was stopped or lost a frame): the turns of this device
    /// the list has yet to count, this one included, for
    /// `HistoryPager.ownTurnRead`. Nil when that cannot be told. `named`:
    /// the gateway named both of the turn's lines.
    ///
    /// The list has yet to count the turn when its entry is still the one
    /// the transcript was last read at. Earlier turns that still wait are
    /// counted with it. When the gateway named the lines of all of those,
    /// the entry may also have moved by the two lines of some of them: it
    /// then counts those turns and none of this one's lines, since each of
    /// them stored two messages or more before this one's question. An
    /// entry that counts all of the turns that waited without their page
    /// and names another newest message than the last one's reply does not
    /// count just those: it cannot be told.
    public static func readAtEnd(named: Bool, pager: HistoryPager, listed: HistoryMark?) -> HistoryPager.ReadTurns? {
        guard let mark = pager.mark, let listed else { return nil }
        var earlier = 0
        var allNamed = true
        var lastReply: String?
        if let waiting = pager.ownTurn {
            if waiting.base == mark {
                earlier = waiting.turns
                lastReply = waiting.replyID
            }
        } else if let read = pager.readTurns, read.base == mark {
            earlier = read.turns
            allNamed = read.named
        }
        guard let counted = counted(from: mark, to: listed, of: allNamed ? earlier : 0) else { return nil }
        if let lastReply, counted == earlier, !listed.newest(is: lastReply, since: mark) { return nil }
        return HistoryPager.ReadTurns(base: listed, turns: earlier - counted + 1, named: allNamed && named)
    }

    /// The list changed for a thread whose turn waits (`pager.ownTurn`);
    /// `listed` is its entry now. Nil when no turn waits.
    ///
    /// The same epoch and exactly two more messages for each turn that
    /// waits than before the first: the turns and nothing else. An entry
    /// that has not moved yet waits for the next op. Anything else reads
    /// the page, from the cursor as it was before the first turn: another
    /// count, another epoch, a transcript no longer at its end, a mark
    /// someone else moved, and a count of only some of the turns that
    /// wait (ops out of the order this relies on, see above).
    ///
    /// An entry that names its newest message must also name the last
    /// turn's reply. The right count with another newest message is an
    /// entry from before that reply, or one with someone else's message
    /// after it: it reads. The reply as the newest with another count has
    /// someone else's message before it: it reads too.
    public static func whenListed(pager: HistoryPager, listed: HistoryMark?) -> Decision? {
        guard let turn = pager.ownTurn else { return nil }
        guard atEnd(of: pager), pager.mark == turn.base, let listed,
              let counted = counted(from: turn.base, to: listed, of: turn.turns) else { return .read }
        if counted == 0 { return .wait(turn) }
        guard counted == turn.turns, listed.newest(is: turn.replyID, since: turn.base) else { return .read }
        // From an empty thread nothing but the entry's own word says what
        // the newest message is.
        if turn.base.isEmpty, listed.lastMessageID != turn.replyID { return .read }
        return .stored(listed)
    }

    /// How many of `turns` turns of this device, each of two lines, the
    /// entry `listed` counts beyond `base`: 0 when it has not moved. Nil
    /// when the move is not whole turns of those: another epoch, the same
    /// count with another newest message, or at another time when no
    /// newest message is named (`HistoryMark.sameMessages`), fewer
    /// messages, an odd number more, or more than the turns wrote.
    static func counted(from base: HistoryMark, to listed: HistoryMark, of turns: Int) -> Int? {
        if listed.sameMessages(as: base) { return 0 }
        guard listed.epoch == base.epoch else { return nil }
        let more = listed.messageCount - base.messageCount
        guard more > 0, more % written == 0, more / written <= turns else { return nil }
        return more / written
    }

    /// The transcript holds its end and no page that may change that is on
    /// its way. A thread whose newest page had no messages holds its end
    /// when the list's entry it was read at counts none either.
    private static func atEnd(of pager: HistoryPager) -> Bool {
        guard let cursor = pager.afterCursor else { return false }
        if cursor.isEmpty {
            guard pager.oldestID == nil, !pager.hasOlder, pager.mark?.isEmpty == true else { return false }
        }
        return !pager.tailMissing && !pager.isLoading(.newer) && !pager.isLoading(.newest)
    }
}
