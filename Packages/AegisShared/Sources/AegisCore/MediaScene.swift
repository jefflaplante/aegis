import Foundation

// What a music page adds to a scene (the gateway's `surface.media.v1`): the
// `slider` node, `playhead` on `progress`, and `icon` with the round style
// on `action`. What is read from a node and worked out before drawing is
// here, so it can be tested without a screen.

extension Capability {
    /// This client draws `slider`, advances a `progress` that carries a
    /// `playhead`, and draws an `action`'s `icon` and round style. A client
    /// that does not say so is sent minus and plus buttons, a still bar and
    /// plain labelled buttons in their place.
    public static let surfaceMediaV1 = "surface.media.v1"
}

/// `slider`: a number on a line, set by dragging. The value is sent once,
/// when the user lets go (`SurfaceSliderOut`).
public struct SliderSpec: Equatable, Sendable {
    public static let nodeType = "slider"

    public var id: String
    public var label: String?
    public var value: Double
    public var min: Double
    public var max: Double
    public var step: Double
    public var tone: Tone?
    /// Whether the node names a plugin's tool: without one nothing can be
    /// sent, and the slider is drawn but not dragged.
    public var sends: Bool

    /// Nil for a node that cannot be addressed or has no value: nothing is
    /// drawn for it.
    public init?(_ node: SceneNode) {
        guard node.type == Self.nodeType, let id = node.nodeID, !id.isEmpty,
              let value = node.number("value"), value.isFinite else { return nil }
        let low = node.number("min") ?? 0
        var high = node.number("max") ?? 100
        if !(high > low) { high = low + 100 }
        var step = node.number("step") ?? 1
        if !(step > 0) { step = 1 }
        self.id = id
        label = node.string("label")
        min = low
        max = high
        self.step = step
        tone = node.tone
        sends = node.raw["plugin"]?.objectValue != nil
        self.value = Swift.min(high, Swift.max(low, value))
    }

    /// Where `value` is on the line, 0 to 1.
    public func fraction(of value: Double) -> Double {
        Swift.min(1, Swift.max(0, (value - min) / (max - min)))
    }

    /// The value at a place on the line: within the range and on a step
    /// (counted from `min`), as the gateway will snap it.
    public func value(at fraction: Double) -> Double {
        snapped(min + Swift.min(1, Swift.max(0, fraction)) * (max - min))
    }

    public func snapped(_ value: Double) -> Double {
        guard value.isFinite else { return min }
        let stepped = min + ((value - min) / step).rounded() * step
        // Steps of 0.1 do not add up exactly: keep what a person would read.
        let tidy = (stepped * 1e6).rounded() / 1e6
        return Swift.min(max, Swift.max(min, tidy))
    }

    /// How far one press of an assistive technology's up or down moves it:
    /// a twentieth of the range, on a step (the legacy form's − and +).
    public var bigStep: Double {
        Swift.max(step, ((max - min) / 20 / step).rounded() * step)
    }

    public func stepped(from value: Double, up: Bool) -> Double {
        snapped(value + (up ? bigStep : -bigStep))
    }

    /// The figure beside the line: as many decimals as the step has.
    public func text(_ value: Double) -> String {
        if step == step.rounded() { return String(Int(value.rounded())) }
        let decimals = step * 10 == (step * 10).rounded() ? 1 : 2
        return String(format: "%.\(decimals)f", value)
    }
}

/// The user let go of a slider. Answered like a tap on a plugin's button:
/// `surface_ack` (its `action_id` is the node id) or an `error_response`.
public struct SurfaceSliderOut: Encodable, Equatable, Sendable {
    public let type = "surface_slider"
    public var widgetID: String
    public var nodeID: String
    public var value: Double
    public var requestID: String

    enum CodingKeys: String, CodingKey {
        case type, value
        case widgetID = "widget_id"
        case nodeID = "node_id"
        case requestID = "request_id"
    }

    public init(widgetID: String, nodeID: String, value: Double, requestID: String) {
        self.widgetID = widgetID
        self.nodeID = nodeID
        self.value = value
        self.requestID = requestID
    }
}

/// `playhead` on `progress`: where a track is, so the bar moves between
/// the gateway's redraws.
public struct Playhead: Equatable, Sendable {
    /// The longest a track is taken to be: a day.
    public static let maxDuration: Double = 86_400_000

    public var positionMs: Double
    public var durationMs: Double
    public var playing: Bool
    public var asOf: Date

    public init(positionMs: Double, durationMs: Double, playing: Bool, asOf: Date) {
        self.positionMs = positionMs
        self.durationMs = durationMs
        self.playing = playing
        self.asOf = asOf
    }

