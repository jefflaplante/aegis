import Foundation

/// One absolute drawing command produced from an SVG-style path string.
public enum PathCommand: Equatable, Sendable {
    case move(x: Double, y: Double)
    case line(x: Double, y: Double)
    case quad(cx: Double, cy: Double, x: Double, y: Double)
    case cubic(c1x: Double, c1y: Double, c2x: Double, c2y: Double, x: Double, y: Double)
    case close
}

/// Parses the subset of SVG path data that `path` nodes may use:
/// M L H V C Q Z, absolute or relative. Anything else (arcs, smooth
/// curves) stops parsing at that point and keeps what came before, so a
/// malformed path draws partially instead of crashing or drawing garbage.
public enum PathParser {
    public static func parse(_ d: String) -> [PathCommand] {
        var out: [PathCommand] = []
        var scanner = Cursor(d)
        var current = (x: 0.0, y: 0.0)
        var start = (x: 0.0, y: 0.0)
        var command: Character?

        func point(_ x: Double, _ y: Double, relative: Bool) -> (x: Double, y: Double) {
            relative ? (current.x + x, current.y + y) : (x, y)
        }

        while true {
            scanner.skipSeparators()
            if let letter = scanner.letter() {
                command = letter
                if letter == "Z" || letter == "z" {
                    out.append(.close)
                    current = start
                    command = nil
                    continue
                }
            } else if scanner.isAtEnd {
                break
            }
            guard let cmd = command else { break }
            let relative = cmd.isLowercase

            switch cmd {
            case "M", "m":
                guard let x = scanner.number(), let y = scanner.number() else { return out }
                current = point(x, y, relative: relative)
                start = current
                out.append(.move(x: current.x, y: current.y))
                // Further coordinate pairs after a move are implicit lines.
                command = relative ? "l" : "L"
            case "L", "l":
                guard let x = scanner.number(), let y = scanner.number() else { return out }
                current = point(x, y, relative: relative)
                out.append(.line(x: current.x, y: current.y))
            case "H", "h":
                guard let x = scanner.number() else { return out }
                current.x = relative ? current.x + x : x
                out.append(.line(x: current.x, y: current.y))
            case "V", "v":
                guard let y = scanner.number() else { return out }
                current.y = relative ? current.y + y : y
                out.append(.line(x: current.x, y: current.y))
            case "Q", "q":
                guard let cx = scanner.number(), let cy = scanner.number(),
                      let x = scanner.number(), let y = scanner.number() else { return out }
                let c = point(cx, cy, relative: relative)
                let end = point(x, y, relative: relative)
                out.append(.quad(cx: c.x, cy: c.y, x: end.x, y: end.y))
                current = end
            case "C", "c":
                guard let c1x = scanner.number(), let c1y = scanner.number(),
                      let c2x = scanner.number(), let c2y = scanner.number(),
                      let x = scanner.number(), let y = scanner.number() else { return out }
                let c1 = point(c1x, c1y, relative: relative)
                let c2 = point(c2x, c2y, relative: relative)
                let end = point(x, y, relative: relative)
                out.append(.cubic(c1x: c1.x, c1y: c1.y, c2x: c2.x, c2y: c2.y, x: end.x, y: end.y))
                current = end
            default:
                return out
            }
        }
        return out
    }

    /// Minimal character scanner; Foundation's Scanner differs across
    /// platforms in how it treats signs and exponents.
    private struct Cursor {
        private let chars: [Character]
        private var index = 0

        init(_ text: String) { chars = Array(text) }

        var isAtEnd: Bool { index >= chars.count }

        mutating func skipSeparators() {
            while index < chars.count, chars[index] == "," || chars[index].isWhitespace { index += 1 }
        }

        mutating func letter() -> Character? {
            guard index < chars.count, chars[index].isLetter, chars[index] != "e", chars[index] != "E" else { return nil }
            defer { index += 1 }
            return chars[index]
        }

        mutating func number() -> Double? {
            skipSeparators()
            var end = index
            var seenDigit = false
            var seenDot = false
            var seenExp = false
            if end < chars.count, chars[end] == "-" || chars[end] == "+" { end += 1 }
            while end < chars.count {
                let ch = chars[end]
                if ch.isASCII, ch.isNumber {
                    seenDigit = true
                } else if ch == ".", !seenDot, !seenExp {
                    seenDot = true
                } else if ch == "e" || ch == "E", seenDigit, !seenExp {
                    seenExp = true
                    if end + 1 < chars.count, chars[end + 1] == "-" || chars[end + 1] == "+" { end += 1 }
                } else {
                    break
                }
                end += 1
            }
            guard seenDigit, let value = Double(String(chars[index..<end])), value.isFinite else { return nil }
            index = end
            return value
        }
    }
}
