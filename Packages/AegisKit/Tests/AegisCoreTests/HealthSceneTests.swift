import XCTest
@testable import AegisCore

// The health scene nodes as they are read before drawing. Invented figures.

final class HealthSceneTests: XCTestCase {
    private func node(_ json: String) throws -> SceneNode {
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        return try XCTUnwrap(SceneNode(value))
    }

    func testTheCapabilityIsDeclared() {
        XCTAssertEqual(Capability.surfaceHealthV1, "surface.health.v1")
        XCTAssertTrue(Capability.declared.contains(Capability.surfaceHealthV1))
    }

    func testRings() throws {
        let spec = RingsSpec(try node("""
        {"type":"rings","rings":[
          {"label":"Move","value":460,"goal":500,"unit":"kcal","tone":"crit"},
          {"label":"Exercise","value":45,"goal":30,"unit":"min"},
          {"label":"Stand","value":0,"goal":12,"unit":"h"},
          {"label":"Fourth","value":1,"goal":1}]}
        """))
        XCTAssertEqual(spec.rings.count, 3)
        XCTAssertFalse(spec.small)
        XCTAssertEqual(spec.rings[0].turns, 0.92, accuracy: 0.0001)
        XCTAssertEqual(spec.rings[0].figure, "460 of 500 kcal")
        XCTAssertEqual(spec.rings[0].tone, .crit)
        XCTAssertEqual(spec.rings[0].percent, 92)
        // Past the goal: round again.
        XCTAssertEqual(spec.rings[1].turns, 1.5, accuracy: 0.0001)
        XCTAssertEqual(spec.rings[2].turns, 0)
        XCTAssertTrue(spec.spoken.hasPrefix("Move 460 of 500 kcal, 92 percent. Exercise"))
        // The activity rings have their icons; the legend's goal follows
        // the value.
        XCTAssertEqual(spec.rings.map(\.symbol), ["flame.fill", "figure.run", "figure.stand"])
        XCTAssertEqual(spec.rings[0].against, "/ 500 kcal")
        let other = RingsSpec(try node(#"{"type":"rings","rings":[{"label":" MOVE ","value":1,"goal":2},{"label":"Water","value":1,"goal":8}]}"#))
        XCTAssertEqual(other.rings.map(\.symbol), ["flame.fill", nil])
        XCTAssertEqual(other.rings[1].against, "/ 8")
    }

    func testRingsThatCannotBeDrawnAreEmptyNotACrash() throws {
        let spec = RingsSpec(try node("""
        {"type":"rings","size":"s","rings":[
          {"label":"No goal","value":10,"goal":0},
          {"label":"Far past","value":900,"goal":100},
          {"label":"Negative","value":-5,"goal":10},
          {"value":1,"goal":1}]}
        """))
        XCTAssertTrue(spec.small)
        XCTAssertEqual(spec.rings.map(\.turns), [0, 2, 0])
        XCTAssertEqual(spec.rings[0].percent, 0)
        XCTAssertTrue(RingsSpec(try node(#"{"type":"rings"}"#)).rings.isEmpty)
    }

    func testSpans() throws {
        let spec = SpansSpec(try node("""
        {"type":"spans","from":"2026-01-05T22:30:00-08:00","to":"2026-01-06T06:30:00-08:00",
         "lanes":[{"id":"awake","label":"Awake","tone":"warn"},{"id":"core","label":"Core"},{"id":"deep","label":"Deep"}],
         "spans":[
           {"lane":"awake","from":"2026-01-05T22:30:00-08:00","to":"2026-01-05T22:45:00-08:00"},
           {"lane":"core","from":"2026-01-05T22:45:00-08:00","to":"2026-01-06T02:30:00-08:00"},
           {"lane":"core","from":"2026-01-06T05:30:00-08:00","to":"2026-01-06T07:30:00-08:00"},
           {"lane":"core","from":"2026-01-06T08:00:00-08:00","to":"2026-01-06T09:00:00-08:00"},
           {"lane":"nowhere","from":"2026-01-05T23:00:00-08:00","to":"2026-01-06T00:00:00-08:00"},
           {"lane":"deep","from":"not a time","to":"2026-01-06T00:00:00-08:00"}],
         "ticks":["10:30 PM","2:30 AM","6:30 AM"]}
        """))
        XCTAssertEqual(spec.lanes.map(\.id), ["awake", "core", "deep"])
        XCTAssertEqual(spec.ticks.count, 3)
        XCTAssertEqual(spec.lanes[0].bars.count, 1)
        XCTAssertEqual(spec.lanes[0].bars[0].lowerBound, 0, accuracy: 0.0001)
        XCTAssertEqual(spec.lanes[0].bars[0].upperBound, 15.0 / 480, accuracy: 0.0001)
        XCTAssertEqual(spec.lanes[0].tone, .warn)
        // Cut to the axis; a span wholly outside it is left out.
        XCTAssertEqual(spec.lanes[1].bars.count, 2)
        XCTAssertEqual(spec.lanes[1].bars[1].upperBound, 1, accuracy: 0.0001)
        XCTAssertEqual(spec.lanes[1].seconds, (225 + 60) * 60, accuracy: 0.5)
        XCTAssertTrue(spec.lanes[2].bars.isEmpty)
        XCTAssertEqual(spec.spoken, "Awake 15 min, Core 4 h 45 min, Deep 0 min")
    }

    func testSpansWithABadAxisDrawLanesAndNoBars() throws {
        let spec = SpansSpec(try node("""
        {"type":"spans","from":"2026-01-06T06:30:00Z","to":"2026-01-05T22:30:00Z",
         "lanes":[{"id":"a","label":"A"}],
         "spans":[{"lane":"a","from":"2026-01-05T23:00:00Z","to":"2026-01-06T00:00:00Z"}]}
        """))
        XCTAssertEqual(spec.lanes.count, 1)
        XCTAssertTrue(spec.lanes[0].bars.isEmpty)
        XCTAssertNotNil(SpansSpec.time("2026-01-06T06:30:00.250Z"))
        XCTAssertNil(SpansSpec.time("2026-01-06 06:30"))
        XCTAssertEqual(SpansSpec.duration(2 * 3600), "2 h")
        XCTAssertEqual(SpansSpec.duration(44.6 * 60), "45 min")
    }

    func testChartRangeAndReference() throws {
        let chart = try node("""
        {"type":"chart","kind":"range","series":[
          {"name":"bpm","low":[48,50,47],"values":[61,64,60],"high":[122,141,118]},
          {"low":[40,41],"high":[90,91,92],"values":[60]}],
         "reference":{"value":150,"label":"Limit"}}
        """)
        let bands = chart.objects("series").map(ChartHealth.band)
        XCTAssertEqual(bands[0], ChartHealth.Band(low: [48, 50, 47], high: [122, 141, 118], middle: [61, 64, 60]))
        // Uneven lists: the points that have both, and no middle.
        XCTAssertEqual(bands[1], ChartHealth.Band(low: [40, 41], high: [90, 91], middle: []))
        let reference = try XCTUnwrap(ChartHealth.reference(chart))
        XCTAssertEqual(reference, ChartHealth.Reference(value: 150, label: "Limit"))
        // The scale holds the bands and the reference line.
        let scale = ChartHealth.scale(bands: bands, lines: [], reference: reference)
        XCTAssertEqual(scale.low, 40)
        XCTAssertEqual(scale.high, 150)

        let plain = try node(#"{"type":"chart","series":[{"values":[5,5]}]}"#)
        XCTAssertNil(ChartHealth.reference(plain))
        let flat = ChartHealth.scale(bands: [], lines: [[5, 5]], reference: nil)
        XCTAssertEqual(flat.low, 4)
        XCTAssertEqual(flat.high, 6)
        XCTAssertEqual(ChartHealth.scale(bands: [], lines: [], reference: nil).high, 1)
        XCTAssertNil(ChartHealth.reference(try node(#"{"type":"chart","series":[],"reference":{"label":"x"}}"#)))
    }
}
