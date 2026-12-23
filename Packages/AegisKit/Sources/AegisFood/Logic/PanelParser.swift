import CoreGraphics
import Foundation

// A Supplement Facts panel from the text a photo was read as. This makes
// rows of it: a name, an amount with its unit, the form. What a row means
// (which nutrient, how IU convert) is fuel's to say, so there is one set of
// rules for it. Nothing here guesses: what does not read cleanly is marked
// for the owner to look at beside the label.

/// One row of a label, as fuel's `supplement_label` takes it.
public struct LabelRow: Codable, Equatable, Sendable {
    public var name: String
    /// Nil when the row gives only a share of the daily value.
    public var amount: Double?
    public var unit: String?
    /// What the label says after "as" or "from".
    public var form: String?
    /// "Less than" the amount.
    public var below: Bool?
    /// How far it is indented: a part of the row above it.
    public var depth: Int?

    public init(name: String, amount: Double? = nil, unit: String? = nil, form: String? = nil, below: Bool? = nil, depth: Int? = nil) {
        self.name = name
        self.amount = amount
        self.unit = unit
        self.form = form
        self.below = below
        self.depth = depth
    }
}

/// A piece of text on the photo: the ends of its middle line, from the top
/// left, in units of the photo's width.
public struct ReadText: Equatable, Sendable {
    public var text: String
    /// 0 to 1, as the reader gives it.
    public var confidence: Double
    public var left: CGPoint
    public var right: CGPoint
    public var height: Double

    public init(_ text: String, confidence: Double = 1, left: CGPoint, right: CGPoint, height: Double) {
        self.text = text
        self.confidence = confidence
        self.left = left
        self.right = right
        self.height = height
    }
}

public struct Panel: Equatable, Sendable {
    public struct Line: Equatable, Sendable {
        public var row: LabelRow
        /// Why the owner should compare it with the label.
        public var doubt: String?
    }

    public var servingLabel: String?
    public var servingUnits: Double?
    public var lines: [Line] = []
    /// Text inside the panel that is no row: shown, so nothing is dropped
    /// without a word.
    public var unread: [String] = []

    public var rows: [LabelRow] { lines.map(\.row) }
}

public enum PanelParser {
    /// Below this the reader itself is unsure of the text.
    static let sure = 0.6

