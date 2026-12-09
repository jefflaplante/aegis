import XCTest
@testable import AegisCore

// Contract v1.3, section 6: the series `spark` nodes bound to an entity
// draw, and the lenient `history` and `area` fields they come from.

private func entity(_ json: String) throws -> EntityState {
    try JSONDecoder().decode(EntityState.self, from: Data(json.utf8))
}

final class EntitySeriesTests: XCTestCase {
    private let key = EntitySeriesKey(entity: "sensor.desk_plug_power")

    private func power(_ reading: String, history: [Double]? = nil, available: Bool = true, ts: String? = nil) -> EntityState {
        EntityState(
            id: "sensor.desk_plug_power", name: "Desk plug power", state: reading, attributes: ["unit": .string("W")],
            available: available, ts: ts, history: history)
    }

    private func snapshot(_ entities: EntityState...) -> EntityStateIn { EntityStateIn(snapshot: true, entities: entities) }
    private func delta(_ entities: EntityState...) -> EntityStateIn { EntityStateIn(snapshot: false, entities: entities) }

    // MARK: Building the line

    func testSnapshotHistoryReplacesTheLine() {
        var series = EntitySeries()
        series.apply(snapshot(power("3", history: [1, 2, 3])), tracked: [key])
        XCTAssertEqual(series.values(for: key), [1, 2, 3], "ends at the current reading: nothing appended")
        series.apply(delta(power("4")), tracked: [key])
        series.apply(snapshot(power("11", history: [10, 11])), tracked: [key])
        XCTAssertEqual(series.values(for: key), [10, 11], "replaced, not merged")
        series.apply(snapshot(power("12", history: [10, 11])), tracked: [key])
        XCTAssertEqual(series.values(for: key), [10, 11, 12], "a current reading off the end of the history is appended")
    }

    func testWithoutHistoryTheLineStartsFromTheCurrentReading() {
        var series = EntitySeries()
        series.apply(snapshot(power("180")), tracked: [key])
        XCTAssertEqual(series.values(for: key), [180])
        var fresh = EntitySeries()
        fresh.apply(delta(power("181")), tracked: [key])
        XCTAssertEqual(fresh.values(for: key), [181], "a delta starts one too")
        var notNumber = EntitySeries()
        notNumber.apply(snapshot(power("unknown")), tracked: [key])
        XCTAssertEqual(notNumber.values(for: key), [])
        XCTAssertTrue(notNumber.has(key))
    }

    func testAChangeAppendsAndARepeatDoesNot() {
        var series = EntitySeries()
        series.apply(snapshot(power("180", history: [170, 180])), tracked: [key])
        series.apply(delta(power("185", ts: "2026-01-01T10:00:00Z")), tracked: [key])
        XCTAssertEqual(series.values(for: key), [170, 180, 185])
        series.apply(delta(power("185", ts: "2026-01-01T10:00:00Z")), tracked: [key])
        XCTAssertEqual(series.values(for: key), [170, 180, 185], "a re-sent identical state adds nothing")
        series.apply(delta(power("185.0", ts: "2026-01-01T10:00:05Z")), tracked: [key])
        XCTAssertEqual(series.values(for: key), [170, 180, 185], "a new timestamp with the same value adds nothing")
        series.apply(delta(power("idle")), tracked: [key])
        XCTAssertEqual(series.values(for: key), [170, 180, 185], "a reading that is not a number adds nothing")
        series.apply(delta(power("180")), tracked: [key])
        XCTAssertEqual(series.values(for: key), [170, 180, 185, 180], "back to an earlier value is a change")
    }

    func testTheLineIsCappedDroppingTheOldest() {
        var series = EntitySeries()
        let long = (0..<150).map(Double.init)
        series.apply(snapshot(power("149", history: long)), tracked: [key])
        XCTAssertEqual(series.values(for: key).count, EntitySeries.maxPoints)
        XCTAssertEqual(series.values(for: key).first, 30)
        series.apply(delta(power("500")), tracked: [key])
        XCTAssertEqual(series.values(for: key).count, EntitySeries.maxPoints)
        XCTAssertEqual(series.values(for: key).first, 31)
        XCTAssertEqual(series.values(for: key).last, 500)
    }

