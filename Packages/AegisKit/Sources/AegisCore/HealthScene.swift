import Foundation

// The scene nodes a health page adds (the gateway's `surface.health.v1`):
// `rings`, `spans`, and on `chart` the kind "range" and `reference`. What
// is read from a node and worked out before drawing is here, so it can be
// tested without a screen.

extension Capability {
    /// This client draws `rings`, `spans`, range charts and a chart's
    /// reference line. A client that does not say so is sent gauges, key
    /// and value pairs and line charts in their place.
    public static let surfaceHealthV1 = "surface.health.v1"
}

/// `rings`: one to three rings, outermost first, each a value against a goal.
public struct RingsSpec: Equatable, Sendable {
    public static let nodeType = "rings"
    public static let limit = 3

    public struct Ring: Equatable, Sendable {
        public var label: String
        public var value: Double
        public var goal: Double
        public var unit: String?
        public var tone: Tone?

        /// How far round the ring is drawn: 1 is once round. Past the goal
        /// it goes round again, and stops at twice.
        public var turns: Double {
            guard goal > 0, value > 0 else { return 0 }
            return min(2, value / goal)
        }

        /// "460 of 500 kcal".
        public var figure: String {
            let unit = unit.map { " " + $0 } ?? ""
            return "\(SceneFormat.number(value)) of \(SceneFormat.number(goal))\(unit)"
        }

        public var percent: Int { goal > 0 ? Int((value / goal * 100).rounded()) : 0 }

        /// The SF Symbol drawn beside the ring's figures: the three
        /// activity rings are known by their labels, and any other ring
        /// has none (a dot in its colour is drawn).
        public var symbol: String? {
            switch label.trimmingCharacters(in: .whitespaces).lowercased() {
            case "move": return "flame.fill"
            case "exercise": return "figure.run"
            case "stand": return "figure.stand"
            default: return nil
            }
        }

        /// "/ 500 kcal": what follows the value in the legend.
        public var against: String {
            "/ \(SceneFormat.number(goal))" + (unit.map { " " + $0 } ?? "")
        }
    }

    public var rings: [Ring]
    /// `size` "s": a small dial with no legend beside it.
    public var small: Bool

    public init(_ node: SceneNode) {
        rings = node.objects("rings").prefix(Self.limit).compactMap { raw in
            guard let label = raw["label"]?.stringValue, let value = raw["value"]?.numberValue,
                  let goal = raw["goal"]?.numberValue else { return nil }
            return Ring(
                label: label, value: max(0, value), goal: max(0, goal), unit: raw["unit"]?.stringValue,
                tone: raw["tone"]?.stringValue.flatMap(Tone.init(rawValue:)))
        }
        small = node.string("size") == "s"
    }

    public var spoken: String {
        rings.map { "\($0.label) \($0.figure), \($0.percent) percent" }.joined(separator: ". ")
    }
}

/// `spans`: stretches of time on labelled lanes.
public struct SpansSpec: Equatable, Sendable {
    public static let nodeType = "spans"
    public static let laneLimit = 6
    public static let spanLimit = 200
    public static let tickLimit = 8

    public struct Lane: Equatable, Sendable {
        public var id: String
        public var label: String
        public var tone: Tone?
        /// Each stretch as fractions of the axis, 0 at `from` and 1 at `to`.
        public var bars: [ClosedRange<Double>]
        /// The time on this lane inside the axis, in seconds.
        public var seconds: Double
    }

    public var lanes: [Lane]
    public var ticks: [String]

    public init(_ node: SceneNode) {
        ticks = Array(node.strings("ticks").prefix(Self.tickLimit))
        let from = node.string("from").flatMap(Self.time)
        let to = node.string("to").flatMap(Self.time)
        var bars: [String: [ClosedRange<Double>]] = [:]
        var seconds: [String: Double] = [:]
        if let from, let to, to > from {
            let length = to.timeIntervalSince(from)
            for raw in node.objects("spans").prefix(Self.spanLimit) {
                guard let lane = raw["lane"]?.stringValue,
                      let a = raw["from"]?.stringValue.flatMap(Self.time),
                      let b = raw["to"]?.stringValue.flatMap(Self.time) else { continue }
                // Cut to the axis.
                let start = max(a, from), end = min(b, to)
                guard end > start else { continue }
                bars[lane, default: []].append(start.timeIntervalSince(from) / length...end.timeIntervalSince(from) / length)
                seconds[lane, default: 0] += end.timeIntervalSince(start)
            }
        }
        lanes = node.objects("lanes").prefix(Self.laneLimit).compactMap { raw in
            guard let id = raw["id"]?.stringValue, let label = raw["label"]?.stringValue else { return nil }
            return Lane(
                id: id, label: label, tone: raw["tone"]?.stringValue.flatMap(Tone.init(rawValue:)),
                bars: bars[id] ?? [], seconds: seconds[id] ?? 0)
        }
    }

    /// An RFC 3339 time, with or without fractional seconds.
    public static func time(_ text: String) -> Date? {
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let date = plain.date(from: text) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text)
    }

    /// "7 h 12 min", "45 min", "2 h".
    public static func duration(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 { return "\(minutes) min" }
        if minutes % 60 == 0 { return "\(minutes / 60) h" }
        return "\(minutes / 60) h \(minutes % 60) min"
    }

    public var spoken: String {
        lanes.map { "\($0.label) \(Self.duration($0.seconds))" }.joined(separator: ", ")
    }
}

/// What `chart` gained: a band per point, and one horizontal line.
public enum ChartHealth {
    public struct Reference: Equatable, Sendable {
        public var value: Double
        public var label: String?

        public init(value: Double, label: String? = nil) {
            self.value = value
            self.label = label
        }
    }

    public static func reference(_ node: SceneNode) -> Reference? {
        guard let raw = node.raw["reference"]?.objectValue, let value = raw["value"]?.numberValue else { return nil }
        return Reference(value: value, label: raw["label"]?.stringValue)
    }

    /// One series of a "range" chart: the points that have both a low and
    /// a high. `middle` is as long as they are, or empty.
    public struct Band: Equatable, Sendable {
        public var low: [Double]
        public var high: [Double]
        public var middle: [Double]

        public init(low: [Double] = [], high: [Double] = [], middle: [Double] = []) {
            self.low = low
            self.high = high
            self.middle = middle
        }
    }

    public static func band(_ series: [String: JSONValue]) -> Band {
        let low = series["low"]?.arrayValue?.compactMap(\.numberValue) ?? []
        let high = series["high"]?.arrayValue?.compactMap(\.numberValue) ?? []
        let middle = series["values"]?.arrayValue?.compactMap(\.numberValue) ?? []
        let count = min(low.count, high.count)
        return Band(
            low: Array(low.prefix(count)), high: Array(high.prefix(count)),
            middle: middle.count == count ? middle : [])
    }

    /// The lowest and highest value the chart's scale must hold.
    public static func scale(bands: [Band], lines: [[Double]], reference: Reference?) -> (low: Double, high: Double) {
        var all = lines.flatMap { $0 } + bands.flatMap { $0.low + $0.high + $0.middle }
        if let reference { all.append(reference.value) }
        guard let low = all.min(), let high = all.max() else { return (0, 1) }
        if low == high { return (low - 1, high + 1) }
        return (low, high)
    }
}
