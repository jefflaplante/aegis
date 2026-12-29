import XCTest
@testable import AegisCore

/// The house frames as Conduit writes them (docs/rich-client.md, "House
/// view"), and what the app makes of them. The house is invented.
final class HouseWireTests: XCTestCase {
    private func decode(_ json: String) throws -> Inbound { try WireCodec.decode(Data(json.utf8)) }

    private func json(_ s: String) throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: Data(s.utf8)) }

    private func state(rev: Int64, _ placed: [HousePlaced] = [], plan: String? = "p1") -> HouseStateIn {
        HouseStateIn(plan: plan, rev: rev, placements: placed, editable: true)
    }
    private func at(_ id: String, _ x: Double = 1) -> HousePlaced { HousePlaced(entity: id, floor: "ground", x: x, y: 2, z: 1.2) }

    func testNode() throws {
        XCTAssertEqual(HouseSpec(try XCTUnwrap(SceneNode(json(#"{"type": "house"}"#)))), HouseSpec())
        let full = try json(#"{"type": "house", "house": "cabin", "view": "blueprint", "floor": "upper"}"#)
        XCTAssertEqual(HouseSpec(try XCTUnwrap(SceneNode(full))), HouseSpec(house: "cabin", look: .blueprint, floor: "upper"))
        for bad in ["../x", "", "A", "a/b"] {
            XCTAssertNil(HouseSpec(try XCTUnwrap(SceneNode(json("{\"type\": \"house\", \"house\": \"\(bad)\"}")))), bad)
        }
    }

    func testStateSkipsWhatItCannotRead() throws {
        let frame = try decode(#"""
        {"type": "house_state", "request_id": "r1", "house": "home", "plan": "abc", "rev": 4, "editable": true, "relations": true,
         "placements": [{"entity": "light.den", "floor": "ground", "x": 1, "y": 2, "z": 2.3, "room": "Den", "dx": 0.5, "dy": 0.5, "shows": "light"}, {"entity": 3}],
         "automations": [{"id": "automation.a", "name": "", "triggers": ["binary_sensor.m"], "targets": null}]}
        """#)
        guard case .houseState(let s) = frame else { return XCTFail("\(frame)") }
        XCTAssertEqual(s.placements.map(\.entity), ["light.den"])
        XCTAssertEqual(s.automations, [HouseAutomation(id: "automation.a", name: "automation.a", triggers: ["binary_sensor.m"])])
        XCTAssertEqual([s.plan, s.requestID], ["abc", "r1"])
        XCTAssertTrue(s.editable && s.relations)
        XCTAssertFalse(s.shows || s.outside, "an older gateway does not say")
        XCTAssertEqual(s.placements[0].shows, "light")
    }

    func testPlaceIsFlat() throws {
        let data = try JSONEncoder().encode(HousePlaceOut(requestID: "r", house: "home", placed: at("light.den")))
        let v = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(v["type"] as? String, "house_place")
        XCTAssertEqual(v["entity"] as? String, "light.den")
        XCTAssertEqual(v["z"] as? Double, 1.2)
        XCTAssertNil(v["placed"])
    }

    func testChangesInOrderAndGaps() {
        var c = HouseContents()
        XCTAssertFalse(c.take(HouseChangedIn(rev: 1, placed: at("a"))), "nothing is known yet")
        c.take(state(rev: 1, [at("a")]))
        XCTAssertTrue(c.take(HouseChangedIn(rev: 2, placed: at("b"))))
        XCTAssertTrue(c.take(HouseChangedIn(rev: 2, removed: "a")), "an old one changes nothing")
        XCTAssertEqual(c.placements.map(\.entity), ["a", "b"])
        XCTAssertFalse(c.take(HouseChangedIn(rev: 5, removed: "b")), "3 and 4 are missing")
        c.take(state(rev: 1, []))
        XCTAssertEqual(c.placements.map(\.entity), ["a"], "an answer overtaken by changes is ignored")
    }

    func testOwnChangeShowsAtOnceAndFallsBackWhenRefused() throws {
        var c = HouseContents()
        c.take(state(rev: 1, [at("a", 1)]))
        c.send(.init(requestID: "r1", entity: "a", placed: at("a", 5)))
        XCTAssertEqual(c.placed("a")?.x, 5)
        XCTAssertNil(c.take(HouseResultIn(requestID: "other", ok: true)))
        XCTAssertNotNil(c.take(HouseResultIn(requestID: "r1", ok: false, code: "full")))
        XCTAssertEqual(c.placed("a")?.x, 1)

        c.send(.init(requestID: "r2", entity: "a", placed: nil))
        XCTAssertNil(c.placed("a"))
        XCTAssertEqual(c.take(HouseResultIn(requestID: "r2", ok: true, rev: 2))?.gap, false)
        XCTAssertEqual(c.state?.rev, 2)
        XCTAssertTrue(c.placements.isEmpty)

        c.send(.init(requestID: "r3", entity: "b", placed: at("b")))
        XCTAssertEqual(c.take(HouseResultIn(requestID: "r3", ok: true, rev: 9))?.gap, true)
    }

    func testOfflineKeepsTheHouseButNotTheChange() {
        var c = HouseContents()
        c.take(state(rev: 7, [at("a", 1)]))
        c.send(.init(requestID: "r", entity: "a", placed: at("a", 5)))
        c.offline()
        XCTAssertEqual(c.placed("a")?.x, 1)
        XCTAssertEqual(c.state?.editable, false)
        c.restart(state(rev: 2, [at("a", 3)]))
        XCTAssertEqual(c.placed("a")?.x, 3, "after a reconnect the gateway's word counts, whatever its number")
    }

    func testPlacesOutside() throws {
        guard case .houseState(let s) = try decode(#"""
        {"type": "house_state", "rev": 1, "plan": "p", "outside": true, "placements": [
         {"entity": "light.porch", "floor": "ground", "x": 5.5, "y": -1, "z": 2.4, "room": "Hall", "dx": 0.4, "dy": 0, "ox": 0, "oy": -1},
         {"entity": "light.den", "floor": "ground", "x": 1, "y": 5, "z": 2.4, "room": "Den", "dx": 0.4, "dy": 0.5}]}
        """#) else { return XCTFail() }
        XCTAssertTrue(s.outside)
        XCTAssertEqual(s.placements.map(\.isOutside), [true, false])
        func sent(_ p: HousePlaced) throws -> [String: Any] {
            try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(HousePlaceOut(requestID: "r", house: "home", placed: p))) as? [String: Any])
        }
        XCTAssertEqual(try sent(s.placements[0])["oy"] as? Double, -1)
        XCTAssertNil(try sent(s.placements[1])["oy"])
    }

    func testCamerasHaveIdsOfTheirOwn() throws {
        XCTAssertEqual(HousePlaced.camera("65a0_B-1"), "camera:65a0_B-1")
        XCTAssertEqual(HousePlaced.camera(in: "camera:65a0_B-1"), "65a0_B-1")
        for other in ["camera.porch", "light.den", "camera:", "camera:../x", "camera:a b", ""] {
            XCTAssertNil(HousePlaced.camera(in: other), other)
        }
        let frame = #"{"house":"home","rev":3,"placements":[{"entity":"camera:c1","floor":"g","x":1,"y":2,"z":2}]}"#
        let state = try JSONDecoder().decode(HouseStateIn.self, from: Data(frame.utf8))
        XCTAssertEqual(state.placements.first?.camera, "c1")
        XCTAssertEqual(state.placements.first?.isLight, false)
        // Told only that something changed: nothing to ask for again.
        var contents = HouseContents()
        contents.take(state)
        XCTAssertTrue(contents.take(HouseChangedIn(rev: 4)))
        XCTAssertEqual(contents.placements.count, 1)
        XCTAssertTrue(Capability.declared.contains(Capability.houseCamerasV1))
    }

    func testADoorsCamera() throws {
        let frame = #"{"house":"home","rev":3,"door_cameras":true,"placements":[{"entity":"lock.a","floor":"g","x":1,"y":2,"z":2,"camera":"camera:c1"},{"entity":"lock.b","floor":"g","x":1,"y":2,"z":2}]}"#
        let state = try JSONDecoder().decode(HouseStateIn.self, from: Data(frame.utf8))
        XCTAssertTrue(state.doorCameras)
        XCTAssertEqual(state.placements.map(\.doorCamera), ["camera:c1", nil])
        XCTAssertNil(state.placements[0].camera, "the lock is no camera")
        func sent(_ p: HousePlaced) throws -> [String: Any] {
            try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(HousePlaceOut(requestID: "r", house: "home", placed: p))) as? [String: Any])
        }
        XCTAssertEqual(try sent(state.placements[0])["camera"] as? String, "camera:c1")
        XCTAssertNil(try sent(state.placements[1])["camera"], "nothing said: the gateway keeps what it has")
    }

    func testDeclared() { XCTAssertTrue(Capability.declared.contains(Capability.houseV1)) }

    /// Nothing about it goes to a gateway unless the owner said something.
    func testWhatADeviceShowsAs() throws {
        func sent(_ shows: String?) throws -> [String: Any] {
            let out = HousePlaceOut(requestID: "r", house: "home", placed: HousePlaced(entity: "switch.a", floor: "ground", x: 1, y: 2, z: 3, shows: shows))
            return try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(out)) as? [String: Any])
        }
        XCTAssertNil(try sent(nil)["shows"])
        XCTAssertEqual(try sent("switch")["shows"] as? String, "switch")
        func light(_ id: String, _ shows: String?) -> Bool { HousePlaced(entity: id, floor: "g", x: 0, y: 0, z: 0, shows: shows).isLight }
        XCTAssertTrue(light("switch.a", nil) && light("switch.a", "light") && light("switch.a", "lantern") && light("light.a", "switch"))
        XCTAssertFalse(light("switch.a", "switch") || light("lock.a", "light") || light("fan.a", nil))
    }
}
