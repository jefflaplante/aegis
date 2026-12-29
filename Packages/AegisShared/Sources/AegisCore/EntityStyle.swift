import Foundation

// How an `entity` node is drawn (home contract v1.8): the room it takes
// (`style`), which set of controls a full row has (`control`), and the
// picture that replaces the automatic one (`icon`). All three are optional
// and a value this build does not know reads as absent, so a newer gateway
// never breaks a row.

/// `style`: how much room a device takes.
public enum EntityStyle: String, CaseIterable, Sendable {
    /// The client picks rows, dense or pill from the room the node gets.
    case auto
    /// A full row with the device's controls.
    case rows
    /// One short line with a small control.
    case dense
    /// A square for a wall display. Only ever chosen by the scene.
    case tile
    /// A chip: icon, short label, value.
    case pill
}

/// `control`: the controls of a full row.
public enum EntityControlSet: String, CaseIterable, Sendable {
    /// The row is the level slider, a thermostat is a drag scale, a cover
    /// has up, stop and down buttons.
    case standard = "default"
    /// A bar under the row, a − / + stepper, OPEN / STOP / CLOSE chips.
    case classic
}

/// `icon`: a closed list of pictures the scene can ask for in place of the
/// one picked from the device's kind. The names are the contract's
/// (`surface.EntityIcons` in Conduit); the symbols are this client's.
public enum EntityIconName: String, CaseIterable, Sendable {
    case bulb, pendant, plug, cup, tv, speaker, sofa, bed, car, garage, door, lock, shield, thermo, fan, blinds, drop,
         bolt, washer, tree, gauge, sparkles, play

    /// The SF Symbol: the filled or open variant while the device is
    /// `active` (on, open, running), where the symbol has one.
    public func symbol(active: Bool) -> String {
        switch self {
        case .bulb: return active ? "lightbulb.fill" : "lightbulb"
        case .pendant: return active ? "lamp.ceiling.fill" : "lamp.ceiling"
        case .plug: return active ? "powerplug.fill" : "powerplug"
        case .cup: return active ? "cup.and.saucer.fill" : "cup.and.saucer"
        case .tv: return active ? "tv.fill" : "tv"
        case .speaker: return active ? "hifispeaker.fill" : "hifispeaker"
        case .sofa: return active ? "sofa.fill" : "sofa"
        case .bed: return active ? "bed.double.fill" : "bed.double"
        case .car: return active ? "car.fill" : "car"
        case .garage: return active ? "door.garage.open" : "door.garage.closed"
        case .door: return active ? "door.left.hand.open" : "door.left.hand.closed"
        case .lock: return active ? "lock.fill" : "lock.open"
        case .shield: return active ? "shield.fill" : "shield"
        case .thermo: return "thermometer.medium"
        case .fan: return active ? "fan.fill" : "fan"
        case .blinds: return active ? "blinds.vertical.open" : "blinds.vertical.closed"
        case .drop: return active ? "drop.fill" : "drop"
        case .bolt: return active ? "bolt.fill" : "bolt"
        case .washer: return active ? "washer.fill" : "washer"
        case .tree: return active ? "tree.fill" : "tree"
        case .gauge: return "gauge.medium"
        case .sparkles: return "sparkles"
        case .play: return active ? "play.circle.fill" : "play.circle"
        }
    }
}

/// The room an entity node is given, as far as it is known.
public struct EntitySpace: Equatable, Sendable {
    /// The width offered to the node, in points. Nil before it is measured.
    public var width: Double?
    /// The height of the nearest container that fixes one. Nil when the
    /// container grows with what is in it.
    public var height: Double?
    /// Entity nodes in the node's container, this one included.
    public var count: Int
    /// Columns the container lays them out in.
    public var columns: Int

    /// A touch screen: controls keep a full touch target, so every style
    /// needs more room than with a pointer.
    public var touch: Bool
    /// The text size setting, 1 for the standard size: everything a device
    /// is drawn with grows with it, and so does the room each style needs.
    public var scale: Double

