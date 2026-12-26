import Foundation

// Paged history of a synced thread (`thread_history`, `thread_message_get`;
// Conduit's docs/rich-client.md "Threads", "Paged history"). The newest page
// first, older pages on request, and what was written since (`after`) on
// reconnect and when the list says the thread moved on. A page with `reset`
// (or a new epoch) replaces what is shown.

/// One stored message as history sends it (user and assistant rows only).
public struct HistoryMessage: Decodable, Equatable, Sendable {
    public var id: String
    public var role: String
    public var content: String
    public var timestamp: String?
    /// `summary`: a compaction summary standing for older messages.
    public var kind: String?
    /// Images the user sent, by media id (only ids this reader may fetch).
    public var media: [String]
    /// The content was cut; `length` is the whole content in UTF-8 bytes.
    public var truncated: Bool
    public var length: Int?
    /// `thread_message_get`: the byte offset this content starts at.
    public var offset: Int?

    enum CodingKeys: String, CodingKey {
        case id, role, content, timestamp, kind, media, truncated, length, offset
    }

    private struct Media: Decodable { let id: String }

    public init(
        id: String, role: String, content: String, timestamp: String? = nil, kind: String? = nil,
        media: [String] = [], truncated: Bool = false, length: Int? = nil, offset: Int? = nil
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.timestamp = timestamp
        self.kind = kind
        self.media = media
        self.truncated = truncated
        self.length = length
        self.offset = offset
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        role = (try? c.decodeIfPresent(String.self, forKey: .role)) ?? ""
        content = (try? c.decodeIfPresent(String.self, forKey: .content)) ?? ""
        timestamp = try? c.decodeIfPresent(String.self, forKey: .timestamp)
        kind = try? c.decodeIfPresent(String.self, forKey: .kind)
        media = (c.lossyList(Media.self, forKey: .media) ?? []).map(\.id).filter { !$0.isEmpty }
        truncated = (try? c.decodeIfPresent(Bool.self, forKey: .truncated)) ?? false
        length = try? c.decodeIfPresent(Int.self, forKey: .length)
        offset = try? c.decodeIfPresent(Int.self, forKey: .offset)
    }

    public var isSummary: Bool { kind == "summary" }
}

/// `thread_history`: a page of a thread's transcript.
public struct ThreadHistoryIn: Decodable, Equatable, Sendable {
    public var requestID: String
    public var threadID: String
    public var sessionKey: String
    public var epoch: Int64
    /// The cursor was stale: this is the newest page; replace, not merge.
    public var reset: Bool
    /// More beyond this page in the direction read.
    public var hasMore: Bool
    public var archived: Bool
    /// The id to send as `after` next ("" for an empty thread).
    public var afterCursor: String
    /// Display order, oldest first.
    public var messages: [HistoryMessage]

    enum CodingKeys: String, CodingKey {
        case epoch, reset, archived, messages
        case requestID = "request_id"
        case threadID = "thread_id"
        case sessionKey = "session_key"
        case hasMore = "has_more"
        case afterCursor = "after_cursor"
    }

    public init(
        requestID: String, threadID: String, sessionKey: String = "", epoch: Int64 = 0, reset: Bool = false,
        hasMore: Bool = false, archived: Bool = false, afterCursor: String = "", messages: [HistoryMessage]
    ) {
        self.requestID = requestID
        self.threadID = threadID
        self.sessionKey = sessionKey
        self.epoch = epoch
        self.reset = reset
        self.hasMore = hasMore
        self.archived = archived
        self.afterCursor = afterCursor
        self.messages = messages
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        requestID = (try? c.decodeIfPresent(String.self, forKey: .requestID)) ?? ""
        threadID = (try? c.decodeIfPresent(String.self, forKey: .threadID)) ?? ""
        sessionKey = (try? c.decodeIfPresent(String.self, forKey: .sessionKey)) ?? ""
        epoch = (try? c.decodeIfPresent(Int64.self, forKey: .epoch)) ?? 0
        reset = (try? c.decodeIfPresent(Bool.self, forKey: .reset)) ?? false
        hasMore = (try? c.decodeIfPresent(Bool.self, forKey: .hasMore)) ?? false
        archived = (try? c.decodeIfPresent(Bool.self, forKey: .archived)) ?? false
        afterCursor = (try? c.decodeIfPresent(String.self, forKey: .afterCursor)) ?? ""
        messages = c.lossyList(HistoryMessage.self, forKey: .messages) ?? []
    }
}

