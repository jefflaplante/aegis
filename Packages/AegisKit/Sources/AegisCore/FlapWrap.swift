import Foundation

// Laying a message out on a split-flap board: a port of vesta's
// `api.LayOut` (github.com/jefflaplante/vesta, internal/api/layout.go), so
// that a board under a compose field shows what the board would while the
// owner types. The vesta binary stays the judge: it lays the message out
// again when it is sent and refuses what does not fit. The two are held
// together by vesta's wrap vectors, a copy of which the tests load
// (Tests/AegisCoreTests/Fixtures/wrap_vectors.json).
//
// The rules, in order:
//
//  1. The two characters `\n` and a CR LF pair are a line break.
//  2. The text is split into paragraphs at line breaks. Each character
//     becomes one code: `{name}` and `{0}`..`{71}` escapes and `<3` are one
//     flap, letters are upper-cased, anything the board cannot show is a
//     blank.
//  3. When the text has a line break, a paragraph that fits the width is
//     kept as typed (its spaces too). Otherwise a paragraph is wrapped at
//     spaces, greedily; runs of spaces collapse; a word longer than the
//     width is cut at the width.
//  4. Empty lines at the end are dropped.
//  5. Lines beyond the height do not fit and are cut off.
//  6. Center puts each line in the middle of its row (the odd flap goes to
//     the right) and the block in the middle of the board (the odd row goes
//     to the bottom).

/// A message laid out for one board.
public struct FlapLayout: Equatable, Sendable {
    /// Always rows x cols character codes.
    public var cells: [[Int]]
    /// The flaps the message needs, spaces inside a line included, before
    /// anything is cut off.
    public var used: Int
    /// rows x cols.
    public var capacity: Int
    /// How many lines the message wraps to.
    public var lines: Int
    /// False when that is more than the board has; `cells` then holds the
    /// first lines only.
    public var fits: Bool

    public var rows: Int { cells.count }
    public var cols: Int { cells.first?.count ?? 0 }
}

public enum FlapAlign: String, Sendable, CaseIterable {
    case left, center
}

public enum FlapWrap {
    /// The size of a device's board: the small one is 3 by 15, the large
    /// one (and anything unknown) 6 by 22.
    public static func dimensions(device: String) -> (rows: Int, cols: Int) {
        device == FlapBoardSpec.Device.note.rawValue ? (3, 15) : (6, 22)
    }

    /// Wraps and aligns `text` for a device.
    public static func layOut(_ text: String, device: String, align: FlapAlign) -> FlapLayout {
        let size = dimensions(device: device)
        return layOut(text, rows: size.rows, cols: size.cols, align: align)
    }

    /// Wraps and aligns `text` for a board of a given size.
    public static func layOut(_ text: String, rows height: Int, cols width: Int, align: FlapAlign) -> FlapLayout {
        let text = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\\n", with: "\n")
        let explicit = text.contains("\n")

        var lines: [[Int]] = []
        for paragraph in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let codes = Self.codes(String(paragraph))
            if explicit, codes.count <= width {
                lines.append(codes)
            } else {
                lines.append(contentsOf: wrap(codes, width: width))
            }
        }
        while let last = lines.last, last.allSatisfy({ $0 == 0 }) { lines.removeLast() }

        var out = FlapLayout(
            cells: Array(repeating: Array(repeating: 0, count: width), count: height),
            used: lines.reduce(0) { $0 + $1.count }, capacity: height * width, lines: lines.count,
            fits: lines.count <= height)
        if lines.count > height { lines = Array(lines.prefix(height)) }
        let center = align == .center
        let top = center ? (height - lines.count) / 2 : 0
        for (index, line) in lines.enumerated() {
            let pad = center ? (width - line.count) / 2 : 0
            for (offset, code) in line.enumerated() where pad + offset < width {
                out.cells[top + index][pad + offset] = code
            }
        }
        return out
    }

    /// Wraps one paragraph at blanks. Always at least one line: an empty
    /// paragraph is an empty line.
    static func wrap(_ codes: [Int], width: Int) -> [[Int]] {
        var lines: [[Int]] = []
        var line: [Int] = []
        var index = 0
        while index < codes.count {
            if codes[index] == 0 {
                index += 1
                continue
            }
            var end = index
            while end < codes.count, codes[end] != 0 { end += 1 }
            var word = Array(codes[index..<end])
            index = end
            while word.count > width {
                if !line.isEmpty {
                    lines.append(line)
                    line = []
                }
                lines.append(Array(word.prefix(width)))
                word = Array(word.dropFirst(width))
            }
            if word.isEmpty { continue }
            if line.isEmpty {
                line = word
            } else if line.count + 1 + word.count <= width {
                line.append(0)
                line.append(contentsOf: word)
            } else {
                lines.append(line)
                line = word
            }
        }
        if !line.isEmpty || lines.isEmpty { lines.append(line) }
        return lines
    }

    /// One line as character codes, escapes read.
    public static func codes(_ line: String) -> [Int] {
        let scalars = Array(line.unicodeScalars)
        var codes: [Int] = []
        var index = 0
        while index < scalars.count {
            if scalars[index] == "{",
               let close = scalars[(index + 1)...].firstIndex(of: "}"), close > index + 1 {
                var content = String.UnicodeScalarView()
                content.append(contentsOf: scalars[(index + 1)..<close])
                if let code = escape(String(content)) {
                    codes.append(code)
                    index = close + 1
                    continue
                }
            }
            if scalars[index] == "<", index + 1 < scalars.count, scalars[index + 1] == "3" {
                codes.append(62)
                index += 2
                continue
            }
            codes.append(code(scalars[index]))
            index += 1
        }
        return codes
    }

    /// The code of what is written between braces: a number 0 to 71 or a
    /// name. Nil when it is neither, and the brace is then a character.
    static func escape(_ content: String) -> Int? {
        if !content.isEmpty, content.unicodeScalars.allSatisfy({ $0.value >= 48 && $0.value <= 57 }) {
            // More digits than any code has is out of range.
            guard content.unicodeScalars.count <= 9, let number = Int(content), number <= 71 else { return nil }
            return number
        }
        return names[content.lowercased()]
    }

    private static let names: [String: Int] = [
        "red": 63, "orange": 64, "yellow": 65, "green": 66, "blue": 67, "violet": 68, "white": 69,
        "black": 70, "filled": 71, "deg": 62, "<3": 62,
    ]

    private static let punctuation: [Unicode.Scalar: Int] = [
        " ": 0, "0": 36, "!": 37, "@": 38, "#": 39, "$": 40, "(": 41, ")": 42, "*": 43, "-": 44, "+": 46,
        "&": 47, "=": 48, ";": 49, ":": 50, "'": 52, "\"": 53, "%": 54, ",": 55, ".": 56, "/": 59, "?": 60,
        "\u{00B0}": 62,
    ]

    /// One character's code; what the board cannot show is a blank.
    static func code(_ scalar: Unicode.Scalar) -> Int {
        switch scalar.value {
        case 65...90: return Int(scalar.value) - 64 // A-Z
        case 97...122: return Int(scalar.value) - 96 // a-z
        case 49...57: return Int(scalar.value) - 49 + 27 // 1-9
        // The two letters outside ASCII whose capital is an ASCII letter:
        // a dotless i and a long s.
        case 0x131: return 9
        case 0x17F: return 19
        default: return punctuation[scalar] ?? 0
        }
    }
}
