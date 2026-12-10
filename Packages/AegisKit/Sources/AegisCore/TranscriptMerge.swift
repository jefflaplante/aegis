import Foundation

/// A line of a transcript as paged history sees it.
public struct TranscriptLine: Equatable, Sendable {
    public enum Origin: Equatable, Sendable {
        /// A stored message the gateway named (`messageID`).
        case stored
        /// Sent or streamed on this device and not yet seen stored: kept
        /// after the stored lines until history confirms it.
        case pending
        /// Anything else (a notice, a fault, a line from before paged
        /// history): kept between pages, dropped when a page replaces the
        /// transcript.
        case other
    }

    /// The line's own id on this device.
    public var key: String
    public var origin: Origin
    public var messageID: String?
    /// "user", "assistant", or anything else for other lines.
    public var role: String
    public var text: String

    public init(key: String, origin: Origin, messageID: String? = nil, role: String, text: String) {
        self.key = key
        self.origin = origin
        self.messageID = messageID
        self.role = role
        self.text = text
    }

    /// The line for a stored message.
    public static func stored(_ message: HistoryMessage) -> TranscriptLine {
        TranscriptLine(key: "m:" + message.id, origin: .stored, messageID: message.id, role: message.role, text: message.content)
    }
}

/// How a page of history joins what a thread shows, without a line twice:
/// a stored message already shown (by id) is not added again, and one this
/// device sent or streamed itself (by role and text) is confirmed in place
/// rather than shown a second time.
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
    }

    /// The newest page (or a reset) replaces what is shown. Lines sent or
    /// streamed here that the page does not have stay after it.
    public static func replace(_ local: [TranscriptLine], with page: [HistoryMessage]) -> Result {
        var lines = page.map(TranscriptLine.stored)
        var confirmed: [String: String] = [:]
        var used = Set<Int>()
        var pending: [TranscriptLine] = []
        for line in local where line.origin == .pending {
            if let match = matching(line, in: page, skipping: used) {
                used.insert(match)
                confirmed[line.key] = page[match].id
            } else {
                pending.append(line)
            }
        }
        lines += pending
        return bounded(lines, confirmed: confirmed)
    }

    /// An older page goes before what is shown; messages already shown are
    /// not repeated.
    public static func prepend(_ local: [TranscriptLine], with page: [HistoryMessage]) -> Result {
        let shown = Set(local.compactMap(\.messageID))
        let older = page.filter { !shown.contains($0.id) }.map(TranscriptLine.stored)
        return bounded(older + local, confirmed: [:], limit: maxScrolledLines)
    }

    /// What was written since goes after the stored lines: a message shown
    /// already is skipped, one that is a line sent or streamed here confirms
    /// it in place, any other goes before the lines still pending.
    public static func append(_ local: [TranscriptLine], with page: [HistoryMessage]) -> Result {
        var lines = local
        var confirmed: [String: String] = [:]
        var shown = Set(local.compactMap(\.messageID))
        for message in page where !shown.contains(message.id) {
            shown.insert(message.id)
            if let index = lines.firstIndex(where: { $0.origin == .pending && same($0, message) }) {
                confirmed[lines[index].key] = message.id
                lines[index].origin = .stored
                lines[index].messageID = message.id
                lines[index].text = message.content
                continue
            }
            let at = lines.firstIndex(where: { $0.origin == .pending }) ?? lines.endIndex
            lines.insert(.stored(message), at: at)
        }
        return bounded(lines, confirmed: confirmed)
    }

    /// Whether a stored message is the line sent or streamed here: the same
    /// role and text (a user message as typed, an assistant reply whole or
    /// the start of it while it streamed).
    static func same(_ line: TranscriptLine, _ message: HistoryMessage) -> Bool {
        guard line.role == message.role else { return false }
        let mine = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if message.role == "user" {
            let typed = CatchUp.displayText(ofStoredUserMessage: message.content)
            return mine == typed.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let stored = message.content.trimmingCharacters(in: .whitespacesAndNewlines)
        return !mine.isEmpty && (stored == mine || stored.hasPrefix(mine))
    }

    private static func matching(_ line: TranscriptLine, in page: [HistoryMessage], skipping used: Set<Int>) -> Int? {
        page.indices.first { !used.contains($0) && same(line, page[$0]) }
    }

    /// Lines past the limit are dropped from the front (the oldest).
    private static func bounded(_ lines: [TranscriptLine], confirmed: [String: String], limit: Int = maxLines) -> Result {
        guard lines.count > limit else { return Result(lines: lines, confirmed: confirmed, trimmed: false) }
        return Result(lines: Array(lines.suffix(limit)), confirmed: confirmed, trimmed: true)
    }
}