public struct ThreadHistoryOut: Encodable, Equatable, Sendable {
    public let type = "thread_history"
    public var requestID: String
    public var threadID: String
    public var before: String?
    public var after: String?
    public var epoch: Int64?
    public var limit: Int?
    public var maxBytes: Int?

    enum CodingKeys: String, CodingKey {
        case type, before, after, epoch, limit
        case requestID = "request_id"
        case threadID = "thread_id"
        case maxBytes = "max_bytes"
    }

    public init(
        requestID: String, threadID: String, before: String? = nil, after: String? = nil, epoch: Int64? = nil,
        limit: Int? = nil, maxBytes: Int? = nil
    ) {
        self.requestID = requestID
        self.threadID = threadID
        self.before = before
        self.after = after
        self.epoch = epoch
        self.limit = limit
        self.maxBytes = maxBytes
    }
}

/// `thread_message_get`: one message, or the part of it from `offset`.
public struct ThreadMessageGetOut: Encodable, Equatable, Sendable {
    public let type = "thread_message_get"
    public var requestID: String
    public var threadID: String
    public var messageID: String
    public var offset: Int?
    public var maxBytes: Int?

    enum CodingKeys: String, CodingKey {
        case type, offset
        case requestID = "request_id"
        case threadID = "thread_id"
        case messageID = "message_id"
        case maxBytes = "max_bytes"
    }

    public init(requestID: String, threadID: String, messageID: String, offset: Int? = nil, maxBytes: Int? = nil) {
        self.requestID = requestID
        self.threadID = threadID
        self.messageID = messageID
        self.offset = offset
        self.maxBytes = maxBytes
    }
}

public struct ThreadMessageGetIn: Decodable, Equatable, Sendable {
    public var requestID: String
    public var threadID: String
    public var messageID: String
    public var message: HistoryMessage?

    enum CodingKeys: String, CodingKey {
        case message
        case requestID = "request_id"
        case threadID = "thread_id"
        case messageID = "message_id"
    }

    public init(requestID: String, threadID: String, messageID: String, message: HistoryMessage?) {
        self.requestID = requestID
        self.threadID = threadID
        self.messageID = messageID
        self.message = message
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        requestID = (try? c.decodeIfPresent(String.self, forKey: .requestID)) ?? ""
        threadID = (try? c.decodeIfPresent(String.self, forKey: .threadID)) ?? ""
        messageID = (try? c.decodeIfPresent(String.self, forKey: .messageID)) ?? ""
        message = try? c.decodeIfPresent(HistoryMessage.self, forKey: .message)
    }
}

/// Where a thread's paged history stands on this device: its epoch, the
/// cursors, whether older messages exist, and the requests in flight (one
/// per direction).
public struct HistoryPager: Equatable, Sendable {
    public enum Direction: Equatable, Sendable {
        case newest, older, newer
    }

    /// What to do with an answer.
    public enum Received: Equatable, Sendable {
        /// The newest page (or a reset): it replaces what is shown.
        case replace([HistoryMessage])
        /// An older page: before what is shown.
        case prepend([HistoryMessage])
        /// What was written since: after what is shown. `again`: ask for
        /// more (the page was cut, or more was asked meanwhile).
        case append([HistoryMessage], again: Bool)
        /// The answer cannot be joined (an older page of an epoch that has
        /// gone, or more was written while away than `maxNewerPages`): ask
        /// for the newest page.
        case stale
    }

