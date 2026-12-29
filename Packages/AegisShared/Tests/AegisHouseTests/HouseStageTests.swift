#if canImport(RealityKit) && os(macOS)
import CoreGraphics
import ImageIO
import Metal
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
            guard r.slope == nil else { continue }
            XCTAssertEqual(stage.ground(at: at, in: size)?.room, r.id, r.name)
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
        show.walking = true
        stage.apply(show)
        while stage.step(1) {}
        stage.adopt(HouseWalker(model))
        stage.camera.enter(at: SIMD3(1, 4.6, 0), floor: 0)
        stage.camera.look(by: SIMD2(-300, 0))
        _ = try await picture(stage, name: "walk")
    }
}
#endif
