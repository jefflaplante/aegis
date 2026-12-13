import Foundation

// `sig_digits` on `metric`, `gauge`, `spark` and `entity` nodes (home
// contract v1.7): the client rounds a numeric value to that many
// significant digits when it draws it. The gateway sends readings as they
// are, so the rounding lives here. A node without the property is drawn
// exactly as before.

extension SceneFormat {
    /// The values `sig_digits` may have.
    public static let sigDigitsRange = 1...15

    /// A node's `sig_digits`: a whole number from 1 to 15. Nil for a node
    /// without one, and for a value the gateway would have refused (a
    /// fraction, a string, out of range), which is ignored rather than
    /// guessed at.
    public static func sigDigits(_ node: SceneNode) -> Int? {
        guard let raw = node.number("sig_digits"), raw.isFinite, raw == raw.rounded(),
              raw >= Double(sigDigitsRange.lowerBound), raw <= Double(sigDigitsRange.upperBound)
        else { return nil }
        return Int(raw)
    }

    /// `value` as the scene views write a number: rounded to `sigDigits`
    /// significant digits when given, else `number(_:)` as before.
    public static func number(_ value: Double, sigDigits: Int?) -> String {
        guard let sigDigits, let text = significant(value, digits: sigDigits) else { return number(value) }
        return text
    }

    /// `text` rounded to `sigDigits` significant digits when the whole of
    /// it, trimmed, is a number; otherwise `text` as it is ("SW 18", "85%"
    /// and "16:16" are not numbers).
    public static func text(_ text: String, sigDigits: Int?) -> String {
        guard let sigDigits, let value = plainNumber(text), let rounded = significant(value, digits: sigDigits)
        else { return text }
        return rounded
    }

    /// A metric node's own `value` as its view writes it: rounded to the
    /// node's `sig_digits` when the value is a number.
    public static func metricText(_ node: SceneNode) -> String? {
        node.string("value").map { text($0, sigDigits: sigDigits(node)) }
    }

    /// The number `text` is, when all of it (trimmed) is a decimal number:
    /// digits with an optional sign, decimal point and exponent. Stricter
    /// than `Double(_:)`, which also reads "nan", "inf" and hexadecimal.
    public static func plainNumber(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.contains(where: { $0 >= 0x30 && $0 <= 0x39 }),
              trimmed.utf8.allSatisfy({ ($0 >= 0x30 && $0 <= 0x39) || [0x2B, 0x2D, 0x2E, 0x45, 0x65].contains($0) }),
              let value = Double(trimmed), value.isFinite
        else { return nil }
        return value
    }

    /// `value` rounded half away from zero to `digits` significant digits,
    /// never in scientific notation. Digits left of the decimal point are
    /// never dropped (12345 at 3 is "12300"), and zeros are kept so the
    /// width holds while a live value ticks (1.5 at 3 is "1.50", 11 is
    /// "11.0", 9.996 is "10.0", 0 is "0.00"). Zero never carries a sign.
    ///
    /// The rounding is decimal, on the shortest digits that read back as
    /// `value`, so 1.005 at 3 is "1.01" as written, not the "1.00" its
    /// binary form (1.00499...) would give.
    ///
    /// Nil when `digits` is outside 1...15, `value` is not finite, or its
    /// size is outside what plain digits can show sensibly (at or above
    /// 1e21, or below 1e-15): the caller then keeps what it had.
    public static func significant(_ value: Double, digits: Int) -> String? {
        guard sigDigitsRange.contains(digits), value.isFinite else { return nil }
        if value == 0 { return digits == 1 ? "0" : "0." + String(repeating: "0", count: digits - 1) }
        guard var (figures, exponent) = decimalDigits(abs(value)) else { return nil }

        if figures.count > digits {
            let roundUp = figures[digits] >= 5
            figures.removeSubrange(digits...)
            if roundUp {
                var index = digits - 1
                while index >= 0, figures[index] == 9 {
                    figures[index] = 0
                    index -= 1
                }
                if index >= 0 {
                    figures[index] += 1
                } else {
                    // 9.996 at 3: every figure carried, so one more place.
                    figures.insert(1, at: 0)
                    figures.removeLast()
                    exponent += 1
                }
            }
        } else {
            figures.append(contentsOf: repeatElement(0, count: digits - figures.count))
        }
        guard exponent < 21, exponent >= -15 else { return nil }

        let text = figures.map(String.init).joined()
        var shown: String
        if exponent >= digits - 1 {
            shown = text + String(repeating: "0", count: exponent - (digits - 1))
        } else if exponent >= 0 {
            let point = text.index(text.startIndex, offsetBy: exponent + 1)
            shown = text[..<point] + "." + text[point...]
        } else {
            shown = "0." + String(repeating: "0", count: -exponent - 1) + text
        }
        if value < 0 { shown = "-" + shown }
        return shown
    }

    /// The shortest decimal digits that read back as `magnitude` (finite,
    /// above zero), most significant first with no leading zero, and the
    /// power of ten of the first one: 0.0123 is ([1, 2, 3], -2).
    private static func decimalDigits(_ magnitude: Double) -> (figures: [Int], exponent: Int)? {
        // "12345.678", "1e-05", "1.2345e+20": Swift's description is the
        // shortest text that round-trips, and never localized.
        let parts = magnitude.description.lowercased().split(separator: "e", maxSplits: 1)
        guard let mantissa = parts.first else { return nil }
        var exponent = 0
        if parts.count == 2 {
            guard let power = Int(parts[1]) else { return nil }
            exponent = power
        }
        let halves = mantissa.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        let whole = halves.first.map(String.init) ?? ""
        let fraction = halves.count == 2 ? String(halves[1]) : ""
        var figures: [Int] = []
        for character in whole + fraction {
            guard let digit = character.wholeNumberValue else { return nil }
            figures.append(digit)
        }
        // The first figure of `whole` is worth 10^(whole.count - 1).
        exponent += whole.count - 1
        while let first = figures.first, first == 0 {
            figures.removeFirst()
            exponent -= 1
        }
        while figures.count > 1, figures.last == 0 { figures.removeLast() }
        return figures.isEmpty ? nil : (figures, exponent)
    }
}