    func testHistoryIsTheStatesAndNeverReplacesAnAttributeLine() {
        let state = EntitySeriesKey(entity: "climate.hallway")
        let temperature = EntitySeriesKey(entity: "climate.hallway", attribute: "temperature")
        var hallway = EntityState(id: "climate.hallway", state: "20", attributes: ["temperature": .number(20.5)])
        var series = EntitySeries()
        series.apply(snapshot(hallway), tracked: [state, temperature])
        hallway.attributes["temperature"] = .number(21)
        series.apply(delta(hallway), tracked: [state, temperature])
        XCTAssertEqual(series.values(for: temperature), [20.5, 21])

        hallway.history = [18, 19, 20]
        series.apply(snapshot(hallway), tracked: [state, temperature])
        XCTAssertEqual(series.values(for: state), [18, 19, 20], "the state line is replaced")
        XCTAssertEqual(series.values(for: temperature), [20.5, 21], "the attribute line is not")

        var fresh = EntitySeries()
        fresh.apply(snapshot(hallway), tracked: [temperature])
        XCTAssertEqual(fresh.values(for: temperature), [21], "an attribute line starts from the current reading")
        hallway.history = nil
        hallway.attributes["temperature"] = .number(22)
        fresh.apply(delta(hallway), tracked: [temperature])
        XCTAssertEqual(fresh.values(for: temperature), [21, 22], "and grows from deltas")
    }

    func testAttributeReadingsHaveTheirOwnLine() {
        let temperature = EntitySeriesKey(entity: "climate.hallway", attribute: "temperature")
        var hallway = EntityState(id: "climate.hallway", state: "heat", attributes: ["temperature": .number(20.5)])
        var series = EntitySeries()
        series.apply(snapshot(hallway), tracked: [temperature])
        hallway.attributes["temperature"] = .number(21)
        series.apply(delta(hallway), tracked: [temperature])
        hallway.state = "cool"
        series.apply(delta(hallway), tracked: [temperature])
        XCTAssertEqual(series.values(for: temperature), [20.5, 21], "another field changing adds nothing")
        XCTAssertFalse(series.has(EntitySeriesKey(entity: "climate.hallway")), "the state is not followed")
    }

    // MARK: Dropping and going stale

    func testSnapshotDropsEntitiesItNoLongerCarries() {
        let other = EntitySeriesKey(entity: "sensor.water_flow")
        var series = EntitySeries()
        series.apply(snapshot(power("1"), EntityState(id: "sensor.water_flow", state: "2")), tracked: [key, other])
        XCTAssertTrue(series.has(other))
        series.apply(snapshot(power("1")), tracked: [key, other])
        XCTAssertFalse(series.has(other))
        XCTAssertEqual(series.values(for: key), [1])
    }

    func testAReadingNoSparkIsBoundToAnyMoreIsDropped() {
        var series = EntitySeries()
        series.apply(snapshot(power("1")), tracked: [key])
        series.apply(delta(EntityState(id: "sensor.water_flow", state: "2")), tracked: [])
        XCTAssertTrue(series.isEmpty)
    }

    func testOfflineKeepsTheLineAndMarksItStale() {
        var store = EntityStore()
        store.apply(snapshot(power("180", history: [170, 180])), sparks: [key])
        store.apply(delta(power("180", available: false)), sparks: [key])
        XCTAssertEqual(store.series.values(for: key), [170, 180])
        XCTAssertTrue(store.series.isStale(key))
        store.apply(delta(power("190")), sparks: [key])
        XCTAssertFalse(store.series.isStale(key))
        XCTAssertEqual(store.series.values(for: key), [170, 180, 190])

        store.markAllUnavailable()
        XCTAssertTrue(store.series.isStale(key), "a dropped connection keeps the line, stale")
        XCTAssertEqual(store.series.values(for: key), [170, 180, 190])
        store.reset()
        XCTAssertTrue(store.series.isEmpty)
    }

