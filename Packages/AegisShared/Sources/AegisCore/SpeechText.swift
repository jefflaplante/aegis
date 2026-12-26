import Foundation

public enum SpeechText {
    /// Turns a chat reply into something worth saying aloud: code blocks
    /// are skipped, markup and link targets are dropped, and long replies
    /// are cut at a sentence boundary.
    public static func speakable(_ markdown: String, maxCharacters: Int = 1200) -> String {
        var lines: [String] = []
        var inFence = false
        var skippedCode = false
        for line in markdown.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                inFence.toggle()
                if inFence, !skippedCode {
                    lines.append("Code is on screen.")
                    skippedCode = true
                }
                continue
            }
            if inFence || trimmed.isEmpty { continue }
            if trimmed.hasPrefix("|") { continue } // table rows read badly
            lines.append(stripInline(trimmed))
        }
        let text = lines.joined(separator: " ")
        return truncate(text, to: maxCharacters)
    }

    private static func stripInline(_ line: String) -> String {
        var s = line
        // [label](target) -> label
        while let open = s.range(of: "]("), let close = s.range(of: ")", range: open.upperBound..<s.endIndex) {
            s.removeSubrange(open.lowerBound..<close.upperBound)
        }
        s = s.replacingOccurrences(of: "[", with: "")
        while let first = s.first, "#>-*+ ".contains(first) { s.removeFirst() }
        for mark in ["**", "__", "`", "*"] {
            s = s.replacingOccurrences(of: mark, with: "")
        }
        return s
    }

    private static func truncate(_ text: String, to limit: Int) -> String {
        guard text.count > limit else { return text }
        let head = String(text.prefix(limit))
        if let stop = head.lastIndex(where: { ".!?".contains($0) }) {
            return String(head[...stop]) + " The rest is on screen."
        }
        return head + "… The rest is on screen."
    }
}
