import XCTest
import simd
@testable import AegisHouse

/// Things made up from a type, an outline and a front.
final class HouseFurnitureTests: XCTestCase {
    /// Every type a plan may use, at a size it comes in: width, depth, height.
    private let types: [(String, Double, Double, Double)] = [
        ("sofa single", 0.9, 0.9, 0.85), ("sofa double", 1.8, 0.9, 0.8), ("sofa double", 2.6, 1, 0.8), ("sofa extension", 0.9, 0.7, 0.45),
        ("chair", 0.7, 0.75, 0.9), ("task chair", 0.6, 0.6, 1), ("dining chair", 0.45, 0.5, 0.9), ("bar stool", 0.4, 0.4, 0.7),
        ("bar stool", 0.45, 0.45, 1.1), ("dining table", 1.6, 0.9, 0.75), ("coffee table", 1.1, 0.6, 0.4), ("side table", 0.5, 0.5, 0.55),
        ("side table", 0.5, 0.4, 1.6), ("desk", 1.5, 0.7, 0.75), ("bed", 1.6, 2, 0.6), ("bed", 0.95, 2, 0.5), ("cabinet", 1.6, 0.45, 2),
        ("cabinet", 1, 0.5, 0.9), ("cabinet", 0.4, 0.4, 0.4), ("wall cabinet", 1.2, 0.35, 0.8), ("bookshelf", 2.4, 0.35, 2.1),
        ("sink", 0.8, 0.5, 0.2), ("sink", 0.5, 0.4, 0.2), ("utility sink", 0.61, 0.6, 0.9), ("stove", 0.75, 0.65, 0.92), ("oven", 0.6, 0.6, 0.6), ("wall oven", 0.64, 0.76, 2.25),
        ("cooktop", 0.75, 0.52, 0.01), ("range hood", 0.75, 0.45, 0.7), ("refrigerator", 0.9, 0.75, 1.8), ("refrigerator", 0.6, 0.65, 1.7),
        ("dishwasher", 0.6, 0.62, 0.92), ("washer", 0.68, 0.68, 0.99), ("dryer", 0.68, 0.68, 0.99),
        ("bookshelf", 1.2, 0.35, 0.43), ("bookshelf", 1.2, 0.35, 0.86), ("toilet", 0.45, 0.7, 0.78), ("bathtub", 1.7, 0.8, 0.58), ("bathtub", 0.8, 1.7, 0.58),
        ("shower", 0.9, 0.9, 2.1), ("shower", 1.5, 0.8, 2.1), ("fireplace", 1.7, 0.8, 2.4), ("tv", 1.3, 0.08, 0.8), ("piano", 1.5, 0.6, 1.2),
    ]

    private func object(_ type: String, _ w: Double, _ d: Double, _ h: Double, at m: PlanPoint = .zero, front: PlanPoint? = PlanPoint(0, 1),
                        z: Double = 0, traits: Set<HousePlan.Trait> = []) -> HouseModel.Object {
        let s = HouseStand(middle: m, front: front ?? PlanPoint(0, 1))
        return .init(type: type, ring: HouseSolids.rect(-w / 2, -d / 2, w / 2, d / 2).map(s.plan), z: z...(z + h), front: front, traits: traits)
    }

