#if canImport(RealityKit) && os(macOS)
import CoreGraphics
import ImageIO
import Metal
import simd
import XCTest
@testable import AegisHouse

@available(macOS 15, *)
@MainActor
final class HouseStageTests: XCTestCase {
    func picture(_ stage: HouseStage, _ w: Int = 1200, _ h: Int = 800, name: String? = nil) async throws -> [UInt8] {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: w, height: h, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .shared
        let t = try XCTUnwrap(device.makeTexture(descriptor: d))
        for _ in 0..<2 {
            stage.touch()
            await withCheckedContinuation { go in
                do {
                    try stage.draw(into: t, points: SIMD2(Float(w) / 2, Float(h) / 2), dt: 0.016, done: { go.resume() })
                } catch {
                    XCTFail("\(error)")
                    go.resume()
                }
            }
        }
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        t.getBytes(&bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        if let name, let dir = ProcessInfo.processInfo.environment["HOUSE_SHOTS"] {
            let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
            let c = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info)
            let url = URL(fileURLWithPath: dir).appendingPathComponent(name + ".png")
            if let image = c?.makeImage(), let out = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) {
                CGImageDestinationAddImage(out, image, nil)
                CGImageDestinationFinalize(out)
            }
        }
        return bytes
    }

    private func settle(_ stage: HouseStage, _ show: HouseShow) {
        stage.apply(show)
        for _ in 0..<100 where stage.step(0.1) {}
    }

    /// The mean colour round a point of the house.
    private func color(_ bytes: [UInt8], _ stage: HouseStage, _ p: SIMD3<Float>, _ w: Int = 1200, _ h: Int = 800) throws -> SIMD3<Double> {
        let at = try XCTUnwrap(stage.camera.project(p, in: SIMD2(Float(w), Float(h)))).at
        var sum = SIMD3<Double>()
        for y in -2...2 {
            for x in -2...2 {
                let i = ((Int(at.y) + y) * w + Int(at.x) + x) * 4
                sum += SIMD3(Double(bytes[i + 2]), Double(bytes[i + 1]), Double(bytes[i]))
            }
        }
        return sum / 25
    }

    func testLightStaysInItsRoom() async throws {
        let model = HouseModel(SampleHouse.plan), stage = try HouseStage(model)
        let den = try XCTUnwrap(model.room(named: "Den")), shop = try XCTUnwrap(model.room(named: "Workshop"))
        var show = HouseShow()
        show.floor = 0
        settle(stage, show)
        stage.frame(animated: false)
        let spots = [den, shop].map { HouseFrame.world($0.label + PlanPoint(0.9, 0.9), $0.z.lowerBound + 0.01) }
        let dark = try await picture(stage)
        show.lamps = [.init(id: "l", room: den.id, at: HouseFrame.world(den.label, 2.3), color: SIMD3(1, 0.8, 0.5), level: 1)]
        settle(stage, show)
        let lit = try await picture(stage, name: "lit")
        let inside = try color(lit, stage, spots[0]) - color(dark, stage, spots[0])
        let next = try color(lit, stage, spots[1]) - color(dark, stage, spots[1])
        XCTAssertGreaterThan(inside.x, 60, "the lamp's room turns warm")
        XCTAssertLessThan(abs(next.x) + abs(next.y) + abs(next.z), 2, "the next room stays as it was")
    }

    /// A lamp outside lights the wall it hangs on and the ground, less and
    /// less, and nothing indoors or behind the house.
    func testALampOutside() async throws {
        let model = HouseModel(SampleHouse.plan), stage = try HouseStage(model)
        var show = HouseShow()
        show.floor = 0
        settle(stage, show)
        func lamp(_ p: PlanPoint) -> HouseShow.Lamp {
            .init(id: "o", room: HouseShow.Lamp.outside, at: HouseFrame.world(p, 2.4), color: SIMD3(1, 0.8, 0.5), level: 1)
        }
        let around = [SIMD3<Float>(-3, 0, -11), SIMD3(18, 0, 6)]
        func look(_ yaw: Float) { stage.camera.show(stage.camera.framing(low: around[0], high: around[1], yaw: yaw, pitch: 0.7), animated: false) }
        look(0)
        let front = try XCTUnwrap(model.nearestEdge(PlanPoint(5.5, -1), floor: 0)).point.y
        let ground = [-0.8, -2.5, -4, -7.8].map { HouseFrame.world(PlanPoint(5.5, front + $0), 0) }
        let wall = [5.5, 6.5, 7.6].map { HouseFrame.world(PlanPoint($0, front - 0.01), 1) }
        let behind = HouseFrame.world(PlanPoint(5.5, 10), 0), indoors = HouseFrame.world(PlanPoint(6, 3.5), 0.01)
        let all = ground + wall + [behind, indoors]
        let dark = try await picture(stage)
        show.lamps = [lamp(PlanPoint(5.5, front - 0.8))]
        settle(stage, show)
        let lit = try await picture(stage, name: "porch")
        let more = try all.map { try color(lit, stage, $0).x - color(dark, stage, $0).x }
        XCTAssertGreaterThan(more[0], 60)
        XCTAssertTrue(more[0] > more[1] && more[1] > more[2] && more[2] > 2, "\(more)")
        XCTAssertLessThan(abs(more[3]), 2, "beyond its reach")
        XCTAssertGreaterThan(more[4], 40, "the wall")
        XCTAssertTrue(more[5] > more[6], "\(more)")
        XCTAssertLessThan(abs(more[7]) + abs(more[8]), 2, "behind the house, and indoors")

        // Behind it: the front stays dark.
        show.lamps = [lamp(PlanPoint(5.5, 8))]
        settle(stage, show)
        let back = try await picture(stage, name: "behind")
        let other = try all.map { try color(back, stage, $0).x - color(dark, stage, $0).x }
        XCTAssertTrue(other[0..<7].allSatisfy { abs($0) < 2 } && abs(other[8]) < 2, "\(other)")
        XCTAssertGreaterThan(other[7], 60)
        // A lamp indoors never lights the outside.
        let hall = try XCTUnwrap(model.room(named: "Hall"))
        show.lamps = [.init(id: "o", room: hall.id, at: HouseFrame.world(PlanPoint(5.5, 0.5), 2.4), color: SIMD3(1, 0.8, 0.5), level: 1)]
        settle(stage, show)
        let inside = try await picture(stage)
        for p in ground + wall { XCTAssertLessThan(abs(try color(inside, stage, p).x - color(dark, stage, p).x), 2) }
    }

    /// The whole house shows with the devices outside it, and one can be put
    /// down there.
    func testAPlaceOutsideUnderTheFinger() throws {
        let model = HouseModel(SampleHouse.plan), stage = try HouseStage(model), size = SIMD2<Float>(1200, 800)
        settle(stage, HouseShow())
        stage.reshape(1.5)
        stage.frame(animated: false)
        let near = stage.camera.pose.distance
        var show = HouseShow()
        show.floor = 0
        show.still = true
        let at = HouseFrame.world(PlanPoint(3, -9), 2.4), look = HouseShow.Look(symbol: "x", glyph: 0, fill: 0, border: 0)
        show.badges = [.init(id: "gate", floor: 0, at: at, look: look, beside: 0)]
        settle(stage, show)
        XCTAssertGreaterThan(stage.camera.pose.distance, near)
        let p = try XCTUnwrap(stage.camera.project(at, in: size)).at
        XCTAssertTrue((0...1200).contains(p.x) && (0...800).contains(p.y))
        XCTAssertNil(stage.ground(at: p, in: size, height: 2.4))
        let hit = try XCTUnwrap(stage.ground(at: p, in: size, height: 2.4, outside: 0))
        XCTAssertNil(hit.room)
        XCTAssertEqual(hit.point.x, 3, accuracy: 0.01)
        XCTAssertEqual(hit.point.y, -9, accuracy: 0.01)
        stage.frame(room: 0, animated: false)
        let close = try XCTUnwrap(stage.camera.project(at, in: size)).at
        XCTAssertTrue((0...1200).contains(close.x) && (0...800).contains(close.y), "a room shows with what is outside its wall")
    }

    func testRestsWhenNothingMoves() throws {
        let stage = try HouseStage(HouseModel(SampleHouse.plan))
        settle(stage, HouseShow())
        XCTAssertFalse(stage.step(0.03))
        var show = HouseShow()
        show.fans = [.init(id: "f", floor: 0, at: SIMD3(2, 2, 0), speed: 1)]
        stage.apply(show)
        XCTAssertTrue(stage.step(0.03))
        show.still = true
        stage.apply(show)
        XCTAssertFalse(stage.step(0.03), "nothing turns with Reduce Motion")
    }

    /// A phone turned upright still shows the whole house; one whose owner
    /// has moved the camera keeps where it looks from.
    func testATurnedScreenStillShowsTheHouse() throws {
        let stage = try HouseStage(HouseModel(SampleHouse.plan))
        settle(stage, HouseShow())
        stage.reshape(2)
        stage.frame(animated: false)
        let wide = stage.camera.pose
        stage.reshape(0.8)
        XCTAssertGreaterThan(stage.camera.pose.distance, wide.distance)
        for p in stage.corners() {
            let at = try XCTUnwrap(stage.camera.project(p, in: SIMD2(400, 500))).at
            XCTAssertTrue((0...400).contains(at.x) && (0...500).contains(at.y), "\(at)")
        }
        stage.reshape(2)
        XCTAssertEqual(stage.camera.pose.distance, wide.distance, accuracy: 0.01)
        stage.fitted = nil // a hand on the camera
        stage.reshape(0.8)
        XCTAssertEqual(stage.camera.pose.distance, wide.distance, accuracy: 0.01)
    }

    func testATurningHouseFitsFromEverySide() throws {
        let stage = try HouseStage(HouseModel(SampleHouse.plan))
        settle(stage, HouseShow())
        stage.reshape(1.5)
        stage.turns = true
        stage.frame(animated: false)
        for _ in 0..<36 {
            stage.camera.turn(.pi / 18)
            for p in stage.corners() {
                let at = try XCTUnwrap(stage.camera.project(p, in: SIMD2(600, 400))).at
                XCTAssertTrue((0...600).contains(at.x) && (0...400).contains(at.y), "\(at)")
            }
        }
    }

    func testPicksWhatIsUnderTheFinger() throws {
        let model = HouseModel(SampleHouse.plan), stage = try HouseStage(model), size = SIMD2<Float>(900, 600)
        var show = HouseShow()
        show.floor = 0
        settle(stage, show)
        stage.camera.aspect = 1.5
        stage.frame(animated: false)
        for f in model.floors[0].rooms {
            let r = model.rooms[f]
            let at = try XCTUnwrap(stage.camera.project(HouseFrame.world(r.label, r.ground(at: r.label)), in: size)).at
            XCTAssertEqual(stage.ground(at: at, in: size)?.room, r.id, r.name)
            guard r.slope == nil else { continue }
            XCTAssertEqual(stage.room(at: at, in: size), r.id, r.name)
            // The far wall seen inside the room is the room's too, though
            // the floor behind it is not.
            let eye = HouseFrame.plan(stage.camera.eye)
            let far = r.ring.max { hypot($0.x - eye.x, $0.y - eye.y) < hypot($1.x - eye.x, $1.y - eye.y) }!
            let wall = PlanPoint(r.label.x + (far.x - r.label.x) * 0.97, r.label.y + (far.y - r.label.y) * 0.97)
            guard r.contains(wall) else { continue }
            let up = try XCTUnwrap(stage.camera.project(HouseFrame.world(wall, r.z.lowerBound + 1.2), in: size)).at
            XCTAssertEqual(stage.room(at: up, in: size), r.id, r.name)
        }
        XCTAssertNil(stage.room(at: SIMD2(2, 2), in: size))
    }

    /// A device held where it is seen stays there: in every room, on a
    /// sloping floor, up where that nears the ceiling, with the floors apart,
    /// and outside.
    func testAHeldDeviceStaysUnderTheFinger() throws {
        for slope in [nil, PlanPoint(0, 0.3), PlanPoint(0, 2.4), PlanPoint(2.4, 0)] {
            var model = HouseModel(SampleHouse.plan)
            let workshop = try XCTUnwrap(model.room(named: "Workshop")).id
            model.rooms[workshop].slope = slope
            let stage = try HouseStage(model), size = SIMD2<Float>(900, 600)
            for (floor, apart) in [(0, 0), (1, 0), (nil, 0.55)] as [(Int?, Float)] {
                var show = HouseShow()
                (show.floor, show.apart, show.still) = (floor, apart, true)
                settle(stage, show)
                stage.camera.aspect = 1.5
                stage.frame(animated: false)
                let spots = model.rooms.filter { floor == nil || $0.floor == floor }.flatMap { r in
                    [0.1, 0.5, 0.9].map { k in HouseModel.Spot(floor: r.floor, room: r.id, point: HouseModel.clamp(r.low + r.size * PlanPoint(0.5, k), into: r), z: 9) }
                }
                for s in spots {
                    let at = HouseFrame.world(model.mark(s)) + SIMD3(0, show.layout(of: s.floor, count: model.floors.count).lift, 0)
                    let p = try XCTUnwrap(stage.camera.project(at, in: size)).at
                    let hit = try XCTUnwrap(stage.ground(at: p, in: size, height: Float(HouseModel.markHeight)))
                    // With all floors shown another one may be in front.
                    if floor == nil, hit.floor != s.floor { continue }
                    // And behind a floor that climbs, that one is.
                    if slope != nil, s.room != workshop, hit.room == workshop { continue }
                    XCTAssertEqual(simd_distance(hit.point, s.point), 0, accuracy: 0.02, "\(model.rooms[s.room!].name) \(String(describing: slope))")
                }
            }
        }
    }

    /// Opened while devices are being moved, or in a room: an icon at once,
    /// not a point as large as one.
    func testAnIconFromTheStart() async throws {
        let model = HouseModel(SampleHouse.plan), stage = try HouseStage(model)
        var drawn: [String] = []
        stage.picture = { drawn.append($0.symbol); return nil }
        var show = HouseShow()
        show.badges = [.init(id: "den", floor: 0, at: HouseFrame.world(PlanPoint(2, 5), 1),
                             look: .init(symbol: "lightbulb", glyph: 1, fill: 2, border: 3), near: true)]
        settle(stage, show)
        _ = try await picture(stage)
        XCTAssertEqual(drawn, ["", "lightbulb"])
    }

    /// Devices by a window show whole and in their own colour, where they
    /// are, from near and from as far as one can go.
    func testDevicesShowAtAnyDistance() async throws {
        let model = HouseModel(SampleHouse.plan), stage = try HouseStage(model)
        let studio = try XCTUnwrap(model.room(named: "Studio")).id, windows = model.floors[0].windows.filter { $0.room == studio }
        XCTAssertFalse(windows.isEmpty)
        for apart in [0, 0.55] as [Float] {
            var show = HouseShow()
            (show.still, show.apart) = (true, apart)
            show.badges = windows.enumerated().flatMap { i, w in
                [-0.9, 0.9].map { d in
                    .init(id: "\(i) \(d)", floor: 0, at: HouseFrame.world(w.middle + PlanPoint(0, d), 1.2), look: .init(symbol: "x", glyph: 0, fill: 0, border: 0))
                }
            }
            settle(stage, show)
            for turn in 0..<4 {
                stage.camera.turn(.pi / 2)
                stage.frame(animated: false)
                if turn == 3 {
                    var far = stage.camera.pose
                    far.distance = HouseCamera.distances.upperBound * 0.8
                    stage.camera.show(far, animated: false)
                }
                let seen = try await picture(stage)
                for b in show.badges {
                    let at = b.at + SIMD3(0, show.layout(of: 0, count: 2).lift, 0)
                    let c = try color(seen, stage, at)
                    XCTAssertGreaterThan(c.min(), 250, "window \(b.id) m, turned \(turn), floors \(apart) apart")
                }
            }
        }
    }

    /// Points from afar, icons in the room picked or close by; a finger
    /// means a device only when it is an icon.
    func testPointsFromAfarIconsInARoom() async throws {
        let model = HouseModel(SampleHouse.plan), stage = try HouseStage(model), size = SIMD2<Float>(600, 400)
        let den = try XCTUnwrap(model.room(named: "Den")), studio = try XCTUnwrap(model.room(named: "Studio"))
        func badge(_ r: HouseModel.Room, near: Bool) -> HouseShow.Badge {
            .init(id: r.name, floor: 0, at: HouseFrame.world(r.label, 1), look: .init(symbol: "lightbulb", glyph: 1, fill: 2, border: 3),
                  room: Float(r.area).squareRoot(), near: near)
        }
        var show = HouseShow()
        show.floor = 0
        show.badges = [badge(den, near: false), badge(studio, near: false)]
        settle(stage, show)
        stage.frame(animated: false)
        func at(_ r: HouseModel.Room) throws -> SIMD2<Float> {
            try XCTUnwrap(stage.camera.project(HouseFrame.world(r.label, 1), in: size)).at
        }
        _ = try await picture(stage)
        XCTAssertNil(stage.badge(at: try at(den), in: size))
        XCTAssertEqual(stage.badge(at: try at(den), in: size, icons: false), "Den")
        XCTAssertFalse(stage.step(0.03), "nothing goes on growing")
        // Picked: its own at once, before the camera is there.
        show.badges[0].near = true
        stage.apply(show)
        _ = try await picture(stage)
        XCTAssertTrue(stage.step(0.03), "it grows")
        for _ in 0..<100 where stage.step(0.05) {}
        XCTAssertEqual(stage.badge(at: try at(den), in: size), "Den")
        XCTAssertNil(stage.badge(at: try at(studio), in: size))
        // Close by hand, with no room picked.
        show.badges[0].near = false
        settle(stage, show)
        stage.frame(room: studio.id, animated: false)
        stage.fitted = nil
        _ = try await picture(stage)
        for _ in 0..<100 where stage.step(0.05) {}
        XCTAssertEqual(stage.badge(at: try at(studio), in: size), "Studio")
    }

    /// Lamps outside for the two below, when asked: HOUSE_OUTSIDE=1, or
    /// "only" for no lamps inside. One before each side of the floor.
    private func outside(_ model: HouseModel, floor: Int) -> [HouseShow.Lamp] {
        guard ProcessInfo.processInfo.environment["HOUSE_OUTSIDE"] != nil else { return [] }
        let all = model.edges(floor).joined(), low = all.reduce(PlanPoint(repeating: .infinity), simd_min), high = all.reduce(PlanPoint(repeating: -.infinity), simd_max)
        let mid = (low + high) / 2
        return [PlanPoint(low.x, mid.y), PlanPoint(high.x, mid.y), PlanPoint(mid.x, low.y), PlanPoint(mid.x, high.y)].enumerated().compactMap { i, p in
            guard let e = model.nearestEdge(p + (p - mid) * 0.01, floor: floor) else { return nil }
            return .init(id: "o\(floor)\(i)", room: HouseShow.Lamp.outside, at: HouseFrame.world(e.point + e.out * 0.5, model.floors[floor].base + 2.4), color: SIMD3(1, 0.82, 0.55), level: 1)
        }
    }

    /// Another plan, to look at: HOUSE_PLAN names the file, HOUSE_SHOTS the
    /// directory for the pictures. Prints counts only.
    func testDrawsAnotherPlan() async throws {
        guard let path = ProcessInfo.processInfo.environment["HOUSE_PLAN"] else { throw XCTSkip("Set HOUSE_PLAN to look at a plan.") }
        let model = HouseModel(try HousePlan(data: Data(contentsOf: URL(fileURLWithPath: path))))
        let stage = try HouseStage(model)
        var show = HouseShow()
        show.still = true
        show.lamps = model.rooms.enumerated().filter { $0.offset % 3 == 0 }.map { _, r in
            .init(id: "\(r.id)", room: r.id, at: HouseFrame.world(r.label, r.z.lowerBound + 2.2), color: SIMD3(1, 0.82, 0.55), level: 1)
        }
        if ProcessInfo.processInfo.environment["HOUSE_OUTSIDE"] == "only" { show.lamps = [] }
        // Devices, three in a room, when asked: HOUSE_MARKS=1.
        if ProcessInfo.processInfo.environment["HOUSE_MARKS"] != nil {
            show.holdsMarks = true
            show.badges = model.rooms.flatMap { r in
                [0.2, 0.5, 0.8].map { k in
                    let p = HouseModel.clamp(r.low + r.size * PlanPoint(k, k), into: r)
                    let at = model.mark(.init(floor: r.floor, room: r.id, point: p, z: 0))
                    return .init(id: "\(r.id) \(k)", floor: r.floor, at: HouseFrame.world(at), look: .init(symbol: "x", glyph: 0, fill: 0xFFD9A0, border: 0xFFFFFF),
                                 room: Float(r.area).squareRoot(), near: true)
                }
            }
        }
        let within = show.lamps
        for floor in model.floors.indices {
            show.floor = floor
            show.lamps = within + outside(model, floor: floor)
            settle(stage, show)
            stage.frame(animated: false)
            _ = try await picture(stage, 1800, 1200, name: "plan-floor\(floor)")
        }
        show.floor = nil
        show.lamps = within + model.floors.indices.flatMap { outside(model, floor: $0) }
        settle(stage, show)
        stage.frame(animated: false)
        _ = try await picture(stage, 1800, 1200, name: "plan-whole")
        show.apart = 0.55
        settle(stage, show)
        stage.frame(animated: false)
        _ = try await picture(stage, 1800, 1200, name: "plan-apart")
        // Rooms from close by, as "floor:room" or by number, from all sides.
        for wanted in (ProcessInfo.processInfo.environment["HOUSE_ROOMS"] ?? "").split(separator: ",") {
            let key = wanted.split(separator: ":").map(String.init)
            guard key.count == 2, let room = model.room(named: key[1], floor: key[0]) else { continue }
            show.lamps = [.init(id: "l", room: room.id, at: HouseFrame.world(room.label, room.z.lowerBound + 2.3), color: SIMD3(1, 0.9, 0.75), level: 1)]
            (show.floor, show.room, show.apart) = (room.floor, room.id, 0)
            settle(stage, show)
            for turn in 0..<2 {
                if turn == 1 { stage.camera.turn(.pi) }
                stage.frame(room: room.id, animated: false)
                _ = try await picture(stage, 1800, 1200, name: "room-\(key[0])-\(key[1].filter(\.isLetter))-\(turn)")
            }
        }
    }

    /// What a frame costs at the size of a large window. Measured only when
    /// asked: HOUSE_MEASURE=1.
    func testMeasure() async throws {
        guard ProcessInfo.processInfo.environment["HOUSE_MEASURE"] != nil else { throw XCTSkip("Set HOUSE_MEASURE to measure.") }
        let began = CACurrentMediaTime()
        let model = HouseModel(SampleHouse.plan), stage = try HouseStage(model)
        var show = HouseShow()
        show.lamps = model.rooms.map { .init(id: "\($0.id)", room: $0.id, at: HouseFrame.world($0.label, $0.z.lowerBound + 2.3), color: SIMD3(1, 0.8, 0.5), level: 1) }
        show.fans = [.init(id: "f", floor: 0, at: HouseFrame.world(PlanPoint(9, 3), 1.2), speed: 1)]
        show.lamps += model.floors.indices.flatMap { outside(model, floor: $0) }
        settle(stage, show)
        stage.frame(animated: false)
        print("built in \(Int((CACurrentMediaTime() - began) * 1000)) ms")
        for (name, w, h) in [("tile", 900, 600), ("window", 2400, 1500)] {
            let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: w, height: h, mipmapped: false)
            d.usage = [.renderTarget, .shaderRead]
            let t = try XCTUnwrap(device.makeTexture(descriptor: d))
            var cpu: [Double] = [], all: [Double] = []
            for i in 0..<300 {
                show.lamps[0].level = Float(i % 10) / 10
                stage.apply(show)
                let a = CACurrentMediaTime()
                _ = stage.step(1 / 60)
                await withCheckedContinuation { go in
                    do { try stage.draw(into: t, points: SIMD2(Float(w) / 2, Float(h) / 2), dt: 1 / 60, done: { go.resume() }) } catch { go.resume() }
                    cpu.append(CACurrentMediaTime() - a)
                }
                all.append(CACurrentMediaTime() - a)
            }
            cpu = cpu.dropFirst(20).sorted()
            all = all.dropFirst(20).sorted()
            func ms(_ v: [Double], _ q: Double) -> String { String(format: "%.2f", v[Int(Double(v.count - 1) * q)] * 1000) }
            print("\(name) \(w)x\(h): CPU ms median \(ms(cpu, 0.5)) p95 \(ms(cpu, 0.95)); to finished ms median \(ms(all, 0.5)) p95 \(ms(all, 0.95))")
        }
    }

    /// Under a pointer: a hundred icons in the overview, each where a click
    /// finds it, clear of the others, and the rooms between them. The house
    /// comes to rest again.
    func testACrowdUnderAPointer() async throws {
        let model = HouseModel(SampleHouse.plan), stage = try HouseStage(model), view = SIMD2<Float>(1100, 760)
        var show = HouseShow()
        show.apart = 0.55
        let rooms = model.rooms.filter { !$0.quiet }
        for i in 0..<100 {
            let r = rooms[i % rooms.count], a = Double(i) * 2.4, reach = min(r.size.x, r.size.y) * 0.4 * Double(i % 7) / 7
            let at = HouseFrame.world(r.label + PlanPoint(cos(a), sin(a)) * reach, r.z.lowerBound + HouseModel.markHeight)
            let look = HouseShow.Look(symbol: "lightbulb", glyph: 0xA9C6D8, fill: 0x0A111B, border: 0x4A7390)
            show.badges.append(.init(id: "d\(i)", floor: r.floor, at: at, look: look, room: Float(r.area).squareRoot(), pointer: true))
        }
        settle(stage, show)
        stage.frame(animated: false)
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 2200, height: 1520, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        let t = try XCTUnwrap(device.makeTexture(descriptor: d))
        var cpu: [Double] = []
        func draw() async {
            await withCheckedContinuation { go in
                let a = CACurrentMediaTime()
                do { try stage.draw(into: t, points: view, dt: 1 / 60, done: { go.resume() }) } catch { go.resume() }
                cpu.append(CACurrentMediaTime() - a)
            }
        }
        for _ in 0..<120 {
            stage.camera.turn(0.02)
            await draw()
        }
        print("a frame with 100 icons, CPU ms: median \(cpu.sorted()[60] * 1000), 95 % \(cpu.sorted()[114] * 1000)")
        var frames = 0
        while stage.needsFrame, frames < 400 {
            await draw()
            frames += 1
        }
        XCTAssertLessThan(frames, 150)
        XCTAssertFalse(stage.needsFrame)
        let marks = stage.marksShown(in: view)
        XCTAssertEqual(marks.count, 100)
        var close = 0
        for (i, a) in marks.enumerated() {
            XCTAssertGreaterThanOrEqual(a.size, HouseMarks.small)
            XCTAssertEqual(stage.badge(at: a.at, in: view), a.id)
            for b in marks[(i + 1)...] where simd_distance(a.at, b.at) < (a.size + b.size) / 2 - 8 { close += 1 }
        }
        print("pairs more than 8 points over each other: \(close), largest way moved \(marks.map(\.moved).max() ?? 0)")
        // Between the icons, the rooms.
        var free = 0
        for x in stride(from: Float(0), to: view.x, by: 11) {
            for y in stride(from: Float(0), to: view.y, by: 11) where stage.badge(at: SIMD2(x, y), in: view) == nil && stage.room(at: SIMD2(x, y), in: view) != nil { free += 1 }
        }
        XCTAssertGreaterThan(free, 100)
        _ = try await picture(stage, 2200, 1520, name: "crowd")
    }

    func testDraws() async throws {
        let model = HouseModel(SampleHouse.plan), stage = try HouseStage(model)
        var show = HouseShow()
        show.still = true
        show.floor = 0
        let den = try XCTUnwrap(model.room(named: "Den"))
        show.lamps = [.init(id: "l", room: den.id, at: HouseFrame.world(den.label, 2.4), color: SIMD3(1, 0.85, 0.6), level: 1)]
        show.fans = [.init(id: "f", floor: 0, at: HouseFrame.world(PlanPoint(9, 3), 1.2), speed: 1)]
        show.pulses = [.init(id: "p", floor: 0, at: HouseFrame.world(PlanPoint(5.5, 3), 0.3))]
        show.arcs = [.init(from: HouseFrame.world(PlanPoint(5.5, 3), 0.3), fromFloor: 0, to: HouseFrame.world(den.label, 1), toFloor: 0)]
        stage.apply(show)
        while stage.step(1) {}
        stage.frame(animated: false)
        _ = try await picture(stage, name: "one")
        show.floor = nil
        show.apart = 1
        stage.apply(show)
        while stage.step(1) {}
        stage.frame(animated: false)
        _ = try await picture(stage, name: "apart")
        show.apart = 0
        stage.apply(show)
        while stage.step(1) {}
        stage.frame(animated: false)
        _ = try await picture(stage, name: "whole")
    }

    /// An unlocked door is red, and no longer once it is locked.
    func testAnUnlockedDoorIsRed() async throws {
        let model = HouseModel(SampleHouse.plan), stage = try HouseStage(model)
        let i = try XCTUnwrap(model.floors[0].doors.firstIndex { $0.panel != nil && $0.kind == .hinged }), d = model.floors[0].doors[i]
        var show = HouseShow()
        show.still = true
        settle(stage, show)
        stage.frame(animated: false)
        func red(_ name: String) async throws -> Int {
            let b = try await picture(stage, name: name)
            return stride(from: 0, to: b.count, by: 4).filter { b[$0 + 2] > 220 && b[$0 + 1] < 130 && b[$0] < 150 }.count
        }
        let locked = try await red("door-locked")
        show.doorways = [.init(floor: 0, index: i, unlocked: true)]
        settle(stage, show)
        let unlocked = try await red("door-unlocked")
        XCTAssertGreaterThan(unlocked, locked + 60)
        // Cut away with the walls.
        show.floor = 0
        settle(stage, show)
        let cut = try await red("door-cut")
        XCTAssertGreaterThan(cut, 40)
        show.doorways = []
        settle(stage, show)
        let again = try await red("door-again")
        XCTAssertLessThan(again, 20)
        XCTAssertEqual(d.sides.contains(nil), true)
    }

    /// A door that stands open has an amber frame and its leaf swung in.
    func testAnOpenDoorIsAmber() async throws {
        let model = HouseModel(SampleHouse.plan), stage = try HouseStage(model), doors = model.floors[0].doors
        var show = HouseShow()
        show.still = true
        settle(stage, show)
        stage.frame(animated: false)
        func amber(_ name: String) async throws -> Int {
            let b = try await picture(stage, name: name)
            return stride(from: 0, to: b.count, by: 4).filter { b[$0 + 2] > 240 && (165...230).contains(b[$0 + 1]) && (60...150).contains(b[$0]) }.count
        }
        let shut = try await amber("contact-shut")
        for kind in [HouseModel.Door.Kind.hinged, .overhead, .opening] {
            let i = try XCTUnwrap(doors.firstIndex { $0.kind == kind && ($0.panel != nil || kind == .opening) })
            show.doorways = [.init(floor: 0, index: i, open: true)]
            // One between two rooms is seen from above.
            show.floor = kind == .opening ? 0 : nil
            settle(stage, show)
            let open = try await amber("contact-\(kind)")
            XCTAssertGreaterThan(open, shut + 200, "\(kind)")
        }
        show.floor = 0
        show.doorways = doors.indices.map { .init(floor: 0, index: $0, open: true) }
        settle(stage, show)
        let all = try await amber("contact-cut")
        XCTAssertGreaterThan(all, shut + 200)
        show.doorways = []
        settle(stage, show)
        let again = try await amber("contact-again")
        XCTAssertLessThan(again, shut + 20)
    }
}
#endif