    /// Turns this device streamed whose lines are stored by the ids on
    /// their frames, not yet counted by the list: one, or several that
    /// ended one after another before the list counted the first.
    public struct OwnTurn: Equatable, Sendable {
        /// The list's entry the transcript was read to the end at, before
        /// the first of them.
        public var base: HistoryMark
        /// The stored id of the last one's reply: the newest message shown.
        public var replyID: String
        /// How many turns wait. The list counts them, and nothing else,
        /// when it has `OwnTurnPage.written` more messages for each.
        public var turns: Int

        public init(base: HistoryMark, replyID: String, turns: Int = 1) {
            self.base = base
            self.replyID = replyID
            self.turns = turns
        }
    }

    /// Turns of this device whose page was asked for at their end, before
    /// the list counted them: the page leaves the mark that many turns
    /// behind the list (`readTurnsListed`).
    public struct ReadTurns: Equatable, Sendable {
        /// The list's entry when the last of them ended: it counts none
        /// of their lines, as far as can be told.
        public var base: HistoryMark
        public var turns: Int
        /// The gateway named both lines of every one of them, so each
        /// stored at least `OwnTurnPage.written` messages and the list
        /// counts them and nothing else at exactly that many for each.
        /// Without that the list's first change is taken, as the turns
        /// being counted.
        public var named: Bool

        public init(base: HistoryMark, turns: Int = 1, named: Bool = false) {
            self.base = base
            self.turns = turns
            self.named = named
        }
    }

    public static let pageLimit = 50
    /// The small page asked for after a turn of this device ended.
    public static let ownTurnLimit = 20
    /// Catching up after time away reads at most this many pages of what
    /// was written since; past that the newest page replaces what is shown.
    public static let maxNewerPages = 2

    public private(set) var epoch: Int64?
    /// The `after` cursor of the last answer; nil until a page arrived.
    public private(set) var afterCursor: String?
    /// The oldest message shown (the `before` anchor).
    public private(set) var oldestID: String?
    public private(set) var hasOlder = false
    public private(set) var pending: [String: Direction] = [:]
    /// The newest lines were dropped while reading back (TranscriptMerge
    /// `trimmedTail`): what is new is the newest page again.
    public private(set) var tailMissing = false
    /// The next newest page drops the lines without a stored id (after the
    /// device kept its own transcript while sync was off).
    public private(set) var cleanReplace = false
    /// The gateway's list entry when the transcript was last read to its
    /// end (HistoryCatchUp); nil until then, and after a reset.
    public var mark: HistoryMark?
    /// The list's entry when the page that may reach the end was asked
    /// for. The mark is this one and not the entry when the page arrives:
    /// a message the list announced in between may not be on the page,
    /// and then the next connection has to read.
    public var asked: HistoryMark?
    /// The list's entry on the last connection, for a thread with nothing
    /// read yet: when a later connection's list differs, something was
    /// written there while away (HistoryCatchUp.movedUnread).
    public var seen: HistoryMark?
    /// A turn this device streamed for which no page was asked: the
    /// gateway named both of its lines on the stream's frames
    /// (`OwnTurnPage`). It waits for the list to count the turn; until
    /// then the cursor and the mark stay where the last page left them, so
    /// a read from here still returns everything written since.
    public private(set) var ownTurn: OwnTurn?
    /// Turns of this device whose page was asked for and which the list
    /// has yet to count.
    public private(set) var readTurns: ReadTurns?
    private var newerWanted = false
    /// The `before` the older request in flight was sent with.
    private var olderAnchor: String?
    /// Pages of what was written since read in a row, each with more.
    private var newerChain = 0

    public init() {}

    public var loaded: Bool { afterCursor != nil }

    public func isLoading(_ direction: Direction) -> Bool { pending.values.contains(direction) }

    public func owns(_ requestID: String) -> Bool { pending[requestID] != nil }