    func testEverythingStaysInItsOutline() throws {
        for (type, w, d, h) in types {
            for traits: Set<HousePlan.Trait> in [[], [.microwave, .induction, .slidingDoors, .twoHeads]] {
                let thing = try XCTUnwrap(HouseFurniture(object(type, w, d, h, traits: traits)), type), s = thing.solids(), name = "\(type) \(w) \(traits.count)"
                XCTAssertLessThanOrEqual(s.faces.count + s.glass.count, 1500, name)
                XCTAssertFalse(s.faces.isEmpty, name)
                XCTAssertFalse(thing.symbol.isEmpty, name)
                // The head of a bed and what stands on a worktop reach higher.
                let over = ["bed": 0.6, "sink": 0.3, "utility sink": 0.23, "bathtub": 0.2, "cooktop": 0.03, "stove": 0.03][type] ?? 0.002
                for p in (s.faces + s.glass).flatMap({ [$0.a, $0.b, $0.c] }) {
                    XCTAssertTrue(abs(p.x) < w / 2 + 0.002 && abs(p.y) < d / 2 + 0.002 && p.z > -0.002 && p.z < h + over, "\(name): \(p)")
                    if abs(p.x) >= w / 2 + 0.002 || abs(p.y) >= d / 2 + 0.002 || p.z <= -0.002 || p.z >= h + over { break }
                }
                for p in thing.symbol.flatMap(\.points) { XCTAssertTrue(abs(p.x) < w / 2 + 0.002 && abs(p.y) < d / 2 + 0.002, "\(name) from above: \(p)") }
                var m = HouseMesher { _ in nil }, glass = HouseMesher { _ in nil }
                m.add(s, thing.stand, room: nil)
                glass.add(glass: s, thing.stand, room: nil)
                HouseTests.checkMesh(m.mesh(), rooms: 0)
                HouseTests.checkMesh(glass.mesh(), rooms: 0)
            }
        }
    }

    func testTraitsChangeWhatIsDrawn() throws {
        func solids(_ type: String, _ size: (Double, Double, Double), _ traits: Set<HousePlan.Trait>) throws -> HouseSolids {
            try XCTUnwrap(HouseFurniture(object(type, size.0, size.1, size.2, traits: traits))).solids()
        }
        let shower = (1.5, 0.8, 2.1)
        XCTAssertGreaterThan(try solids("shower", shower, [.twoHeads]).faces.count, try solids("shower", shower, []).faces.count)
        // Sliding doors overlap in the middle, one behind the other.
        let panes = try solids("shower", shower, [.slidingDoors]).glass, y = Set(panes.map { ($0.a.y * 100).rounded() })
        XCTAssertGreaterThan(y.count, 1)
        XCTAssertTrue(panes.contains { max($0.a.x, $0.b.x, $0.c.x) > 0.7 } && panes.contains { min($0.a.x, $0.b.x, $0.c.x) < -0.7 })
        // A corner stall: glass where the plan says, the head on a wall.
        for (front, out, side) in [(PlanPoint(1, 0), PlanPoint(0, 1), HouseFurniture.Side.left), (PlanPoint(1, 0), PlanPoint(0, -1), .right),
                                   (PlanPoint(1, 0), PlanPoint(-1, 0), .back)] {
            var o = object("shower", 0.9, 0.9, 2.1, front: front)
            o.glass = [out, front, out]
            let stall = try XCTUnwrap(HouseFurniture(o)), s = stall.solids()
            XCTAssertEqual(stall.glass, [side])
            let there = s.glass.map { stall.stand.plan(PlanPoint($0.a.x, $0.a.y)) }.filter { simd_dot($0, out) > 0.42 }
            XCTAssertGreaterThan(there.count, 8, "\(side)")
            XCTAssertLessThan(simd_dot(stall.stand.plan(stall.headSide.at), out), 0.1, "\(side)")
        }
        XCTAssertGreaterThan(try solids("wall oven", (0.64, 0.76, 2.25), [.microwave]).faces.count, try solids("wall oven", (0.64, 0.76, 2.25), []).faces.count)
        // Nothing stands up from an induction hob.
        XCTAssertLessThan(try solids("cooktop", (0.75, 0.52, 0.01), [.induction]).faces.flatMap { [$0.a.z, $0.b.z, $0.c.z] }.max()!, 0.014)
    }

