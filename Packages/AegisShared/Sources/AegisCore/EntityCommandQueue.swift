import Foundation

/// A command to put on the wire, as `EntityCommandQueue` decided it. The
/// code, when there is one, exists only here and in the frame built from
/// it; the queue keeps no copy, and this type does not print it.
public struct EntityOutgoing: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public var requestID: String
    public var entity: String
    public var command: EntityCommand
    public var confirmToken: String?
    public var code: String?

    public init(requestID: String, entity: String, command: EntityCommand, confirmToken: String? = nil, code: String? = nil) {
        self.requestID = requestID
        self.entity = entity
        self.command = command
        self.confirmToken = confirmToken
        self.code = code
    }

    public var frame: EntityCommandOut {
        EntityCommandOut(requestID: requestID, entity: entity, command: command, confirmToken: confirmToken, code: code)
    }

    public var description: String { frame.description }
    public var debugDescription: String { description }
}

/// A message for one entity's row.
public struct EntityNotice: Equatable, Sendable {
    public var entity: String
    public var text: String
    /// A short "done" ("Activated", "Started") after the gateway accepted
    /// a scene or script `run`, not a problem: shown briefly and not in a
    /// warning colour.
    public var isAcknowledgement: Bool

    public init(entity: String, text: String, isAcknowledgement: Bool = false) {
        self.entity = entity
        self.text = text
        self.isAcknowledgement = isAcknowledgement
    }
}

/// What became of a send.
public enum EntitySendOutcome: Equatable, Sendable {
    /// Put this on the wire.
    case sent(EntityOutgoing)
    /// Kept, to go out later (`flush`): the tap gate was closed, or a
    /// cover is busy with an earlier position.
    case held
    /// Not sent and not kept.
    case refused(EntityRefusal)
}

/// Why a send was refused.
public enum EntityRefusal: Equatable, Sendable {
    /// Unknown, unavailable or read-only.
    case unavailable
    /// A confirmation is open for the device.
    case promptOpen
    /// A lock, alarm or cover is busy with an earlier command.
    case busy
    /// The tap gate dropped a repeat.
    case gated

    /// For a row, when a value the user set could not be sent.
    public var notice: String {
        switch self {
        case .unavailable: return "Not sent: device unavailable"
        case .promptOpen: return "Not sent: a confirmation is open"
        case .busy: return "Not sent: device busy"
        case .gated: return "Not sent"
        }
    }
}

/// What `flush` sent, and rows to tell about held values it had to drop.
public struct EntityFlush: Equatable, Sendable {
    public var sent: [EntityOutgoing] = []
    public var notices: [EntityNotice] = []
}

/// The commands in flight and the one open confirmation: the state machine
/// between a tap and the gateway's answer. A value type with no clock and
/// no network; `AppModel` feeds it events and carries out what it returns.
///
/// Rules (these devices include locks, a garage door and an alarm):
/// - Every first send passes the per-entity tap gate.
/// - Security actions and non-direct tiers are not shown before the
///   gateway accepted them (`EntityControl.predictsOnSend`); a confirmed
///   re-send is. A scene or script `run` is never guessed at all.
/// - A lock, alarm, cover, scene or script with a command in flight or a prompt open
///   takes no further command until it is answered (or let go after
///   `guardedAnswerTimeout`); only a cover position is held for then.
/// - A held value never outlives a later send to the same entity, the
///   entity, the connection, or a cancelled or expired prompt for it.
/// - One prompt at a time. A second request that needs one while a prompt
///   is open fails with a notice; it is never queued for later.
/// - Confirm and cancel name the prompt they answer and do nothing for any
///   other, nor in the prompt's first `promptArmDelay`. A prompt closes by
///   itself after `promptLifetime`.
public struct EntityCommandQueue: Equatable, Sendable {
    /// Taps on a prompt this soon after it appeared are ignored.
    public static let promptArmDelay: TimeInterval = 0.4
    /// An answer that has not come after this long will not come.
    public static let requestLifetime: TimeInterval = 30
    /// A lock, alarm or cover is held while its command is out; with no
    /// answer after this long it is let go again.
    public static let guardedAnswerTimeout: TimeInterval = 10
    /// An open prompt closes after this long: the gateway's token is dead
    /// by then, and a card left on a wall display must not be answered
    /// much later.
    public static let promptLifetime: TimeInterval = 60

