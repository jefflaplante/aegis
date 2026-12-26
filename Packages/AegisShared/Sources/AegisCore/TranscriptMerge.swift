import Foundation

/// A line of a transcript as paged history sees it.
public struct TranscriptLine: Equatable, Sendable {
    public enum Origin: Equatable, Sendable {
        /// A stored message the gateway named (`messageID`).
        case stored
        /// Sent or streamed on this device after the gateway took it
        /// (`stream_start`, or a queued/steered answer for its request):
        /// kept after the stored lines until history confirms it.
        case pending
        /// A line of this device only, with a fixed place: a notice, a
        /// fault, a message that failed, was refused or was consumed (an
        /// approval answer), the part of a reply whose turn ended in an
        /// error or was stopped. It never moves to the end and never
        /// matches a stored message.
        case other
    }

    /// The line's own id on this device.
    public var key: String
    public var origin: Origin
    public var messageID: String?
    /// "user", "assistant", or anything else for other lines.
    public var role: String
    public var text: String
    /// Still streaming: not compared with anything until its stream ends.
    public var streaming: Bool
    /// Its stream was cut by a dropped connection (the turn goes on at the
    /// gateway): the stored reply may start with what is shown.
    public var interrupted: Bool
    /// Pictures sent with a user line.
    public var imageCount: Int
    /// The stored id the gateway named for this line (`user_message_id` on
    /// `stream_start`, `message_id` on `stream_end`): matched by id only.
    public var expectedID: String?

    public init(
        key: String, origin: Origin, messageID: String? = nil, role: String, text: String, streaming: Bool = false,
        interrupted: Bool = false, imageCount: Int = 0, expectedID: String? = nil
    ) {
        self.key = key
        self.origin = origin
        self.messageID = messageID
        self.role = role
        self.text = text
        self.streaming = streaming
        self.interrupted = interrupted
        self.imageCount = imageCount
        self.expectedID = expectedID
    }

    /// The line for a stored message.
    public static func stored(_ message: HistoryMessage) -> TranscriptLine {
        TranscriptLine(key: "m:" + message.id, origin: .stored, messageID: message.id, role: message.role, text: message.content)
    }
}

/// How a page of history joins what a thread shows, without a line twice:
/// a stored message already shown (by id) is not added again, and one this
/// device sent or streamed itself is confirmed in place rather than shown a
/// second time (`TranscriptMatch`).
public enum TranscriptMerge {
    /// The most lines a transcript keeps in memory after a new message
    /// arrives; reading older pages may hold up to `maxScrolledLines`.
    public static let maxLines = 400
    public static let maxScrolledLines = 800

    /// What a merge did.
    public struct Result: Equatable, Sendable {
        public var lines: [TranscriptLine]
        /// Lines on this device that a stored message confirmed: their key,
        /// and the stored message.
        public var confirmed: [String: String]
        /// Lines were dropped from the front to stay within `maxLines`.
        public var trimmed: Bool
        /// Reading back passed `maxScrolledLines`: the newest lines were
        /// dropped; the newest page must be read again to show them.
        public var trimmedTail: Bool

        public init(lines: [TranscriptLine], confirmed: [String: String], trimmed: Bool, trimmedTail: Bool = false) {
            self.lines = lines
            self.confirmed = confirmed
            self.trimmed = trimmed
            self.trimmedTail = trimmedTail
        }
    }

