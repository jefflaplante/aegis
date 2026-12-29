import simd
import XCTest
@testable import AegisHouse

final class HouseTests: XCTestCase {
    static let house = HouseModel(SampleHouse.plan)
    var house: HouseModel { Self.house }

    private func room(_ name: String, _ h: HouseModel? = nil) throws -> HouseModel.Room {
        try XCTUnwrap((h ?? house).room(named: name))
    }

    func testRooms() throws {
        XCTAssertEqual(house.floors.map(\.id), ["ground", "upper"])
        XCTAssertEqual(house.rooms.map(\.name), ["Workshop", "Den", "Hall", "Studio", "Sunroom", "Loft", "Landing"])
        XCTAssertEqual(try room("Workshop").area, 18, accuracy: 1e-6)
        XCTAssertEqual(try room("Studio").area, 28, accuracy: 1e-6)
        XCTAssertEqual(try room("Sunroom").area, 8 * 4 * tan(Double.pi / 8), accuracy: 0.01)
        for r in house.rooms { XCTAssertEqual(house.room(at: r.label, floor: r.floor)?.id, r.id) }
        XCTAssertEqual(house.floors[1].base, 3, accuracy: 1e-9)
        XCTAssertEqual(house.floors[1].top, 5.5, accuracy: 1e-9)
        XCTAssertNil(house.room(at: PlanPoint(-3, -3), floor: 0))
    }

    func testSlopingFloor() throws {
        XCTAssertEqual(house.ground(at: PlanPoint(2, 0), floor: 0), 0, accuracy: 1e-9)
        XCTAssertEqual(house.ground(at: PlanPoint(2, 2), floor: 0), 0.15, accuracy: 1e-9)
        XCTAssertEqual(house.ground(at: PlanPoint(2, 6), floor: 0), 0)
        let m = house.floors[0].mesh, w = try room("Workshop")
        let part = try XCTUnwrap(m.parts.first { $0.room == w.id && $0.surface == .floor })
        for i in part.vertices {
            let p = HouseFrame.plan(m.positions[i])
            XCTAssertEqual(p.z, w.ground(at: PlanPoint(p.x, p.y)), accuracy: 1e-4)
        }
    }

    /// How much wall there is at a height, from the triangles: what a ray
    /// along each of a grid of lines would meet.
    private func wall(_ f: HouseModel.Floor, at p: PlanPoint, height: Double) -> Bool {
        // Walls are closed or stand on something, so count faces below p.
        var n = 0
        for part in f.mesh.parts where part.surface == .wall {
            for i in stride(from: part.vertices.lowerBound, to: part.vertices.upperBound, by: 3) {
                let normal = f.mesh.normals[i]
                guard abs(normal.y) > 0.5 else { continue }
                let t = (0..<3).map { HouseFrame.plan(f.mesh.positions[i + $0]) }
                guard t[0].z > height, PlaneMath.contains(t.map { PlanPoint($0.x, $0.y) }, p) else { continue }
                n += normal.y > 0 ? 1 : -1
            }
        }
        return n > 0
    }

    func testWallsAndTheirOpenings() {
        let g = house.floors[0]
        // The wall between Den and Hall: solid, then an opening 2.2 m high.
        XCTAssertTrue(wall(g, at: PlanPoint(4.51, 4.43), height: 1))
        XCTAssertFalse(wall(g, at: PlanPoint(4.51, 5.51), height: 1))
        XCTAssertTrue(wall(g, at: PlanPoint(4.51, 5.51), height: 2.4))
        // A door, and what is over it.
        XCTAssertFalse(wall(g, at: PlanPoint(7.01, 6.31), height: 2))
        XCTAssertTrue(wall(g, at: PlanPoint(7.01, 6.31), height: 2.3))
        // A window: wall below and above, glass between.
        XCTAssertTrue(wall(g, at: PlanPoint(8.51, 0.01), height: 0.5))
        XCTAssertFalse(wall(g, at: PlanPoint(8.51, 0.01), height: 1.5))
        XCTAssertTrue(wall(g, at: PlanPoint(8.51, 0.01), height: 2.5))
        XCTAssertFalse(g.solid.contains(point: PlanPoint(4.5, 5.5)))
        XCTAssertTrue(g.solid.contains(point: PlanPoint(8.5, 0)), "a window is in the wall")
        XCTAssertEqual(g.windows.count, 12)
        XCTAssertTrue(g.windows.allSatisfy { $0.room != nil })
        let y = g.glass.positions.map(\.y)
        XCTAssertEqual(y.min()!, 0.5, accuracy: 1e-4)
        XCTAssertEqual(y.max()!, 2.2, accuracy: 1e-4)
    }

