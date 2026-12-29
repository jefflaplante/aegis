import AegisCore
import Foundation

/// Invented home devices for `--demo`, and a stand-in for the gateway that
/// carries out commands on them, so the controls can be tried with no
/// gateway. Locks and the garage door ask for a confirmation; disarming the
/// alarm, and arming it away, ask for a code, as a gateway with those tiers
/// would; any code is accepted and none is kept. Arming goes through a
/// five-second exit delay (`arming`). An invented plug's power
/// reading changes every few seconds, for the live values on the Home tile,
/// and an invented attic sensor reports more decimals than anyone reads,
/// for the tile that rounds them (`sig_digits`).
/// A fan, a blind, a reading lamp, a coffee machine and a TV are there for
/// the Styles page, which draws the same devices in every `style` and with
/// both sets of controls (DemoEntityStyles).
/// The scene asks for a confirmation (tier `confirm`); the script runs on a
/// tap (tier `direct`), is `running` for a few seconds, then `idle`.
enum DemoEntities {
    static let powerID = "sensor.desk_plug_power"
    static let atticID = "sensor.attic_temperature"
    static let sceneID = "scene.movie_night"
    static let scriptID = "script.goodnight"
    /// How long the invented alarm panel stays `arming`.
    static let exitDelay: UInt64 = 5_000_000_000
    /// How long the invented script runs.
    static let scriptRunTime: UInt64 = 4_000_000_000

    /// The first `entity_state` frame, as a gateway sends it: with areas,
    /// and with the power reading's history for the spark bound to it.
    static var snapshot: EntityStateIn {
        var entities = (try? JSONDecoder().decode(EntityStateIn.self, from: Data(json.utf8)))?.entities ?? []
        let history = (0..<48).map { power(tick: $0) }
        entities.append(EntityState(
            id: powerID, name: "Desk plug power", state: SceneFormat.number(power(tick: 48)),
            attributes: ["unit": .string("W"), "device_class": .string("power")], available: true,
            controllable: false, tier: .direct, history: history, area: "Office"))
        entities.append(EntityState(
            id: atticID, name: "Attic", state: attic(tick: 48),
            attributes: ["unit": .string("°C"), "device_class": .string("temperature")], available: true,
            controllable: false, tier: .direct, area: "Attic"))
        entities.append(EntityState(
            id: sceneID, name: "Movie night", state: "idle",
            attributes: ["last_run": .string(timestamp(Date().addingTimeInterval(-2 * 3600)))], capabilities: ["run"],
            available: true, controllable: true, tier: .confirm, area: "Living room"))
        entities.append(EntityState(
            id: scriptID, name: "Goodnight", state: "idle", capabilities: ["run"], available: true, controllable: true,
            tier: .direct))
        return EntityStateIn(snapshot: true, entities: entities)
    }

    /// RFC 3339 in UTC, as the gateway writes `last_run`.
    static func timestamp(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }

    /// An invented power draw: a slow swell with a small step pattern.
    static func power(tick: Int) -> Double {
        let swell = 60 * sin(Double(tick) / 4)
        return (180 + swell + Double(tick % 5) * 7).rounded()
    }

    /// The power reading at `tick`, as a delta.
    static func powerDelta(tick: Int, base: EntityState?) -> EntityStateIn? {
        guard var next = base else { return nil }
        next.state = SceneFormat.number(power(tick: tick))
        next.history = nil
        return EntityStateIn(snapshot: false, entities: [next])
    }

    /// An invented attic temperature with four decimals of sensor noise,
    /// as the gateway would pass it on: "17.4375".
    static func attic(tick: Int) -> String {
        let drift = 0.9 * sin(Double(tick) / 9)
        let noise = Double((tick * 37) % 16) / 160
        return String(format: "%.4f", 17.2 + drift + noise)
    }

    /// The attic reading at `tick`, as a delta.
    static func atticDelta(tick: Int, base: EntityState?) -> EntityStateIn? {
        guard var next = base else { return nil }
        next.state = attic(tick: tick)
        return EntityStateIn(snapshot: false, entities: [next])
    }