    public static func parse(_ texts: [ReadText]) -> Panel {
        var panel = Panel()
        var rows = Self.rows(texts)
        // The panel starts at its own heading when the photo shows it.
        if let start = rows.firstIndex(where: { has($0.text, "supplement facts|nutrition facts|serving size|amount per") }) {
            rows.removeFirst(start)
        }
        if let end = rows.firstIndex(where: { has($0.text, ending) }) { rows.removeSubrange(end...) }

        /// Where the last row that stands on its own begins.
        var margin: Double?
        var i = 0
        while i < rows.count {
            var row = rows[i]
            i += 1
            if let serving = match(#"serving size:?\s*(.+)$"#, row.text)?[1] {
                (panel.servingLabel, panel.servingUnits) = Self.serving(serving)
                continue
            }
            if has(row.text, heading) { continue }
            // A form that runs on to the next line.
            var taken = 0
            while taken < 2, i < rows.count, unclosed(row.name), !has(rows[i].text, heading) {
                row.name += " " + rows[i].name
                row.tail += " " + rows[i].tail
                row.confidence = min(row.confidence, rows[i].confidence)
                i += 1
                taken += 1
            }
            // A form on a line of its own belongs to the row above it.
            if let form = match(#"^[(\[]\s*(?:as|from)\s+(.+?)[)\]]?$"#, row.text)?[1], !panel.lines.isEmpty,
                panel.lines[panel.lines.count - 1].row.form == nil
            {
                panel.lines[panel.lines.count - 1].row.form = form
                continue
            }
            guard let read = Self.read(row) else {
                if row.text.contains(where: \.isLetter) { panel.unread.append(row.text) }
                continue
            }
            var line = read.line
            if let m = margin, row.x > m + 0.7 * row.height {
                line.row.depth = 1
            } else {
                margin = row.x
            }
            panel.lines.append(line)
            if var part = read.part {
                part.row.depth = (line.row.depth ?? 0) + 1
                panel.lines.append(part)
            }
        }
        return panel
    }

    // MARK: Rows

    struct Row {
        /// The piece furthest left, and the rest.
        var name: String
        var tail: String
        var x: Double
        var y: Double
        var height: Double
        var confidence: Double
        var text: String { (name + " " + tail).trimmingCharacters(in: .whitespaces) }
    }

    /// Puts the pieces of text back into the rows they were printed in: a
    /// panel is a table, and the reader gives each cell by itself. A photo
    /// held at a slant is turned level first.
    static func rows(_ texts: [ReadText]) -> [Row] {
        let slopes = texts.filter { $0.right.x - $0.left.x > 0.1 }
            .map { Double($0.right.y - $0.left.y) / Double($0.right.x - $0.left.x) }.sorted()
        let slope = slopes.isEmpty ? 0 : slopes[slopes.count / 2]
        typealias Piece = (text: String, x: Double, y: Double, height: Double, confidence: Double)
        // In steps, with their types written out: as one expression, older
        // compilers (GitHub's) give up on it.
        let level: [Piece] = texts.map { (t: ReadText) -> Piece in
            let x: Double = Double(t.left.x) + slope * Double(t.left.y)
            let midX: Double = Double(t.left.x + t.right.x) / 2
            let midY: Double = Double(t.left.y + t.right.y) / 2
            return (text: tidy(t.text), x: x, y: midY - slope * midX, height: t.height, confidence: t.confidence)
        }
        let pieces: [Piece] = level.filter { !$0.text.isEmpty }.sorted { $0.y < $1.y }
        var groups: [[Piece]] = []
        for piece in pieces {
            if let last = groups.last, let first = last.first, abs(piece.y - first.y) < 0.5 * min(piece.height, first.height) {
                groups[groups.count - 1].append(piece)
            } else {
                groups.append([piece])
            }
        }
        return groups.map { group in
            let g = group.sorted { $0.x < $1.x }
            return Row(
                name: g[0].text, tail: g.dropFirst().map(\.text).joined(separator: " "), x: g[0].x, y: g[0].y, height: g[0].height,
                confidence: g.map(\.confidence).min() ?? 0)
        }
    }

    // MARK: One row

    private static let ending = "^(other|inactive|non-medicinal) ingredients|^ingredients:|percent daily value|daily values? (are|is)? ?(based|not established)|^directions|^suggested use|^warning"
    private static let heading = "supplement facts|nutrition facts|servings? per|amount per|^%? ?(daily value|dv)|^per serving"
    private static let units: Set<String> = ["mcg", "ug", "mg", "g", "iu", "kcal", "cal", "ml", "cfu", "meq", "billion", "million"]
    private static let number = #"(\d{1,3}(?:,\d{3})+(?:\.\d+)?|\d*\.\d+|\d+)"#

    static func read(_ row: Row) -> (line: Panel.Line, part: Panel.Line?)? {
        var doubts: [String] = []
        if row.confidence < sure { doubts.append("This line was hard to read.") }
        var text = row.text
        var form: String?
        var iu: Double?
        var part: Panel.Line?
        for group in groups(text) {
            let inside = String(group.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
            if let m = match(#"^(?:as|from)\s+(.+)$"#, inside) {
                form = form ?? m[1]
            } else if let m = match("^" + number + #"\s*[il1]u$"#, inside) {
                iu = value(m[1])
            } else if let m = match("^" + number + #"\s*(m[ceg][gq]|ug)\s+(folic acid|retinol)$"#, inside) {
                part = Panel.Line(row: LabelRow(name: m[3], amount: value(m[1]), unit: "mcg"), doubt: doubts.first)
            } else {
                continue
            }
            text = text.replacingOccurrences(of: group, with: " ")
        }
        // The last amount on the row is the one of the nutrient: a number
        // earlier in it belongs to the name ("Omega-3", "B12 1000").
        let pattern = #"(<|less than)?\s*"# + number + #"\s*([a-zµ]+)\b((?:\s+(?:cfu|dfe|rae|ne|re)\b)?)"#
        let amounts = matches(pattern, text)
        let percent = has(text, #"\d\s*%"#)
        var name = text
        var out = LabelRow(name: "")
        if let m = amounts.last(where: { units.contains(unit($0.groups[3]).unit.lowercased()) }) ?? amounts.last(where: { _ in !percent }), m.range.lowerBound > text.startIndex {
            let read = unit(m.groups[3])
            name = String(text[..<m.range.lowerBound])
            out.amount = value(m.groups[2])
            out.unit = (read.unit + m.groups[4]).trimmingCharacters(in: .whitespaces)
            if !m.groups[1].isEmpty { out.below = true }
            if read.guessed { doubts.append("The unit reads \"\(m.groups[3])\", taken as \(read.unit).") }
            if !units.contains(read.unit.lowercased()) { doubts.append("\"\(m.groups[3])\" is no unit this app knows.") }
        } else if let m = match(#"^calories\D*"# + number, text) {
            name = "Calories"
            out.amount = value(m[1])
            out.unit = "kcal"
        } else if let iu {
            out.amount = iu
            out.unit = "IU"
        } else if percent, let cut = text.range(of: #"\s*<?\s*\d[\d,.]*\s*%"#, options: .regularExpression) {
            name = String(text[..<cut.lowerBound])
            doubts.append("Only a share of the daily value was read, and no amount.")
        } else {
            return nil
        }
        name = name.trimmingCharacters(in: CharacterSet(charactersIn: " .,:;-–—•·*†‡"))
        guard name.contains(where: \.isLetter) else { return nil }
        out.name = name
        out.form = form
        // Vitamin D is printed both ways: a misread digit shows.
        if let iu, let amount = out.amount, out.unit == "mcg", has(name, "vitamin d"), abs(amount * 40 - iu) > 0.05 * iu {
            doubts.append("\(plain(amount)) mcg and \(plain(iu)) IU do not agree.")
        }
        return (Panel.Line(row: out, doubt: doubts.isEmpty ? nil : doubts.joined(separator: " ")), part)
    }

    /// "2 Capsules" is 2 of them; "1 scoop (5 g)" is 1.
    static func serving(_ text: String) -> (String?, Double?) {
        let words = (text.range(of: #"\s*servings? per"#, options: [.regularExpression, .caseInsensitive]).map { String(text[..<$0.lowerBound]) } ?? text)
            .trimmingCharacters(in: .whitespaces).lowercased()
        guard !words.isEmpty else { return (nil, nil) }
        return (String(words.prefix(60)), match("^" + number, words).flatMap { value($0[1]) }.flatMap { $0 > 0 && $0 <= 1000 ? $0 : nil })
    }

    /// A unit as printed, and whether it had to be put right: the reader
    /// takes "mcg" for "mcq" or "meg", and "IU" for "lU".
    private static func unit(_ text: String) -> (unit: String, guessed: Bool) {
        switch text.lowercased() {
        case "mcg", "µg", "ug": return ("mcg", false)
        case "mcq", "meg", "mog": return ("mcg", true)
        case "rng", "mq": return ("mg", true)
        case "iu": return ("IU", false)
        case "lu": return ("IU", true)
        case let u: return (units.contains(u) ? u : text, false)
        }
    }

    // MARK: Text

    private static func tidy(_ text: String) -> String {
        text.replacingOccurrences(of: "μ", with: "µ").replacingOccurrences(of: "[†‡§*]+", with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }

    private static func value(_ text: String) -> Double? { Double(text.replacingOccurrences(of: ",", with: "")) }
    private static func plain(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(v) }

    private static func unclosed(_ text: String) -> Bool {
        text.filter { "([".contains($0) }.count > text.filter { ")]".contains($0) }.count
    }

    private static func groups(_ text: String) -> [String] { matches(#"[(\[][^()\[\]]*[)\]]"#, text).map(\.groups[0]) }

    private static func has(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static func match(_ pattern: String, _ text: String) -> [String]? { matches(pattern, text).first?.groups }

    private static func matches(_ pattern: String, _ text: String) -> [(groups: [String], range: Range<String.Index>)] {
        guard let expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        return expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { m in
            guard let whole = Range(m.range, in: text) else { return nil }
            return ((0..<m.numberOfRanges).map { Range(m.range(at: $0), in: text).map { String(text[$0]) } ?? "" }, whole)
        }
    }
}