    /// Nil when the node has none, or one that cannot be read: the bar is
    /// then drawn still, from `value`.
    public init?(_ node: SceneNode) {
        guard node.type == "progress", let raw = node.raw["playhead"]?.objectValue,
              let position = raw["position_ms"]?.numberValue, position.isFinite, position >= 0,
              let duration = raw["duration_ms"]?.numberValue, duration.isFinite, duration >= 0,
              case .bool(let playing)? = raw["playing"],
              let asOf = raw["as_of"]?.stringValue.flatMap(SpansSpec.time) else { return nil }
        durationMs = Swift.min(duration, Self.maxDuration)
        positionMs = Swift.min(position, durationMs)
        self.playing = playing
        self.asOf = asOf
    }

    /// Where the track is at `now`, in milliseconds: it moves only while
    /// playing, never past the end, and a clock that puts `asOf` ahead of
    /// `now` counts as no time gone by.
    public func position(at now: Date) -> Double {
        guard playing else { return Swift.min(durationMs, Swift.max(0, positionMs)) }
        let gone = Swift.max(0, now.timeIntervalSince(asOf)) * 1000
        return Swift.min(durationMs, Swift.max(0, positionMs + gone))
    }

    /// How much of the bar is filled at `now`, 0 to 1.
    public func fraction(at now: Date) -> Double {
        guard durationMs > 0 else { return 0 }
        return position(at: now) / durationMs
    }

    /// Whether the bar still has somewhere to go at `now`.
    public func moving(at now: Date) -> Bool {
        playing && position(at: now) < durationMs
    }

    /// "1:48".
    public func elapsed(at now: Date) -> String { Self.clock(position(at: now)) }

    /// "−2:07", with a real minus sign. Whole seconds of the elapsed time
    /// are taken off, so the two labels always add up to the duration's.
    public func remaining(at now: Date) -> String {
        let left = (durationMs / 1000).rounded(.down) - (position(at: now) / 1000).rounded(.down)
        return "\u{2212}" + Self.clock(Swift.max(0, left) * 1000)
    }

    /// Minutes and seconds, with hours in front from one hour on.
    public static func clock(_ milliseconds: Double) -> String {
        let seconds = Int((Swift.max(0, milliseconds) / 1000).rounded(.down))
        let (hours, minutes, rest) = (seconds / 3600, seconds % 3600 / 60, seconds % 60)
        if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, rest) }
        return String(format: "%d:%02d", minutes, rest)
    }

    /// "1 minute 48 seconds of 3 minutes 55 seconds".
    public func spoken(at now: Date) -> String {
        "\(Self.spokenTime(position(at: now))) of \(Self.spokenTime(durationMs))"
    }

    static func spokenTime(_ milliseconds: Double) -> String {
        let seconds = Int((Swift.max(0, milliseconds) / 1000).rounded(.down))
        let (minutes, rest) = (seconds / 60, seconds % 60)
        let m = "\(minutes) minute\(minutes == 1 ? "" : "s")"
        let s = "\(rest) second\(rest == 1 ? "" : "s")"
        return minutes == 0 ? s : (rest == 0 ? m : "\(m) \(s)")
    }
}

/// `icon` and `style: "round"` on `action`.
public enum MediaAction {
    /// The names a button's `icon` may have, and the symbol drawn for each.
    public static let symbols: [String: String] = [
        "play": "play.fill",
        "pause": "pause.fill",
        "stop": "stop.fill",
        "next": "forward.end.fill",
        "previous": "backward.end.fill",
        "heart": "heart",
        "heart-fill": "heart.fill",
        "playlist-add": "text.badge.plus",
        "speaker": "speaker.wave.2.fill",
        "speaker-mute": "speaker.slash.fill",
        "shuffle": "shuffle",
        "move": "arrow.right.arrow.left",
        "group": "hifispeaker.2.fill",
        "plus": "plus",
        "minus": "minus",
    ]

    /// The symbol of an `action` node's icon; nil when it has none or one
    /// this build does not know (the button is then its label).
    /// For a play or pause button that was just pressed: the symbol of the
    /// other, shown until the plugin's answer redraws the tile. Nil for
    /// any other button.
    public static func flippedToggle(_ node: SceneNode) -> String? {
        guard node.type == "action" else { return nil }
        switch node.string("icon") {
        case "pause": return symbols["play"]
        case "play": return symbols["pause"]
        default: return nil
        }
    }

    public static func symbol(_ node: SceneNode) -> String? {
        guard node.type == "action", let name = node.string("icon") else { return nil }
        return symbols[name]
    }

    /// A round button that shows only its icon. One whose icon this build
    /// cannot draw is not round: it falls back to the labelled button.
    public static func isRound(_ node: SceneNode) -> Bool {
        node.type == "action" && node.string("style") == "round" && symbol(node) != nil
    }

    /// `on`: the round button is filled (the main one of its row).
    public static func isOn(_ node: SceneNode) -> Bool {
        if case .bool(let on)? = node.raw["on"] { return on }
        return false
    }
}
