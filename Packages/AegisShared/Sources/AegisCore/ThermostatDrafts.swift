import Foundation

/// Thermostat targets being set with − and +, before they are sent. Each
/// press steps from the target shown (the draft, else the reported one),
/// within the device's limits, and shows at once; one `set` with the final
/// target goes out `delay` after the last press. So quick presses add up
/// instead of being lost to the tap gate, and the device gets one command.
/// A value type with no clock: time is passed in.
public struct ThermostatDrafts: Equatable, Sendable {
    /// Quiet time after the last press before the target is sent.
    public static let delay: TimeInterval = 0.6

    struct Draft: Equatable, Sendable {
        var target: Double
        var lastPress: Date
    }

    var drafts: [String: Draft] = [:]

    public init() {}

    public var isEmpty: Bool { drafts.isEmpty }

    /// The target to show for `entity` while presses are being collected.
    public func target(for entity: String) -> Double? { drafts[entity]?.target }

    /// `state` as the row should draw it: with the draft target, if any.
    public func applied(to state: EntityState) -> EntityState {
        guard let target = target(for: state.id) else { return state }
        var next = state
        next.attributes["target_temperature"] = .number(target)
        return next
    }

    /// One press of − or +. False when it changes nothing (no single
    /// target, or already at the limit that way).
    @discardableResult
    public mutating func press(_ state: EntityState, up: Bool, now: Date) -> Bool {
        guard let step = EntityControl.stepTarget(applied(to: state), up: up),
              let next = step.value?["target_temperature"]?.numberValue
        else { return false }
        drafts[state.id] = Draft(target: next, lastPress: now)
        return true
    }

    /// The target scale let go at `target`: shown at once and sent like a
    /// run of presses, `delay` later, so a drag followed by a − or + is
    /// still one command. The value is put on the device's step grid and
    /// within its limits. False when it changes nothing (no single target,
    /// or the target shown already).
    @discardableResult
    public mutating func set(_ state: EntityState, target: Double, now: Date) -> Bool {
        guard target.isFinite, let shown = applied(to: state).targetTemperature else { return false }
        let step = EntityControl.temperatureStep(unit: state.unit)
        var next = (target / step).rounded() * step
        if let low = state.minValue { next = max(low, next) }
        if let high = state.maxValue { next = min(high, next) }
        guard abs(next - shown) > 1e-9 else { return false }
        drafts[state.id] = Draft(target: next, lastPress: now)
        return true
    }

    /// The targets whose presses have settled, as the commands to send;
    /// they leave the drafts (the sent command's guess shows from then on).
    /// A target that ended where the device already is sends nothing.
    public mutating func due(now: Date, store: EntityStore) -> [(entity: String, command: EntityCommand)] {
        var out: [(entity: String, command: EntityCommand)] = []
        for (entity, draft) in drafts.sorted(by: { $0.key < $1.key })
        where now >= draft.lastPress.addingTimeInterval(Self.delay) {
            drafts[entity] = nil
            if let reported = store.states[entity]?.targetTemperature, abs(reported - draft.target) < 0.001 { continue }
            out.append((entity: entity, command: EntityCommand(action: "set", value: ["target_temperature": .number(draft.target)])))
        }
        return out
    }

    /// Drops drafts for entities that are gone, unavailable or read-only.
    public mutating func prune(store: EntityStore) {
        drafts = drafts.filter { entity, _ in
            guard let state = store.states[entity] else { return false }
            return state.available && state.controllable
        }
    }

    public mutating func removeAll() { drafts.removeAll() }
}
