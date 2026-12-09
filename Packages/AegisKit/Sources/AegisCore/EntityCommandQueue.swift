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

    public init(entity: String, text: String) {
        self.entity = entity
        self.text = text
    }
}

/// The commands in flight and the one open confirmation: the state machine
/// between a tap and the gateway's answer. A value type with no clock and
/// no network; `AppModel` feeds it events and carries out what it returns.
///
/// Rules (these devices include locks, a garage door and an alarm):
/// - Every first send passes the per-entity tap gate.
/// - Security actions and non-direct tiers are not shown before the
///   gateway accepted them (`EntityControl.predictsOnSend`); a confirmed
///   re-send is.
/// - A lock, alarm or cover with a command in flight or a prompt open
///   takes no further command until it is answered.
/// - One prompt at a time. A second request that needs one while a prompt
///   is open fails with a notice; it is never queued for later.
/// - Confirm and cancel name the prompt they answer and do nothing for any
///   other, nor in the prompt's first `promptArmDelay`.
public struct EntityCommandQueue: Equatable, Sendable {
    /// Taps on a prompt this soon after it appeared are ignored.
    public static let promptArmDelay: TimeInterval = 0.4
    /// An answer that has not come after this long will not come.
    public static let requestLifetime: TimeInterval = 30
    /// A lock, alarm or cover is held while its command is out; with no
    /// answer after this long it is let go again.
    public static let guardedAnswerTimeout: TimeInterval = 10

    struct Pending: Equatable, Sendable {
        var entity: String
        var command: EntityCommand
        /// Tokens sent with it so far (0 for a first send).
        var attempt: Int
        var sentAt: Date
    }

    /// A later value for an entity that was sent to too recently (a
    /// slider let go twice in quick succession): sent at `at`, replacing
    /// any earlier one waiting.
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

    /// Whether `entity` has a command in flight or a prompt open.
    public func isBusy(_ entity: String) -> Bool {
        prompt?.entity == entity || pending.values.contains { $0.entity == entity }
    }

    // MARK: User

    /// A gesture asked for `command`. Returns what to send, or nil when it
    /// is not to be sent (unknown, offline or read-only entity, the tap
    /// gate, or a device that is busy).
    ///
    /// `coalesce` (slider releases): a command the tap gate would drop is
    /// kept instead and sent once the gate allows (`flush`), replacing any
    /// earlier one waiting for the same entity, so the last value always
    /// goes out. Without it (switches, lock/alarm/cover buttons) the gate
    /// drops the repeat.
    public mutating func send(
        entity: String, command: EntityCommand, requestID: String, now: Date, store: inout EntityStore,
        coalesce: Bool = false
    ) -> EntityOutgoing? {
        guard let reported = store.states[entity], reported.available, reported.controllable else { return nil }
        if prompt?.entity == entity { return nil }
        if EntityControl.guardedDomains.contains(reported.domain), isBusy(entity) { return nil }
        if coalesce, let at = tapGate.nextAllowed(entity, now: now) {
            deferred[entity] = Deferred(command: command, at: at)
            return nil
        }
        // A send that goes out now makes a waiting one stale.
        if coalesce { deferred[entity] = nil }
        guard tapGate.allow(entity, now: now) else { return nil }
        if EntityControl.predictsOnSend(reported, action: command.action, confirmed: false) {
            store.applyOptimistic(requestID: requestID, entity: entity, action: command.action, value: command.value, now: now)
        }
        pending[requestID] = Pending(entity: entity, command: command, attempt: 0, sentAt: now)
        return EntityOutgoing(requestID: requestID, entity: entity, command: command)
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
        store.applyOptimistic(
            requestID: requestID, entity: open.entity, action: open.command.action, value: open.command.value, now: now)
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
        return true
    }

    // MARK: Gateway

    /// An `entity_result` arrived. Returns a notice for a row, if any. A
    /// result for a request this queue does not hold is ignored.
    public mutating func result(_ result: EntityResultIn, now: Date, store: inout EntityStore) -> EntityNotice? {
        guard let sent = pending.removeValue(forKey: result.requestID) else { return nil }
        store.resolve(requestID: result.requestID, ok: result.ok)
        let name = store.states[sent.entity]?.name
        switch EntityControl.step(
            for: result, entity: sent.entity, name: name, command: sent.command, attempt: sent.attempt, now: now) {
        case .done:
            return nil
        case .failed(let message):
            return EntityNotice(entity: sent.entity, text: message)
        case .ask(let next):
            guard prompt == nil else { return EntityNotice(entity: sent.entity, text: "Another confirmation is open") }
            prompt = next
            return nil
        }
    }

    /// The store changed. An open prompt whose entity is gone or no longer
    /// available is closed, with a notice; nothing is sent.
    public mutating func entitiesChanged(store: EntityStore) -> EntityNotice? {
        guard let open = prompt else { return nil }
        if let state = store.states[open.entity], state.available, state.controllable { return nil }
        prompt = nil
        return EntityNotice(entity: open.entity, text: "No longer available")
    }

    /// The connection dropped: nothing in flight, waiting or open survives.
    public mutating func offline(store: inout EntityStore) {
        store.markAllUnavailable()
        pending.removeAll()
        deferred.removeAll()
        prompt = nil
    }

    /// Sends the waiting slider values whose time has come. `makeID` gives
    /// each its request id.
    public mutating func flush(now: Date, makeID: () -> String, store: inout EntityStore) -> [EntityOutgoing] {
        let ready = deferred.filter { $0.value.at <= now }.sorted { $0.key < $1.key }
        var out: [EntityOutgoing] = []
        for (entity, waiting) in ready {
            // Still too soon (another send moved the gate): keep waiting.
            if let later = tapGate.nextAllowed(entity, now: now) {
                deferred[entity]?.at = later
                continue
            }
            deferred[entity] = nil
            if let sent = send(entity: entity, command: waiting.command, requestID: makeID(), now: now, store: &store) {
                out.append(sent)
            }
        }
        return out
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
            notices.removeAll { $0.entity == entity }
            notices.append(EntityNotice(entity: entity, text: "No answer from the gateway"))
        }
        return notices
    }
}