    private static let json = #"""
    {"type": "entity_state", "snapshot": true, "entities": [
      {"id": "light.kitchen_ceiling", "domain": "light", "name": "Kitchen ceiling", "state": "on",
       "attributes": {"brightness": 62, "color_temp_k": 3000}, "capabilities": ["on_off", "brightness", "color_temp"],
       "available": true, "controllable": true, "tier": "direct", "area": "Kitchen"},
      {"id": "light.reading_lamp", "domain": "light", "name": "Reading lamp", "state": "on",
       "attributes": {"brightness": 30}, "capabilities": ["on_off", "brightness"],
       "available": true, "controllable": true, "tier": "direct", "area": "Living room"},
      {"id": "fan.bedroom", "domain": "fan", "name": "Bedroom fan", "state": "on",
       "attributes": {"percentage": 45}, "capabilities": ["on_off", "percentage"],
       "available": true, "controllable": true, "tier": "direct", "area": "Bedroom"},
      {"id": "switch.coffee_machine", "domain": "switch", "name": "Coffee machine", "state": "off",
       "capabilities": ["on_off"], "available": true, "controllable": true, "tier": "direct", "area": "Kitchen"},
      {"id": "switch.tv", "domain": "switch", "name": "TV", "state": "on",
       "capabilities": ["on_off"], "available": true, "controllable": true, "tier": "direct", "area": "Living room"},
      {"id": "cover.office_blind", "domain": "cover", "name": "Office blind", "state": "open",
       "attributes": {"position": 40}, "capabilities": ["position", "stop"],
       "available": true, "controllable": true, "tier": "direct", "area": "Office"},
      {"id": "light.hall", "domain": "light", "name": "Hall", "state": "off",
       "capabilities": ["on_off"], "available": true, "controllable": true, "tier": "direct"},
      {"id": "switch.desk_lamp", "domain": "switch", "name": "Desk lamp", "state": "on",
       "capabilities": ["on_off"], "available": true, "controllable": true, "tier": "direct"},
      {"id": "switch.water_main", "domain": "switch", "name": "Water main", "state": "on",
       "capabilities": ["on_off"], "available": true, "controllable": false, "tier": "locked"},
      {"id": "cover.garage_door", "domain": "cover", "name": "Garage door", "state": "closed",
       "attributes": {"position": 0}, "capabilities": ["position", "stop"],
       "available": true, "controllable": true, "tier": "confirm", "area": "Garage"},
      {"id": "climate.hallway", "domain": "climate", "name": "Hallway", "state": "heat",
       "attributes": {"temperature": 20.5, "target_temperature": 21, "hvac_action": "heating", "humidity": 44,
                      "unit": "°C", "min": 7, "max": 30},
       "capabilities": ["target_temperature", "hvac_mode"], "available": true, "controllable": true, "tier": "direct",
       "area": "Hallway"},
      {"id": "lock.front_door", "domain": "lock", "name": "Front door", "state": "locked",
       "attributes": {"battery": 81}, "capabilities": ["lock"], "available": true, "controllable": true, "tier": "confirm"},
      {"id": "alarm_control_panel.house", "domain": "alarm_control_panel", "name": "House alarm", "state": "disarmed",
       "capabilities": ["arm"], "available": true, "controllable": true, "tier": "confirm"},
      {"id": "binary_sensor.washer_leak", "domain": "binary_sensor", "name": "Washer leak", "state": "off",
       "attributes": {"device_class": "moisture", "battery": 93}, "available": true, "controllable": false, "tier": "direct"},
      {"id": "sensor.outdoor_temperature", "domain": "sensor", "name": "Outdoor", "state": "11.4",
       "attributes": {"unit": "°C", "device_class": "temperature"}, "available": true, "controllable": false, "tier": "direct"},
      {"id": "sensor.water_flow", "domain": "sensor", "name": "Water flow", "state": "0",
       "attributes": {"unit": "L/min"}, "available": true, "controllable": false, "tier": "direct"}
    ]}
    """#

    /// The second step the stand-in gateway asks for, if any.
    static func needs(_ state: EntityState, command: EntityCommand) -> EntityNeeds? {
        // A scene or script asks only when its tier says so (confirm is
        // the gateway's default for both).
        if command.action == "run" { return state.tier == .direct ? nil : .confirm }
        if command.action == "disarm" { return .code }
        // A panel that wants a code to arm away (contract v1.2).
        if command.action == "arm", command.value?["mode"]?.stringValue == "away" { return .code }
        // The blind is direct-tier: only confirm-tier covers ask.
        if ["lock", "button"].contains(state.domain) || (state.domain == "cover" && state.tier != .direct) {
            return .confirm
        }
        return nil
    }

    /// The prompt, written from the device's own name as the gateway does.
    static func prompt(_ state: EntityState, command: EntityCommand) -> String {
        let name = state.name.isEmpty ? state.id : state.name
        // The gateway's own form (contract v1.5).
        if command.action == "run" {
            return "\(EntityControl.runVerb(domain: state.domain)) \u{201C}\(name)\u{201D} (\(state.id))?"
        }
        if command.action == "disarm" { return "Enter the code to disarm \(name)." }
        if command.action == "arm" { return "Enter the code to arm \(name) (away)." }
        return "\(EntityControl.verb(command.action)) \(name)?"
    }

    /// Where the device ends up once the command has run.
    static func settled(_ base: EntityState, command: EntityCommand) -> EntityState? {
        guard let guess = EntityControl.predict(base, action: command.action, value: command.value) else { return nil }
        var next = base
        for (key, value) in guess.attributes { next.attributes[key] = value }
        if let state = guess.state { next.state = state }
        switch next.state {
        case "opening":
            next.state = "open"
            next.attributes["position"] = .number(100)
        case "closing":
            next.state = "closed"
            next.attributes["position"] = .number(0)
        case "locking": next.state = "locked"
        case "unlocking": next.state = "unlocked"
        case "arming": next.state = "armed_" + (command.value?["mode"]?.stringValue ?? "away")
        case "disarming": next.state = "disarmed"
        default: break
        }
        if next.domain == "cover", let position = next.position, guess.state == nil {
            next.state = position > 0 ? "open" : "closed"
        }
        return next
    }
}

extension AppModel {
    /// Demo mode: the invented devices, and a power and an attic reading
    /// that change every three seconds for as long as the app runs.
    func startDemoEntities() {
        resetEntityStore()
        handleEntityState(DemoEntities.snapshot)
        entityHub.demoTicker?.cancel()
        entityHub.demoTicker = Task { @MainActor [weak self] in
            var tick = 49
            while !Task.isCancelled {
                // A cancelled ticker stops here and never posts into a
                // store that replaced the one it was started for.
                do { try await Task.sleep(nanoseconds: 3_000_000_000) } catch { return }
                guard let self, self.demoActive else { return }
                let base = self.entityHub.store.states[DemoEntities.powerID]
                if let delta = DemoEntities.powerDelta(tick: tick, base: base) { self.handleEntityState(delta) }
                let attic = self.entityHub.store.states[DemoEntities.atticID]
                if let delta = DemoEntities.atticDelta(tick: tick, base: attic) { self.handleEntityState(delta) }
                tick += 1
            }
        }
    }

    /// Demo mode: answers a command after 150 ms the way a gateway would.
    func runDemoEntityCommand(requestID: String, entity: String, command: EntityCommand, confirmed: Bool) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard let self, let base = self.entityHub.store.states[entity] else { return }
            if !confirmed, let needs = DemoEntities.needs(base, command: command) {
                self.handleEntityResult(EntityResultIn(
                    requestID: requestID, entity: entity, ok: false, needs: needs,
                    prompt: DemoEntities.prompt(base, command: command), confirmToken: "ct_demo"))
                return
            }
            self.handleEntityResult(EntityResultIn(requestID: requestID, entity: entity, ok: true))
            if command.action == "run" {
                await self.runDemoRun(base)
                return
            }
            if ["button", "cover"].contains(base.domain), command.value == nil {
                await self.runDemoDoor(base, command: command)
                return
            }
            guard let next = DemoEntities.settled(base, command: command) else { return }
            if command.action == "arm" {
                // An exit delay, as a real panel has: `arming` for a few
                // seconds, with Disarm available, then armed unless
                // disarmed meanwhile.
                var arming = base
                arming.state = "arming"
                self.handleEntityState(EntityStateIn(snapshot: false, entities: [arming]))
                do { try await Task.sleep(nanoseconds: DemoEntities.exitDelay) } catch { return }
                guard self.entityHub.store.states[entity]?.state == "arming" else { return }
            }
            self.handleEntityState(EntityStateIn(snapshot: false, entities: [next]))
        }
    }

    /// Demo mode: a door behind a reader is opened by somebody and falls
    /// shut; a cover takes a while, and stops half way when told to.
    func runDemoDoor(_ base: EntityState, command: EntityCommand) async {
        func say(_ state: String, _ position: Double? = nil) {
            guard var next = entityHub.store.states[base.id] else { return }
            next.state = state
            if let position, next.position != nil { next.attributes["position"] = .number(position) }
            handleEntityState(EntityStateIn(snapshot: false, entities: [next]))
        }
        func after(_ seconds: Double, still state: String) async -> Bool {
            do { try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) } catch { return false }
            return demoActive && entityHub.store.states[base.id]?.state == state
        }
        switch command.action {
        case "unlock":
            guard await after(2, still: "closed") else { return }
            say("open")
            guard await after(4, still: "open") else { return }
            say("closed")
        case "open", "close":
            let up = command.action == "open", moving = up ? "opening" : "closing"
            say(moving, 50)
            guard await after(4, still: moving) else { return }
            say(up ? "open" : "closed", up ? 100 : 0)
        case "stop":
            if ["opening", "closing"].contains(entityHub.store.states[base.id]?.state ?? "") { say("open", 50) }
        default: break
        }
    }

    /// Demo mode: what an accepted scene or script does. A scene only
    /// records when it ran; a script is `running` for a few seconds, then
    /// `idle`. Its state arrives as `entity_state`, as from a gateway.
    func runDemoRun(_ base: EntityState) async {
        var next = base
        next.attributes[base.domain == "automation" ? "last_triggered" : "last_run"] = .string(DemoEntities.timestamp(Date()))
        if base.domain == "script" { next.state = "running" }
        handleEntityState(EntityStateIn(snapshot: false, entities: [next]))
        guard base.domain == "script" else { return }
        do { try await Task.sleep(nanoseconds: DemoEntities.scriptRunTime) } catch { return }
        guard demoActive, var current = entityHub.store.states[base.id], current.state == "running" else { return }
        current.state = "idle"
        handleEntityState(EntityStateIn(snapshot: false, entities: [current]))
    }
}
