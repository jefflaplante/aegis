import Foundation

/// Cuts a reply into pieces to synthesize one at a time, so speech starts
/// after the first sentence is ready instead of after the whole reply.
public enum SpeechSegments {
    /// - `first`: the first piece is kept this short (one sentence when
    ///   possible) so that sound starts quickly.
    /// - `target`: later pieces gather sentences up to about this length,
    ///   which keeps the number of requests down and the prosody natural.
    /// - `limit`: no piece is longer than this; a longer sentence is cut at
    ///   a comma or a space.
    public static func split(_ text: String, first: Int = 120, target: Int = 260, limit: Int = 420) -> [String] {
        let sentences = sentences(in: text).flatMap { hardWrap($0, limit: max(40, limit)) }
        var out: [String] = []
        var current = ""
        for sentence in sentences {
            // A merged piece never exceeds the limit either.
            let goal = min(out.isEmpty ? first : target, max(40, limit))
            if current.isEmpty {
                current = sentence
            } else if current.count + 1 + sentence.count <= goal {
                current += " " + sentence
            } else {
                out.append(current)
                current = sentence
            }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    /// Sentences end at . ! ? followed by a space or the end. A period
    /// between digits ("2.4") or after a single capital ("J. Smith") does
    /// not end one.
    static func sentences(in text: String) -> [String] {
        let characters = Array(text.replacingOccurrences(of: "\n", with: " "))
        var out: [String] = []
        var start = 0
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if ".!?".contains(character) {
                // Take a run of closing punctuation and quotes with it.
                var end = index
                while end + 1 < characters.count, ".!?\"')”’".contains(characters[end + 1]) { end += 1 }
                let atEnd = end + 1 >= characters.count
                let beforeSpace = !atEnd && characters[end + 1] == " "
                var breaks = atEnd || beforeSpace
                if breaks, character == ".", index > 0 {
                    let previous = characters[index - 1]
                    let before = index > 1 ? characters[index - 2] : " "
                    // "J. Smith", "e.g. this"
                    if previous.isLetter, previous.isUppercase, before == " " || index == 1 { breaks = atEnd }
                }
                if breaks {
                    let piece = String(characters[start...end]).trimmingCharacters(in: .whitespaces)
                    if !piece.isEmpty { out.append(piece) }
                    start = end + 1
                }
                index = end + 1
                continue
            }
            index += 1
        }
        if start < characters.count {
            let rest = String(characters[start...]).trimmingCharacters(in: .whitespaces)
            if !rest.isEmpty { out.append(rest) }
        }
        return out
    }

    /// Cuts a sentence longer than `limit` at the last comma, semicolon or
    /// space before the limit.
    static func hardWrap(_ sentence: String, limit: Int) -> [String] {
        var rest = Substring(sentence)
        var out: [String] = []
        while rest.count > limit {
            let window = rest.prefix(limit)
            let cut = window.lastIndex(where: { ",;:".contains($0) }).map { window.index(after: $0) }
                ?? window.lastIndex(of: " ")
                ?? window.endIndex
            // A cut right at the start would loop forever.
            let safeCut = cut > rest.startIndex ? cut : window.endIndex
            let piece = rest[..<safeCut].trimmingCharacters(in: .whitespaces)
            if !piece.isEmpty { out.append(piece) }
            rest = rest[safeCut...]
        }
        let tail = rest.trimmingCharacters(in: .whitespaces)
        if !tail.isEmpty { out.append(tail) }
        return out
    }
}
