import Foundation

/// The app's guess at what a command will do, shown until the gateway
/// confirms it with an `entity_state`, the command fails, or it is too old.
public struct EntityPrediction: Equatable, Sendable {
    public var requestID: String
    public var entityID: String
    /// The state to show, or nil to leave the state as reported.
    public var state: String?
    /// Attributes to show in place of the reported ones.
    public var attributes: [String: JSONValue]
    /// Reported states that confirm the guess (an `opening` cover confirms
    /// `open`). Nil: the state is not part of the guess.
    public var accepts: Set<String>?
    public var at: Date

    public init(
        requestID: String, entityID: String, state: String?, attributes: [String: JSONValue],
        accepts: Set<String>?, at: Date
    ) {
        self.requestID = requestID
        self.entityID = entityID
        self.state = state
        self.attributes = attributes
        self.accepts = accepts
        self.at = at
    }

    /// Whether `reported` shows the command took effect. Numbers match
    /// within 1, which absorbs the gateway's conversion of device units to
    /// 0-100 and back.
    public func isConfirmed(by reported: EntityState) -> Bool {
        if let accepts, !accepts.contains(reported.state) { return false }
        for (key, expected) in attributes {
            if let number = expected.numberValue {
                guard let got = reported.number(key), abs(got - number) <= 1 else { return false }
            } else if reported.attributes[key] != expected {
                return false
            }
        }
        return true
    }

    /// `base` as the guess would leave it.
    func applied(to base: EntityState) -> EntityState {
        var next = base
        if let state { next.state = state }
        for (key, value) in attributes { next.attributes[key] = value }
        return next
    }
}

/// Every entity the app shows, as last reported by the gateway, with the
/// guesses for commands in flight laid over it. A value type with no clock
/// of its own: every function that depends on time takes `now`.
///
/// Gateway-wide: home tiles and every thread's canvas read the same store.
public struct EntityStore: Equatable, Sendable {
    /// A guess no confirming `entity_state` replaced within this long is
    /// dropped and the reported state shows again.
    public static let predictionLifetime: TimeInterval = 3
    /// Guesses kept at most; the oldest go first.
    public static let maxPredictions = 64

    public private(set) var states: [String: EntityState] = [:]
    /// Oldest first.
    public private(set) var predictions: [EntityPrediction] = []

    public init(states: [EntityState] = []) {
        for state in states { self.states[state.id] = state }
    }

    public var isEmpty: Bool { states.isEmpty }

    /// What to draw for `id`: the reported state with any guesses applied
    /// in the order the commands were sent. Nil when nothing was reported.
    public func shown(_ id: String) -> EntityState? {
        guard let base = states[id] else { return nil }
        return predictions.reduce(base) { $1.entityID == id ? $1.applied(to: $0) : $0 }
    }

    /// Whether a command to `id` is waiting for the device to confirm it.
    public func isPending(_ id: String) -> Bool {
        predictions.contains { $0.entityID == id }
    }

    // MARK: Reported state

    /// Applies an `entity_state` frame. A snapshot replaces everything (and
    /// drops guesses for entities no longer shown); a delta merges by id.
    /// A reported state that confirms a guess clears that guess and every
    /// earlier one for the same entity; later guesses stay on top.
    public mutating func apply(_ frame: EntityStateIn) {
        if frame.snapshot {
            var next: [String: EntityState] = [:]
            for entity in frame.entities { next[entity.id] = entity }
            states = next
            predictions.removeAll { next[$0.entityID] == nil }
        } else {
            for entity in frame.entities { states[entity.id] = entity }
        }
        for entity in frame.entities { settle(with: entity) }
    }

    private mutating func settle(with reported: EntityState) {
        // A device that went away takes its guesses with it.
        if !reported.available {
            predictions.removeAll { $0.entityID == reported.id }
            return
        }
        guard let last = predictions.lastIndex(where: { $0.entityID == reported.id && $0.isConfirmed(by: reported) })
        else { return }
        var kept: [EntityPrediction] = []
        for (index, prediction) in predictions.enumerated()
        where !(prediction.entityID == reported.id && index <= last) {
            kept.append(prediction)
        }
        predictions = kept
    }

    // MARK: Guesses

    /// Records what `action` should do to the entity as shown now. False
    /// when there is nothing to guess (the entity is unknown or offline,
    /// or the action has no predictable effect, like `stop`).
    @discardableResult
    public mutating func applyOptimistic(
        requestID: String, entity: String, action: String, value: [String: JSONValue]?, now: Date
    ) -> Bool {
        guard let base = shown(entity), base.available,
              let guess = EntityControl.predict(base, action: action, value: value)
        else { return false }
        predictions.append(EntityPrediction(
            requestID: requestID, entityID: entity, state: guess.state, attributes: guess.attributes,
            accepts: guess.accepts, at: now))
        if predictions.count > Self.maxPredictions {
            predictions.removeFirst(predictions.count - Self.maxPredictions)
        }
        return true
    }

    /// The gateway answered `requestID`. A failure drops its guess at once;
    /// success leaves it for the confirming `entity_state` (or the timeout).
    public mutating func resolve(requestID: String, ok: Bool) {
        guard !ok else { return }
        predictions.removeAll { $0.requestID == requestID }
    }

    /// Drops guesses older than `predictionLifetime` and returns the ids of
    /// the entities that lost one, in no particular order.
    @discardableResult
    public mutating func expire(now: Date) -> [String] {
        var dropped = Set<String>()
        predictions.removeAll { prediction in
            guard now.timeIntervalSince(prediction.at) >= Self.predictionLifetime else { return false }
            dropped.insert(prediction.entityID)
            return true
        }
        return Array(dropped)
    }

    // MARK: Connection

    /// The connection dropped: everything shows as unavailable with its
    /// last values, and no guess survives. The next snapshot replaces it.
    public mutating func markAllUnavailable() {
        for id in states.keys { states[id]?.available = false }
        predictions.removeAll()
    }

    public mutating func reset() { self = EntityStore() }
}

/// Lets one toggle through per entity per `interval`, so a double tap or
/// a bouncing touch sends one command.
public struct EntityTapGate: Equatable, Sendable {
    public static let interval: TimeInterval = 0.3
    private var last: [String: Date] = [:]

    public init() {}

    public mutating func allow(_ entity: String, now: Date) -> Bool {
        if let previous = last[entity], now >= previous, now.timeIntervalSince(previous) < Self.interval {
            return false
        }
        last[entity] = now
        if last.count > 128 { last = last.filter { now.timeIntervalSince($0.value) < Self.interval } }
        return true
    }
}
