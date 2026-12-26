import Foundation

/// Brings a transcript on screen up to date with what the gateway stored
/// while the app was not connected.
///
/// A turn keeps running on the gateway when the connection drops, and its
/// reply is stored in the session. The app may be showing the question
/// with no answer, or half an answer that stopped arriving. Given what is
/// on screen and the session's stored messages, this works out what to
/// change: which half-received replies to complete and which messages to
/// add.
public enum CatchUp {
    public struct Line: Equatable, Sendable {
        public var role: String // "user" or "assistant"
        public var text: String

        public init(role: String, text: String) {
            self.role = role
            self.text = text
        }
    }

    public struct Result: Equatable, Sendable {
        /// Lines on screen (by index into `local`) whose text is replaced:
        /// a reply that was cut off, now whole.
        public var replace: [Int: String] = [:]
        /// Messages to add at the end, in order.
        public var append: [Line] = []

        public var isEmpty: Bool { replace.isEmpty && append.isEmpty }
    }

    /// - Parameters:
    ///   - local: the user and assistant lines on screen, oldest first.
    ///   - history: the session's stored user and assistant messages,
    ///     oldest first.
    ///
    /// The two are lined up on the last thing the user said that both
    /// have. Nothing is changed when no such message exists (the stored
    /// history does not reach back that far, or the transcript is of a
    /// different session), and nothing before that message is touched.
    public static func merge(local: [Line], history: [Line]) -> Result {
        var result = Result()
        guard !local.isEmpty, !history.isEmpty else { return result }

        // The last user line on screen that the history also has. A few
        // tries: a slash command or a message with pictures is on screen
        // but stored differently or not at all.
        var anchor: (local: Int, history: Int)?
        var tried = 0
        for index in local.indices.reversed() where local[index].role == "user" {
            if let match = history.lastIndex(where: { $0.role == "user" && same($0.text, local[index].text) }) {
                anchor = (index, match)
                break
            }
            tried += 1
            if tried >= 8 { break }
        }
        guard let anchor else { return result }

        var pending = Array(local.indices.suffix(from: anchor.local + 1))
        for message in history.suffix(from: anchor.history + 1) {
            // Already on screen, whole.
            if let at = pending.firstIndex(where: { local[$0].role == message.role && same(local[$0].text, message.text) }) {
                pending.remove(at: at)
                continue
            }
            // On screen, cut off: the stored reply starts with it.
            if message.role == "assistant",
               let at = pending.firstIndex(where: {
                   local[$0].role == "assistant" && isBeginning(local[$0].text, of: message.text)
               }) {
                result.replace[pending[at]] = message.text
                pending.remove(at: at)
                continue
            }
            result.append.append(message)
        }
        return result
    }

    /// A stored user message as the person wrote it. The gateway stores a
    /// message that came with pictures as "[Photo] <text>" (or "[Sent a
    /// photo]" when there was no text) followed by one "[Attached image:
    /// ...]" line per picture; a transcript shows what was typed.
    public static func displayText(ofStoredUserMessage stored: String) -> String {
        var lines = stored.components(separatedBy: "\n")
        while let last = lines.last,
              last.hasPrefix("[Attached image:") || last.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.removeLast()
        }
        var text = lines.joined(separator: "\n")
        if text.hasPrefix("[Photo] ") {
            text = String(text.dropFirst("[Photo] ".count))
        } else if text == "[Sent a photo]" || text == "[Photo]" {
            text = ""
        } else {
            // Not a message with pictures: leave it exactly as stored.
            return stored
        }
        return text
    }

    /// How many pictures a stored user message came with.
    public static func attachmentCount(ofStoredUserMessage stored: String) -> Int {
        stored.components(separatedBy: "\n").filter { $0.hasPrefix("[Attached image:") }.count
    }

    private static func same(_ a: String, _ b: String) -> Bool {
        a.trimmingCharacters(in: .whitespacesAndNewlines) == b.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isBeginning(_ part: String, of whole: String) -> Bool {
        let part = part.trimmingCharacters(in: .whitespacesAndNewlines)
        return !part.isEmpty && whole.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(part)
    }
}
