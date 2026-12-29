import AegisCore
import AegisScene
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
    /// Commands in flight and the open confirmation, if any.
    @Published public internal(set) var queue = EntityCommandQueue()
    /// Thermostat targets being set with − and +, not sent yet.
    @Published public internal(set) var drafts = ThermostatDrafts()
    /// A short message on a control, by entity id: why its command failed,
    /// or a brief acknowledgement that a scene or script run was accepted.
    @Published public internal(set) var notices: [String: EntityNotice] = [:]
    /// The device whose card of full controls is open (a tile or a pill
    /// held down), if any.
    @Published public internal(set) var detail: EntityNodeSpec?
    /// The device whose confirmation shows beside its icon in the house, and
    /// so not over everything.
    @Published var askedBeside: String?
    /// Demo mode only: changes the invented power reading now and then.
    var demoTicker: Task<Void, Never>?
    /// The readings `spark` nodes on the home screen and every thread's
    /// canvas and widgets are bound to, worked out when a scene changes
    /// (AppModel.scenesChanged), not per device update.
    var sparkKeys: Set<EntitySeriesKey> = []

    public init() {}
}

/// Home devices (Conduit's home entities contract): `entity_state` keeps
/// the store current, a gesture sends `entity_command`, `entity_result`
/// answers it. The rules live in AegisCore (`EntityCommandQueue`,
/// `EntityStore`); this extension wires them to the connection and the hub.
extension AppModel {
    public var entities: EntityStore { entityHub.store }

    /// How long a failure stays on its control.
    static let entityNoticeLifetime: TimeInterval = 4
    /// How long "Activated"/"Started" stays on a scene or script row.
    static let entityAcknowledgementLifetime: TimeInterval = 2

    /// Runs `change` on copies of the store and the queue and publishes
    /// both once.
    @discardableResult
    private func updateEntities<T>(_ change: (inout EntityStore, inout EntityCommandQueue) -> T) -> T {
        var store = entityHub.store
        var queue = entityHub.queue
        let outcome = change(&store, &queue)
        // Published only when something changed: the ticker runs this ten
        // times a second while a command is out. The store counts its own
        // changes, so its states and spark lines are not compared each time.
        if store.revision != entityHub.store.revision { entityHub.store = store }
        if queue != entityHub.queue { entityHub.queue = queue }
        return outcome
    }

    // MARK: From the gateway

    func handleEntityState(_ frame: EntityStateIn) {
        let applying = Perf.begin(.entityState)
        let revision = entityHub.store.revision
        let notices = updateEntities { store, queue -> [EntityNotice] in
            store.apply(frame)
            return queue.entitiesChanged(store: store)
        }
        // The store's revision moves only when something changed: a frame
        // that changed nothing published nothing.
        Perf.end(
            applying, label: entityHub.store.revision == revision ? .skipped : .applied, size: frame.entities.count)
        for notice in notices { showEntityNotice(notice) }
        if !entityHub.drafts.isEmpty {
            var drafts = entityHub.drafts
            drafts.prune(store: entityHub.store)
            if drafts != entityHub.drafts { entityHub.drafts = drafts }
        }
    }

    /// The home screen or a thread's surface changed: the store keeps
    /// series for the readings sparks on any of them (home tiles, every
    /// thread's canvas and widgets) are bound to. Walks the scenes only
    /// here, never per device update.
    func scenesChanged() {
        var roots = home.widgets.map(\.root)
        for thread in threads {
            roots += thread.surface.widgets.map(\.root)
            if let canvas = thread.surface.canvas?.root { roots.append(canvas) }
        }
        let keys = EntitySourceSpec.sparkKeys(in: roots)
        guard keys != entityHub.sparkKeys else { return }
        entityHub.sparkKeys = keys
        var store = entityHub.store
        store.track(keys)
        if store.revision != entityHub.store.revision { entityHub.store = store }
    }

    /// An empty store that follows the sparks on the scenes held now.
    func resetEntityStore() {
        var store = EntityStore()
        store.track(entityHub.sparkKeys)
        entityHub.store = store
    }

    func handleEntityResult(_ result: EntityResultIn) {
        let notice = updateEntities { store, queue in queue.result(result, now: Date(), store: &store) }
        if let notice { showEntityNotice(notice) }
    }

    /// The connection is gone: every device shows as unavailable with its
    /// last values, and nothing in flight survives. The gateway sends a
    /// fresh snapshot after the next `client_hello`.
    func entitiesWentOffline() {
        updateEntities { store, queue in queue.offline(store: &store) }
        if !entityHub.drafts.isEmpty { entityHub.drafts.removeAll() }
    }

    // MARK: Gestures

    /// A switch flipped: sends the opposite of what is shown.
    public func toggleEntity(_ id: String) {
        guard let shown = entityHub.store.shown(id) else { return }
        let command = EntityControl.toggle(shown)
        sendEntityCommand(entity: id, action: command.action, value: command.value)
    }

    public func sendEntityCommand(entity: String, action: String, value: [String: JSONValue]?) {
        sendEntity(EntityCommand(action: action, value: value), to: entity, coalesce: false, reportRefusal: false)
    }

    /// A slider let go. A release too soon after the last send to the
    /// device is not dropped: its value goes out once the gate allows.
    func setEntityLevel(_ id: String, _ command: EntityCommand) {
        sendEntity(command, to: id, coalesce: true, reportRefusal: false)
    }