    /// Asks for the newest page (opening a thread with nothing or something
    /// stale shown, a new epoch). Answers to anything asked before it are
    /// dropped.
    public mutating func newest(requestID: String, threadID: String) -> ThreadHistoryOut? {
        guard !isLoading(.newest) else { return nil }
        ownTurn = nil
        readTurns = nil
        pending = [requestID: .newest]
        newerWanted = false
        olderAnchor = nil
        return ThreadHistoryOut(requestID: requestID, threadID: threadID, limit: Self.pageLimit)
    }

    /// Asks for the page before the oldest message shown.
    public mutating func older(requestID: String, threadID: String) -> ThreadHistoryOut? {
        guard loaded, hasOlder, let anchor = oldestID, !isLoading(.older), !isLoading(.newest) else { return nil }
        pending[requestID] = .older
        olderAnchor = anchor
        return ThreadHistoryOut(requestID: requestID, threadID: threadID, before: anchor, epoch: epoch, limit: Self.pageLimit)
    }

    /// Asks for what was written since the last answer (reconnect, another
    /// device wrote, a turn here ended). Before any page, for an empty
    /// thread, or with the newest lines dropped, that is the newest page.
    /// With one in flight it is asked again when it answers.
    public mutating func newer(requestID: String, threadID: String, limit: Int = HistoryPager.pageLimit) -> ThreadHistoryOut? {
        guard let cursor = afterCursor, !cursor.isEmpty, !tailMissing else { return newest(requestID: requestID, threadID: threadID) }
        guard !isLoading(.newest) else { return nil }
        // A page is read after all: it says what the turn's ids said, and
        // is marked like any other.
        ownTurn = nil
        if isLoading(.newer) {
            newerWanted = true
            return nil
        }
        pending[requestID] = .newer
        return ThreadHistoryOut(requestID: requestID, threadID: threadID, after: cursor, epoch: epoch, limit: limit)
    }

    /// A page arrived. Nil when it was not asked for here, or is outdated.
    public mutating func receive(_ page: ThreadHistoryIn) -> Received? {
        guard let direction = pending.removeValue(forKey: page.requestID) else { return nil }
        if page.reset || direction == .newest {
            ownTurn = nil
            readTurns = nil
            pending = [:]
            newerWanted = false
            olderAnchor = nil
            newerChain = 0
            tailMissing = false
            cleanReplace = false
            epoch = page.epoch
            afterCursor = page.afterCursor
            hasOlder = page.hasMore
            oldestID = page.messages.first?.id
            return .replace(page.messages)
        }
        switch direction {
        case .older:
            let anchor = olderAnchor
            olderAnchor = nil
            guard page.epoch == epoch else { return .stale }
            // Asked before the transcript moved (trimmed, replaced): the
            // page would leave a gap; dropped.
            guard anchor != nil, anchor == oldestID else { return nil }
            hasOlder = page.hasMore
            if let first = page.messages.first?.id { oldestID = first }
            return .prepend(page.messages)
        case .newer:
            if page.hasMore {
                newerChain += 1
                if newerChain >= Self.maxNewerPages {
                    // Too much to page through: the newest page instead.
                    newerChain = 0
                    newerWanted = false
                    return .stale
                }
            } else {
                newerChain = 0
            }
            if !page.afterCursor.isEmpty { afterCursor = page.afterCursor }
            epoch = page.epoch
            let again = page.hasMore || newerWanted
            newerWanted = false
            if oldestID == nil { oldestID = page.messages.first?.id }
            return .append(page.messages, again: again)
        case .newest:
            return .replace(page.messages)
        }
    }

    /// No page is asked for a turn this device streamed (`OwnTurnPage`
    /// said so): it waits for the list to count it.
    public mutating func ownTurnAwaitsList(_ turn: OwnTurn) {
        ownTurn = turn
        readTurns = nil
    }

