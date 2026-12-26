import Foundation

// Live values on `metric`, `gauge` and `spark` nodes (contract v1.3,
// section 6). A node may name an entity reading in `source`; the client
// fills the node's value from the entity store, and the node's own value is
// the fallback. A `source` is display only: nothing here produces a control
// or a command.

/// A node's `source`: `{"entity": "sensor.water_flow", "attribute": "..."}`.
public struct EntitySourceSpec: Equatable, Hashable, Sendable {
    /// The node types that may carry a `source`.
    public static let nodeTypes: Set<String> = ["metric", "gauge", "spark"]

    public var entity: String
    /// A key of the entity's `attributes`; nil for its `state`.
    public var attribute: String?

    public init(entity: String, attribute: String? = nil) {
        self.entity = entity
        self.attribute = attribute
    }

    /// Nil when the node is not a metric, gauge or spark, has no `source`,
    /// or the `source` is not usable: not an object, `entity` missing or
    /// not a valid id, or `attribute` present but not a non-empty string
    /// (rather than show the state in its place). Such a node is drawn as
    /// if it had no `source`.
    public init?(_ node: SceneNode) {
        guard Self.nodeTypes.contains(node.type), let source = node.raw["source"]?.objectValue,
              let entity = source["entity"]?.stringValue, EntityID.isValid(entity)
        else { return nil }
        var attribute: String?
        if let raw = source["attribute"], raw != .null {
            guard let name = raw.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty
            else { return nil }
            attribute = name
        }
        self.entity = entity
        self.attribute = attribute
    }

    public var seriesKey: EntitySeriesKey { EntitySeriesKey(entity: entity, attribute: attribute) }
}

/// One reading of an entity, as a source node uses it.
public enum EntityReading: Equatable, Sendable {
    /// A number, with the text a metric shows for it: the gateway's own
    /// string for a reading sent as one ("11.40" stays "11.40"), the scene
    /// formatter's for a JSON number.
    case number(Double, text: String)
    /// A reading that is not a number ("dry", "open").
    case text(String)
    /// Nothing to show: the attribute is absent, the state is `unknown` or
    /// `unavailable`, or the value is not a scalar.
    case missing
}

/// What a source node draws.
public struct SourcedValue: Equatable, Sendable {
    /// Metric: the value text; nil draws the node's own placeholder.
    public var text: String?
    /// Metric with a number: the node's own `unit`, else the entity's for a node bound to
    /// the state (the entity's `unit` describes only its state, contract
    /// v1.4); none for an attribute without a unit of the node's own. Also
    /// read by VoiceOver for a gauge or spark.
    public var unit: String?
    /// Gauge: nil when there is no value to show.
    public var number: Double?
    /// Spark.
    public var series: [Double]
    /// The value comes from the entity.
    public var isLive: Bool
    /// The entity is unavailable or unknown: drawn dimmed.
    public var isDimmed: Bool
    /// The node's own value is shown in place of a reading.
    public var usesFallback: Bool
    /// The node's `sig_digits`: `text` is already rounded to it; a gauge's
    /// `number` and a spark's `series` stay exact for the dial and the
    /// line, and are rounded where they are written as text.
    public var sigDigits: Int?

    public init(
        text: String? = nil, unit: String? = nil, number: Double? = nil, series: [Double] = [], isLive: Bool = false,
        isDimmed: Bool = false, usesFallback: Bool = false, sigDigits: Int? = nil
    ) {
        self.sigDigits = sigDigits
        self.text = text
        self.unit = unit
        self.number = number
        self.series = series
        self.isLive = isLive
        self.isDimmed = isDimmed
        self.usesFallback = usesFallback
    }
}

/// Fills source nodes from the entity store. Pure, so every rule is tested
/// without an interface.
public enum EntitySourceResolver {
    public static let emDash = "\u{2014}"

    /// The reading `attribute` (nil: the state) of `state`.
    public static func reading(_ state: EntityState, attribute: String?) -> EntityReading {
        guard let attribute else {
            let text = state.state.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty || text == "unknown" || text == "unavailable" { return .missing }
            if let number = Double(text), number.isFinite { return .number(number, text: text) }
            return .text(text)
        }
        switch state.attributes[attribute] {
        case .number(let number)?:
            return number.isFinite ? .number(number, text: SceneFormat.number(number)) : .missing
        case .string(let raw)?:
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { return .missing }
            if let number = Double(text), number.isFinite { return .number(number, text: text) }
            return .text(text)
        case .bool(let on)?:
            return .text(on ? "on" : "off")
        default:
            return .missing
        }
    }

