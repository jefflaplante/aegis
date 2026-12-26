import XCTest
@testable import AegisCore

// Contract v1.3, section 6: `source` on metric, gauge and spark nodes, and
// the resolver that fills them from the entity store. JSON marked
// "contract" is copied verbatim from the contract.

private func node(_ json: String) throws -> SceneNode {
    let value = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
    return try XCTUnwrap(SceneNode(value))
}

final class EntitySourceTests: XCTestCase {
    private let flow = EntityState(
        id: "sensor.water_flow", name: "Water flow", state: "3.50", attributes: ["unit": .string("L/min")])
    private let hallway = EntityState(
        id: "climate.hallway", name: "Hallway", state: "heat",
        attributes: ["temperature": .number(20.5), "unit": .string("°C"), "hvac_action": .string("heating")],
        capabilities: ["target_temperature"], controllable: true)
    private let door = EntityState(
        id: "sensor.garage_door_word", name: "Garage door", state: "open")
    private let power = EntityState(
        id: "sensor.desk_plug_power", name: "Desk plug power", state: "182", attributes: ["unit": .string("W")])

    private var store: EntityStore { EntityStore(states: [flow, hallway, door, power]) }

    // MARK: Decoding

    func testContractExamplesDecode() throws {
        // contract, section 6
        let metric = try node(#"{"type": "metric", "label": "Flow", "source": {"entity": "sensor.water_flow"}}"#)
        let gauge = try node(#"{"type": "gauge", "label": "Hallway", "min": 10, "max": 30, "source": {"entity": "climate.hallway", "attribute": "temperature"}}"#)
        let spark = try node(#"{"type": "spark", "label": "Power", "source": {"entity": "sensor.desk_plug_power"}}"#)

        XCTAssertEqual(EntitySourceSpec(metric), EntitySourceSpec(entity: "sensor.water_flow"))
        XCTAssertEqual(EntitySourceSpec(gauge), EntitySourceSpec(entity: "climate.hallway", attribute: "temperature"))
        XCTAssertEqual(EntitySourceSpec(spark)?.seriesKey, EntitySeriesKey(entity: "sensor.desk_plug_power"))

        let filled = EntitySourceResolver.resolve(metric, store: store)
        XCTAssertEqual(filled.text, "3.50", "a sensor reading is shown as the gateway wrote it")
        XCTAssertEqual(filled.unit, "L/min")
        XCTAssertTrue(filled.isLive)
        XCTAssertEqual(EntitySourceResolver.resolve(gauge, store: store).number, 20.5)
        XCTAssertEqual(EntitySourceResolver.resolve(spark, store: store).series, [182])
    }

    func testAreaInTheStateFrameDecodes() throws {
        let raw = #"""
        {"type": "entity_state", "snapshot": true, "entities": [
          {"id": "light.kitchen_ceiling", "domain": "light", "name": "Kitchen ceiling", "state": "on",
           "available": true, "controllable": true, "tier": "direct", "area": "Kitchen"}
        ]}
        """#
        let frame = try JSONDecoder().decode(EntityStateIn.self, from: Data(raw.utf8))
        XCTAssertEqual(frame.entities.first?.area, "Kitchen")
    }

    func testSourceIsParsedLeniently() throws {
        let unusable = [
            #"{"type": "metric", "value": "4"}"#,
            #"{"type": "metric", "value": "4", "source": "sensor.water_flow"}"#,
            #"{"type": "metric", "value": "4", "source": {}}"#,
            #"{"type": "metric", "value": "4", "source": {"entity": 7}}"#,
            #"{"type": "metric", "value": "4", "source": {"entity": "Sensor.Water Flow"}}"#,
            #"{"type": "metric", "value": "4", "source": {"entity": "nodot"}}"#,
            #"{"type": "metric", "value": "4", "source": {"entity": "sensor.water_flow", "attribute": 3}}"#,
            #"{"type": "metric", "value": "4", "source": {"entity": "sensor.water_flow", "attribute": " "}}"#,
            #"{"type": "text", "value": "4", "source": {"entity": "sensor.water_flow"}}"#,
            #"{"type": "entity", "entity": "sensor.water_flow", "source": {"entity": "sensor.water_flow"}}"#,
        ]
        for json in unusable {
            let item = try node(json)
            XCTAssertNil(EntitySourceSpec(item), json)
            let shown = EntitySourceResolver.display(item, store: store)
            XCTAssertEqual(shown.node, item, "drawn as if it had no source: \(json)")
            XCTAssertFalse(shown.value.isLive)
            XCTAssertFalse(shown.value.isDimmed)
        }
        let tooLong = "sensor." + String(repeating: "a", count: 90)
        XCTAssertNil(EntitySourceSpec(try node(#"{"type": "gauge", "source": {"entity": "\#(tooLong)"}}"#)))
        let nullAttribute = try node(#"{"type": "metric", "source": {"entity": "sensor.water_flow", "attribute": null}}"#)
        XCTAssertEqual(EntitySourceSpec(nullAttribute), EntitySourceSpec(entity: "sensor.water_flow"))
    }

    // MARK: Without a source nothing changes

    func testNoSourceReturnsTheNodeUntouched() throws {
        let metric = try node(#"{"type": "metric", "label": "Wind", "value": "SW 18", "unit": "km/h", "href": "https://example.com"}"#)
        let gauge = try node(#"{"type": "gauge", "label": "Budget", "value": 72, "max": 100, "unit": "%"}"#)
        let spark = try node(#"{"type": "spark", "label": "Load", "values": [1, 2, 3]}"#)
        for item in [metric, gauge, spark] {
            let shown = EntitySourceResolver.display(item, store: store)
            XCTAssertEqual(shown.node, item)
            XCTAssertEqual(shown.node.raw, item.raw)
            XCTAssertEqual(shown.node.id, item.id)
            XCTAssertFalse(shown.value.isLive)
            XCTAssertFalse(shown.value.isDimmed)
            XCTAssertFalse(shown.value.usesFallback)
        }
        XCTAssertEqual(EntitySourceResolver.resolve(metric, store: store).text, "SW 18")
        XCTAssertEqual(EntitySourceResolver.resolve(metric, store: store).unit, "km/h")
        XCTAssertEqual(EntitySourceResolver.resolve(gauge, store: store).number, 72)
        XCTAssertEqual(EntitySourceResolver.resolve(spark, store: store).series, [1, 2, 3])
    }

    // MARK: Readings

    func testStateAndAttributeReadings() {
        XCTAssertEqual(EntitySourceResolver.reading(flow, attribute: nil), .number(3.5, text: "3.50"))
        XCTAssertEqual(EntitySourceResolver.reading(hallway, attribute: "temperature"), .number(20.5, text: "20.5"))
        XCTAssertEqual(EntitySourceResolver.reading(hallway, attribute: nil), .text("heat"))
        XCTAssertEqual(EntitySourceResolver.reading(hallway, attribute: "hvac_action"), .text("heating"))
        XCTAssertEqual(EntitySourceResolver.reading(hallway, attribute: "humidity"), .missing, "absent")
        XCTAssertEqual(EntitySourceResolver.reading(EntityState(id: "sensor.x", state: "unknown"), attribute: nil), .missing)
        XCTAssertEqual(EntitySourceResolver.reading(EntityState(id: "sensor.x", state: "unavailable"), attribute: nil), .missing)
        XCTAssertEqual(EntitySourceResolver.reading(EntityState(id: "sensor.x", state: " "), attribute: nil), .missing)
        let odd = EntityState(id: "sensor.x", state: "1", attributes: [
            "flag": .bool(true), "list": .array([.number(1)]), "text_number": .string("12.0"), "nothing": .null,
        ])
        XCTAssertEqual(EntitySourceResolver.reading(odd, attribute: "flag"), .text("on"))
        XCTAssertEqual(EntitySourceResolver.reading(odd, attribute: "list"), .missing)
        XCTAssertEqual(EntitySourceResolver.reading(odd, attribute: "text_number"), .number(12, text: "12.0"))
        XCTAssertEqual(EntitySourceResolver.reading(odd, attribute: "nothing"), .missing)
        XCTAssertEqual(EntitySourceResolver.reading(odd, attribute: nil), .number(1, text: "1"))
        XCTAssertEqual(EntitySourceResolver.reading(EntityState(id: "sensor.x", state: "inf"), attribute: nil), .text("inf"))
    }

    func testMetricTakesTheEntityUnitUnlessItSetsItsOwn() throws {
        let own = try node(#"{"type": "metric", "unit": "l/min", "source": {"entity": "sensor.water_flow"}}"#)
        XCTAssertEqual(EntitySourceResolver.resolve(own, store: store).unit, "l/min")
        let attribute = try node(#"{"type": "metric", "source": {"entity": "climate.hallway", "attribute": "temperature"}}"#)
        let filled = EntitySourceResolver.display(attribute, store: store)
        XCTAssertEqual(filled.node.string("value"), "20.5")
        XCTAssertNil(filled.node.string("unit"), "the entity's unit describes its state only (v1.4)")
        XCTAssertEqual(EntitySourceResolver.spoken(filled.value, type: "metric"), "20.5")
        let ownUnit = try node(#"{"type": "metric", "unit": "°C", "source": {"entity": "climate.hallway", "attribute": "temperature"}}"#)
        let withOwn = EntitySourceResolver.display(ownUnit, store: store)
        XCTAssertEqual(withOwn.node.string("unit"), "°C")
        XCTAssertEqual(EntitySourceResolver.spoken(withOwn.value, type: "metric"), "20.5 °C")

        let bareGauge = try node(#"{"type": "gauge", "source": {"entity": "climate.hallway", "attribute": "temperature"}}"#)
        let g = EntitySourceResolver.display(bareGauge, store: store)
        XCTAssertNil(g.value.unit)
        XCTAssertNil(g.node.string("unit"))
        XCTAssertEqual(EntitySourceResolver.spoken(g.value, type: "gauge"), "20.5", "no unit read either")
        let stateGauge = try node(#"{"type": "gauge", "source": {"entity": "sensor.water_flow"}}"#)
        XCTAssertEqual(EntitySourceResolver.display(stateGauge, store: store).node.string("unit"), "L/min",
                       "a state-bound gauge draws the entity's unit, as VoiceOver reads it")
        XCTAssertEqual(EntitySourceResolver.spoken(EntitySourceResolver.resolve(stateGauge, store: store), type: "gauge"),
                       "3.5 L/min", "a state binding reads the entity's unit")
        let none = try node(#"{"type": "metric", "source": {"entity": "sensor.garage_door_word"}}"#)
        XCTAssertNil(EntitySourceResolver.resolve(none, store: store).unit, "the entity has no unit")
    }

    func testNonNumericReadings() throws {
        let metric = try node(#"{"type": "metric", "value": "?", "source": {"entity": "sensor.garage_door_word"}}"#)
        let shownMetric = EntitySourceResolver.resolve(metric, store: store)
        XCTAssertEqual(shownMetric.text, "open", "text in a metric")
        XCTAssertTrue(shownMetric.isLive)
        XCTAssertFalse(shownMetric.usesFallback)

        let gauge = try node(#"{"type": "gauge", "value": 5, "source": {"entity": "sensor.garage_door_word"}}"#)
        let shownGauge = EntitySourceResolver.resolve(gauge, store: store)
        XCTAssertEqual(shownGauge.number, 5, "a gauge stays on its fallback")
        XCTAssertTrue(shownGauge.usesFallback)
        XCTAssertFalse(shownGauge.isLive)
        XCTAssertFalse(shownGauge.isDimmed)

        let bare = try node(#"{"type": "gauge", "unit": "%", "source": {"entity": "sensor.garage_door_word"}}"#)
        let shownBare = EntitySourceResolver.display(bare, store: store)
        XCTAssertNil(shownBare.value.number, "no value")
        XCTAssertNil(shownBare.node.string("unit"), "no unit after the dash")
        XCTAssertEqual(EntitySourceResolver.spoken(shownBare.value, type: "gauge"), "No value")

        let worded = EntityState(id: "sensor.pump_mode", state: "idle", attributes: ["unit": .string("W")])
        let wordMetric = try node(#"{"type": "metric", "source": {"entity": "sensor.pump_mode"}}"#)
        let shownWord = EntitySourceResolver.display(wordMetric, store: EntityStore(states: [worded]))
        XCTAssertEqual(shownWord.node.string("value"), "idle")
        XCTAssertNil(shownWord.node.string("unit"), "no unit after a word")
        XCTAssertEqual(EntitySourceResolver.spoken(shownWord.value, type: "metric"), "idle")

        let spark = try node(#"{"type": "spark", "values": [1, 2], "source": {"entity": "sensor.garage_door_word"}}"#)
        let shownSpark = EntitySourceResolver.resolve(spark, store: store)
        XCTAssertEqual(shownSpark.series, [1, 2])
        XCTAssertTrue(shownSpark.usesFallback)
    }

    func testUnavailableEntityShowsTheFallbackOrADashDimmed() throws {
        var offline = flow
        offline.available = false
        let held = EntityStore(states: [offline])

        let withFallback = try node(#"{"type": "metric", "value": "12", "source": {"entity": "sensor.water_flow"}}"#)
        let a = EntitySourceResolver.resolve(withFallback, store: held)
        XCTAssertEqual(a.text, "12", "never the last value of an offline device")
        XCTAssertTrue(a.isDimmed)
        XCTAssertTrue(a.usesFallback)
        XCTAssertFalse(a.isLive)

        let bare = try node(#"{"type": "metric", "source": {"entity": "sensor.water_flow"}}"#)
        let b = EntitySourceResolver.display(bare, store: held)
        XCTAssertEqual(b.node.string("value"), EntitySourceResolver.emDash)
        XCTAssertNil(b.node.string("unit"), "no unit after a dash")
        XCTAssertTrue(b.value.isDimmed)
        XCTAssertFalse(b.value.usesFallback)
        XCTAssertEqual(EntitySourceResolver.spoken(b.value, type: "metric"), "No value, unavailable")

        let gauge = try node(#"{"type": "gauge", "source": {"entity": "sensor.water_flow"}}"#)
        let g = EntitySourceResolver.display(gauge, store: held)
        XCTAssertNil(g.value.number)
        XCTAssertNil(g.node.raw["value"])
        XCTAssertTrue(g.value.isDimmed)
    }

    func testUnknownEntityIsDrawnLikeAnUnavailableOne() throws {
        let item = try node(#"{"type": "metric", "value": "7", "unit": "W", "source": {"entity": "sensor.not_reported"}}"#)
        let shown = EntitySourceResolver.resolve(item, store: store)
        XCTAssertEqual(shown.text, "7")
        XCTAssertEqual(shown.unit, "W")
        XCTAssertTrue(shown.isDimmed)
        XCTAssertTrue(shown.usesFallback)
        XCTAssertEqual(EntitySourceResolver.spoken(shown, type: "metric"), "7 W, unavailable")
    }

    func testMissingAttributeOnALiveEntityFallsBackWithoutDimming() throws {
        let item = try node(#"{"type": "metric", "source": {"entity": "climate.hallway", "attribute": "humidity"}}"#)
        let shown = EntitySourceResolver.resolve(item, store: store)
        XCTAssertEqual(shown.text, EntitySourceResolver.emDash)
        XCTAssertFalse(shown.isDimmed)
        XCTAssertFalse(shown.isLive)
    }

    func testDisplayWritesTheValueIntoTheNodeAndKeepsItsIdentity() throws {
        let metric = try node(#"{"type": "metric", "label": "Flow", "value": "0", "source": {"entity": "sensor.water_flow"}}"#)
        let m = EntitySourceResolver.display(metric, store: store)
        XCTAssertEqual(m.node.string("value"), "3.50")
        XCTAssertEqual(m.node.string("unit"), "L/min")
        XCTAssertEqual(m.node.string("label"), "Flow")
        XCTAssertEqual(m.node.id, metric.id)

        let gauge = try node(#"{"id": "g1", "type": "gauge", "value": 1, "unit": "°C", "source": {"entity": "climate.hallway", "attribute": "temperature"}}"#)
        let g = EntitySourceResolver.display(gauge, store: store)
        XCTAssertEqual(g.node.number("value"), 20.5)
        XCTAssertEqual(g.node.string("unit"), "°C", "its own unit")
        XCTAssertEqual(g.node.id, "g1")
        XCTAssertEqual(EntitySourceResolver.spoken(g.value, type: "gauge"), "20.5 °C")

        let spark = try node(#"{"type": "spark", "source": {"entity": "sensor.desk_plug_power"}}"#)
        let s = EntitySourceResolver.display(spark, store: store)
        XCTAssertEqual(s.node.numbers("values"), [182])
        XCTAssertEqual(EntitySourceResolver.spoken(s.value, type: "spark"), "182 W")
    }

    func testSparkDrawsTheKeptSeries() throws {
        let key = EntitySeriesKey(entity: "sensor.desk_plug_power")
        var live = EntityStore()
        var seeded = power
        seeded.history = [170, 175, 180]
        live.track([key])
        live.apply(EntityStateIn(snapshot: true, entities: [seeded]))
        let spark = try node(#"{"type": "spark", "values": [1], "source": {"entity": "sensor.desk_plug_power"}}"#)
        XCTAssertEqual(EntitySourceResolver.resolve(spark, store: live).series, [170, 175, 180, 182])

        var offline = power
        offline.available = false
        live.apply(EntityStateIn(snapshot: false, entities: [offline]))
        let dimmed = EntitySourceResolver.resolve(spark, store: live)
        XCTAssertEqual(dimmed.series, [1], "offline: the node's own values")
        XCTAssertTrue(dimmed.isDimmed)
        let bare = try node(#"{"type": "spark", "source": {"entity": "sensor.desk_plug_power"}}"#)
        XCTAssertEqual(EntitySourceResolver.resolve(bare, store: live).series, [170, 175, 180, 182],
                       "no fallback: the line kept from before, dimmed")
    }

    func testSourceNeverMakesAControl() throws {
        // Display only: a bound node holds no `entity` node, so it never
        // loses its link either.
        let item = try node(#"{"type": "metric", "href": "https://example.com", "source": {"entity": "switch.desk_lamp"}}"#)
        XCTAssertFalse(item.contains(type: EntityNodeSpec.nodeType))
        XCTAssertNil(EntityNodeSpec(item))
    }

    // MARK: Areas

    func testAreaJoinsTheSecondaryLine() {
        let named = EntityState(id: "light.kitchen_ceiling", name: "Kitchen ceiling", state: "on", area: "Kitchen")
        XCTAssertEqual(EntityControl.secondaryLine(label: "Ceiling", state: named), "Kitchen ceiling · Kitchen")
        XCTAssertEqual(EntityControl.secondaryLine(label: nil, state: named), "Kitchen")
        XCTAssertEqual(EntityControl.secondaryLine(label: "Kitchen ceiling", state: named), "Kitchen")
        var noArea = named
        noArea.area = nil
        XCTAssertEqual(EntityControl.secondaryLine(label: "Ceiling", state: noArea), "Kitchen ceiling")
        XCTAssertNil(EntityControl.secondaryLine(label: nil, state: noArea), "nothing changes without an area")
        XCTAssertEqual(
            EntityControl.spoken(name: "Ceiling", secondary: "Kitchen ceiling", area: "Kitchen", state: named, id: named.id),
            "Ceiling (Kitchen ceiling), Kitchen, light, on")
        XCTAssertEqual(EntityControl.spoken(name: "Ceiling", secondary: "Kitchen ceiling", state: noArea, id: named.id),
                       "Ceiling (Kitchen ceiling), light, on")
    }
}