    func testTrackedReadingsAreBounded() {
        let keys = Set((0..<(EntitySeries.maxKeys + 6)).map { EntitySeriesKey(entity: "sensor.s\($0)") })
        let entities = keys.map { EntityState(id: $0.entity, state: "1") }
        var series = EntitySeries()
        series.apply(EntityStateIn(snapshot: true, entities: entities), tracked: keys)
        XCTAssertEqual(series.lines.count, EntitySeries.maxKeys)
    }

    func testStoreWithoutSparksKeepsNoSeries() {
        var store = EntityStore()
        store.apply(snapshot(power("1", history: [1, 2])))
        XCTAssertTrue(store.series.isEmpty, "an older caller, or no spark on screen: nothing kept")
        XCTAssertEqual(store.states["sensor.desk_plug_power"]?.history, [1, 2])
    }

    // MARK: Which readings are followed

    func testSparkKeysAreFoundAnywhereInTheScenes() throws {
        let raw = #"""
        [{"type": "stack", "children": [
           {"type": "spark", "label": "Power", "source": {"entity": "sensor.desk_plug_power"}},
           {"type": "future_container", "slots": {"a": {"type": "spark", "source": {"entity": "climate.hallway", "attribute": "temperature"}}}},
           {"type": "spark", "source": {"entity": "Not An Id"}},
           {"type": "spark", "values": [1, 2]},
           {"type": "metric", "source": {"entity": "sensor.water_flow"}}
         ]},
         {"type": "spark", "source": {"entity": "sensor.desk_plug_power"}}]
        """#
        let roots = try JSONDecoder().decode([JSONValue].self, from: Data(raw.utf8))
        XCTAssertEqual(EntitySourceSpec.sparkKeys(in: roots), [
            EntitySeriesKey(entity: "sensor.desk_plug_power"),
            EntitySeriesKey(entity: "climate.hallway", attribute: "temperature"),
        ])
        XCTAssertEqual(EntitySourceSpec.sparkKeys(in: []), [])
    }

    // MARK: Lenient fields

    func testHistoryDecodesLeniently() throws {
        let base = #""id": "sensor.desk_plug_power", "state": "3""#
        XCTAssertNil(try entity("{\(base)}").history)
        XCTAssertNil(try entity("{\(base), \"history\": null}").history)
        XCTAssertNil(try entity("{\(base), \"history\": \"nope\"}").history)
        XCTAssertNil(try entity("{\(base), \"history\": {\"a\": 1}}").history)
        XCTAssertEqual(try entity("{\(base), \"history\": []}").history, [])
        XCTAssertEqual(try entity("{\(base), \"history\": [1, \"x\", null, 2.5, true, [3]]}").history, [1, 2.5])
        let long = (0..<130).map(String.init).joined(separator: ",")
        let capped = try entity("{\(base), \"history\": [\(long)]}").history
        XCTAssertEqual(capped?.count, EntitySeries.maxPoints)
        XCTAssertEqual(capped?.first, 10, "the newest are kept")
        XCTAssertEqual(try entity("{\(base), \"history\": [1, 2]}").state, "3", "the rest of the entry is unaffected")
    }

    func testAreaDecodesLeniently() throws {
        let base = #""id": "light.kitchen_ceiling", "state": "on""#
        XCTAssertNil(try entity("{\(base)}").area)
        XCTAssertNil(try entity("{\(base), \"area\": 5}").area)
        XCTAssertNil(try entity("{\(base), \"area\": \"  \"}").area)
        XCTAssertNil(try entity("{\(base), \"area\": null}").area)
        XCTAssertEqual(try entity("{\(base), \"area\": \" Kitchen \"}").area, "Kitchen")
        XCTAssertEqual(try entity("{\(base), \"area\": 5}").state, "on", "a bad area does not fail the entry")
    }
}
