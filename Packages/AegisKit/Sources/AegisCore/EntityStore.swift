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

    /// Whether `reported` shows the command took effect. Each number has its
    /// own tolerance (`tolerance(for:unit:)`), so a stale report of a
    /// different target never counts. A device reported `off` need not carry
    /// the attributes guessed for it (an off light usually has no brightness).
    public func isConfirmed(by reported: EntityState) -> Bool {
        if let accepts, !accepts.contains(reported.state) { return false }
        for (key, expected) in attributes {
            if reported.state == "off", reported.attributes[key] == nil { continue }
            if let number = expected.numberValue {
                guard let got = reported.number(key),
                      abs(got - number) <= Self.tolerance(for: key, unit: reported.unit)
                else { return false }
            } else if reported.attributes[key] != expected {
                return false
            }
        }
        return true
    }

    /// How far a reported number may be from the guess and still confirm
    /// it: 1 on the 0-100 scales (the gateway converts device units and
    /// back), half a thermostat step for temperatures, 50 K for colour
    /// temperature, and exact for anything else.
    public static func tolerance(for key: String, unit: String?) -> Double {
        switch key {
        case "brightness", "percentage", "position": return 1
        case "target_temperature", "target_low", "target_high": return EntityControl.temperatureStep(unit: unit) / 2
        case "color_temp_k": return 50
        default: return 0.001
        }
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
    /// Values `spark` nodes bound to an entity draw (contract v1.3).
    public private(set) var series = EntitySeries()
    /// Goes up each time a function here changes anything, and only then.
    /// A copy that was handed to some functions differs from its original
    /// exactly when its revision does, which is how the app decides whether
    /// to publish it without comparing every state and line. It says
    /// nothing about two stores that were built apart, so `==` leaves it out.
    public private(set) var revision = 0

    public init(states: [EntityState] = []) {
        for state in states { self.states[state.id] = state }
    }

    public static func == (lhs: EntityStore, rhs: EntityStore) -> Bool {
        lhs.states == rhs.states && lhs.predictions == rhs.predictions && lhs.series == rhs.series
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
    /// Lines for the readings `track` follows are updated (EntitySeries).
    public mutating func apply(_ frame: EntityStateIn) {
        var changed = series.apply(frame)
        let before = states
        // Guesses are only ever removed here.
        let guesses = predictions.count
        if frame.snapshot {
            var next: [String: EntityState] = [:]
            for entity in frame.entities { next[entity.id] = entity }
            states = next
            predictions.removeAll { next[$0.entityID] == nil }
            if next != before { changed = true }
        } else {
            for entity in frame.entities {
                if before[entity.id] != entity { changed = true }
                states[entity.id] = entity
            }
        }
        for entity in frame.entities { settle(with: entity, previousState: before[entity.id]?.state) }
        if changed || predictions.count != guesses { revision += 1 }
    }

    private mutating func settle(with reported: EntityState, previousState: String?) {
        // A device that went away takes its guesses with it.
        if !reported.available {
            predictions.removeAll { $0.entityID == reported.id }
            return
        }
        // A lock, alarm or cover that reports a NEW state its guess does not
        // expect (`pending` while "disarming" is shown), or an alert
        // (`triggered`, `jammed`), is shown as reported at once: a guess
        // must never mask what the device says. A report that only changed
        // an attribute and still carries the old state keeps the guess
        // until it times out.
        if EntityControl.guardedDomains.contains(reported.domain),
           reported.state != previousState || EntityControl.isAlert(reported) {
            predictions.removeAll { prediction in
                guard prediction.entityID == reported.id, let accepts = prediction.accepts else { return false }
                return !accepts.contains(reported.state)
            }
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
        // A lock or alarm reporting an alert (`jammed`, `triggered`) shows
        // it until the device itself reports otherwise.
        if EntityControl.guardedDomains.contains(base.domain), let reported = states[entity],
           EntityControl.isAlert(reported) {
            return false
        }
        let prediction = EntityPrediction(
            requestID: requestID, entityID: entity, state: guess.state, attributes: guess.attributes,
            accepts: guess.accepts, at: now)
        // A command that asks for what is already reported changes nothing
        // and will get no report back: nothing to guess or to wait for.
        if !isPending(entity), let reported = states[entity], prediction.isConfirmed(by: reported) { return false }
        predictions.append(prediction)
        if predictions.count > Self.maxPredictions {
            predictions.removeFirst(predictions.count - Self.maxPredictions)
        }
        revision += 1
        return true
    }

    /// The gateway answered `requestID`. A failure drops its guess at once.
    /// Success leaves it for the confirming `entity_state` (or the
    /// timeout), unless what is reported already satisfies it.
    public mutating func resolve(requestID: String, ok: Bool) {
        let guesses = predictions.count
        if ok {
            let reported = states
            predictions.removeAll { prediction in
                guard prediction.requestID == requestID, let state = reported[prediction.entityID] else { return false }
                return prediction.isConfirmed(by: state)
            }
        } else {
            predictions.removeAll { $0.requestID == requestID }
        }
        if predictions.count != guesses { revision += 1 }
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
        if !dropped.isEmpty { revision += 1 }
        return Array(dropped)
    }

    // MARK: Connection

    /// The connection dropped: everything shows as unavailable with its
    /// last values, and no guess survives. The next snapshot replaces it.
    public mutating func markAllUnavailable() {
        var changed = !predictions.isEmpty
        for (id, state) in states where state.available {
            states[id]?.available = false
            changed = true
        }
        predictions.removeAll()
        if changed { revision += 1 }
    }

    public mutating func reset() {
        let next = revision + 1
        self = EntityStore()
        revision = next
    }

    // MARK: Spark series

    /// The scenes changed: keep series for `sparks`, the readings `spark`
    /// nodes on them are bound to, and only those.
    public mutating func track(_ sparks: Set<EntitySeriesKey>) {
        if series.track(sparks, states: states) { revision += 1 }
    }
}

/// Lets one toggle through per entity per `interval`, so a double tap or
/// a bouncing touch sends one command.
public struct EntityTapGate: Equatable, Sendable {
    public static let interval: TimeInterval = 0.3
    private var last: [String: Date] = [:]

    public init() {}

    public mutating func allow(_ entity: String, now: Date) -> Bool {
        // Compared as dates, the same way `nextAllowed` computes them, so a
        // command sent exactly at `nextAllowed` passes.
        if let previous = last[entity], now >= previous, now < previous.addingTimeInterval(Self.interval) {
            return false
        }
        last[entity] = now
        if last.count > 128 { last = last.filter { now.timeIntervalSince($0.value) < Self.interval } }
        return true
    }

    /// When the next command to `entity` may pass; nil when it may now.
    public func nextAllowed(_ entity: String, now: Date) -> Date? {
        guard let previous = last[entity], now >= previous else { return nil }
        let next = previous.addingTimeInterval(Self.interval)
        return next > now ? next : nil
    }
}