    /// − or + on a thermostat: shown at once, sent once the presses stop
    /// (ThermostatDrafts).
    func stepThermostat(_ id: String, up: Bool) {
        guard let shown = entityHub.store.shown(id), shown.available, shown.controllable else { return }
        var drafts = entityHub.drafts
        guard drafts.press(shown, up: up, now: Date()) else { return }
        entityHub.drafts = drafts
        ensureEntityTicker()
    }

    /// The thermostat's scale let go at `target`: shown at once and sent
    /// once, with any − or + that follows (ThermostatDrafts).
    func setThermostatTarget(_ id: String, to target: Double) {
        guard let shown = entityHub.store.shown(id), shown.available, shown.controllable else { return }
        var drafts = entityHub.drafts
        guard drafts.set(shown, target: target, now: Date()) else { return }
        entityHub.drafts = drafts
        ensureEntityTicker()
    }

    /// Opens the card with a device's full controls (a tile or pill held).
    func showEntityDetail(_ spec: EntityNodeSpec) {
        entityHub.detail = spec
    }

    func closeEntityDetail() {
        if entityHub.detail != nil { entityHub.detail = nil }
    }

    /// `reportRefusal`: say on the row when the value could not be sent
    /// at all (a thermostat target the user set and is waiting for). A
    /// tap refused by the gate or a busy device is dropped quietly.
    private func sendEntity(_ command: EntityCommand, to entity: String, coalesce: Bool, reportRefusal: Bool) {
        let requestID = "ec_\(UUID().uuidString)"
        let outcome = updateEntities { store, queue in
            queue.submit(entity: entity, command: command, requestID: requestID, now: Date(), store: &store, coalesce: coalesce)
        }
        switch outcome {
        case .sent(let outgoing):
            transmit(outgoing)
        case .held:
            ensureEntityTicker() // goes out from the ticker's flush
        case .refused(let why):
            if reportRefusal { showEntityNotice(EntityNotice(entity: entity, text: why.notice)) }
        }
    }

    /// The user answered prompt `id`. `code` goes into this one frame and
    /// is not kept; an empty code, or an id that is not the open prompt,
    /// does nothing.
    public func confirmEntityPrompt(id: String, code: String?) {
        let requestID = "ec_\(UUID().uuidString)"
        let outgoing = updateEntities { store, queue in
            queue.confirm(id: id, code: code, requestID: requestID, now: Date(), store: &store)
        }
        if let outgoing { transmit(outgoing) }
    }

    public func cancelEntityPrompt(id: String) {
        updateEntities { _, queue in queue.cancel(id: id, now: Date()) }
    }

    /// Takes back a command that the gateway asks about first.
    func withdrawEntityCommand(_ entity: String) {
        updateEntities { _, queue in queue.withdraw(entity) }
    }

    private func transmit(_ outgoing: EntityOutgoing) {
        clearEntityNotice(for: outgoing.entity)
        ensureEntityTicker()
        if demoMode {
            runDemoEntityCommand(
                requestID: outgoing.requestID, entity: outgoing.entity, command: outgoing.command,
                confirmed: outgoing.confirmToken != nil)
            return
        }
        guard connection == .online, let gateway else {
            handleEntityResult(EntityResultIn(requestID: outgoing.requestID, entity: outgoing.entity, ok: false, error: "Not connected"))
            return
        }
        let frame = outgoing.frame
        Task { [weak self] in
            do {
                try await gateway.send(frame)
            } catch {
                self?.handleEntityResult(EntityResultIn(requestID: frame.requestID, entity: frame.entity, ok: false, error: "Not sent"))
            }
        }
    }

    // MARK: Timing

    /// Sends settled thermostat targets and waiting slider values, takes
    /// back guesses the gateway did not confirm in time and forgets
    /// requests it never answered. Runs only while something is pending.
    func ensureEntityTicker() {
        guard entityTicker == nil else { return }
        entityTicker = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard let self else { return }
                self.entityTick(now: Date())
                if self.entityHub.store.predictions.isEmpty, self.entityHub.queue.isIdle, self.entityHub.drafts.isEmpty {
                    self.entityTicker = nil
                    return
                }
            }
        }
    }

    private func entityTick(now: Date) {
        if !entityHub.drafts.isEmpty {
            var drafts = entityHub.drafts
            let settled = drafts.due(now: now, store: entityHub.store)
            if drafts != entityHub.drafts { entityHub.drafts = drafts }
            // Held, not dropped, when the gate is closed (a mode chip was
            // just tapped); a target that cannot go at all says so.
            for item in settled { sendEntity(item.command, to: item.entity, coalesce: true, reportRefusal: true) }
        }
        let flushed = updateEntities { store, queue in
            queue.flush(now: now, makeID: { "ec_\(UUID().uuidString)" }, store: &store)
        }
        for outgoing in flushed.sent { transmit(outgoing) }
        for notice in flushed.notices { showEntityNotice(notice) }
        let notices = updateEntities { store, queue in queue.expire(now: now, store: &store) }
        for notice in notices { showEntityNotice(notice) }
    }

    func showEntityNotice(_ notice: EntityNotice) {
        let entity = notice.entity
        entityHub.notices[entity] = notice
        entityNoticeTimers[entity]?.cancel()
        let lifetime = notice.isAcknowledgement ? AppModel.entityAcknowledgementLifetime : AppModel.entityNoticeLifetime
        entityNoticeTimers[entity] = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(lifetime * 1_000_000_000))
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
