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

    /// Follows `tracked` (as a scene change would), then applies `frame`.
    private func feed(_ series: inout EntitySeries, _ frame: EntityStateIn, _ tracked: Set<EntitySeriesKey>) {
        series.track(tracked, states: [:])
        series.apply(frame)
    }

    private func snapshot(_ entities: EntityState...) -> EntityStateIn { EntityStateIn(snapshot: true, entities: entities) }
    private func delta(_ entities: EntityState...) -> EntityStateIn { EntityStateIn(snapshot: false, entities: entities) }

    // MARK: Building the line

    func testSnapshotHistoryReplacesTheLine() {
        var series = EntitySeries()
        feed(&series, snapshot(power("3", history: [1, 2, 3])), [key])
        XCTAssertEqual(series.values(for: key), [1, 2, 3], "ends at the current reading: nothing appended")
        feed(&series, delta(power("4")), [key])
        feed(&series, snapshot(power("11", history: [10, 11])), [key])
        XCTAssertEqual(series.values(for: key), [10, 11], "replaced, not merged")
        feed(&series, snapshot(power("12", history: [10, 11])), [key])
        XCTAssertEqual(series.values(for: key), [10, 11, 12], "a current reading off the end of the history is appended")
    }

    func testWithoutHistoryTheLineStartsFromTheCurrentReading() {
        var series = EntitySeries()
        feed(&series, snapshot(power("180")), [key])
        XCTAssertEqual(series.values(for: key), [180])
        var fresh = EntitySeries()
        feed(&fresh, delta(power("181")), [key])
        XCTAssertEqual(fresh.values(for: key), [181], "a delta starts one too")
        var notNumber = EntitySeries()
        feed(&notNumber, snapshot(power("unknown")), [key])
        XCTAssertEqual(notNumber.values(for: key), [])
        XCTAssertFalse(notNumber.has(key), "a line is never empty")
    }

    func testAChangeAppendsAndARepeatDoesNot() {
        var series = EntitySeries()
        feed(&series, snapshot(power("180", history: [170, 180])), [key])
        feed(&series, delta(power("185", ts: "2026-01-01T10:00:00Z")), [key])
        XCTAssertEqual(series.values(for: key), [170, 180, 185])
        feed(&series, delta(power("185", ts: "2026-01-01T10:00:00Z")), [key])
        XCTAssertEqual(series.values(for: key), [170, 180, 185], "a re-sent identical state adds nothing")
        feed(&series, delta(power("185.0", ts: "2026-01-01T10:00:05Z")), [key])
        XCTAssertEqual(series.values(for: key), [170, 180, 185], "a new timestamp with the same value adds nothing")
        feed(&series, delta(power("idle")), [key])
        XCTAssertEqual(series.values(for: key), [170, 180, 185], "a reading that is not a number adds nothing")
        feed(&series, delta(power("180")), [key])
        XCTAssertEqual(series.values(for: key), [170, 180, 185, 180], "back to an earlier value is a change")
    }

    func testTheLineIsCappedDroppingTheOldest() {
        var series = EntitySeries()
        let long = (0..<150).map(Double.init)
        feed(&series, snapshot(power("149", history: long)), [key])
        XCTAssertEqual(series.values(for: key).count, EntitySeries.maxPoints)
        XCTAssertEqual(series.values(for: key).first, 30)
        feed(&series, delta(power("500")), [key])
        XCTAssertEqual(series.values(for: key).count, EntitySeries.maxPoints)
        XCTAssertEqual(series.values(for: key).first, 31)
        XCTAssertEqual(series.values(for: key).last, 500)
    }

    func testHistoryIsTheStatesAndNeverReplacesAnAttributeLine() {
        let state = EntitySeriesKey(entity: "climate.hallway")
        let temperature = EntitySeriesKey(entity: "climate.hallway", attribute: "temperature")
        var hallway = EntityState(id: "climate.hallway", state: "20", attributes: ["temperature": .number(20.5)])
        var series = EntitySeries()
        feed(&series, snapshot(hallway), [state, temperature])
        hallway.attributes["temperature"] = .number(21)
        feed(&series, delta(hallway), [state, temperature])
        XCTAssertEqual(series.values(for: temperature), [20.5, 21])

        hallway.history = [18, 19, 20]
        feed(&series, snapshot(hallway), [state, temperature])
        XCTAssertEqual(series.values(for: state), [18, 19, 20], "the state line is replaced")
        XCTAssertEqual(series.values(for: temperature), [20.5, 21], "the attribute line is not")

        var fresh = EntitySeries()
        feed(&fresh, snapshot(hallway), [temperature])
        XCTAssertEqual(fresh.values(for: temperature), [21], "an attribute line starts from the current reading")
        hallway.history = nil
        hallway.attributes["temperature"] = .number(22)
        feed(&fresh, delta(hallway), [temperature])
        XCTAssertEqual(fresh.values(for: temperature), [21, 22], "and grows from deltas")
    }

    func testAttributeReadingsHaveTheirOwnLine() {
        let temperature = EntitySeriesKey(entity: "climate.hallway", attribute: "temperature")
        var hallway = EntityState(id: "climate.hallway", state: "heat", attributes: ["temperature": .number(20.5)])
        var series = EntitySeries()
        feed(&series, snapshot(hallway), [temperature])
        hallway.attributes["temperature"] = .number(21)
        feed(&series, delta(hallway), [temperature])
        hallway.state = "cool"
        feed(&series, delta(hallway), [temperature])
        XCTAssertEqual(series.values(for: temperature), [20.5, 21], "another field changing adds nothing")
        XCTAssertFalse(series.has(EntitySeriesKey(entity: "climate.hallway")), "the state is not followed")
    }

    // MARK: Dropping and going stale

    func testSnapshotDropsEntitiesItNoLongerCarries() {
        let other = EntitySeriesKey(entity: "sensor.water_flow")
        var series = EntitySeries()
        feed(&series, snapshot(power("1"), EntityState(id: "sensor.water_flow", state: "2")), [key, other])
        XCTAssertTrue(series.has(other))
        feed(&series, snapshot(power("1")), [key, other])
        XCTAssertFalse(series.has(other))
        XCTAssertEqual(series.values(for: key), [1])
    }

    func testAReadingNoSparkIsBoundToAnyMoreIsDropped() {
        var series = EntitySeries()
        feed(&series, snapshot(power("1")), [key])
        series.track([], states: [:])
        XCTAssertTrue(series.isEmpty)
    }

    func testAFrameNeverDropsALineItDoesNotConcern() {
        // A spark on a thread that is not on screen is still tracked: a
        // delta for other devices leaves its line alone.
        let other = EntitySeriesKey(entity: "sensor.water_flow")
        var store = EntityStore()
        store.track([key, other])
        store.apply(snapshot(power("1", history: [0, 1]), EntityState(id: "sensor.water_flow", state: "2")))
        store.apply(delta(EntityState(id: "sensor.water_flow", state: "3")))
        store.apply(delta(EntityState(id: "light.hall", state: "on")))
        XCTAssertEqual(store.series.values(for: key), [0, 1])
        XCTAssertEqual(store.series.values(for: other), [2, 3])
    }

    func testOfflineKeepsTheLine() {
        var store = EntityStore()
        store.track([key])
        store.apply(snapshot(power("180", history: [170, 180])))
        store.apply(delta(power("180", available: false)))
        XCTAssertEqual(store.series.values(for: key), [170, 180])
        store.apply(delta(power("190")))
        XCTAssertEqual(store.series.values(for: key), [170, 180, 190])

        store.markAllUnavailable()
        XCTAssertEqual(store.series.values(for: key), [170, 180, 190], "a dropped connection keeps the line")
        store.reset()
        XCTAssertTrue(store.series.isEmpty)
    }

    func testAnUnavailableEntityStartsNoLine() {
        var store = EntityStore()
        store.track([key])
        store.apply(snapshot(power("180", available: false)))
        XCTAssertFalse(store.series.has(key))
        store.apply(delta(power("181", available: false)))
        XCTAssertFalse(store.series.has(key))
        store.apply(delta(power("182")))
        XCTAssertEqual(store.series.values(for: key), [182])
    }

    // MARK: Snapshot first, then the scene that binds it

    func testASceneThatArrivesAfterTheSnapshotStartsFromItsHistory() {
        var store = EntityStore()
        store.apply(snapshot(power("3", history: [1, 2, 3])))
        XCTAssertTrue(store.series.isEmpty, "nothing followed: no line work")
        store.apply(delta(power("5")))
        store.track([key])
        XCTAssertEqual(store.series.values(for: key), [1, 2, 3, 5], "the snapshot's history, then the current reading")
        store.apply(delta(power("6")))
        XCTAssertEqual(store.series.values(for: key), [1, 2, 3, 5, 6])

        let watts = EntitySeriesKey(entity: "sensor.desk_plug_power", attribute: "unit")
        store.track([key, watts])
        XCTAssertFalse(store.series.has(watts), "history is the state's: never seeds an attribute (and W is no number)")
    }

    func testKeptHistoryIsCapped() {
        var long = power("499")
        long.history = (0..<500).map(Double.init) // set directly, past the decoder's cap
        var series = EntitySeries()
        series.apply(snapshot(long))
        XCTAssertEqual(series.snapshotHistory["sensor.desk_plug_power"]?.count, EntitySeries.maxPoints)
        XCTAssertEqual(series.snapshotHistory["sensor.desk_plug_power"]?.first, 380)
        series.track([key], states: ["sensor.desk_plug_power": long])
        XCTAssertEqual(series.values(for: key).count, EntitySeries.maxPoints)
        feed(&series, snapshot(long), [key])
        XCTAssertEqual(series.values(for: key).count, EntitySeries.maxPoints)
        XCTAssertEqual(series.values(for: key).last, 499)
    }

    func testKeptHistoryIsTheLatestSnapshotsOnly() {
        var series = EntitySeries()
        series.apply(snapshot(power("3", history: [1, 2, 3])))
        XCTAssertEqual(series.snapshotHistory["sensor.desk_plug_power"], [1, 2, 3])
        series.apply(snapshot(EntityState(id: "sensor.water_flow", state: "2")))
        XCTAssertTrue(series.snapshotHistory.isEmpty, "dropped with the entity")
        series.apply(snapshot(power("3", history: [1, 2, 3])))
        series.apply(delta(power("4")))
        XCTAssertEqual(series.snapshotHistory["sensor.desk_plug_power"], [1, 2, 3], "a delta does not clear it")
    }

    func testAStoreThatTracksNothingDoesNoLineWork() {
        var store = EntityStore()
        let before = store
        store.apply(delta(power("1")))
        XCTAssertEqual(store.series, before.series)
    }

    func testTrackedReadingsAreBounded() {
        let keys = Set((0..<(EntitySeries.maxKeys + 6)).map { EntitySeriesKey(entity: "sensor.s\($0)") })
        let entities = keys.map { EntityState(id: $0.entity, state: "1") }
        var series = EntitySeries()
        feed(&series, EntityStateIn(snapshot: true, entities: entities), keys)
        XCTAssertEqual(series.lines.count, EntitySeries.maxKeys)
        XCTAssertEqual(series.tracked.count, EntitySeries.maxKeys)
    }

    func testStoreWithoutSparksKeepsNoSeries() {
        var store = EntityStore()
        store.apply(snapshot(power("1", history: [1, 2])))
        XCTAssertTrue(store.series.isEmpty, "no spark on any scene: no line kept")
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