    func testDoorsToOutside() throws {
        let g = house.floors[0]
        XCTAssertEqual(g.panels.count, 2)
        let big = try XCTUnwrap(g.panels.first(where: \.isOverhead))
        XCTAssertEqual(big.width, 3.2, accuracy: 1e-6)
        XCTAssertEqual(big.room, try room("Workshop").id)
        XCTAssertEqual(big.normal.y, -1, accuracy: 1e-9)
        let front = try XCTUnwrap(g.panels.first { !$0.isOverhead })
        XCTAssertEqual(front.room, try room("Hall").id)
    }

    func testStairs() {
        let g = house.floors[0], u = house.floors[1]
        XCTAssertEqual(g.steps.count, 14)
        XCTAssertEqual(g.run.area, 0.92 * 3.92, accuracy: 1e-3)
        // The floor above stays where there is headroom under it: the first
        // four steps.
        XCTAssertEqual(u.well.area, 10 * 0.92 * 0.28, accuracy: 1e-3)
        XCTAssertTrue(u.run.isEmpty && g.well.isEmpty)
        // No floor over the stairs.
        var area = 0.0
        for part in u.mesh.parts where part.surface == .floor {
            for i in stride(from: part.vertices.lowerBound, to: part.vertices.upperBound, by: 3) {
                area += abs(PlaneMath.signedArea((0..<3).map { let p = HouseFrame.plan(u.mesh.positions[i + $0]); return PlanPoint(p.x, p.y) }))
            }
        }
        XCTAssertEqual(area, 49 - u.well.area, accuracy: 1e-2)
    }

