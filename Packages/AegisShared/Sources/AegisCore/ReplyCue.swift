import Foundation

/// What the app does when the assistant finishes a reply: which kind of
/// reply it was, and the short sounds for each.
public enum ReplyCue {
    public enum Kind: String, Equatable, Sendable {
        /// The assistant said something.
        case reply
        /// The assistant ended by asking the user something.
        case question
    }

    /// Whether a reply ends by asking for input.
    ///
    /// For a gateway that does not say, this reads the text: the reply's last
    /// line (code blocks aside) ends with a question, or asks one and adds
    /// a short remark after it ("Want me to merge it? It is green."). A
    /// question in the middle of a long answer does not count: the user is
    /// not being waited on.
    /// The kind of a reply: what the gateway says when it says (the
    /// assistant marks a reply that waits on the user), and otherwise a
    /// reading of the text.
    public static func kind(of reply: String, awaitingUser: Bool?) -> Kind {
        if let awaitingUser { return awaitingUser ? .question : .reply }
        return kind(of: reply)
    }

    public static func kind(of reply: String) -> Kind {
        guard let line = lastLine(of: reply) else { return .reply }
        let trailing = CharacterSet(charactersIn: "*_`~\"')]\u{201D}\u{2019} \t").union(.symbols).union(.nonBaseCharacters)
        let end = line.unicodeScalars.reversed().drop { trailing.contains($0) }
        if end.first == Unicode.Scalar("?") { return .question }
        guard let mark = line.lastIndex(of: "?") else { return .reply }
        let after = line[line.index(after: mark)...]
        let sentences = after.filter { ".!\u{2026}".contains($0) }.count
        return after.count <= 120 && sentences <= 1 ? .question : .reply
    }

    /// The last line with words on it, outside fenced code.
    static func lastLine(of reply: String) -> String? {
        var inCode = false
        var last: String?
        for raw in reply.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") || line.hasPrefix("~~~") {
                inCode.toggle()
                continue
            }
            if !inCode, line.contains(where: \.isLetter) { last = line }
        }
        return last
    }

    // MARK: Sound

    /// One note of a cue.
    public struct Note: Equatable, Sendable {
        public var frequency: Double
        public var seconds: Double
        public init(_ frequency: Double, _ seconds: Double) {
            self.frequency = frequency
            self.seconds = seconds
        }
    }

    /// A reply is one soft note; a question is two rising ones.
    public static func notes(for kind: Kind) -> [Note] {
        switch kind {
        case .reply: return [Note(880, 0.12)]
        case .question: return [Note(660, 0.11), Note(990, 0.16)]
        }
    }

    /// The cue as a small WAV file (16-bit mono), made here so the app
    /// ships no sound files. Quiet on purpose, with each note faded in and
    /// out so it does not click.
    public static func wav(for kind: Kind, sampleRate: Int = 22_050) -> Data {
        wav(notes(for: kind), sampleRate: sampleRate)
    }

    /// The same for any notes (the focus timer's end).
    public static func wav(_ notes: [Note], sampleRate: Int = 22_050) -> Data {
        var samples: [Int16] = []
        for note in notes {
            let count = Int(note.seconds * Double(sampleRate))
            let fade = max(1, Int(0.012 * Double(sampleRate)))
            for n in 0..<count {
                let envelope = min(1, Double(n) / Double(fade), Double(count - 1 - n) / Double(fade))
                let value = sin(2 * .pi * note.frequency * Double(n) / Double(sampleRate))
                samples.append(Int16(value * envelope * 0.22 * Double(Int16.max)))
            }
        }
        var data = Data()
        func put<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let bytes = UInt32(samples.count * 2)
        data.append(contentsOf: Array("RIFF".utf8)); put(36 + bytes)
        data.append(contentsOf: Array("WAVEfmt ".utf8)); put(UInt32(16)); put(UInt16(1)); put(UInt16(1))
        put(UInt32(sampleRate)); put(UInt32(sampleRate * 2)); put(UInt16(2)); put(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); put(bytes)
        for sample in samples { put(sample) }
        return data
    }
}