    func testTypesWithNamesInEachOther() {
        let kinds: [(String, HouseFurniture.Kind)] = [
            ("dishwasher", .dishwasher), ("washer", .washer), ("sink", .sink), ("utility sink", .laundry), ("dryer", .dryer), ("oven", .oven), ("wall oven", .wallOven), ("cooktop", .cooktop),
            ("stove", .stove), ("wall cabinet", .hanging), ("cabinet", .cabinet), ("dining chair", .chair), ("dining table", .table), ("something", .plain),
        ]
        for (type, kind) in kinds { XCTAssertEqual(HouseFurniture.Kind(type, height: 1), kind, type) }
    }

    /// The side with a back, legs or a worktop behind it is where it should be.
    func testFacesTheWayThePlanSays() throws {
        for front in [PlanPoint(0, 1), PlanPoint(1, 0), PlanPoint(0, -1), PlanPoint(-1, 0), PlanPoint(0.6, 0.8)] {
            let sofa = object("sofa double", 1.8, 0.9, 0.8, at: PlanPoint(3, 2), front: front)
            let thing = try XCTUnwrap(HouseFurniture(sofa))
            XCTAssertEqual(thing.w, 1.8, accuracy: 1e-6)
            // What is high is its back.
            let high = thing.solids().faces.map(\.a).filter { $0.z > 0.75 }.map { thing.stand.place($0) }
            XCTAssertFalse(high.isEmpty)
            for p in high { XCTAssertLessThan(simd_dot(PlanPoint(p.x, p.y) - PlanPoint(3, 2), front), 0) }
        }
    }