    /// The newest page (or a reset) replaces what is shown. A line pending
    /// here that the page stores takes the stored line's place; one it does
    /// not have yet stays after it. A line of this device only keeps its
    /// place after the line it followed, or goes when that line is not on
    /// the page. `clean`: lines without a stored id are not kept (after the
    /// device kept its own transcript for a while); a streaming line stays.
    public static func replace(_ local: [TranscriptLine], with page: [HistoryMessage], clean: Bool = false) -> Result {
        let confirmed = TranscriptMatch.match(local, against: page)
        let byID = Dictionary(confirmed.map { ($0.value, $0.key) }, uniquingKeysWith: { first, _ in first })
        let localByKey = Dictionary(local.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        let shownByID = Dictionary(
            local.compactMap { line in line.messageID.map { ($0, line) } }, uniquingKeysWith: { first, _ in first })
        var base: [TranscriptLine] = page.map { message in
            // A line already shown stays the same line (its row, its place
            // for what follows it).
            if let line = shownByID[message.id] { return line }
            guard let key = byID[message.id], let line = localByKey[key] else { return .stored(message) }
            return confirm(line, as: message)
        }
        for line in local where line.origin == .pending && confirmed[line.key] == nil && (!clean || line.streaming) {
            base.append(line)
        }
        let lines = clean ? base : placingFixed(local, into: base)
        return bounded(lines, confirmed: confirmed)
    }

    /// An older page goes before what is shown; messages already shown are
    /// not repeated. Past `maxScrolledLines` the newest lines go (a line
    /// still streaming stays): what was read back is what the reader wants.
    public static func prepend(_ local: [TranscriptLine], with page: [HistoryMessage]) -> Result {
        let shown = Set(local.compactMap(\.messageID))
        var lines = page.filter { !shown.contains($0.id) }.map(TranscriptLine.stored) + local
        var over = lines.count - maxScrolledLines
        guard over > 0 else { return Result(lines: lines, confirmed: [:], trimmed: false) }
        var index = lines.count - 1
        while over > 0, index >= 0 {
            if !lines[index].streaming {
                lines.remove(at: index)
                over -= 1
            }
            index -= 1
        }
        return Result(lines: lines, confirmed: [:], trimmed: false, trimmedTail: true)
    }

    /// What was written since goes after the stored lines: a message shown
    /// already is skipped, one that is a line pending here confirms it in
    /// place, any other goes before the lines still pending.
    ///
    /// Unless a later message of the page is already shown: the stream's
    /// frames name a turn's lines before any page is read, so a page read
    /// from the old cursor can hold a message stored between two lines on
    /// screen (one folded into the turn from another device, a line the
    /// gateway wrote itself). It goes before the next message of the page
    /// that is shown, where the gateway has it, not under the reply.
    public static func append(_ local: [TranscriptLine], with page: [HistoryMessage]) -> Result {
        let shown = Set(local.compactMap(\.messageID))
        var seen = Set<String>()
        let fresh = page.filter { !shown.contains($0.id) && seen.insert($0.id).inserted }
        let confirmed = TranscriptMatch.match(local, against: fresh)
        let byID = Dictionary(confirmed.map { ($0.value, $0.key) }, uniquingKeysWith: { first, _ in first })
        var lines = local
        var unplaced: [HistoryMessage] = []
        for message in fresh {
            if let key = byID[message.id], let index = lines.firstIndex(where: { $0.key == key }) {
                lines[index] = confirm(lines[index], as: message)
            } else {
                unplaced.append(message)
            }
        }
        // The page's messages after each one, to find the next one shown.
        var place: [String: Int] = [:]
        for (index, message) in page.enumerated() where place[message.id] == nil { place[message.id] = index }
        for message in unplaced {
            let later = Set(page[((place[message.id] ?? page.count - 1) + 1)...].map(\.id))
            let at = lines.firstIndex { line in line.messageID.map(later.contains) ?? false }
                ?? lines.firstIndex { $0.origin == .pending }
                ?? lines.endIndex
            lines.insert(.stored(message), at: at)
        }
        return bounded(lines, confirmed: confirmed)
    }

    /// A pending line, now the stored message: an assistant reply takes the
    /// stored text (whole unless the page cut it); a user line keeps what
    /// was typed.
    private static func confirm(_ line: TranscriptLine, as message: HistoryMessage) -> TranscriptLine {
        var line = line
        line.origin = .stored
        line.messageID = message.id
        line.streaming = false
        line.interrupted = false
        if line.role == "assistant", !message.truncated { line.text = message.content }
        return line
    }

    /// Puts each line of this device only (`other`) after the line it
    /// followed, when that line is still there. One that followed nothing
    /// stays first; one whose line went goes too.
    private static func placingFixed(_ local: [TranscriptLine], into base: [TranscriptLine]) -> [TranscriptLine] {
        enum Anchor { case start, after(String), gone }
        let kept = Set(base.map(\.key))
        var front: [TranscriptLine] = []
        var after: [String: [TranscriptLine]] = [:]
        var anchor = Anchor.start
        for line in local {
            if line.origin != .other {
                anchor = kept.contains(line.key) ? .after(line.key) : .gone
                continue
            }
            switch anchor {
            case .start: front.append(line)
            case .after(let key): after[key, default: []].append(line)
            case .gone: break
            }
        }
        var lines = front
        for line in base {
            lines.append(line)
            lines += after[line.key] ?? []
        }
        return lines
    }

    /// Lines past the limit are dropped from the front (the oldest).
    private static func bounded(_ lines: [TranscriptLine], confirmed: [String: String], limit: Int = maxLines) -> Result {
        guard lines.count > limit else { return Result(lines: lines, confirmed: confirmed, trimmed: false) }
        return Result(lines: Array(lines.suffix(limit)), confirmed: confirmed, trimmed: true)
    }
}

/// Which stored messages are the lines pending here. Until the gateway
/// names ids on stream frames, by role and text, conservatively:
/// - only stored messages newer than the newest stored line already shown;
/// - in order, each stored message taken at most once;
/// - a line still streaming is never compared; a finished reply must equal
///   the stored one (after trimming), and only a reply cut by a dropped
///   connection may be the start of it;
/// - a message of pictures alone matches only a stored one of pictures
///   alone, with as many;
/// - a user line followed by its reply prefers the stored pair (so the same
///   words sent from another device just before are not taken for it).
/// A line that knows its stored id matches by id only.
public enum TranscriptMatch {
    public static func match(_ local: [TranscriptLine], against page: [HistoryMessage]) -> [String: String] {
        let shown = Set(local.compactMap(\.messageID))
        var cursor = (page.lastIndex { shown.contains($0.id) } ?? -1) + 1
        let pending = local.filter { $0.origin == .pending }
        var used = Set<Int>()
        var confirmed: [String: String] = [:]
        for (n, line) in pending.enumerated() {
            if let expected = line.expectedID {
                if let at = page.firstIndex(where: { $0.id == expected }), !used.contains(at) {
                    used.insert(at)
                    confirmed[line.key] = expected
                    cursor = max(cursor, at + 1)
                }
                continue
            }
            guard !line.streaming, cursor < page.count else { continue }
            let candidates = (cursor..<page.count).filter { !used.contains($0) && same(line, page[$0]) }
            guard var at = candidates.first else { continue }
            if line.role == "user", n + 1 < pending.count, comparable(pending[n + 1]), pending[n + 1].role == "assistant",
               let paired = candidates.first(where: {
                   $0 + 1 < page.count && !used.contains($0 + 1) && same(pending[n + 1], page[$0 + 1])
               }) {
                at = paired
            }
            used.insert(at)
            confirmed[line.key] = page[at].id
            cursor = at + 1
        }
        return confirmed
    }