    /// What `node` draws. A node without a usable `source` gets its own
    /// values back. With `sig_digits`, a metric's text is rounded when it
    /// is a number (a live reading or the node's own value alike).
    public static func resolve(_ node: SceneNode, store: EntityStore) -> SourcedValue {
        let digits = SceneFormat.sigDigits(node)
        let ownText = node.string("value").map { SceneFormat.text($0, sigDigits: digits) }
        let ownUnit = node.string("unit")
        let ownNumber = node.number("value")
        let ownSeries = node.raw["values"] == nil ? nil : node.numbers("values")
        guard let spec = EntitySourceSpec(node) else {
            return SourcedValue(
                text: ownText, unit: ownUnit, number: ownNumber, series: ownSeries ?? [], sigDigits: digits)
        }
        // Not heard of yet is drawn like unavailable, as an entity row is.
        let state = store.shown(spec.entity)
        let available = state?.available == true
        var current = EntityReading.missing
        if available, let state { current = Self.reading(state, attribute: spec.attribute) }
        let unit = ownUnit ?? (spec.attribute == nil ? state?.unit : nil)
        var value = SourcedValue(isDimmed: !available, sigDigits: digits)

        switch node.type {
        case "gauge":
            if case .number(let number, _) = current {
                value.number = number
                value.isLive = true
            } else {
                value.number = ownNumber
                value.usesFallback = ownNumber != nil
            }
            value.unit = unit
        case "spark":
            let kept = store.series.values(for: spec.seriesKey)
            if available, case .number(let number, _) = current {
                value.series = kept.isEmpty ? [number] : kept
                value.isLive = true
            } else if let ownSeries {
                value.series = ownSeries
                value.usesFallback = true
            } else if !kept.isEmpty, !available {
                // Offline with no fallback: the line kept from before, dimmed.
                value.series = kept
            } else if available, !kept.isEmpty {
                // A reading that is not a number right now: the line so far.
                value.series = kept
                value.isLive = true
            }
            value.unit = unit
        default: // metric
            switch current {
            case .number(let number, let text):
                // Rounded from the number itself, whether the gateway
                // sent it as one or as text; unrounded, its own text.
                value.text = digits.flatMap { SceneFormat.significant(number, digits: $0) } ?? text
                value.unit = unit
                value.isLive = true
            case .text(let text):
                // "open", "dry": a unit after a word reads wrong.
                value.text = text
                value.isLive = true
            case .missing:
                if let ownText {
                    value.text = ownText
                    value.unit = unit
                    value.usesFallback = true
                } else {
                    value.text = emDash
                }
            }
        }
        return value
    }

    /// `node` with `value` written into it, for the node's existing view to
    /// draw. A node without a usable `source` is returned as it is.
    public static func display(_ node: SceneNode, store: EntityStore) -> (node: SceneNode, value: SourcedValue) {
        let value = resolve(node, store: store)
        guard EntitySourceSpec(node) != nil else { return (node, value) }
        var raw = node.raw
        switch node.type {
        case "gauge":
            raw["value"] = value.number.map { JSONValue.number($0) }
            // The unit VoiceOver reads is the one drawn: the node's own, or
            // the entity's for a state binding; none after the dash of a
            // gauge with no value.
            raw["unit"] = value.number == nil ? nil : value.unit.map { JSONValue.string($0) }
        case "spark":
            raw["values"] = .array(value.series.map { JSONValue.number($0) })
        default:
            raw["value"] = value.text.map { JSONValue.string($0) }
            raw["unit"] = value.unit.map { JSONValue.string($0) }
        }
        return (SceneNode(raw: raw, path: node.id), value)
    }

    /// What VoiceOver reads as the node's value: the value and its unit,
    /// and "unavailable" when dimmed.
    public static func spoken(_ value: SourcedValue, type: String) -> String {
        var shown: String
        switch type {
        case "gauge": shown = value.number.map { SceneFormat.number($0, sigDigits: value.sigDigits) } ?? "No value"
        case "spark": shown = value.series.last.map { SceneFormat.number($0, sigDigits: value.sigDigits) } ?? "No data"
        default: shown = (value.text == nil || value.text == emDash) ? "No value" : (value.text ?? "")
        }
        let hasValue = type == "gauge" ? value.number != nil
            : type == "spark" ? !value.series.isEmpty
            : (value.text != nil && value.text != emDash)
        if hasValue, let unit = value.unit, !unit.isEmpty {
            shown = unit == "%" ? shown + unit : "\(shown) \(unit)"
        }
        return value.isDimmed ? "\(shown), unavailable" : shown
    }
}

/// Number formatting shared by the scene views and the resolver.
public enum SceneFormat {
    /// No fraction for a whole number, none above 100, else one decimal.
    public static func number(_ value: Double) -> String {
        if abs(value) < 1e12, value == value.rounded() { return String(Int(value)) }
        if abs(value) >= 100 { return String(format: "%.0f", value) }
        return String(format: "%.1f", value)
    }
}