    public init(
        width: Double? = nil, height: Double? = nil, count: Int = 1, columns: Int = 1, touch: Bool = false,
        scale: Double = 1
    ) {
        self.width = width
        self.height = height
        self.count = count
        self.columns = columns
        self.touch = touch
        self.scale = scale
    }

    /// Lines of devices: the count spread over the columns.
    public var lines: Int {
        let count = max(1, count)
        let columns = max(1, columns)
        return (count + columns - 1) / columns
    }
}

extension EntityStyle {
    /// Narrower than this a device is a pill.
    public static let pillWidth: Double = 132
    /// Narrower than this (and not a pill) a device is one dense line.
    public static let denseWidth: Double = 220
    /// The height a full row needs (a light's, with its slider line under
    /// it), with its share of the gaps between rows and of the container's
    /// padding.
    public static let rowHeight: Double = 76
    /// The height a dense line needs, with the same share.
    public static let denseHeight: Double = 52
    /// The same four on a touch screen, where a control is 44 points high.
    public static let touchPillWidth: Double = 180
    public static let touchDenseWidth: Double = 260
    public static let touchRowHeight: Double = 90
    public static let touchDenseHeight: Double = 62
    /// This many lines of devices in one container is a crowd: dense.
    public static let crowdLines = 8

    /// The style to draw. A style the scene names is kept. `auto` picks
    /// from the room: a pill when the node is very narrow or its container
    /// is too short even for dense lines, a dense line when the node is
    /// narrow, the container is too short for full rows, or it holds many
    /// lines of devices, and a full row otherwise. Never `auto`, and a tile
    /// only when the scene asked for one.
    public func resolved(in space: EntitySpace) -> EntityStyle {
        guard self == .auto else { return self }
        let scale = space.scale.isFinite && space.scale > 0 ? space.scale : 1
        let pillWidth = (space.touch ? Self.touchPillWidth : Self.pillWidth) * scale
        let denseWidth = (space.touch ? Self.touchDenseWidth : Self.denseWidth) * scale
        let rowHeight = (space.touch ? Self.touchRowHeight : Self.rowHeight) * scale
        let denseHeight = (space.touch ? Self.touchDenseHeight : Self.denseHeight) * scale
        if let width = space.width, width < pillWidth { return .pill }
        if let height = space.height, height > 0 {
            let each = height / Double(space.lines)
            if each < denseHeight { return .pill }
            if each < rowHeight { return .dense }
        }
        if let width = space.width, width < denseWidth { return .dense }
        if space.lines >= Self.crowdLines { return .dense }
        return .rows
    }
}

/// What a tap on a tile or a pill does.
public enum EntityTap: Equatable, Sendable {
    case command(EntityCommand)
    /// Nothing to send from one tap (a thermostat, an alarm): open the
    /// card with the full controls.
    case detail
    /// A sensor, a read-only or unavailable device, or one that is waiting
    /// for the gateway.
    case none
}

extension EntityControl {
    /// The one thing a tap on a tile or a pill does: flip a switch or a
    /// light, run a scene or script, lock or unlock, open or close a
    /// cover. The same commands a row's own controls send, so the
    /// gateway's confirmations and codes apply unchanged. `shown` is what
    /// is drawn; `reported` is what the gateway last said, and security
    /// commands (lock, cover) are worked out from it, never from a guess.
    public static func tap(shown: EntityState?, reported: EntityState?, show: EntityShow, busy: Bool) -> EntityTap {
        guard let shown, shown.available else { return .none }
        if busy, guardedDomains.contains(shown.domain) { return .none }
        let actual = reported ?? shown
        switch kind(for: shown, show: show) {
        case .toggle, .slider(_, toggle: true):
            return .command(toggle(shown))
        case .slider(_, toggle: false):
            return .command(coverCommand(actual))
        case .buttons:
            return .command(shown.domain == "cover" ? coverCommand(actual) : toggle(shown))
        case .lock:
            return .command(lockCommand(actual))
        case .run:
            return canRun(actual, busy: busy) ? .command(run) : .none
        case .thermostat, .alarm:
            return .detail
        case .value, .indicator, .unavailable:
            return .none
        }
    }

