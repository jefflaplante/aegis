import Foundation

/// Finding the wake phrase ("Hey Jules") in what the recognizer heard.
///
/// Matching is on words, not characters, and is a little forgiving, because
/// a speech recognizer spells names its own way: the greeting may come back
/// as "hay" or "hi", and a name may be one letter off. Anything further off
/// than that needs an alternate phrase in settings.
public enum WakeWord {
    /// The phrases to listen for. `custom` is the user's own setting, one
    /// or more phrases separated by commas; when it is empty the phrase is
    /// "Hey" plus the assistant's name as the gateway reports it.
    public static func phrases(custom: String, assistantName: String) -> [String] {
        let own = custom.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !words($0).isEmpty }
        if !own.isEmpty { return own }
        let name = assistantName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words(name).isEmpty else { return [] }
        return ["Hey \(name)"]
    }

    /// A phrase as it should be shown ("Hey Jules").
    public static func display(custom: String, assistantName: String) -> String? {
        phrases(custom: custom, assistantName: assistantName).first
    }

    /// Lowercased words with punctuation removed ("Hey, Jules!" -> hey, jules).
    static func words(_ text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace }).compactMap { raw in
            let word = String(raw.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
            return word.isEmpty ? nil : word
        }
    }

    private static let greetings: Set<String> = ["hey", "hay", "hi", "ok", "okay"]

    static func sameWord(_ heard: String, _ wanted: String, first: Bool) -> Bool {
        if heard == wanted { return true }
        // "Hey" is routinely heard as another short greeting.
        if first, greetings.contains(wanted), greetings.contains(heard) { return true }
        // A name of four letters or more may be one edit away.
        if wanted.count >= 4, abs(heard.count - wanted.count) <= 1, editDistance(heard, wanted) <= 1 { return true }
        return false
    }

    static func editDistance(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        if x.isEmpty { return y.count }
        if y.isEmpty { return x.count }
        var previous = Array(0...y.count)
        for i in 1...x.count {
            var current = [i] + Array(repeating: 0, count: y.count)
            for j in 1...y.count {
                let cost = x[i - 1] == y[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
            }
            previous = current
        }
        return previous[y.count]
    }

    /// What was said after the wake phrase, or nil when the phrase is not in
    /// `transcript`. The last occurrence wins, so repeating the phrase
    /// starts the request over. An empty string means the phrase was heard
    /// and nothing has followed it yet.
    public static func command(in transcript: String, phrases: [String]) -> String? {
        // Keep the original words for the result, the cleaned ones to match.
        var original: [String] = []
        var cleaned: [String] = []
        for raw in transcript.split(whereSeparator: { $0.isWhitespace }) {
            let word = String(raw.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
            guard !word.isEmpty else { continue }
            original.append(String(raw))
            cleaned.append(word)
        }

        var bestEnd: Int?
        for phrase in phrases {
            let wanted = words(phrase)
            guard !wanted.isEmpty, wanted.count <= cleaned.count else { continue }
            for start in 0...(cleaned.count - wanted.count) {
                let matches = wanted.indices.allSatisfy { offset in
                    sameWord(cleaned[start + offset], wanted[offset], first: offset == 0)
                }
                if matches { bestEnd = max(bestEnd ?? 0, start + wanted.count) }
            }
        }
        guard let end = bestEnd else { return nil }
        return original[end...].joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " ,.;:!?"))
    }
}