    static func checkMesh(_ m: HouseMesh, rooms: Int, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(m.positions.count, m.normals.count, file: file, line: line)
        XCTAssertEqual(m.positions.count % 3, 0, file: file, line: line)
        var at = 0, bad = 0
        for p in m.parts {
            XCTAssertEqual(p.vertices.lowerBound, at, file: file, line: line)
            XCTAssertEqual(p.vertices.count % 3, 0, file: file, line: line)
            XCTAssertTrue(p.room.map { (0..<rooms).contains($0) } ?? true, file: file, line: line)
            at = p.vertices.upperBound
        }
        XCTAssertEqual(at, m.positions.count, file: file, line: line)
        for i in stride(from: 0, to: m.positions.count, by: 3) {
            let a = m.positions[i], b = m.positions[i + 1], c = m.positions[i + 2], n = m.normals[i]
            let v = simd_cross(b - a, c - a), l = simd_length(v)
            if !l.isFinite || abs(simd_length(n) - 1) > 1e-3 { bad += 1 }
            // The corners run the way the normal says; slivers have no say.
            if l > 1e-3, simd_dot(v / l, n) < 0.99 { bad += 1 }
        }
        XCTAssertEqual(bad, 0, file: file, line: line)
        XCTAssertTrue(m.lines.count % 2 == 0 && m.lines.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }, file: file, line: line)
    }

    func testMeshes() {
        for f in house.floors {
            Self.checkMesh(f.mesh, rooms: house.rooms.count)
            Self.checkMesh(f.glass, rooms: house.rooms.count)
            XCTAssertFalse(f.mesh.lines.isEmpty)
            for p in [f.solid, f.outline, f.well, f.run] { checkTriangles(p) }
            let cut = f.mesh.positions(below: Float(f.base) + 1.2)
            XCTAssertEqual(cut.map(\.y).max()!, Float(f.base) + 1.2)
        }
        // Every room has its own floor and walls.
        for r in house.rooms {
            let parts = house.floors[r.floor].mesh.parts.filter { $0.room == r.id }.map(\.surface)
            XCTAssertTrue(parts.contains(.floor) && parts.contains(.wall), r.name)
        }
        let bars = HouseMesh.bars([SIMD3(0, 0, 0), SIMD3(0, 2, 0), SIMD3(0, 0, 0), SIMD3(3, 0, 0)], width: 0.02)
        XCTAssertEqual(bars.positions.count, 36)
        for i in stride(from: 0, to: 36, by: 3) {
            let v = simd_cross(bars.positions[i + 1] - bars.positions[i], bars.positions[i + 2] - bars.positions[i])
            XCTAssertGreaterThan(simd_dot(v, bars.normals[i]), 0)
        }
    }

    func testFrame() {
        let w = HouseFrame.world(PlanPoint(1, 2), 3)
        XCTAssertEqual(w, SIMD3(1, 3, -2))
        XCTAssertEqual(HouseFrame.plan(w), SIMD3(1, 2, 3))
    }

    func testParameters() throws {
        let plan = SampleHouse.plan
        let h = HouseModel(plan, values: ["studio_wall": 1, "ceiling_ground": 3, "nonsense": 4, "hall_wall": .nan])
        XCTAssertEqual(try room("Studio", h).area, 35, accuracy: 1e-6)
        XCTAssertEqual(try room("Sunroom", h).low.x, 12, accuracy: 1e-6)
        XCTAssertEqual(try room("Sunroom", h).area, try room("Sunroom").area, accuracy: 1e-6)
        XCTAssertEqual(try room("Workshop", h).area, 18, accuracy: 1e-6)
        XCTAssertTrue(h.floors[0].solid.contains(point: PlanPoint(12, 1)))
        XCTAssertFalse(h.floors[0].solid.contains(point: PlanPoint(11, 1)))
        XCTAssertEqual(h.floors[1].base, 3.3, accuracy: 1e-9)
        // Held to its range; a default is no value.
        XCTAssertEqual(plan.settled(["studio_wall": 9, "door_top": 2.1]), ["studio_wall": 1])
    }

    func testPointedRoof() throws {
        // One room under a floor's own `_peak`.
        let json = """
        {"format":"parametric-floor-plan","version":2,"floors":[{"id":"top","name":"Top"}],
         "parameters":[{"id":"top_peak","default":4}],
         "entities":[{"floor":"top","layer":"rooms","kind":"area","name":"Lookout","p":[0,0,2,0,2,2,0,2,0,0],"z":[1,3]}]}
        """
        let h = HouseModel(try HousePlan(data: Data(json.utf8)))
        XCTAssertEqual(h.floors[0].peak, 5)
        Self.checkMesh(h.floors[0].mesh, rooms: 1)
        XCTAssertEqual(h.floors[0].mesh.lines.map(\.y).max(), 5, "the edges meet at the tip")
        XCTAssertNil(house.floors[1].peak)
    }

    func testPlacements() throws {
        let studio = try room("Studio")
        let p = try XCTUnwrap(house.place(at: PlanPoint(10, 2), height: 1.2, floor: 0))
        XCTAssertEqual(p.room, "Studio")
        XCTAssertEqual(house.spot(p), .init(floor: 0, room: studio.id, point: PlanPoint(10, 2), z: 1.2))
        // Through its room, it goes with the wall.
        let wide = HouseModel(SampleHouse.plan, values: ["studio_wall": 1])
        XCTAssertEqual(try XCTUnwrap(wide.spot(p)).point.x, 10.75, accuracy: 1e-9)
        // Off the plan, or in a wall: into the nearest room.
        let off = try XCTUnwrap(house.place(at: PlanPoint(-4, 1), height: 1, floor: 0, outside: false))
        XCTAssertEqual(off.room, "Workshop")
        XCTAssertEqual(off.x, HouseModel.wallMargin, accuracy: 1e-6)
        // Higher than the ceiling, and lower than a sloping floor.
        XCTAssertEqual(try XCTUnwrap(house.place(at: PlanPoint(2, 2), height: 9, floor: 0)).z, 2.7, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(house.place(at: PlanPoint(2, 2), height: -1, floor: 0)).z, 0.15, accuracy: 1e-9)
        // A room or a floor that is gone.
        var gone = p
        gone.room = "Pantry"
        XCTAssertEqual(try XCTUnwrap(house.spot(gone)).point, PlanPoint(10, 2))
        gone.floor = "attic"
        XCTAssertNil(house.spot(gone))
        XCTAssertNil(house.place(at: .zero, height: 1, floor: 5))
        // Every corner of every box ends up inside the room.
        for r in house.rooms {
            for q in [r.low, r.high, PlanPoint(r.low.x, r.high.y), PlanPoint(r.high.x, r.low.y)] {
                let c = HouseModel.clamp(q, into: r)
                XCTAssertTrue(r.contains(c))
                XCTAssertGreaterThanOrEqual(HouseModel.distance(c, r.ring), HouseModel.wallMargin - 1e-5)
            }
        }
        XCTAssertEqual(try JSONDecoder().decode(HousePlacement.self, from: JSONEncoder().encode(p)), p)
    }

    /// Clearly past the outer wall is outside; from there a device goes with
    /// the wall and keeps its distance.
    func testPlacesOutside() throws {
        let edge = try XCTUnwrap(house.nearestEdge(PlanPoint(5.5, -3), floor: 0)).point.y
        XCTAssertLessThan(edge, 0.001)
        XCTAssertEqual(try XCTUnwrap(house.place(at: PlanPoint(5.5, edge - 0.2), height: 1, floor: 0)).ox, nil, "the wall holds it")
        let p = try XCTUnwrap(house.place(at: PlanPoint(5.5, edge - 0.3), height: 2.4, floor: 0))
        XCTAssertEqual(p.room, "Hall")
        XCTAssertEqual([p.x, p.y, p.z], [5.5, edge - 0.3, 2.4])
        XCTAssertEqual(try XCTUnwrap(p.dy), 0, "the fractions stay in the room: an older app draws it at the wall")
        let hall = try room("Hall")
        XCTAssertEqual(house.spot(p), .init(floor: 0, room: hall.id, point: PlanPoint(5.5, edge - 0.3), z: 2.4, outside: true))
        XCTAssertEqual(try JSONDecoder().decode(HousePlacement.self, from: JSONEncoder().encode(p)), p)

        // North of the studio, whose outer wall moves: neither fixed nor
        // stretched.
        let n = try XCTUnwrap(house.place(at: PlanPoint(12.5, 0.7), height: 2, floor: 0))
        let s = try XCTUnwrap(house.spot(n))
        for by in [-1.0, 1] {
            let moved = HouseModel(SampleHouse.plan, values: ["studio_wall": by])
            let t = try XCTUnwrap(moved.spot(n))
            XCTAssertTrue(t.outside)
            XCTAssertEqual(t.point.x, s.point.x + by, accuracy: 1e-6)
            XCTAssertEqual(t.point.y, s.point.y, accuracy: 1e-6)
        }
        // Never further than one can look for it, never in a wall.
        let far = try XCTUnwrap(house.place(at: PlanPoint(5, -500), height: 2, floor: 0))
        XCTAssertEqual(far.y, edge - HouseModel.farthest, accuracy: 1e-6)
        for f in house.floors {
            for i in 0..<400 {
                let q = PlanPoint(Double(i % 20) * 1.3 - 5, Double(i / 20) - 6), p = try XCTUnwrap(house.place(at: q, height: 2, floor: f.index))
                let s = try XCTUnwrap(house.spot(p))
                XCTAssertEqual(s.outside, house.isOut(q, floor: f.index))
                XCTAssertEqual(s.outside, house.room(at: s.point, floor: f.index) == nil)
                XCTAssertLessThan(PlaneMath.length(s.point - PlanPoint(p.x, p.y)), 1e-6)
            }
        }
        // Its room is gone: where it was.
        var gone = p
        gone.room = "Pantry"
        XCTAssertEqual(try XCTUnwrap(house.spot(gone)).point, PlanPoint(p.x, p.y))
        XCTAssertTrue(try XCTUnwrap(house.spot(gone)).outside)
        // Without pointing: through the nearest wall.
        let out = try XCTUnwrap(house.placeOutside(from: .init(floor: 0, room: hall.id, point: PlanPoint(5.5, 0.4), z: 1)))
        XCTAssertEqual(out.y, edge - HouseModel.porchGap, accuracy: 1e-6)
        XCTAssertEqual(house.level(of: try XCTUnwrap(house.spot(out))), 0)
    }

    func testLightOutsideStopsAtTheWalls() {
        let p = PlanPoint(5.5, -1), pool = house.seen(from: p, floor: 0)
        func lit(_ q: PlanPoint) -> Bool { PlaneMath.contains(pool, q) }
        XCTAssertTrue(lit(PlanPoint(5.5, -5)) && lit(PlanPoint(2, -1.5)))
        XCTAssertFalse(lit(PlanPoint(5.5, 1)), "indoors")
        XCTAssertFalse(lit(PlanPoint(5.5, -7.5)), "too far")
        let corner = house.seen(from: PlanPoint(-0.6, -0.6), floor: 0)
        XCTAssertTrue(PlaneMath.contains(corner, PlanPoint(-0.6, 4)) && PlaneMath.contains(corner, PlanPoint(4, -0.6)))
        XCTAssertFalse(PlaneMath.contains(corner, PlanPoint(3, 3)))
        XCTAssertEqual(HouseModel.fade(0), 1)
        XCTAssertEqual(HouseModel.fade(HouseModel.reach), 0)
        XCTAssertEqual((1..<60).filter { HouseModel.fade(Double($0) / 10) >= HouseModel.fade(Double($0 - 1) / 10) }, [])
        XCTAssertLessThan(HouseModel.fade(5.9), 0.001, "no edge where it ends")
    }

    func testTheGroundFollowsASlope() throws {
        XCTAssertEqual(house.entrance, 0)
        XCTAssertEqual(house.earth(at: PlanPoint(-5, 3)), 0)
        var s = HouseModel(SampleHouse.plan)
        s.floors.insert(HouseModel.Floor(id: "low", index: 0, name: "Low", rooms: [0], base: -2.5, top: -0.3), at: 0)
        for i in s.floors.indices { s.floors[i].index = i }
        for i in s.rooms.indices { s.rooms[i].floor += 1 }
        s.rooms[0].floor = 0
        s.rooms[0].slope = PlanPoint(-2.5, -1)
        let r = s.rooms[0]
        XCTAssertEqual(s.entrance, 1)
        XCTAssertEqual(s.earth(at: PlanPoint(0, r.low.y - 3)), -2.5)
        XCTAssertEqual(s.earth(at: PlanPoint(0, (r.low.y + r.high.y) / 2)), -1.25, accuracy: 1e-9)
        XCTAssertEqual(s.earth(at: PlanPoint(0, r.high.y + 3)), 0)
        let land = house.land()
        XCTAssertEqual(land.count % 6, 0)
        XCTAssertTrue(land.allSatisfy { abs($0.y + 0.03) < 1e-6 })
    }

    func testBuildAndCache() async {
        let plan = SampleHouse.plan, cache = HouseModelCache(limit: 2)
        async let a = cache.model(plan), b = cache.model(plan, values: ["studio_wall": 0])
        let (x, y) = await (a, b)
        XCTAssertEqual(x.floors.map(\.mesh.positions.count), y.floors.map(\.mesh.positions.count))
        XCTAssertEqual(x.floors.map(\.mesh.positions), house.floors.map(\.mesh.positions), "the same on one thread as on many")
        let wide = await cache.model(plan, values: ["studio_wall": 1])
        XCTAssertNotEqual(wide.rooms, x.rooms)
        XCTAssertEqual(wide.fingerprint, plan.fingerprint)
    }

    // MARK: Plans that are not plans

    private func failure(_ json: String) -> HousePlan.Failure? {
        do { _ = try HousePlan(data: Data(json.utf8)) } catch { return error as? HousePlan.Failure }
        return nil
    }

    func testMalformedPlans() {
        func plan(_ e: String, parameters: String = "", floors: String = #"{"id":"a","name":"A"}"#) -> String {
            #"{"format":"parametric-floor-plan","version":2,"floors":[\#(floors)],"parameters":[\#(parameters)],"entities":[\#(e)]}"#
        }
        XCTAssertEqual(failure("[1,2]"), .notAPlan)
        XCTAssertEqual(failure("not json"), .notAPlan)
        XCTAssertEqual(failure(#"{"format":"other","version":2}"#), .notAPlan)
        XCTAssertEqual(failure(#"{"format":"parametric-floor-plan","version":3}"#), .version(3))
        XCTAssertNil(failure(plan("")))
        XCTAssertNotNil(failure(plan("", floors: "")))
        XCTAssertNotNil(failure(plan("", floors: #"{"id":"a","name":"A"},{"id":"a","name":"B"}"#)))
        XCTAssertEqual(failure(plan("", floors: (0..<40).map { #"{"id":"\#($0)","name":"A"}"# }.joined(separator: ","))), .tooLarge("floors"))
        let good = #"{"floor":"a","layer":"walls","kind":"area","p":[0,0,1,0,1,1,0,0],"z":[0,2]"#
        XCTAssertNil(failure(plan(good + "}")))
        // Another version's layers, kinds and fields are no reason to refuse.
        XCTAssertNil(failure(plan(good + #","colour":{"x":1}},{"floor":"a","layer":"pipes","kind":"line","p":[0,0,1,1]},{"floor":"a","layer":"walls","kind":"solid","p":[]}"#)))
        for bad in [#","d":{"nobody":[1,0]}}"#, #","slope":[1]}"#] { XCTAssertNotNil(failure(plan(good + bad)), bad) }
        for bad in [#"{"floor":"b","layer":"walls","kind":"area","p":[0,0,1,0,1,1]}"#,
                    #"{"floor":"a","layer":"walls","kind":"area","p":[0,0,1,0,1]}"#,
                    #"{"floor":"a","layer":"walls","kind":"area","p":[0,0,1,0]}"#,
                    #"{"floor":"a","layer":"walls","kind":"area","p":[0,0,1e9,0,1,1]}"#,
                    #"{"floor":"a","layer":"walls","kind":"area","p":[0,0,1,0,1,1],"z":[3,1]}"#,
                    #"{"floor":"a","layer":"rooms","kind":"area","p":[0,0,1,0,1,1]}"#,
                    #"{"floor":"a","layer":"walls","kind":"area"}"#] { XCTAssertNotNil(failure(plan(bad)), bad) }
        XCTAssertNotNil(failure(plan("", parameters: #"{"id":"w","default":1},{"id":"w","default":1}"#)))
        XCTAssertNotNil(failure(plan("", parameters: #"{"id":"w","default":1,"min":3,"max":2}"#)))
        XCTAssertEqual(HousePlan.Failure.version(3).errorDescription, "This house plan is version 3; this version of Aegis reads version 2.")
    }

    /// A plan of your own, which is never in this repository:
    /// AEGIS_HOUSE_PLAN=/path/to/plan.json swift test --filter OwnPlan
    func testOwnPlan() async throws {
        guard let path = ProcessInfo.processInfo.environment["AEGIS_HOUSE_PLAN"] else { throw XCTSkip("AEGIS_HOUSE_PLAN is not set") }
        let clock = ContinuousClock()
        var t = clock.now
        func lap(_ what: String) {
            print("own plan: \(what) \(t.duration(to: clock.now))")
            t = clock.now
        }
        let plan = try HousePlan(data: Data(contentsOf: URL(fileURLWithPath: path)))
        lap("read")
        let built = await HouseModel.build(plan)
        let h = try XCTUnwrap(built)
        lap("built")
        for f in h.floors {
            Self.checkMesh(f.mesh, rooms: h.rooms.count)
            Self.checkMesh(f.glass, rooms: h.rooms.count)
            for p in [f.solid, f.outline, f.well, f.run] { checkTriangles(p) }
            print("own plan: floor \(f.index) solid \(f.solid.area) outline \(f.outline.area) in \(f.solid.count) pieces,",
                  "\(f.mesh.positions.count / 3) triangles, \(f.mesh.lines.count / 2) lines, \(f.mesh.parts.count) parts")
        }
        t = clock.now
        for p in plan.parameters {
            for v in [p.min, p.max].compactMap({ $0 }) {
                let h = HouseModel(plan, values: [p.id: v])
                for f in h.floors { Self.checkMesh(f.mesh, rooms: h.rooms.count) }
            }
        }
        lap("every parameter at both ends")
    }

    /// Whatever is stored, a device is drawn at one height over its floor,
    /// and a lamp shines from under its own ceiling.
    func testDevicesAreDrawnAtOneHeight() throws {
        var m = HouseModel(SampleHouse.plan)
        let den = try XCTUnwrap(m.room(named: "Den")), loft = try XCTUnwrap(m.room(named: "Loft")), workshop = try XCTUnwrap(m.room(named: "Workshop"))
        for r in [den, loft, workshop] {
            for z in [-3, 0, 1.3, 2.6, 40.0] {
                let s = HouseModel.Spot(floor: r.floor, room: r.id, point: r.label, z: z)
                XCTAssertEqual(m.mark(s).z - r.ground(at: r.label), HouseModel.markHeight, accuracy: 1e-9, r.name)
                XCTAssertEqual(m.lamp(s).z, r.z.upperBound - 0.15, accuracy: 1e-9, r.name)
                let out = HouseModel.Spot(floor: r.floor, room: r.id, point: PlanPoint(-2, 2), z: z, outside: true)
                XCTAssertEqual(m.mark(out).z, r.z.lowerBound + HouseModel.markHeight, accuracy: 1e-9)
                XCTAssertEqual(m.lamp(out).z, r.z.lowerBound + HouseModel.porch, accuracy: 1e-9)
            }
        }
        // A floor that climbs up to the ceiling: under it, never in it.
        m.rooms[workshop.id].slope = PlanPoint(0, 2.4)
        let high = HouseModel.Spot(floor: 0, room: workshop.id, point: PlanPoint(2, 3.8), z: 0)
        XCTAssertEqual(m.mark(high).z, workshop.z.upperBound - 0.1, accuracy: 1e-9)
    }

    /// The door a lock belongs to: near it, and of the room it is in.
    func testTheDoorOfALock() throws {
        let m = HouseModel(SampleHouse.plan), g = m.floors[0]
        let hall = try XCTUnwrap(m.room(named: "Hall")), den = try XCTUnwrap(m.room(named: "Den"))
        XCTAssertEqual(g.doors.filter { $0.panel != nil }.map(\.kind).filter { $0 == .overhead }.count, 1)
        XCTAssertGreaterThan(g.doors.count, 3)
        for d in g.doors {
            XCTAssertEqual(d.ring.count, 4)
            if let p = d.panel { XCTAssertEqual(g.panels[p].middle.x, ((d.from + d.to) / 2).x, accuracy: 0.01) }
        }
        func door(_ p: PlanPoint, _ room: Int?, outside: Bool = false, floor: Int = 0) -> HouseModel.Door? {
            m.door(at: .init(floor: floor, room: room, point: p, z: 1, outside: outside)).map { m.floors[floor].doors[$0] }
        }
        let front = try XCTUnwrap(g.panels.firstIndex { !$0.isOverhead })
        XCTAssertEqual(door(PlanPoint(5.9, 0.3), hall.id)?.panel, front)
        XCTAssertEqual(door(PlanPoint(5.3, -0.4), hall.id, outside: true)?.panel, front, "a keypad outside")
        XCTAssertNil(door(PlanPoint(5.3, 1.4), hall.id).flatMap(\.panel), "too far from it")
        XCTAssertNil(door(PlanPoint(5.3, 0.3), den.id), "another room's")
        XCTAssertNil(door(PlanPoint(4.3, 1.2), hall.id, outside: true), "an inner door is not outside")
        // An inner door is its leaf, wherever that stands.
        let inner = try XCTUnwrap(door(PlanPoint(4.7, 1), hall.id))
        XCTAssertNil(inner.panel)
        XCTAssertEqual(inner.ring.map(\.x).max() ?? 0, 4.44, accuracy: 0.02)
        XCTAssertNil(door(PlanPoint(5.3, 0.3), hall.id, floor: 9))
        // The leaf swings into the house, from one side of the doorway.
        let outer = try XCTUnwrap(g.doors.first { $0.panel == front })
        XCTAssertEqual(outer.inwards, PlanPoint(0, 1))
        XCTAssertEqual(PlaneMath.length(try XCTUnwrap(outer.swing.last) - outer.to), 0, accuracy: 0.001)
        XCTAssertGreaterThan(outer.leaf.to.y, 0.8)
        // The overhead door only for what may be at one.
        let workshop = try XCTUnwrap(m.room(named: "Workshop"))
        let up = try XCTUnwrap(g.doors.firstIndex { $0.kind == .overhead }), mid = (g.doors[up].from + g.doors[up].to) / 2
        let spot = HouseModel.Spot(floor: 0, room: workshop.id, point: mid + g.doors[up].inwards * 0.3, z: 1, outside: false)
        XCTAssertNil(m.door(at: spot))
        XCTAssertEqual(m.door(at: spot, [.overhead]), up)
        // A gap without a door counts too.
        let gap = try XCTUnwrap(g.doors.firstIndex { $0.kind == .opening }), way = g.doors[gap]
        let side = try XCTUnwrap(way.sides.compactMap { $0 }.first)
        let by = HouseModel.Spot(floor: 0, room: side, point: (way.from + way.to) / 2, z: 1, outside: false)
        XCTAssertEqual(m.door(at: by, [.hinged, .opening]), gap)
    }
}
