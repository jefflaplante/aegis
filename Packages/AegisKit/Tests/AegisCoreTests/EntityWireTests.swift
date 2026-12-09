import XCTest
@testable import AegisCore

// Home devices: the frames of Conduit's home entities contract (v1) and
// the `entity` scene node. JSON marked "contract" is copied verbatim from
// the contract.

private func decodeFrame(_ json: String) throws -> Inbound {
    try WireCodec.decode(Data(json.utf8))
}

private func entity(_ json: String) throws -> EntityState {
    try JSONDecoder().decode(EntityState.self, from: Data(json.utf8))
}

final class EntityWireTests: XCTestCase {
    func testContractStateFrameDecodes() throws {
        // contract, section 3
        let raw = #"""
        {"type": "entity_state", "snapshot": true, "entities": [
          {"id": "light.kitchen_ceiling", "domain": "light", "name": "Kitchen ceiling",
           "state": "on", "attributes": {"brightness": 62, "color_temp_k": 3000},
           "capabilities": ["on_off", "brightness", "color_temp"],
           "available": true, "controllable": true, "tier": "direct",
           "ts": "2026-01-01T10:00:00Z"}
        ]}
        """#
        let frame = try decodeFrame(raw)
        XCTAssertNil(frame.sessionKey, "entity frames belong to no session")
        guard case .entityState(let state) = frame else { return XCTFail("not entity_state: \(frame)") }
        XCTAssertTrue(state.snapshot)
        let light = try XCTUnwrap(state.entities.first)
        XCTAssertEqual(light.id, "light.kitchen_ceiling")
        XCTAssertEqual(light.domain, "light")
        XCTAssertEqual(light.name, "Kitchen ceiling")
        XCTAssertEqual(light.state, "on")
        XCTAssertEqual(light.brightness, 62)
        XCTAssertEqual(light.colorTempK, 3000)
        XCTAssertTrue(light.has(.onOff))
        XCTAssertTrue(light.has(.brightness))
        XCTAssertTrue(light.has(.colorTemp))
        XCTAssertFalse(light.has(.position))
        XCTAssertTrue(light.available)
        XCTAssertTrue(light.controllable)
        XCTAssertEqual(light.tier, .direct)
        XCTAssertEqual(light.ts, "2026-01-01T10:00:00Z")
    }

    func testContractCommandEncodes() throws {
        // contract, section 4
        let expected = #"""
        {"type": "entity_command", "request_id": "ec_1", "entity": "light.kitchen_ceiling",
         "action": "turn_on", "value": {"brightness": 40}}
        """#
        let out = EntityCommandOut(
            requestID: "ec_1", entity: "light.kitchen_ceiling",
            command: EntityCommand(action: "turn_on", value: ["brightness": .number(40)]))
        let encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: WireCodec.encode(out)) as? NSDictionary)
        let wanted = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(expected.utf8)) as? NSDictionary)
        XCTAssertEqual(encoded, wanted)
    }

    func testCommandCarriesTokenAndCodeAndNeverPrintsTheCode() throws {
        let out = EntityCommandOut(
            requestID: "ec_3", entity: "alarm_control_panel.house", command: EntityControl.disarm,
            confirmToken: "ct_abc", code: "1234")
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: WireCodec.encode(out)) as? [String: Any])
        XCTAssertEqual(object["confirm_token"] as? String, "ct_abc")
        XCTAssertEqual(object["code"] as? String, "1234")
        XCTAssertEqual(object["action"] as? String, "disarm")
        XCTAssertNil(object["value"], "no value object for a command without one")
        XCTAssertFalse(String(describing: out).contains("1234"))
        XCTAssertFalse(String(reflecting: out).contains("1234"))

        let plain = EntityCommandOut(requestID: "ec_4", entity: "switch.desk_lamp", command: EntityCommand(action: "turn_off", value: [:]))
        let plainObject = try XCTUnwrap(JSONSerialization.jsonObject(with: WireCodec.encode(plain)) as? [String: Any])
        XCTAssertNil(plainObject["value"])
        XCTAssertNil(plainObject["code"])
        XCTAssertNil(plainObject["confirm_token"])
    }

    func testContractResultsDecode() throws {
        // contract, section 5
        let ok = try decodeFrame(#"{"type": "entity_result", "request_id": "ec_1", "entity": "light.kitchen_ceiling", "ok": true}"#)
        XCTAssertNil(ok.sessionKey)
        guard case .entityResult(let done) = ok else { return XCTFail("not entity_result: \(ok)") }
        XCTAssertEqual(done, EntityResultIn(requestID: "ec_1", entity: "light.kitchen_ceiling", ok: true))

        let raw = #"""
        {"type": "entity_result", "request_id": "ec_2", "entity": "cover.garage_door", "ok": false,
         "needs": "confirm", "prompt": "Open Garage door?", "confirm_token": "ct_..."}
        """#
        guard case .entityResult(let ask) = try decodeFrame(raw) else { return XCTFail("not entity_result") }
        XCTAssertFalse(ask.ok)
        XCTAssertEqual(ask.needs, .confirm)
        XCTAssertEqual(ask.prompt, "Open Garage door?")
        XCTAssertEqual(ask.confirmToken, "ct_...")

        let failed = try decodeFrame(#"{"type":"entity_result","request_id":"ec_5","entity":"switch.desk_lamp","ok":false,"code":"unavailable","error":"broker offline"}"#)
        guard case .entityResult(let down) = failed else { return XCTFail("not entity_result") }
        XCTAssertEqual(down.code, "unavailable")
        XCTAssertEqual(down.shortMessage, "Device offline")
    }

    func testUnknownFieldsAndValuesNeverFailDecoding() throws {
        let raw = #"""
        {"type": "entity_state", "future": {"x": 1}, "entities": [
          {"id": "light.hall", "state": 1, "tier": "quantum", "capabilities": ["on_off", "teleport", 7],
           "attributes": {"brightness": "40", "new_thing": [1, 2]}, "extra": true},
          {"domain": "light", "name": "no id"},
          "not an object",
          {"id": "sensor.water_flow", "domain": "sensor", "state": 2.5, "available": "yes"}
        ]}
        """#
        guard case .entityState(let frame) = try decodeFrame(raw) else { return XCTFail("not entity_state") }
        XCTAssertFalse(frame.snapshot, "absent snapshot is a delta")
        XCTAssertEqual(frame.entities.map(\.id), ["light.hall", "sensor.water_flow"], "unreadable entries are skipped")
        let hall = frame.entities[0]
        XCTAssertEqual(hall.domain, "light", "domain comes from the id when absent")
        XCTAssertEqual(hall.state, "1")
        XCTAssertNil(hall.tier)
        XCTAssertEqual(hall.capabilities, ["on_off", "teleport"])
        XCTAssertEqual(hall.brightness, 40, "a number sent as text is still read")
        XCTAssertFalse(hall.controllable, "commands only when the gateway says so")
        XCTAssertEqual(frame.entities[1].state, "2.5")
        XCTAssertTrue(frame.entities[1].available, "a malformed flag falls back to its default")

        let odd = try decodeFrame(#"{"type":"entity_result","request_id":"ec_9","ok":false,"needs":"retina_scan","extra":1}"#)
        guard case .entityResult(let result) = odd else { return XCTFail("not entity_result") }
        XCTAssertNil(result.needs)
        XCTAssertEqual(result.needsRaw, "retina_scan")
        XCTAssertEqual(EntityControl.step(for: result, entity: "lock.front_door", command: EntityCommand(action: "unlock"), attempt: 0),
                       .failed("Needs a step this app cannot do"))

        let empty = try decodeFrame(#"{"type":"entity_state"}"#)
        XCTAssertEqual(empty, .entityState(EntityStateIn(snapshot: false, entities: [])))
    }

    func testUnknownEntityAsTheGatewaySendsIt() throws {
        let unknown = try entity(#"{"id": "light.porch", "domain": "light", "name": "", "state": "unknown", "available": false, "controllable": false, "tier": "direct"}"#)
        XCTAssertEqual(unknown, EntityState.unknown(id: "light.porch"))
        XCTAssertEqual(EntityControl.kind(for: unknown, show: .auto), .unavailable)
        XCTAssertEqual(EntityControl.readout(unknown), "unavailable")
        XCTAssertEqual(EntityControl.displayName(label: nil, state: unknown, id: "light.porch"), "light.porch")
    }

    func testHelloDeclaresTheEntitiesCapability() throws {
        XCTAssertEqual(Capability.entities, "entities")
        let hello = ClientHello(client: "aegis-test", version: "1", capabilities: Capability.declared)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: WireCodec.encode(hello)) as? [String: Any])
        let capabilities = try XCTUnwrap(object["capabilities"] as? [String])
        XCTAssertTrue(capabilities.contains("entities"))
        // The ones that were there before are unchanged.
        for kept in [Capability.surfaceV1, Capability.surfaceHomeV1, Capability.sessionInfoV1] {
            XCTAssertTrue(capabilities.contains(kept), kept)
        }
        XCTAssertFalse(ClientNode.declares("entity"), "entity is the gateway's built-in node, not declared by the app")
    }
}

final class EntityNodeTests: XCTestCase {
    private func node(_ json: String) throws -> SceneNode {
        try XCTUnwrap(SceneNode(try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))))
    }

    func testContractNodeDecodes() throws {
        // contract, section 2
        let spec = try XCTUnwrap(EntityNodeSpec(try node(#"{"type": "entity", "entity": "light.kitchen_ceiling", "label": "Ceiling", "show": "auto"}"#)))
        XCTAssertEqual(spec, EntityNodeSpec(entity: "light.kitchen_ceiling", label: "Ceiling", show: .auto))
    }

    func testOptionalPropsAndUnknownShow() throws {
        let bare = try XCTUnwrap(EntityNodeSpec(try node(#"{"type":"entity","entity":"switch.desk_lamp","id":"lamp","tone":"ok"}"#)))
        XCTAssertNil(bare.label)
        XCTAssertEqual(bare.show, .auto)
        let blank = try XCTUnwrap(EntityNodeSpec(try node(#"{"type":"entity","entity":"switch.desk_lamp","label":"  ","show":"hologram"}"#)))
        XCTAssertNil(blank.label, "a blank label falls back to the device's name")
        XCTAssertEqual(blank.show, .auto, "an unknown show reads as auto")
        for show in EntityShow.allCases {
            XCTAssertEqual(EntityNodeSpec(try node(#"{"type":"entity","entity":"fan.attic","show":"\#(show.rawValue)"}"#))?.show, show)
        }
    }

    func testMissingOrInvalidEntityDegrades() throws {
        let long = "light." + String(repeating: "a", count: 91)
        XCTAssertEqual(long.count, 97)
        let bad = [
            #"{"type":"entity"}"#,
            #"{"type":"entity","entity":""}"#,
            #"{"type":"entity","entity":42}"#,
            #"{"type":"entity","entity":"Light.Kitchen"}"#,
            #"{"type":"entity","entity":"kitchen"}"#,
            #"{"type":"entity","entity":"light.kitchen.ceiling"}"#,
            #"{"type":"entity","entity":"light.kitchen ceiling"}"#,
            #"{"type":"entity","entity":"\#(long)"}"#,
            #"{"type":"metric","entity":"light.kitchen_ceiling"}"#,
        ]
        for json in bad {
            XCTAssertNil(EntityNodeSpec(try node(json)), json)
        }
        XCTAssertNotNil(EntityNodeSpec(try node(#"{"type":"entity","entity":"\#(String(long.dropLast()))"}"#)), "96 characters is allowed")
    }

    func testABrokenEntityNodeDoesNotBreakTheScene() throws {
        var state = SurfaceState()
        let raw = #"{"op":"canvas.set","rev":1,"canvas":{"root":{"type":"stack","children":[{"type":"entity"},{"type":"entity","entity":"lock.front_door"},{"type":"text","value":"after"}]}}}"#
        XCTAssertEqual(state.apply(try JSONDecoder().decode(SurfaceOp.self, from: Data(raw.utf8))), .applied)
        let children = try XCTUnwrap(SceneNode(state.canvas?.root)).children
        XCTAssertEqual(children.map(\.type), ["entity", "entity", "text"])
        XCTAssertNil(EntityNodeSpec(children[0]))
        XCTAssertEqual(EntityNodeSpec(children[1])?.entity, "lock.front_door")
    }
}