    /// The list counts the turns that wait and nothing else (and names the
    /// last reply as its newest message, when it names one): the last
    /// reply is the newest message the transcript holds, so the next read
    /// starts after it, and `listed` is the entry the transcript is read
    /// to the end at.
    ///
    /// `oldest`: the oldest stored line the transcript holds. It becomes
    /// the anchor for reading back when no page set one (the thread was
    /// empty before these turns, so there is nothing older).
    public mutating func ownTurnListed(as listed: HistoryMark, oldest: String? = nil) {
        guard let turn = ownTurn else { return }
        ownTurn = nil
        readTurns = nil
        if oldestID == nil { oldestID = oldest }
        afterCursor = turn.replyID
        mark = listed
        asked = listed
    }

    /// The page is asked for at the end of a turn of this device:
    /// `OwnTurnPage.readAtEnd` says how many turns the list has yet to
    /// count, nil when that cannot be told. Called before the request,
    /// which ends the wait of the turns no page was asked for.
    public mutating func ownTurnRead(_ turns: ReadTurns?) {
        readTurns = turns
    }

    /// The list's op arrived after turns whose page was asked for at their
    /// end. That page was asked for before the list counted them and would
    /// leave the mark behind: the thread would read again at the next
    /// connection for nothing, and no later turn could go without its
    /// page. So the list counting them moves the mark with it: `listed` is
    /// what the page is marked with when it lands, or the mark now when it
    /// has landed.
    ///
    /// For turns the gateway named, only an entry that counts exactly
    /// their lines, two for each, does that. Any other count has someone
    /// else's writing in it, or the ops are out of order: the mark stays
    /// and the answer is true, for the caller to read what was written
    /// since. Turns it did not name stored an unknown number of rows:
    /// their first change is taken as the list counting them, as it was
    /// before the gateway named any.
    ///
    /// An op that leaves the entry as it was (the gateway says a turn is
    /// over twice, after its stream and when its runner lets go) changes
    /// nothing and the turns keep waiting. Otherwise once for the turns
    /// that wait: a later change is someone else's writing.
    ///
    /// `newest` is the newest stored id the transcript holds (a line read
    /// from a page, or one the turn's frames named). An entry that names
    /// its newest message moves the mark only when that is the one: with
    /// another, someone else's message is the newest, or the entry is an
    /// old one, or the turn's own page has yet to bring the id (a turn the
    /// gateway did not name). The mark stays and the answer is true, as
    /// for a wrong count. This comes on top of the rules above and takes
    /// the place of none. An entry that names none is judged as before.
    @discardableResult
    public mutating func readTurnsListed(as listed: HistoryMark?, newest: String? = nil) -> Bool {
        guard let waiting = readTurns else { return false }
        if let listed, listed.sameMessages(as: waiting.base) { return false }
        readTurns = nil
        if waiting.named {
            guard let listed, asked == waiting.base,
                  OwnTurnPage.counted(from: waiting.base, to: listed, of: waiting.turns) == waiting.turns else {
                return listed != asked
            }
        }
        if let listed, !listed.newest(is: newest, since: waiting.base) { return listed != asked }
        if isLoading(.newer) || isLoading(.newest) {
            // Still on its way: it is marked with this entry when it lands.
            asked = listed
        } else if mark != nil, mark == asked {
            asked = listed
            mark = listed
        }
        return false
    }

    /// The request failed or will never be answered.
    public mutating func failed(_ requestID: String) {
        if pending.removeValue(forKey: requestID) == .older { olderAnchor = nil }
    }

    public mutating func connectionLost() {
        // The list's op for the turn may never come: the next connection
        // compares the mark with its list and reads.
        ownTurn = nil
        readTurns = nil
        pending = [:]
        newerWanted = false
        olderAnchor = nil
        newerChain = 0
    }

    /// The list says the thread's epoch is now `epoch`: true when what is
    /// shown is of another one and the newest page must replace it.
    public func isStale(epoch current: Int64) -> Bool {
        guard loaded, let epoch else { return false }
        return epoch != current
    }

