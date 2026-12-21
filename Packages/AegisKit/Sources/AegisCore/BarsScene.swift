import Foundation

// Bars and limits (the gateway's `surface.bars.v1`, conduit
// docs/rich-client.md "Bars and limits"): amounts against what they are
// measured by. A list row may carry a thin bar with ticks across it, a bar
// chart may stack its series, and a chart may have a limit beside its
// reference. What is read from a node is here, so it can be tested without
// a screen.

extension Capability {
    /// This client draws `bar` on a list item, `stacked` and `limit` on a
    /// `chart`. A client that does not say so is sent rows without a bar,
    /// a stacked chart as its totals, and no limit.
    public static let surfaceBarsV1 = "surface.bars.v1"
}

/// The bar under a list row's text: parts filled one after the other, and
/// ticks across it.
public struct ListBar: Equatable, Sendable {
    public static let maxParts = 4
    public static let maxMarks = 3
    public static let maxLabel = 120

    public struct Part: Equatable, Sendable {
        /// Its share of the bar's width, 0 to 1.
        public var value: Double
        public var tone: Tone?
    }

    public struct Mark: Equatable, Sendable {
        /// Where it stands, 0 to 1.
        public var at: Double
        public var tone: Tone?
    }

    public var parts: [Part]
    public var marks: [Mark]
    /// The bar in words, for VoiceOver.
    public var label: String?

    /// Nil for anything that is not a bar with at least one part. Values
    /// are held inside the bar: parts past its end are cut.
    public init?(_ raw: JSONValue?) {
        guard let raw = raw?.objectValue else { return nil }
        func tone(_ object: [String: JSONValue]) -> Tone? { object["tone"]?.stringValue.flatMap(Tone.init(rawValue:)) }
        var left = 1.0
        parts = (raw["parts"]?.arrayValue ?? []).prefix(Self.maxParts).compactMap { item in
            guard let object = item.objectValue, let value = object["value"]?.numberValue, value.isFinite else { return nil }
            let held = min(max(value, 0), left)
            left -= held
            return Part(value: held, tone: tone(object))
        }
        guard !parts.isEmpty else { return nil }
        marks = (raw["marks"]?.arrayValue ?? []).prefix(Self.maxMarks).compactMap { item in
            guard let object = item.objectValue, let at = object["at"]?.numberValue, at.isFinite else { return nil }
            return Mark(at: min(max(at, 0), 1), tone: tone(object))
        }
        let text = raw["label"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        label = text.isEmpty ? nil : String(text.prefix(Self.maxLabel))
    }
}

/// `stacked` and `limit` on a `chart`.
public enum BarsScene {
    /// Whether the bars of a point stand on top of each other. Only a bar
    /// chart whose series are all bars stacks, and nothing below zero does.
    public static func stacked(_ node: SceneNode) -> Bool {
        guard case .bool(true)? = node.raw["stacked"], node.string("kind") == "bar" else { return false }
        return RichChart(node).marks.allSatisfy { $0 == .bar }
    }

    /// The line drawn as a warning.
    public static func limit(_ node: SceneNode) -> ChartHealth.Reference? {
        guard let raw = node.raw["limit"]?.objectValue, let value = raw["value"]?.numberValue, value.isFinite else { return nil }
        return .init(value: value, label: raw["label"]?.stringValue)
    }

    /// Where each series' piece of each point starts and ends when
    /// stacked, in the order of the series.
    public static func stack(_ series: [[Double]]) -> [[(from: Double, to: Double)]] {
        var tops = [Double](repeating: 0, count: series.map(\.count).max() ?? 0)
        return series.map { values in
            values.enumerated().map { index, value in
                let from = tops[index]
                tops[index] += max(0, value)
                return (from, tops[index])
            }
        }
    }

    /// The total of each point.
    public static func totals(_ series: [[Double]]) -> [Double] {
        let count = series.map(\.count).max() ?? 0
        return (0..<count).map { index in series.reduce(0) { $0 + (index < $1.count ? max(0, $1[index]) : 0) } }
    }
}