    /// What is said once the gateway has passed a door's unlock on. Whether
    /// the door is locked nobody reports, so nothing claims it.
    public static let unlockSentText = "Unlock sent"
    public static let unlockNoAnswerText = "No answer from the gateway. The door may still have unlocked."

    /// Open or close, the opposite of where the cover is or is going.
    public static func coverCommand(_ state: EntityState) -> EntityCommand {
        EntityCommand(action: ["open", "opening"].contains(state.state) ? "close" : "open")
    }

    /// Whether the device has more than one thing to set, so a card with
    /// the full controls is worth opening from a pill: a level, a cover's
    /// position or stop, a thermostat's target and mode, an alarm's modes.
    public static func hasDetail(_ state: EntityState?, show: EntityShow) -> Bool {
        guard let state, state.available else { return false }
        switch kind(for: state, show: show) {
        case .slider, .thermostat, .alarm: return true
        case .buttons: return state.domain == "cover" && (state.has(.position) || state.has(.stop))
        default: return false
        }
    }

    /// The few characters a pill or a tile shows for the device: a level,
    /// a temperature, a reading, or the state word.
    public static func shortValue(_ state: EntityState?, sigDigits: Int? = nil) -> String {
        guard let state, state.available else { return "\u{2014}" }
        switch state.domain {
        case "light":
            guard state.isOn, let level = state.brightness else { return state.state }
            return "\(format(level))%"
        case "fan":
            guard state.isOn, let level = state.percentage else { return state.state }
            return "\(format(level))%"
        case "cover":
            guard let position = state.position, position > 0, position < 100 else { return state.state }
            return "\(format(position))%"
        case "climate":
            guard let value = state.targetTemperature ?? state.temperature else {
                return state.state.replacingOccurrences(of: "_", with: " ")
            }
            return degrees(value)
        default:
            return readout(state, sigDigits: sigDigits)
        }
    }

    /// "20.5°": a temperature without its scale letter, for tight places.
    public static func degrees(_ value: Double) -> String { "\(format(value))\u{00B0}" }
}

/// A thermostat's range as a horizontal scale: where a temperature sits on
/// it, and which temperature a point on it means.
public struct ThermostatScale: Equatable, Sendable {
    public var low: Double
    public var high: Double
    public var step: Double

    /// 0 at the lowest setting, 1 at the highest; outside values are held
    /// at the ends.
    public func fraction(of value: Double) -> Double {
        guard value.isFinite, high > low else { return 0 }
        return min(1, max(0, (value - low) / (high - low)))
    }

    /// The setting at `fraction` of the scale: on the device's step grid
    /// and within its limits.
    public func value(at fraction: Double) -> Double {
        let clamped = fraction.isFinite ? min(1, max(0, fraction)) : 0
        return snapped(low + clamped * (high - low))
    }

    /// `value` moved to the nearest step and into the limits.
    public func snapped(_ value: Double) -> Double {
        guard value.isFinite else { return low }
        let onGrid = (value / step).rounded() * step
        return min(high, max(low, onGrid))
    }
}

extension EntityControl {
    /// The scale to drag a thermostat's target on. Nil when the device
    /// reports no usable `min` and `max` or has no single target (a low
    /// and high pair): those keep the − / + stepper.
    public static func thermostatScale(_ state: EntityState) -> ThermostatScale? {
        guard state.targetTemperature != nil, let low = state.minValue, let high = state.maxValue,
              low.isFinite, high.isFinite, high > low
        else { return nil }
        return ThermostatScale(low: low, high: high, step: temperatureStep(unit: state.unit))
    }
}