    struct Pending: Equatable, Sendable {
        var entity: String
        var command: EntityCommand
        /// Tokens sent with it so far (0 for a first send).
        var attempt: Int
        var sentAt: Date
    }

    /// A value held back (a slider let go again, a thermostat target):
    /// sent no earlier than `at`, and for a lock, alarm or cover not while
    /// it is busy. A newer one replaces it; any send to the entity that
    /// goes out clears it.
    struct Deferred: Equatable, Sendable {
        var command: EntityCommand
        var at: Date
    }

    var pending: [String: Pending] = [:]
    var deferred: [String: Deferred] = [:]
    public private(set) var prompt: EntityPrompt?
    var tapGate = EntityTapGate()

    public init() {}

    /// Whether anything is in flight, waiting or open.
    public var isIdle: Bool { pending.isEmpty && deferred.isEmpty && prompt == nil }

    /// Whether a command to `entity` is out and not yet answered (a prompt
    /// open for it does not count).
    public func isAwaitingAnswer(_ entity: String) -> Bool {
        pending.values.contains { $0.entity == entity }
    }

    /// Whether `entity` has a command in flight or a prompt open.
    public func isBusy(_ entity: String) -> Bool {
        prompt?.entity == entity || pending.values.contains { $0.entity == entity }
    }

    // MARK: User

    /// A gesture asked for `command`. Returns what to send, or nil when it
    /// is not to be sent (unknown, offline or read-only entity, the tap
    /// gate, or a device that is busy).
    ///
    /// `coalesce` (slider releases, thermostat targets): a value the tap
    /// gate would drop is held and sent once the gate allows, and a cover
    /// position set while the cover is busy is held until it is not
    /// (`flush`); a newer value replaces a held one. Without it (switches,
    /// lock/alarm/cover buttons) a repeat is dropped. Any send that goes
    /// out clears a value held for the same entity.
    public mutating func send(
        entity: String, command: EntityCommand, requestID: String, now: Date, store: inout EntityStore,
        coalesce: Bool = false
    ) -> EntityOutgoing? {
        if case .sent(let out) = submit(
            entity: entity, command: command, requestID: requestID, now: now, store: &store, coalesce: coalesce) {
            return out
        }
        return nil
    }

    /// `send`, saying what happened. With `coalesce`, a value a closed tap
    /// gate or a busy lock/alarm/cover would refuse is held instead.
    public mutating func submit(
        entity: String, command: EntityCommand, requestID: String, now: Date, store: inout EntityStore,
        coalesce: Bool = false
    ) -> EntitySendOutcome {
        guard let reported = store.states[entity], reported.available, reported.controllable else {
            return .refused(.unavailable)
        }
        let guarded = EntityControl.guardedDomains.contains(reported.domain)
        if coalesce, guarded, isBusy(entity), prompt?.entity != entity {
            deferred[entity] = Deferred(command: command, at: tapGate.nextAllowed(entity, now: now) ?? now)
            return .held
        }
        if prompt?.entity == entity { return .refused(.promptOpen) }
        if guarded, isBusy(entity) { return .refused(.busy) }
        if coalesce, let at = tapGate.nextAllowed(entity, now: now) {
            deferred[entity] = Deferred(command: command, at: at)
            return .held
        }
        guard tapGate.allow(entity, now: now) else { return .refused(.gated) }
        // Whatever goes out now is the user's latest word: a value still
        // held for the entity is stale.
        deferred[entity] = nil
        if EntityControl.predictsOnSend(reported, action: command.action, confirmed: false) {
            store.applyOptimistic(requestID: requestID, entity: entity, action: command.action, value: command.value, now: now)
        }
        pending[requestID] = Pending(entity: entity, command: command, attempt: 0, sentAt: now)
        return .sent(EntityOutgoing(requestID: requestID, entity: entity, command: command))
    }