    private static func comparable(_ line: TranscriptLine) -> Bool {
        line.expectedID == nil && !line.streaming
    }

    /// Whether a stored message is this finished line.
    static func same(_ line: TranscriptLine, _ message: HistoryMessage) -> Bool {
        guard line.role == message.role, !line.streaming else { return false }
        let mine = normalised(line.text)
        if message.role == "user" {
            let typed = normalised(CatchUp.displayText(ofStoredUserMessage: message.content))
            guard mine == typed else { return false }
            guard mine.isEmpty else { return true }
            // Pictures alone: as many, and something to compare.
            let count = max(message.media.count, CatchUp.attachmentCount(ofStoredUserMessage: message.content))
            return line.imageCount > 0 && count == line.imageCount
        }
        let stored = normalised(message.content)
        guard !mine.isEmpty, !stored.isEmpty else { return false }
        if stored == mine { return true }
        if line.interrupted, stored.hasPrefix(mine) { return true }
        // The page cut a long reply: the shown one starts with it.
        return message.truncated && mine.hasPrefix(stored)
    }

    static func normalised(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// When a line typed here waits for history to confirm it.
public enum UserLineState {
    /// The row id of the line sent with `requestID`.
    public static func lineID(_ requestID: String) -> String { "u-" + requestID }

    /// A `command_response` for a message's request that means the gateway
    /// took it and stores it (queued behind the running turn, or folded
    /// into it). Any other answer stores no user message: a slash command,
    /// or an approval answered by text.
    public static func takenBy(command: String) -> Bool {
        command == "queued" || command == "steered"
    }
}
