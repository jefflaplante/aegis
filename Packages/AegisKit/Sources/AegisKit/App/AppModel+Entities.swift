import AegisCore
import Foundation

/// The home devices the app shows, published apart from `AppModel` so a
/// device changing redraws only the entity controls and not every view
/// that watches the model (a streaming reply changes the model many times
/// a second).
@MainActor
public final class EntityHub: ObservableObject {
    /// The gateway's latest state of every entity on a scene this app
    /// shows, with guesses for commands in flight laid over it.
    /// Gateway-wide: home tiles and every thread's canvas share it.
    @Published public internal(set) var store = EntityStore()
    /// A confirmation or code the gateway asked for, shown over everything.
    @Published public internal(set) var prompt: EntityPrompt?
    /// A short message on a control whose command failed, by entity id.
    @Published public internal(set) var notices: [String: String] = [:]

    public init() {}
}

/// A command sent and not answered yet. Never holds a code.
struct PendingEntityCommand {
    var entity: String
    var command: EntityCommand
    /// Tokens sent with it so far (0 for a first send).
    var attempt: Int
    var sentAt: Date
}

/// Home devices (Conduit's home entities contract): `entity_state` keeps
/// the store current, a gesture sends `entity_command`, `entity_result`
/// answers it. The gateway decides everything; this app guesses the
/// outcome so a tap shows at once, and takes the guess back when the
/// gateway says no or the device does not follow within three seconds.
extension AppModel {
    public var entities: EntityStore { entityHub.store }

    /// How long a failure stays on its control.
    static let entityNoticeLifetime: TimeInterval = 4
    /// An answer that has not come after this long will not come.
    static let entityRequestLifetime: TimeInterval = 30

    // MARK: From the gateway

    func handleEntityState(_ frame: EntityStateIn) {
        var next = entityHub.store
        next.apply(frame)
        entityHub.store = next
    }

    func handleEntityResult(_ result: EntityResultIn) {
        guard let pending = entityRequests.removeValue(forKey: result.requestID) else { return }
        var next = entityHub.store
        next.resolve(requestID: result.requestID, ok: result.ok)
        entityHub.store = next
        switch EntityControl.step(for: result, entity: pending.entity, command: pending.command, attempt: pending.attempt) {
        case .done:
            break
        case .ask(let prompt):
            entityHub.prompt = prompt
        case .failed(let message):
            showEntityNotice(message, for: pending.entity)
        }
    }

    /// The connection is gone: every device shows as unavailable with its
    /// last values, and nothing in flight survives. The gateway sends a
    /// fresh snapshot after the next `client_hello`.
    func entitiesWentOffline() {
        var next = entityHub.store
        next.markAllUnavailable()
        entityHub.store = next
        entityRequests.removeAll()
        entityHub.prompt = nil
    }

    // MARK: Gestures

    /// A switch flipped: sends the opposite of what is shown, at most once
    /// per entity every 300 ms.
    public func toggleEntity(_ id: String) {
        guard let shown = entityHub.store.shown(id), entityTapGate.allow(id, now: Date()) else { return }
        let command = EntityControl.toggle(shown)
        sendEntityCommand(entity: id, action: command.action, value: command.value)
    }

    public func sendEntityCommand(entity: String, action: String, value: [String: JSONValue]?) {
        dispatchEntityCommand(EntityCommand(action: action, value: value), entity: entity, token: nil, code: nil, attempt: 0)
    }

    /// The user answered the prompt. `code` is used for this one frame and
    /// not kept; an empty code leaves the prompt open.
    public func confirmEntityPrompt(code: String?) {
        guard let prompt = entityHub.prompt else { return }
        let typed = prompt.needs == .code ? (code ?? "") : nil
        if let typed, typed.isEmpty { return }
        entityHub.prompt = nil
        dispatchEntityCommand(prompt.command, entity: prompt.entity, token: prompt.token, code: typed, attempt: prompt.attempt)
    }

    public func cancelEntityPrompt() {
        entityHub.prompt = nil
    }

    private func dispatchEntityCommand(_ command: EntityCommand, entity: String, token: String?, code: String?, attempt: Int) {
        guard let shown = entityHub.store.shown(entity), shown.available, shown.controllable else { return }
        let requestID = "ec_\(UUID().uuidString)"
        var next = entityHub.store
        next.applyOptimistic(requestID: requestID, entity: entity, action: command.action, value: command.value, now: Date())
        entityHub.store = next
        clearEntityNotice(for: entity)
        ensureEntityTicker()

        if demoMode {
            entityRequests[requestID] = PendingEntityCommand(entity: entity, command: command, attempt: attempt, sentAt: Date())
            runDemoEntityCommand(requestID: requestID, entity: entity, command: command, confirmed: token != nil)
            return
        }
        guard connection == .online, let gateway else {
            next.resolve(requestID: requestID, ok: false)
            entityHub.store = next
            showEntityNotice("Not connected", for: entity)
            return
        }
        entityRequests[requestID] = PendingEntityCommand(entity: entity, command: command, attempt: attempt, sentAt: Date())
        let frame = EntityCommandOut(requestID: requestID, entity: entity, command: command, confirmToken: token, code: code)
        Task { [weak self] in
            do {
                try await gateway.send(frame)
            } catch {
                self?.handleEntityResult(EntityResultIn(requestID: requestID, entity: entity, ok: false, error: "Not sent"))
            }
        }
    }

    // MARK: Timing

    /// Drops guesses the gateway did not confirm in time and requests it
    /// never answered. Runs only while something is in flight.
    func ensureEntityTicker() {
        guard entityTicker == nil else { return }
        entityTicker = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard let self else { return }
                let now = Date()
                var next = self.entityHub.store
                let reverted = next.expire(now: now)
                if !reverted.isEmpty {
                    self.entityHub.store = next
                    for id in reverted where !next.isPending(id) { self.showEntityNotice("No response from the device", for: id) }
                }
                self.entityRequests = self.entityRequests.filter {
                    now.timeIntervalSince($0.value.sentAt) < AppModel.entityRequestLifetime
                }
                if next.predictions.isEmpty, self.entityRequests.isEmpty {
                    self.entityTicker = nil
                    return
                }
            }
        }
    }

    func showEntityNotice(_ text: String, for entity: String) {
        entityHub.notices[entity] = text
        entityNoticeTimers[entity]?.cancel()
        entityNoticeTimers[entity] = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(AppModel.entityNoticeLifetime * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.entityHub.notices[entity] = nil
            self.entityNoticeTimers[entity] = nil
        }
    }

    private func clearEntityNotice(for entity: String) {
        entityNoticeTimers[entity]?.cancel()
        entityNoticeTimers[entity] = nil
        entityHub.notices[entity] = nil
    }
}