    /// The user confirmed prompt `id`, with `code` for a code prompt.
    /// Returns the re-send (same entity, action and value, with the token
    /// and the code), or nil when `id` is not the open prompt, the prompt
    /// is too new, a code is missing, or the device can no longer take it.
    public mutating func confirm(
        id: String, code: String?, requestID: String, now: Date, store: inout EntityStore
    ) -> EntityOutgoing? {
        guard let open = prompt, open.id == id, now.timeIntervalSince(open.shownAt) >= Self.promptArmDelay else { return nil }
        let typed = open.needs == .code ? (code ?? "") : nil
        if let typed, typed.isEmpty { return nil }
        prompt = nil
        guard let reported = store.states[open.entity], reported.available, reported.controllable else { return nil }
        deferred[open.entity] = nil
        if EntityControl.predictsOnSend(reported, action: open.command.action, confirmed: true) {
            store.applyOptimistic(
                requestID: requestID, entity: open.entity, action: open.command.action, value: open.command.value, now: now)
        }
        pending[requestID] = Pending(entity: open.entity, command: open.command, attempt: open.attempt, sentAt: now)
        return EntityOutgoing(
            requestID: requestID, entity: open.entity, command: open.command, confirmToken: open.token, code: typed)
    }

    /// The user closed prompt `id`. False when it was not the open one or
    /// too new to answer.
    @discardableResult
    public mutating func cancel(id: String, now: Date) -> Bool {
        guard let open = prompt, open.id == id, now.timeIntervalSince(open.shownAt) >= Self.promptArmDelay else { return false }
        prompt = nil
        // "Do not do it" covers a value held for the same device.
        deferred[open.entity] = nil
        return true
    }

    /// The user thought better of a command the gateway has not carried out:
    /// one it is to ask about first, or is asking about now. Its answer, if
    /// it still comes, is ignored. A command already confirmed goes on.
    public mutating func withdraw(_ entity: String) {
        pending = pending.filter { !($0.value.entity == entity && $0.value.attempt == 0) }
        if prompt?.entity == entity { prompt = nil }
        deferred[entity] = nil
    }

    // MARK: Gateway

    /// An `entity_result` arrived. Returns a notice for a row, if any. A
    /// result for a request this queue does not hold is ignored.
    public mutating func result(_ result: EntityResultIn, now: Date, store: inout EntityStore) -> EntityNotice? {
        guard let sent = pending.removeValue(forKey: result.requestID) else { return nil }
        store.resolve(requestID: result.requestID, ok: result.ok)
        // A value held behind this command goes out only after an OK. After
        // a failure (or a step the user must take first) it is dropped
        // quietly, so the row keeps the failure's own words.
        if !result.ok { deferred[sent.entity] = nil }
        let name = store.states[sent.entity]?.name
        switch EntityControl.step(
            for: result, entity: sent.entity, name: name, command: sent.command, attempt: sent.attempt, now: now) {
        case .done:
            // A scene or script run was accepted (not finished): say so
            // briefly, since no state change may follow it.
            // So with a door that is unlocked for a moment.
            if sent.command.action == "unlock", EntityID.domain(of: sent.entity) == "button" || store.states[sent.entity]?.unlocksOnly == true {
                return EntityNotice(entity: sent.entity, text: EntityControl.unlockSentText, isAcknowledgement: true)
            }
            guard sent.command.action == "run" else { return nil }
            return EntityNotice(
                entity: sent.entity, text: EntityControl.runAcknowledgement(domain: EntityID.domain(of: sent.entity)),
                isAcknowledgement: true)
        case .failed(let message):
            return EntityNotice(entity: sent.entity, text: message)
        case .ask(let next):
            guard prompt == nil else { return EntityNotice(entity: sent.entity, text: "Another confirmation is open") }
            prompt = next
            return nil
        }
    }

