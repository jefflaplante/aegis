import Foundation

// Split-flap boards: the `flapboard` scene node (Conduit's
// docs/rich-client.md, "Split-flap boards"). The scene carries character
// codes, never text; this file is the code table, the node as this app
// reads it, and the arithmetic of the flip. Drawing is FlapBoardView.

extension Capability {
    /// This client draws `flapboard` nodes. Without it the gateway sends
    /// the board as monospaced text.
    public static let surfaceFlapV1 = "surface.flap.v1"
}

/// The board maker's character codes, 0 to 71.
public enum FlapCode {
    public static let count = 72
    public static let blank = 0

    /// What one flap shows.
    public enum Face: Equatable, Sendable {
        case blank
        case glyph(Character)
        case heart
        /// A flap filled with one color.
        case fill(Fill)
    }

    public enum Fill: Int, Sendable, CaseIterable {
        case red = 63, orange, yellow, green, blue, violet, white
    }

    /// Codes 1 to 60, in order. A space is a code no flap has.
    private static let glyphs = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ1234567890!@#$()*- +&=;: '\"%,.  /?")

    /// The flap for `code` on `device`. A code out of range, and one no
    /// flap has, is a blank.
    public static func face(_ code: Int, device: FlapBoardSpec.Device = .note) -> Face {
        switch code {
        case 1...60:
            let glyph = glyphs[code - 1]
            return glyph == " " ? .blank : .glyph(glyph)
        case 62: return device == .note ? .heart : .glyph("\u{00B0}")
        case 63...69: return .fill(Fill(rawValue: code) ?? .white)
        // "Filled" is the white flap; 70 is the black one, which is what a
        // blank looks like.
        case 71: return .fill(.white)
        default: return .blank
        }
    }

    /// The code of the flap that shows `character`, upper or lower case.
    /// Nil for a character no flap has; a space is the blank.
    public static func code(for character: Character) -> Int? {
        if character == " " { return blank }
        if character == "\u{2665}" || character == "\u{00B0}" { return 62 }
        let upper = Character(String(character).uppercased())
        return glyphs.firstIndex(of: upper).map { $0 + 1 }
    }

    /// The flap as one character of text: what a screen reader is given.
    public static func character(_ code: Int, device: FlapBoardSpec.Device = .note) -> Character {
        switch face(code, device: device) {
        case .blank: return " "
        case .glyph(let glyph): return glyph
        case .heart: return "\u{2665}"
        case .fill: return "\u{25A0}"
        }
    }
}

/// A `flapboard` scene node: `{"type": "flapboard", "rows": 3, "cols": 15,
/// "cells": [[...], ...], "device": "note", "caption": "..."}`.
public struct FlapBoardSpec: Equatable, Sendable {
    public static let nodeType = "flapboard"
    public static let maxRows = 6
    public static let maxCols = 22

    public enum Device: String, Sendable {
        case note, flagship
    }

    public var rows: Int
    public var cols: Int
    /// `rows * cols` codes, row by row.
    public var cells: [Int]
    public var device: Device
    public var caption: String?
    /// Markdown for the sheet a tap opens.
    public var detail: String?

    public init(rows: Int, cols: Int, cells: [Int], device: Device = .note, caption: String? = nil, detail: String? = nil) {
        self.rows = rows
        self.cols = cols
        self.cells = cells
        self.device = device
        self.caption = caption
        self.detail = detail
    }

    /// Nil when the node has no usable size. A gateway validates the rest;
    /// one that did not is still read: a short row is padded with blanks, a
    /// long one cut, and a code out of range is a blank.
    public init?(_ node: SceneNode) {
        guard node.type == Self.nodeType,
              let rows = node.number("rows").flatMap(Self.whole), (1...Self.maxRows).contains(rows),
              let cols = node.number("cols").flatMap(Self.whole), (1...Self.maxCols).contains(cols) else { return nil }
        self.rows = rows
        self.cols = cols
        let given = node.raw["cells"]?.arrayValue ?? []
        var cells = [Int](repeating: FlapCode.blank, count: rows * cols)
        for (r, row) in given.prefix(rows).enumerated() {
            for (c, value) in (row.arrayValue ?? []).prefix(cols).enumerated() {
                if let code = value.numberValue.flatMap(Self.whole), (0..<FlapCode.count).contains(code) {
                    cells[r * cols + c] = code
                }
            }
        }
        self.cells = cells
        device = node.string("device").flatMap(Device.init(rawValue:)) ?? .note
        caption = Self.text(node.string("caption"))
        detail = Self.text(node.string("detail"))
    }

    private static func whole(_ value: Double) -> Int? {
        guard value.isFinite, value == value.rounded(), abs(value) < 1_000_000 else { return nil }
        return Int(value)
    }