    func testGuessesAFront() throws {
        let walls = PlaneClipper.union([HouseSolids.rect(-0.1, 0, 0, 5)]) // along x = 0
        func guess(_ o: HouseModel.Object, _ all: [HouseModel.Object] = [], _ middle: PlanPoint? = PlanPoint(2, 2)) -> PlanPoint? {
            HouseFurniture.front(of: o, among: all + [o], walls: walls, middle: middle)
        }
        func near(_ a: PlanPoint?, _ b: PlanPoint, line: UInt = #line) { XCTAssertLessThan(PlaneMath.length((a ?? .zero) - b), 1e-6, line: line) }
        var sofa = object("sofa double", 1.8, 0.9, 0.8, at: PlanPoint(0.5, 2), front: PlanPoint(1, 0))
        sofa.front = nil
        near(guess(sofa), PlanPoint(1, 0))
        var chair = object("dining chair", 0.45, 0.45, 0.9, at: PlanPoint(2, 1))
        chair.front = nil
        near(guess(chair, [object("dining table", 1.4, 0.9, 0.75, at: PlanPoint(2, 1.8))]), PlanPoint(0, 1))
        near(guess(chair, [object("dining table", 1.4, 0.9, 0.75, at: PlanPoint(2, 0.2))]), PlanPoint(0, -1))
        // A bed: its short side to the wall.
        var bed = object("bed", 1.4, 2, 0.6, at: PlanPoint(1.05, 2), front: PlanPoint(1, 0))
        bed.front = nil
        near(guess(bed), PlanPoint(1, 0))
        // Free: towards the middle of its room.
        var free = object("sofa double", 1.8, 0.9, 0.8, at: PlanPoint(3, 1))
        free.front = nil
        near(guess(free, [], PlanPoint(3, 3)), PlanPoint(0, 1))
    }

    private let house = HouseModel(SampleHouse.plan)

    /// One worktop round the corner, with a hole for the sink, and no
    /// cupboard where an appliance stands.
    func testCounterIsOnePiece() throws {
        let f = house.floors[0], kitchen = HouseCounters(f.objects, walls: f.solid)
        XCTAssertEqual(kitchen.runs.count, 2, "the counter and the island")
        // Two that touch are one.
        let a = object("counter", 2, 0.6, 0.9), b = object("counter", 0.6, 2, 0.9, at: PlanPoint(1.3, 0.7))
        XCTAssertEqual(HouseCounters([a, b], walls: []).runs.map(\.outline.count), [1])
        XCTAssertEqual(HouseCounters([a, b], walls: []).runs[0].outline[0].holes.count, 0)
        // From straight above, at worktop height.
        func tops(_ p: PlanPoint) -> [Float] {
            let m = f.mesh, w = HouseFrame.world(p, 0)
            return stride(from: 0, to: m.positions.count, by: 3).compactMap { i in
                guard m.normals[i].y > 0.9 else { return nil }
                let t = (0..<3).map { m.positions[i + $0] }, q = t.map { PlanPoint(Double($0.x), Double($0.z)) }
                return PlaneMath.contains(q, PlanPoint(Double(w.x), Double(w.z))) ? t.map(\.y).max()! : nil
            }.filter { $0 > 0.3 && $0 < 1 }.sorted()
        }
        XCTAssertEqual(tops(PlanPoint(10.6, 0.35)).last ?? 0, 0.92, accuracy: 1e-4, "the corner")
        XCTAssertEqual(tops(PlanPoint(9.42, 0.35)).last ?? 0, 0.92, accuracy: 1e-4, "over the dishwasher")
        XCTAssertLessThan(tops(PlanPoint(8.35, 0.45)).last ?? 0, 0.8, "in the sink")
        // Nothing else lies in the plane of a worktop.
        for p in [PlanPoint(10.6, 0.35), PlanPoint(9.42, 0.35), PlanPoint(8.5, 2.2), PlanPoint(10.62, 1.65), PlanPoint(10.6, 2.4)] {
            XCTAssertEqual(tops(p).filter { abs($0 - 0.92) < 0.0015 }.count, 1, "\(p)")
        }
    }

    /// Cut away, what hangs above is gone, and what is higher is closed.
    func testCutAway() throws {
        let f = house.floors[0], top = Float(1.35), m = f.mesh
        let cut = m.positions(below: top)
        XCTAssertLessThanOrEqual(cut.map(\.y).max()!, top)
        func area(_ box: (PlanPoint, PlanPoint), _ y: Float) -> Float {
            stride(from: 0, to: cut.count, by: 3).reduce(0) { sum, i in
                let t = (0..<3).map { cut[i + $0] }, c = (t[0] + t[1] + t[2]) / 3, p = HouseFrame.plan(c)
                guard abs(t[0].y - y) < 0.01, abs(t[1].y - y) < 0.01, abs(t[2].y - y) < 0.01, m.normals[i].y > 0.9,
                      p.x > box.0.x, p.y > box.0.y, p.x < box.1.x, p.y < box.1.y else { return sum }
                return sum + simd_length(simd_cross(t[1] - t[0], t[2] - t[0])) / 2
            }
        }
        XCTAssertEqual(area((PlanPoint(10.6, 0.4), PlanPoint(10.9, 1.28)), top), 0, accuracy: 1e-4, "a wall cabinet")
        XCTAssertGreaterThan(area((PlanPoint(7.06, 1.6), PlanPoint(7.7, 2.25)), top), 0.3, "a tall one")
        // The glass of the shower comes down with the walls.
        let u = house.floors[1]
        XCTAssertLessThanOrEqual(u.glass.positions(below: Float(u.base) + top).map(\.y).max()!, Float(u.base) + top)
    }

    func testRailing() throws {
        let u = house.floors[1], r = HouseRailing(house.entities(floor: "upper", layer: HousePlan.Layer.railing), walls: u.solid)
        XCTAssertEqual(r.paths.count, 2)
        XCTAssertGreaterThanOrEqual(r.posts.count, 2)
        let s = r.solids { _ in 3 }, z = s.faces.flatMap { [$0.a.z, $0.b.z, $0.c.z] }
        XCTAssertEqual(z.min()!, 3, accuracy: 1e-6)
        XCTAssertLessThan(z.max()!, 4.1)
        // About ten upright spindles a metre, off the floor.
        let spindles = s.lines.filter { abs($0.0.x - $0.1.x) < 1e-6 && abs($0.0.y - $0.1.y) < 1e-6 && abs($0.0.z - 3.1) < 1e-6 }
        XCTAssertEqual(Double(spindles.count), (3.92 + 0.92) * 10, accuracy: 8)
        // As its two sides it is one railing; its small squares are posts.
        func line(_ p: [Double]) -> HousePlan.Entity {
            .init(floor: "a", layer: HousePlan.Layer.railing, kind: .line, quiet: false, points: stride(from: 0, to: p.count, by: 2).map { PlanPoint(p[$0], p[$0 + 1]) })
        }
        let two = HouseRailing([line([0, 0, 3, 0]), line([0, 0.08, 3, 0.08]), line([1.45, 0, 1.55, 0, 1.55, 0.1, 1.45, 0.1, 1.45, 0])], walls: [])
        XCTAssertEqual(two.paths.count, 1)
        XCTAssertEqual(two.posts.count, 3)
        // Along stairs it goes up with them.
        let up = two.solids { $0.x * 0.7 }.faces.flatMap { [$0.a, $0.b, $0.c] }
        XCTAssertEqual(up.filter { $0.x > 2.9 }.map(\.z).max()! - up.filter { $0.x < 0.1 }.map(\.z).max()!, 2.1, accuracy: 0.1)
    }

    /// An older plan says nothing of fronts; a newer one more than we know.
    func testOlderAndNewerPlans() throws {
        func plan(_ e: String) -> String {
            #"{"format":"parametric-floor-plan","version":2,"floors":[{"id":"a","name":"A"}],"entities":[{"floor":"a","layer":"rooms","kind":"area","name":"R","p":[0,0,5,0,5,5,0,5,0,0],"z":[0,2.5]},{"floor":"a","layer":"objects","kind":"area","p":[1,1,3,1,3,2,1,2,1,1],"z":[0,0.8]\#(e)}]}"#
        }
        for e in [#""type":"sofa double""#, #""type":"sofa double","front":[0,1]"#, #""type":"hot tub","jets":[1,2]"#, #""type":"shower","doors":7,"heads":{"n":2}"#,
                  #""type":"shower","glass":[[0,1],[1],"x"]"#, #""type":"shower","glass":[[0,1],[0,0],[1e300,1]]"#, #""type":"cooktop","fuel":"induction","microwave":"yes""#, #""quiet":false"#] {
            let h = HouseModel(try HousePlan(data: Data(plan("," + e).utf8)))
            XCTAssertTrue(h.floors[0].mesh.parts.contains { $0.surface != .floor }, e)
            XCTAssertFalse(h.floors[0].symbols.isEmpty, e)
        }
        for bad in ["[0,0]", "[1]", "[1,0,0]", "[1e12,0]"] {
            XCTAssertThrowsError(try HousePlan(data: Data(plan(#","front":"# + bad).utf8)), bad)
        }
        // An L is no rectangle: still a block.
        let l = HouseModel.Object(type: "sofa double", ring: [PlanPoint(0, 0), PlanPoint(2, 0), PlanPoint(2, 1), PlanPoint(1, 1), PlanPoint(1, 2), PlanPoint(0, 2)],
                                  z: 0...0.8, front: PlanPoint(0, 1))
        XCTAssertNil(HouseFurniture(l))
    }

    func testReadsTheDetails() {
        let o = house.floors[0].objects + house.floors[1].objects
        func one(_ type: String) -> HouseModel.Object? { o.first { $0.type == type } }
        XCTAssertEqual(one("wall oven")?.traits, [.microwave])
        XCTAssertEqual(one("cooktop")?.traits, [.induction])
        XCTAssertEqual(one("shower")?.traits, [.slidingDoors, .twoHeads])
        XCTAssertEqual(one("bar stool")?.isRound, true)
        XCTAssertFalse(house.floors[1].glass.positions.isEmpty)
        XCTAssertTrue(o.allSatisfy { $0.front != nil || HouseCounters.isCounter($0) })
    }
}