    /// The store changed. An open prompt whose entity is gone or no longer
    /// available is closed, and a held value for such an entity dropped,
    /// each with a notice; nothing is sent.
    public mutating func entitiesChanged(store: EntityStore) -> [EntityNotice] {
        func usable(_ entity: String) -> Bool {
            guard let state = store.states[entity] else { return false }
            return state.available && state.controllable
        }
        var notices: [EntityNotice] = []
        if let open = prompt, !usable(open.entity) {
            prompt = nil
            notices.append(EntityNotice(entity: open.entity, text: "No longer available"))
        }
        for entity in deferred.keys.sorted() where !usable(entity) {
            deferred[entity] = nil
            if !notices.contains(where: { $0.entity == entity }) {
                notices.append(EntityNotice(entity: entity, text: EntityRefusal.unavailable.notice))
            }
        }
        return notices
    }

    /// The connection dropped: nothing in flight, waiting or open survives.
    public mutating func offline(store: inout EntityStore) {
        store.markAllUnavailable()
        pending.removeAll()
        deferred.removeAll()
        prompt = nil
    }

    /// Sends the held values whose time has come. A lock, alarm or cover
    /// still busy keeps its value (sent only after the earlier command's
    /// OK); one that can no longer be sent is
    /// dropped with a notice. `makeID` gives each its request id.
    public mutating func flush(now: Date, makeID: () -> String, store: inout EntityStore) -> EntityFlush {
        let ready = deferred.filter { $0.value.at <= now }.sorted { $0.key < $1.key }
        var result = EntityFlush()
        for (entity, waiting) in ready {
            if EntityControl.guardedDomains.contains(EntityID.domain(of: entity)), isBusy(entity), prompt?.entity != entity {
                continue // sent once the earlier command is answered or let go
            }
            // Still too soon (another send moved the gate): keep waiting.
            if let later = tapGate.nextAllowed(entity, now: now) {
                deferred[entity]?.at = later
                continue
            }
            deferred[entity] = nil
            switch submit(entity: entity, command: waiting.command, requestID: makeID(), now: now, store: &store) {
            case .sent(let out): result.sent.append(out)
            case .held: break
            case .refused(let why): result.notices.append(EntityNotice(entity: entity, text: why.notice))
            }
        }
        return result
    }

    /// Takes back guesses no state confirmed in time and forgets requests
    /// never answered: a lock, alarm or cover after
    /// `guardedAnswerTimeout` (with a notice, so its buttons work again),
    /// anything else after `requestLifetime`. A late answer to a forgotten
    /// request is ignored. Returns notices for the rows concerned.
    public mutating func expire(now: Date, store: inout EntityStore) -> [EntityNotice] {
        let reverted = store.expire(now: now)
        var notices = reverted.sorted().filter { !store.isPending($0) }
            .map { EntityNotice(entity: $0, text: "No response from the device") }
        var unanswered = Set<String>()
        pending = pending.filter { _, sent in
            let age = now.timeIntervalSince(sent.sentAt)
            if EntityControl.guardedDomains.contains(EntityID.domain(of: sent.entity)) {
                guard age < Self.guardedAnswerTimeout else {
                    unanswered.insert(sent.entity)
                    return false
                }
                return true
            }
            return age < Self.requestLifetime
        }
        for entity in unanswered.sorted() {
            // Nothing held behind an unanswered command goes out.
            deferred[entity] = nil
            notices.removeAll { $0.entity == entity }
            // A scene or script may have run all the same: say so.
            let text = EntityControl.runDomains.contains(EntityID.domain(of: entity))
                ? EntityControl.runNoAnswerText
                : EntityID.domain(of: entity) == "button" || store.states[entity]?.unlocksOnly == true ? EntityControl.unlockNoAnswerText : "No answer from the gateway"
            notices.append(EntityNotice(entity: entity, text: text))
        }
        if let open = prompt, now.timeIntervalSince(open.shownAt) >= Self.promptLifetime {
            prompt = nil
            deferred[open.entity] = nil
            notices.removeAll { $0.entity == open.entity }
            notices.append(EntityNotice(entity: open.entity, text: "Confirmation timed out"))
        }
        return notices
    }
}