    /// The transcript was cut at its front to stay bounded: older messages
    /// exist again, before `oldestID`, the oldest stored line kept. An
    /// older page in flight is dropped (it would leave a gap). With no
    /// stored line kept there is no anchor: everything starts over with the
    /// newest page.
    public mutating func trimmed(oldestID id: String?) {
        guard let id else {
            reset(clean: cleanReplace)
            return
        }
        oldestID = id
        hasOlder = true
        pending = pending.filter { $0.value != .older }
        olderAnchor = nil
    }

    /// Reading back dropped the newest lines: what is new is the newest
    /// page again (a page of what was written since in flight is dropped).
    public mutating func tailDropped() {
        tailMissing = true
        ownTurn = nil
        readTurns = nil
        // The end is no longer shown: the next connection reads.
        mark = nil
        pending = pending.filter { $0.value != .newer }
        newerWanted = false
        newerChain = 0
    }

    /// Starts over. `clean`: the next newest page keeps no line without a
    /// stored id.
    public mutating func reset(clean: Bool = false) {
        self = HistoryPager()
        cleanReplace = clean
    }
}

/// Reading one long message whole, part by part (`thread_message_get`).
public enum RangedRead {
    /// The most of one message kept in memory.
    public static let maxBytes = 8 << 20
    /// The size of each part asked for (the gateway's most).
    public static let partBytes = 1 << 20
    /// The most parts asked for one message, whatever the gateway sends.
    public static let maxParts = 40
    /// How far the gateway may move a part's start forward, to the start of
    /// a character.
    public static let boundarySlack = 3
    /// Longer than this, a message is shown as plain text: laying out
    /// Markdown of megabytes would stall the view.
    public static let markdownLimit = 256 << 10

    public enum Step: Equatable, Sendable {
        /// Ask for the part from `offset`.
        case more(offset: Int)
        /// That was the last part.
        case done
        /// Stop here: the bound on this device (bytes or parts) was reached.
        case cut
        /// Not the part asked for (another offset, or empty before the
        /// end): stop, and show what was there before.
        case invalid
    }

    /// What follows a part that was asked for at `requested`. `readSoFar`:
    /// the bytes read with this part; `parts`: the parts asked so far.
    public static func step(after part: HistoryMessage, requested: Int, readSoFar: Int, parts: Int) -> Step {
        let offset = part.offset ?? 0
        guard offset >= requested, offset - requested <= boundarySlack else { return .invalid }
        guard part.truncated else { return .done }
        guard !part.content.isEmpty else { return .invalid }
        guard readSoFar < maxBytes, parts < maxParts else { return .cut }
        return .more(offset: offset + part.content.utf8.count)
    }

    /// Whether a message this long is shown as Markdown.
    public static func rendersMarkdown(_ text: String) -> Bool {
        text.utf8.count <= markdownLimit
    }
}

/// A request that waits for an answer (`thread_history`,
/// `thread_message_get`, `thread_memos`, `thread_memo_get`): one that gets
/// none within `timeout` has failed, so what waits on it stops waiting and
/// the user can ask again.
public struct RequestClock: Equatable, Sendable {
    public static let timeout: TimeInterval = 30

    public private(set) var waiting: [String: Date] = [:]

    public init() {}

    public mutating func sent(_ requestID: String, at date: Date) {
        waiting[requestID] = date
    }

    /// An answer or an error arrived for it. True when it was waiting.
    @discardableResult
    public mutating func answered(_ requestID: String) -> Bool {
        waiting.removeValue(forKey: requestID) != nil
    }

    /// The requests past their time at `now`, oldest first; no longer
    /// waited for.
    public mutating func expired(at now: Date) -> [String] {
        let late = waiting.filter { now.timeIntervalSince($0.value) >= Self.timeout }
            .sorted { ($0.value, $0.key) < ($1.value, $1.key) }.map(\.key)
        for id in late { waiting.removeValue(forKey: id) }
        return late
    }

    /// When the next request runs out of time, if any waits.
    public var nextDeadline: Date? {
        waiting.values.min().map { $0.addingTimeInterval(Self.timeout) }
    }

    public mutating func removeAll() { waiting = [:] }
}