    private static func text(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    /// The board as lines of text, trailing blanks dropped.
    public var lines: [String] {
        (0..<rows).map { row in
            var line = String(cells[row * cols..<(row + 1) * cols].map { FlapCode.character($0, device: device) })
            while line.hasSuffix(" ") { line.removeLast() }
            return line
        }
    }

    /// What a screen reader says: the lines that have something on them.
    public var spoken: String {
        let said = lines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return said.isEmpty ? "Blank" : said.joined(separator: ", ")
    }
}

/// One change of a board: every cell steps through the codes in ascending
/// order, wrapping after the last, one flap every `step` seconds, until it
/// shows its new code. Cells stop independently. A value, not a clock:
/// what a cell shows is a function of the time asked about.
public struct FlapRun: Equatable, Sendable {
    /// Seconds one flap takes to fall.
    public static let step: Double = 0.055

    public var from: [Int]
    public var to: [Int]
    /// When the first flap starts to fall, in seconds since the reference
    /// date.
    public var start: Double

    /// `from` and `to` are the same length; the shorter is padded with
    /// blanks.
    public init(from: [Int], to: [Int], start: Double) {
        let count = max(from.count, to.count)
        self.from = from + [Int](repeating: FlapCode.blank, count: count - from.count)
        self.to = to + [Int](repeating: FlapCode.blank, count: count - to.count)
        self.start = start
    }

    /// One cell at one moment.
    public struct Cell: Equatable, Sendable {
        /// The flap being uncovered, or the settled one.
        public var code: Int
        /// The flap that is falling away. Equal to `code` when settled.
        public var previous: Int
        /// How far the falling flap has gone, 0 to 1.
        public var fraction: Double
        public var moving: Bool
    }

    /// How many flaps cell `index` drops.
    public func steps(_ index: Int) -> Int {
        ((to[index] - from[index]) % FlapCode.count + FlapCode.count) % FlapCode.count
    }

    /// The most flaps any cell drops.
    public var longest: Int { from.indices.map(steps).max() ?? 0 }

    public var duration: Double { Double(longest) * Self.step }

    public var end: Double { start + duration }

    public func cell(_ index: Int, at time: Double) -> Cell {
        let elapsed = time - start
        guard elapsed > 0 else {
            return Cell(code: from[index], previous: from[index], fraction: 0, moving: steps(index) > 0)
        }
        let passed = elapsed / Self.step
        let whole = Int(min(passed, Double(FlapCode.count)))
        guard whole < steps(index) else {
            return Cell(code: to[index], previous: to[index], fraction: 0, moving: false)
        }
        return Cell(
            code: (from[index] + whole + 1) % FlapCode.count,
            previous: (from[index] + whole) % FlapCode.count,
            fraction: passed - Double(whole), moving: true)
    }

    /// What every cell is turning to at `time`: where a change that
    /// arrives now starts from.
    public func codes(at time: Double) -> [Int] {
        from.indices.map { cell($0, at: time).code }
    }

    /// How many cells are still dropping flaps during step `step` (from 0).
    public func moving(atStep step: Int) -> Int {
        from.indices.reduce(0) { $0 + (steps($1) > step ? 1 : 0) }
    }
}

/// The sound of one flap landing, made here so the app ships no sound
/// files: a short burst of filtered noise over a low knock, 16-bit mono.
public enum FlapClack {
    public static let sampleRate = 22_050
    /// Variants differ a little in pitch and grain, so a board changing
    /// does not sound like one sample repeated.
    public static let variants = 4

    public static func samples(variant: Int) -> [Int16] {
        let rate = Double(sampleRate)
        let pitch = 1 + 0.07 * Double(variant % variants) - 0.1
        let count = Int(0.034 * rate)
        // A small generator of its own: the same clack on every launch.
        var seed: UInt32 = 0x9E37_79B9 &+ UInt32(variant % variants) &* 0x85EB_CA6B
        func noise() -> Double {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            return Double(seed >> 8) / Double(1 << 23) - 1
        }
        var low = 0.0
        var out: [Int16] = []
        out.reserveCapacity(count)
        for n in 0..<count {
            let t = Double(n) / rate
            // The flap's edge: noise, softened, gone in a few milliseconds.
            low += 0.42 * pitch * (noise() - low)
            let tick = low * exp(-t / 0.0035)
            // The flap landing on the stack, a little later and duller.
            let late = t - 0.009
            let land = late > 0 ? low * 0.45 * exp(-late / 0.004) : 0
            // The body of it.
            let knock = sin(2 * .pi * 190 * pitch * t) * 0.5 * exp(-t / 0.007)
            let fadeIn = min(1, Double(n) / 12)
            let fadeOut = min(1, Double(count - 1 - n) / 40)
            let value = (tick + land + knock) * fadeIn * fadeOut * 0.5
            out.append(Int16(max(-1, min(1, value)) * Double(Int16.max)))
        }
        return out
    }

    public static func wav(variant: Int) -> Data {
        let samples = samples(variant: variant)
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

    /// How many clacks to start for one step of a change in which `moving`
    /// cells drop a flap: more cells are louder, but never one each.
    public static func voices(moving: Int) -> Int {
        switch moving {
        case ...0: return 0
        case 1...3: return 1
        case 4...14: return 2
        default: return 3
        }
    }
}
